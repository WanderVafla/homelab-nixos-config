//! The permanent history and the state that survives a restart, in SQLite.
//!
//! Times are Unix seconds, one column per field, so that Grafana can read it.

use std::path::Path;

use rusqlite::{Connection, OptionalExtension, Result, Transaction, params};

use crate::envelope::{Content, Device, Envelope};

/// The history starts with the first three tables. Columns that nothing fills yet are for
/// the routing of notifications, which comes later.
const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS notifications (
    id TEXT PRIMARY KEY,
    ts INTEGER NOT NULL,
    source TEXT NOT NULL,              -- the program on the laptop, or 'phone'
    app TEXT,                          -- the app on the phone
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    urgency TEXT,                      -- low, normal, urgent
    delivery TEXT NOT NULL,            -- hub, direct
    routing_mode TEXT,
    laptop_presence TEXT,              -- these five: the state at that time
    laptop_dnd TEXT,
    laptop_only_phone TEXT,
    phone_dnd TEXT
);
CREATE INDEX IF NOT EXISTS notifications_ts ON notifications (ts);
CREATE TABLE IF NOT EXISTS deliveries (
    notification_id TEXT NOT NULL,
    device TEXT NOT NULL,
    outcome TEXT NOT NULL,             -- queued (waits in ntfy), shown, failed (refused)
    via TEXT,                          -- ring, direct
    delivered_at INTEGER,
    dismissed_at INTEGER,
    dismissed_on TEXT,
    PRIMARY KEY (notification_id, device)
);
CREATE TABLE IF NOT EXISTS state_events (
    ts INTEGER NOT NULL,
    device TEXT NOT NULL,
    axis TEXT NOT NULL,                -- presence, only_phone
    value TEXT NOT NULL,
    changed_by TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS state_events_axis ON state_events (device, axis, ts);
CREATE TABLE IF NOT EXISTS pending (   -- messages a device did not take yet
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    device TEXT NOT NULL,
    id TEXT NOT NULL,
    json TEXT NOT NULL,
    since INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS reading (   -- ntfy's ids of the messages read, the last one is the cursor
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    cursor TEXT NOT NULL UNIQUE,
    ts INTEGER NOT NULL
);
";

/// ntfy keeps a message this long; after that no device gets it any more.
const KEPT_SECONDS: i64 = 3 * 24 * 60 * 60;

pub struct Archive(Connection);

/// A message that a device did not take yet.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pending {
    pub seq: i64,
    pub id: String,
    pub json: String,
}

/// One message as ntfy has it.
pub struct Arrival<'a> {
    /// ntfy's id.
    pub cursor: &'a str,
    pub topic: &'a str,
    pub json: &'a str,
    /// `None` when only the device may understand it.
    pub envelope: Option<&'a Envelope>,
}

impl Archive {
    pub fn open(path: &Path) -> Result<Self> {
        Self::prepare(Connection::open(path)?)
    }

    #[cfg(test)]
    pub fn in_memory() -> Self {
        Self::prepare(Connection::open_in_memory().unwrap()).unwrap()
    }

    fn prepare(connection: Connection) -> Result<Self> {
        // Readers such as Grafana do not block the writer.
        connection.pragma_update(None, "journal_mode", "WAL")?;
        connection.execute_batch(SCHEMA)?;
        Ok(Self(connection))
    }

    pub fn cursor(&self) -> Result<Option<String>> {
        self.0.query_row("SELECT cursor FROM reading ORDER BY seq DESC LIMIT 1", [], |row| row.get(0)).optional()
    }

    /// Goes past a message that cannot be used.
    pub fn skip(&mut self, cursor: &str, now: i64) -> Result<()> {
        read(&self.0, cursor, now).map(drop)
    }

    /// Archives a message and queues it for the device whose inbox it is in, all or nothing.
    /// One that was read before changes nothing.
    pub fn take(&mut self, arrival: &Arrival, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        if !read(&tx, arrival.cursor, now)? {
            return Ok(());
        }
        let receiver = Device::of_topic(arrival.topic);
        if let Some(envelope) = arrival.envelope {
            record(&tx, envelope, receiver)?;
        }
        if let Some(device) = receiver {
            let id = arrival.envelope.map_or("", |envelope| &envelope.id);
            tx.execute("INSERT INTO pending (device, id, json, since) VALUES (?1, ?2, ?3, ?4)", params![device.as_str(), id, arrival.json, now])?;
        }
        tx.commit()
    }

    /// The oldest message `device` did not take yet; those ntfy has dropped are forgotten.
    pub fn next_pending(&self, device: Device, now: i64) -> Result<Option<Pending>> {
        self.0.execute("DELETE FROM pending WHERE since < ?1", [now - KEPT_SECONDS])?;
        let query = "SELECT seq, id, json FROM pending WHERE device = ?1 ORDER BY seq LIMIT 1";
        self.0.query_row(query, [device.as_str()], |row| Ok(Pending { seq: row.get(0)?, id: row.get(1)?, json: row.get(2)? })).optional()
    }

    /// `device` answered: it has the message, or refused it for good.
    pub fn rung(&mut self, device: Device, message: &Pending, taken: bool, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        tx.execute("DELETE FROM pending WHERE seq = ?1", [message.seq])?;
        let (outcome, delivered_at) = if taken { ("shown", Some(now)) } else { ("failed", None) };
        tx.execute(
            "UPDATE deliveries SET outcome = ?3, via = 'ring', delivered_at = ?4
             WHERE notification_id = ?1 AND device = ?2 AND outcome = 'queued'",
            params![message.id, device.as_str(), outcome, delivered_at],
        )?;
        tx.commit()
    }
}

/// Notes that ntfy's message `cursor` was read; false when it was before. ntfy counts in whole
/// seconds, so after a new connection it repeats the neighbours of the last message.
fn read(connection: &Connection, cursor: &str, now: i64) -> Result<bool> {
    // An hour more than ntfy keeps them, so that none can come back.
    connection.execute("DELETE FROM reading WHERE ts < ?1", [now - KEPT_SECONDS - 3600])?;
    let new = connection.execute("INSERT OR IGNORE INTO reading (cursor, ts) VALUES (?1, ?2)", params![cursor, now])?;
    Ok(new == 1)
}

fn record(tx: &Transaction, envelope: &Envelope, receiver: Option<Device>) -> Result<()> {
    let ts = envelope.created_at / 1000;
    match &envelope.content {
        Content::Notice { title, text, urgency, source } => {
            let source = if source.is_empty() { Device::Laptop.as_str() } else { source };
            notification(tx, envelope, receiver, [Some(source), None, Some(title), Some(text), Some(urgency)])
        }
        Content::PhoneNotification { app, title, text } => {
            notification(tx, envelope, receiver, [Some(Device::Phone.as_str()), Some(app), Some(title), Some(text), None])
        }
        Content::Dismiss { id } => {
            // Whoever sent it closed it.
            let closed_on = receiver.map(|device| device.other().as_str());
            tx.execute(
                "UPDATE deliveries SET dismissed_at = ?2, dismissed_on = ?3 WHERE notification_id = ?1 AND dismissed_at IS NULL",
                params![id, ts, closed_on],
            )
            .map(drop)
        }
        Content::Presence { presence, phone_only } => {
            state(tx, ts, "presence", presence)?;
            state(tx, ts, "only_phone", if *phone_only { "on" } else { "off" })
        }
    }
}

/// `fields`: source, app, title, body, urgency.
fn notification(tx: &Transaction, envelope: &Envelope, receiver: Option<Device>, fields: [Option<&str>; 5]) -> Result<()> {
    let ts = envelope.created_at / 1000;
    let [source, app, title, body, urgency] = fields;
    let delivery = if receiver.is_some() { "hub" } else { "direct" };
    let (presence, only_phone) = (latest(tx, "presence", ts)?, latest(tx, "only_phone", ts)?);
    tx.execute(
        "INSERT OR IGNORE INTO notifications (id, ts, source, app, title, body, urgency, delivery, laptop_presence, laptop_only_phone)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
        params![envelope.id, ts, source, app, title, body, urgency, delivery, presence, only_phone],
    )?;
    for device in &envelope.shown {
        // It may have been queued first, when ntfy took it but its answer came too late.
        tx.execute(
            "INSERT INTO deliveries (notification_id, device, outcome, via, delivered_at) VALUES (?1, ?2, 'shown', 'direct', ?3)
             ON CONFLICT DO UPDATE SET outcome = 'shown', via = 'direct', delivered_at = ?3 WHERE outcome <> 'shown'",
            params![envelope.id, device.as_str(), ts],
        )?;
    }
    if let Some(device) = receiver {
        tx.execute("INSERT OR IGNORE INTO deliveries (notification_id, device, outcome) VALUES (?1, ?2, 'queued')", params![envelope.id, device.as_str()])?;
    }
    Ok(())
}

/// Adds a row only when the value changed.
fn state(tx: &Transaction, ts: i64, axis: &str, value: &str) -> Result<()> {
    if latest(tx, axis, ts)?.as_deref() == Some(value) {
        return Ok(());
    }
    tx.execute("INSERT INTO state_events VALUES (?1, 'laptop', ?2, ?3, 'daemon')", params![ts, axis, value]).map(drop)
}

/// The laptop's state on `axis` at the time `ts`.
fn latest(tx: &Transaction, axis: &str, ts: i64) -> Result<Option<String>> {
    let query = "SELECT value FROM state_events WHERE device = 'laptop' AND axis = ?1 AND ts <= ?2 ORDER BY ts DESC, rowid DESC LIMIT 1";
    tx.query_row(query, params![axis, ts], |row| row.get(0)).optional()
}

#[cfg(test)]
#[path = "archive_tests.rs"]
mod tests;

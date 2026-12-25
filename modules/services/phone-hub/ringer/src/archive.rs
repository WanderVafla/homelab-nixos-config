//! The permanent history and the state that survives a restart, in SQLite.
//!
//! Times are Unix seconds, one column per field, so that Grafana can read it.
//!
//! [`record`](crate::record) fills the history; this file has the tables, the place up to
//! which `incoming` was read, and what still has to go to a device.

use std::path::Path;

use rusqlite::{Connection, OptionalExtension, Result, Transaction, params};

use crate::envelope::Device;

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
    routing_mode TEXT,                 -- these five: the state at that time
    laptop_presence TEXT,
    laptop_dnd TEXT,
    laptop_only_phone TEXT,
    phone_dnd TEXT
);
CREATE INDEX IF NOT EXISTS notifications_ts ON notifications (ts);
CREATE TABLE IF NOT EXISTS deliveries (
    notification_id TEXT NOT NULL,
    device TEXT NOT NULL,
    outcome TEXT NOT NULL,             -- queued, shown, shown_quiet_dnd, history, not_routed, failed (refused)
    via TEXT,                          -- ring, direct, follow
    delivered_at INTEGER,
    dismissed_at INTEGER,
    dismissed_on TEXT,
    PRIMARY KEY (notification_id, device)
);
CREATE TABLE IF NOT EXISTS state_events (
    ts INTEGER NOT NULL,
    device TEXT NOT NULL,              -- laptop, phone, system
    axis TEXT NOT NULL,                -- presence, only_phone, dnd, online, routing_mode
    value TEXT NOT NULL,
    changed_by TEXT NOT NULL           -- daemon, app, widget, hub, nix-default
);
CREATE INDEX IF NOT EXISTS state_events_axis ON state_events (device, axis, ts);
CREATE TABLE IF NOT EXISTS pending (   -- messages a device did not take yet
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    device TEXT NOT NULL,
    id TEXT NOT NULL,
    json TEXT NOT NULL,
    since INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS closed (    -- latest dismissals, which may come before their message
    id TEXT PRIMARY KEY,
    ts INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS reading (   -- ntfy's ids of the messages read, the last one is the cursor
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    cursor TEXT NOT NULL UNIQUE,
    ts INTEGER NOT NULL
);
";

/// Changes of tables that exist already; `user_version` counts those that were made.
const CHANGES: [&str; 1] = [
    // Whether it is in the device's inbox. What waited before was there already.
    "ALTER TABLE pending ADD COLUMN posted INTEGER NOT NULL DEFAULT 1",
];

/// ntfy keeps a message this long; after that no device gets it any more.
const KEPT_SECONDS: i64 = 3 * 24 * 60 * 60;

pub struct Archive(pub(crate) Connection);

/// A message that a device did not take yet.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pending {
    pub seq: i64,
    pub device: Device,
    pub id: String,
    pub json: String,
}

impl Archive {
    pub fn open(path: &Path) -> Result<Self> {
        Self::prepare(Connection::open(path)?)
    }

    #[cfg(test)]
    pub fn in_memory() -> Self {
        Self::prepare(Connection::open_in_memory().unwrap()).unwrap()
    }

    fn prepare(mut connection: Connection) -> Result<Self> {
        // Readers such as Grafana do not block the writer.
        connection.pragma_update(None, "journal_mode", "WAL")?;
        connection.execute_batch(SCHEMA)?;
        let made: usize = connection.pragma_query_value(None, "user_version", |row| row.get(0))?;
        for (n, change) in CHANGES.iter().enumerate().skip(made) {
            let tx = connection.transaction()?;
            tx.execute_batch(change)?;
            tx.pragma_update(None, "user_version", n + 1)?;
            tx.commit()?;
        }
        Ok(Self(connection))
    }

    pub fn cursor(&self) -> Result<Option<String>> {
        self.0.query_row("SELECT cursor FROM reading ORDER BY seq DESC LIMIT 1", [], |row| row.get(0)).optional()
    }

    /// Goes past a message that cannot be used.
    pub fn skip(&mut self, cursor: &str, now: i64) -> Result<()> {
        read(&self.0, cursor, now).map(drop)
    }

    /// The oldest message that is not in its inbox yet.
    pub fn next_unposted(&self) -> Result<Option<Pending>> {
        self.0.query_row("SELECT seq, device, id, json FROM pending WHERE posted = 0 ORDER BY seq LIMIT 1", [], pending).optional()
    }

    /// The message is in the inbox, so the device can be rung.
    pub fn posted(&self, message: &Pending) -> Result<()> {
        self.0.execute("UPDATE pending SET posted = 1 WHERE seq = ?1", [message.seq]).map(drop)
    }

    /// The oldest message in its inbox that `device` did not take yet; those ntfy has dropped are forgotten.
    pub fn next_pending(&self, device: Device, now: i64) -> Result<Option<Pending>> {
        self.0.execute("DELETE FROM pending WHERE since < ?1", [now - KEPT_SECONDS])?;
        let query = "SELECT seq, device, id, json FROM pending WHERE device = ?1 AND posted = 1 ORDER BY seq LIMIT 1";
        self.0.query_row(query, [device.as_str()], pending).optional()
    }
}

fn pending(row: &rusqlite::Row) -> Result<Pending> {
    let device: String = row.get(1)?;
    let device = if device == Device::Phone.as_str() { Device::Phone } else { Device::Laptop };
    Ok(Pending { seq: row.get(0)?, device, id: row.get(2)?, json: row.get(3)? })
}

/// Queues a message for the inbox of `device`.
pub fn queue(tx: &Transaction, device: Device, id: &str, json: &str, now: i64) -> Result<()> {
    let insert = "INSERT INTO pending (device, id, json, since, posted) VALUES (?1, ?2, ?3, ?4, 0)";
    tx.execute(insert, params![device.as_str(), id, json, now]).map(drop)
}

/// Notes that ntfy's message `cursor` was read; false when it was before. ntfy counts in whole
/// seconds, so after a new connection it repeats the neighbours of the last message.
pub fn read(connection: &Connection, cursor: &str, now: i64) -> Result<bool> {
    // An hour more than ntfy keeps them, so that none can come back.
    connection.execute("DELETE FROM reading WHERE ts < ?1", [now - KEPT_SECONDS - 3600])?;
    connection.execute("DELETE FROM closed WHERE ts < ?1", [now - KEPT_SECONDS - 3600])?;
    let new = connection.execute("INSERT OR IGNORE INTO reading (cursor, ts) VALUES (?1, ?2)", params![cursor, now])?;
    Ok(new == 1)
}

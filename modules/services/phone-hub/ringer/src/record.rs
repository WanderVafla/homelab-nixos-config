//! Takes each message: writes the history, decides who gets it ([`routing`](crate::routing))
//! and queues it for their inboxes. One transaction per message, all or nothing.

use rusqlite::{OptionalExtension, Result, Transaction, params};
use serde_json::{Value, json};

use crate::archive::{Archive, Pending, queue, read};
use crate::envelope::{Content, Device, Envelope};
use crate::routing::{Mode, Showing, Situation, Urgency};
use crate::state::{self, Axis};
use crate::uuid;

/// One message as ntfy has it.
pub struct Arrival<'a> {
    /// ntfy's id.
    pub cursor: &'a str,
    pub json: &'a str,
    pub envelope: &'a Envelope,
}

impl Archive {
    /// Uses `default` until a device chose a mode; the devices hear of it once.
    pub fn start_routing(&mut self, default: Mode, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        if state::now(&tx, Axis::RoutingMode)?.is_none() {
            state::set(&tx, Axis::RoutingMode, default.as_str(), "nix-default", now)?;
            tell_mode(&tx, default, now)?;
        }
        tx.commit()
    }

    /// Archives a message and queues it for who should get it. One that was read before changes
    /// nothing. `follow_window`: see [`follow`].
    pub fn take(&mut self, arrival: &Arrival, follow_window: i64, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        if !read(&tx, arrival.cursor, now)? {
            return Ok(());
        }
        let before = state::situation(&tx)?;
        let envelope = arrival.envelope;
        if envelope.from == Device::Laptop {
            // It was not reachable, but it is.
            state::set(&tx, Axis::Online(Device::Laptop), "on", "hub", now)?;
        }
        let ts = envelope.created_at / 1000;
        match &envelope.content {
            Content::Notice { title, text, urgency, source } => {
                let source = if source.is_empty() { Device::Laptop.as_str() } else { source };
                if notification(&tx, envelope, [Some(source), None, Some(title), Some(text), Some(urgency)])? {
                    let (laptop, phone) = state::situation(&tx)?.notice(Urgency::of(urgency));
                    deliver(&tx, arrival, Device::Laptop, laptop, now)?;
                    deliver(&tx, arrival, Device::Phone, phone, now)?;
                }
            }
            Content::PhoneNotification { app, title, text, urgency } => {
                if notification(&tx, envelope, [Some(Device::Phone.as_str()), Some(app), Some(title), Some(text), Some(urgency)])? {
                    let laptop = state::situation(&tx)?.phone_notification(Urgency::of(urgency));
                    deliver(&tx, arrival, Device::Laptop, laptop, now)?;
                }
            }
            Content::Dismiss { id, key } => dismiss(&tx, arrival, id, key.is_some(), now)?,
            Content::Presence { presence, phone_only } => {
                state::set(&tx, Axis::Presence, presence, "daemon", ts)?;
                state::set(&tx, Axis::OnlyPhone, if *phone_only { "on" } else { "off" }, "daemon", ts)?;
            }
            Content::Dnd { dnd } => state::set(&tx, Axis::Dnd(envelope.from), dnd, changed_by(envelope.from), ts)?,
            Content::RoutingMode { mode } => match Mode::parse(mode) {
                Some(mode) => {
                    state::set(&tx, Axis::RoutingMode, mode.as_str(), if envelope.from == Device::Laptop { "widget" } else { "app" }, now)?;
                    tell_mode(&tx, mode, now)?;
                }
                None => eprintln!("message {} asks for an unknown routing mode", envelope.id),
            },
        }
        follow(&tx, before, follow_window, now)?;
        tx.commit()
    }

    /// Hands a message of a kind that is new here to the other device, which may know it.
    pub fn pass_on(&mut self, cursor: &str, id: &str, from: Device, json: &str, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        if read(&tx, cursor, now)? {
            queue(&tx, from.other(), id, json, now)?;
        }
        tx.commit()
    }

    /// `message` is taken from the queue: the device has it, or it or ntfy refused it for good.
    pub fn done(&mut self, message: &Pending, taken: bool, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        tx.execute("DELETE FROM pending WHERE seq = ?1", [message.seq])?;
        let device = message.device;
        let quiet = serde_json::from_str::<Value>(&message.json).is_ok_and(|envelope| envelope["quiet"] == true);
        let urgent = tx
            .query_row("SELECT urgency = 'urgent' FROM notifications WHERE id = ?1", [&message.id], |row| row.get::<_, Option<bool>>(0))
            .optional()?
            .flatten()
            .unwrap_or(false);
        let outcome = match taken {
            false => "failed",
            true if quiet => "history",
            true if !urgent && state::dnd_is_on(&tx, device)? => "shown_quiet_dnd",
            true => "shown",
        };
        tx.execute(
            "UPDATE deliveries SET outcome = ?3, via = COALESCE(via, 'ring'), delivered_at = ?4
             WHERE notification_id = ?1 AND device = ?2 AND outcome = 'queued'",
            params![message.id, device.as_str(), outcome, taken.then_some(now)],
        )?;
        if taken {
            state::set(&tx, Axis::Online(device), "on", "hub", now)?;
        }
        tx.commit()
    }

    /// `device` did not answer a ring. If this was the laptop, the user is not at it.
    pub fn offline(&mut self, device: Device, follow_window: i64, now: i64) -> Result<()> {
        let tx = self.0.transaction()?;
        let before = state::situation(&tx)?;
        state::set(&tx, Axis::Online(device), "off", "hub", now)?;
        follow(&tx, before, follow_window, now)?;
        tx.commit()
    }
}

fn changed_by(device: Device) -> &'static str {
    match device {
        Device::Laptop => "daemon",
        Device::Phone => "app",
    }
}

/// Archives a notice or a notification; returns whether someone still has to get it.
/// `fields`: source, app, title, body, urgency.
fn notification(tx: &Transaction, envelope: &Envelope, fields: [Option<&str>; 5]) -> Result<bool> {
    let ts = envelope.created_at / 1000;
    let [source, app, title, body, urgency] = fields;
    let delivery = if envelope.shown.is_empty() { "hub" } else { "direct" };
    let new = tx.execute(
        "INSERT OR IGNORE INTO notifications (id, ts, source, app, title, body, urgency, delivery,
             routing_mode, laptop_presence, laptop_dnd, laptop_only_phone, phone_dnd)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
        params![
            envelope.id,
            ts,
            source,
            app,
            title,
            body,
            urgency,
            delivery,
            state::at(tx, Axis::RoutingMode, ts)?,
            state::at(tx, Axis::Presence, ts)?,
            state::at(tx, Axis::Dnd(Device::Laptop), ts)?,
            state::at(tx, Axis::OnlyPhone, ts)?,
            state::at(tx, Axis::Dnd(Device::Phone), ts)?,
        ],
    )?;
    for device in &envelope.shown {
        // It may have been queued first, when ntfy took it but its answer came too late.
        tx.execute(
            "INSERT INTO deliveries (notification_id, device, outcome, via, delivered_at) VALUES (?1, ?2, 'shown', 'direct', ?3)
             ON CONFLICT DO UPDATE SET outcome = 'shown', via = 'direct', delivered_at = ?3 WHERE outcome IN ('queued', 'not_routed')",
            params![envelope.id, device.as_str(), ts],
        )?;
    }
    let closed: Option<i64> = tx.query_row("SELECT ts FROM closed WHERE id = ?1", [&envelope.id], |row| row.get(0)).optional()?;
    Ok(new == 1 && envelope.shown.is_empty() && closed.is_none())
}

/// Queues the message for `device` and notes what became of it.
fn deliver(tx: &Transaction, arrival: &Arrival, device: Device, showing: Showing, now: i64) -> Result<()> {
    let id = &arrival.envelope.id;
    match showing {
        Showing::Shows => queue(tx, device, id, arrival.json, now)?,
        Showing::Quiet => queue(tx, device, id, &quiet(arrival.json), now)?,
        Showing::Nothing => {}
    }
    let outcome = if showing == Showing::Nothing { "not_routed" } else { "queued" };
    let insert = "INSERT OR IGNORE INTO deliveries (notification_id, device, outcome) VALUES (?1, ?2, ?3)";
    tx.execute(insert, params![id, device.as_str(), outcome]).map(drop)
}

/// The envelope, marked as only for the history.
fn quiet(json: &str) -> String {
    let mut envelope: Value = serde_json::from_str(json).expect("it was parsed before");
    envelope["quiet"] = true.into();
    envelope.to_string()
}

/// Notes who closed the message and closes it on the other device, if that has it.
fn dismiss(tx: &Transaction, arrival: &Arrival, id: &str, of_phone: bool, now: i64) -> Result<()> {
    let envelope = arrival.envelope;
    tx.execute("INSERT OR IGNORE INTO closed (id, ts) VALUES (?1, ?2)", params![id, now])?;
    tx.execute(
        "UPDATE deliveries SET dismissed_at = ?2, dismissed_on = ?3
         WHERE notification_id = ?1 AND dismissed_at IS NULL AND outcome <> 'not_routed'",
        params![id, envelope.created_at / 1000, envelope.from.as_str()],
    )?;
    let other = envelope.from.other();
    if envelope.shown.contains(&other) {
        return Ok(());
    }
    let query = "SELECT EXISTS (SELECT 1 FROM deliveries WHERE notification_id = ?1 AND device = ?2 AND outcome NOT IN ('not_routed', 'failed'))";
    let has_it: bool = tx.query_row(query, params![id, other.as_str()], |row| row.get(0))?;
    // The phone always has its own notifications; the archive has no delivery for them.
    if has_it || of_phone && other == Device::Phone {
        queue(tx, other, &envelope.id, arrival.json, now)?;
    }
    Ok(())
}

/// Tells both devices which mode is in use.
fn tell_mode(tx: &Transaction, mode: Mode, now: i64) -> Result<()> {
    let id = uuid::random();
    let body = json!({ "mode": mode.as_str() });
    let envelope = json!({ "id": id, "kind": "routing-mode", "from": "hub", "created_at": now * 1000, "body": body }).to_string();
    queue(tx, Device::Laptop, &id, &envelope, now)?;
    queue(tx, Device::Phone, &id, &envelope, now)
}

/// When the user has just left the laptop, the phone gets the `normal` notices of the last
/// `window` seconds that went to the laptop and that nobody closed.
fn follow(tx: &Transaction, before: Situation, window: i64, now: i64) -> Result<()> {
    let after = state::situation(tx)?;
    if after.mode != Mode::WhereIAm || !before.here || after.here {
        return Ok(());
    }
    let mut query = tx.prepare(
        "SELECT n.id, n.ts, n.source, n.title, n.body FROM notifications n
         JOIN deliveries l ON l.notification_id = n.id AND l.device = 'laptop'
         LEFT JOIN deliveries p ON p.notification_id = n.id AND p.device = 'phone'
         WHERE n.ts > ?1 AND n.app IS NULL AND n.urgency = 'normal'
             AND l.outcome IN ('queued', 'shown', 'shown_quiet_dnd') AND l.dismissed_at IS NULL
             AND COALESCE(p.outcome, 'not_routed') = 'not_routed'
         ORDER BY n.ts, n.rowid",
    )?;
    let notices: Vec<(String, String)> = query.query_map([now - window], |row| {
        let (id, ts, source): (String, i64, String) = (row.get(0)?, row.get(1)?, row.get(2)?);
        let source = if source == Device::Laptop.as_str() { String::new() } else { source };
        let created_at = ts * 1000;
        let body = json!({
            "id": id, "title": row.get::<_, String>(3)?, "text": row.get::<_, String>(4)?,
            "urgency": "normal", "source": source, "created_at": created_at,
        });
        let envelope = json!({ "id": id, "kind": "notice", "from": "laptop", "created_at": created_at, "body": body });
        Ok((id, envelope.to_string()))
    })?.collect::<Result<_>>()?;
    for (id, json) in notices {
        queue(tx, Device::Phone, &id, &json, now)?;
        tx.execute(
            "INSERT INTO deliveries (notification_id, device, outcome, via) VALUES (?1, 'phone', 'queued', 'follow')
             ON CONFLICT DO UPDATE SET outcome = 'queued', via = 'follow'",
            [&id],
        )?;
    }
    Ok(())
}

#[cfg(test)]
#[path = "record_tests.rs"]
mod tests;

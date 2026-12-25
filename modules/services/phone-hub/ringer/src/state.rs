//! The state of the devices and of the routing, one row per change.

use rusqlite::{Connection, OptionalExtension, Result, params};

use crate::envelope::Device;
use crate::routing::{Mode, Situation};

/// The "device" of what belongs to the whole system.
const SYSTEM: &str = "system";

/// One thing that can change on its own.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Axis {
    Presence,
    OnlyPhone,
    Dnd(Device),
    /// Whether the device answered the last ring.
    Online(Device),
    RoutingMode,
}

impl Axis {
    fn names(self) -> (&'static str, &'static str) {
        match self {
            Self::Presence => (Device::Laptop.as_str(), "presence"),
            Self::OnlyPhone => (Device::Laptop.as_str(), "only_phone"),
            Self::Dnd(device) => (device.as_str(), "dnd"),
            Self::Online(device) => (device.as_str(), "online"),
            Self::RoutingMode => (SYSTEM, "routing_mode"),
        }
    }
}

/// Adds a row only when the value changed.
pub fn set(connection: &Connection, axis: Axis, value: &str, changed_by: &str, ts: i64) -> Result<()> {
    if at(connection, axis, ts)?.as_deref() == Some(value) {
        return Ok(());
    }
    let (device, name) = axis.names();
    connection.execute("INSERT INTO state_events VALUES (?1, ?2, ?3, ?4, ?5)", params![ts, device, name, value, changed_by]).map(drop)
}

/// The value at the time `ts`.
pub fn at(connection: &Connection, axis: Axis, ts: i64) -> Result<Option<String>> {
    let (device, name) = axis.names();
    let query = "SELECT value FROM state_events WHERE device = ?1 AND axis = ?2 AND ts <= ?3 ORDER BY ts DESC, rowid DESC LIMIT 1";
    connection.query_row(query, params![device, name, ts], |row| row.get(0)).optional()
}

/// The latest value.
pub fn now(connection: &Connection, axis: Axis) -> Result<Option<String>> {
    at(connection, axis, i64::MAX)
}

pub fn situation(connection: &Connection) -> Result<Situation> {
    let is = |axis, value: &str| Ok::<_, rusqlite::Error>(now(connection, axis)?.as_deref() == Some(value));
    let phone_only = is(Axis::OnlyPhone, "on")?;
    let here = is(Axis::Presence, "active")? && !phone_only && !is(Axis::Online(Device::Laptop), "off")?;
    let mode = now(connection, Axis::RoutingMode)?.and_then(|name| Mode::parse(&name)).unwrap_or_default();
    Ok(Situation { mode, here, phone_only })
}

pub fn dnd_is_on(connection: &Connection, device: Device) -> Result<bool> {
    Ok(now(connection, Axis::Dnd(device))?.is_some_and(|dnd| dnd != "off"))
}

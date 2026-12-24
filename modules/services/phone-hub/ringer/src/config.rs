//! Settings from the environment. The secrets come from an `EnvironmentFile`.

use std::env;
use std::path::PathBuf;

use crate::envelope::Device;

pub struct Config {
    /// `host:port` of ntfy.
    pub ntfy: String,
    pub ntfy_token: String,
    /// The SQLite database.
    pub archive: PathBuf,
    pub receivers: Vec<Receiver>,
}

/// A device that can be rung.
pub struct Receiver {
    pub device: Device,
    /// `host:port` of its HTTP server.
    pub address: String,
    pub token: String,
}

impl Config {
    pub fn from_env() -> Result<Self, String> {
        let get = |name: &str| match env::var(name) {
            Ok(value) if !value.trim().is_empty() => Ok(value.trim().to_string()),
            _ => Err(format!("{name} is not set")),
        };
        let receiver = |device, prefix: &str| {
            Ok::<_, String>(Receiver { device, address: get(&format!("{prefix}_ADDRESS"))?, token: get(&format!("{prefix}_RING_TOKEN"))? })
        };
        Ok(Self {
            ntfy: get("NTFY_ADDRESS")?,
            ntfy_token: get("NTFY_TOKEN")?,
            archive: get("ARCHIVE")?.into(),
            receivers: vec![receiver(Device::Phone, "PHONE")?, receiver(Device::Laptop, "LAPTOP")?],
        })
    }
}

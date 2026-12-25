//! Settings from the environment. The secrets come from an `EnvironmentFile`.

use std::env;
use std::path::PathBuf;

use crate::routing::Mode;

use crate::envelope::Device;

pub struct Config {
    /// `host:port` of ntfy.
    pub ntfy: String,
    pub ntfy_token: String,
    /// The SQLite database.
    pub archive: PathBuf,
    pub receivers: Vec<Receiver>,
    /// Used until the user chooses another one on a device.
    pub routing_mode: Mode,
    /// How old a notice may be that moves to the phone when the user leaves the laptop, in seconds.
    pub follow_window: i64,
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
            routing_mode: Mode::parse(&get("ROUTING_MODE")?).ok_or("ROUTING_MODE is not a routing mode")?,
            follow_window: seconds(&get("FOLLOW_WINDOW")?).ok_or("FOLLOW_WINDOW is not a time such as 15m")?,
            receivers: vec![receiver(Device::Phone, "PHONE")?, receiver(Device::Laptop, "LAPTOP")?],
        })
    }
}

/// `0`, or a number with `s`, `m` or `h`.
fn seconds(text: &str) -> Option<i64> {
    if text == "0" {
        return Some(0);
    }
    let factor = match text.chars().last()? {
        's' => 1,
        'm' => 60,
        'h' => 3600,
        _ => return None,
    };
    text[..text.len() - 1].parse::<u32>().ok().map(|number| i64::from(number) * factor)
}

#[cfg(test)]
mod tests {
    use super::seconds;

    #[test]
    fn a_time_has_a_unit() {
        assert_eq!(["0", "90s", "15m", "2h"].map(seconds), [Some(0), Some(90), Some(900), Some(7200)]);
        assert_eq!(["", "15", "m", "-1m", "1d", "é"].map(seconds), [None; 6]);
    }
}

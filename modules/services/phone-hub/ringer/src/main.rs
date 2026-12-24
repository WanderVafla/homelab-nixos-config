//! Reads every message that arrives in ntfy, archives it and delivers ("rings") it to
//! the device it is for. ntfy itself keeps the messages for devices that are offline;
//! they fetch what they missed on their own.
//!
//! - [`subscription`] reads ntfy and gives each line to [`intake`];
//! - [`intake`] writes to the [`archive`] and wakes the [`bell`] of the device;
//! - [`bell`] posts to the device, and again later when it is offline ([`backoff`]).
//!
//! Invariants:
//! - a message is archived once, however often ntfy or a sender repeats it;
//! - after a restart it goes on where it stopped, for reading and for ringing;
//! - a message that cannot be read never stops the ones behind it.

mod archive;
mod backoff;
mod bell;
mod config;
mod envelope;
mod http;
mod intake;
mod subscription;

use std::process::ExitCode;
use std::sync::{Arc, Mutex};

use archive::Archive;
use config::Config;
use intake::Intake;

fn main() -> ExitCode {
    match run() {
        Ok(never) => never,
        Err(e) => {
            eprintln!("{e}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<ExitCode, String> {
    let config = Config::from_env()?;
    let archive = Archive::open(&config.archive).map_err(|e| format!("cannot open {}: {e}", config.archive.display()))?;
    let archive = Arc::new(Mutex::new(archive));
    let bells = config.receivers.into_iter().map(|receiver| bell::spawn(archive.clone(), receiver)).collect();
    let mut intake = Intake::new(archive, bells);
    subscription::follow(&config.ntfy, &config.ntfy_token, &mut intake)
}

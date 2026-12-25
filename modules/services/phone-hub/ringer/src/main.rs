//! Reads every message that arrives in ntfy's topic `incoming`, archives it, decides which
//! devices get it, puts it into their inboxes (a topic per device) and "rings" them with it.
//! ntfy keeps an inbox for a device that is offline; it fetches what it missed on its own.
//!
//! - [`subscription`] reads ntfy and gives each line to [`intake`];
//! - [`record`] writes the message to the [`archive`], decides by [`routing`] and the
//!   [`state`] of the devices, and queues it;
//! - [`office`] posts what is queued into the inboxes and wakes the [`bell`] of the device;
//! - [`bell`] posts to the device, and again later when it is offline ([`backoff`]).
//!
//! Invariants:
//! - a message is archived once, however often ntfy or a sender repeats it;
//! - after a restart it goes on where it stopped, for reading and for ringing;
//! - a message is in the inbox before the device is rung with it;
//! - a message that cannot be read never stops the ones behind it;
//! - a message that was closed does not show, even if it comes after its dismissal.

mod archive;
mod backoff;
mod bell;
mod config;
mod envelope;
mod http;
mod intake;
mod office;
mod record;
mod routing;
mod state;
mod subscription;
mod uuid;

use std::process::ExitCode;
use std::sync::mpsc;
use std::sync::{Arc, Mutex};

use archive::Archive;
use config::Config;
use intake::{Intake, now};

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
    let mut archive = Archive::open(&config.archive).map_err(|e| format!("cannot open {}: {e}", config.archive.display()))?;
    archive.start_routing(config.routing_mode, now()).map_err(|e| format!("cannot save the routing mode: {e}"))?;
    let archive = Arc::new(Mutex::new(archive));
    let (office, wakes) = mpsc::channel();
    // What waited before a restart.
    let _ = office.send(());
    let follow_window = config.follow_window;
    let bells = config.receivers.into_iter().map(|receiver| {
        let (archive, office) = (archive.clone(), office.clone());
        let left = {
            let archive = archive.clone();
            move |device| {
                if let Err(e) = archive.lock().unwrap().offline(device, follow_window, now()) {
                    eprintln!("cannot note that the {} is offline: {e}", device.as_str());
                }
                let _ = office.send(());
            }
        };
        bell::spawn(archive, receiver, left)
    });
    office::spawn(archive.clone(), config.ntfy.clone(), config.ntfy_token.clone(), bells.collect(), wakes);
    let mut intake = Intake::new(archive, follow_window, office);
    subscription::follow(&config.ntfy, &config.ntfy_token, &mut intake)
}

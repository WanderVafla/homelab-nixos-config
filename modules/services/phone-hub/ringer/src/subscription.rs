//! Keeps one connection to ntfy open and reads what arrives.

use std::io::BufRead;
use std::thread;
use std::time::Duration;

use crate::http;
use crate::intake::Intake;

const TOPICS: &str = "phone,laptop,archive";

/// ntfy sends a keepalive every 45 s, so a longer silence means a dead connection.
const SILENCE: Duration = Duration::from_secs(120);
const RECONNECT_DELAY: Duration = Duration::from_secs(5);

/// Reads until the archive fails; that error ends the program, and systemd starts it again.
pub fn follow<T>(ntfy: &str, token: &str, intake: &mut Intake) -> Result<T, String> {
    let mut quiet = false;
    loop {
        // The cursor is read each time, so nothing is lost or repeated between two connections.
        let since = intake.cursor()?.unwrap_or_else(|| "all".into());
        match http::stream(ntfy, &format!("/{TOPICS}/json?since={since}"), token, SILENCE) {
            Ok(stream) => {
                eprintln!("reading from ntfy");
                quiet = false;
                for line in stream.lines() {
                    match line {
                        Ok(line) => intake.take(&line)?,
                        Err(_) => break,
                    }
                }
            }
            // Once is enough for a long outage.
            Err(e) if !quiet => {
                eprintln!("cannot read from ntfy: {e}");
                quiet = true;
            }
            Err(_) => {}
        }
        thread::sleep(RECONNECT_DELAY);
    }
}

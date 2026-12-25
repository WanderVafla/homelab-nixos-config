//! Takes each line that ntfy sends.

use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Deserialize;

use crate::archive::Archive;
use crate::envelope::{Envelope, Unreadable};
use crate::record::Arrival;

/// A line of ntfy's stream, as far as it matters here.
#[derive(Deserialize)]
struct Event {
    id: String,
    event: String,
    #[serde(default)]
    message: String,
}

pub struct Intake {
    archive: Arc<Mutex<Archive>>,
    follow_window: i64,
    /// Wakes the office, which posts what was queued.
    office: Sender<()>,
}

impl Intake {
    pub fn new(archive: Arc<Mutex<Archive>>, follow_window: i64, office: Sender<()>) -> Self {
        Self { archive, follow_window, office }
    }

    /// ntfy's id of the last message that was taken.
    pub fn cursor(&self) -> Result<Option<String>, String> {
        self.archive.lock().unwrap().cursor().map_err(|e| format!("cannot read the archive: {e}"))
    }

    /// An error means that the archive does not work, so reading on would lose messages.
    pub fn take(&mut self, line: &str) -> Result<(), String> {
        let Ok(event) = serde_json::from_str::<Event>(line) else {
            eprintln!("ntfy sent a line that is not JSON");
            return Ok(());
        };
        // The others are "open" and "keepalive".
        if event.event != "message" {
            return Ok(());
        }
        let json = &event.message;
        let mut archive = self.archive.lock().unwrap();
        match Envelope::parse(json) {
            Ok(envelope) => archive.take(&Arrival { cursor: &event.id, json, envelope: &envelope }, self.follow_window, now()),
            Err(Unreadable::UnknownKind { id, from }) => archive.pass_on(&event.id, &id, from, json, now()),
            Err(Unreadable::Invalid(e)) => {
                eprintln!("message {} is skipped: {e}", event.id);
                archive.skip(&event.id, now())
            }
        }
        .map_err(|e| format!("cannot archive message {}: {e}", event.id))?;
        let _ = self.office.send(());
        Ok(())
    }
}

/// Unix time in seconds.
pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|t| t.as_secs() as i64).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;

    use super::*;
    use crate::envelope::Device;

    fn line(id: &str, message: &str) -> String {
        serde_json::json!({ "id": id, "event": "message", "topic": "incoming", "message": message }).to_string()
    }

    #[test]
    fn every_message_moves_the_cursor_and_only_good_ones_wait() {
        let archive = Arc::new(Mutex::new(Archive::in_memory()));
        let (office, _wakes) = mpsc::channel();
        let mut intake = Intake::new(archive.clone(), 0, office);
        let waiting = || archive.lock().unwrap().next_unposted().unwrap();
        intake.take("not json").unwrap();
        intake.take(r#"{"id":"0","event":"keepalive","topic":"incoming"}"#).unwrap();
        assert_eq!(intake.cursor().unwrap(), None);
        intake.take(&line("1", "hi")).unwrap();
        assert_eq!((intake.cursor().unwrap().as_deref(), waiting()), (Some("1"), None));
        // The other device may know a kind that is new here.
        let unknown = include_str!("../examples/unknown-kind.json");
        intake.take(&line("2", unknown)).unwrap();
        let passed = waiting().unwrap();
        assert_eq!((intake.cursor().unwrap().as_deref(), passed.device, passed.json.as_str()), (Some("2"), Device::Phone, unknown));
    }
}

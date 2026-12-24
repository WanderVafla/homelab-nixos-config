//! Takes each line that ntfy sends.

use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Deserialize;

use crate::archive::{Archive, Arrival};
use crate::bell::Bell;
use crate::envelope::{Device, Envelope, Unreadable};

/// A line of ntfy's stream, as far as it matters here.
#[derive(Deserialize)]
struct Event {
    id: String,
    event: String,
    #[serde(default)]
    topic: String,
    #[serde(default)]
    message: String,
}

pub struct Intake {
    archive: Arc<Mutex<Archive>>,
    bells: Vec<Bell>,
}

impl Intake {
    pub fn new(archive: Arc<Mutex<Archive>>, bells: Vec<Bell>) -> Self {
        Self { archive, bells }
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
        let parsed = Envelope::parse(&event.message);
        let mut archive = self.archive.lock().unwrap();
        let envelope = match &parsed {
            Err(Unreadable::Invalid(e)) => {
                eprintln!("message {} in {} is skipped: {e}", event.id, event.topic);
                return archive.skip(&event.id, now()).map_err(|e| e.to_string());
            }
            Err(Unreadable::UnknownKind) => None,
            Ok(envelope) => Some(envelope),
        };
        let arrival = Arrival { cursor: &event.id, topic: &event.topic, json: &event.message, envelope };
        archive.take(&arrival, now()).map_err(|e| format!("cannot archive message {}: {e}", event.id))?;
        drop(archive);
        let receiver = Device::of_topic(&event.topic);
        self.bells.iter().filter(|bell| Some(bell.device) == receiver).for_each(Bell::wake);
        Ok(())
    }
}

/// Unix time in seconds.
pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|t| t.as_secs() as i64).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(id: &str, topic: &str, message: &str) -> String {
        serde_json::json!({ "id": id, "event": "message", "topic": topic, "message": message }).to_string()
    }

    #[test]
    fn every_message_moves_the_cursor_and_only_good_ones_wait() {
        let archive = Arc::new(Mutex::new(Archive::in_memory()));
        let mut intake = Intake::new(archive.clone(), Vec::new());
        let waiting = || archive.lock().unwrap().next_pending(Device::Phone, now()).unwrap();
        intake.take("not json").unwrap();
        intake.take(r#"{"id":"0","event":"keepalive","topic":"phone"}"#).unwrap();
        assert_eq!(intake.cursor().unwrap(), None);
        intake.take(&line("1", "phone", "hi")).unwrap();
        assert_eq!((intake.cursor().unwrap().as_deref(), waiting()), (Some("1"), None));
        // The device may know a kind that is new here.
        let unknown = include_str!("../examples/unknown-kind.json");
        intake.take(&line("2", "phone", unknown)).unwrap();
        assert_eq!((intake.cursor().unwrap().as_deref(), waiting().unwrap().json.as_str()), (Some("2"), unknown));
    }
}

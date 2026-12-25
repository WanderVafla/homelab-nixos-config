//! Rings one device for everything that waits for it, in order.

use std::sync::mpsc::{self, Receiver as Events, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Instant;

use crate::archive::{Archive, Pending};
use crate::backoff::Backoff;
use crate::config::Receiver;
use crate::envelope::Device;
use crate::http;
use crate::intake::now;

/// Wakes the thread that rings a device.
pub struct Bell {
    pub device: Device,
    wake: Sender<()>,
}

impl Bell {
    pub fn wake(&self) {
        let _ = self.wake.send(());
    }
}

/// What a device answered.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Answer {
    Taken,
    /// It will never take this message.
    Refused,
    Offline,
}

impl Answer {
    fn of(result: Result<u16, String>) -> Self {
        match result {
            Ok(200..=299) => Self::Taken,
            Ok(400..=499) => Self::Refused,
            _ => Self::Offline,
        }
    }
}

/// `left` is called when the device does not answer.
pub fn spawn(archive: Arc<Mutex<Archive>>, receiver: Receiver, left: impl Fn(Device) + Send + 'static) -> Bell {
    let (wake, events) = mpsc::channel();
    let device = receiver.device;
    // What waited before a restart.
    let _ = wake.send(());
    thread::spawn(move || {
        let ring = |message: &Pending| {
            let answer = http::post(&receiver.address, "/ring", &receiver.token, &message.json);
            if let Ok(status @ 400..=499) = answer {
                eprintln!("the {} refused message {} with {status}", device.as_str(), message.id);
            }
            Answer::of(answer)
        };
        follow(&events, || {
            let empty = empty(&archive, device, &ring);
            if !empty {
                left(device);
            }
            empty
        });
    });
    Bell { device, wake }
}

/// Calls `empty` for every event, and again after a pause while it returns false.
fn follow(events: &Events<()>, empty: impl Fn() -> bool) {
    let mut backoff = Backoff::default();
    let mut again: Option<Instant> = None;
    loop {
        let event = match again {
            None => events.recv().map_err(|_| RecvTimeoutError::Disconnected),
            Some(at) => events.recv_timeout(at.saturating_duration_since(Instant::now())),
        };
        let retry = event == Err(RecvTimeoutError::Timeout);
        if event == Err(RecvTimeoutError::Disconnected) {
            return;
        }
        while events.try_recv().is_ok() {}
        if empty() {
            backoff.reset();
            again = None;
        } else if retry || again.is_none() {
            // A new message is one more try, but it does not use up the attempts.
            again = backoff.failed().map(|pause| Instant::now() + pause);
        }
    }
}

/// Rings until nothing waits (true) or the device is offline (false).
fn empty(archive: &Mutex<Archive>, device: Device, ring: &dyn Fn(&Pending) -> Answer) -> bool {
    loop {
        // The lock is not held while the device is asked.
        let next = archive.lock().unwrap().next_pending(device, now());
        let message = match next {
            Ok(Some(message)) => message,
            Ok(None) => return true,
            Err(e) => {
                eprintln!("cannot read what waits for the {}: {e}", device.as_str());
                return false;
            }
        };
        let answer = ring(&message);
        if answer == Answer::Offline {
            return false;
        }
        if let Err(e) = archive.lock().unwrap().done(&message, answer == Answer::Taken, now()) {
            eprintln!("cannot note the delivery of {}: {e}", message.id);
            return false;
        }
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use super::*;
    use crate::envelope::Envelope;
    use crate::record::Arrival;

    fn archive_with(ids: &[&str]) -> Mutex<Archive> {
        let mut archive = Archive::in_memory();
        for id in ids {
            let json = format!(r#"{{"id":"{id}","kind":"notice","from":"laptop","created_at":1000,"body":{{"title":"Hi"}}}}"#);
            let envelope = Envelope::parse(&json).unwrap();
            // Nothing is known about the laptop, so the notices go to the phone.
            archive.take(&Arrival { cursor: id, json: &json, envelope: &envelope }, 0, now()).unwrap();
            let waiting = archive.next_unposted().unwrap().unwrap();
            archive.posted(&waiting).unwrap();
        }
        Mutex::new(archive)
    }

    #[test]
    fn messages_are_rung_in_order_and_a_refused_one_blocks_nothing() {
        let archive = archive_with(&["a", "b", "c"]);
        let rung = RefCell::new(Vec::new());
        let ring = |message: &Pending| {
            rung.borrow_mut().push(message.id.clone());
            if message.id == "a" { Answer::Refused } else { Answer::Taken }
        };
        assert!(empty(&archive, Device::Phone, &ring));
        assert_eq!(*rung.borrow(), ["a", "b", "c"]);
        assert!(empty(&archive, Device::Phone, &|_| panic!("nothing waits")));
    }

    #[test]
    fn an_offline_device_is_asked_once_and_keeps_its_messages() {
        let archive = archive_with(&["a", "b"]);
        let asked = RefCell::new(0);
        assert!(!empty(&archive, Device::Phone, &|_| {
            *asked.borrow_mut() += 1;
            Answer::Offline
        }));
        assert_eq!(*asked.borrow(), 1);
        assert_eq!(archive.lock().unwrap().next_pending(Device::Phone, now()).unwrap().unwrap().id, "a");
    }

    #[test]
    fn a_new_message_is_a_reason_to_try_at_once() {
        let (wake, events) = mpsc::channel();
        let (called, calls) = mpsc::channel();
        thread::spawn(move || follow(&events, || called.send(()).is_err()));
        for _ in 0..3 {
            wake.send(()).unwrap();
            // Long before the first pause of 15 s is over.
            calls.recv_timeout(std::time::Duration::from_secs(5)).unwrap();
        }
    }

    #[test]
    fn answers_are_sorted() {
        assert_eq!(Answer::of(Ok(204)), Answer::Taken);
        assert_eq!(Answer::of(Ok(403)), Answer::Refused);
        assert_eq!(Answer::of(Ok(503)), Answer::Offline);
        assert_eq!(Answer::of(Err("no route".into())), Answer::Offline);
    }
}

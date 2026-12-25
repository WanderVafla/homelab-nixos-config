//! Puts what waits into the inboxes in ntfy, in order, and wakes the bells.

use std::sync::mpsc::{Receiver as Events, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use crate::archive::{Archive, Pending};
use crate::bell::Bell;
use crate::http;
use crate::intake::now;

/// ntfy runs on the same machine, so it is back soon.
const RETRY: Duration = Duration::from_secs(5);

/// Looks for messages after every event of `wake`.
pub fn spawn(archive: Arc<Mutex<Archive>>, ntfy: String, token: String, bells: Vec<Bell>, wake: Events<()>) {
    thread::spawn(move || {
        let post = |message: &Pending| http::post(&ntfy, &format!("/{}", message.device.as_str()), &token, &message.json);
        let mut failed = false;
        loop {
            let event = if failed { wake.recv_timeout(RETRY) } else { wake.recv().map_err(|_| RecvTimeoutError::Disconnected) };
            if event == Err(RecvTimeoutError::Disconnected) {
                return;
            }
            while wake.try_recv().is_ok() {}
            let result = empty(&archive, &post, &bells);
            if let (Err(e), false) = (&result, failed) {
                eprintln!("cannot fill the inboxes: {e}");
            }
            failed = result.is_err();
        }
    });
}

/// Posts until nothing waits; an error means that it has to be tried again.
fn empty(archive: &Mutex<Archive>, post: &dyn Fn(&Pending) -> Result<u16, String>, bells: &[Bell]) -> Result<(), String> {
    loop {
        // The lock is not held while ntfy is asked.
        let next = archive.lock().unwrap().next_unposted().map_err(|e| e.to_string())?;
        let Some(message) = next else {
            return Ok(());
        };
        let status = post(&message)?;
        let mut archive = archive.lock().unwrap();
        match status {
            200..=299 => archive.posted(&message),
            // Too long, or not text: it would block the others for good.
            400 | 413 => {
                eprintln!("ntfy refused message {} for the {} with {status}", message.id, message.device.as_str());
                archive.done(&message, false, now())
            }
            _ => return Err(format!("ntfy answered {status}")),
        }
        .map_err(|e| e.to_string())?;
        drop(archive);
        bells.iter().filter(|bell| bell.device == message.device).for_each(Bell::wake);
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use super::*;
    use crate::envelope::Device;
    use crate::routing::Mode;

    #[test]
    fn everything_is_posted_once_and_a_failure_loses_nothing() {
        let archive = Mutex::new(Archive::in_memory());
        // Tells both devices.
        archive.lock().unwrap().start_routing(Mode::Everywhere, now()).unwrap();
        let posted = RefCell::new(Vec::new());
        let answers = RefCell::new(vec![Ok(200), Ok(500), Err("no answer".to_string())]);
        let post = |message: &Pending| {
            let answer = answers.borrow_mut().pop().unwrap_or(Ok(200));
            if answer == Ok(200) {
                posted.borrow_mut().push(message.device);
            }
            answer
        };
        assert!(empty(&archive, &post, &[]).is_err());
        assert!(empty(&archive, &post, &[]).is_err());
        assert_eq!(archive.lock().unwrap().next_pending(Device::Laptop, now()).unwrap(), None, "not rung before it is posted");
        assert_eq!(empty(&archive, &post, &[]), Ok(()));
        assert_eq!(*posted.borrow(), [Device::Laptop, Device::Phone]);
        assert!(archive.lock().unwrap().next_pending(Device::Laptop, now()).unwrap().is_some());
    }

    #[test]
    fn a_refused_message_blocks_nothing() {
        let archive = Mutex::new(Archive::in_memory());
        archive.lock().unwrap().start_routing(Mode::Everywhere, now()).unwrap();
        let post = |message: &Pending| Ok(if message.device == Device::Laptop { 413 } else { 200 });
        assert_eq!(empty(&archive, &post, &[]), Ok(()));
        let archive = archive.lock().unwrap();
        assert_eq!(archive.next_pending(Device::Laptop, now()).unwrap(), None);
        assert!(archive.next_pending(Device::Phone, now()).unwrap().is_some());
    }
}

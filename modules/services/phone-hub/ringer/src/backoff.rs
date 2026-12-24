//! When to ring an offline device again: pure, no I/O.

use std::time::Duration;

const FIRST: Duration = Duration::from_secs(15);
const LONGEST: Duration = Duration::from_secs(2 * 60 * 60);
/// About 4 hours. After that only a new message is a reason to ring: the device
/// fetches what it missed as soon as it is online.
const ATTEMPTS: u32 = 10;

#[derive(Default)]
pub struct Backoff {
    failures: u32,
}

impl Backoff {
    /// The pause after one more failure; `None` when the attempts are used up.
    pub fn failed(&mut self) -> Option<Duration> {
        let pause = FIRST * 2u32.pow(self.failures.min(ATTEMPTS));
        self.failures += 1;
        (self.failures <= ATTEMPTS).then_some(pause.min(LONGEST))
    }

    pub fn reset(&mut self) {
        self.failures = 0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_pause_doubles_up_to_two_hours_and_then_ends() {
        let mut backoff = Backoff::default();
        let pauses: Vec<u64> = std::iter::from_fn(|| backoff.failed()).map(|pause| pause.as_secs()).collect();
        assert_eq!(pauses, [15, 30, 60, 120, 240, 480, 960, 1920, 3840, 7200]);
        assert_eq!(backoff.failed(), None);
        backoff.reset();
        assert_eq!(backoff.failed(), Some(FIRST));
    }
}

//! Which device shows a message: pure, no I/O. The sender follows the same rules while the
//! hub does not answer, so change both together.

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    WhereIAm,
    Everywhere,
    ArchiveOnly,
}

impl Mode {
    pub fn parse(name: &str) -> Option<Self> {
        [Self::WhereIAm, Self::Everywhere, Self::ArchiveOnly].into_iter().find(|mode| mode.as_str() == name)
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::WhereIAm => "where-i-am",
            Self::Everywhere => "everywhere",
            Self::ArchiveOnly => "archive-only",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Urgency {
    Low,
    Normal,
    Urgent,
}

impl Urgency {
    /// A newer sender may know more names.
    pub fn of(name: &str) -> Self {
        match name {
            "low" => Self::Low,
            "urgent" => Self::Urgent,
            _ => Self::Normal,
        }
    }
}

/// What the decision depends on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Situation {
    pub mode: Mode,
    /// The user is at the laptop, "phone only" is off and the laptop answers.
    pub here: bool,
    pub phone_only: bool,
}

/// What one device does with a message.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Showing {
    Shows,
    /// Only into its history.
    Quiet,
    Nothing,
}

impl Situation {
    /// A notice from a program on the laptop: what the laptop and the phone do.
    pub fn notice(self, urgency: Urgency) -> (Showing, Showing) {
        let (laptop, phone) = match (urgency, self.mode) {
            (Urgency::Urgent, _) => (true, true),
            (Urgency::Low, _) | (_, Mode::ArchiveOnly) => (false, false),
            (_, Mode::Everywhere) => (!self.phone_only, true),
            (_, Mode::WhereIAm) => (self.here, !self.here),
        };
        let showing = |shows| if shows { Showing::Shows } else { Showing::Nothing };
        (showing(laptop), showing(phone))
    }

    /// A notification of the phone: what the laptop does.
    pub fn phone_notification(self, urgency: Urgency) -> Showing {
        let shows = match (urgency, self.mode) {
            (Urgency::Urgent, _) => true,
            (Urgency::Low, _) | (_, Mode::ArchiveOnly) => return Showing::Nothing,
            (_, Mode::Everywhere) => !self.phone_only,
            (_, Mode::WhereIAm) => self.here,
        };
        if shows { Showing::Shows } else { Showing::Quiet }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Mode::{ArchiveOnly, Everywhere, WhereIAm};
    use Showing::{Nothing, Quiet, Shows};

    const HERE: (bool, bool) = (true, false);
    const AWAY: (bool, bool) = (false, false);
    const PHONE_ONLY: (bool, bool) = (false, true);

    #[test]
    fn every_mode_and_place() {
        for (mode, (here, phone_only), notice, copy) in [
            (Everywhere, HERE, (Shows, Shows), Shows),
            (Everywhere, AWAY, (Shows, Shows), Shows),
            (Everywhere, PHONE_ONLY, (Nothing, Shows), Quiet),
            (WhereIAm, HERE, (Shows, Nothing), Shows),
            (WhereIAm, AWAY, (Nothing, Shows), Quiet),
            (WhereIAm, PHONE_ONLY, (Nothing, Shows), Quiet),
            (ArchiveOnly, HERE, (Nothing, Nothing), Nothing),
            (ArchiveOnly, AWAY, (Nothing, Nothing), Nothing),
        ] {
            let now = Situation { mode, here, phone_only };
            assert_eq!((now.notice(Urgency::Normal), now.phone_notification(Urgency::Normal)), (notice, copy), "{now:?}");
            assert_eq!((now.notice(Urgency::Urgent), now.phone_notification(Urgency::Urgent)), ((Shows, Shows), Shows));
            assert_eq!((now.notice(Urgency::Low), now.phone_notification(Urgency::Low)), ((Nothing, Nothing), Nothing));
        }
    }

    #[test]
    fn names_are_those_of_the_contract() {
        assert_eq!(Mode::parse("everywhere"), Some(Everywhere));
        assert_eq!((Mode::parse("nowhere"), Mode::default().as_str()), (None, "where-i-am"));
        assert_eq!((Urgency::of("urgent"), Urgency::of("new")), (Urgency::Urgent, Urgency::Normal));
    }
}

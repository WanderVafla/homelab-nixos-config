//! A message as the devices send it: pure, no I/O.

use serde::Deserialize;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Device {
    Laptop,
    Phone,
}

impl Device {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Laptop => "laptop",
            Self::Phone => "phone",
        }
    }

    pub fn other(self) -> Self {
        match self {
            Self::Laptop => Self::Phone,
            Self::Phone => Self::Laptop,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Envelope {
    pub id: String,
    pub from: Device,
    /// Milliseconds since the Unix epoch.
    pub created_at: i64,
    /// Devices that got it without ntfy. If there are any, it is only archived.
    #[serde(default)]
    pub shown: Vec<Device>,
    #[serde(flatten)]
    pub content: Content,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "kind", content = "body", rename_all = "kebab-case")]
pub enum Content {
    /// From a program on the laptop.
    Notice {
        title: String,
        #[serde(default)]
        text: String,
        #[serde(default = "normal")]
        urgency: String,
        #[serde(default)]
        source: String,
    },
    PhoneNotification {
        app: String,
        #[serde(default)]
        title: String,
        #[serde(default)]
        text: String,
        #[serde(default = "normal")]
        urgency: String,
    },
    /// The message `id` was closed. Only a notification of the phone has a `key`.
    Dismiss {
        id: String,
        #[serde(default)]
        key: Option<String>,
    },
    /// Where the user is.
    Presence { presence: String, phone_only: bool },
    /// Do Not Disturb of the sender.
    Dnd { dnd: String },
    /// The user wants another routing mode.
    RoutingMode { mode: String },
}

fn normal() -> String {
    "normal".into()
}

/// Why a message is not archived.
#[derive(Debug, PartialEq, Eq)]
pub enum Unreadable {
    /// From a newer sender. The other device may understand it.
    UnknownKind { id: String, from: Device },
    Invalid(String),
}

/// What every kind has, to tell a new kind from a broken message.
#[derive(Deserialize)]
struct Outline {
    id: String,
    kind: String,
    from: Device,
}

impl Envelope {
    pub fn parse(json: &str) -> Result<Self, Unreadable> {
        let invalid = |e: serde_json::Error| Unreadable::Invalid(e.to_string());
        let outline: Outline = serde_json::from_str(json).map_err(invalid)?;
        if outline.id.is_empty() || outline.id.len() > 64 || !outline.id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') {
            return Err(Unreadable::Invalid("its id is not valid".into()));
        }
        if !["notice", "phone-notification", "dismiss", "presence", "dnd", "routing-mode"].contains(&outline.kind.as_str()) {
            return Err(Unreadable::UnknownKind { id: outline.id, from: outline.from });
        }
        serde_json::from_str(json).map_err(invalid)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_examples_are_read() {
        let notice = Envelope::parse(include_str!("../examples/notice.json")).unwrap();
        assert_eq!((notice.created_at, notice.shown.len()), (1798142633123, 0));
        assert!(matches!(notice.content, Content::Notice { source, .. } if source == "claude"));
        let shown = Envelope::parse(include_str!("../examples/notice-shown.json")).unwrap();
        assert_eq!(shown.shown, [Device::Laptop, Device::Phone]);
        let notification = Envelope::parse(include_str!("../examples/phone-notification.json")).unwrap();
        assert!(matches!(&notification.content, Content::PhoneNotification { app, .. } if app == "Chat"));
        let dismiss = Envelope::parse(include_str!("../examples/dismiss.json")).unwrap();
        assert_eq!((dismiss.from, dismiss.content), (Device::Laptop, Content::Dismiss { id: notice.id, key: None }));
        let dismiss = Envelope::parse(include_str!("../examples/dismiss-phone-notification.json")).unwrap();
        assert!(matches!(dismiss.content, Content::Dismiss { id, key: Some(_) } if id == notification.id));
        let dnd = Envelope::parse(include_str!("../examples/dnd.json")).unwrap();
        assert_eq!((dnd.from, dnd.content), (Device::Phone, Content::Dnd { dnd: "priority".into() }));
        let presence = Envelope::parse(include_str!("../examples/presence.json")).unwrap();
        assert_eq!(presence.content, Content::Presence { presence: "idle".into(), phone_only: false });
    }

    #[test]
    fn a_new_kind_differs_from_a_broken_message() {
        let unknown = Envelope::parse(include_str!("../examples/unknown-kind.json"));
        assert!(matches!(unknown, Err(Unreadable::UnknownKind { from: Device::Laptop, .. })));
        for json in [include_str!("../examples/invalid-id.json"), "hi", "{}", r#"{"id":"a","kind":"notice","from":"phone","created_at":1,"body":{}}"#, r#"{"id":"a","kind":"presence","created_at":1,"body":{"presence":"idle","phone_only":false}}"#] {
            assert!(matches!(Envelope::parse(json), Err(Unreadable::Invalid(_))), "{json}");
        }
    }
}

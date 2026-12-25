use super::*;

const NOTICE: &str = include_str!("../examples/notice.json");
const SHOWN: &str = include_str!("../examples/notice-shown.json");
const DISMISS: &str = include_str!("../examples/dismiss.json");
const NOTIFICATION: &str = include_str!("../examples/phone-notification.json");
const QUIET: &str = include_str!("../examples/phone-notification-quiet.json");
const DISMISS_NOTIFICATION: &str = include_str!("../examples/dismiss-phone-notification.json");
const DND: &str = include_str!("../examples/dnd.json");
const WINDOW: i64 = 900;
/// Shortly after the examples.
const NOW: i64 = 1_798_142_700;

impl Archive {
    /// Takes one message, each time as a new one.
    fn get(&mut self, json: &str) {
        self.get_at(json, NOW);
    }

    fn get_at(&mut self, json: &str, now: i64) {
        let cursor: i64 = self.0.query_row("SELECT COUNT(*) FROM reading", [], |row| row.get(0)).unwrap();
        self.get_as(&cursor.to_string(), json, now);
    }

    fn get_as(&mut self, cursor: &str, json: &str, now: i64) {
        let envelope = Envelope::parse(json).unwrap();
        self.take(&Arrival { cursor, json, envelope: &envelope }, WINDOW, now).unwrap();
    }

    fn presence(&mut self, presence: &str, phone_only: bool, at: i64) {
        let body = json!({ "presence": presence, "phone_only": phone_only });
        self.get_at(&json!({ "id": "p", "kind": "presence", "from": "laptop", "created_at": at * 1000, "body": body }).to_string(), at);
    }

    /// Everything that waits, as `<device> <kind>`, with `quiet` if it is; both devices take it.
    fn deliver_all(&mut self) -> Vec<String> {
        let mut all = Vec::new();
        while let Some(message) = self.next_unposted().unwrap() {
            self.posted(&message).unwrap();
            let envelope: Value = serde_json::from_str(&message.json).unwrap();
            let quiet = if envelope["quiet"] == true { " quiet" } else { "" };
            all.push(format!("{} {}{quiet}", message.device.as_str(), envelope["kind"].as_str().unwrap()));
            self.done(&message, true, NOW).unwrap();
        }
        all
    }
}

/// An archive that knows the user is at the laptop.
fn here() -> Archive {
    let mut archive = Archive::in_memory();
    archive.presence("active", false, NOW - 3600);
    archive
}

/// Every row of `query`, its columns joined with `|`; an empty string for NULL.
fn rows(archive: &Archive, query: &str) -> Vec<String> {
    let mut statement = archive.0.prepare(query).unwrap();
    let columns = statement.column_count();
    let row = |row: &rusqlite::Row| {
        let text = |n| row.get::<_, rusqlite::types::Value>(n).map(|value| match value {
            rusqlite::types::Value::Text(text) => text,
            rusqlite::types::Value::Integer(number) => number.to_string(),
            _ => String::new(),
        });
        Ok((0..columns).map(text).collect::<Result<Vec<_>>>()?.join("|"))
    };
    statement.query_map([], row).unwrap().collect::<Result<_>>().unwrap()
}

const DELIVERIES: &str = "SELECT device, outcome, via, delivered_at, dismissed_at, dismissed_on FROM deliveries ORDER BY device";

#[test]
fn a_notice_goes_where_the_user_is() {
    let mut archive = here();
    archive.get(NOTICE);
    assert_eq!(archive.deliver_all(), ["laptop notice"]);
    assert_eq!(rows(&archive, DELIVERIES), ["laptop|shown|ring|1798142700||", "phone|not_routed||||"]);

    let mut archive = Archive::in_memory();
    archive.get(NOTICE);
    assert_eq!(archive.deliver_all(), ["phone notice"], "nothing is known about the laptop");
}

#[test]
fn a_phone_notification_pops_up_only_where_the_user_is() {
    let mut archive = here();
    archive.get(NOTIFICATION);
    assert_eq!(archive.deliver_all(), ["laptop phone-notification"]);

    let mut archive = Archive::in_memory();
    archive.get(NOTIFICATION);
    let waiting = archive.next_unposted().unwrap().unwrap();
    let (got, example): (Value, Value) = (serde_json::from_str(&waiting.json).unwrap(), serde_json::from_str(QUIET).unwrap());
    assert_eq!(got, example, "as the contract has it");
    archive.deliver_all();
    assert_eq!(rows(&archive, DELIVERIES), ["laptop|history|ring|1798142700||"]);
}

#[test]
fn a_repeat_changes_nothing() {
    let mut archive = here();
    archive.get_as("n1", NOTICE, NOW);
    archive.get_as("n1", NOTICE, NOW);
    // The sender did not hear that ntfy took it.
    archive.get_as("n2", NOTICE, NOW);
    assert_eq!(archive.deliver_all(), ["laptop notice"]);
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n2"));
}

#[test]
fn what_went_directly_is_only_archived() {
    let mut archive = here();
    archive.get(SHOWN);
    assert_eq!(archive.deliver_all(), [""; 0]);
    let query = "SELECT source, app, title, urgency, delivery FROM notifications";
    assert_eq!(rows(&archive, query), ["laptop||Disk is full|urgent|direct"]);
    assert_eq!(rows(&archive, DELIVERIES), ["laptop|shown|direct|1798142640||", "phone|shown|direct|1798142640||"]);
}

#[test]
fn what_went_directly_after_a_late_answer_counts_as_shown() {
    let mut archive = Archive::in_memory();
    archive.get(NOTICE);
    archive.get(&NOTICE.replacen("\"body\"", "\"shown\":[\"phone\"],\"body\"", 1));
    assert_eq!(rows(&archive, DELIVERIES), ["laptop|not_routed||||", "phone|shown|direct|1798142633||"]);
}

#[test]
fn a_dismissal_reaches_the_device_that_has_the_message() {
    let mut archive = Archive::in_memory();
    archive.get(NOTICE);
    archive.get(DISMISS);
    assert_eq!(archive.deliver_all(), ["phone notice", "phone dismiss"]);
    assert_eq!(rows(&archive, DELIVERIES)[1], "phone|shown|ring|1798142700|1798142660|laptop");

    let mut archive = here();
    archive.get(NOTICE);
    archive.get(DISMISS);
    assert_eq!(archive.deliver_all(), ["laptop notice"], "the phone never had it");
}

#[test]
fn a_phone_notification_closes_in_both_directions() {
    let from_phone = DISMISS_NOTIFICATION.to_string();
    let from_laptop = from_phone.replace("\"from\":\"phone\"", "\"from\":\"laptop\"");
    for (dismissal, device) in [(from_phone, "laptop dismiss"), (from_laptop, "phone dismiss")] {
        let mut archive = here();
        archive.get(NOTIFICATION);
        archive.get(&dismissal);
        assert_eq!(archive.deliver_all(), ["laptop phone-notification", device]);
    }
}

#[test]
fn a_dismissal_that_went_directly_or_comes_first() {
    let mut archive = Archive::in_memory();
    archive.get(NOTICE);
    archive.deliver_all();
    archive.get(&DISMISS.replacen("\"body\"", "\"shown\":[\"phone\"],\"body\"", 1));
    assert_eq!(archive.deliver_all(), [""; 0]);

    let mut archive = Archive::in_memory();
    archive.get(DISMISS);
    archive.get(NOTICE);
    assert_eq!(archive.deliver_all(), [""; 0], "it does not show any more");
    assert_eq!(rows(&archive, "SELECT COUNT(*) FROM notifications"), ["1"]);
}

#[test]
fn a_mode_is_told_to_both_and_decides() {
    let mut archive = here();
    archive.start_routing(Mode::WhereIAm, NOW).unwrap();
    assert_eq!(archive.deliver_all(), ["laptop routing-mode", "phone routing-mode"]);
    archive.start_routing(Mode::Everywhere, NOW).unwrap();
    assert_eq!(archive.deliver_all(), [""; 0], "the chosen one stays after a restart");

    let ask = |mode| json!({ "id": "m", "kind": "routing-mode", "from": "phone", "created_at": 1, "body": { "mode": mode } }).to_string();
    archive.get(&ask("nowhere"));
    archive.get(&ask("everywhere"));
    archive.get(NOTICE);
    assert_eq!(archive.deliver_all(), ["laptop routing-mode", "phone routing-mode", "laptop notice", "phone notice"]);
    archive.get(&ask("archive-only"));
    archive.deliver_all();
    archive.get(NOTIFICATION);
    assert_eq!(archive.deliver_all(), [""; 0]);
    let modes = "SELECT value, changed_by FROM state_events WHERE axis = 'routing_mode' ORDER BY rowid";
    assert_eq!(rows(&archive, modes), ["where-i-am|nix-default", "everywhere|app", "archive-only|app"]);
}

/// A notice of the example's kind with another id and time.
fn notice(id: &str, at: i64, urgency: &str) -> String {
    let body = json!({ "id": id, "title": id, "urgency": urgency });
    json!({ "id": id, "kind": "notice", "from": "laptop", "created_at": at * 1000, "body": body }).to_string()
}

#[test]
fn what_nobody_closed_follows_the_user_to_the_phone() {
    let mut archive = here();
    archive.get(&notice("old", NOW - WINDOW, "normal"));
    archive.get(&notice("closed", NOW - 10, "normal"));
    archive.get(&notice("urgent", NOW - 10, "urgent"));
    archive.get(NOTICE);
    archive.get(NOTIFICATION);
    archive.get(&DISMISS.replace("0b0f4a52-7a4e-4d5f-9d0c-6f1f2f0c7a11", "closed"));
    archive.deliver_all();
    archive.presence("idle", false, NOW);
    let followed = archive.next_unposted().unwrap().unwrap();
    let (got, mut example): (Value, Value) = (serde_json::from_str(&followed.json).unwrap(), serde_json::from_str(NOTICE).unwrap());
    // The archive keeps whole seconds.
    example["created_at"] = 1_798_142_633_000_i64.into();
    example["body"]["created_at"] = 1_798_142_633_000_i64.into();
    assert_eq!(got, example);
    assert_eq!(archive.deliver_all(), ["phone notice"]);
    assert_eq!(rows(&archive, "SELECT outcome FROM deliveries WHERE via = 'follow'"), ["shown"]);
    archive.presence("active", false, NOW + 1);
    archive.presence("locked", false, NOW + 2);
    assert_eq!(archive.deliver_all(), [""; 0], "only once");
}

#[test]
fn a_laptop_that_does_not_answer_is_away_until_it_does() {
    let mut archive = here();
    archive.get(NOTICE);
    let waiting = archive.next_unposted().unwrap().unwrap();
    archive.posted(&waiting).unwrap();
    archive.offline(Device::Laptop, WINDOW, NOW).unwrap();
    archive.offline(Device::Laptop, WINDOW, NOW).unwrap();
    assert_eq!(archive.deliver_all(), ["phone notice"]);
    archive.get(NOTIFICATION);
    assert_eq!(archive.deliver_all(), ["laptop phone-notification quiet"]);
    // It took that one, so it is back.
    assert!(state::situation(&archive.0).unwrap().here);
    archive.offline(Device::Phone, WINDOW, NOW).unwrap();
    assert!(state::situation(&archive.0).unwrap().here);
}

#[test]
fn do_not_disturb_is_noted() {
    let mut archive = Archive::in_memory();
    archive.get(DND);
    archive.get(&notice("a", NOW, "normal"));
    archive.get(&notice("b", NOW, "urgent"));
    archive.deliver_all();
    let query = "SELECT notification_id, outcome FROM deliveries WHERE device = 'phone' ORDER BY notification_id";
    assert_eq!(rows(&archive, query), ["a|shown_quiet_dnd", "b|shown"]);
    assert_eq!(rows(&archive, "SELECT DISTINCT phone_dnd FROM notifications"), ["priority"]);
}

#[test]
fn the_state_has_a_row_per_change_and_is_noted_with_a_notification() {
    let mut archive = Archive::in_memory();
    archive.presence("idle", false, NOW - 9);
    archive.presence("idle", false, NOW - 8);
    archive.presence("idle", true, NOW - 7);
    let events = "SELECT ts - 1798142700, axis, value FROM state_events WHERE axis <> 'online' ORDER BY rowid";
    assert_eq!(rows(&archive, events), ["-9|presence|idle", "-9|only_phone|off", "-7|only_phone|on"]);
    archive.get(&notice("before", NOW - 20, "low"));
    archive.get(&notice("after", NOW, "low"));
    let query = "SELECT id, laptop_presence, laptop_only_phone FROM notifications ORDER BY ts";
    assert_eq!(rows(&archive, query), ["before||", "after|idle|on"]);
    assert_eq!(archive.deliver_all(), [""; 0]);
}

#[test]
fn a_refusal_is_noted_and_an_old_message_forgotten() {
    let mut archive = Archive::in_memory();
    archive.get(&notice("a", NOW, "normal"));
    archive.get(&notice("b", NOW, "normal"));
    while let Some(message) = archive.next_unposted().unwrap() {
        archive.posted(&message).unwrap();
    }
    let first = archive.next_pending(Device::Phone, NOW).unwrap().unwrap();
    archive.done(&first, false, NOW).unwrap();
    assert_eq!(rows(&archive, "SELECT outcome FROM deliveries WHERE notification_id = 'a' AND device = 'phone'"), ["failed"]);
    let three_days = 3 * 24 * 60 * 60;
    assert!(archive.next_pending(Device::Phone, NOW + three_days).unwrap().is_some());
    assert_eq!(archive.next_pending(Device::Phone, NOW + three_days + 1).unwrap(), None);
}

#[test]
fn it_goes_on_after_a_restart_and_after_an_update() {
    let path = std::env::temp_dir().join(format!("phone-hub-archive-{}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    // The table as the first version made it, with a message that is in its inbox.
    let old = rusqlite::Connection::open(&path).unwrap();
    old.execute_batch(
        "CREATE TABLE pending (seq INTEGER PRIMARY KEY AUTOINCREMENT, device TEXT NOT NULL, id TEXT NOT NULL, json TEXT NOT NULL, since INTEGER NOT NULL);",
    )
    .unwrap();
    old.execute("INSERT INTO pending (device, id, json, since) VALUES ('phone', 'x', '{}', ?1)", [NOW]).unwrap();
    drop(old);
    Archive::open(&path).unwrap().get_as("n1", NOTICE, NOW);
    let mut archive = Archive::open(&path).unwrap();
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n1"));
    assert_eq!(archive.next_pending(Device::Phone, NOW).unwrap().unwrap().id, "x");
    assert_eq!(archive.next_unposted().unwrap().unwrap().json, NOTICE);
    archive.skip("n2", NOW).unwrap();
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n2"));
    std::fs::remove_file(&path).unwrap();
}

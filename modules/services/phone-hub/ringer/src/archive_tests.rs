use super::*;

const NOTICE: &str = include_str!("../examples/notice.json");
const SHOWN: &str = include_str!("../examples/notice-shown.json");
const DISMISS: &str = include_str!("../examples/dismiss.json");
const PRESENCE: &str = include_str!("../examples/presence.json");
const NOTIFICATION: &str = include_str!("../examples/phone-notification.json");
const NOW: i64 = 1_798_142_700;

fn take(archive: &mut Archive, cursor: &str, topic: &str, json: &str) {
    let envelope = Envelope::parse(json).unwrap();
    archive.take(&Arrival { cursor, topic, json, envelope: Some(&envelope) }, NOW).unwrap();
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
fn a_message_waits_until_the_device_took_it() {
    let mut archive = Archive::in_memory();
    take(&mut archive, "n1", "phone", NOTICE);
    take(&mut archive, "n2", "phone", DISMISS);
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n2"));
    assert_eq!(archive.next_pending(Device::Laptop, NOW).unwrap(), None);
    let first = archive.next_pending(Device::Phone, NOW).unwrap().unwrap();
    assert_eq!(first.json, NOTICE);
    assert_eq!(rows(&archive, DELIVERIES), ["phone|queued|||1798142660|laptop"]);
    archive.rung(Device::Phone, &first, true, NOW).unwrap();
    assert_eq!(rows(&archive, DELIVERIES), ["phone|shown|ring|1798142700|1798142660|laptop"]);
    assert_eq!(archive.next_pending(Device::Phone, NOW).unwrap().unwrap().json, DISMISS);
}

#[test]
fn a_refusal_is_noted_and_an_old_message_forgotten() {
    let mut archive = Archive::in_memory();
    take(&mut archive, "n1", "laptop", NOTIFICATION);
    take(&mut archive, "n2", "laptop", NOTIFICATION);
    let first = archive.next_pending(Device::Laptop, NOW).unwrap().unwrap();
    archive.rung(Device::Laptop, &first, false, NOW).unwrap();
    assert_eq!(rows(&archive, DELIVERIES), ["laptop|failed|ring|||"]);
    assert!(archive.next_pending(Device::Laptop, NOW + KEPT_SECONDS).unwrap().is_some());
    assert_eq!(archive.next_pending(Device::Laptop, NOW + KEPT_SECONDS + 1).unwrap(), None);
}

#[test]
fn a_repeat_is_archived_once() {
    let mut archive = Archive::in_memory();
    take(&mut archive, "n1", "phone", SHOWN);
    take(&mut archive, "n2", "archive", SHOWN);
    assert_eq!(rows(&archive, "SELECT source, app, title, urgency, delivery FROM notifications"), ["laptop||Disk is full|urgent|hub"]);
    assert_eq!(rows(&archive, DELIVERIES), ["laptop|shown|direct|1798142640||", "phone|shown|direct|1798142640||"]);
}

#[test]
fn what_went_directly_after_a_late_answer_counts_as_shown() {
    let mut archive = Archive::in_memory();
    take(&mut archive, "n1", "phone", NOTICE);
    let direct = NOTICE.replacen("\"body\"", "\"shown\":[\"phone\"],\"body\"", 1);
    take(&mut archive, "n2", "archive", &direct);
    assert_eq!(rows(&archive, DELIVERIES), ["phone|shown|direct|1798142633||"]);
}

#[test]
fn the_state_has_a_row_per_change_and_is_noted_with_a_notification() {
    let mut archive = Archive::in_memory();
    take(&mut archive, "n1", "archive", PRESENCE);
    take(&mut archive, "n2", "archive", PRESENCE);
    let only_phone = PRESENCE.replace("false", "true").replace("1798142670000", "1798142680000");
    take(&mut archive, "n3", "archive", &only_phone);
    let events = ["1798142670|presence|idle", "1798142670|only_phone|off", "1798142680|only_phone|on"];
    assert_eq!(rows(&archive, "SELECT ts, axis, value FROM state_events ORDER BY rowid"), events);
    assert_eq!(archive.next_pending(Device::Phone, NOW).unwrap(), None);

    take(&mut archive, "n4", "laptop", NOTIFICATION);
    take(&mut archive, "n5", "archive", &NOTICE.replace("1798142633123", "1798142690000"));
    let query = "SELECT source, app, laptop_presence, laptop_only_phone FROM notifications ORDER BY ts";
    // The first is older than what is known about the laptop.
    assert_eq!(rows(&archive, query), ["phone|Chat||", "claude||idle|on"]);
}

#[test]
fn what_ntfy_repeats_is_not_rung_again() {
    let mut archive = Archive::in_memory();
    take(&mut archive, "n1", "phone", NOTICE);
    take(&mut archive, "n2", "laptop", NOTIFICATION);
    let first = archive.next_pending(Device::Phone, NOW).unwrap().unwrap();
    archive.rung(Device::Phone, &first, true, NOW).unwrap();
    take(&mut archive, "n1", "phone", NOTICE);
    assert_eq!(archive.next_pending(Device::Phone, NOW).unwrap(), None);
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n2"));
}

#[test]
fn it_goes_on_after_a_restart() {
    let path = std::env::temp_dir().join(format!("phone-hub-archive-{}.db", std::process::id()));
    let _ = std::fs::remove_file(&path);
    take(&mut Archive::open(&path).unwrap(), "n1", "phone", NOTICE);
    let mut archive = Archive::open(&path).unwrap();
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n1"));
    assert!(archive.next_pending(Device::Phone, NOW).unwrap().is_some());
    archive.skip("n2", NOW).unwrap();
    assert_eq!(archive.cursor().unwrap().as_deref(), Some("n2"));
    std::fs::remove_file(&path).unwrap();
}

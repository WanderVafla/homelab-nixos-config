//! Random ids, made by the kernel.

use std::fs;

pub fn random() -> String {
    let id = fs::read_to_string("/proc/sys/kernel/random/uuid").expect("every Linux has it");
    id.trim().to_string()
}

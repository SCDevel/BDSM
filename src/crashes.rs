//! What the game writes when it crashes: noticing a crash, and describing the
//! last ones without what identifies the player.

use std::collections::BTreeSet;
use std::ffi::OsString;
use std::fmt::Write as _;
use std::fs::File;
use std::io::Read as _;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

const REPORT: &str = "CrashContext.runtime-xml";
const MAX_SIZE: u64 = 4 * 1024 * 1024;
/// How many crashes are described, and how many lines of what ran each time.
const MOST: usize = 3;
const FRAMES: usize = 40;

/// The crashes in the game's folder for them.
#[must_use]
pub fn list(folder: &Path) -> BTreeSet<OsString> {
    std::fs::read_dir(folder)
        .into_iter()
        .flatten()
        .filter_map(|entry| Some(entry.ok()?.file_name()))
        .collect()
}

/// Describes the newest crashes, or returns nothing if there are none.
#[must_use]
pub fn describe(folder: &Path) -> String {
    let mut found: Vec<(SystemTime, PathBuf)> = std::fs::read_dir(folder)
        .into_iter()
        .flatten()
        .filter_map(|entry| {
            let report = entry.ok()?.path().join(REPORT);
            Some((report.metadata().ok()?.modified().ok()?, report))
        })
        .collect();
    found.sort_by(|a, b| b.cmp(a));
    let mut text = String::new();
    for (time, report) in found.into_iter().take(MOST) {
        let minutes = time.elapsed().map_or(0, |age| age.as_secs() / 60);
        // Writing to a String can't fail.
        let _ = writeln!(text, "A crash {minutes} minutes before this file was made");
        match read(&report) {
            Ok(report) => text.push_str(&summary(&report)),
            Err(error) => {
                let _ = writeln!(text, "its report can't be read: {error}");
            }
        }
        text.push('\n');
    }
    text
}

fn read(path: &Path) -> std::io::Result<String> {
    let mut bytes = Vec::new();
    File::open(path)?.take(MAX_SIZE).read_to_end(&mut bytes)?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

/// Takes only what is known to be harmless: the report also has the names of the
/// player and of the computer.
fn summary(report: &str) -> String {
    let mut text = String::new();
    for (tag, name) in [
        ("ErrorMessage", "error"),
        ("SecondsSinceStart", "seconds after the start"),
        ("EngineVersion", "engine"),
    ] {
        if let Some(value) = field(report, tag) {
            // Writing to a String can't fail.
            let _ = writeln!(text, "{name}: {}", value.trim());
        }
    }
    if let Some(stack) = field(report, "PCallStack") {
        text.push_str("what ran, the newest first:\n");
        let lines = stack.lines().map(str::trim).filter(|line| !line.is_empty());
        for line in lines.take(FRAMES) {
            let _ = writeln!(text, "  {line}");
        }
    }
    text
}

fn field(report: &str, tag: &str) -> Option<String> {
    let (_, rest) = report.split_once(&format!("<{tag}>"))?;
    let (value, _) = rest.split_once(&format!("</{tag}>"))?;
    Some(
        value
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&amp;", "&"),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crashes_are_described_without_names() {
        let folder = tempfile::tempdir().unwrap();
        assert_eq!(describe(folder.path()), "");
        assert!(list(&folder.path().join("missing")).is_empty());
        for number in 0..5 {
            let crash = folder.path().join(format!("UECC-{number}"));
            std::fs::create_dir(&crash).unwrap();
            if number > 0 {
                std::fs::write(
                    crash.join(REPORT),
                    "<UserName>Jane</UserName>\n<MachineId>AB12</MachineId>\n<ErrorMessage>reading &lt;0x0&gt;</ErrorMessage>\n<PCallStack>\n\nUE4SS  0x1 + b0  \nBodycam  0x2 + 14 \n</PCallStack>",
                )
                .unwrap();
            }
        }
        assert_eq!(list(folder.path()).len(), 5);
        let text = describe(folder.path());
        assert_eq!(text.matches("A crash 0 minutes").count(), MOST);
        assert!(text.contains("error: reading <0x0>\n"));
        assert!(text.contains("\n  UE4SS  0x1 + b0\n  Bodycam  0x2 + 14\n"));
        assert!(!text.contains("Jane") && !text.contains("AB12"));
    }
}

//! Collects the logs in one file that players can add to a problem report.

use std::fs::File;
use std::io::{Read as _, Seek as _, SeekFrom, Write as _};
use std::net::Ipv4Addr;
use std::path::Path;

use anyhow::{Context as _, Result};
use zip::ZipWriter;
use zip::write::SimpleFileOptions;

/// Only the end of a longer log is used.
const MAX_SIZE: u64 = 4 * 1024 * 1024;

/// Writes `files` (name in the archive, path) to the archive at `target`, without
/// user names, Steam IDs and IP addresses. Missing files are left out.
///
/// # Errors
///
/// Returns an error if a file can't be read or the archive can't be written.
pub fn collect(files: &[(&str, &Path)], target: &Path) -> Result<()> {
    // Renamed at the end, so there is never half an archive.
    let new = target.with_extension("zip.new");
    let mut archive = ZipWriter::new(File::create(&new).context("could not create the archive")?);
    for (name, path) in files {
        let text = match read_end(path) {
            Ok(text) => text,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
            Err(error) => {
                return Err(error).with_context(|| format!("could not read {}", path.display()));
            }
        };
        archive.start_file(*name, SimpleFileOptions::default())?;
        archive.write_all(redact(&text).as_bytes())?;
    }
    archive.finish()?.sync_all()?;
    std::fs::rename(&new, target).context("could not save the archive")
}

fn read_end(path: &Path) -> std::io::Result<String> {
    let mut file = File::open(path)?;
    let size = file.metadata()?.len();
    file.seek(SeekFrom::Start(size.saturating_sub(MAX_SIZE)))?;
    let mut bytes = Vec::new();
    // The game may still be writing to it.
    file.take(MAX_SIZE).read_to_end(&mut bytes)?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

/// Blanks out what identifies the player or a friend.
fn redact(text: &str) -> String {
    redact_numbers(&redact_user_names(&redact_blocked(text)))
}

/// Replaces the names of home folders, such as in `/home/me/` or `C:\Users\me\`.
/// Leaves out the players that somebody blocked, from the settings.
fn redact_blocked(text: &str) -> String {
    let is_blocked = |line: &str| {
        line.split_once(" = ").is_some_and(|(id, _)| {
            let id = id.trim().trim_matches('"');
            id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit())
        })
    };
    text.split_inclusive('\n')
        .map(|line| {
            if is_blocked(line) {
                "# a blocked player\n"
            } else {
                line
            }
        })
        .collect()
}

fn redact_user_names(text: &str) -> String {
    const PARENTS: [&str; 4] = ["home", "users", "media", "homes"];
    let is_separator = |letter: char| letter == '/' || letter == '\\';
    let mut result = String::with_capacity(text.len());
    let mut hide_next = false;
    for part in
        text.split_inclusive(|letter: char| is_separator(letter) || "\"'\n".contains(letter))
    {
        let name =
            part.trim_end_matches(|letter: char| is_separator(letter) || "\"'\n".contains(letter));
        let end = &part[name.len()..];
        // Backslashes can be doubled, which gives an empty part in between.
        if hide_next && name.is_empty() && end.chars().all(is_separator) {
            result.push_str(part);
            continue;
        }
        result.push_str(if hide_next && !name.is_empty() {
            "<user>"
        } else {
            name
        });
        result.push_str(end);
        hide_next = end.chars().any(is_separator)
            && PARENTS
                .iter()
                .any(|parent| name.eq_ignore_ascii_case(parent));
    }
    result
}

/// Replaces Steam IDs and IP addresses.
fn redact_numbers(text: &str) -> String {
    let is_part = |letter: char| letter.is_ascii_digit() || letter == '.';
    let mut result = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(start) = rest.find(|letter: char| letter.is_ascii_digit()) {
        let (before, number) = rest.split_at(start);
        let (number, after) = number.split_at(
            number
                .find(|letter| !is_part(letter))
                .unwrap_or(number.len()),
        );
        let trimmed = number.trim_end_matches('.');
        result.push_str(before);
        result.push_str(if trimmed.len() == 17 && trimmed.starts_with("7656") {
            "<steam id>"
        } else if trimmed.parse::<Ipv4Addr>().is_ok() {
            "<ip>"
        } else {
            trimmed
        });
        result.push_str(&number[trimmed.len()..]);
        rest = after;
    }
    result.push_str(rest);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn personal_details_are_blanked_out() {
        for (text, expected) in [
            (r#"exe="Z:/home/me/x\y""#, r#"exe="Z:/home/<user>/x\y""#),
            (r"C:\Users\John Doe\BDSM", r"C:\Users\<user>\BDSM"),
            (r"C:\\Users\\John\\BDSM", r"C:\\Users\\<user>\\BDSM"),
            ("/run/media/me/disk", "/run/media/<user>/disk"),
            ("in /home/me\nnext line", "in /home/<user>\nnext line"),
            ("join 192.168.1.20:7777.", "join <ip>:7777."),
            ("friend 76561198000000000 left", "friend <steam id> left"),
            (
                "2026-12-27T23:43:42.488245Z build 27627648, 9.4.0-beta.2, UE 5.7.4",
                "2026-12-27T23:43:42.488245Z build 27627648, 9.4.0-beta.2, UE 5.7.4",
            ),
            ("Welcome home, players", "Welcome home, players"),
            (
                "[blocked]\n0123456789abcdef0123456789abcdef = \"Eve\"\n[mods]",
                "[blocked]\n# a blocked player\n[mods]",
            ),
        ] {
            assert_eq!(redact(text), expected);
        }
    }

    #[test]
    fn archive_has_the_logs_that_exist() {
        let folder = tempfile::tempdir().unwrap();
        let log = folder.path().join("bdsm.log");
        std::fs::write(&log, b"started from 10.0.0.2 \xff").unwrap();
        let target = folder.path().join("logs.zip");
        std::fs::write(&target, "old").unwrap();
        let missing = folder.path().join("missing.log");
        collect(&[("bdsm.log", &log), ("UE4SS.log", &missing)], &target).unwrap();

        let mut archive = zip::ZipArchive::new(File::open(&target).unwrap()).unwrap();
        assert_eq!(archive.len(), 1);
        let mut text = String::new();
        archive
            .by_name("bdsm.log")
            .unwrap()
            .read_to_string(&mut text)
            .unwrap();
        assert_eq!(text, "started from <ip> \u{fffd}");
        assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 2);
    }

    #[test]
    fn only_the_end_of_a_long_log_is_used() {
        let folder = tempfile::tempdir().unwrap();
        let log = folder.path().join("long.log");
        let mut text = "a".repeat(usize::try_from(MAX_SIZE).unwrap());
        text.push_str("end");
        std::fs::write(&log, text).unwrap();
        let end = read_end(&log).unwrap();
        assert_eq!(end.len() as u64, MAX_SIZE);
        assert!(end.ends_with("aend"));
    }
}

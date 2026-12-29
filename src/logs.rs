//! Collects the logs in one file that players can add to a problem report.

use std::fs::File;
use std::io::{Read as _, Seek as _, SeekFrom, Write as _};
use std::net::Ipv4Addr;
use std::path::{Path, PathBuf};

use anyhow::{Context as _, Result, bail};
use zip::ZipWriter;
use zip::write::SimpleFileOptions;

/// Only the end of a longer log is used.
const MAX_SIZE: u64 = 4 * 1024 * 1024;

/// How many names to try for the unfinished archive.
const MOST_NAMES: u32 = 100;

/// Where the text of a file in the archive comes from.
#[derive(Debug, Clone, Copy)]
pub enum Source<'a> {
    /// A file, which is left out if it's missing.
    File(&'a Path),
    /// Text that is in no file.
    Text(&'a str),
}

/// Writes `files` (name in the archive, source) to the archive at `target`. User names,
/// Steam IDs and IPv4 addresses are blanked out where they are recognized.
///
/// An archive that is already there stays as it is until the new one is complete, and
/// if there is an error. Several programs can do this at the same time.
///
/// # Errors
///
/// Returns an error if a file can't be read or the archive can't be written.
pub fn collect(files: &[(&str, Source)], target: &Path) -> Result<()> {
    let (file, new) = create_beside(target)?;
    // `write` closes the file, because Windows can't rename or delete it before.
    let result = write(file, files)
        .and_then(|()| std::fs::rename(&new, target).context("could not save the archive"));
    if result.is_err() {
        // The first error says more than one about the cleanup.
        let _ = std::fs::remove_file(&new);
    }
    result
}

/// Creates a file for the unfinished archive that nobody else uses. It's in the folder
/// of `target`, because a file can't be renamed to another drive.
fn create_beside(target: &Path) -> Result<(File, PathBuf)> {
    // Programs in different Proton prefixes can have the same ID, so only `create_new`
    // makes sure that the file is new.
    let id = std::process::id();
    for number in 0..MOST_NAMES {
        let path = target.with_extension(format!("zip.{id}-{number}.new"));
        match File::create_new(&path) {
            Ok(file) => return Ok((file, path)),
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error).context("could not create the archive"),
        }
    }
    bail!("could not create the archive: too many unfinished archives in the folder")
}

/// Writes and closes the archive.
fn write(file: File, files: &[(&str, Source)]) -> Result<()> {
    let mut archive = ZipWriter::new(file);
    for &(name, source) in files {
        let text = match source {
            Source::Text(text) => text.to_owned(),
            Source::File(path) => match read_end(path) {
                Ok(text) => text,
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
                Err(error) => {
                    return Err(error)
                        .with_context(|| format!("could not read {}", path.display()));
                }
            },
        };
        archive.start_file(name, SimpleFileOptions::default())?;
        archive.write_all(redact(&text).as_bytes())?;
    }
    archive.finish()?.sync_all()?;
    Ok(())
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

/// Replaces Steam IDs and IPv4 addresses. IPv6 addresses stay.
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
        collect(
            &[
                ("bdsm.log", Source::File(&log)),
                ("UE4SS.log", Source::File(&missing)),
                ("crashes.txt", Source::Text("crashed at 10.0.0.3")),
            ],
            &target,
        )
        .unwrap();

        let mut archive = zip::ZipArchive::new(File::open(&target).unwrap()).unwrap();
        assert_eq!(archive.len(), 2);
        for (name, expected) in [
            ("bdsm.log", "started from <ip> \u{fffd}"),
            ("crashes.txt", "crashed at <ip>"),
        ] {
            let mut text = String::new();
            archive
                .by_name(name)
                .unwrap()
                .read_to_string(&mut text)
                .unwrap();
            assert_eq!(text, expected);
        }
        assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 2);
    }

    #[test]
    fn unfinished_archives_never_share_a_file() {
        let folder = tempfile::tempdir().unwrap();
        let target = folder.path().join("logs.zip");
        let (_first, first) = create_beside(&target).unwrap();
        let (_second, second) = create_beside(&target).unwrap();
        assert_ne!(first, second);
        for path in [&first, &second] {
            assert_eq!(path.parent(), target.parent());
        }
        // Another one leaves both alone.
        collect(&[("a.txt", Source::Text("a"))], &target).unwrap();
        assert!(target.is_file() && first.is_file() && second.is_file());
        assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 3);
    }

    #[test]
    fn nothing_is_left_when_the_archive_cannot_be_saved() {
        let folder = tempfile::tempdir().unwrap();
        // A folder is in the way.
        let target = folder.path().join("logs.zip");
        std::fs::create_dir(&target).unwrap();
        std::fs::write(target.join("file"), "").unwrap();
        let error = collect(&[("a.txt", Source::Text("a"))], &target).unwrap_err();
        assert_eq!(error.to_string(), "could not save the archive");
        assert!(target.join("file").is_file());
        assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 1);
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

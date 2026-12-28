//! Files that a mod needs but doesn't bring along: `[assets]` in `mod.toml`.
//!
//! They are kept apart from the mod, in `data/assets/<id>/`, so that replacing the mod
//! doesn't lose them. The menu checks them when the player turns the mod on, and asks
//! before it has missing ones downloaded.

use std::collections::BTreeSet;
use std::path::Path;

use anyhow::{Context as _, Result};
use indexmap::IndexMap;
use serde::{Deserialize as _, Deserializer};

use crate::fetch::{Download, Job, Remote};
use crate::mods::Manifest;
use crate::share::{is_device, is_program};

const MAX_FILES: usize = 1000;
const MAX_NAME: usize = 100;

/// Files by their path in the mod's asset folder, in the order of the manifest.
pub type Assets = IndexMap<String, Remote>;

/// Reads `[assets]` from a manifest, and refuses names that can't be used.
pub(crate) fn read<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Assets, D::Error> {
    let assets = Assets::deserialize(deserializer)?;
    check_names(assets.keys()).map_err(serde::de::Error::custom)?;
    Ok(assets)
}

fn check_names<'a>(names: impl Iterator<Item = &'a String>) -> Result<(), String> {
    let mut files = BTreeSet::new();
    let mut folders = BTreeSet::new();
    for name in names {
        if !is_plain(name) {
            return Err(format!(
                "the asset `{name}` needs a path such as sounds/horn.wav, with letters, digits, spaces, `.`, `_` and `-`"
            ));
        }
        if is_program(name) {
            return Err(format!(
                "the asset `{name}` is a program; those can't be assets"
            ));
        }
        // Windows doesn't tell them apart.
        let lower = name.to_lowercase();
        folders.extend(
            lower
                .match_indices('/')
                .map(|(at, _)| lower[..at].to_owned()),
        );
        if !files.insert(lower) {
            return Err(format!("the asset `{name}` is listed twice"));
        }
    }
    if let Some(name) = files.intersection(&folders).next() {
        return Err(format!("the asset `{name}` is a file and a folder"));
    }
    if files.len() > MAX_FILES {
        return Err(format!("there are more than {MAX_FILES} assets"));
    }
    Ok(())
}

fn is_plain(name: &str) -> bool {
    let plain = |b: u8| b.is_ascii_alphanumeric() || b" ._-".contains(&b);
    name.len() <= MAX_NAME
        && name.split('/').all(|part| {
            !part.is_empty()
                && part.bytes().all(plain)
                && !part.starts_with(['.', ' '])
                && !part.ends_with(['.', ' '])
                && !is_device(part)
        })
}

/// A file that has to be downloaded.
#[derive(Debug)]
pub struct Problem<'a> {
    /// Its path in the asset folder.
    pub name: &'a str,
    /// Where to get it.
    pub remote: &'a Remote,
    /// Whether there is a file, but not the right one.
    pub wrong: bool,
}

/// Compares the files in `folder` with the manifest. Reads all of them.
#[must_use]
pub fn problems<'a>(folder: &Path, manifest: &'a Manifest) -> Vec<Problem<'a>> {
    manifest
        .assets
        .iter()
        .filter_map(|(name, remote)| {
            let path = folder.join(name);
            // One that can't be read is as good as a wrong one.
            let fine = remote.matches(&path).unwrap_or(false);
            (!fine).then(|| Problem {
                name,
                remote,
                wrong: path.exists(),
            })
        })
        .collect()
}

/// Whether all files are there, by their size alone. Fast enough for every start.
#[must_use]
pub fn are_there(folder: &Path, manifest: &Manifest) -> bool {
    manifest.assets.iter().all(|(name, remote)| {
        std::fs::metadata(folder.join(name))
            .is_ok_and(|data| data.is_file() && remote.size_fits(data.len()))
    })
}

/// Downloads the files that are missing or wrong. Each one only takes its place when it
/// is complete and right, so an interrupted download can be continued.
///
/// `part` is a file on the same drive for what has not been checked yet.
///
/// # Errors
///
/// Returns an error for the first file that can't be downloaded or written.
pub fn download(
    fetch: Download,
    folder: &Path,
    part: &Path,
    manifest: &Manifest,
    job: &Job,
) -> Result<()> {
    for problem in problems(folder, manifest) {
        let name = problem.name;
        if let Some(parent) = part.parent() {
            std::fs::create_dir_all(parent)?;
        }
        problem.remote.save(fetch, part, job)?;
        let target = folder.join(name);
        if let Some(parent) = target.parent() {
            std::fs::create_dir_all(parent)
                .with_context(|| format!("could not create the folder for {name}"))?;
        }
        std::fs::rename(part, &target)
            .with_context(|| format!("could not save {name}; another program may be using it"))?;
        tracing::info!(id = %manifest.id, name, host = problem.remote.url.host(), "downloaded an asset");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::fetch::tests::remote;
    use crate::fetch::{Progress, Sink};

    fn manifest(assets: &[(&str, &[u8])]) -> Manifest {
        let mut manifest: Manifest =
            toml::from_str("id = \"hud\"\nname = \"HUD\"\nversion = \"1\"").unwrap();
        for (name, contents) in assets {
            let file = remote(contents, contents.len() as u64);
            manifest.assets.insert((*name).to_owned(), file);
        }
        manifest
    }

    #[test]
    fn manifests_name_files_that_stay_in_their_folder() {
        let parse = |name: &str| {
            toml::from_str::<Manifest>(&format!(
                "id = \"hud\"\nname = \"HUD\"\nversion = \"1\"\n[assets.'{name}']\nurl = \"https://example.com/x\"\nsize = 5\nsha256 = \"{}\"",
                "aB".repeat(32)
            ))
        };
        for good in ["horn.wav", "sounds/loud horn-2.wav", "a/b/c.png"] {
            assert!(parse(good).is_ok(), "{good}");
        }
        for bad in [
            "",
            "/a",
            "a/",
            "../a.wav",
            "a/../../b.wav",
            "a\\b.wav",
            "C:/a.wav",
            ".hidden",
            "nul.wav",
            "a.",
            "ü.wav",
            "tool.exe",
            "a/lib.DLL",
            "dlls/x.txt",
        ] {
            assert!(parse(bad).is_err(), "{bad}");
        }
        let names = |list: &[&str]| {
            let list: Vec<_> = list.iter().map(|&name| name.to_owned()).collect();
            check_names(list.iter())
        };
        assert!(names(&["a/b", "a/c"]).is_ok());
        assert!(names(&["a/b", "A/B"]).is_err());
        assert!(names(&["a", "a/b"]).is_err());
    }

    #[test]
    fn missing_and_wrong_files_are_downloaded() {
        let root = tempfile::tempdir().unwrap();
        let (folder, part) = (root.path().join("assets/hud"), root.path().join("run/part"));
        let manifest = manifest(&[
            ("fine.txt", b"fine"),
            ("sub/gone.txt", b"gone"),
            ("wrong.txt", b"right"),
        ]);
        assert!(!are_there(&folder, &manifest));
        assert_eq!(problems(&folder, &manifest).len(), 3);
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join("fine.txt"), "fine").unwrap();
        std::fs::write(folder.join("wrong.txt"), "wrong").unwrap();
        let found: Vec<_> = problems(&folder, &manifest)
            .iter()
            .map(|problem| (problem.name, problem.wrong))
            .collect();
        assert_eq!(found, [("sub/gone.txt", false), ("wrong.txt", true)]);

        // The second download fails, but the first file stays.
        let progress = Arc::new(Progress::default());
        let job = progress.begin().unwrap();
        let gone = |_: &str, _: u64, sink: Sink| sink(b"gone");
        assert!(download(&gone, &folder, &part, &manifest, &job).is_err());
        assert_eq!(std::fs::read(folder.join("wrong.txt")).unwrap(), b"wrong");
        let right = |_: &str, _: u64, sink: Sink| sink(b"right");
        download(&right, &folder, &part, &manifest, &job).unwrap();
        assert!(problems(&folder, &manifest).is_empty());
        assert!(are_there(&folder, &manifest));
        assert!(!part.exists());
    }
}

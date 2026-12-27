//! The separate copy of saves and settings that BDSM uses.

use std::path::{Path, PathBuf};

use thiserror::Error;

/// Parts of the game's `Saved` folder that are copied on first run.
const COPIED: &[&[&str]] = &[&["SaveGames"], &["Config", "Windows"]];

/// Errors from creating the profile.
#[derive(Debug, Error)]
#[error("could not copy {from} to {to}")]
pub struct ProfileError {
    from: PathBuf,
    to: PathBuf,
    source: std::io::Error,
}

/// What [`prepare`] did.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Prepared {
    /// The profile already existed and was left as it is.
    Existing,
    /// The player's normal saves and settings were copied.
    Copied,
    /// There was nothing to copy, so the game starts fresh.
    Empty,
}

/// Creates the profile's `Saved` folder, copying from `original` the first time.
///
/// `original` is only ever read. The copy is built under a temporary name, so an
/// interrupted first run is started again instead of leaving half a profile.
///
/// # Errors
///
/// Returns [`ProfileError`] naming the file or folder that failed.
pub fn prepare(profile: &Path, original: Option<&Path>) -> Result<Prepared, ProfileError> {
    let saved = profile.join("Saved");
    if saved.is_dir() {
        return Ok(Prepared::Existing);
    }
    let partial = profile.join("Saved.partial");
    let fail = |from: &Path, to: &Path, source| ProfileError {
        from: from.to_owned(),
        to: to.to_owned(),
        source,
    };
    if partial.exists() {
        std::fs::remove_dir_all(&partial).map_err(|e| fail(&partial, &partial, e))?;
    }
    std::fs::create_dir_all(&partial).map_err(|e| fail(&partial, &partial, e))?;

    let mut outcome = Prepared::Empty;
    if let Some(original) = original {
        for parts in COPIED {
            let relative: PathBuf = parts.iter().collect();
            let from = original.join(&relative);
            if from.is_dir() {
                copy_dir(&from, &partial.join(&relative))?;
                outcome = Prepared::Copied;
            }
        }
    }
    std::fs::rename(&partial, &saved).map_err(|e| fail(&partial, &saved, e))?;
    Ok(outcome)
}

fn copy_dir(from: &Path, to: &Path) -> Result<(), ProfileError> {
    let fail = |source| ProfileError {
        from: from.to_owned(),
        to: to.to_owned(),
        source,
    };
    std::fs::create_dir_all(to).map_err(fail)?;
    for entry in std::fs::read_dir(from).map_err(fail)? {
        let entry = entry.map_err(fail)?;
        let target = to.join(entry.file_name());
        let kind = entry.file_type().map_err(fail)?;
        if kind.is_dir() {
            copy_dir(&entry.path(), &target)?;
        } else if kind.is_file() {
            std::fs::copy(entry.path(), &target).map_err(|source| ProfileError {
                from: entry.path(),
                to: target,
                source,
            })?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn first_run_copies_only_saves_and_settings() {
        let root = tempfile::tempdir().unwrap();
        let original = root.path().join("original");
        let profile = root.path().join("profile");
        std::fs::create_dir_all(original.join("SaveGames")).unwrap();
        std::fs::create_dir_all(original.join("Config/Windows")).unwrap();
        std::fs::create_dir_all(original.join("Config/CrashReportClient")).unwrap();
        std::fs::write(original.join("SaveGames/Loadout.sav"), "mine").unwrap();
        std::fs::write(original.join("cache.bin"), "big").unwrap();

        assert_eq!(
            prepare(&profile, Some(&original)).unwrap(),
            Prepared::Copied
        );

        let saved = profile.join("Saved");
        assert_eq!(
            std::fs::read_to_string(saved.join("SaveGames/Loadout.sav")).unwrap(),
            "mine"
        );
        assert!(saved.join("Config/Windows").is_dir());
        assert!(!saved.join("Config/CrashReportClient").exists());
        assert!(!saved.join("cache.bin").exists());
    }

    #[test]
    fn existing_profile_is_never_overwritten() {
        let root = tempfile::tempdir().unwrap();
        let original = root.path().join("original");
        let profile = root.path().join("profile");
        std::fs::create_dir_all(original.join("SaveGames")).unwrap();
        std::fs::write(original.join("SaveGames/a.sav"), "normal").unwrap();
        std::fs::create_dir_all(profile.join("Saved/SaveGames")).unwrap();
        std::fs::write(profile.join("Saved/SaveGames/a.sav"), "modded").unwrap();

        assert_eq!(
            prepare(&profile, Some(&original)).unwrap(),
            Prepared::Existing
        );

        let text = std::fs::read_to_string(profile.join("Saved/SaveGames/a.sav")).unwrap();
        assert_eq!(text, "modded");
    }

    #[test]
    fn interrupted_copy_is_started_again() {
        let root = tempfile::tempdir().unwrap();
        let profile = root.path().join("profile");
        std::fs::create_dir_all(profile.join("Saved.partial/SaveGames")).unwrap();
        std::fs::write(profile.join("Saved.partial/SaveGames/half.sav"), "").unwrap();

        assert_eq!(prepare(&profile, None).unwrap(), Prepared::Empty);

        assert!(!profile.join("Saved/SaveGames").exists());
        assert!(!profile.join("Saved.partial").exists());
    }
}

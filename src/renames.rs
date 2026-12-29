//! Mods of BDSM that got another ID. Players keep their settings and choices.

use std::path::{Path, PathBuf};

use anyhow::{Context as _, Result};

use crate::bundle;
use crate::config;
use crate::mods::ModId;
use crate::share::{self, Folders};

/// Old and new ID.
const RENAMED: [(&str, &str); 1] = [("zombies", "zombies_extended")];

/// Moves what belongs to the old IDs to the new ones. Only for copies that came with
/// BDSM, because players can have a mod of their own with such an ID. Returns whether
/// the settings file changed.
///
/// Must run before [`bundle::Bundle::ship_mods`]. `originals` has the copies from the last start.
///
/// # Errors
///
/// Returns an error if a file or folder can't be changed. The next start tries again.
pub fn apply(originals: &Path, settings: &Path, folders: &Folders) -> Result<bool> {
    let mut changed = false;
    for (old, new) in RENAMED {
        let original = originals.join(old);
        if !original.join("mod.toml").is_file() {
            continue;
        }
        let (old, new): (ModId, ModId) = (old.parse()?, new.parse()?);
        config::rename_mod(settings, &old, &new)?;
        changed = true;
        move_files(
            &original,
            &originals.join(new.as_str()),
            &old,
            &new,
            folders,
        )
        .with_context(|| format!("could not rename the mod `{old}` to `{new}`"))?;
        tracing::info!(%old, %new, "renamed a mod that comes with BDSM");
    }
    Ok(changed)
}

/// The original goes last: as long as it is there, the next start tries again.
fn move_files(
    original: &Path,
    new_original: &Path,
    old: &ModId,
    new: &ModId,
    folders: &Folders,
) -> Result<()> {
    let (from, to): (PathBuf, PathBuf) = (
        folders.mods.join(old.as_str()),
        folders.mods.join(new.as_str()),
    );
    if from.exists() {
        if to.exists() || !bundle::same_files(original, &from)? {
            // Changed by the player. The new version takes its place.
            let backup = share::set_aside(&from, old, folders)?;
            tracing::warn!(%old, backup = %backup.display(), "kept the changed copy as a backup");
            return Ok(std::fs::remove_dir_all(original)?);
        }
        std::fs::rename(&from, &to)?;
    }
    if new_original.exists() {
        std::fs::remove_dir_all(new_original)?;
    }
    Ok(std::fs::rename(original, new_original)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Copy {
        root: tempfile::TempDir,
        folders: Folders,
    }

    impl Copy {
        fn new() -> Self {
            let root = tempfile::tempdir().unwrap();
            let path = |name: &str| root.path().join(name);
            let folders = Folders {
                mods: path("mods"),
                backups: path("backups"),
                incoming: path("incoming"),
                pending: path("pending"),
                reserved: path("reserved"),
            };
            let copy = Self { root, folders };
            copy.write("data/zombies/mod.toml", "id");
            copy.write("mods/zombies/mod.toml", "id");
            copy.write(
                "bdsm.toml",
                "# mine\n[mods.zombies]\nenabled = true\n\n[mods.zombies.options]\nboxes = \"once\"\n",
            );
            copy
        }

        fn path(&self, name: &str) -> PathBuf {
            self.root.path().join(name)
        }

        fn write(&self, name: &str, text: &str) {
            let path = self.path(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, text).unwrap();
        }

        fn apply(&self) -> bool {
            apply(&self.path("data"), &self.path("bdsm.toml"), &self.folders).unwrap()
        }
    }

    #[test]
    fn files_and_settings_move_once() {
        let copy = Copy::new();
        assert!(copy.apply());
        assert!(copy.path("mods/zombies_extended/mod.toml").exists());
        assert!(copy.path("data/zombies_extended/mod.toml").exists());
        assert!(!copy.path("mods/zombies").exists() && !copy.path("data/zombies").exists());
        let settings = std::fs::read_to_string(copy.path("bdsm.toml")).unwrap();
        assert!(settings.starts_with("# mine\n"), "{settings}");
        let config = config::Config::load(&copy.path("bdsm.toml")).unwrap();
        assert_eq!(config.mods.len(), 1);
        let mod_settings = &config.mods[&"zombies_extended".parse().unwrap()];
        assert_eq!(mod_settings.enabled, Some(true));
        assert_eq!(mod_settings.options.len(), 1);
        assert!(!copy.apply());
    }

    #[test]
    fn a_changed_copy_is_kept_as_a_backup() {
        let copy = Copy::new();
        copy.write("mods/zombies/mod.toml", "changed");
        assert!(copy.apply());
        let backup = std::fs::read_to_string(copy.path("backups/zombies.1/zombies/mod.toml"));
        assert_eq!(backup.unwrap(), "changed");
        // Neither is there, so the new version is put in place.
        assert!(!copy.path("mods/zombies_extended").exists());
        assert!(!copy.path("data/zombies_extended").exists());
    }

    #[test]
    fn a_deleted_mod_stays_deleted() {
        let copy = Copy::new();
        std::fs::remove_dir_all(copy.path("mods/zombies")).unwrap();
        assert!(copy.apply());
        assert!(!copy.path("mods/zombies_extended").exists());
        assert!(copy.path("data/zombies_extended/mod.toml").exists());
    }

    #[test]
    fn a_mod_of_the_player_with_that_id_stays() {
        let copy = Copy::new();
        std::fs::remove_dir_all(copy.path("data")).unwrap();
        assert!(!copy.apply());
        assert!(copy.path("mods/zombies/mod.toml").exists());
    }
}

//! Unpacks the files packed into `BDSM.exe`.

use std::io::{Cursor, Read as _};
use std::path::{Path, PathBuf};

use thiserror::Error;

/// BDSM's own in-game mod, inside the unpacked folder.
const OWN_MOD: &str = "ue4ss/Mods/BDSM";

/// The packed files. Only release builds made by `scripts/dist.sh` have them.
#[cfg(bundled)]
const ARCHIVE: Option<&[u8]> = Some(include_bytes!(concat!(env!("OUT_DIR"), "/bundle.zip")));
#[cfg(not(bundled))]
const ARCHIVE: Option<&[u8]> = None;

/// Errors from unpacking.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum BundleError {
    /// The packed files can't be read.
    #[error("BDSM.exe is damaged; download it again")]
    Damaged(#[source] zip::result::ZipError),
    /// A file can't be written.
    #[error("could not write {path}")]
    Write {
        /// The file or folder.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
}

/// Returns whether this is a release build, with everything packed into it.
#[must_use]
pub const fn is_packed() -> bool {
    ARCHIVE.is_some()
}

/// Brings the files in `folder` in line with this version of BDSM.
///
/// Missing and changed files are written again; others stay untouched. Returns
/// how many were written.
///
/// # Errors
///
/// Returns [`BundleError`] if the exe is damaged or a file can't be written.
pub fn unpack(folder: &Path) -> Result<usize, BundleError> {
    ARCHIVE.map_or(Ok(0), |archive| unpack_archive(archive, folder))
}

fn unpack_archive(archive: &[u8], folder: &Path) -> Result<usize, BundleError> {
    let mut archive = zip::ZipArchive::new(Cursor::new(archive)).map_err(BundleError::Damaged)?;
    remove_old_scripts(&archive, folder)?;
    let mut written = 0;
    for index in 0..archive.len() {
        let mut entry = archive.by_index(index).map_err(BundleError::Damaged)?;
        let Some(name) = entry.enclosed_name() else {
            continue;
        };
        let mut data = Vec::new();
        entry
            .read_to_end(&mut data)
            .map_err(|error| BundleError::Damaged(error.into()))?;
        let path = folder.join(name);
        if std::fs::read(&path).is_ok_and(|current| current == data) {
            continue;
        }
        let write = || {
            if let Some(parent) = path.parent() {
                std::fs::create_dir_all(parent)?;
            }
            std::fs::write(&path, &data)
        };
        write().map_err(|source| BundleError::Write {
            path: path.clone(),
            source,
        })?;
        written += 1;
    }
    Ok(written)
}

/// Deletes scripts of BDSM's own mod that this version no longer has.
fn remove_old_scripts(
    archive: &zip::ZipArchive<Cursor<&[u8]>>,
    folder: &Path,
) -> Result<(), BundleError> {
    let scripts = folder.join(OWN_MOD).join("Scripts");
    let Ok(entries) = std::fs::read_dir(&scripts) else {
        return Ok(());
    };
    for path in entries.filter_map(|entry| entry.ok().map(|entry| entry.path())) {
        let file = path.file_name().unwrap_or_default().to_string_lossy();
        let packed = format!("{OWN_MOD}/Scripts/{file}");
        if path.is_file() && archive.index_for_name(&packed).is_none() {
            std::fs::remove_file(&path).map_err(|source| BundleError::Write { path, source })?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::io::Write as _;

    use zip::write::SimpleFileOptions;

    use super::*;

    fn pack(files: &[(&str, &str)]) -> Vec<u8> {
        let mut archive = zip::ZipWriter::new(Cursor::new(Vec::new()));
        for (name, text) in files {
            archive
                .start_file(*name, SimpleFileOptions::default())
                .unwrap();
            archive.write_all(text.as_bytes()).unwrap();
        }
        archive.finish().unwrap().into_inner()
    }

    #[test]
    fn only_missing_and_changed_files_are_written() {
        let root = tempfile::tempdir().unwrap();
        let archive = pack(&[("guard.dll", "guard"), ("ue4ss/UE4SS.dll", "ue4ss")]);
        assert_eq!(unpack_archive(&archive, root.path()).unwrap(), 2);
        assert_eq!(unpack_archive(&archive, root.path()).unwrap(), 0);

        std::fs::write(root.path().join("guard.dll"), "tampered").unwrap();
        assert_eq!(unpack_archive(&archive, root.path()).unwrap(), 1);
        let guard = std::fs::read_to_string(root.path().join("guard.dll")).unwrap();
        assert_eq!(guard, "guard");
    }

    #[test]
    fn saves_stay_and_old_scripts_go() {
        let root = tempfile::tempdir().unwrap();
        let scripts = root.path().join(OWN_MOD).join("Scripts");
        std::fs::create_dir_all(&scripts).unwrap();
        std::fs::write(scripts.join("old.lua"), "").unwrap();
        std::fs::create_dir_all(root.path().join("profile")).unwrap();
        std::fs::write(root.path().join("profile/save"), "mine").unwrap();

        let archive = pack(&[("ue4ss/Mods/BDSM/Scripts/main.lua", "new")]);
        unpack_archive(&archive, root.path()).unwrap();

        assert!(!scripts.join("old.lua").exists());
        assert!(scripts.join("main.lua").exists());
        assert!(root.path().join("profile/save").exists());
    }

    #[test]
    fn paths_outside_the_folder_are_skipped() {
        let root = tempfile::tempdir().unwrap();
        let inner = root.path().join("data");
        unpack_archive(&pack(&[("../evil", "x")]), &inner).unwrap();
        assert!(!root.path().join("evil").exists());
    }
}

//! Unpacks the files that come with BDSM; see [`crate::files`] for where they are from.

use std::borrow::Cow;
use std::collections::BTreeMap;
use std::io::{Cursor, Read as _};
use std::path::{Path, PathBuf};

use thiserror::Error;

/// BDSM's own in-game mod, inside the unpacked folder.
const OWN_MOD: &str = "ue4ss/Mods/BDSM";

/// Where the mods that come with BDSM are, inside the unpacked folder. They are copied
/// from there to the player's mods.
pub const SHIPPED_MODS: &str = "mods";

/// The files of a release, as two ZIP files.
#[derive(Debug, Clone)]
pub struct Bundle {
    /// The guard, UE4SS, BDSM's scripts and the licences.
    pub files: Cow<'static, [u8]>,
    /// The mods for players, each in a folder with its ID.
    pub mods: Cow<'static, [u8]>,
}

/// Errors from unpacking.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum BundleError {
    /// The packed files can't be read.
    #[error("BDSM's files are damaged; download BDSM again")]
    Damaged(#[source] zip::result::ZipError),
    /// A folder can't be read.
    #[error("could not read {path}")]
    Read {
        /// The folder.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
    /// A file can't be written.
    #[error("could not write {path}")]
    Write {
        /// The file or folder.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
}

impl Bundle {
    /// Brings the files in `folder` in line with this version of BDSM.
    ///
    /// Missing and changed files are written again; others stay untouched. Returns
    /// how many were written.
    ///
    /// # Errors
    ///
    /// Returns [`BundleError`] if a ZIP file is damaged or a file can't be written.
    pub fn unpack(&self, folder: &Path) -> Result<usize, BundleError> {
        let written = unpack_archive(&self.files, folder, &format!("{OWN_MOD}/Scripts"))?;
        // Old files are removed, or else a copy would not be equal to what this version
        // ships.
        Ok(written + unpack_archive(&self.mods, &folder.join(SHIPPED_MODS), "")?)
    }

    /// Brings the mods that come with BDSM into the player's `mods` folder.
    ///
    /// Must run before [`Bundle::unpack`], which replaces the copies in `data` from the
    /// last start. They show what the player changed or deleted since.
    ///
    /// # Errors
    ///
    /// Returns [`BundleError`] if a ZIP file is damaged or a file can't be read or
    /// written.
    pub fn ship_mods(
        &self,
        data: &Path,
        mods: &Path,
    ) -> Result<Vec<(String, Shipped)>, BundleError> {
        ship_mods_from(&self.mods, &data.join(SHIPPED_MODS), mods)
    }
}

/// Writes what is missing or different, and removes what is no longer packed below `own`.
fn unpack_archive(archive: &[u8], folder: &Path, own: &str) -> Result<usize, BundleError> {
    let mut archive = open(archive)?;
    remove_old(&archive, folder, own)?;
    let mut written = 0;
    for index in 0..archive.len() {
        if let Some((name, data)) = read_entry(&mut archive, index)? {
            written += usize::from(write_if_changed(&folder.join(name), &data)?);
        }
    }
    Ok(written)
}

/// What happened to a mod that comes with BDSM.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Shipped {
    /// The player has this version.
    Current,
    /// It was added or updated.
    Written,
    /// The player changed it, so it stays as it is.
    Edited,
    /// The player deleted it, so it stays away.
    Deleted,
}

/// A mod's files, by their path inside its folder.
type ModFiles = BTreeMap<PathBuf, Vec<u8>>;

fn ship_mods_from(
    archive: &[u8],
    last: &Path,
    mods: &Path,
) -> Result<Vec<(String, Shipped)>, BundleError> {
    let mut archive = open(archive)?;
    let mut shipped = BTreeMap::<String, ModFiles>::new();
    for index in 0..archive.len() {
        let Some((path, data)) = read_entry(&mut archive, index)? else {
            continue;
        };
        let mut parts = path.components();
        if let Some(id) = parts.next() {
            let id = id.as_os_str().to_string_lossy().into_owned();
            let file = parts.as_path().to_owned();
            shipped.entry(id).or_default().insert(file, data);
        }
    }
    shipped
        .into_iter()
        .map(|(id, files)| {
            let result = ship_mod(&files, &last.join(&id), &mods.join(&id))?;
            Ok((id, result))
        })
        .collect()
}

fn ship_mod(new: &ModFiles, last: &Path, target: &Path) -> Result<Shipped, BundleError> {
    if !target.exists() && last.exists() {
        return Ok(Shipped::Deleted);
    }
    let (last, current) = (read_folder(last)?, read_folder(target)?);
    // Files of either version are fine, in case an update was interrupted.
    let is_ours = |(path, data): (&PathBuf, &Vec<u8>)| {
        new.get(path) == Some(data) || last.get(path) == Some(data)
    };
    if !current.iter().all(is_ours) {
        return Ok(Shipped::Edited);
    }
    let mut result = Shipped::Current;
    for (path, data) in new {
        if write_if_changed(&inside(target, path), data)? {
            result = Shipped::Written;
        }
    }
    for path in current.keys().filter(|path| !new.contains_key(*path)) {
        let path = inside(target, path);
        std::fs::remove_file(&path).map_err(|source| BundleError::Write { path, source })?;
        result = Shipped::Written;
    }
    Ok(result)
}

/// The main file of a modpack is no folder, so the path inside of it is empty.
fn inside(target: &Path, path: &Path) -> PathBuf {
    if path.as_os_str().is_empty() {
        target.to_owned()
    } else {
        target.join(path)
    }
}

/// Returns whether two folders have the same files.
///
/// # Errors
///
/// Returns [`BundleError`] if a file can't be read.
pub fn same_files(one: &Path, other: &Path) -> Result<bool, BundleError> {
    Ok(read_folder(one)? == read_folder(other)?)
}

/// Reads all files in a folder, or a single file. A missing folder has none.
fn read_folder(folder: &Path) -> Result<ModFiles, BundleError> {
    fn add(folder: &Path, inside: &Path, files: &mut ModFiles) -> std::io::Result<()> {
        for entry in std::fs::read_dir(folder)? {
            let path = entry?.path();
            let name = inside.join(path.file_name().unwrap_or_default());
            if path.is_dir() {
                add(&path, &name, files)?;
            } else {
                files.insert(name, std::fs::read(&path)?);
            }
        }
        Ok(())
    }
    let mut files = ModFiles::new();
    if folder.is_file() {
        let data = std::fs::read(folder).map_err(|source| BundleError::Read {
            path: folder.to_owned(),
            source,
        })?;
        files.insert(PathBuf::new(), data);
    } else if folder.exists() {
        add(folder, Path::new(""), &mut files).map_err(|source| BundleError::Read {
            path: folder.to_owned(),
            source,
        })?;
    }
    Ok(files)
}

fn open(archive: &[u8]) -> Result<zip::ZipArchive<Cursor<&[u8]>>, BundleError> {
    zip::ZipArchive::new(Cursor::new(archive)).map_err(BundleError::Damaged)
}

/// Returns a file's path and content, or nothing if the path leads outside.
fn read_entry(
    archive: &mut zip::ZipArchive<Cursor<&[u8]>>,
    index: usize,
) -> Result<Option<(PathBuf, Vec<u8>)>, BundleError> {
    let mut entry = archive.by_index(index).map_err(BundleError::Damaged)?;
    let Some(name) = entry.enclosed_name() else {
        return Ok(None);
    };
    let mut data = Vec::new();
    entry
        .read_to_end(&mut data)
        .map_err(|error| BundleError::Damaged(error.into()))?;
    Ok(Some((name, data)))
}

/// Returns whether the file had to be written.
fn write_if_changed(path: &Path, data: &[u8]) -> Result<bool, BundleError> {
    if std::fs::read(path).is_ok_and(|current| current == data) {
        return Ok(false);
    }
    let write = || {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::write(path, data)
    };
    write().map_err(|source| BundleError::Write {
        path: path.to_owned(),
        source,
    })?;
    Ok(true)
}

/// Deletes files below `inside` that this version no longer has.
fn remove_old(
    archive: &zip::ZipArchive<Cursor<&[u8]>>,
    folder: &Path,
    inside: &str,
) -> Result<(), BundleError> {
    let Ok(entries) = std::fs::read_dir(folder.join(inside)) else {
        return Ok(());
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let packed = Path::new(inside).join(&name);
        let packed = packed.to_string_lossy().replace('\\', "/");
        let path = entry.path();
        // Links are never followed.
        if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
            remove_old(archive, folder, &packed)?;
        } else if archive.index_for_name(&packed).is_none() {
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
        assert_eq!(unpack_archive(&archive, root.path(), "ue4ss").unwrap(), 2);
        assert_eq!(unpack_archive(&archive, root.path(), "ue4ss").unwrap(), 0);

        std::fs::write(root.path().join("guard.dll"), "tampered").unwrap();
        assert_eq!(unpack_archive(&archive, root.path(), "ue4ss").unwrap(), 1);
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
        unpack_archive(&archive, root.path(), "ue4ss").unwrap();

        assert!(!scripts.join("old.lua").exists());
        assert!(scripts.join("main.lua").exists());
        assert!(root.path().join("profile/save").exists());
    }

    #[test]
    fn shipped_mods_are_updated_but_never_forced_on_the_player() {
        let root = tempfile::tempdir().unwrap();
        let (data, mods) = (root.path().join("data"), root.path().join("mods"));
        let start = |files: &[(&str, &str)]| {
            let archive = pack(files);
            let result = ship_mods_from(&archive, &data.join(SHIPPED_MODS), &mods).unwrap();
            unpack_archive(&archive, &data.join(SHIPPED_MODS), "").unwrap();
            assert_eq!(result.len(), 1);
            assert_eq!(result[0].0, "hud");
            result[0].1
        };
        let first = [("hud/mod.toml", "1"), ("hud/Scripts/a.lua", "a")];
        let second = [("hud/mod.toml", "2"), ("hud/Scripts/b.lua", "b")];
        let third = [("hud/mod.toml", "3")];
        let manifest = mods.join("hud/mod.toml");
        let read = || std::fs::read_to_string(&manifest).unwrap();

        assert_eq!(start(&first), Shipped::Written);
        assert_eq!(start(&first), Shipped::Current);
        assert_eq!(start(&second), Shipped::Written);
        assert_eq!(read(), "2");
        assert!(!mods.join("hud/Scripts/a.lua").exists());
        assert!(!data.join("mods/hud/Scripts/a.lua").exists());
        assert!(mods.join("hud/Scripts/b.lua").exists());

        std::fs::write(&manifest, "mine").unwrap();
        assert_eq!(start(&third), Shipped::Edited);
        assert_eq!(read(), "mine");

        std::fs::remove_dir_all(mods.join("hud")).unwrap();
        assert_eq!(start(&first), Shipped::Deleted);
        assert!(!mods.join("hud").exists());
    }

    #[test]
    fn modpacks_are_shipped_as_single_files() {
        let root = tempfile::tempdir().unwrap();
        let (last, mods) = (root.path().join("last"), root.path().join("mods"));
        let start = |text: &str| {
            let archive = pack(&[("own.toml", text)]);
            let result = ship_mods_from(&archive, &last, &mods).unwrap();
            unpack_archive(&archive, &last, "").unwrap();
            assert_eq!(result[0].0, "own.toml");
            result[0].1
        };
        let file = mods.join("own.toml");
        assert_eq!(start("1"), Shipped::Written);
        assert_eq!(start("1"), Shipped::Current);
        assert_eq!(start("2"), Shipped::Written);
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "2");
        std::fs::write(&file, "mine").unwrap();
        assert_eq!(start("3"), Shipped::Edited);
        std::fs::remove_file(&file).unwrap();
        assert_eq!(start("3"), Shipped::Deleted);
        assert!(!file.exists());
    }

    #[test]
    fn a_players_own_mod_with_the_same_name_stays() {
        let root = tempfile::tempdir().unwrap();
        let mods = root.path().join("mods");
        std::fs::create_dir_all(mods.join("hud")).unwrap();
        std::fs::write(mods.join("hud/mod.toml"), "other").unwrap();
        let archive = pack(&[("hud/mod.toml", "1")]);
        let result = ship_mods_from(&archive, &root.path().join("none"), &mods).unwrap();
        assert_eq!(result, [("hud".to_owned(), Shipped::Edited)]);
    }

    #[test]
    fn paths_outside_the_folder_are_skipped() {
        let root = tempfile::tempdir().unwrap();
        let inner = root.path().join("data");
        unpack_archive(&pack(&[("../evil", "x")]), &inner, "").unwrap();
        assert!(!root.path().join("evil").exists());
    }
}

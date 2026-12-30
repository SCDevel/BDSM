//! Mods that friends send each other when they join: packing them on the host's
//! side, and checking and installing them on the other.
//!
//! A package is split into parts, because Steam limits the size of a message but
//! not their number. It comes from another computer, so nothing in it is trusted:
//! names, sizes and the hash are checked. That can't tell whether a mod is
//! harmless; the menu warns about this before a download.
//!
//! New files are only put in place at the next start, as the game keeps the
//! libraries of running mods open.

use std::collections::BTreeSet;
use std::fs::File;
use std::io::{Read as _, Write as _};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard, PoisonError};

use anyhow::{Context as _, Result, ensure};
use zip::write::SimpleFileOptions;
use zip::{ZipArchive, ZipWriter};

use crate::mod_updates::Package;
use crate::modpacks::{self, PackManifest};
use crate::mods::{self, InstalledMod, MANIFEST, ModId, ModVersion};

/// Size of each part but the last. Steam takes up to 1 MB in one message. The
/// menu's Lua code has the same number.
pub const PART: u64 = 256 * 1024;
const MAX_FILES: usize = 100_000;
const MAX_PATH: usize = 200;
/// Packages from a website can always have this much inside.
const MIN_UNPACKED: u64 = 1024 * 1024 * 1024;

/// Files that Windows can run, besides everything in `dlls`.
const PROGRAMS: &[&str] = &[
    "asi", "bat", "cmd", "com", "cpl", "dll", "exe", "hta", "js", "lnk", "msi", "ocx", "ps1",
    "scr", "sys", "vbs", "wsf",
];

/// Names that Windows gives to devices, with any ending.
const DEVICES: &[&str] = &[
    "con", "prn", "aux", "nul", "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8",
    "com9", "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9",
];

/// Only one mod is packed, installed or put in place at a time.
static WORK: Mutex<()> = Mutex::new(());

fn work() -> MutexGuard<'static, ()> {
    WORK.lock().unwrap_or_else(PoisonError::into_inner)
}

/// What a package holds. Shown to the player before the download.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Contents {
    /// Size of all parts together.
    pub size: u64,
    /// Size of the files when unpacked.
    pub unpacked: u64,
    /// Whether there are files that Windows can run.
    pub programs: bool,
}

impl Contents {
    /// The text that the menu gets, and that is kept next to the parts.
    #[must_use]
    pub fn to_text(self) -> String {
        format!(
            "{} {} {}",
            self.size,
            self.unpacked,
            u8::from(self.programs)
        )
    }

    fn from_text(text: &str) -> Option<Self> {
        let mut fields = text.split(' ');
        Some(Self {
            size: fields.next()?.parse().ok()?,
            unpacked: fields.next()?.parse().ok()?,
            programs: fields.next()? == "1",
        })
    }
}

/// Written when all parts are there.
const COMPLETE: &str = "complete";

/// Writes a mod to a new folder, in parts named `1`, `2` and so on. Parts that are
/// there already are kept, because another friend may be getting them right now;
/// every start of BDSM removes them.
///
/// # Errors
///
/// Returns an error if a file can't be read or written, has a name that other
/// computers can't use, or was changed since the game started: friends compare
/// the mod with `running`, the hash from then.
pub fn pack(folder: &Path, running: &str, target: &Path) -> Result<Contents> {
    let _work = work();
    let complete = target.join(COMPLETE);
    if let Some(contents) = std::fs::read_to_string(&complete)
        .ok()
        .and_then(|text| Contents::from_text(&text))
    {
        return Ok(contents);
    }
    let item = mods::load_one(folder)?;
    ensure!(
        item.hash == running,
        "its files were changed since the game started. Restart the game"
    );
    let files = mods::files_of(folder, &item.manifest)?;
    check_names(files.iter().map(|(name, _)| name.as_str()))?;

    remove(target)?;
    std::fs::create_dir_all(target)?;
    let whole = target.join("whole.zip");
    let mut archive = ZipWriter::new(File::create(&whole)?);
    let mut unpacked = 0;
    for (name, path) in &files {
        let mut file = File::open(path).with_context(|| format!("could not read {name}"))?;
        let large = file.metadata()?.len() >= u64::from(u32::MAX);
        let options = SimpleFileOptions::default().large_file(large);
        archive.start_file(name.as_str(), options)?;
        unpacked += std::io::copy(&mut file, &mut archive)
            .with_context(|| format!("could not pack {name}"))?;
    }
    archive.finish()?.flush()?;

    let mut file = File::open(&whole)?;
    let size = file.metadata()?.len();
    for number in 1..=size.div_ceil(PART) {
        let mut part = File::create(target.join(number.to_string()))?;
        std::io::copy(&mut (&mut file).take(PART), &mut part)?;
    }
    drop(file);
    std::fs::remove_file(&whole)?;
    let contents = Contents {
        size,
        unpacked,
        programs: files.iter().any(|(name, _)| is_program(name)),
    };
    std::fs::write(complete, contents.to_text())?;
    Ok(contents)
}

/// What the player agreed to install.
#[derive(Debug, Clone, PartialEq)]
pub struct Offer {
    /// The mod.
    pub id: ModId,
    /// Its version.
    pub version: ModVersion,
    /// Its hash.
    pub hash: String,
    /// What the package holds.
    pub contents: Contents,
}

/// A mod, or the main file of a modpack, that takes the place of another copy.
#[derive(Debug, Clone, PartialEq)]
pub struct Replacement {
    /// Its ID.
    pub id: ModId,
    /// Name shown to players.
    pub name: String,
    /// Its version.
    pub version: ModVersion,
    /// The hash of a mod. Empty for a modpack, which isn't compared.
    pub hash: String,
    /// The mods that it needs.
    pub needs: Vec<ModId>,
}

impl From<InstalledMod> for Replacement {
    fn from(item: InstalledMod) -> Self {
        Self {
            id: item.manifest.id,
            name: item.manifest.name,
            version: item.manifest.version,
            hash: item.hash,
            needs: item.manifest.needs,
        }
    }
}

impl From<PackManifest> for Replacement {
    fn from(pack: PackManifest) -> Self {
        Self {
            id: pack.id,
            name: pack.name,
            version: pack.version,
            hash: String::new(),
            needs: pack.needs,
        }
    }
}

/// Reads the mod or modpack at a path.
fn read_copy(path: &Path) -> Result<Replacement> {
    if path.is_file() {
        Ok(modpacks::load_one(path)?.into())
    } else {
        Ok(mods::load_one(path)?.into())
    }
}

/// Finds the folder of a mod, or the file of a modpack, with this ID.
fn find_copy(folder: &Path, id: &ModId) -> Option<PathBuf> {
    [
        folder.join(id.as_str()),
        folder.join(modpacks::file_name(id)),
    ]
    .into_iter()
    .find(|path| path.exists())
}

/// Where mods live, and where they are kept aside. All on the same drive.
#[derive(Debug, Clone)]
pub struct Folders {
    /// The player's mods.
    pub mods: PathBuf,
    /// Copies the player may want back.
    pub backups: PathBuf,
    /// For unpacking.
    pub incoming: PathBuf,
    /// Mods that are put in place at the next start.
    pub pending: PathBuf,
    /// UE4SS's own mods, whose names can't be used.
    pub reserved: PathBuf,
}

/// What happens to the player's current copy when another one takes its place.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OldCopy {
    /// It moves to the backups.
    Keep,
    /// It is deleted.
    Delete,
    /// It moves to the backups. The new one came from there, and goes back if the
    /// player changes their mind before the next start.
    Swap,
}

impl OldCopy {
    const ALL: [Self; 3] = [Self::Keep, Self::Delete, Self::Swap];

    /// Part of the name of the folder that waits for the next start.
    const fn as_str(self) -> &'static str {
        match self {
            Self::Keep => "keep",
            Self::Delete => "delete",
            Self::Swap => "swap",
        }
    }
}

/// Unpacks the parts in `download`, for the next start.
///
/// # Errors
///
/// Returns an error if the package isn't exactly what the player agreed to, or if
/// a file can't be written. Nothing changes then.
pub fn install(
    download: &Path,
    offer: &Offer,
    old: OldCopy,
    folders: &Folders,
) -> Result<InstalledMod> {
    let _work = work();
    ensure!(
        !is_reserved(&offer.id, &folders.reserved)?,
        "`{}` is the name of one of UE4SS's own mods",
        offer.id
    );
    remove(&folders.incoming)?;
    let new = folders.incoming.join(offer.id.as_str());
    let result = join(download, offer.contents.size)
        .and_then(|package| unpack(package, &offer.contents, &new))
        .and_then(|()| check(&new, offer))
        .and_then(|item| {
            wait_for_start(&new, &offer.id, old, folders)?;
            Ok(item)
        });
    if let Err(error) = remove(&folders.incoming) {
        tracing::warn!("could not clean up: {error:#}");
    }
    result
}

/// Copies a mod from another folder, for the next start. Only the files that belong to it.
///
/// # Errors
///
/// Returns an error if the mod can't be used or a file can't be written. Nothing changes then.
pub fn install_copy(folder: &Path, old: OldCopy, folders: &Folders) -> Result<InstalledMod> {
    let _work = work();
    let manifest = mods::load_one(folder)?.manifest;
    let id = &manifest.id;
    ensure!(
        !is_reserved(id, &folders.reserved)?,
        "`{id}` is the name of one of UE4SS's own mods"
    );
    remove(&folders.incoming)?;
    let new = folders.incoming.join(id.as_str());
    let result = mods::files_of(folder, &manifest)
        .map_err(anyhow::Error::new)
        .and_then(|files| {
            check_names(files.iter().map(|(name, _)| name.as_str()))?;
            for (name, path) in files {
                let target = new.join(&name);
                std::fs::create_dir_all(target.parent().unwrap_or(&new))
                    .and_then(|()| std::fs::copy(&path, &target))
                    .with_context(|| format!("could not copy {name}"))?;
            }
            let item = mods::load_one(&new)?;
            wait_for_start(&new, id, old, folders)?;
            Ok(item)
        });
    if let Err(error) = remove(&folders.incoming) {
        tracing::warn!("could not clean up: {error:#}");
    }
    result
}

/// Unpacks mods from a website, for the next start. The player's copies are kept as
/// backups. `chosen` are those to install, of all in the package. In the ZIP, each mod is a
/// folder named like its ID; a single one can also be the whole ZIP. The main file of a
/// modpack is next to the folders.
///
/// # Errors
///
/// Returns an error if the package isn't what was announced, or if a file can't be
/// written. Nothing changes then.
pub fn install_package(
    zip: &Path,
    package: &Package,
    chosen: &[ModId],
    folders: &Folders,
) -> Result<Vec<Replacement>> {
    let _work = work();
    for id in chosen {
        ensure!(
            !is_reserved(id, &folders.reserved)?,
            "`{id}` is the name of one of UE4SS's own mods"
        );
    }
    remove(&folders.incoming)?;
    let result = unpack_mods(zip, package, chosen, folders);
    if let Err(error) = remove(&folders.incoming) {
        tracing::warn!("could not clean up: {error:#}");
    }
    result
}

fn unpack_mods(
    zip: &Path,
    package: &Package,
    chosen: &[ModId],
    folders: &Folders,
) -> Result<Vec<Replacement>> {
    let size = std::fs::metadata(zip)?.len();
    let mut archive = open_package(File::open(zip).context("could not read the download")?)?;
    let mut names = names_in(&mut archive, true)?;
    if let Some((id, _)) = package.mods.first_key_value()
        && package.mods.len() == 1
        && names.iter().any(|(_, name)| name == MANIFEST)
    {
        for (_, name) in &mut names {
            *name = format!("{id}/{name}");
        }
    }
    let mut programs = false;
    for (_, name) in &names {
        let (folder, inside) = name.split_once('/').unwrap_or((name, ""));
        ensure!(
            package.mods.keys().any(|id| if inside.is_empty() {
                modpacks::file_name(id) == folder
            } else {
                id.as_str() == folder
            }),
            "{name:?} is not in the folder of a mod that was announced"
        );
        programs |= is_program(inside);
    }
    ensure!(package.programs || !programs, UNEXPECTED_PROGRAMS);
    // Unknown, but a small file must not fill the drive.
    let most = size.saturating_mul(20).max(MIN_UNPACKED);
    write_files(&mut archive, names, &folders.incoming, most)?;

    let mut items = Vec::new();
    for (id, version) in &package.mods {
        let item = find_copy(&folders.incoming, id)
            .context("it is missing")
            .and_then(|path| read_copy(&path))
            .with_context(|| format!("the mod `{id}` in the package can't be used"))?;
        ensure!(
            item.version == *version,
            "the package has version {} of `{id}`, not {}",
            item.version.as_str(),
            version.as_str()
        );
        items.push(item);
    }
    items.retain(|item| chosen.contains(&item.id));
    ensure!(
        items.len() == chosen.len(),
        "the package doesn't have all of these mods"
    );
    for (index, id) in chosen.iter().enumerate() {
        let result = find_copy(&folders.incoming, id)
            .context("it is there twice")
            .and_then(|new| wait_for_start(&new, id, OldCopy::Keep, folders));
        if let Err(error) = result {
            // All of them or none.
            for id in &chosen[..=index] {
                if let Err(error) = remove(&pending_path(folders, id, OldCopy::Keep)) {
                    tracing::warn!(%id, "could not undo: {error:#}");
                }
            }
            return Err(error);
        }
    }
    Ok(items)
}

/// Puts the parts together, and removes each one when it's done.
fn join(download: &Path, size: u64) -> Result<File> {
    let path = download.join("whole.zip");
    let mut whole = File::create(&path).context("could not write the download")?;
    let mut left = size;
    for number in 1..=size.div_ceil(PART) {
        let part = download.join(number.to_string());
        let mut file = File::open(&part).context("a part of the download is missing")?;
        let copied = std::io::copy(&mut (&mut file).take(PART + 1), &mut whole)
            .context("could not write the download")?;
        ensure!(copied == left.min(PART), "the download is damaged");
        left -= copied;
        drop(file);
        std::fs::remove_file(&part)?;
    }
    drop(whole);
    File::open(&path).context("could not read the download")
}

const UNEXPECTED_PROGRAMS: &str = "it has programs, but was offered without any";

fn unpack(package: File, contents: &Contents, target: &Path) -> Result<()> {
    let mut archive = open_package(package)?;
    let names = names_in(&mut archive, false)?;
    ensure!(
        contents.programs || !names.iter().any(|(_, name)| is_program(name)),
        UNEXPECTED_PROGRAMS
    );
    write_files(&mut archive, names, target, contents.unpacked)
}

fn open_package(package: File) -> Result<ZipArchive<File>> {
    let archive = ZipArchive::new(package).context("the download is not a mod package")?;
    ensure!(archive.len() <= MAX_FILES, "it has too many files");
    Ok(archive)
}

/// Lists the files, by their place in the package. Those that weren't made by BDSM can
/// also list `folders`.
fn names_in(archive: &mut ZipArchive<File>, folders: bool) -> Result<Vec<(usize, String)>> {
    let mut names = Vec::with_capacity(archive.len());
    for index in 0..archive.len() {
        let entry = archive.by_index(index).context("the download is damaged")?;
        if folders && entry.is_dir() {
            continue;
        }
        ensure!(entry.is_file(), "it holds something else than files");
        let name = entry.name().context("the download is damaged")?;
        names.push((index, name.into_owned()));
    }
    Ok(names)
}

/// Unpacks files, `most` bytes at the most.
fn write_files(
    archive: &mut ZipArchive<File>,
    names: Vec<(usize, String)>,
    target: &Path,
    most: u64,
) -> Result<()> {
    check_names(names.iter().map(|(_, name)| name.as_str()))?;
    // The sizes in the package can be wrong, so what comes out is counted.
    let mut left = most;
    for (index, name) in names {
        let path = target.join(&name);
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let entry = archive.by_index(index).context("the download is damaged")?;
        // A new file, so nothing in the package can write to the same one twice.
        let mut file =
            File::create_new(&path).with_context(|| format!("could not write {name:?}"))?;
        let copied = std::io::copy(&mut entry.take(left.saturating_add(1)), &mut file)
            .with_context(|| format!("could not unpack {name:?}"))?;
        left = left
            .checked_sub(copied)
            .context("it is larger than announced")?;
    }
    Ok(())
}

/// Makes sure that the unpacked files are the offered mod, and nothing else.
fn check(new: &Path, offer: &Offer) -> Result<InstalledMod> {
    let item = mods::load_one(new)?;
    ensure!(
        item.manifest.version == offer.version && item.hash == offer.hash,
        "the files are not the ones the host uses"
    );
    // The hash only covers files that belong to the mod.
    let known = mods::files_of(new, &item.manifest)?.len();
    ensure!(
        count_files(new)? == known,
        "it has files that its {MANIFEST} doesn't name"
    );
    Ok(item)
}

fn count_files(folder: &Path) -> Result<usize> {
    let mut count = 0;
    for entry in std::fs::read_dir(folder)? {
        let path = entry?.path();
        count += if path.is_dir() {
            count_files(&path)?
        } else {
            1
        };
    }
    Ok(count)
}

/// Brings back the copy of a mod that comes with BDSM, at the next start.
///
/// # Errors
///
/// Returns an error if BDSM has no such mod or a file can't be written.
pub fn restore_original(originals: &Path, id: &ModId, folders: &Folders) -> Result<Replacement> {
    let _work = work();
    let original =
        find_copy(originals, id).with_context(|| format!("`{id}` does not come with BDSM"))?;
    remove(&folders.incoming)?;
    if original.is_file() {
        let pack = modpacks::load_one(&original)?;
        let new = folders.incoming.join(modpacks::file_name(id));
        std::fs::create_dir_all(&folders.incoming)?;
        std::fs::copy(&original, &new).context("could not copy the file")?;
        wait_for_start(&new, id, OldCopy::Keep, folders)?;
        return Ok(pack.into());
    }
    let item = mods::load_one(&original)?;
    let new = folders.incoming.join(id.as_str());
    for (name, path) in mods::files_of(&original, &item.manifest)? {
        let target = new.join(&name);
        if let Some(parent) = target.parent() {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::copy(path, target).with_context(|| format!("could not write {name}"))?;
    }
    wait_for_start(&new, id, OldCopy::Keep, folders)?;
    Ok(item.into())
}

/// Brings back a copy that was kept aside, at the next start.
///
/// # Errors
///
/// Returns an error if there is no such copy or a folder can't be moved.
pub fn restore(backup: &Backup, folders: &Folders) -> Result<Replacement> {
    let _work = work();
    let from = backup_path(&folders.backups, backup)?;
    let item = read_copy(&from)?;
    wait_for_start(&from, &backup.id, OldCopy::Swap, folders)?;
    if let Some(empty) = from.parent() {
        remove(empty)?;
    }
    Ok(item)
}

fn pending_path(folders: &Folders, id: &ModId, old: OldCopy) -> PathBuf {
    // An ID has no dots, so the two parts stay apart.
    folders.pending.join(format!("{id}.{}", old.as_str()))
}

/// Returns the main file of a modpack that waits for the next start.
#[must_use]
pub fn pending_pack(id: &ModId, folders: &Folders) -> Option<PackManifest> {
    OldCopy::ALL
        .into_iter()
        .map(|old| pending_path(folders, id, old).join(modpacks::file_name(id)))
        .find_map(|path| modpacks::load_one(&path).ok())
}

/// Returns the mod's copy that waits for the next start.
///
/// # Errors
///
/// Returns an error if there is none, or if it isn't a usable mod.
pub fn load_pending(id: &ModId, folders: &Folders) -> Result<InstalledMod> {
    let path = OldCopy::ALL
        .into_iter()
        .map(|old| pending_path(folders, id, old).join(id.as_str()))
        .find(|path| path.exists())
        .with_context(|| format!("there is no mod `{id}`"))?;
    Ok(mods::load_one(&path)?)
}

/// Moves `new` to where the next start finds it, instead of an earlier choice.
fn wait_for_start(new: &Path, id: &ModId, old: OldCopy, folders: &Folders) -> Result<()> {
    for earlier in OldCopy::ALL {
        let wrapper = pending_path(folders, id, earlier);
        if earlier == OldCopy::Swap
            && let Some(copy) = find_copy(&wrapper, id)
        {
            set_aside(&copy, id, folders)?;
        }
        remove(&wrapper)?;
    }
    let wrapper = pending_path(folders, id, old);
    std::fs::create_dir_all(&wrapper).context("could not create the folder for new mods")?;
    let name = new.file_name().context("there is nothing to move")?;
    std::fs::rename(new, wrapper.join(name)).context("could not move the new files")
}

/// Puts everything in place that was chosen while the game was running. Call
/// before the game starts. Returns what happened to each mod.
///
/// # Errors
///
/// Returns an error if the waiting mods can't be listed.
pub fn put_in_place(folders: &Folders) -> Result<Vec<(ModId, Result<()>)>> {
    let _work = work();
    let mut results = Vec::new();
    if !folders.pending.exists() {
        return Ok(results);
    }
    for entry in std::fs::read_dir(&folders.pending)? {
        let wrapper = entry?.path();
        let name = wrapper.file_name().unwrap_or_default().to_string_lossy();
        let Some((id, old)) = name.split_once('.') else {
            continue;
        };
        let old = OldCopy::ALL.into_iter().find(|item| item.as_str() == old);
        let (Ok(id), Some(old)) = (id.parse::<ModId>(), old) else {
            continue;
        };
        // Without it, the last start was interrupted after the replacement.
        let result = match find_copy(&wrapper, &id) {
            Some(new) => swap(&new, &id, old, folders),
            None => Ok(()),
        }
        .and_then(|()| remove(&wrapper));
        results.push((id, result));
    }
    Ok(results)
}

/// Puts `new` into the mods folder. If that fails, the old copy is back where it was.
fn swap(new: &Path, id: &ModId, old: OldCopy, folders: &Folders) -> Result<()> {
    let name = new.file_name().context("there is nothing to move")?;
    std::fs::create_dir_all(&folders.mods)?;
    // A mod can become a modpack.
    let current = find_copy(&folders.mods, id);
    let backup = match &current {
        Some(current) => Some(set_aside(current, id, folders)?),
        None => None,
    };
    if let Err(error) = std::fs::rename(new, folders.mods.join(name)) {
        if let (Some(backup), Some(current)) = (&backup, &current) {
            std::fs::rename(backup, current).with_context(|| {
                format!(
                    "could not put your copy back; it is in {}",
                    backup.display()
                )
            })?;
            remove(backup.parent().unwrap_or(backup))?;
        }
        return Err(error).context("could not put the mod into the mods folder");
    }
    if let (Some(backup), OldCopy::Delete) = (backup, old) {
        remove(backup.parent().unwrap_or(&backup))?;
    }
    Ok(())
}

/// Moves a mod to the backups. Returns where it is.
pub(crate) fn set_aside(target: &Path, id: &ModId, folders: &Folders) -> Result<PathBuf> {
    let number = list_backups(&folders.backups)
        .iter()
        .filter(|backup| backup.id == *id)
        .map(|backup| backup.number)
        .max()
        .unwrap_or(0)
        + 1;
    let name = target.file_name().context("there is nothing to move")?;
    let wrapper = folders.backups.join(format!("{id}.{number}"));
    let backup = wrapper.join(name);
    std::fs::create_dir_all(&wrapper).context("could not create the backup folder")?;
    if let Err(error) = std::fs::rename(target, &backup) {
        remove(&wrapper)?;
        return Err(error)
            .context("could not move your copy; is one of its files open in another program?");
    }
    Ok(backup)
}

fn backup_path(backups: &Path, backup: &Backup) -> Result<PathBuf> {
    // An ID has no dots, so the two parts stay apart.
    let wrapper = backups.join(format!("{}.{}", backup.id, backup.number));
    find_copy(&wrapper, &backup.id).context("this backup is no longer there")
}

/// A mod's copy that was kept aside.
#[derive(Debug, Clone, PartialEq)]
pub struct Backup {
    /// The mod.
    pub id: ModId,
    /// Tells several copies apart; higher is newer.
    pub number: u32,
}

/// Lists the copies that were kept aside, the newest first for each mod.
#[must_use]
pub fn list_backups(backups: &Path) -> Vec<Backup> {
    let mut list: Vec<_> = std::fs::read_dir(backups)
        .into_iter()
        .flatten()
        .filter_map(|entry| {
            let name = entry.ok()?.file_name();
            let (id, number) = name.to_str()?.split_once('.')?;
            Some(Backup {
                id: id.parse().ok()?,
                number: number.parse().ok()?,
            })
        })
        .collect();
    list.sort_by(|a, b| a.id.cmp(&b.id).then(b.number.cmp(&a.number)));
    list
}

/// Reads a copy that was kept aside.
///
/// # Errors
///
/// Returns an error if it isn't a usable mod or modpack.
pub fn load_backup(backups: &Path, backup: &Backup) -> Result<Replacement> {
    read_copy(&backup_path(backups, backup)?)
}

fn remove(path: &Path) -> Result<()> {
    match std::fs::remove_dir_all(path) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
            Err(error).with_context(|| format!("could not delete {}", path.display()))
        }
        _ => Ok(()),
    }
}

/// Whether UE4SS would mistake the mod for one of its own.
pub(crate) fn is_reserved(id: &ModId, reserved: &Path) -> Result<bool> {
    if !reserved.exists() {
        return Ok(false);
    }
    for entry in std::fs::read_dir(reserved)? {
        if entry?
            .file_name()
            .to_string_lossy()
            .eq_ignore_ascii_case(id.as_str())
        {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Checks names from another computer, or for one.
pub(crate) fn check_names<'a>(names: impl Iterator<Item = &'a str>) -> Result<()> {
    let mut seen = BTreeSet::new();
    for name in names {
        ensure!(is_plain(name), "{name:?} is not a name that can be shared");
        // Windows doesn't tell them apart.
        ensure!(seen.insert(name.to_lowercase()), "{name:?} is in it twice");
        ensure!(seen.len() <= MAX_FILES, "it has too many files");
    }
    Ok(())
}

/// Whether Windows takes this name for a device, such as `nul.txt`.
pub(crate) fn is_device(name: &str) -> bool {
    let stem = name.split('.').next().unwrap_or_default().trim_end();
    DEVICES.contains(&stem.to_lowercase().as_str())
}

/// Whether this is a path below the mod's folder that Windows takes as it is.
pub(crate) fn is_plain(name: &str) -> bool {
    let fine = |part: &str| {
        !part.is_empty()
            && !part.ends_with(['.', ' '])
            && !part.contains(|letter: char| letter.is_control() || r#"<>:"\|?*"#.contains(letter))
            && !is_device(part)
    };
    name.len() <= MAX_PATH && name.split('/').all(fine)
}

pub(crate) fn is_program(name: &str) -> bool {
    name.starts_with("dlls/")
        || name
            .rsplit_once('.')
            .is_some_and(|(_, ending)| PROGRAMS.contains(&ending.to_lowercase().as_str()))
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use super::*;

    struct Player {
        root: tempfile::TempDir,
        folders: Folders,
    }

    impl Player {
        fn new() -> Self {
            let root = tempfile::tempdir().unwrap();
            let folders = Folders {
                mods: root.path().join("mods"),
                backups: root.path().join("mods-backup"),
                incoming: root.path().join("incoming"),
                pending: root.path().join("pending"),
                reserved: root.path().join("ue4ss"),
            };
            std::fs::create_dir_all(&folders.mods).unwrap();
            Self { root, folders }
        }

        fn add(&self, version: &str, script: &str) -> InstalledMod {
            let folder = self.folders.mods.join("hud");
            for (name, text) in [
                (
                    MANIFEST,
                    &*format!(
                        "id = \"hud\"\nname = \"HUD\"\nversion = \"{version}\"\nfiles = [\"assets\"]\n"
                    ),
                ),
                ("Scripts/main.lua", script),
                ("dlls/main.dll", "MZ"),
                ("assets/my picture ü.png", "png"),
            ] {
                let path = folder.join(name);
                std::fs::create_dir_all(path.parent().unwrap()).unwrap();
                std::fs::write(path, text).unwrap();
            }
            mods::load_one(&folder).unwrap()
        }

        fn main(&self) -> String {
            std::fs::read_to_string(self.folders.mods.join("hud/Scripts/main.lua")).unwrap()
        }

        fn restart(&self) {
            for (_, result) in put_in_place(&self.folders).unwrap() {
                result.unwrap();
            }
        }

        fn backups(&self) -> Vec<Backup> {
            list_backups(&self.folders.backups)
        }
    }

    /// Packs the host's mod, and copies the parts as Steam would.
    fn send(host: &Player, item: &InstalledMod, guest: &Player) -> (PathBuf, Offer) {
        let shared = host.root.path().join("share");
        let contents = pack(&host.folders.mods.join("hud"), &item.hash, &shared).unwrap();
        let download = guest.root.path().join("download");
        remove(&download).unwrap();
        std::fs::create_dir(&download).unwrap();
        for number in 1..=contents.size.div_ceil(PART) {
            let name = number.to_string();
            std::fs::copy(shared.join(&name), download.join(&name)).unwrap();
        }
        let offer = Offer {
            id: item.manifest.id.clone(),
            version: item.manifest.version.clone(),
            hash: item.hash.clone(),
            contents,
        };
        (download, offer)
    }

    #[test]
    fn a_large_mod_arrives_as_it_was_sent() {
        let (host, guest) = (Player::new(), Player::new());
        // Random enough that it can't be compressed into one part.
        let mut number = 1_u32;
        let script: String = (0..PART * 3)
            .map(|_| {
                number = number.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                char::from(b' ' + (number >> 24) as u8 % 90)
            })
            .collect();
        let sent = host.add("2", &script);
        std::fs::write(host.folders.mods.join("hud/private.log"), "mine").unwrap();
        let (download, offer) = send(&host, &sent, &guest);
        assert!(offer.contents.size > 2 * PART);
        assert!(offer.contents.programs);

        let got = install(&download, &offer, OldCopy::Keep, &guest.folders).unwrap();
        assert_eq!(got.hash, sent.hash);
        // The game still runs, so nothing changes yet.
        let folder = guest.folders.mods.join("hud");
        assert!(!folder.exists());
        assert_eq!(
            load_pending(&offer.id, &guest.folders).unwrap().hash,
            sent.hash
        );
        guest.restart();
        assert_eq!(guest.main(), script);
        assert!(folder.join("dlls/main.dll").exists());
        assert!(folder.join("assets/my picture ü.png").exists());
        assert!(!folder.join("private.log").exists());
        assert!(guest.backups().is_empty());
        assert!(!guest.folders.incoming.exists());
        assert!(load_pending(&offer.id, &guest.folders).is_err());
    }

    #[test]
    fn the_players_own_copy_can_come_back() {
        let (host, guest) = (Player::new(), Player::new());
        let sent = host.add("2", "host");
        let mine = guest.add("1", "mine");
        let (download, offer) = send(&host, &sent, &guest);
        install(&download, &offer, OldCopy::Keep, &guest.folders).unwrap();
        assert_eq!(guest.main(), "mine");
        guest.restart();
        assert_eq!(guest.main(), "host");
        let backups = guest.backups();
        assert_eq!(backups.len(), 1);
        let kept = load_backup(&guest.folders.backups, &backups[0]).unwrap();
        assert_eq!(kept.hash, mine.hash);

        restore(&backups[0], &guest.folders).unwrap();
        assert!(guest.backups().is_empty());
        // Another choice before the restart doesn't lose it.
        let (download, _) = send(&host, &sent, &guest);
        install(&download, &offer, OldCopy::Delete, &guest.folders).unwrap();
        let backups = guest.backups();
        assert_eq!(backups.len(), 1);
        restore(&backups[0], &guest.folders).unwrap();
        guest.restart();
        assert_eq!(guest.main(), "mine");
        assert_eq!(guest.backups().len(), 1);

        let (download, _) = send(&host, &sent, &guest);
        install(&download, &offer, OldCopy::Delete, &guest.folders).unwrap();
        guest.restart();
        assert_eq!(guest.main(), "host");
        // Only the older copy is left.
        assert_eq!(guest.backups().len(), 1);
    }

    #[test]
    fn other_files_than_offered_change_nothing() {
        let (host, guest) = (Player::new(), Player::new());
        let sent = host.add("2", "host");
        guest.add("1", "mine");
        let (_, real) = send(&host, &sent, &guest);
        let with = |change: fn(&mut Offer)| {
            let mut offer = real.clone();
            change(&mut offer);
            offer
        };
        for wrong in [
            with(|offer| offer.hash = "0".repeat(64)),
            with(|offer| offer.id = "other".parse().unwrap()),
            with(|offer| offer.contents.programs = false),
            with(|offer| offer.contents.unpacked -= 1),
            with(|offer| offer.contents.size -= 1),
            with(|offer| offer.contents.size += PART),
        ] {
            let (download, _) = send(&host, &sent, &guest);
            assert!(install(&download, &wrong, OldCopy::Delete, &guest.folders).is_err());
        }
        std::fs::create_dir_all(guest.folders.reserved.join("Hud")).unwrap();
        let (download, _) = send(&host, &sent, &guest);
        assert!(install(&download, &real, OldCopy::Delete, &guest.folders).is_err());
        guest.restart();
        assert_eq!(guest.main(), "mine");
        assert!(!guest.folders.mods.join("other").exists());
        assert!(guest.backups().is_empty());
    }

    /// Installs a package made by hand, with the right hash for its files.
    fn install_made(files: &[(&str, &str)], unpacked: u64) -> Result<()> {
        let guest = Player::new();
        let mut archive = ZipWriter::new(Cursor::new(Vec::new()));
        for (name, text) in files {
            archive
                .start_file(*name, SimpleFileOptions::default())
                .unwrap();
            archive.write_all(text.as_bytes()).unwrap();
        }
        let data = archive.finish().unwrap().into_inner();
        let download = guest.root.path().join("download");
        std::fs::create_dir(&download).unwrap();
        std::fs::write(download.join("1"), &data).unwrap();
        // What an honest copy of the usual files would give.
        let honest = guest.root.path().join("honest/hud");
        std::fs::create_dir_all(honest.join("Scripts")).unwrap();
        for (name, text) in files.iter().take(2) {
            std::fs::write(honest.join(name), text).unwrap();
        }
        let item = mods::load_one(&honest).unwrap();
        let offer = Offer {
            id: item.manifest.id,
            version: item.manifest.version,
            hash: item.hash,
            contents: Contents {
                size: data.len() as u64,
                unpacked,
                programs: true,
            },
        };
        let result = install(&download, &offer, OldCopy::Keep, &guest.folders);
        assert!(!guest.root.path().join("evil").exists());
        assert!(!guest.root.path().join("incoming/evil").exists());
        result.map(|_| ())
    }

    const TOML: (&str, &str) = (MANIFEST, "id = \"hud\"\nname = \"HUD\"\nversion = \"1\"\n");
    const MAIN: (&str, &str) = ("Scripts/main.lua", "");

    #[test]
    fn dangerous_names_and_hidden_files_are_refused() {
        install_made(&[TOML, MAIN], 1000).unwrap();
        for name in [
            "Scripts/../../evil",
            "../evil",
            "../../evil",
            "Scripts/..\\evil",
            "Scripts//evil",
            "/evil",
            "C:/evil",
            "C:evil",
            "Scripts/nul.lua",
            "Scripts/con .lua",
            "Scripts/a:b.lua",
            "Scripts/end.",
            "Scripts/end ",
            "Scripts/line\nbreak",
            "Scripts/MAIN.lua",
            "enabled.txt",
            "hidden.dll",
        ] {
            assert!(
                install_made(&[TOML, MAIN, (name, "x")], 1000).is_err(),
                "{name:?}"
            );
        }
    }

    #[test]
    fn packages_cannot_grow_beyond_what_was_agreed() {
        let spaces = " ".repeat(5_000_000);
        assert!(install_made(&[TOML, ("Scripts/main.lua", &spaces)], 1000).is_err());
    }

    #[test]
    fn a_second_friend_gets_the_same_parts() {
        let host = Player::new();
        let item = host.add("1", "a");
        let (folder, shared) = (
            host.folders.mods.join("hud"),
            host.root.path().join("share"),
        );
        let first = pack(&folder, &item.hash, &shared).unwrap();
        // The first friend still needs this file, so it must not be written again.
        std::fs::write(shared.join("1"), "in use").unwrap();
        assert_eq!(pack(&folder, &item.hash, &shared).unwrap(), first);
        assert_eq!(std::fs::read(shared.join("1")).unwrap(), b"in use");
        // Without the mark, packing was interrupted.
        std::fs::remove_file(shared.join(COMPLETE)).unwrap();
        assert_eq!(pack(&folder, &item.hash, &shared).unwrap(), first);
        assert_ne!(std::fs::read(shared.join("1")).unwrap(), b"in use");
    }

    #[test]
    fn changed_files_are_not_sent() {
        let host = Player::new();
        host.add("1", "a");
        let shared = host.root.path().join("share");
        assert!(pack(&host.folders.mods.join("hud"), "other", &shared).is_err());
        assert!(!shared.exists());
    }

    #[test]
    fn the_original_can_be_restored() {
        let (bdsm, player) = (Player::new(), Player::new());
        bdsm.add("1", "original");
        player.add("1", "changed");
        let id = "hud".parse().unwrap();
        restore_original(&bdsm.folders.mods, &id, &player.folders).unwrap();
        player.restart();
        assert_eq!(player.main(), "original");
        assert_eq!(player.backups().len(), 1);
        let none = "none".parse().unwrap();
        assert!(restore_original(&bdsm.folders.mods, &none, &player.folders).is_err());
    }

    fn package(files: &[(&str, &str)]) -> Vec<u8> {
        let mut archive = ZipWriter::new(Cursor::new(Vec::new()));
        for (name, text) in files {
            if name.ends_with('/') {
                archive
                    .add_directory(*name, SimpleFileOptions::default())
                    .unwrap();
            } else {
                archive
                    .start_file(*name, SimpleFileOptions::default())
                    .unwrap();
                archive.write_all(text.as_bytes()).unwrap();
            }
        }
        archive.finish().unwrap().into_inner()
    }

    #[test]
    fn updates_from_websites_replace_the_mod_at_the_next_start() {
        let manifest = "id = \"hud\"\nname = \"HUD\"\nversion = \"2.0\"\n";
        let main = ("Scripts/main.lua", "new");
        let nested = [
            ("hud/", ""),
            ("hud/mod.toml", manifest),
            ("hud/Scripts/main.lua", "new"),
        ];
        for (files, programs, fine) in [
            (&[(MANIFEST, manifest), main][..], false, true),
            (&nested[..], false, true),
            // Without the mod, with another version, or with files outside of it.
            (&[main][..], false, false),
            (
                &[
                    (MANIFEST, "id = \"hud\"\nname = \"HUD\"\nversion = \"3\""),
                    main,
                ][..],
                false,
                false,
            ),
            (
                &[("hud/mod.toml", manifest), ("x/Scripts/main.lua", "")][..],
                false,
                false,
            ),
            (
                &[(MANIFEST, manifest), main, ("../a.lua", "")][..],
                false,
                false,
            ),
            // Programs have to be announced.
            (
                &[(MANIFEST, manifest), main, ("dlls/a.dll", "")][..],
                false,
                false,
            ),
            (
                &[(MANIFEST, manifest), main, ("dlls/a.dll", "")][..],
                true,
                true,
            ),
        ] {
            let player = Player::new();
            player.add("1.0", "old");
            let data = package(files);
            let path = player.root.path().join("package");
            std::fs::write(&path, &data).unwrap();
            let id: ModId = "hud".parse().unwrap();
            let announced = Package {
                mods: [(id.clone(), "2.0".to_owned().try_into().unwrap())].into(),
                file: crate::fetch::tests::remote(&data, data.len() as u64),
                programs,
                changes: String::new(),
            };
            let result = install_package(&path, &announced, &[id], &player.folders);
            assert_eq!(result.is_ok(), fine, "{files:?}: {result:?}");
            assert_eq!(player.main(), "old");
            player.restart();
            assert_eq!(player.main(), if fine { "new" } else { "old" });
            assert_eq!(
                list_backups(&player.folders.backups).len(),
                usize::from(fine)
            );
        }
    }

    #[test]
    fn a_modpack_is_installed_whole_or_not_at_all() {
        let manifest = |id: &str| format!("id = \"{id}\"\nname = \"X\"\nversion = \"2.0\"\n");
        let (horn, hud) = (manifest("horn"), manifest("hud"));
        let data = package(&[
            ("horn/mod.toml", horn.as_str()),
            ("horn/Scripts/main.lua", "new"),
            ("hud/mod.toml", hud.as_str()),
            ("hud/Scripts/main.lua", "new"),
        ]);
        let player = Player::new();
        player.add("1.0", "old");
        let path = player.root.path().join("package");
        std::fs::write(&path, &data).unwrap();
        let ids: Vec<ModId> = vec!["horn".parse().unwrap(), "hud".parse().unwrap()];
        let version: ModVersion = "2.0".to_owned().try_into().unwrap();
        let announced = Package {
            mods: ids.iter().map(|id| (id.clone(), version.clone())).collect(),
            file: crate::fetch::tests::remote(&data, data.len() as u64),
            programs: false,
            changes: String::new(),
        };
        // A file where the folder of the second one has to go.
        std::fs::create_dir_all(&player.folders.pending).unwrap();
        let blocker = pending_path(&player.folders, &ids[1], OldCopy::Keep);
        std::fs::write(&blocker, "").unwrap();
        assert!(install_package(&path, &announced, &ids, &player.folders).is_err());
        assert!(!pending_path(&player.folders, &ids[0], OldCopy::Keep).exists());
        std::fs::remove_file(&blocker).unwrap();
        player.restart();
        assert_eq!(player.main(), "old");
        assert!(!player.folders.mods.join("horn").exists());
    }

    #[test]
    fn modpacks_bring_several_mods() {
        let manifest = |id: &str| format!("id = \"{id}\"\nname = \"X\"\nversion = \"2.0\"\n");
        let (hud, horn) = (manifest("hud"), manifest("horn"));
        let files = [
            ("hud/mod.toml", hud.as_str()),
            ("hud/Scripts/main.lua", "new"),
            ("horn/mod.toml", horn.as_str()),
            ("horn/Scripts/main.lua", "horn"),
        ];
        let ids =
            |list: &[&str]| -> Vec<ModId> { list.iter().map(|id| id.parse().unwrap()).collect() };
        let install = |files: &[(&str, &str)], announced: &[&str], chosen: &[&str]| {
            let player = Player::new();
            player.add("1.0", "old");
            let data = package(files);
            let path = player.root.path().join("package");
            std::fs::write(&path, &data).unwrap();
            let version: ModVersion = "2.0".to_owned().try_into().unwrap();
            let announced = Package {
                mods: ids(announced)
                    .into_iter()
                    .map(|id| (id, version.clone()))
                    .collect(),
                file: crate::fetch::tests::remote(&data, data.len() as u64),
                programs: false,
                changes: String::new(),
            };
            let result = install_package(&path, &announced, &ids(chosen), &player.folders);
            player.restart();
            let horn = player.folders.mods.join("horn/Scripts/main.lua").exists();
            (
                result.map(|items| items.len()).ok(),
                player.main() == "new",
                horn,
            )
        };
        assert_eq!(
            install(&files, &["hud", "horn"], &["hud", "horn"]),
            (Some(2), true, true)
        );
        assert_eq!(
            install(&files, &["hud", "horn"], &["horn"]),
            (Some(1), false, true)
        );
        // One that wasn't announced, one that is missing, and one that nobody offered.
        assert_eq!(install(&files, &["hud"], &["hud"]), (None, false, false));
        assert_eq!(
            install(&files, &["hud", "horn", "x"], &["hud"]),
            (None, false, false)
        );
        assert_eq!(
            install(&files, &["hud", "horn"], &["x"]),
            (None, false, false)
        );
        let hidden = [files.as_slice(), &[("horn/dlls/a.dll", "")]].concat();
        assert_eq!(
            install(&hidden, &["hud", "horn"], &["hud"]),
            (None, false, false)
        );
    }

    #[test]
    fn a_published_modpack_can_be_installed_and_brought_back() {
        let author = Player::new();
        let write = |player: &Player, name: &str, text: &str| {
            let path = player.folders.mods.join(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, text).unwrap();
        };
        let main = |version: &str| {
            format!(
                "modpack = true\nid = \"night\"\nname = \"Night\"\nversion = \"{version}\"\nneeds = [\"hud\"]\nupdate = \"https://example.com/night-update.toml\""
            )
        };
        author.add("2.0", "new");
        write(&author, "night.toml", &main("2.0"));
        let (night, hud): (ModId, ModId) = ("night".parse().unwrap(), "hud".parse().unwrap());
        let made = author.root.path().join("made");
        modpacks::make(&author.folders.mods, &night, &[], &made).unwrap();
        let fetch = |_: &str, _: usize| std::fs::read(made.join("night-update.toml"));
        let address = "https://example.com/night-update.toml".to_owned();
        let package =
            crate::mod_updates::look(&fetch, &address.try_into().unwrap(), &night).unwrap();
        assert!(package.programs);
        let zip = made.join("night-2.0.zip");
        assert!(package.file.matches(&zip).unwrap());

        let player = Player::new();
        write(&player, "night.toml", &main("1.0"));
        let chosen = [night.clone(), hud];
        let items = install_package(&zip, &package, &chosen, &player.folders).unwrap();
        assert_eq!((&*items[0].name, &*items[1].name), ("HUD", "Night"));
        let version = || {
            let pack = modpacks::load_one(&player.folders.mods.join("night.toml")).unwrap();
            pack.version.as_str().to_owned()
        };
        assert_eq!(version(), "1.0");
        player.restart();
        assert_eq!(version(), "2.0");
        assert_eq!(player.main(), "new");
        assert!(!player.folders.mods.join("night").exists());

        // The old main file is a backup, and both can be swapped.
        let backups = player.backups();
        assert_eq!(backups.len(), 1);
        assert_eq!(
            load_backup(&player.folders.backups, &backups[0])
                .unwrap()
                .version
                .as_str(),
            "1.0"
        );
        restore(&backups[0], &player.folders).unwrap();
        player.restart();
        assert_eq!(version(), "1.0");
        assert_eq!(player.backups().len(), 1);

        // Its own file can be restored too, if it comes with BDSM.
        let original = restore_original(&author.folders.mods, &night, &player.folders).unwrap();
        assert_eq!(original.version.as_str(), "2.0");
        player.restart();
        assert_eq!(version(), "2.0");

        // A loose file that nobody announced.
        let extra = self::package(&[("hud.toml", "x"), ("other.toml", "x")]);
        std::fs::write(&zip, extra).unwrap();
        assert!(install_package(&zip, &package, &chosen, &player.folders).is_err());
    }
}

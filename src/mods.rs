//! Mods in the `mods/` folder and their `mod.toml` manifests.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::fs::File;
use std::io::{ErrorKind, Read as _};
use std::path::{Path, PathBuf};
use std::str::FromStr;

use indexmap::IndexMap;
use semver::Version;
use serde::{Deserialize, Deserializer, Serialize};
use sha2::{Digest as _, Sha256};
use thiserror::Error;

use crate::assets::{self, Assets};
use crate::config::ModSettings;
use crate::fetch::WebAddress;
use crate::modpacks::Modpack;
use crate::options::{ModOption, OptionError, OptionValue, check_key};
use crate::presets;
use crate::session::{NEWEST_PROTOCOL, PROTOCOL};

/// Name of the manifest file in each mod folder.
pub const MANIFEST: &str = "mod.toml";

/// Keys that BDSM 9.4.1-beta.1 and older don't know. They refuse a manifest that has one,
/// whatever its value.
const NEWER_KEYS: &[&str] = &["live_start", "presets_enabled", "bdsm", "builds"];

/// UE4SS starts every mod that has this file, whatever BDSM's list says.
const FORCE_START: &str = "enabled.txt";

/// Names already used by BDSM or UE4SS.
const RESERVED_IDS: &[&str] = &["bdsm", "shared"];

/// Parts of BDSM that are mods, so that players can turn them off. The only mods that are
/// on until the player decides otherwise.
pub const BUILT_IN: &[&str] = &["bug_fixes", "online_play"];

/// Parts of a mod that contain code or decide how it runs.
///
/// Mods may write logs or settings into their own folder, so only these, and what
/// the manifest names, are compared between players and sent to friends.
const OWN_PARTS: &[&str] = &[MANIFEST, "Scripts", "dlls"];

/// Errors from reading the `mods/` folder.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum ModError {
    /// A file or folder can't be read.
    #[error("could not read {path}")]
    Read {
        /// The file or folder.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
    /// The folder has no manifest.
    #[error("{0} has no mod.toml, so BDSM can't tell what it is")]
    MissingManifest(PathBuf),
    /// The manifest has a syntax error or an invalid value.
    #[error("invalid manifest {path}")]
    InvalidManifest {
        /// The manifest file.
        path: PathBuf,
        /// The underlying error.
        source: Box<toml::de::Error>,
    },
    /// A modpack has no folder.
    #[error("the main file of a modpack has no folder. Move it to mods/{0}.toml")]
    ModpackInFolder(String),
    /// The folder is named differently from the mod.
    #[error("the folder {folder} must be named `{id}`, like the id in its mod.toml")]
    WrongFolderName {
        /// The mod's folder.
        folder: PathBuf,
        /// The ID from the manifest.
        id: ModId,
    },
    /// A preset has something that the mod has not.
    #[error("the preset `{preset}` of mod `{id}` can't set `{option}` to that value")]
    Preset {
        /// The mod.
        id: ModId,
        /// Key of the preset.
        preset: String,
        /// Key of the option.
        option: String,
    },
    /// There is nothing for UE4SS to run.
    #[error("mod `{0}` has neither a Scripts nor a dlls folder")]
    NoCode(ModId),
    /// UE4SS would start the mod even when it is off.
    #[error("could not rename {path}, which starts the mod even when it is off")]
    ForceStart {
        /// The file that starts it.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
    /// UE4SS would start this folder in place of another mod.
    #[error(
        "the folder mods/{folder} has the name of another mod, so it could start although it is off. Remove or rename it"
    )]
    NameTaken {
        /// Name of the folder.
        folder: String,
    },
}

/// Reasons a mod ID is refused.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum ModIdError {
    /// The ID contains characters UE4SS or Lua would misread.
    #[error("`{0}` may only use a-z, 0-9, `-` and `_`")]
    Characters(String),
    /// The ID is used by BDSM or UE4SS.
    #[error("`{0}` is reserved")]
    Reserved(String),
}

/// A mod's ID, which is also its folder name.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(try_from = "String")]
pub struct ModId(String);

impl ModId {
    /// Returns the ID as text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl std::fmt::Display for ModId {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl FromStr for ModId {
    type Err = ModIdError;

    fn from_str(text: &str) -> Result<Self, Self::Err> {
        text.to_owned().try_into()
    }
}

impl TryFrom<String> for ModId {
    type Error = ModIdError;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let valid = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'_';
        if text.is_empty() || !text.bytes().all(valid) {
            return Err(ModIdError::Characters(text));
        }
        if RESERVED_IDS.contains(&text.as_str()) {
            return Err(ModIdError::Reserved(text));
        }
        Ok(Self(text))
    }
}

/// A mod version such as `1.0.0`. Versions are only compared for equality.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(try_from = "String")]
pub struct ModVersion(String);

impl ModVersion {
    /// Returns the version as text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl TryFrom<String> for ModVersion {
    type Error = String;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let valid = |b: u8| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'+');
        if text.is_empty() || text.len() > 32 || !text.bytes().all(valid) {
            return Err(format!("`{text}` is not a version such as 1.0.0"));
        }
        Ok(Self(text))
    }
}

/// Who needs the mod.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Side {
    /// Everyone in the game needs the same version.
    #[default]
    Required,
    /// Only affects the player who installed it.
    Client,
}

impl Side {
    /// Returns the name used in manifests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Required => "required",
            Self::Client => "client",
        }
    }
}

/// Name of a file or folder directly inside the mod's folder.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(try_from = "String")]
pub struct ExtraPart(String);

impl TryFrom<String> for ExtraPart {
    type Error = String;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let plain = |b: u8| b.is_ascii_alphanumeric() || b" ._-".contains(&b);
        let known = OWN_PARTS
            .iter()
            .chain(&[FORCE_START])
            .any(|part| part.eq_ignore_ascii_case(&text));
        if known
            || text.starts_with('.')
            || text.ends_with(['.', ' '])
            || !text.bytes().all(plain)
            || text.is_empty()
        {
            return Err(format!(
                "`{text}` can't be listed in `files`; it needs the name of another file or folder next to {MANIFEST}"
            ));
        }
        Ok(Self(text))
    }
}

/// A game mode, with the name that `bdsm host` uses for it.
///
/// `maps.lua` has the same list.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    /// Team Deathmatch.
    Tdm,
    /// Deathmatch.
    Dm,
    /// Gun Game.
    Gg,
    /// Hardpoint.
    Hp,
    /// Versus.
    Vs,
    /// Body Bomb.
    Bb,
    /// Wingman.
    Wm,
    /// Zombies.
    Zb,
}

impl Mode {
    /// Returns the name used in manifests and commands.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Tdm => "tdm",
            Self::Dm => "dm",
            Self::Gg => "gg",
            Self::Hp => "hp",
            Self::Vs => "vs",
            Self::Bb => "bb",
            Self::Wm => "wm",
            Self::Zb => "zb",
        }
    }
}

/// Contents of a `mod.toml` file.
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Manifest {
    /// Unique ID, equal to the folder name.
    pub id: ModId,
    /// Name shown to players.
    pub name: String,
    /// Version of the mod.
    pub version: ModVersion,
    /// Who needs the mod. Required when left out.
    #[serde(default)]
    pub side: Side,
    /// Game modes in which everyone needs the mod. Empty means all of them.
    #[serde(default, deserialize_with = "modes")]
    pub modes: Vec<Mode>,
    /// Other files and folders that belong to the mod, such as `assets`.
    #[serde(default)]
    pub files: Vec<ExtraPart>,
    /// Whether the mod draws its own settings page while it runs.
    #[serde(default)]
    pub settings_page: bool,
    /// Whether the mod can also be started while the game runs. Its `main.lua` has to use
    /// `BDSM.start` for that.
    #[serde(default)]
    pub live_start: bool,
    /// Whether players can use and save presets of the mod. They can when left out.
    #[serde(default = "enabled")]
    pub presets_enabled: bool,
    /// Other mods that this one can't run without.
    #[serde(default)]
    pub needs: Vec<ModId>,
    /// The oldest BDSM that the mod runs with.
    #[serde(default)]
    pub bdsm: Option<Version>,
    /// The builds of the game that the mod was made for. Empty if it doesn't say.
    #[serde(default, deserialize_with = "builds")]
    pub builds: Vec<String>,
    /// Where a file tells the newest version of the mod.
    #[serde(default)]
    pub update: Option<WebAddress>,
    /// Files that have to be downloaded before the mod can run.
    #[serde(default, deserialize_with = "assets::read")]
    pub assets: Assets,
    /// Settings the mod offers to players, in the order of the file.
    #[serde(default, deserialize_with = "options")]
    pub options: IndexMap<String, ModOption>,
    /// Named settings that the mod comes with, in the order of the file.
    #[serde(default)]
    pub presets: IndexMap<String, ModPreset>,
}

/// Named settings that a mod comes with.
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ModPreset {
    /// Name shown to players.
    pub name: String,
    /// The settings. Options that aren't named stay as they are.
    pub options: BTreeMap<String, OptionValue>,
}

const fn enabled() -> bool {
    true
}

fn modes<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Vec<Mode>, D::Error> {
    let modes = Vec::deserialize(deserializer)?;
    if modes.is_empty() {
        return Err(serde::de::Error::custom(
            "`modes` is empty. Name at least one mode, or leave it out for all modes",
        ));
    }
    Ok(modes)
}

fn builds<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Vec<String>, D::Error> {
    let builds = Vec::<String>::deserialize(deserializer)?;
    let is_number = |build: &String| build.bytes().all(|b| b.is_ascii_digit()) && !build.is_empty();
    if builds.is_empty() || !builds.iter().all(is_number) {
        return Err(serde::de::Error::custom(
            "`builds` needs the numbers of Bodycam's builds, such as [\"27627648\"]",
        ));
    }
    Ok(builds)
}

fn options<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<IndexMap<String, ModOption>, D::Error> {
    let options = IndexMap::<String, ModOption>::deserialize(deserializer)?;
    options
        .keys()
        .try_for_each(|key| check_key(key))
        .map_err(|error: OptionError| serde::de::Error::custom(error))?;
    Ok(options)
}

/// Whether a mod is started.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    /// Found for the first time. Stays off until the player decides.
    New,
    /// Turned off by the player.
    Off,
    /// Turned on by the player.
    On,
}

/// An installed mod.
#[derive(Debug, Clone)]
pub struct InstalledMod {
    /// The mod's manifest.
    pub manifest: Manifest,
    /// Fingerprint of the mod's code.
    pub hash: String,
    /// What the player chose.
    pub status: Status,
    /// Needed mods that are missing or off. The mod isn't started then.
    pub unmet: Vec<ModId>,
    /// Whether the mod's assets are there. It isn't started without them.
    pub assets_ready: bool,
    /// Whether it is one of BDSM's own parts, see [`BUILT_IN`], as BDSM made it.
    pub built_in: bool,
    /// Whether it can be started while the game runs: it says so, and is only made of Lua.
    pub live_start: bool,
    /// The lowest protocol, see [`PROTOCOL`], of a BDSM that can read the manifest.
    pub protocol: u32,
}

impl InstalledMod {
    /// Whether the mod is started.
    #[must_use]
    pub fn runs(&self) -> bool {
        self.status == Status::On
            && self.unmet.is_empty()
            && self.assets_ready
            && self.newer_bdsm().is_none()
    }

    /// The version of BDSM that the mod needs, if this one is too old.
    #[must_use]
    pub fn newer_bdsm(&self) -> Option<&Version> {
        let own = Version::parse(env!("CARGO_PKG_VERSION")).ok()?;
        self.manifest.bdsm.as_ref().filter(|needed| **needed > own)
    }

    /// Whether the mod names the builds of the game it was made for, and this isn't one.
    #[must_use]
    pub fn is_for_other_build(&self, build: &str) -> bool {
        !self.manifest.builds.is_empty() && !self.manifest.builds.iter().any(|one| one == build)
    }

    /// Whether the mod is started. With `safe`, only BDSM's own parts are.
    #[must_use]
    pub fn starts(&self, safe: bool) -> bool {
        self.runs() && (self.built_in || !safe)
    }
}

/// A folder in `mods/` that can't be used.
#[derive(Debug)]
pub struct BrokenMod {
    /// Name of the folder.
    pub folder: String,
    /// What is wrong with it.
    pub problem: ModError,
}

/// Everything in the `mods/` folder.
#[derive(Debug, Default)]
pub struct Mods {
    /// Usable mods, sorted by ID.
    pub installed: Vec<InstalledMod>,
    /// Folders that never run, sorted by name.
    pub broken: Vec<BrokenMod>,
    /// Usable modpacks, sorted by ID. See [`crate::modpacks::load_all`].
    pub packs: Vec<Modpack>,
    /// Loose files that aren't usable modpacks, and what is wrong with them.
    pub broken_packs: Vec<(String, String)>,
}

impl Mods {
    /// Returns the usable mod with this ID.
    #[must_use]
    pub fn get(&self, id: &ModId) -> Option<&InstalledMod> {
        self.installed.iter().find(|item| item.manifest.id == *id)
    }

    /// Returns the usable modpack with this ID.
    #[must_use]
    pub fn pack(&self, id: &ModId) -> Option<&Modpack> {
        self.packs.iter().find(|pack| pack.manifest.id == *id)
    }
}

/// Reads every mod in `folder`.
///
/// Also makes sure that UE4SS can only start mods from BDSM's list.
///
/// # Errors
///
/// Returns [`ModError`] if the folder can't be read, or if a mod could start
/// although it is off. Other problems only make that mod a broken one.
pub fn load_all(folder: &Path, settings: &BTreeMap<ModId, ModSettings>) -> Result<Mods, ModError> {
    let mut mods = Mods::default();
    for path in sorted_entries(folder)? {
        if !path.is_dir() {
            continue;
        }
        prevent_forced_start(&path)?;
        match load(&path, settings) {
            Ok(item) => mods.installed.push(item),
            Err(problem) => mods.broken.push(BrokenMod {
                folder: path
                    .file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .into_owned(),
                problem,
            }),
        }
    }
    find_unmet(&mut mods.installed);
    Ok(mods)
}

/// Finds the mods whose assets are missing. `folder` has one folder for each mod.
pub fn check_assets(mods: &mut Mods, folder: &Path) {
    for item in &mut mods.installed {
        let own = folder.join(item.manifest.id.as_str());
        item.assets_ready = assets::are_there(&own, &item.manifest);
    }
    find_unmet(&mut mods.installed);
}

/// Finds the mods that can't run because of others. That can go on in a chain.
fn find_unmet(mods: &mut [InstalledMod]) {
    loop {
        let running: BTreeSet<ModId> = mods
            .iter()
            .filter(|item| item.runs())
            .map(|item| item.manifest.id.clone())
            .collect();
        let mut changed = false;
        for item in &mut *mods {
            let unmet: Vec<ModId> = item
                .manifest
                .needs
                .iter()
                .filter(|id| !running.contains(id))
                .cloned()
                .collect();
            changed |= unmet != item.unmet;
            item.unmet = unmet;
        }
        if !changed {
            return;
        }
    }
}

/// Refuses folders that UE4SS would mistake for another mod.
///
/// UE4SS knows a mod by its folder name without the ending, and may take either
/// folder when two have the same name. `bundled` holds the mods that come with
/// BDSM.
///
/// # Errors
///
/// Returns [`ModError`] for the first such folder, or if `bundled` can't be read.
pub fn check_names(mods: &Mods, bundled: &Path) -> Result<(), ModError> {
    let known_as = |folder: &str| {
        let path = Path::new(folder);
        let name = path.file_stem().unwrap_or_default().to_string_lossy();
        name.to_lowercase()
    };
    let mut taken: BTreeSet<String> = sorted_entries(bundled)?
        .iter()
        .filter(|path| path.is_dir())
        .filter_map(|path| Some(known_as(path.file_name()?.to_str()?)))
        // Holds libraries; UE4SS never starts it.
        .filter(|name| name != "shared")
        .collect();
    let installed = mods.installed.iter().map(|item| item.manifest.id.as_str());
    let broken = mods.broken.iter().map(|item| item.folder.as_str());
    for folder in installed.chain(broken) {
        if !taken.insert(known_as(folder)) {
            return Err(ModError::NameTaken {
                folder: folder.to_owned(),
            });
        }
    }
    Ok(())
}

fn prevent_forced_start(folder: &Path) -> Result<(), ModError> {
    let path = folder.join(FORCE_START);
    match std::fs::rename(&path, folder.join("enabled.txt.off")) {
        Err(source) if source.kind() != ErrorKind::NotFound => {
            Err(ModError::ForceStart { path, source })
        }
        _ => Ok(()),
    }
}

/// Reads one mod, whatever the player chose for it.
///
/// # Errors
///
/// Returns [`ModError`] if the mod can't be used.
pub fn load_one(folder: &Path) -> Result<InstalledMod, ModError> {
    load(folder, &BTreeMap::new())
}

fn load(folder: &Path, settings: &BTreeMap<ModId, ModSettings>) -> Result<InstalledMod, ModError> {
    let path = folder.join(MANIFEST);
    if !path.is_file() {
        return Err(ModError::MissingManifest(folder.to_owned()));
    }
    let text = std::fs::read_to_string(&path).map_err(|source| ModError::Read {
        path: path.clone(),
        source,
    })?;
    let table = toml::from_str::<toml::Table>(&text).unwrap_or_default();
    if table.get("modpack") == Some(&toml::Value::Boolean(true)) {
        let id = table.get("id").and_then(toml::Value::as_str);
        return Err(ModError::ModpackInFolder(
            id.unwrap_or("<its id>").to_owned(),
        ));
    }
    let manifest: Manifest = toml::from_str(&text).map_err(|source| ModError::InvalidManifest {
        path,
        source: Box::new(source),
    })?;
    if folder.file_name().and_then(|name| name.to_str()) != Some(manifest.id.as_str()) {
        return Err(ModError::WrongFolderName {
            folder: folder.to_owned(),
            id: manifest.id,
        });
    }
    for (preset, content) in &manifest.presets {
        let known = presets::usable(&content.options, &manifest);
        if let Some(option) = content.options.keys().find(|key| !known.contains_key(*key)) {
            return Err(ModError::Preset {
                id: manifest.id.clone(),
                preset: preset.clone(),
                option: option.clone(),
            });
        }
    }
    if !folder.join("Scripts").is_dir() && !folder.join("dlls").is_dir() {
        return Err(ModError::NoCode(manifest.id));
    }
    let status = match settings.get(&manifest.id).and_then(|item| item.enabled) {
        None => Status::New,
        Some(false) => Status::Off,
        Some(true) => Status::On,
    };
    let hash = hash_files(folder, &manifest)?;
    let live_start = manifest.live_start && is_only_lua(folder);
    Ok(InstalledMod {
        manifest,
        hash,
        status,
        unmet: Vec::new(),
        assets_ready: true,
        built_in: false,
        live_start,
        protocol: protocol_of(&table),
    })
}

/// Returns the lowest protocol of a BDSM that can read this manifest.
fn protocol_of(manifest: &toml::Table) -> u32 {
    if NEWER_KEYS.iter().any(|key| manifest.contains_key(*key)) {
        NEWEST_PROTOCOL
    } else {
        PROTOCOL
    }
}

/// Whether UE4SS runs nothing but Lua for the mod. Its `RestartMod` also starts C++ code of
/// the same name again, which can't be done safely.
fn is_only_lua(folder: &Path) -> bool {
    folder.join("Scripts").join("main.lua").is_file() && !folder.join("dlls").exists()
}

/// Builds the `mods.txt` that tells UE4SS which mods to start. Mods come after those
/// that they need. With `safe`, only BDSM's own parts are started.
#[must_use]
pub fn ue4ss_mod_list(mods: &[InstalledMod], safe: bool) -> String {
    let mut text = String::from("; Written by BDSM at every start. Edit bdsm.toml instead.\n");
    // Every mod depends on more mods than any that has to start before it. Those that need
    // each other are equal, and keep the order of the list.
    let mut sorted: Vec<&InstalledMod> = mods.iter().collect();
    sorted.sort_by_cached_key(|item| depends_on(item, mods));
    for item in sorted {
        let started = u8::from(item.starts(safe));
        // Writing to a String can't fail.
        let _ = writeln!(text, "{} : {started}", item.manifest.id);
    }
    text
}

/// Counts the mods in `among` that have to start for this one, including itself.
fn depends_on(item: &InstalledMod, among: &[InstalledMod]) -> usize {
    let mut found = BTreeSet::from([&item.manifest.id]);
    let mut open = vec![item];
    while let Some(item) = open.pop() {
        for other in among {
            let id = &other.manifest.id;
            if item.manifest.needs.contains(id) && found.insert(id) {
                open.push(other);
            }
        }
    }
    found.len()
}

/// Lists the files that belong to a mod, by their path inside its folder and
/// always in the same order. Others, such as logs, are left out.
///
/// # Errors
///
/// Returns [`ModError`] if a folder can't be read.
pub fn files_of(folder: &Path, manifest: &Manifest) -> Result<Vec<(String, PathBuf)>, ModError> {
    let mut files = Vec::new();
    let extra = manifest.files.iter().map(|part| part.0.as_str());
    for part in OWN_PARTS.iter().copied().chain(extra) {
        add_files(&folder.join(part), part, &mut files)?;
    }
    Ok(files)
}

fn add_files(path: &Path, name: &str, files: &mut Vec<(String, PathBuf)>) -> Result<(), ModError> {
    if path.is_dir() {
        for entry in sorted_entries(path)? {
            let child = entry.file_name().unwrap_or_default().to_string_lossy();
            add_files(&entry, &format!("{name}/{child}"), files)?;
        }
    } else if path.is_file() {
        files.push((name.to_owned(), path.to_owned()));
    }
    Ok(())
}

/// Returns the fingerprint of a mod's files.
fn hash_files(folder: &Path, manifest: &Manifest) -> Result<String, ModError> {
    let mut hasher = Sha256::new();
    for (name, path) in files_of(folder, manifest)? {
        add_to_hash(&mut hasher, &name, &path).map_err(|source| ModError::Read { path, source })?;
    }
    let mut text = String::with_capacity(64);
    for byte in hasher.finalize() {
        // Writing to a String can't fail.
        let _ = write!(text, "{byte:02x}");
    }
    Ok(text)
}

/// Adds a file in small pieces, because mods can have large ones.
fn add_to_hash(hasher: &mut Sha256, name: &str, path: &Path) -> std::io::Result<()> {
    let mut file = File::open(path)?;
    // Lengths keep "ab" + "c" different from "a" + "bc".
    hasher.update((name.len() as u64).to_le_bytes());
    hasher.update(name.as_bytes());
    hasher.update(file.metadata()?.len().to_le_bytes());
    let mut buffer = vec![0; 256 * 1024];
    loop {
        match file.read(&mut buffer)? {
            0 => return Ok(()),
            count => hasher.update(&buffer[..count]),
        }
    }
}

fn sorted_entries(folder: &Path) -> Result<Vec<PathBuf>, ModError> {
    let read_error = |source| ModError::Read {
        path: folder.to_owned(),
        source,
    };
    let mut entries = std::fs::read_dir(folder)
        .map_err(read_error)?
        .map(|entry| entry.map(|entry| entry.path()))
        .collect::<Result<Vec<_>, _>>()
        .map_err(read_error)?;
    entries.sort();
    Ok(entries)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn add_mod(root: &Path, folder: &str, manifest: &str) -> PathBuf {
        let path = root.join(folder);
        std::fs::create_dir_all(path.join("Scripts")).unwrap();
        std::fs::write(path.join("Scripts/main.lua"), "print('hi')").unwrap();
        std::fs::write(path.join(MANIFEST), manifest).unwrap();
        path
    }

    fn load(root: &Path) -> Mods {
        load_all(root, &BTreeMap::new()).unwrap()
    }

    fn manifest(id: &str) -> String {
        format!("id = \"{id}\"\nname = \"Test\"\nversion = \"1.0.0\"\n")
    }

    #[test]
    fn mods_are_sorted_and_required_by_default() {
        let root = tempfile::tempdir().unwrap();
        add_mod(root.path(), "zeta", &manifest("zeta"));
        add_mod(
            root.path(),
            "alpha",
            &(manifest("alpha") + "side = \"client\"\n"),
        );

        let mods = load(root.path()).installed;

        let ids: Vec<_> = mods.iter().map(|m| m.manifest.id.as_str()).collect();
        assert_eq!(ids, ["alpha", "zeta"]);
        assert_eq!(mods[0].manifest.side, Side::Client);
        assert_eq!(mods[1].manifest.side, Side::Required);
    }

    #[test]
    fn folders_cannot_pass_as_other_mods() {
        let bundled = tempfile::tempdir().unwrap();
        for name in ["BDSM", "Keybinds", "shared"] {
            std::fs::create_dir(bundled.path().join(name)).unwrap();
        }
        for (folder, fine) in [
            ("other", true),
            ("shared", true),
            ("BDSM", false),
            ("keybinds", false),
            ("Keybinds.old", false),
            // The same name as the mod "hud" for UE4SS.
            ("hud.backup", false),
        ] {
            let root = tempfile::tempdir().unwrap();
            add_mod(root.path(), "hud", &manifest("hud"));
            std::fs::create_dir_all(root.path().join(folder).join("Scripts")).unwrap();
            let result = check_names(&load(root.path()), bundled.path());
            assert_eq!(result.is_ok(), fine, "{folder}");
        }
    }

    #[test]
    fn broken_folders_are_reported_and_the_rest_still_works() {
        let root = tempfile::tempdir().unwrap();
        add_mod(root.path(), "hud", &manifest("hud"));
        add_mod(root.path(), "other", &manifest("name"));
        std::fs::create_dir_all(root.path().join("mystery/Scripts")).unwrap();

        let mods = load(root.path());

        assert_eq!(mods.installed.len(), 1);
        let [mystery, other] = &mods.broken[..] else {
            panic!("{:?}", mods.broken);
        };
        assert_eq!(mystery.folder, "mystery");
        assert!(matches!(mystery.problem, ModError::MissingManifest(_)));
        assert!(matches!(other.problem, ModError::WrongFolderName { .. }));
        assert!(!ue4ss_mod_list(&mods.installed, false).contains("other"));
    }

    #[test]
    fn bad_ids_are_refused() {
        for id in ["", "Upper", "my.mod", "a b", "bdsm", "shared", "x\"y"] {
            assert!(id.parse::<ModId>().is_err(), "{id}");
        }
    }

    #[test]
    fn unknown_manifest_fields_are_refused() {
        for line in [
            "sied = \"client\"",
            "modes = [\"zombies\"]",
            "modes = []",
            "files = [\"../other\"]",
            "files = [\"Scripts\"]",
            "files = [\"enabled.txt\"]",
            "files = [\"\"]",
            "[options.Bad-Key]\nname = \"A\"\ntype = \"toggle\"\ndefault = true",
        ] {
            assert!(toml::from_str::<Manifest>(&(manifest("hud") + line)).is_err());
        }
    }

    #[test]
    fn mods_only_start_after_the_player_turned_them_on() {
        let root = tempfile::tempdir().unwrap();
        let path = add_mod(root.path(), "hud", &manifest("hud"));
        for (enabled, status, line) in [
            (None, Status::New, "hud : 0\n"),
            (Some(false), Status::Off, "hud : 0\n"),
            (Some(true), Status::On, "hud : 1\n"),
        ] {
            std::fs::write(path.join(FORCE_START), "").unwrap();
            let chosen = ModSettings {
                enabled,
                ..ModSettings::default()
            };
            let settings = BTreeMap::from([("hud".parse().unwrap(), chosen)]);
            let mods = load_all(root.path(), &settings).unwrap().installed;
            assert_eq!(mods[0].status, status);
            assert!(ue4ss_mod_list(&mods, false).ends_with(line));
            assert!(!path.join(FORCE_START).exists());
        }
    }

    #[test]
    fn broken_mods_can_not_start_themselves() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("mystery");
        std::fs::create_dir_all(path.join("Scripts")).unwrap();
        std::fs::write(path.join(FORCE_START), "").unwrap();
        assert_eq!(load(root.path()).broken.len(), 1);
        assert!(!path.join(FORCE_START).exists());
    }

    #[test]
    fn mods_need_others_and_start_after_them() {
        let root = tempfile::tempdir().unwrap();
        for (id, needs) in [
            ("a", "\"b\""),
            ("b", "\"c\""),
            ("c", ""),
            ("x", "\"y\""),
            ("y", "\"x\""),
            ("z", "\"gone\""),
        ] {
            add_mod(
                root.path(),
                id,
                &format!("{}needs = [{needs}]\n", manifest(id)),
            );
        }
        let on = |ids: &[&str]| {
            let settings = ids
                .iter()
                .map(|id| {
                    let on = ModSettings {
                        enabled: Some(true),
                        ..ModSettings::default()
                    };
                    (id.parse().unwrap(), on)
                })
                .collect();
            load_all(root.path(), &settings).unwrap()
        };
        let mut all = on(&["a", "b", "c", "x", "y", "z"]);
        let list = ue4ss_mod_list(&all.installed, false);
        let place = |id: &str| list.find(&format!("\n{id} : 1\n")).unwrap();
        assert!(place("c") < place("b") && place("b") < place("a"), "{list}");
        assert!(list.contains("x : 1\n") && list.contains("y : 1\n") && list.contains("z : 0\n"));
        assert_eq!(all.installed[5].unmet, ["gone".parse().unwrap()]);
        // Mods that need each other start before others that need them.
        let path = root.path().join("a/mod.toml");
        let text = std::fs::read_to_string(&path).unwrap();
        std::fs::write(&path, text.replace("[\"b\"]", "[\"x\"]")).unwrap();
        let list = ue4ss_mod_list(&load(root.path()).installed, false);
        let place = |id: &str| list.find(&format!("\n{id} :")).unwrap();
        assert!(place("a") > place("x") && place("a") > place("y"), "{list}");
        std::fs::write(&path, text).unwrap();
        assert!(!ue4ss_mod_list(&all.installed, true).contains(": 1"));
        all.installed[0].built_in = true;
        assert_eq!(
            ue4ss_mod_list(&all.installed, true).matches(": 1").count(),
            1
        );
        // Without c, neither of the others can run.
        let some = on(&["a", "b"]);
        assert!(some.installed.iter().all(|item| !item.runs()));
        assert_eq!(some.installed[0].unmet, ["b".parse().unwrap()]);
    }

    #[test]
    fn presets_only_have_values_of_the_mod() {
        let option =
            "[options.size]\nname = \"Size\"\ntype = \"number\"\ndefault = 1\nmin = 0\nmax = 2\n";
        for (preset, fine) in [
            ("size = 2", true),
            ("", true),
            ("size = 3", false),
            ("other = 1", false),
        ] {
            let root = tempfile::tempdir().unwrap();
            add_mod(
                root.path(),
                "hud",
                &format!(
                    "{}{option}[presets.hard]\nname = \"Hard\"\noptions = {{ {preset} }}\n",
                    manifest("hud")
                ),
            );
            assert_eq!(
                load(root.path()).installed.len(),
                usize::from(fine),
                "{preset}"
            );
        }
    }

    #[test]
    fn presets_are_enabled_unless_the_mod_says_otherwise() {
        let parse = |text: &str| toml::from_str::<Manifest>(text).unwrap();
        assert!(parse(&manifest("hud")).presets_enabled);
        assert!(!parse(&(manifest("hud") + "presets_enabled = false\n")).presets_enabled);

        for (text, wanted) in [
            (include_str!("../mods/online_play/mod.toml"), false),
            (include_str!("../mods/bug_fixes/mod.toml"), false),
            (include_str!("../mods/zombies_extended/mod.toml"), true),
        ] {
            let manifest = parse(text);
            assert_eq!(manifest.presets_enabled, wanted, "{}", manifest.id);
        }
    }

    #[test]
    fn only_lua_mods_that_say_so_start_while_the_game_runs() {
        let root = tempfile::tempdir().unwrap();
        let live = |id: &str| manifest(id) + "live_start = true\n";
        add_mod(root.path(), "silent", &manifest("silent"));
        add_mod(root.path(), "live", &live("live"));
        let native = add_mod(root.path(), "native", &live("native"));
        std::fs::create_dir(native.join("dlls")).unwrap();
        let empty = add_mod(root.path(), "empty", &live("empty"));
        std::fs::remove_file(empty.join("Scripts/main.lua")).unwrap();

        let mods = load(root.path()).installed;

        assert_eq!(mods.len(), 4);
        let able: Vec<_> = mods
            .iter()
            .filter(|item| item.live_start)
            .map(|item| item.manifest.id.as_str())
            .collect();
        assert_eq!(able, ["live"]);
    }

    #[test]
    fn manifests_that_older_versions_refuse_have_a_newer_protocol() {
        let option = "[options.live_start]\nname = \"X\"\ntype = \"toggle\"\ndefault = true\n";
        for (extra, wanted) in [
            ("", PROTOCOL),
            ("settings_page = true\n", PROTOCOL),
            ("# live_start = true\n", PROTOCOL),
            (option, PROTOCOL),
            // The key alone is too much for them, even with the usual value.
            ("live_start = true\n", NEWEST_PROTOCOL),
            ("live_start = false\n", NEWEST_PROTOCOL),
            ("presets_enabled = true\n", NEWEST_PROTOCOL),
            ("presets_enabled = false\n", NEWEST_PROTOCOL),
            ("bdsm = \"9.4.0\"\n", NEWEST_PROTOCOL),
            ("builds = [\"1\"]\n", NEWEST_PROTOCOL),
        ] {
            let root = tempfile::tempdir().unwrap();
            add_mod(root.path(), "hud", &(manifest("hud") + extra));
            assert_eq!(load(root.path()).installed[0].protocol, wanted, "{extra}");
        }
    }

    #[test]
    fn mods_for_a_newer_bdsm_stay_off() {
        let root = tempfile::tempdir().unwrap();
        let own = env!("CARGO_PKG_VERSION");
        add_mod(root.path(), "old", &(manifest("old") + "bdsm = \"9.0.0\""));
        let same = format!("{}bdsm = \"{own}\"", manifest("same"));
        add_mod(root.path(), "same", &same);
        add_mod(root.path(), "new", &(manifest("new") + "bdsm = \"99.0.0\""));
        add_mod(
            root.path(),
            "user",
            &(manifest("user") + "needs = [\"new\"]"),
        );
        let on = ModSettings {
            enabled: Some(true),
            options: BTreeMap::new(),
        };
        let settings = ["old", "same", "new", "user"].map(|id| (id.parse().unwrap(), on.clone()));
        let mods = load_all(root.path(), &BTreeMap::from(settings)).unwrap();
        let runs = |id: &str| mods.get(&id.parse().unwrap()).unwrap().runs();
        assert!(runs("old") && runs("same"));
        assert!(!runs("new") && !runs("user"));
    }

    #[test]
    fn builds_of_the_game_are_compared() {
        let root = tempfile::tempdir().unwrap();
        add_mod(root.path(), "any", &manifest("any"));
        add_mod(
            root.path(),
            "one",
            &(manifest("one") + "builds = [\"12\", \"13\"]"),
        );
        let bad = ["[]", "[\"0.9.4\"]", "[\"\"]", "\"12\"", "[12]"];
        for (index, value) in bad.iter().enumerate() {
            let id = format!("bad{index}");
            add_mod(
                root.path(),
                &id,
                &format!("{}builds = {value}", manifest(&id)),
            );
        }
        let mods = load(root.path());
        assert_eq!(mods.broken.len(), bad.len());
        let other = |id: &str, build| {
            let item = mods.get(&id.parse().unwrap()).unwrap();
            item.is_for_other_build(build)
        };
        assert!(!other("any", "14") && !other("one", "13") && other("one", "14"));
    }

    #[test]
    fn hash_follows_code_but_not_other_files() {
        let root = tempfile::tempdir().unwrap();
        let path = add_mod(root.path(), "hud", &manifest("hud"));
        let first = load(root.path()).installed[0].hash.clone();

        std::fs::write(path.join("settings.txt"), "changed").unwrap();
        assert_eq!(load(root.path()).installed[0].hash, first);

        std::fs::write(path.join("Scripts/main.lua"), "print('bye')").unwrap();
        assert_ne!(load(root.path()).installed[0].hash, first);
    }

    #[test]
    fn mods_wait_for_their_assets_and_so_do_those_that_need_them() {
        let root = tempfile::tempdir().unwrap();
        let folder = root.path().join("mods");
        let asset = format!(
            "[assets.\"a.txt\"]\nurl = \"https://example.com/a\"\nsize = 1\nsha256 = \"{}\"\n",
            "0".repeat(64)
        );
        add_mod(&folder, "base", &(manifest("base") + &asset));
        add_mod(&folder, "top", &(manifest("top") + "needs = [\"base\"]\n"));
        let on = ["base", "top"].map(|id| {
            let settings = ModSettings {
                enabled: Some(true),
                ..ModSettings::default()
            };
            (id.parse().unwrap(), settings)
        });
        let mut mods = load_all(&folder, &BTreeMap::from(on)).unwrap();
        let assets = root.path().join("assets");
        check_assets(&mut mods, &assets);
        assert!(mods.installed.iter().all(|item| !item.runs()));
        std::fs::create_dir_all(assets.join("base")).unwrap();
        std::fs::write(assets.join("base/a.txt"), "x").unwrap();
        check_assets(&mut mods, &assets);
        assert!(mods.installed.iter().all(InstalledMod::runs));
    }
}

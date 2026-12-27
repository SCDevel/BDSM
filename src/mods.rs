//! Mods in the `mods/` folder and their `mod.toml` manifests.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};
use std::str::FromStr;

use serde::Deserialize;
use sha2::{Digest as _, Sha256};
use thiserror::Error;

/// Name of the manifest file in each mod folder.
pub const MANIFEST: &str = "mod.toml";

/// Names already used by BDSM or UE4SS.
const RESERVED_IDS: &[&str] = &["bdsm", "shared"];

/// Parts of a mod that contain code or decide how it runs.
///
/// Mods may write logs or settings into their own folder, so only these are
/// compared between players.
const HASHED_PARTS: &[&str] = &[MANIFEST, "Scripts", "dlls"];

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
    /// The folder is named differently from the mod.
    #[error("the folder {folder} must be named `{id}`, like the id in its mod.toml")]
    WrongFolderName {
        /// The mod's folder.
        folder: PathBuf,
        /// The ID from the manifest.
        id: ModId,
    },
    /// There is nothing for UE4SS to run.
    #[error("mod `{0}` has neither a Scripts nor a dlls folder")]
    NoCode(ModId),
    /// UE4SS would start a disabled mod anyway.
    #[error("mod `{0}` is disabled, but UE4SS would still start it; delete its enabled.txt")]
    ForcedOn(ModId),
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
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Deserialize)]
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
}

/// An installed mod.
#[derive(Debug, Clone)]
pub struct InstalledMod {
    /// The mod's manifest.
    pub manifest: Manifest,
    /// Fingerprint of the mod's code.
    pub hash: String,
    /// Whether the mod is started.
    pub enabled: bool,
}

/// Reads every mod in `folder`, sorted by ID.
///
/// # Errors
///
/// Returns [`ModError`] for the first mod that is broken, so that nothing runs
/// without being part of the comparison between players.
pub fn load_all(folder: &Path, disabled: &[ModId]) -> Result<Vec<InstalledMod>, ModError> {
    let mut mods = sorted_entries(folder)?
        .into_iter()
        .filter(|path| path.is_dir())
        .map(|path| load(&path, disabled))
        .collect::<Result<Vec<_>, _>>()?;
    mods.sort_by(|a, b| a.manifest.id.cmp(&b.manifest.id));
    Ok(mods)
}

fn load(folder: &Path, disabled: &[ModId]) -> Result<InstalledMod, ModError> {
    let path = folder.join(MANIFEST);
    if !path.is_file() {
        return Err(ModError::MissingManifest(folder.to_owned()));
    }
    let text = std::fs::read_to_string(&path).map_err(|source| ModError::Read {
        path: path.clone(),
        source,
    })?;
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
    if !folder.join("Scripts").is_dir() && !folder.join("dlls").is_dir() {
        return Err(ModError::NoCode(manifest.id));
    }
    let enabled = !disabled.contains(&manifest.id);
    if !enabled && folder.join("enabled.txt").exists() {
        return Err(ModError::ForcedOn(manifest.id));
    }
    let hash = hash_code(folder)?;
    Ok(InstalledMod {
        manifest,
        hash,
        enabled,
    })
}

/// Builds the `mods.txt` that tells UE4SS which mods to start.
#[must_use]
pub fn ue4ss_mod_list(mods: &[InstalledMod]) -> String {
    let mut text = String::from("; Written by BDSM at every start. Edit bdsm.toml instead.\n");
    for item in mods {
        // Writing to a String can't fail.
        let _ = writeln!(text, "{} : {}", item.manifest.id, u8::from(item.enabled));
    }
    text
}

fn hash_code(folder: &Path) -> Result<String, ModError> {
    let mut hasher = Sha256::new();
    for part in HASHED_PARTS {
        hash_path(&mut hasher, &folder.join(part), part)?;
    }
    let mut text = String::with_capacity(64);
    for byte in hasher.finalize() {
        // Writing to a String can't fail.
        let _ = write!(text, "{byte:02x}");
    }
    Ok(text)
}

/// Adds a file, or a folder's files in a fixed order, to the hash.
fn hash_path(hasher: &mut Sha256, path: &Path, name: &str) -> Result<(), ModError> {
    if path.is_dir() {
        for entry in sorted_entries(path)? {
            let child = entry.file_name().unwrap_or_default().to_string_lossy();
            hash_path(hasher, &entry, &format!("{name}/{child}"))?;
        }
    } else if path.is_file() {
        let data = std::fs::read(path).map_err(|source| ModError::Read {
            path: path.to_owned(),
            source,
        })?;
        // Lengths keep "ab" + "c" different from "a" + "bc".
        hasher.update((name.len() as u64).to_le_bytes());
        hasher.update(name.as_bytes());
        hasher.update((data.len() as u64).to_le_bytes());
        hasher.update(&data);
    }
    Ok(())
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

        let mods = load_all(root.path(), &[]).unwrap();

        let ids: Vec<_> = mods.iter().map(|m| m.manifest.id.as_str()).collect();
        assert_eq!(ids, ["alpha", "zeta"]);
        assert_eq!(mods[0].manifest.side, Side::Client);
        assert_eq!(mods[1].manifest.side, Side::Required);
    }

    #[test]
    fn folder_without_manifest_is_refused() {
        let root = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(root.path().join("mystery/Scripts")).unwrap();
        let result = load_all(root.path(), &[]);
        assert!(matches!(result, Err(ModError::MissingManifest(_))));
    }

    #[test]
    fn folder_name_must_match_the_id() {
        let root = tempfile::tempdir().unwrap();
        add_mod(root.path(), "other", &manifest("hud"));
        let result = load_all(root.path(), &[]);
        assert!(matches!(result, Err(ModError::WrongFolderName { .. })));
    }

    #[test]
    fn bad_ids_are_refused() {
        for id in ["", "Upper", "my.mod", "a b", "bdsm", "shared", "x\"y"] {
            assert!(id.parse::<ModId>().is_err(), "{id}");
        }
    }

    #[test]
    fn unknown_manifest_fields_are_refused() {
        let text = manifest("hud") + "sied = \"client\"\n";
        assert!(toml::from_str::<Manifest>(&text).is_err());
    }

    #[test]
    fn disabled_mod_is_listed_as_off() {
        let root = tempfile::tempdir().unwrap();
        add_mod(root.path(), "hud", &manifest("hud"));
        let mods = load_all(root.path(), &["hud".parse().unwrap()]).unwrap();
        assert!(ue4ss_mod_list(&mods).ends_with("hud : 0\n"));
    }

    #[test]
    fn disabled_mod_with_enabled_txt_is_refused() {
        let root = tempfile::tempdir().unwrap();
        let path = add_mod(root.path(), "hud", &manifest("hud"));
        std::fs::write(path.join("enabled.txt"), "").unwrap();
        let result = load_all(root.path(), &["hud".parse().unwrap()]);
        assert!(matches!(result, Err(ModError::ForcedOn(_))));
    }

    #[test]
    fn hash_follows_code_but_not_other_files() {
        let root = tempfile::tempdir().unwrap();
        let path = add_mod(root.path(), "hud", &manifest("hud"));
        let first = load(&path, &[]).unwrap().hash;

        std::fs::write(path.join("settings.txt"), "changed").unwrap();
        assert_eq!(load(&path, &[]).unwrap().hash, first);

        std::fs::write(path.join("Scripts/main.lua"), "print('bye')").unwrap();
        assert_ne!(load(&path, &[]).unwrap().hash, first);
    }
}

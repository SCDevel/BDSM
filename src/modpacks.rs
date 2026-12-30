//! Modpacks: several mods with one switch and one address for updates.
//!
//! The main mod of a pack is a single file in `mods/`, such as `mods/night-pack.toml`. It
//! has no code. Whether a mod runs is still decided by the mod's own setting; turning a
//! pack on or off changes those of its mods.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::fs::File;
use std::io::{ErrorKind, Read as _, Write as _};
use std::path::{Path, PathBuf};

use anyhow::{Context as _, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use zip::ZipWriter;
use zip::write::SimpleFileOptions;

use crate::fetch::{self, WebAddress};
use crate::mods::{self, InstalledMod, ModId, ModVersion, Mods};
use crate::presets::{self, Values};
use crate::share;

/// The pack of the mods that come with BDSM. The only one that is on until the player
/// decides otherwise.
pub const BUILT_IN: &str = "built_in_mods";

/// The most mods that a pack can have.
pub const MAX_MODS: usize = 100;

const MAX_SIZE: u64 = 256 * 1024;

/// Contents of a pack's main file.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PackManifest {
    /// Always true. Tells the file from others.
    modpack: bool,
    /// Unique ID, equal to the file name.
    pub id: ModId,
    /// Name shown to players.
    pub name: String,
    /// Version of the pack.
    pub version: ModVersion,
    /// The mods in it.
    pub needs: Vec<ModId>,
    /// Where a file tells the newest version of the pack.
    #[serde(default)]
    pub update: Option<WebAddress>,
    /// Settings for the mods in it, which count until the player chooses others.
    #[serde(default)]
    pub settings: BTreeMap<ModId, Values>,
}

/// What the player chose for a pack.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Choice {
    /// Whether it is on.
    pub enabled: bool,
    /// The mods to turn on together with the pack, because they were on before.
    #[serde(default)]
    pub resume: Vec<ModId>,
}

/// The choices for all packs. Not in `bdsm.toml`, because older versions of BDSM refuse
/// settings that they don't know.
pub type Choices = BTreeMap<ModId, Choice>;

/// An installed pack.
#[derive(Debug, Clone)]
pub struct Modpack {
    /// The pack's main file.
    pub manifest: PackManifest,
    /// What the player chose, if anything.
    pub choice: Option<Choice>,
    /// Whether it is [`BUILT_IN`], as BDSM made it.
    pub built_in: bool,
    /// Whether it is [`BUILT_IN`], but the player changed the file.
    pub edited: bool,
}

impl Modpack {
    /// Whether the pack is on.
    #[must_use]
    pub fn is_on(&self) -> bool {
        self.choice.as_ref().is_some_and(|choice| choice.enabled)
    }

    /// Settings that don't fit the installed mods.
    #[must_use]
    pub fn misfits(&self, mods: &Mods) -> Vec<String> {
        let mut misfits = Vec::new();
        for (id, values) in &self.manifest.settings {
            let Some(item) = mods.get(id) else { continue };
            let usable = presets::usable(values, &item.manifest);
            let unknown = values.keys().filter(|key| !usable.contains_key(*key));
            misfits.extend(unknown.map(|key| format!("{key} of {}", item.manifest.name)));
        }
        misfits
    }
}

/// The file name of a pack's main file.
#[must_use]
pub fn file_name(id: &ModId) -> String {
    format!("{id}.toml")
}

/// Reads a pack's main file.
///
/// # Errors
///
/// Returns an error if the file can't be read or used.
pub fn load_one(path: &Path) -> Result<PackManifest> {
    let mut text = String::new();
    File::open(path)?
        .take(MAX_SIZE + 1)
        .read_to_string(&mut text)?;
    ensure!(text.len() as u64 <= MAX_SIZE, "it is too long");
    let table: toml::Table =
        toml::from_str(&text).map_err(|error| anyhow::anyhow!("{}", error.message()))?;
    ensure!(
        table.get("modpack") == Some(&toml::Value::Boolean(true)),
        "it is not the main file of a modpack, which has `modpack = true`. Mods belong in folders"
    );
    let manifest: PackManifest = toml::from_str(&text)?;
    ensure!(
        path.file_name().and_then(|name| name.to_str()) == Some(&file_name(&manifest.id)),
        "the file must be named `{}`, like its id",
        file_name(&manifest.id)
    );
    ensure!(!manifest.needs.is_empty(), "`needs` names no mods");
    ensure!(
        manifest.needs.len() <= MAX_MODS,
        "it has more than {MAX_MODS} mods"
    );
    let known: BTreeSet<_> = manifest.needs.iter().collect();
    ensure!(
        known.len() == manifest.needs.len(),
        "`needs` names a mod twice"
    );
    ensure!(
        !known.contains(&manifest.id),
        "a modpack can't contain itself"
    );
    if let Some(id) = manifest.settings.keys().find(|id| !known.contains(id)) {
        bail!("it has settings for `{id}`, which `needs` doesn't name");
    }
    Ok(manifest)
}

/// Adds the packs in `folder` to its mods. Files that can't be used are listed as broken.
///
/// # Errors
///
/// Returns an error if the folder can't be read.
pub fn load_all(folder: &Path, choices: &Choices, mods: &mut Mods) -> Result<()> {
    let mut paths = std::fs::read_dir(folder)?
        .map(|entry| entry.map(|entry| entry.path()))
        .collect::<std::io::Result<Vec<_>>>()?;
    paths.retain(|path| path.is_file() && path.extension().is_some_and(|end| end == "toml"));
    paths.sort();
    for path in paths {
        let name = path.file_name().unwrap_or_default().to_string_lossy();
        let result = load_one(&path).and_then(|manifest| {
            let id = &manifest.id;
            ensure!(
                !folder.join(id.as_str()).is_dir(),
                "a mod has the same id, `{id}`"
            );
            Ok(manifest)
        });
        match result {
            Ok(manifest) => mods.packs.push(Modpack {
                choice: choices.get(&manifest.id).cloned(),
                built_in: false,
                edited: false,
                manifest,
            }),
            Err(error) => {
                let problem = format!("{error:#}").trim_end().to_owned();
                mods.broken_packs.push((name.into_owned(), problem));
            }
        }
    }
    Ok(())
}

/// Reads what the player chose. Without a usable file, that is nothing.
#[must_use]
pub fn load_choices(path: &Path) -> Choices {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(error) => {
            if error.kind() != ErrorKind::NotFound {
                tracing::warn!("could not read {}: {error}", path.display());
            }
            return Choices::new();
        }
    };
    toml::from_str(&text).unwrap_or_else(|error| {
        tracing::warn!("could not use {}: {error}", path.display());
        Choices::new()
    })
}

/// Saves what the player chose for one pack.
///
/// # Errors
///
/// Returns an error if the file can't be written.
pub fn save_choice(path: &Path, id: ModId, choice: Choice) -> Result<()> {
    let mut choices = load_choices(path);
    choices.insert(id, choice);
    let text = toml::to_string(&choices).context("could not write the choice")?;
    // In one step, so a crash can't leave half of it.
    let new = path.with_extension("new");
    std::fs::write(&new, text)
        .and_then(|()| std::fs::rename(&new, path))
        .context("could not save the choice")
}

/// The settings that packs bring for a mod. If several packs that are on have the same
/// one, the first counts.
#[must_use]
pub fn settings_for(packs: &[Modpack], item: &InstalledMod) -> Values {
    let mut all = Values::new();
    for pack in packs.iter().filter(|pack| pack.is_on()) {
        if let Some(values) = pack.manifest.settings.get(&item.manifest.id) {
            for (key, value) in presets::usable(values, &item.manifest) {
                all.entry(key).or_insert(value);
            }
        }
    }
    all
}

/// Whether a pack looks for updates in place of this mod.
#[must_use]
pub fn updates(packs: &[Modpack], id: &ModId) -> bool {
    packs
        .iter()
        .any(|pack| pack.manifest.update.is_some() && pack.manifest.needs.contains(id))
}

/// Writes what the author of a pack has to publish into `target`: a ZIP file with the pack
/// and its mods, the file that `update` leads to, and the main file for new players.
/// `own` are the mods that come with BDSM, which are left out. Returns a text about it.
///
/// # Errors
///
/// Returns an error if the pack or one of its mods can't be used, or if a file can't be
/// written.
pub fn make(folder: &Path, id: &ModId, own: &[ModId], target: &Path) -> Result<String> {
    let main = folder.join(file_name(id));
    ensure!(main.is_file(), "there is no mods/{}", file_name(id));
    let pack = load_one(&main).with_context(|| format!("mods/{} can't be used", file_name(id)))?;
    let address = pack.update.as_ref().with_context(|| {
        format!(
            "mods/{} needs `update`, the address of the file that tells the newest version",
            file_name(id)
        )
    })?;
    let (place, listing) = address
        .as_str()
        .rsplit_once('/')
        .context("`update` has no file name")?;
    ensure!(
        listing.ends_with(".toml") && share::is_plain(listing) && listing != file_name(id),
        "`update` has to end with the name of a .toml file other than {}, such as {id}-update.toml",
        file_name(id)
    );
    let version = pack.version.as_str();
    // GitHub changes other letters in the names of files.
    let zip_name = format!("{id}-{}.zip", version.replace('+', "-"));

    let mut files = vec![(file_name(id), main.clone())];
    let mut listed = format!("{id} = \"{version}\"\n");
    let mut left_out = Vec::new();
    for id in &pack.needs {
        if own.contains(id) {
            left_out.push(id.as_str());
            continue;
        }
        let path = folder.join(id.as_str());
        let item =
            mods::load_one(&path).with_context(|| format!("the mod `{id}` can't be used"))?;
        let misfits = pack.settings.get(id).map_or(0, |values| {
            values.len() - presets::usable(values, &item.manifest).len()
        });
        ensure!(misfits == 0, "the settings for `{id}` don't fit the mod");
        let _ = writeln!(listed, "{id} = \"{}\"", item.manifest.version.as_str());
        for (name, path) in mods::files_of(&path, &item.manifest)? {
            files.push((format!("{id}/{name}"), path));
        }
    }
    share::check_names(files.iter().map(|(name, _)| name.as_str()))?;

    std::fs::create_dir_all(target).context("could not create the folder")?;
    let zip = target.join(&zip_name);
    write_zip(&files, &zip)?;
    let mut data = File::open(&zip)?;
    let (size, hash) = (data.metadata()?.len(), fetch::hash_of(&mut data)?);
    let programs = files.iter().any(|(name, _)| share::is_program(name));
    let text = format!(
        "url = \"{place}/{zip_name}\"\nsize = {size}\nsha256 = \"{hash}\"\nchanges = \"\"\nprograms = {programs}\n\n[mods]\n{listed}"
    );
    std::fs::write(target.join(listing), text).context("could not write the update file")?;
    std::fs::copy(&main, target.join(file_name(id))).context("could not copy the main file")?;

    let mut message = format!(
        "Saved in {}:\n  {zip_name}\n  {listing}\n  {}\nThe first two have to be available under {place}/. New players put the last one into their mods folder.",
        target.display(),
        file_name(id)
    );
    if !left_out.is_empty() {
        let _ = write!(
            message,
            "\nLeft out, because they come with BDSM: {}.",
            left_out.join(", ")
        );
    }
    Ok(message)
}

/// Writes files into a new ZIP file, under the names that they have there.
pub(crate) fn write_zip(files: &[(String, PathBuf)], target: &Path) -> Result<()> {
    let mut archive =
        ZipWriter::new(File::create(target).context("could not create the ZIP file")?);
    for (name, path) in files {
        let mut file = File::open(path).with_context(|| format!("could not read {name}"))?;
        let large = file.metadata()?.len() >= u64::from(u32::MAX);
        archive.start_file(
            name.as_str(),
            SimpleFileOptions::default().large_file(large),
        )?;
        std::io::copy(&mut file, &mut archive).with_context(|| format!("could not pack {name}"))?;
    }
    archive.finish()?.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::options::OptionValue;

    const PACK: &str = "modpack = true\nid = \"night\"\nname = \"Night\"\nversion = \"1.0\"\nneeds = [\"hud\", \"horn\"]\nupdate = \"https://example.com/x/night-update.toml\"\n[settings.hud]\nsize = 3\n";

    fn write(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }

    fn add_mod(folder: &Path, id: &str) {
        write(&folder.join(id).join("Scripts/main.lua"), "");
        write(
            &folder.join(id).join("mod.toml"),
            &format!(
                "id = \"{id}\"\nname = \"{id}\"\nversion = \"2.0\"\n[options.size]\nname = \"Size\"\ntype = \"number\"\ndefault = 1\nmin = 0\nmax = 5"
            ),
        );
    }

    fn load(folder: &Path, choices: &Choices) -> Mods {
        let mut mods = mods::load_all(folder, &BTreeMap::new()).unwrap();
        load_all(folder, choices, &mut mods).unwrap();
        mods
    }

    #[test]
    fn main_files_are_checked() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("night.toml");
        let read = |text: &str| {
            write(&path, text);
            load_one(&path)
        };
        assert_eq!(read(PACK).unwrap().needs.len(), 2);
        for (from, to) in [
            ("modpack = true", "modpack = false"),
            ("modpack = true\n", ""),
            ("id = \"night\"", "id = \"day\""),
            ("[\"hud\", \"horn\"]", "[]"),
            ("[\"hud\", \"horn\"]", "[\"hud\", \"hud\"]"),
            ("[\"hud\", \"horn\"]", "[\"hud\", \"night\"]"),
            ("[settings.hud]", "[settings.other]"),
            ("https:", "http:"),
            ("name = \"Night\"", "name = \"Night\"\nside = \"client\""),
        ] {
            assert!(PACK.contains(from));
            assert!(read(&PACK.replace(from, to)).is_err(), "{to}");
        }
    }

    #[test]
    fn packs_are_found_next_to_mods() {
        let root = tempfile::tempdir().unwrap();
        for id in ["hud", "horn", "taken"] {
            add_mod(root.path(), id);
        }
        write(&root.path().join("night.toml"), PACK);
        write(&root.path().join("mods.txt"), "");
        write(&root.path().join("list.toml"), "url = \"x\"");
        write(
            &root.path().join("taken.toml"),
            &PACK.replace("\"night\"", "\"taken\""),
        );
        let mods = load(root.path(), &Choices::new());
        assert_eq!(mods.packs.len(), 1);
        assert!(!mods.packs[0].is_on());
        let broken: Vec<_> = mods.broken_packs.iter().map(|one| &*one.0).collect();
        assert_eq!(broken, ["list.toml", "taken.toml"]);
        assert!(updates(&mods.packs, &"hud".parse().unwrap()));
        assert!(!updates(&mods.packs, &"taken".parse().unwrap()));
    }

    #[test]
    fn settings_only_count_while_the_pack_is_on() {
        let root = tempfile::tempdir().unwrap();
        add_mod(root.path(), "hud");
        let text = PACK.replace("size = 3", "size = 3\nold = true");
        write(&root.path().join("night.toml"), &text);
        let id: ModId = "night".parse().unwrap();
        let saved = root.path().join("choices");
        assert!(load_choices(&saved).is_empty());
        for enabled in [true, false] {
            let resume = vec!["hud".parse().unwrap()];
            save_choice(&saved, id.clone(), Choice { enabled, resume }).unwrap();
            let mods = load(root.path(), &load_choices(&saved));
            assert_eq!(mods.packs[0].choice.as_ref().unwrap().resume.len(), 1);
            let settings = settings_for(&mods.packs, &mods.installed[0]);
            assert_eq!(
                settings.get("size"),
                enabled.then_some(&OptionValue::Number(3.0))
            );
            assert_eq!(mods.packs[0].misfits(&mods), ["old of hud"]);
        }
        std::fs::write(&saved, "nonsense").unwrap();
        assert!(load_choices(&saved).is_empty());
    }

    #[test]
    fn packs_are_made_for_publishing() {
        let root = tempfile::tempdir().unwrap();
        let (mods, target) = (root.path().join("mods"), root.path().join("out"));
        for id in ["hud", "horn"] {
            add_mod(&mods, id);
        }
        write(&mods.join("night.toml"), PACK);
        let id: ModId = "night".parse().unwrap();
        let message = make(&mods, &id, &[], &target).unwrap();
        assert!(!message.contains("Left out"));
        let listing = std::fs::read_to_string(target.join("night-update.toml")).unwrap();
        assert!(listing.contains("url = \"https://example.com/x/night-1.0.zip\""));
        assert!(listing.contains("[mods]\nnight = \"1.0\"\nhud = \"2.0\"\nhorn = \"2.0\"\n"));
        assert!(target.join("night.toml").is_file() && target.join("night-1.0.zip").is_file());

        // Those of BDSM stay out.
        let message = make(&mods, &id, &["horn".parse().unwrap()], &target).unwrap();
        assert!(message.ends_with("come with BDSM: horn."), "{message}");
        let listing = std::fs::read_to_string(target.join("night-update.toml")).unwrap();
        assert!(!listing.contains("horn"));

        for (from, to) in [
            ("night-update.toml", "night.toml"),
            ("night-update.toml", ""),
            ("update = ", "# "),
            ("size = 3", "size = 9"),
            ("\"horn\"]", "\"none\"]"),
        ] {
            assert!(PACK.contains(from));
            write(&mods.join("night.toml"), &PACK.replace(from, to));
            assert!(make(&mods, &id, &[], &target).is_err(), "{to}");
        }
    }
}

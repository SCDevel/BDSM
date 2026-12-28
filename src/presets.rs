//! Presets: named settings of a mod. Mods bring their own in `mod.toml`; those that
//! players save are files in `presets/`, which can be passed on to others.

use std::collections::BTreeMap;
use std::fs::File;
use std::io::{ErrorKind, Read as _};
use std::path::Path;

use anyhow::{Context as _, Result, ensure};
use serde::{Deserialize, Serialize};

use crate::mods::{Manifest, ModId};
use crate::options::{OptionKind, OptionValue};

const MAX_SIZE: u64 = 64 * 1024;
const MAX_NAME: usize = 40;
const MAX_FILES: usize = 1000;

/// Settings of a mod, by the key of the option.
pub type Values = BTreeMap<String, OptionValue>;

/// A preset that a player saved, or got from somebody.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Preset {
    /// The mod it is for.
    #[serde(rename = "mod")]
    pub id: ModId,
    /// Name shown to players.
    pub name: String,
    /// The settings.
    pub options: Values,
}

/// Reads the presets in `folder`, by the name of the file. Others are only logged.
#[must_use]
pub fn load_all(folder: &Path) -> BTreeMap<String, Preset> {
    let mut presets = BTreeMap::new();
    for entry in std::fs::read_dir(folder)
        .into_iter()
        .flatten()
        .flatten()
        .take(MAX_FILES)
    {
        let name = entry.file_name().to_string_lossy().into_owned();
        if !name.ends_with(".toml") {
            continue;
        }
        match load(&entry.path()) {
            Ok(preset) => {
                presets.insert(name, preset);
            }
            Err(error) => tracing::warn!(name, "this preset can't be used: {error:#}"),
        }
    }
    presets
}

fn load(path: &Path) -> Result<Preset> {
    let mut text = String::new();
    File::open(path)?
        .take(MAX_SIZE + 1)
        .read_to_string(&mut text)?;
    ensure!(text.len() as u64 <= MAX_SIZE, "it is too long");
    let preset: Preset = toml::from_str(&text)?;
    check_name(&preset.name)?;
    Ok(preset)
}

fn check_name(name: &str) -> Result<()> {
    ensure!(
        !name.trim().is_empty()
            && name.chars().count() <= MAX_NAME
            && !name.chars().any(char::is_control),
        "preset names need 1 to {MAX_NAME} characters"
    );
    Ok(())
}

/// Keeps what the mod has, with values that it allows. Keys stay the player's own.
#[must_use]
pub fn usable(values: &Values, manifest: &Manifest) -> Values {
    values
        .iter()
        .filter(|(key, value)| {
            manifest
                .options
                .get(*key)
                .is_some_and(|option| option.kind != OptionKind::Key && option.accepts(value))
        })
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect()
}

/// Saves a preset, in place of one with the same name. Returns its file name.
///
/// # Errors
///
/// Returns an error if the name can't be used or the file can't be written.
pub fn save(folder: &Path, preset: &Preset) -> Result<String> {
    check_name(&preset.name)?;
    std::fs::create_dir_all(folder).context("could not create the presets folder")?;
    let existing = load_all(folder)
        .into_iter()
        .find(|(_, old)| old.id == preset.id && old.name == preset.name)
        .map(|(file, _)| file);
    let file = match existing {
        Some(file) => file,
        None => free_name(folder, preset).context("there are too many presets")?,
    };
    write(folder, &file, preset)?;
    Ok(file)
}

fn write(folder: &Path, file: &str, preset: &Preset) -> Result<()> {
    let text = toml::to_string(preset).context("could not write the preset")?;
    let new = folder.join(".new");
    std::fs::write(&new, text)
        .and_then(|()| std::fs::rename(&new, folder.join(file)))
        .context("could not save the preset")
}

/// Gives a preset another name. The file keeps its own.
///
/// # Errors
///
/// Returns an error if there is no such preset, if the name can't be used or is taken,
/// or if the file can't be written.
pub fn rename(folder: &Path, file: &str, name: String) -> Result<()> {
    check_name(&name)?;
    let mut all = load_all(folder);
    let mut preset = all.remove(file).context("this preset no longer exists")?;
    ensure!(
        !all.values()
            .any(|other| other.id == preset.id && other.name == name),
        "another preset is already named {name}"
    );
    preset.name = name;
    write(folder, file, &preset)
}

/// A file name that says what is inside, but only has letters that work anywhere.
fn free_name(folder: &Path, preset: &Preset) -> Option<String> {
    let mut plain = String::new();
    for letter in preset.name.chars() {
        if letter.is_ascii_alphanumeric() {
            plain.push(letter.to_ascii_lowercase());
        } else if !plain.is_empty() && !plain.ends_with('-') {
            plain.push('-');
        }
    }
    let plain = plain.trim_end_matches('-');
    (1..MAX_FILES)
        .map(|number| {
            let mut parts = vec![preset.id.as_str().to_owned()];
            parts.extend((!plain.is_empty()).then(|| plain.to_owned()));
            parts.extend((number > 1).then(|| number.to_string()));
            parts.join(".") + ".toml"
        })
        .find(|name| !folder.join(name).exists())
}

/// Deletes a preset.
///
/// # Errors
///
/// Returns an error if `file` isn't the name of a preset or can't be deleted.
pub fn delete(folder: &Path, file: &str) -> Result<()> {
    ensure!(
        load_all(folder).contains_key(file),
        "this preset no longer exists"
    );
    match std::fs::remove_file(folder.join(file)) {
        Err(error) if error.kind() != ErrorKind::NotFound => {
            Err(error).context("could not delete the preset")
        }
        _ => Ok(()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn preset(name: &str, size: f64) -> Preset {
        Preset {
            id: "hud".parse().unwrap(),
            name: name.to_owned(),
            options: Values::from([
                ("size".to_owned(), OptionValue::Number(size)),
                ("look".to_owned(), OptionValue::Text("a \"b\"".to_owned())),
                ("on".to_owned(), OptionValue::Toggle(true)),
            ]),
        }
    }

    #[test]
    fn presets_are_saved_replaced_and_deleted() {
        let root = tempfile::tempdir().unwrap();
        let folder = root.path().join("presets");
        assert!(load_all(&folder).is_empty());
        let first = save(&folder, &preset("Very Hard!", 1.0)).unwrap();
        assert_eq!(first, "hud.very-hard.toml");
        assert_eq!(save(&folder, &preset("Very Hard!", 2.0)).unwrap(), first);
        assert_eq!(
            save(&folder, &preset("very hard", 3.0)).unwrap(),
            "hud.very-hard.2.toml"
        );
        assert_eq!(save(&folder, &preset("../é", 3.0)).unwrap(), "hud.toml");
        for bad in ["", " ", "a\nb", &"x".repeat(41)] {
            assert!(save(&folder, &preset(bad, 1.0)).is_err());
        }
        std::fs::write(folder.join("broken.toml"), "mod = \"hud\"").unwrap();
        std::fs::write(folder.join("huge.toml"), " ".repeat(70_000)).unwrap();
        std::fs::write(folder.join("notes.txt"), "").unwrap();
        let all = load_all(&folder);
        assert_eq!(all.len(), 3);
        assert_eq!(all[&first], preset("Very Hard!", 2.0));

        assert!(delete(&folder, "../presets/hud.toml").is_err());
        assert!(delete(&folder, "notes.txt").is_err());
        delete(&folder, &first).unwrap();
        assert_eq!(load_all(&folder).len(), 2);
    }

    #[test]
    fn only_values_that_the_mod_allows_are_used() {
        let manifest: Manifest = toml::from_str(
            "id = \"hud\"\nname = \"HUD\"\nversion = \"1\"\n[options.size]\nname = \"Size\"\ntype = \"number\"\ndefault = 1\nmin = 0\nmax = 2\n[options.on]\nname = \"On\"\ntype = \"toggle\"\ndefault = true\n[options.wave]\nname = \"Wave\"\ntype = \"key\"\ndefault = \"G\"",
        )
        .unwrap();
        let mut values = preset("x", 1.5).options;
        values.insert("wave".to_owned(), OptionValue::Text("F".to_owned()));
        let used = usable(&values, &manifest);
        assert_eq!(used.keys().collect::<Vec<_>>(), ["on", "size"]);
        values.insert("size".to_owned(), OptionValue::Number(3.0));
        assert!(!usable(&values, &manifest).contains_key("size"));
    }

    #[test]
    fn presets_can_be_renamed() {
        let root = tempfile::tempdir().unwrap();
        let folder = root.path();
        let file = save(folder, &preset("one", 1.0)).unwrap();
        save(folder, &preset("two", 2.0)).unwrap();
        rename(folder, &file, "Three".to_owned()).unwrap();
        assert_eq!(load_all(folder)[&file], preset("Three", 1.0));
        rename(folder, &file, "Three".to_owned()).unwrap();
        for bad in ["two", "", "a\nb"] {
            assert!(rename(folder, &file, bad.to_owned()).is_err(), "{bad}");
        }
        assert!(rename(folder, "../x.toml", "x".to_owned()).is_err());
        assert_eq!(load_all(folder).len(), 2);
    }
}

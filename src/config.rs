//! The `bdsm.toml` settings file.

use std::collections::BTreeMap;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};

use bdsm_guard::policy::{HostRule, HostRuleError};
use serde::Deserialize;
use thiserror::Error;
use toml_edit::{DocumentMut, Item, Table, TableLike, value};

use crate::mods::ModId;
use crate::options::OptionValue;

/// The settings file of a new installation.
const TEMPLATE: &str = include_str!("bdsm.toml");

/// Errors from reading `bdsm.toml`.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum ConfigError {
    /// The file exists but can't be read.
    #[error("could not read {path}")]
    Read {
        /// The settings file.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
    /// The file has a syntax error or an invalid setting.
    #[error("invalid settings in {path}")]
    Invalid {
        /// The settings file.
        path: PathBuf,
        /// The underlying error.
        source: Box<dyn std::error::Error + Send + Sync>,
    },
    /// The file can't be changed.
    #[error("could not save {path}")]
    Write {
        /// The settings file.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
}

/// Validated settings.
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(try_from = "RawConfig")]
pub struct Config {
    /// Bodycam's install folder, when it should not be searched for.
    pub game_dir: Option<PathBuf>,
    /// Hosts allowed besides Steam.
    pub allowed_hosts: Vec<HostRule>,
    /// Key that opens BDSM's menu in the game.
    pub menu_key: FunctionKey,
    /// What the player chose for each mod.
    pub mods: BTreeMap<ModId, ModSettings>,
}

/// What the player chose for one mod.
#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct ModSettings {
    /// Whether the mod is started. Unset until the player decides.
    pub enabled: Option<bool>,
    /// Options the player changed.
    pub options: BTreeMap<String, OptionValue>,
}

/// A change made in the game's menu.
#[derive(Debug, Clone, PartialEq)]
pub enum Change {
    /// Turns a mod on or off.
    Enabled(ModId, bool),
    /// Sets an option of a mod.
    Option(ModId, String, OptionValue),
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct RawConfig {
    game_dir: Option<PathBuf>,
    allowed_hosts: Vec<String>,
    menu_key: Option<String>,
    mods: BTreeMap<ModId, ModSettings>,
}

#[derive(Debug, Error)]
enum SettingError {
    #[error("allowed_hosts: {0}")]
    Host(#[from] HostRuleError),
    #[error("menu_key: `{0}` is not one of F1 to F12")]
    Key(String),
}

impl TryFrom<RawConfig> for Config {
    type Error = SettingError;

    fn try_from(raw: RawConfig) -> Result<Self, Self::Error> {
        Ok(Self {
            game_dir: raw.game_dir,
            allowed_hosts: raw
                .allowed_hosts
                .iter()
                .map(|host| host.parse())
                .collect::<Result<_, _>>()?,
            menu_key: match raw.menu_key {
                Some(key) => FunctionKey::from_name(&key).ok_or(SettingError::Key(key))?,
                None => FunctionKey::default(),
            },
            mods: raw.mods,
        })
    }
}

impl Config {
    /// Reads the settings file, and creates it when there is none.
    ///
    /// # Errors
    ///
    /// Returns [`ConfigError`] if the file can't be read or created, or has
    /// invalid settings.
    pub fn load(path: &Path) -> Result<Self, ConfigError> {
        match read(path)? {
            Some(text) => parse(path, &text),
            None => {
                write(path, TEMPLATE)?;
                parse(path, TEMPLATE)
            }
        }
    }
}

/// Saves a change, and keeps everything else in the file as it is.
///
/// # Errors
///
/// Returns [`ConfigError`] if the file can't be read or written, or has invalid
/// settings. It stays unchanged then.
pub fn save(path: &Path, change: &Change) -> Result<(), ConfigError> {
    let text = read(path)?.unwrap_or_else(|| TEMPLATE.to_owned());
    // Refuses anything that isn't valid before touching it.
    parse(path, &text)?;
    let mut document: DocumentMut = text.parse().map_err(|error| invalid(path, error))?;
    apply(&mut document, change).ok_or_else(|| invalid(path, "`mods` is not a table"))?;
    let text = document.to_string();
    parse(path, &text)?;
    write(path, &text)
}

fn apply(document: &mut DocumentMut, change: &Change) -> Option<()> {
    let mods = table(document.as_table_mut(), "mods")?;
    match change {
        Change::Enabled(id, enabled) => {
            table(mods, id.as_str())?.insert("enabled", value(*enabled));
        }
        Change::Option(id, key, new) => {
            let new = match new {
                OptionValue::Toggle(on) => value(*on),
                OptionValue::Number(number) => value(*number),
                OptionValue::Choice(choice) => value(choice),
            };
            table(table(mods, id.as_str())?, "options")?.insert(key, new);
        }
    }
    Some(())
}

/// Returns a table inside another one, and adds it when missing.
fn table<'a>(parent: &'a mut dyn TableLike, key: &str) -> Option<&'a mut dyn TableLike> {
    let mut new = Table::new();
    // Leaves out the headers of tables that only contain other tables.
    new.set_implicit(true);
    parent
        .entry(key)
        .or_insert(Item::Table(new))
        .as_table_like_mut()
}

fn read(path: &Path) -> Result<Option<String>, ConfigError> {
    match std::fs::read_to_string(path) {
        Ok(text) => Ok(Some(text)),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(source) => Err(ConfigError::Read {
            path: path.to_owned(),
            source,
        }),
    }
}

fn parse(path: &Path, text: &str) -> Result<Config, ConfigError> {
    toml::from_str(text).map_err(|error| invalid(path, error))
}

fn invalid(path: &Path, error: impl Into<Box<dyn std::error::Error + Send + Sync>>) -> ConfigError {
    ConfigError::Invalid {
        path: path.to_owned(),
        source: error.into(),
    }
}

/// Replaces the file in one step, so a crash can't leave half of it.
fn write(path: &Path, text: &str) -> Result<(), ConfigError> {
    let new = path.with_extension("toml.new");
    std::fs::write(&new, text)
        .and_then(|()| std::fs::rename(&new, path))
        .map_err(|source| ConfigError::Write {
            path: path.to_owned(),
            source,
        })
}

/// One of the keys F1 to F12.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FunctionKey(u8);

impl FunctionKey {
    fn from_name(name: &str) -> Option<Self> {
        let number = name.strip_prefix(['F', 'f'])?.parse().ok()?;
        (1..=12).contains(&number).then_some(Self(number))
    }
}

impl Default for FunctionKey {
    fn default() -> Self {
        Self(7)
    }
}

impl std::fmt::Display for FunctionKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "F{}", self.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file(text: &str) -> (tempfile::TempDir, PathBuf) {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("bdsm.toml");
        std::fs::write(&path, text).unwrap();
        (folder, path)
    }

    #[test]
    fn missing_file_is_created_with_defaults() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("bdsm.toml");
        let config = Config::load(&path).unwrap();
        assert!(config.allowed_hosts.is_empty() && config.mods.is_empty());
        assert_eq!(config.menu_key.to_string(), "F7");
        assert_eq!(std::fs::read_to_string(&path).unwrap(), TEMPLATE);
        assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 1);
    }

    #[test]
    fn valid_settings_are_read() {
        let config: Config = toml::from_str(
            "allowed_hosts = [\"example.com\"]\nmenu_key = \"F9\"\n[mods.hud]\nenabled = true\noptions = { size = 2 }",
        )
        .unwrap();
        assert_eq!(config.allowed_hosts[0].as_str(), "example.com");
        assert_eq!(config.menu_key.to_string(), "F9");
        let hud = &config.mods[&"hud".parse().unwrap()];
        assert_eq!(hud.enabled, Some(true));
        assert_eq!(hud.options["size"], OptionValue::Number(2.0));
    }

    #[test]
    fn saving_keeps_comments_and_other_settings() {
        let hud: ModId = "hud".parse().unwrap();
        let changes = [
            Change::Enabled(hud.clone(), true),
            Change::Option(hud.clone(), "size".into(), OptionValue::Number(1.5)),
            Change::Option(
                hud.clone(),
                "text".into(),
                OptionValue::Choice("a \"b\"\n[mods.x]".into()),
            ),
        ];
        for start in [
            "# mine\nmenu_key = \"F9\" # keep\n",
            "# mine\nmenu_key = \"F9\" # keep\nmods = { hud = { enabled = false } }\n",
            "# mine\nmenu_key = \"F9\" # keep\n\n[mods.hud]\noptions = { size = 1 }\n",
        ] {
            let (_folder, path) = file(start);
            for change in &changes {
                save(&path, change).unwrap();
            }
            let text = std::fs::read_to_string(&path).unwrap();
            assert!(
                text.starts_with("# mine\nmenu_key = \"F9\" # keep\n"),
                "{text}"
            );
            let config = Config::load(&path).unwrap();
            assert_eq!(config.mods.len(), 1);
            assert_eq!(config.mods[&hud].enabled, Some(true));
            assert_eq!(config.mods[&hud].options["size"], OptionValue::Number(1.5));
            assert_eq!(
                config.mods[&hud].options["text"],
                OptionValue::Choice("a \"b\"\n[mods.x]".into())
            );
        }
    }

    #[test]
    fn broken_settings_are_not_overwritten() {
        let (_folder, path) = file("menu_key = ");
        let change = Change::Enabled("hud".parse().unwrap(), true);
        assert!(save(&path, &change).is_err());
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "menu_key = ");
    }

    #[test]
    fn unsafe_or_unknown_settings_are_refused() {
        for text in [
            "allowed_hosts = [\"api.epicgames.dev\"]",
            "allow_hosts = [\"example.com\"]",
            "menu_key = \"F13\"",
            "menu_key = \"Q\"",
            "[mods.Bad]\nenabled = true",
            "[mods.hud]\nenabeld = true",
        ] {
            assert!(toml::from_str::<Config>(text).is_err(), "{text}");
        }
    }
}

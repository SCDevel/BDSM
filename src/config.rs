//! The `bdsm.toml` settings file.

use std::collections::BTreeMap;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};

use bdsm_guard::policy::{HostRule, HostRuleError};
use serde::Deserialize;
use thiserror::Error;
use toml_edit::{DocumentMut, Item, Table, TableLike, value};

use crate::editors::Editor;
use crate::keys::KeyName;
use crate::mods::ModId;
use crate::options::OptionValue;
use crate::players::PlayerId;
use crate::presets::Values;
use crate::update::Channel;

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
#[derive(Debug, Clone, Deserialize)]
#[serde(try_from = "RawConfig")]
pub struct Config {
    /// Bodycam's install folder, when it should not be searched for.
    pub game_dir: Option<PathBuf>,
    /// Hosts allowed besides Steam.
    pub allowed_hosts: Vec<HostRule>,
    /// Key that opens BDSM's menu in the game.
    pub menu_key: KeyName,
    /// Key that opens the console in the game.
    pub console_key: KeyName,
    /// UDP port for hosting.
    pub host_port: HostPort,
    /// Which new versions to offer.
    pub updates: Channel,
    /// Whether friends who join can download the mods they need.
    pub share_mods: bool,
    /// The editor that opens projects. Unset until the player chooses one.
    pub editor: Option<Editor>,
    /// Players who can't join this player's games, with the name they had.
    pub blocked: BTreeMap<PlayerId, String>,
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
    /// Sets several options of a mod.
    Options(ModId, Values),
    /// Sets the key that opens the menu.
    MenuKey(KeyName),
    /// Sets the key that opens the console.
    ConsoleKey(KeyName),
    /// Sets the port for hosting.
    HostPort(HostPort),
    /// Sets which new versions to offer.
    Updates(Channel),
    /// Sets whether friends can download mods.
    ShareMods(bool),
    /// Sets the editor that opens projects.
    Editor(Editor),
    /// Keeps a player out.
    Block(PlayerId, String),
    /// Lets a player in again.
    Unblock(PlayerId),
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct RawConfig {
    game_dir: Option<PathBuf>,
    allowed_hosts: Vec<String>,
    menu_key: Option<KeyName>,
    console_key: Option<KeyName>,
    host_port: Option<HostPort>,
    updates: Option<Channel>,
    share_mods: Option<bool>,
    editor: Option<Editor>,
    blocked: BTreeMap<PlayerId, String>,
    mods: BTreeMap<ModId, ModSettings>,
}

#[derive(Debug, Error)]
enum SettingError {
    #[error("allowed_hosts: {0}")]
    Host(#[from] HostRuleError),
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
            menu_key: raw.menu_key.unwrap_or_else(KeyName::menu),
            console_key: raw.console_key.unwrap_or_else(KeyName::console),
            host_port: raw.host_port.unwrap_or_default(),
            updates: raw.updates.unwrap_or_default(),
            share_mods: raw.share_mods.unwrap_or(true),
            editor: raw.editor,
            blocked: raw.blocked,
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

/// Gives the settings of a mod to another ID, unless that has some already.
///
/// # Errors
///
/// Returns [`ConfigError`] if the file can't be read or written, or has invalid
/// settings. It stays unchanged then.
pub fn rename_mod(path: &Path, old: &ModId, new: &ModId) -> Result<(), ConfigError> {
    let Some(text) = read(path)? else {
        return Ok(());
    };
    let mut document: DocumentMut = text.parse().map_err(|error| invalid(path, error))?;
    let Some(mods) = document
        .get_mut("mods")
        .and_then(Item::as_table_like_mut)
        .filter(|mods| !mods.contains_key(new.as_str()))
    else {
        return Ok(());
    };
    let Some(settings) = mods.remove(old.as_str()) else {
        return Ok(());
    };
    mods.insert(new.as_str(), settings);
    let text = document.to_string();
    parse(path, &text)?;
    write(path, &text)
}

fn apply(document: &mut DocumentMut, change: &Change) -> Option<()> {
    let root = document.as_table_mut();
    match change {
        Change::Enabled(id, enabled) => {
            table(table(root, "mods")?, id.as_str())?.insert("enabled", value(*enabled));
        }
        Change::Option(id, key, new) => {
            options_of(root, id)?.insert(key, option_item(new));
        }
        Change::Options(id, values) => {
            let options = options_of(root, id)?;
            for (key, new) in values {
                options.insert(key, option_item(new));
            }
        }
        Change::MenuKey(key) => set(root, "menu_key", key.as_str()),
        Change::ConsoleKey(key) => set(root, "console_key", key.as_str()),
        Change::HostPort(port) => set(root, "host_port", i64::from(port.get())),
        Change::Updates(channel) => set(root, "updates", channel.as_str()),
        Change::Editor(editor) => set(root, "editor", editor.as_str()),
        Change::ShareMods(on) => set(root, "share_mods", *on),
        Change::Block(id, name) => {
            table(root, "blocked")?.insert(id.as_str(), value(name));
        }
        Change::Unblock(id) => {
            table(root, "blocked")?.remove(id.as_str());
        }
    }
    Some(())
}

fn options_of<'a>(root: &'a mut Table, id: &ModId) -> Option<&'a mut dyn TableLike> {
    table(table(table(root, "mods")?, id.as_str())?, "options")
}

fn option_item(new: &OptionValue) -> Item {
    match new {
        OptionValue::Toggle(on) => value(*on),
        OptionValue::Number(number) => value(*number),
        OptionValue::Text(text) => value(text),
    }
}

/// Sets a value, and keeps a comment behind the old one.
pub(crate) fn set(root: &mut Table, key: &str, new: impl Into<toml_edit::Value>) {
    let mut new = new.into();
    if let Some(old) = root.get(key).and_then(Item::as_value) {
        *new.decor_mut() = old.decor().clone();
    }
    root.insert(key, Item::Value(new));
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

/// A UDP port for hosting. Lower ports are reserved for the system.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(try_from = "u16")]
pub struct HostPort(u16);

impl HostPort {
    /// Lowest allowed port.
    pub const MIN: u16 = 1024;

    /// Returns the port number.
    #[must_use]
    pub fn get(self) -> u16 {
        self.0
    }
}

impl Default for HostPort {
    fn default() -> Self {
        Self(7777)
    }
}

impl TryFrom<u16> for HostPort {
    type Error = String;

    fn try_from(port: u16) -> Result<Self, Self::Error> {
        if port < Self::MIN {
            return Err(format!("the port must be {} to 65535", Self::MIN));
        }
        Ok(Self(port))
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
        assert_eq!(config.menu_key, KeyName::menu());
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
        assert_eq!(config.menu_key.as_str(), "F9");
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
                OptionValue::Text("a \"b\"\n[mods.x]".into()),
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
                OptionValue::Text("a \"b\"\n[mods.x]".into())
            );
        }
    }

    #[test]
    fn menu_key_and_port_are_replaced_in_place() {
        let (_folder, path) = file("menu_key = \"F9\" # keep\n\n[mods.hud]\nenabled = true\n");
        save(&path, &Change::MenuKey("G".to_owned().try_into().unwrap())).unwrap();
        save(&path, &Change::HostPort(HostPort(9000))).unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        assert!(text.starts_with("menu_key = \"G\" # keep\n"), "{text}");
        let config = Config::load(&path).unwrap();
        assert_eq!(config.menu_key.as_str(), "G");
        assert_eq!(config.host_port.get(), 9000);
        assert_eq!(config.mods.len(), 1);
    }

    #[test]
    fn players_are_blocked_and_let_in_again() {
        let (_folder, path) = file("menu_key = \"F9\" # keep\n");
        let id: PlayerId = "0123456789abcdef0123456789abcdef"
            .to_owned()
            .try_into()
            .unwrap();
        save(&path, &Change::Block(id.clone(), "A \"b\"\n[x]".into())).unwrap();
        assert_eq!(Config::load(&path).unwrap().blocked[&id], "A \"b\"\n[x]");
        save(&path, &Change::Unblock(id.clone())).unwrap();
        save(&path, &Change::Unblock(id)).unwrap();
        let config = Config::load(&path).unwrap();
        assert!(config.blocked.is_empty());
        assert_eq!(config.menu_key.as_str(), "F9");
        assert!(toml::from_str::<Config>("[blocked]\nx = \"y\"").is_err());
    }

    #[test]
    fn updates_are_off_until_chosen() {
        for text in ["", TEMPLATE] {
            let config: Config = toml::from_str(text).unwrap();
            assert_eq!(config.updates, Channel::Off, "{text}");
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
            "menu_key = \"\"",
            "updates = \"nightly\"",
            "console_key = \"left mouse\"",
            "host_port = 80",
            "host_port = 65536",
            "[mods.Bad]\nenabled = true",
            "[mods.hud]\nenabeld = true",
        ] {
            assert!(toml::from_str::<Config>(text).is_err(), "{text}");
        }
    }
}

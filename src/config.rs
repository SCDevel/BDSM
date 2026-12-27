//! The optional `bdsm.toml` settings file.

use std::io::ErrorKind;
use std::path::{Path, PathBuf};

use bdsm_guard::policy::{HostRule, HostRuleError};
use serde::Deserialize;
use thiserror::Error;

use crate::mods::{ModId, ModIdError};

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
        source: Box<toml::de::Error>,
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
    /// Mods in `mods/` that should not be started.
    pub disabled_mods: Vec<ModId>,
    /// Key that opens hosting in-game.
    pub host_key: FunctionKey,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct RawConfig {
    game_dir: Option<PathBuf>,
    allowed_hosts: Vec<String>,
    disabled_mods: Vec<String>,
    host_key: Option<String>,
}

#[derive(Debug, Error)]
enum SettingError {
    #[error("allowed_hosts: {0}")]
    Host(#[from] HostRuleError),
    #[error("disabled_mods: {0}")]
    Mod(#[from] ModIdError),
    #[error("host_key: `{0}` is not one of F1 to F12")]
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
            disabled_mods: raw
                .disabled_mods
                .iter()
                .map(|id| id.parse())
                .collect::<Result<_, _>>()?,
            host_key: match raw.host_key {
                Some(key) => FunctionKey::from_name(&key).ok_or(SettingError::Key(key))?,
                None => FunctionKey::default(),
            },
        })
    }
}

impl Config {
    /// Reads the settings file, or returns the defaults when there is none.
    ///
    /// # Errors
    ///
    /// Returns [`ConfigError`] if the file can't be read or has invalid settings.
    pub fn load(path: &Path) -> Result<Self, ConfigError> {
        let text = match std::fs::read_to_string(path) {
            Ok(text) => text,
            Err(error) if error.kind() == ErrorKind::NotFound => return Ok(Self::default()),
            Err(source) => {
                return Err(ConfigError::Read {
                    path: path.to_owned(),
                    source,
                });
            }
        };
        toml::from_str(&text).map_err(|source| ConfigError::Invalid {
            path: path.to_owned(),
            source: Box::new(source),
        })
    }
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

    #[test]
    fn missing_file_gives_defaults() {
        let dir = tempfile::tempdir().unwrap();
        let config = Config::load(&dir.path().join("bdsm.toml")).unwrap();
        assert!(config.allowed_hosts.is_empty());
        assert_eq!(config.host_key.to_string(), "F7");
    }

    #[test]
    fn valid_settings_are_read() {
        let config: Config = toml::from_str(
            "allowed_hosts = [\"example.com\"]\ndisabled_mods = [\"old-mod\"]\nhost_key = \"F9\"",
        )
        .unwrap();
        assert_eq!(config.allowed_hosts[0].as_str(), "example.com");
        assert_eq!(config.disabled_mods[0].as_str(), "old-mod");
        assert_eq!(config.host_key.to_string(), "F9");
    }

    #[test]
    fn unsafe_or_unknown_settings_are_refused() {
        for text in [
            "allowed_hosts = [\"api.epicgames.dev\"]",
            "allow_hosts = [\"example.com\"]",
            "host_key = \"F13\"",
            "host_key = \"Q\"",
        ] {
            assert!(toml::from_str::<Config>(text).is_err(), "{text}");
        }
    }
}

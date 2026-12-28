//! Options a mod offers to players, declared in its `mod.toml`.

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::keys::KeyName;

/// Steps between the lowest and highest number when a mod doesn't say.
const DEFAULT_STEPS: f64 = 20.0;

/// Reasons an option is refused.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum OptionError {
    /// The option's name can't be used in Lua and TOML.
    #[error("option `{0}` may only use a-z, 0-9 and `_`, and must start with a letter")]
    Key(String),
    /// The range of a number makes no sense.
    #[error("`min` must be lower than `max`, and `step` higher than 0")]
    Range,
    /// The section has no title.
    #[error("`section` must not be empty")]
    Section,
    /// The default is not one of the allowed values.
    #[error("the default is not an allowed value")]
    Default,
}

/// The value of an option.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum OptionValue {
    /// On or off.
    Toggle(bool),
    /// A number.
    Number(f64),
    /// One of the option's choices, or the name of a key.
    Text(String),
}

/// What a player can set an option to.
#[derive(Debug, Clone, PartialEq)]
pub enum OptionKind {
    /// On or off.
    Toggle,
    /// A number within limits.
    Number {
        /// Lowest value.
        min: f64,
        /// Highest value.
        max: f64,
        /// How much one press in the menu changes.
        step: f64,
    },
    /// One of these texts.
    Choice(Vec<String>),
    /// A key or mouse button.
    Key,
}

/// An option of a mod.
#[derive(Debug, Clone, Deserialize)]
#[serde(try_from = "RawOption")]
pub struct ModOption {
    /// Name shown to players.
    pub name: String,
    /// Title of the group in the menu that the option belongs to.
    pub section: Option<String>,
    /// Whether each player's own value counts, also in somebody else's game.
    pub personal: bool,
    /// The allowed values.
    pub kind: OptionKind,
    /// The value until the player changes it.
    pub default: OptionValue,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "lowercase", deny_unknown_fields)]
enum RawOption {
    Toggle {
        name: String,
        section: Option<String>,
        #[serde(default)]
        personal: bool,
        default: bool,
    },
    Number {
        name: String,
        section: Option<String>,
        #[serde(default)]
        personal: bool,
        default: f64,
        min: f64,
        max: f64,
        step: Option<f64>,
    },
    Choice {
        name: String,
        section: Option<String>,
        #[serde(default)]
        personal: bool,
        default: String,
        choices: Vec<String>,
    },
    Key {
        name: String,
        section: Option<String>,
        default: String,
    },
}

impl TryFrom<RawOption> for ModOption {
    type Error = OptionError;

    fn try_from(raw: RawOption) -> Result<Self, Self::Error> {
        let (name, section, personal, kind, default) = match raw {
            RawOption::Toggle {
                name,
                section,
                personal,
                default,
            } => (
                name,
                section,
                personal,
                OptionKind::Toggle,
                OptionValue::Toggle(default),
            ),
            RawOption::Number {
                name,
                section,
                personal,
                default,
                min,
                max,
                step,
            } => {
                let step = step.unwrap_or((max - min) / DEFAULT_STEPS);
                // Comparisons with "not a number" are false, so it is refused too.
                let sensible = min < max && step > 0.0;
                if !sensible || ![min, max, step].iter().all(|number| number.is_finite()) {
                    return Err(OptionError::Range);
                }
                let kind = OptionKind::Number { min, max, step };
                (name, section, personal, kind, OptionValue::Number(default))
            }
            RawOption::Choice {
                name,
                section,
                personal,
                default,
                choices,
            } => (
                name,
                section,
                personal,
                OptionKind::Choice(choices),
                OptionValue::Text(default),
            ),
            RawOption::Key {
                name,
                section,
                default,
            } => (
                name,
                section,
                true,
                OptionKind::Key,
                OptionValue::Text(default),
            ),
        };
        if section
            .as_ref()
            .is_some_and(|title| title.trim().is_empty())
        {
            return Err(OptionError::Section);
        }
        let option = Self {
            name,
            section,
            personal,
            kind,
            default,
        };
        if option.accepts(&option.default) {
            Ok(option)
        } else {
            Err(OptionError::Default)
        }
    }
}

impl ModOption {
    /// Returns whether the option can have this value.
    #[must_use]
    pub fn accepts(&self, value: &OptionValue) -> bool {
        match (&self.kind, value) {
            (OptionKind::Toggle, OptionValue::Toggle(_)) => true,
            (OptionKind::Number { min, max, .. }, OptionValue::Number(number)) => {
                (min..=max).contains(&number)
            }
            (OptionKind::Choice(choices), OptionValue::Text(choice)) => choices.contains(choice),
            (OptionKind::Key, OptionValue::Text(name)) => KeyName::is_valid(name),
            _ => false,
        }
    }

    /// Returns the player's value, or the default if there is none or a newer
    /// version of the mod no longer allows it.
    #[must_use]
    pub fn value<'a>(&'a self, saved: Option<&'a OptionValue>) -> &'a OptionValue {
        saved
            .filter(|value| self.accepts(value))
            .unwrap_or(&self.default)
    }
}

/// Checks that an option's key works as a name in Lua.
///
/// # Errors
///
/// Returns [`OptionError::Key`] if it doesn't.
pub fn check_key(key: &str) -> Result<(), OptionError> {
    let valid = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_';
    if key.starts_with(|c: char| c.is_ascii_lowercase()) && key.bytes().all(valid) {
        Ok(())
    } else {
        Err(OptionError::Key(key.to_owned()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SPEED: &str =
        "name = \"Speed\"\ntype = \"number\"\ndefault = 1\nmin = 0.5\nmax = 2.5\nstep = 0.5";

    #[test]
    fn numbers_stay_within_limits() {
        let speed: ModOption = toml::from_str(SPEED).unwrap();
        for (number, allowed) in [(0.5, true), (2.5, true), (0.4, false), (f64::NAN, false)] {
            assert_eq!(speed.accepts(&OptionValue::Number(number)), allowed);
        }
        assert!(!speed.accepts(&OptionValue::Toggle(true)));
    }

    #[test]
    fn values_that_are_no_longer_allowed_become_the_default() {
        let speed: ModOption = toml::from_str(SPEED).unwrap();
        let saved = OptionValue::Number(2.0);
        assert_eq!(speed.value(Some(&saved)), &saved);
        for bad in [OptionValue::Number(9.0), OptionValue::Text("x".into())] {
            assert_eq!(speed.value(Some(&bad)), &OptionValue::Number(1.0));
        }
        assert_eq!(speed.value(None), &OptionValue::Number(1.0));
    }

    #[test]
    fn contradicting_options_are_refused() {
        for text in [
            "name = \"A\"\ntype = \"number\"\ndefault = 1\nmin = 2\nmax = 1",
            "name = \"A\"\ntype = \"number\"\ndefault = 9\nmin = 1\nmax = 2",
            "name = \"A\"\ntype = \"number\"\ndefault = 1\nmin = 1\nmax = inf",
            "name = \"A\"\ntype = \"number\"\ndefault = 1\nmin = nan\nmax = 2",
            "name = \"A\"\ntype = \"number\"\ndefault = 1\nmin = 1\nmax = 2\nstep = 0",
            "name = \"A\"\ntype = \"choice\"\ndefault = \"x\"\nchoices = [\"y\"]",
            "name = \"A\"\ntype = \"toggle\"\ndefault = 1",
            "name = \"A\"\ntype = \"toggle\"\ndefault = true\nmin = 1",
            "name = \"A\"\ntype = \"key\"\ndefault = \"left mouse\"",
            "name = \"A\"\ntype = \"toggle\"\ndefault = true\nsection = \" \"",
            "name = \"A\"\ntype = \"colour\"\ndefault = 1",
        ] {
            assert!(toml::from_str::<ModOption>(text).is_err(), "{text}");
        }
    }

    #[test]
    fn keys_must_work_in_lua() {
        assert!(check_key("walk_speed2").is_ok());
        for key in ["", "2fast", "Walk", "a-b", "a b", "a\"b"] {
            assert!(check_key(key).is_err(), "{key}");
        }
    }
}

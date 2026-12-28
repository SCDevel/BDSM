//! Telling players apart, so that a host can keep somebody out.

use std::collections::hash_map::RandomState;
use std::hash::BuildHasher as _;
use std::path::Path;

use anyhow::{Context as _, Result};
use serde::Deserialize;

const LENGTH: usize = 32;

/// A random number that BDSM makes once for each folder. Hosts see it. It says
/// nothing about the player, and somebody who wants to can make a new one.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Deserialize)]
#[serde(try_from = "String")]
pub struct PlayerId(String);

impl PlayerId {
    /// Returns the ID as text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }

    fn random() -> Self {
        // The standard library seeds each state with random numbers of the system.
        let part = || RandomState::new().hash_one(std::time::SystemTime::now());
        Self(format!("{:016x}{:016x}", part(), part()))
    }

    /// Reads this player's ID, and makes one if there is none.
    ///
    /// # Errors
    ///
    /// Returns an error if the file can't be written.
    pub fn load(path: &Path) -> Result<Self> {
        if let Some(id) = std::fs::read_to_string(path)
            .ok()
            .and_then(|text| Self::try_from(text.trim().to_owned()).ok())
        {
            return Ok(id);
        }
        let id = Self::random();
        std::fs::write(path, id.as_str())
            .with_context(|| format!("could not write {}", path.display()))?;
        Ok(id)
    }
}

impl TryFrom<String> for PlayerId {
    type Error = String;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let valid = |b: u8| b.is_ascii_digit() || (b'a'..=b'f').contains(&b);
        if text.len() != LENGTH || !text.bytes().all(valid) {
            return Err(format!("`{text}` is not the ID of a player"));
        }
        Ok(Self(text))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_id_stays_the_same() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("player-id");
        let id = PlayerId::load(&path).unwrap();
        assert_eq!(PlayerId::load(&path).unwrap(), id);
        std::fs::write(&path, "damaged").unwrap();
        let new = PlayerId::load(&path).unwrap();
        assert_ne!(new, id);
        assert_eq!(PlayerId::load(&path).unwrap(), new);
        for bad in ["", "0", &"A".repeat(32), &"g".repeat(32)] {
            assert!(PlayerId::try_from(bad.to_owned()).is_err());
        }
    }
}

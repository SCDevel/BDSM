//! New versions of mods, for mods that name a web address with `update` in `mod.toml`.
//!
//! The file at that address tells the newest version and where its package is. BDSM
//! only installs it after the player agreed.

use anyhow::{Context as _, Result, anyhow};
use semver::Version;
use serde::Deserialize;

use crate::fetch::{FileHash, Remote, WebAddress};
use crate::mods::{Manifest, ModVersion};
use crate::update::Fetch;

const MAX_LISTING: usize = 64 * 1024;
const MAX_CHANGES: usize = 500;

/// The file that an `update` address leads to.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Listing {
    version: ModVersion,
    url: WebAddress,
    size: u64,
    sha256: FileHash,
    #[serde(default)]
    programs: bool,
    #[serde(default)]
    changes: String,
}

/// A newer version of a mod.
#[derive(Debug, Clone, PartialEq)]
pub struct ModUpdate {
    /// Its version.
    pub version: ModVersion,
    /// The package, a ZIP file.
    pub package: Remote,
    /// Whether it has files that Windows can run.
    pub programs: bool,
    /// What the author tells about it, on one line.
    pub changes: String,
}

/// Looks for a newer version of a mod. Returns nothing if there is none, or if the mod
/// has no `update` address.
///
/// # Errors
///
/// Returns an error if the website can't be reached or the file can't be used.
pub fn find(fetch: Fetch, manifest: &Manifest) -> Result<Option<ModUpdate>> {
    let Some(address) = &manifest.update else {
        return Ok(None);
    };
    let data = fetch(address.as_str(), MAX_LISTING)
        .with_context(|| format!("could not reach {}", address.host()))?;
    let text = String::from_utf8(data).context("the update file is not text")?;
    let listing: Listing = toml::from_str(&text)
        .map_err(|error| anyhow!("the update file is not valid: {}", error.message()))?;
    if !is_newer(&listing.version, &manifest.version) {
        return Ok(None);
    }
    let words: Vec<_> = listing.changes.split_whitespace().collect();
    Ok(Some(ModUpdate {
        version: listing.version,
        package: Remote {
            url: listing.url,
            size: listing.size,
            sha256: listing.sha256,
        },
        programs: listing.programs,
        changes: words.join(" ").chars().take(MAX_CHANGES).collect(),
    }))
}

/// Versions such as 1.2.0 are compared by number. With others, any difference counts.
fn is_newer(new: &ModVersion, old: &ModVersion) -> bool {
    match (Version::parse(new.as_str()), Version::parse(old.as_str())) {
        (Ok(new), Ok(old)) => new > old,
        _ => new != old,
    }
}

#[cfg(test)]
mod tests {
    use std::io;

    use super::*;

    fn look(installed: &str, listing: &str) -> Result<Option<ModUpdate>> {
        let manifest: Manifest = toml::from_str(&format!(
            "id = \"hud\"\nname = \"HUD\"\nversion = \"{installed}\"\nupdate = \"https://example.com/hud.toml\""
        ))
        .unwrap();
        let fetch = |url: &str, _: usize| {
            assert_eq!(url, "https://example.com/hud.toml");
            Ok(listing.as_bytes().to_vec())
        };
        find(&fetch, &manifest)
    }

    fn listing(version: &str) -> String {
        format!(
            "version = \"{version}\"\nurl = \"https://files.example.com/hud.zip\"\nsize = 9\nsha256 = \"{}\"\nchanges = \"\"\"New\n\tthings\"\"\"",
            "0".repeat(64)
        )
    }

    #[test]
    fn only_newer_versions_are_offered() {
        for (installed, listed, offered) in [
            ("1.2.0", "1.10.0", true),
            ("1.2.0", "1.2.0", false),
            ("1.2.0", "1.1.9", false),
            ("1.2.0", "1.3.0-beta.1", true),
            ("1.2", "1.2", false),
            ("1.2", "1.3", true),
        ] {
            let found = look(installed, &listing(listed)).unwrap();
            assert_eq!(found.is_some(), offered, "{installed} {listed}");
        }
        let found = look("1.0.0", &listing("2.0.0")).unwrap().unwrap();
        assert_eq!(found.changes, "New things");
        assert_eq!(found.package.url.host(), "files.example.com");
        assert!(!found.programs);
    }

    #[test]
    fn bad_answers_are_errors() {
        assert!(look("1.0.0", "<html>").is_err());
        assert!(look("1.0.0", &(listing("2.0.0") + "\nnew = 1")).is_err());
        let manifest: Manifest =
            toml::from_str("id = \"hud\"\nname = \"HUD\"\nversion = \"1\"").unwrap();
        let fail = |_: &str, _: usize| Err(io::ErrorKind::NotFound.into());
        // Without an address, nobody is asked.
        assert!(find(&fail, &manifest).unwrap().is_none());
    }
}

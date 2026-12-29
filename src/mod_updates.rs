//! Mods from websites: newer versions of installed ones, and modpacks.
//!
//! A web address leads to a small text file, the listing. It tells what there is and
//! where the package is, a ZIP file. BDSM only installs it after the player agreed.

use std::collections::BTreeMap;

use anyhow::{Context as _, Result, anyhow, bail, ensure};
use semver::Version;
use serde::Deserialize;

use crate::fetch::{FileHash, Remote, WebAddress};
use crate::mods::{Manifest, ModId, ModVersion};
use crate::update::Fetch;

const MAX_LISTING: usize = 64 * 1024;
const MAX_CHANGES: usize = 500;
const MAX_MODS: usize = 100;

/// The file that an address leads to.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Listing {
    /// For a single mod, which has the address in its `mod.toml`.
    version: Option<ModVersion>,
    /// For a modpack: the version of each mod.
    #[serde(default)]
    mods: BTreeMap<ModId, ModVersion>,
    url: WebAddress,
    size: u64,
    sha256: FileHash,
    #[serde(default)]
    programs: bool,
    #[serde(default)]
    changes: String,
}

/// Mods in one ZIP file on a website.
#[derive(Debug, Clone, PartialEq)]
pub struct Package {
    /// All mods in it, with their versions.
    pub mods: BTreeMap<ModId, ModVersion>,
    /// The ZIP file.
    pub file: Remote,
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
pub fn find(fetch: Fetch, manifest: &Manifest) -> Result<Option<Package>> {
    let Some(address) = &manifest.update else {
        return Ok(None);
    };
    let package = look(fetch, address, Some(&manifest.id))?;
    let version = package
        .mods
        .get(&manifest.id)
        .context("the modpack no longer has this mod")?;
    Ok(is_newer(version, &manifest.version).then_some(package))
}

/// Reads the listing at an address. Without `id`, it has to be one of a modpack, because
/// the other kind doesn't name its mod.
///
/// # Errors
///
/// Returns an error if the website can't be reached or the file can't be used.
pub fn look(fetch: Fetch, address: &WebAddress, id: Option<&ModId>) -> Result<Package> {
    let data = fetch(address.as_str(), MAX_LISTING)
        .with_context(|| format!("could not reach {}", address.host()))?;
    let text = String::from_utf8(data).context("the update file is not text")?;
    let listing: Listing = toml::from_str(&text)
        .map_err(|error| anyhow!("the update file is not valid: {}", error.message()))?;
    let mods = match (listing.version, id) {
        (None, _) if !listing.mods.is_empty() => listing.mods,
        (Some(version), Some(id)) if listing.mods.is_empty() => {
            BTreeMap::from([(id.clone(), version)])
        }
        (Some(_), None) if listing.mods.is_empty() => {
            bail!("the file doesn't name its mods with [mods], so it only works for updates")
        }
        _ => bail!("the update file needs either `version` or [mods]"),
    };
    ensure!(
        mods.len() <= MAX_MODS,
        "the modpack has more than {MAX_MODS} mods"
    );
    let words: Vec<_> = listing.changes.split_whitespace().collect();
    Ok(Package {
        mods,
        file: Remote {
            url: listing.url,
            size: listing.size,
            sha256: listing.sha256,
        },
        programs: listing.programs,
        changes: words.join(" ").chars().take(MAX_CHANGES).collect(),
    })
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

    fn look(installed: &str, listing: &str) -> Result<Option<Package>> {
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
        assert_eq!(found.file.url.host(), "files.example.com");
        assert!(!found.programs);
    }

    #[test]
    fn modpacks_name_their_mods() {
        let pack = listing("1").replace("version = \"1\"\n", "")
            + "\n[mods]\nhud = \"1.1.0\"\nhorn = \"2\"";
        let found = look("1.0.0", &pack).unwrap().unwrap();
        assert_eq!(found.mods.len(), 2);
        assert!(look("1.1.0", &pack).unwrap().is_none());
        assert!(look("1.0.0", &pack.replace("hud =", "other =")).is_err());
        assert!(look("1.0.0", &pack.replace("hud =", "Hud =")).is_err());
        assert!(look("1.0.0", &format!("version = \"1\"\n{pack}")).is_err());

        let address: WebAddress = "https://example.com/pack.toml"
            .to_owned()
            .try_into()
            .unwrap();
        let read = |text: &str| {
            let fetch = |_: &str, _: usize| Ok(text.as_bytes().to_vec());
            super::look(&fetch, &address, None)
        };
        assert_eq!(read(&pack).unwrap().mods.len(), 2);
        // Which mod would this be?
        assert!(read(&listing("1.0.0")).is_err());
        assert!(read(&pack[..pack.find("[mods]").unwrap()]).is_err());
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

//! Finds, checks and installs new versions of BDSM from its GitHub releases.
//!
//! Every downloaded file must match the SHA-256 that GitHub lists for it. The
//! old exe is kept until the new one has started, and put back if it doesn't.

use std::ffi::OsStr;
use std::io;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitStatus};

use semver::Version;
use serde::Deserialize;
use sha2::{Digest as _, Sha256};
use thiserror::Error;

use crate::files::EXE;

/// Where GitHub lists BDSM's releases, newest first.
pub const RELEASES: &str = "https://api.github.com/repos/SCDevel/BDSM/releases?per_page=30";
/// Lists the same releases without files or hashes. Unlike [`RELEASES`], GitHub
/// doesn't limit this one to 60 requests an hour, so it can be asked every minute.
pub const FEED: &str = "https://github.com/SCDevel/BDSM/releases.atom";
/// Where the files of each release are, by its tag.
pub const DOWNLOADS: &str = "https://github.com/SCDevel/BDSM/releases/download";

/// Tells the new version that it was started by an update.
pub const ENV_UPDATED: &str = "BDSM_UPDATED";

const SCRIPT: &str = "run-proton.sh";
const MAX_LIST: usize = 4 << 20;
const MAX_FILE: usize = 200 << 20;

/// Which versions BDSM offers to install.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Channel {
    /// Only full versions.
    Stable,
    /// Betas too.
    Beta,
    /// None; GitHub isn't asked. Used until the player chooses another.
    #[default]
    Off,
}

impl Channel {
    /// Returns the name used in the settings.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Stable => "stable",
            Self::Beta => "beta",
            Self::Off => "off",
        }
    }
}

/// Downloads a web address, up to a number of bytes.
pub type Fetch<'a> = &'a dyn Fn(&str, usize) -> io::Result<Vec<u8>>;

/// Errors from updating.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum UpdateError {
    /// A download failed.
    #[error("could not download {0}")]
    Download(String, #[source] io::Error),
    /// GitHub's list of releases has an unknown form.
    #[error("GitHub's list of releases could not be read")]
    List(#[from] serde_json::Error),
    /// A file isn't the one GitHub lists.
    #[error("{0} was damaged while downloading")]
    Hash(String),
    /// A file can't be replaced.
    #[error("could not replace {path}")]
    Replace {
        /// The file.
        path: PathBuf,
        /// The underlying error.
        source: io::Error,
    },
    /// The new version can't be started.
    #[error("the new version did not start, so the old one was put back")]
    Start(#[source] Option<io::Error>),
}

#[derive(Debug, Deserialize)]
struct Release {
    tag_name: String,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    assets: Vec<Asset>,
}

#[derive(Debug, Deserialize)]
struct Asset {
    name: String,
    digest: Option<String>,
}

/// A newer version of BDSM.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Update {
    /// Its version.
    pub version: Version,
    tag: String,
    exe_hash: String,
    script_hash: Option<String>,
}

/// Looks for the newest version after `current` on the releases page.
///
/// # Errors
///
/// Returns [`UpdateError`] if GitHub can't be reached or answers strangely.
pub fn find(
    fetch: Fetch,
    current: &Version,
    channel: Channel,
) -> Result<Option<Update>, UpdateError> {
    if channel == Channel::Off {
        return Ok(None);
    }
    let list = fetch(RELEASES, MAX_LIST)
        .map_err(|error| UpdateError::Download("the list of releases".to_owned(), error))?;
    let releases: Vec<Release> = serde_json::from_slice(&list)?;
    Ok(releases
        .into_iter()
        .filter_map(|release| usable(release, channel == Channel::Beta))
        .filter(|update| update.version > *current)
        .max_by(|a, b| a.version.cmp(&b.version)))
}

/// Looks only for the number of the newest version after `current`, which is
/// cheap enough to do often.
///
/// # Errors
///
/// Returns [`UpdateError`] if GitHub can't be reached.
pub fn peek(
    fetch: Fetch,
    current: &Version,
    channel: Channel,
) -> Result<Option<Version>, UpdateError> {
    if channel == Channel::Off {
        return Ok(None);
    }
    let feed = fetch(FEED, MAX_LIST)
        .map_err(|error| UpdateError::Download("the list of releases".to_owned(), error))?;
    // Every release has an id that ends with its tag. The notes can't contain
    // `<id>`, because their markup is escaped.
    Ok(String::from_utf8_lossy(&feed)
        .split("<id>")
        .skip(1)
        .filter_map(|rest| {
            let (id, _) = rest.split_once("</id>")?;
            let (_, tag) = id.rsplit_once('/')?;
            Version::parse(tag.strip_prefix('v')?).ok()
        })
        .filter(|version| version.pre.is_empty() || channel == Channel::Beta)
        .filter(|version| version > current)
        .max())
}

fn usable(release: Release, betas: bool) -> Option<Update> {
    let version = Version::parse(release.tag_name.strip_prefix('v')?).ok()?;
    let beta = release.prerelease || !version.pre.is_empty();
    if release.draft || (beta && !betas) {
        return None;
    }
    let hash = |name| {
        let asset = release.assets.iter().find(|asset| asset.name == name)?;
        let hash = asset.digest.as_deref()?.strip_prefix("sha256:")?;
        Some(hash.to_ascii_lowercase())
    };
    Some(Update {
        exe_hash: hash(EXE)?,
        script_hash: hash(SCRIPT),
        tag: release.tag_name,
        version,
    })
}

impl Update {
    /// Downloads this version and puts it in place of the exe at `exe`.
    ///
    /// # Errors
    ///
    /// Returns [`UpdateError`] if a download fails or is damaged, or if a file
    /// can't be replaced. The old version stays in place then.
    pub fn install(&self, fetch: Fetch, exe: &Path) -> Result<Installed, UpdateError> {
        let new_exe = self.download(fetch, EXE, &self.exe_hash)?;
        // Players on Windows may not have the script.
        let script = exe.with_file_name(SCRIPT);
        let new_script = match &self.script_hash {
            Some(hash) if script.is_file() => Some(self.download(fetch, SCRIPT, hash)?),
            _ => None,
        };

        let mut installed = Installed {
            exe: exe.to_owned(),
            script: None,
        };
        swap(exe, &new_exe)?;
        if let Some(new) = new_script {
            // Written into the same file, so it stays marked as a program.
            let replaced = std::fs::read(&script).and_then(|old| {
                installed.script = Some((script.clone(), old));
                std::fs::write(&script, new)
            });
            if let Err(source) = replaced {
                installed.undo()?;
                return Err(replace_error(&script, source));
            }
        }
        Ok(installed)
    }

    fn download(&self, fetch: Fetch, name: &str, hash: &str) -> Result<Vec<u8>, UpdateError> {
        let data = fetch(&format!("{DOWNLOADS}/{}/{name}", self.tag), MAX_FILE)
            .map_err(|error| UpdateError::Download(name.to_owned(), error))?;
        let actual: String = Sha256::digest(&data)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        if actual == hash {
            Ok(data)
        } else {
            Err(UpdateError::Hash(name.to_owned()))
        }
    }
}

/// A new version that is in place but has not proven itself yet.
#[derive(Debug)]
pub struct Installed {
    exe: PathBuf,
    script: Option<(PathBuf, Vec<u8>)>,
}

impl Installed {
    /// Starts the new version and waits until it ends. It creates `marker` as
    /// soon as it works; without that, the old version is put back.
    ///
    /// # Errors
    ///
    /// Returns [`UpdateError::Start`] if the new version didn't work, or
    /// [`UpdateError::Replace`] if the old one can't be put back.
    pub fn run<I>(self, args: I, marker: &Path) -> Result<ExitStatus, UpdateError>
    where
        I: IntoIterator<Item: AsRef<OsStr>>,
    {
        // It may not exist; if it can't be removed, the check below only
        // trusts the new version too early.
        let _ = std::fs::remove_file(marker);
        let result = Command::new(&self.exe)
            .args(args)
            .env(ENV_UPDATED, "1")
            .status();
        match result {
            Ok(status) if marker.exists() => Ok(status),
            other => {
                self.undo()?;
                Err(UpdateError::Start(other.err()))
            }
        }
    }

    fn undo(self) -> Result<(), UpdateError> {
        std::fs::rename(old_exe(&self.exe), &self.exe)
            .map_err(|source| replace_error(&self.exe, source))?;
        if let Some((script, old)) = self.script {
            std::fs::write(&script, old).map_err(|source| replace_error(&script, source))?;
        }
        Ok(())
    }
}

/// Removes the exe that an earlier update replaced, once nothing uses it.
pub fn clean_up(exe: &Path) {
    // Still in use right after an update; the next start tries again.
    let _ = std::fs::remove_file(old_exe(exe));
}

fn old_exe(exe: &Path) -> PathBuf {
    exe.with_extension("exe.old")
}

/// Windows allows renaming an exe that is running, but not writing to it.
fn swap(exe: &Path, new: &[u8]) -> Result<(), UpdateError> {
    let fresh = exe.with_extension("exe.new");
    let old = old_exe(exe);
    std::fs::write(&fresh, new).map_err(|source| replace_error(&fresh, source))?;
    std::fs::rename(exe, &old).map_err(|source| replace_error(exe, source))?;
    if let Err(source) = std::fs::rename(&fresh, exe) {
        std::fs::rename(&old, exe).map_err(|source| replace_error(exe, source))?;
        return Err(replace_error(exe, source));
    }
    Ok(())
}

fn replace_error(path: &Path, source: io::Error) -> UpdateError {
    UpdateError::Replace {
        path: path.to_owned(),
        source,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // SHA-256 of "new exe" and "new script".
    fn hash(data: &str) -> String {
        Sha256::digest(data)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect()
    }

    fn release(tag: &str, prerelease: bool) -> String {
        format!(
            r#"{{"tag_name":"{tag}","prerelease":{prerelease},"assets":[{{"name":"BDSM.exe","digest":"sha256:{}"}},{{"name":"run-proton.sh","digest":"sha256:{}"}}]}}"#,
            hash("new exe"),
            hash("new script"),
        )
    }

    fn newest(channel: Channel, current: &str, releases: &[String]) -> Option<String> {
        let list = format!("[{}]", releases.join(","));
        let fetch = move |url: &str, _: usize| {
            assert_eq!(url, RELEASES);
            Ok(list.clone().into_bytes())
        };
        find(&fetch, &Version::parse(current).unwrap(), channel)
            .unwrap()
            .map(|update| update.version.to_string())
    }

    #[test]
    fn newest_suitable_version_is_offered() {
        let all = [
            release("v9.4.0-beta.2", true),
            release("v9.4.0-beta.10", true),
            release("nonsense", false),
        ];
        let beta = |current, list| newest(Channel::Beta, current, list);
        let stable = |current, list| newest(Channel::Stable, current, list);
        assert_eq!(beta("9.4.0-beta.1", &all).as_deref(), Some("9.4.0-beta.10"));
        assert_eq!(beta("9.4.0-beta.10", &all), None);
        assert_eq!(stable("9.4.0-beta.1", &all), None);

        let full = [release("v9.4.0", false), release("v9.5.0-beta.1", true)];
        assert_eq!(stable("9.4.0-beta.10", &full).as_deref(), Some("9.4.0"));
        assert_eq!(stable("9.4.0", &full), None);
        assert_eq!(beta("9.4.0", &full).as_deref(), Some("9.5.0-beta.1"));
    }

    #[test]
    fn nothing_is_asked_when_updates_are_off() {
        let fetch = |_: &str, _: usize| panic!("asked GitHub");
        let current = Version::new(9, 4, 0);
        assert_eq!(find(&fetch, &current, Channel::Off).unwrap(), None);
        assert_eq!(peek(&fetch, &current, Channel::Off).unwrap(), None);
    }

    #[test]
    fn feed_tells_the_newest_suitable_version() {
        let peek = |current: &str, channel| {
            let fetch = |url: &str, _: usize| {
                assert_eq!(url, FEED);
                Ok(
                    br#"<feed><id>tag:github.com,2008:https://github.com/SCDevel/BDSM/releases</id>
<entry><id>tag:github.com,2008:Repository/1/v9.4.1-beta.2</id>
<content>&lt;id&gt;x/v99.0.0&lt;/id&gt; /releases/tag/v98.0.0</content></entry>
<entry><id>tag:github.com,2008:Repository/1/v9.4.1-beta.10</id></entry>
<entry><id>tag:github.com,2008:Repository/1/v9.4.0</id></entry>
<entry><id>tag:github.com,2008:Repository/1/nonsense</id></entry></feed>"#
                        .to_vec(),
                )
            };
            super::peek(&fetch, &Version::parse(current).unwrap(), channel)
                .unwrap()
                .map(|version| version.to_string())
        };
        let newest = Some("9.4.1-beta.10".to_owned());
        assert_eq!(peek("9.4.0-beta.7", Channel::Beta), newest);
        assert_eq!(peek("9.4.1-beta.10", Channel::Beta), None);
        assert_eq!(
            peek("9.4.0-beta.7", Channel::Stable).as_deref(),
            Some("9.4.0")
        );
        assert_eq!(peek("9.4.0", Channel::Stable), None);
    }

    #[test]
    fn releases_without_a_checked_exe_are_skipped() {
        let bare = r#"{"tag_name":"v9.9.0","assets":[{"name":"BDSM.exe","digest":null}]}"#;
        let draft = release("v9.9.1", false).replacen('{', r#"{"draft":true,"#, 1);
        assert_eq!(
            newest(Channel::Beta, "9.4.0", &[bare.to_owned(), draft]),
            None
        );
    }

    fn server(url: &str, _limit: usize) -> io::Result<Vec<u8>> {
        match url.rsplit('/').next() {
            Some("BDSM.exe") => Ok(b"new exe".to_vec()),
            Some("run-proton.sh") => Ok(b"new script".to_vec()),
            _ => Ok(format!("[{}]", release("v9.4.1", false)).into_bytes()),
        }
    }

    fn folder() -> (tempfile::TempDir, PathBuf, Update) {
        let root = tempfile::tempdir().unwrap();
        let exe = root.path().join(EXE);
        std::fs::write(&exe, "old exe").unwrap();
        std::fs::write(root.path().join(SCRIPT), "old script").unwrap();
        let update = find(&server, &Version::new(9, 4, 0), Channel::Stable)
            .unwrap()
            .unwrap();
        (root, exe, update)
    }

    fn contents(root: &Path) -> [String; 2] {
        [EXE, SCRIPT].map(|name| std::fs::read_to_string(root.join(name)).unwrap())
    }

    #[test]
    fn files_are_replaced_and_the_old_exe_is_cleaned_up() {
        let (root, exe, update) = folder();
        update.install(&server, &exe).unwrap();
        assert_eq!(contents(root.path()), ["new exe", "new script"]);
        assert!(old_exe(&exe).exists());
        clean_up(&exe);
        assert_eq!(std::fs::read_dir(root.path()).unwrap().count(), 2);
    }

    #[test]
    fn missing_script_is_not_added() {
        let (root, exe, update) = folder();
        std::fs::remove_file(root.path().join(SCRIPT)).unwrap();
        update.install(&server, &exe).unwrap();
        assert!(!root.path().join(SCRIPT).exists());
    }

    #[test]
    fn damaged_downloads_change_nothing() {
        let (root, exe, update) = folder();
        for damaged in [EXE, SCRIPT] {
            let fetch = |url: &str, limit: usize| {
                let mut data = server(url, limit)?;
                if url.ends_with(damaged) {
                    data.pop();
                }
                Ok(data)
            };
            let error = update.install(&fetch, &exe).unwrap_err();
            assert!(matches!(error, UpdateError::Hash(name) if name == damaged));
            assert_eq!(contents(root.path()), ["old exe", "old script"]);
        }
    }

    #[test]
    fn version_that_does_not_start_is_taken_back() {
        let (root, exe, update) = folder();
        let installed = update.install(&server, &exe).unwrap();
        // "new exe" is not a program.
        let error = installed
            .run(["--check"], &root.path().join("marker"))
            .unwrap_err();
        assert!(matches!(error, UpdateError::Start(_)), "{error}");
        assert_eq!(contents(root.path()), ["old exe", "old script"]);
    }
}

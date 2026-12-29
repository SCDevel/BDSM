//! Files that mods name with a web address, a size and a SHA-256 hash.
//!
//! Only the hash decides whether a file is the right one. The size is for the player,
//! and limits how much is downloaded; it may be a little off.

use std::fs::File;
use std::io::{self, Read as _, Write as _};
use std::path::Path;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

use anyhow::{Context as _, Result, bail, ensure};
use serde::Deserialize;
use sha2::{Digest as _, Sha256};

/// How far a size in a manifest may be off, in bytes.
pub const TOLERANCE: u64 = 1024 * 1024;

const MAX_ADDRESS: usize = 2000;

/// Gets each piece of a download, in order.
pub type Sink<'a> = &'a mut dyn FnMut(&[u8]) -> io::Result<()>;

/// Downloads a web address of at most this many bytes.
pub type Download<'a> = &'a dyn Fn(&str, u64, Sink) -> io::Result<()>;

/// An encrypted web address, such as `https://example.com/file.zip`.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(try_from = "String")]
pub struct WebAddress(String);

impl WebAddress {
    /// Returns the address as text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// Returns the website, as shown to the player.
    #[must_use]
    pub fn host(&self) -> &str {
        let rest = self.0.strip_prefix("https://").unwrap_or(&self.0);
        rest.split(['/', ':']).next().unwrap_or(rest)
    }
}

impl TryFrom<String> for WebAddress {
    type Error = String;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        let plain = |b: u8| b.is_ascii_alphanumeric() || b == b'.' || b == b'-';
        let fine = text.strip_prefix("https://").is_some_and(|rest| {
            let (server, path) = rest.split_once('/').unwrap_or((rest, ""));
            let (host, port) = server.split_once(':').unwrap_or((server, "443"));
            rest.contains('/')
                && !host.is_empty()
                // Also keeps out names before an @, which could pass as the website.
                && host.bytes().all(plain)
                && port.parse::<u16>().is_ok()
                && path.bytes().all(|b| b.is_ascii_graphic())
        });
        if fine && text.len() <= MAX_ADDRESS {
            Ok(Self(text))
        } else {
            Err(format!(
                "`{text}` is not an address such as https://example.com/file.zip"
            ))
        }
    }
}

/// A SHA-256 hash, as 64 hexadecimal digits.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(try_from = "String")]
pub struct FileHash(String);

impl FileHash {
    /// Returns the hash as lowercase text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl TryFrom<String> for FileHash {
    type Error = String;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        if text.len() == 64 && text.bytes().all(|b| b.is_ascii_hexdigit()) {
            Ok(Self(text.to_ascii_lowercase()))
        } else {
            Err(format!(
                "`{text}` is not a SHA-256 hash with 64 hexadecimal digits"
            ))
        }
    }
}

/// A file on a website.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Remote {
    /// Where it is.
    pub url: WebAddress,
    /// Its size in bytes, up to [`TOLERANCE`] off.
    pub size: u64,
    /// Its hash.
    pub sha256: FileHash,
}

impl Remote {
    /// Whether a file can be this one, by its size alone.
    #[must_use]
    pub fn size_fits(&self, size: u64) -> bool {
        self.size.abs_diff(size) <= TOLERANCE
    }

    /// Whether the file at `path` is this one. Reads all of it.
    ///
    /// # Errors
    ///
    /// Returns an error if the file can't be read.
    pub fn matches(&self, path: &Path) -> io::Result<bool> {
        let mut file = File::open(path)?;
        if !self.size_fits(file.metadata()?.len()) {
            return Ok(false);
        }
        Ok(hash_of(&mut file)? == self.sha256.0)
    }

    /// Downloads the file to `target`. What was there stays until the new one is complete
    /// and right.
    ///
    /// # Errors
    ///
    /// Returns an error if the download fails or was cancelled, if the file isn't the
    /// expected one, or if it can't be written.
    pub fn save(&self, download: Download, target: &Path, job: &Job) -> Result<()> {
        let mut new = target.as_os_str().to_owned();
        new.push(".new");
        let new = Path::new(&new);
        let result = self
            .save_unchecked(download, new, job)
            .and_then(|()| std::fs::rename(new, target).context("could not write the download"));
        if result.is_err() {
            // The problem before is the one to tell.
            let _ = std::fs::remove_file(new);
        }
        result
    }

    fn save_unchecked(&self, download: Download, target: &Path, job: &Job) -> Result<()> {
        let mut file = File::create(target).context("could not write the download")?;
        let mut hasher = Sha256::new();
        let limit = self.size.saturating_add(TOLERANCE);
        let result = download(self.url.as_str(), limit, &mut |piece| {
            if job.is_cancelled() {
                return Err(io::ErrorKind::Interrupted.into());
            }
            hasher.update(piece);
            job.shared
                .received
                .fetch_add(piece.len() as u64, Ordering::Relaxed);
            file.write_all(piece)
        });
        if job.is_cancelled() {
            bail!("Download cancelled.");
        }
        result.with_context(|| format!("could not download from {}", self.url.host()))?;
        file.flush().context("could not write the download")?;
        ensure!(
            hex(hasher) == self.sha256.0,
            "the file from {} does not match its expected hash",
            self.url.host()
        );
        Ok(())
    }
}

/// Returns the SHA-256 hash of a file.
///
/// # Errors
///
/// Returns an error if the file can't be read.
pub fn hash_of(file: &mut File) -> io::Result<String> {
    let mut hasher = Sha256::new();
    let mut buffer = vec![0; 256 * 1024];
    loop {
        match file.read(&mut buffer)? {
            0 => return Ok(hex(hasher)),
            count => hasher.update(&buffer[..count]),
        }
    }
}

fn hex(hasher: Sha256) -> String {
    hasher
        .finalize()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// The download that runs now, if any. There is one at a time.
#[derive(Debug, Default)]
pub struct Progress {
    busy: AtomicBool,
    cancelled: AtomicBool,
    received: AtomicU64,
}

impl Progress {
    /// Reserves the place for a download, until the job is dropped.
    ///
    /// # Errors
    ///
    /// Returns an error if another download runs.
    pub fn begin(self: &Arc<Self>) -> Result<Job> {
        ensure!(
            !self.busy.swap(true, Ordering::AcqRel),
            "Another download is in progress."
        );
        self.cancelled.store(false, Ordering::Release);
        self.received.store(0, Ordering::Release);
        Ok(Job {
            shared: Arc::clone(self),
        })
    }

    /// Stops the download that runs now.
    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
    }

    /// Returns how many bytes have arrived.
    #[must_use]
    pub fn received(&self) -> u64 {
        self.received.load(Ordering::Acquire)
    }
}

/// A download that runs.
#[derive(Debug)]
pub struct Job {
    shared: Arc<Progress>,
}

impl Job {
    /// Whether the player stopped it.
    #[must_use]
    pub fn is_cancelled(&self) -> bool {
        self.shared.cancelled.load(Ordering::Acquire)
    }
}

impl Drop for Job {
    fn drop(&mut self) {
        self.shared.busy.store(false, Ordering::Release);
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A file with these contents, on a website that doesn't exist.
    pub(crate) fn remote(contents: &[u8], size: u64) -> Remote {
        let mut hasher = Sha256::new();
        hasher.update(contents);
        Remote {
            url: "https://example.com/a/file".to_owned().try_into().unwrap(),
            size,
            sha256: hex(hasher).try_into().unwrap(),
        }
    }

    #[test]
    fn addresses_name_the_website_that_is_asked() {
        for (text, host) in [
            ("https://example.com/a.zip", "example.com"),
            ("https://example.com:8443/", "example.com"),
        ] {
            assert_eq!(WebAddress::try_from(text.to_owned()).unwrap().host(), host);
        }
        for bad in [
            "",
            "http://example.com/a",
            "https://example.com",
            "https:///a",
            "https://good.com@bad.com/a",
            "https://good.com:80@bad.com/a",
            "https://example.com/a b",
            "https://example.com/a\nb",
            "https://exämple.com/a",
        ] {
            assert!(WebAddress::try_from(bad.to_owned()).is_err(), "{bad}");
        }
    }

    #[test]
    fn only_the_right_file_is_kept() {
        let root = tempfile::tempdir().unwrap();
        let target = root.path().join("file");
        let progress = Arc::new(Progress::default());
        let give = |data: &'static [u8]| {
            move |_: &str, limit: u64, sink: Sink| {
                assert_eq!(limit, 3 + TOLERANCE);
                data.chunks(2).try_for_each(sink)
            }
        };
        let file = remote(b"right", 3);

        let job = progress.begin().unwrap();
        assert!(progress.begin().is_err());
        file.save(&give(b"right"), &target, &job).unwrap();
        assert_eq!(progress.received(), 5);
        assert!(file.matches(&target).unwrap());
        drop(job);

        let job = progress.begin().unwrap();
        assert_eq!(progress.received(), 0);
        assert!(file.save(&give(b"wrong"), &target, &job).is_err());
        // The one from before stays, and nothing else is left.
        assert!(file.matches(&target).unwrap());
        assert_eq!(std::fs::read_dir(root.path()).unwrap().count(), 1);
        std::fs::remove_file(&target).unwrap();
        progress.cancel();
        let error = file.save(&give(b"right"), &target, &job).unwrap_err();
        assert_eq!(error.to_string(), "Download cancelled.");
        assert!(!target.exists());
        drop(job);
        // A new one isn't stopped by that.
        assert!(!progress.begin().unwrap().is_cancelled());
    }

    #[test]
    fn a_size_can_be_a_little_off_but_not_the_contents() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("file");
        std::fs::write(&path, "right").unwrap();
        assert!(remote(b"right", TOLERANCE).matches(&path).unwrap());
        assert!(!remote(b"right", TOLERANCE + 6).matches(&path).unwrap());
        assert!(!remote(b"wrong", 5).matches(&path).unwrap());
    }
}

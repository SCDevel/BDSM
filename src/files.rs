//! The files that BDSM unpacks when it starts: its libraries, scripts and mods.
//!
//! There are two versions of BDSM. `BDSM_PACKED.exe` has the files inside. `BDSM.exe`
//! only knows their hashes, and downloads them from its own release on GitHub, once per
//! version. Both unpack the same ZIP files.

use std::borrow::Cow;
use std::path::Path;
use std::sync::Arc;

use anyhow::{Context as _, Result, ensure};

use crate::bundle::Bundle;
use crate::fetch::{Download, Progress, Remote};

/// Whether this is a release build, with files to unpack.
pub const IS_RELEASE: bool = cfg!(any(packed, fetched));

/// The name of this version of BDSM on the releases page.
pub const EXE: &str = if cfg!(packed) {
    "BDSM_PACKED.exe"
} else {
    "BDSM.exe"
};

/// Returns the files, or nothing if this isn't a release build. `cache` is where
/// downloads are kept. `agree` gets the size of a download, and tells whether the player
/// wants it.
///
/// # Errors
///
/// Returns an error if a file is needed and can't be downloaded, or if the player
/// doesn't agree.
#[cfg(packed)]
pub fn get(_cache: &Path, _agree: &dyn Fn(u64) -> bool) -> Result<Option<Bundle>> {
    Ok(Some(Bundle {
        files: Cow::Borrowed(include_bytes!(env!("BDSM_FILES_PATH"))),
        mods: Cow::Borrowed(include_bytes!(env!("BDSM_MODS_PATH"))),
    }))
}

/// Returns the files, or nothing if this isn't a release build. `cache` is where
/// downloads are kept. `agree` gets the size of a download, and tells whether the player
/// wants it.
///
/// # Errors
///
/// Returns an error if a file is needed and can't be downloaded, or if the player
/// doesn't agree.
#[cfg(fetched)]
pub fn get(cache: &Path, agree: &dyn Fn(u64) -> bool) -> Result<Option<Bundle>> {
    let remote = |name: &str, size: &str, hash: &str| -> Result<Remote> {
        let version = env!("CARGO_PKG_VERSION");
        let url = format!("{}/v{version}/{name}", crate::update::DOWNLOADS);
        Ok(Remote {
            url: url.try_into().map_err(anyhow::Error::msg)?,
            size: size.parse()?,
            sha256: hash.to_owned().try_into().map_err(anyhow::Error::msg)?,
        })
    };
    let files = remote(
        "BDSM-files.zip",
        env!("BDSM_FILES_SIZE"),
        env!("BDSM_FILES_HASH"),
    )?;
    let mods = remote(
        "BDSM-mods.zip",
        env!("BDSM_MODS_SIZE"),
        env!("BDSM_MODS_HASH"),
    )?;
    load(&files, &mods, cache, &crate::web::download, agree).map(Some)
}

/// Returns nothing, because this isn't a release build.
///
/// # Errors
///
/// Never.
#[cfg(not(any(packed, fetched)))]
pub fn get(_cache: &Path, _agree: &dyn Fn(u64) -> bool) -> Result<Option<Bundle>> {
    Ok(None)
}

/// Reads both files from `cache`, and downloads those that aren't there or aren't right.
#[cfg_attr(not(any(fetched, test)), allow(dead_code))]
fn load(
    files: &Remote,
    mods: &Remote,
    cache: &Path,
    download: Download,
    agree: &dyn Fn(u64) -> bool,
) -> Result<Bundle> {
    let wanted = [
        (files, cache.join("files.zip")),
        (mods, cache.join("mods.zip")),
    ];
    let missing: Vec<_> = wanted
        .iter()
        .filter(|(remote, path)| !remote.matches(path).unwrap_or(false))
        .collect();
    if !missing.is_empty() {
        let size = missing.iter().map(|(remote, _)| remote.size).sum();
        ensure!(
            agree(size),
            "BDSM can't start without its files. BDSM_PACKED.exe on the releases page contains them."
        );
        std::fs::create_dir_all(cache).context("could not create the folder for downloads")?;
        let job = Arc::new(Progress::default()).begin()?;
        for (remote, path) in missing {
            tracing::info!(url = remote.url.as_str(), "downloading");
            remote.save(download, path, &job).context(
                "BDSM's files could not be downloaded. Try again, or use BDSM_PACKED.exe from the releases page, which contains them",
            )?;
        }
    }
    let read = |path: &Path| -> Result<Cow<'static, [u8]>> {
        let data = std::fs::read(path);
        Ok(Cow::Owned(data.with_context(|| {
            format!("could not read {}", path.display())
        })?))
    };
    Ok(Bundle {
        files: read(&wanted[0].1)?,
        mods: read(&wanted[1].1)?,
    })
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use sha2::{Digest as _, Sha256};

    use super::*;

    fn remote(name: &str, data: &str) -> Remote {
        let hash: String = Sha256::digest(data)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        Remote {
            url: format!("https://example.com/{name}").try_into().unwrap(),
            size: data.len() as u64,
            sha256: hash.try_into().unwrap(),
        }
    }

    #[test]
    fn files_are_downloaded_once_and_checked() {
        let cache = tempfile::tempdir().unwrap();
        let (files, mods) = (remote("files", "all files"), remote("mods", "mods"));
        let asked = RefCell::new(Vec::new());
        let download = |url: &str, _: u64, sink: crate::fetch::Sink| {
            asked.borrow_mut().push(url.to_owned());
            sink(if url.ends_with("files") {
                b"all files"
            } else {
                b"mods"
            })
        };
        let get = |agree| load(&files, &mods, cache.path(), &download, &|_| agree);
        assert!(get(false).is_err());
        assert!(asked.borrow().is_empty());
        let bundle = get(true).unwrap();
        assert_eq!(
            (&*bundle.files, &*bundle.mods),
            (&b"all files"[..], &b"mods"[..])
        );
        assert_eq!(asked.borrow().len(), 2);
        // The next start neither asks nor downloads.
        get(false).unwrap();
        assert_eq!(asked.borrow().len(), 2);
        // Only the damaged one is replaced.
        std::fs::write(cache.path().join("mods.zip"), "nope").unwrap();
        get(true).unwrap();
        assert_eq!(asked.borrow().len(), 3);

        let wrong = |_: &str, _: u64, sink: crate::fetch::Sink| sink(b"else");
        std::fs::remove_file(cache.path().join("mods.zip")).unwrap();
        assert!(load(&files, &mods, cache.path(), &wrong, &|_| true).is_err());
        assert!(!cache.path().join("mods.zip").exists());
    }
}

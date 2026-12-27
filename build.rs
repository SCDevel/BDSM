//! Packs everything BDSM needs at run time into the exe.
//!
//! `scripts/dist.sh` puts the files in a folder and names it in `BDSM_BUNDLE`.
//! Without it, for example while testing, the exe contains no files.

use std::fs::File;
use std::io::{self, Write as _};
use std::path::{Path, PathBuf};

use zip::write::SimpleFileOptions;

fn main() -> io::Result<()> {
    println!("cargo::rerun-if-env-changed=BDSM_BUNDLE");
    println!("cargo::rustc-check-cfg=cfg(bundled)");
    let Some(folder) = std::env::var_os("BDSM_BUNDLE").map(PathBuf::from) else {
        return Ok(());
    };
    println!("cargo::rustc-cfg=bundled");
    println!("cargo::rerun-if-changed={}", folder.display());

    let out = std::env::var_os("OUT_DIR").map(PathBuf::from);
    let out = out.ok_or_else(|| io::Error::other("cargo did not set OUT_DIR"))?;
    let mut archive = zip::ZipWriter::new(File::create(out.join("bundle.zip"))?);
    add_folder(&mut archive, &folder, "")?;
    archive.finish()?;
    Ok(())
}

/// Adds files in a fixed order and without times, so builds are repeatable.
fn add_folder(archive: &mut zip::ZipWriter<File>, folder: &Path, prefix: &str) -> io::Result<()> {
    let mut paths = std::fs::read_dir(folder)?
        .map(|entry| entry.map(|entry| entry.path()))
        .collect::<io::Result<Vec<_>>>()?;
    paths.sort();
    for path in paths {
        let file_name = path.file_name().unwrap_or_default().to_string_lossy();
        let name = format!("{prefix}{file_name}");
        if path.is_dir() {
            add_folder(archive, &path, &format!("{name}/"))?;
        } else {
            archive.start_file(name, SimpleFileOptions::default())?;
            archive.write_all(&std::fs::read(&path)?)?;
        }
    }
    Ok(())
}

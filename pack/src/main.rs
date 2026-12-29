//! Packs a folder into a ZIP file. Used by `scripts/dist.sh`, never shipped.
//!
//! Usage: `bdsm-pack <folder> <file.zip>`

use std::fs::File;
use std::path::{Path, PathBuf};

use anyhow::{Context as _, Result, bail};
use zip::ZipWriter;
use zip::write::SimpleFileOptions;

fn main() -> Result<()> {
    let arguments: Vec<_> = std::env::args_os().skip(1).map(PathBuf::from).collect();
    let [folder, target] = arguments.as_slice() else {
        bail!("usage: bdsm-pack <folder> <file.zip>");
    };
    pack(folder, target)
}

fn pack(folder: &Path, target: &Path) -> Result<()> {
    let file =
        File::create(target).with_context(|| format!("could not write {}", target.display()))?;
    let mut archive = ZipWriter::new(file);
    add_folder(&mut archive, folder, "")?;
    archive.finish()?;
    Ok(())
}

/// Adds files in a fixed order and without times, so the same files give the same ZIP.
fn add_folder(archive: &mut ZipWriter<File>, folder: &Path, prefix: &str) -> Result<()> {
    let mut paths = std::fs::read_dir(folder)
        .with_context(|| format!("could not read {}", folder.display()))?
        .map(|entry| entry.map(|entry| entry.path()))
        .collect::<std::io::Result<Vec<_>>>()?;
    paths.sort();
    for path in paths {
        let file_name = path.file_name().unwrap_or_default().to_string_lossy();
        let name = format!("{prefix}{file_name}");
        if path.is_dir() {
            add_folder(archive, &path, &format!("{name}/"))?;
        } else {
            archive.start_file(name, SimpleFileOptions::default())?;
            std::io::copy(&mut File::open(&path)?, archive)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_same_files_give_the_same_zip() {
        let root = tempfile::tempdir().unwrap();
        let mut packed = Vec::new();
        for (name, order) in [("a", ["1.txt", "2.txt"]), ("b", ["2.txt", "1.txt"])] {
            let folder = root.path().join(name);
            std::fs::create_dir_all(folder.join("in")).unwrap();
            for file in order {
                std::fs::write(folder.join("in").join(file), file).unwrap();
            }
            let target = root.path().join(format!("{name}.zip"));
            pack(&folder, &target).unwrap();
            packed.push(std::fs::read(target).unwrap());
        }
        assert_eq!(packed[0], packed[1]);
    }
}

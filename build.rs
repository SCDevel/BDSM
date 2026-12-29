//! Tells BDSM about the files that it unpacks when it starts.
//!
//! `scripts/dist.sh` makes them, and names the ZIP files in `BDSM_FILES` and
//! `BDSM_MODS`. With `BDSM_PACKED`, they become a part of the exe; otherwise it only gets
//! their size and hash, and downloads them. Without them, for example while testing, the
//! exe knows no files.

use std::io;
use std::path::PathBuf;

use sha2::{Digest as _, Sha256};

fn main() -> io::Result<()> {
    println!("cargo::rustc-check-cfg=cfg(packed, fetched)");
    for name in ["BDSM_FILES", "BDSM_MODS", "BDSM_PACKED"] {
        println!("cargo::rerun-if-env-changed={name}");
    }
    let path = |name| std::env::var_os(name).map(PathBuf::from);
    let (Some(files), Some(mods)) = (path("BDSM_FILES"), path("BDSM_MODS")) else {
        return Ok(());
    };
    let packed = std::env::var_os("BDSM_PACKED").is_some();
    println!(
        "cargo::rustc-cfg={}",
        if packed { "packed" } else { "fetched" }
    );
    for (name, path) in [("FILES", files), ("MODS", mods)] {
        println!("cargo::rerun-if-changed={}", path.display());
        let data = std::fs::read(&path)?;
        let hash: String = Sha256::digest(&data)
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        println!("cargo::rustc-env=BDSM_{name}_PATH={}", path.display());
        println!("cargo::rustc-env=BDSM_{name}_SIZE={}", data.len());
        println!("cargo::rustc-env=BDSM_{name}_HASH={hash}");
    }
    Ok(())
}

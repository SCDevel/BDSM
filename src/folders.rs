//! Shows folders in the computer's file manager.

use std::path::{Component, Path, PathBuf, Prefix};
use std::process::Command;

/// Opens the folder in a new window, without waiting for it.
///
/// # Errors
///
/// Returns an error if the folder doesn't exist or the file manager can't start.
pub fn show(folder: &Path) -> std::io::Result<()> {
    if !folder.is_dir() {
        return Err(std::io::ErrorKind::NotADirectory.into());
    }
    let mut command = if is_wine() {
        // It uses the Linux desktop's own file manager.
        let mut command = Command::new(wine_browser());
        command.arg(url(folder));
        command
    } else {
        let mut command = Command::new(windows().join("explorer.exe"));
        // Explorer opens the wrong folder if there is a `/` in the path.
        command.arg(folder.components().collect::<PathBuf>());
        command
    };
    command.spawn().map(drop)
}

/// Whether this runs on Linux, through Proton.
#[must_use]
pub fn is_wine() -> bool {
    wine_browser().is_file()
}

/// Only Wine has this program.
fn wine_browser() -> PathBuf {
    windows().join("system32").join("winebrowser.exe")
}

fn windows() -> PathBuf {
    std::env::var_os("SystemRoot").map_or_else(|| r"C:\Windows".into(), PathBuf::from)
}

/// Returns the folder as a `file://` address.
fn url(folder: &Path) -> String {
    let mut url = "file://".to_owned();
    for part in folder.components() {
        match part {
            Component::Prefix(prefix) => {
                if let Prefix::Disk(letter) | Prefix::VerbatimDisk(letter) = prefix.kind() {
                    url.push('/');
                    url.push(char::from(letter));
                    url.push(':');
                }
            }
            Component::Normal(name) => {
                url.push('/');
                for byte in name.to_string_lossy().bytes() {
                    if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
                        url.push(char::from(byte));
                    } else {
                        url.push_str(&format!("%{byte:02X}"));
                    }
                }
            }
            Component::RootDir | Component::CurDir | Component::ParentDir => {}
        }
    }
    url
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn special_letters_are_kept_in_addresses() {
        let expected = "/my%20mods%20%231/%C3%BC%25";
        if cfg!(windows) {
            assert_eq!(
                url(Path::new(r"Z:/home\my mods #1/ü%")),
                format!("file:///Z:/home{expected}")
            );
        } else {
            assert_eq!(
                url(Path::new("/home/my mods #1/ü%")),
                format!("file:///home{expected}")
            );
        }
    }

    #[test]
    fn missing_folders_are_reported() {
        let folder = tempfile::tempdir().unwrap();
        assert!(show(&folder.path().join("nope")).is_err());
    }
}

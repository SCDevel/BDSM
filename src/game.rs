//! Finding the installed game without changing it.

use std::path::{Path, PathBuf};

use keyvalues_parser::{Obj, Value};
use thiserror::Error;

/// Bodycam's Steam App ID.
pub const APP_ID: u32 = 2_406_770;

/// Game version this BDSM was made for. BDSM's own version starts with its last
/// two numbers: 9.4.0 is the first BDSM for Bodycam 0.9.4.
pub const KNOWN_VERSION: &str = "0.9.4";

/// Steam's build number of that version.
pub const KNOWN_BUILD: &str = "27627648";

/// The real game, relative to the install folder. `Bodycam.exe` next to it is
/// only the anti-cheat starter.
const SHIPPING_EXE: &[&str] = &["Bodycam", "Binaries", "Win64", "Bodycam-Win64-Shipping.exe"];

/// Errors from looking for the game.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum GameError {
    /// No Steam library contains the game.
    #[error("Bodycam was not found in any Steam library; set game_dir in bdsm.toml")]
    NotFound,
    /// The folder exists but isn't a Bodycam install.
    #[error("{0} is not a Bodycam install folder")]
    NotBodycam(PathBuf),
    /// A Steam file can't be read.
    #[error("could not read {path}")]
    Read {
        /// The Steam file.
        path: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
    /// A Steam file has unexpected contents.
    #[error("{0} has an unexpected format")]
    Format(PathBuf),
}

/// An installed copy of the game.
#[derive(Debug, Clone)]
pub struct Installation {
    /// The folder that Steam installed the game into.
    pub root: PathBuf,
    /// The game's executable, without anti-cheat.
    pub exe: PathBuf,
    /// Steam's build ID, when its manifest was found.
    pub build: Option<String>,
    /// The Steam library's `steamapps` folder, when the game is inside one.
    steamapps: Option<PathBuf>,
}

impl Installation {
    /// Opens the install at `root`.
    ///
    /// # Errors
    ///
    /// Returns [`GameError`] if this isn't Bodycam or its Steam manifest is broken.
    pub fn open(root: &Path) -> Result<Self, GameError> {
        let exe = SHIPPING_EXE
            .iter()
            .fold(root.to_owned(), |path, part| path.join(part));
        if !exe.is_file() {
            return Err(GameError::NotBodycam(root.to_owned()));
        }
        // <library>/steamapps/common/Bodycam
        let steamapps = root.parent().and_then(Path::parent).map(Path::to_owned);
        let manifest = steamapps
            .as_ref()
            .map(|folder| manifest_path(folder))
            .filter(|path| path.is_file());
        let build = match manifest {
            Some(path) => Some(read_manifest(&path)?.build),
            None => None,
        };
        Ok(Self {
            root: root.to_owned(),
            exe,
            build,
            steamapps,
        })
    }

    /// Searches the Steam libraries listed under the given Steam folders.
    ///
    /// Steam can leave a manifest behind in a library the game has moved out of,
    /// so a broken entry doesn't end the search.
    ///
    /// # Errors
    ///
    /// Returns the first problem found if no library has a working install.
    pub fn find(steam_folders: &[PathBuf]) -> Result<Self, GameError> {
        let mut problem = None;
        for steam in steam_folders {
            let list = steam.join("steamapps").join("libraryfolders.vdf");
            if !list.is_file() {
                continue;
            }
            let libraries = read_libraries(&list).unwrap_or_else(|error| {
                problem.get_or_insert(error);
                Vec::new()
            });
            for library in libraries {
                let steamapps = library.join("steamapps");
                let path = manifest_path(&steamapps);
                if !path.is_file() {
                    continue;
                }
                let found = read_manifest(&path).and_then(|manifest| {
                    Self::open(&steamapps.join("common").join(manifest.folder))
                });
                match found {
                    Ok(game) => return Ok(game),
                    Err(error) => {
                        problem.get_or_insert(error);
                    }
                }
            }
        }
        Err(problem.unwrap_or(GameError::NotFound))
    }

    /// Returns the folder with the player's normal saves and settings.
    ///
    /// Under Proton these are in the game's own Windows environment, which is
    /// not the one BDSM runs in.
    #[must_use]
    pub fn normal_saved_dir(&self) -> Option<PathBuf> {
        let proton = self.steamapps.as_ref().map(|folder| {
            folder
                .join("compatdata")
                .join(APP_ID.to_string())
                .join("pfx/drive_c/users/steamuser/AppData/Local/Bodycam/Saved")
        });
        let windows = std::env::var_os("LOCALAPPDATA")
            .map(|folder| PathBuf::from(folder).join("Bodycam").join("Saved"));
        proton.into_iter().chain(windows).find(|path| path.is_dir())
    }
}

/// Lists places where Steam may be installed on this computer.
#[must_use]
pub fn steam_folders() -> Vec<PathBuf> {
    let mut folders = Vec::new();
    // Steam sets this for programs it starts through Proton.
    if let Some(path) = std::env::var_os("STEAM_COMPAT_CLIENT_INSTALL_PATH") {
        folders.push(local_path(&path.to_string_lossy()));
    }
    // Wine sets WINEHOMEDIR to the Linux home folder, such as `\??\Z:\home\me`.
    let home = std::env::var("WINEHOMEDIR")
        .map(|home| home.trim_start_matches(r"\??\").to_owned())
        .or_else(|_| std::env::var("HOME"));
    if let Ok(home) = home {
        folders.push(local_path(&home).join(".local/share/Steam"));
    }
    #[cfg(windows)]
    folders.extend(registry_steam_folder());
    folders
}

#[cfg(windows)]
fn registry_steam_folder() -> Option<PathBuf> {
    use std::os::windows::ffi::OsStringExt as _;
    use windows_sys::Win32::System::Registry::{HKEY_CURRENT_USER, RRF_RT_REG_SZ, RegGetValueW};
    use windows_sys::w;

    let mut buffer = [0_u16; 1024];
    let mut size = u32::try_from(size_of_val(&buffer)).ok()?;
    // SAFETY: the names are constant strings, and `size` is the buffer's size in bytes.
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!("Software\\Valve\\Steam"),
            w!("SteamPath"),
            RRF_RT_REG_SZ,
            std::ptr::null_mut(),
            buffer.as_mut_ptr().cast(),
            &raw mut size,
        )
    };
    if status != 0 {
        return None;
    }
    let length = buffer.iter().position(|&unit| unit == 0)?;
    Some(std::ffi::OsString::from_wide(&buffer[..length]).into())
}

/// Converts a path from Steam's files into one this process can open.
///
/// Under Proton, Steam lists Linux paths, which Wine shows on drive `Z:`.
fn local_path(path: &str) -> PathBuf {
    if cfg!(windows) && path.starts_with('/') {
        PathBuf::from(format!("Z:{path}"))
    } else {
        PathBuf::from(path)
    }
}

fn manifest_path(steamapps: &Path) -> PathBuf {
    steamapps.join(format!("appmanifest_{APP_ID}.acf"))
}

struct SteamManifest {
    folder: String,
    build: String,
}

fn read_manifest(path: &Path) -> Result<SteamManifest, GameError> {
    let text = read_text(path)?;
    let format_error = || GameError::Format(path.to_owned());
    let vdf = keyvalues_parser::parse(&text).map_err(|_| format_error())?;
    let root = vdf.value.get_obj().ok_or_else(format_error)?;
    let folder = text_field(root, "installdir").ok_or_else(format_error)?;
    let build = text_field(root, "buildid")
        .filter(|build| !build.is_empty() && build.bytes().all(|b| b.is_ascii_digit()))
        .ok_or_else(format_error)?;
    Ok(SteamManifest {
        folder: folder.to_owned(),
        build: build.to_owned(),
    })
}

fn read_libraries(path: &Path) -> Result<Vec<PathBuf>, GameError> {
    let text = read_text(path)?;
    let format_error = || GameError::Format(path.to_owned());
    let vdf = keyvalues_parser::parse(&text).map_err(|_| format_error())?;
    let root = vdf.value.get_obj().ok_or_else(format_error)?;
    Ok(root
        .values()
        .flatten()
        .filter_map(Value::get_obj)
        .filter_map(|library| text_field(library, "path"))
        .map(local_path)
        .collect())
}

fn text_field<'a>(object: &'a Obj<'_>, key: &str) -> Option<&'a str> {
    object.get(key)?.first()?.get_str()
}

fn read_text(path: &Path) -> Result<String, GameError> {
    std::fs::read_to_string(path).map_err(|source| GameError::Read {
        path: path.to_owned(),
        source,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Builds a Steam folder whose second library holds a fake Bodycam.
    fn fake_steam(build: &str) -> (tempfile::TempDir, PathBuf) {
        let root = tempfile::tempdir().unwrap();
        let steam = root.path().join("steam");
        let library = root.path().join("library");
        let win64 = library.join("steamapps/common/Bodycam/Bodycam/Binaries/Win64");
        std::fs::create_dir_all(steam.join("steamapps")).unwrap();
        std::fs::create_dir_all(&win64).unwrap();
        std::fs::write(win64.join("Bodycam-Win64-Shipping.exe"), "").unwrap();
        let escape = |path: &Path| path.display().to_string().replace('\\', "\\\\");
        std::fs::write(
            steam.join("steamapps/libraryfolders.vdf"),
            format!(
                "\"libraryfolders\"\n{{\n\"0\"\n{{\n\"path\" \"{}\"\n}}\n\"1\"\n{{\n\"path\" \"{}\"\n}}\n}}\n",
                escape(&steam),
                escape(&library)
            ),
        )
        .unwrap();
        std::fs::write(
            library.join("steamapps/appmanifest_2406770.acf"),
            format!(
                "\"AppState\"\n{{\n\"appid\" \"2406770\"\n\"installdir\" \"Bodycam\"\n\"buildid\" \"{build}\"\n}}\n"
            ),
        )
        .unwrap();
        (root, steam)
    }

    #[test]
    fn version_of_bdsm_follows_the_game() {
        let (major, minor) = (
            env!("CARGO_PKG_VERSION_MAJOR"),
            env!("CARGO_PKG_VERSION_MINOR"),
        );
        assert_eq!(format!("0.{major}.{minor}"), KNOWN_VERSION);
    }

    #[test]
    fn game_is_found_in_a_second_library() {
        let (_root, steam) = fake_steam("123");
        let game = Installation::find(&[steam]).unwrap();
        assert!(game.exe.ends_with("Bodycam-Win64-Shipping.exe"));
        assert_eq!(game.build.as_deref(), Some("123"));
    }

    #[test]
    fn missing_game_is_reported() {
        let empty = tempfile::tempdir().unwrap();
        let result = Installation::find(&[empty.path().to_owned()]);
        assert!(matches!(result, Err(GameError::NotFound)));
    }

    #[test]
    fn build_id_must_be_a_number() {
        let (_root, steam) = fake_steam("1\\\"x");
        assert!(matches!(
            Installation::find(&[steam]),
            Err(GameError::Format(_))
        ));
    }

    #[test]
    fn other_folders_are_refused() {
        let empty = tempfile::tempdir().unwrap();
        let result = Installation::open(empty.path());
        assert!(matches!(result, Err(GameError::NotBodycam(_))));
    }
}

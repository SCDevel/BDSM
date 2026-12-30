//! Opens projects in Unreal, with the project and plugin of BDSM `DevKit`.
//!
//! The plugin and BDSM meet in a folder of the user, because either can be anywhere:
//! - `places.txt`: Unreal's program and the `.uproject` file, written by the plugin
//! - `running`: held open by the plugin while Unreal runs
//! - `open.txt`: the ID of a project and BDSM's folder, for the plugin
//!
//! Under Proton, `run-proton.sh` does the same, because only it can start Linux programs.

use std::ffi::OsString;
use std::fs::OpenOptions;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::sync::Mutex;

use anyhow::{Context as _, Result};

use crate::editors;
use crate::mods::ModId;

/// The `.uproject` file of BDSM `DevKit`.
const PROJECT: &str = "BDSMDevKit.uproject";

/// The Unreal that was started here. Its plugin needs a while until it holds `running`.
static STARTED: Mutex<Option<Child>> = Mutex::new(None);

/// Opens a project in Unreal, which may run already. `root` is BDSM's folder, and `exchange`
/// the one that `run-proton.sh` watches.
///
/// # Errors
///
/// Returns an error if Unreal can't be started.
pub fn open(root: &Path, id: &ModId, exchange: &Path) -> Result<()> {
    if editors::script_answers()? {
        return editors::ask_script(&format!("unreal {id}"), exchange);
    }
    let link = std::env::var_os("LOCALAPPDATA").context("Windows has no folder for settings")?;
    let link = PathBuf::from(link).join("BDSMDevKit");
    std::fs::create_dir_all(&link)?;
    let mut started = STARTED
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let starts = matches!(started.as_mut().map(Child::try_wait), Some(Ok(None)));
    if !starts && !is_held(&link.join("running")) {
        let (program, project) = find(&link, root)?;
        let child = Command::new(program).arg(project).spawn();
        *started = Some(child.context("could not start Unreal")?);
    }
    // Unreal takes it as soon as it is ready.
    let new = link.join("open.new");
    std::fs::write(&new, format!("{id}\n{}\n", root.display()))
        .and_then(|()| std::fs::rename(&new, link.join("open.txt")))
        .context("could not leave a message for Unreal")
}

/// Returns the program to start and the project.
fn find(link: &Path, root: &Path) -> Result<(OsString, PathBuf)> {
    let places = std::fs::read_to_string(link.join("places.txt")).unwrap_or_default();
    let mut lines = places.lines().map(PathBuf::from);
    let program = lines.next().filter(|path| path.is_file());
    let project = [lines.next(), Some(root.join("unreal").join(PROJECT))]
        .into_iter()
        .flatten()
        .find(|path| path.is_file() && path.file_name().is_some_and(|name| name == PROJECT));
    let project = project.with_context(|| {
        format!("BDSM DevKit's Unreal project was not found. Open {PROJECT} in Unreal once")
    })?;
    // Windows Explorer opens it with the version of Unreal that it belongs to.
    Ok((program.map_or("explorer.exe".into(), Into::into), project))
}

/// Whether another program has the file open for writing.
fn is_held(file: &Path) -> bool {
    match OpenOptions::new().write(true).open(file) {
        Ok(_) => false,
        Err(error) => error.kind() != ErrorKind::NotFound,
    }
}

/// Whether a project is for Unreal, by its `devkit.toml`. Lua projects have no such file.
///
/// # Errors
///
/// Returns an error if the file can't be used.
pub fn is_project(folder: &Path) -> Result<bool> {
    let text = match std::fs::read_to_string(folder.join("devkit.toml")) {
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(false),
        text => text.context("could not read devkit.toml")?,
    };
    let about: toml::Table = toml::from_str(&text).context("devkit.toml has a mistake")?;
    Ok(about.get("kind").and_then(toml::Value::as_str) == Some("unreal"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unreal_is_found_by_what_the_plugin_wrote() {
        let root = tempfile::tempdir().unwrap();
        let link = root.path().join("link");
        std::fs::create_dir_all(&link).unwrap();
        assert!(find(&link, root.path()).is_err());
        // Next to BDSM.exe, without a known program.
        let near = root.path().join("unreal").join(PROJECT);
        std::fs::create_dir_all(near.parent().unwrap()).unwrap();
        std::fs::write(&near, "{}").unwrap();
        let explorer = OsString::from("explorer.exe");
        assert_eq!(find(&link, root.path()).unwrap(), (explorer, near.clone()));
        // Where the plugin says, but nothing else than this project.
        let program = root.path().join("UnrealEditor.exe");
        let project = link.join(PROJECT);
        let other = link.join("other.uproject");
        for file in [&program, &project, &other] {
            std::fs::write(file, "").unwrap();
        }
        let write = |project: &Path| {
            let text = format!("{}\n{}\n", program.display(), project.display());
            std::fs::write(link.join("places.txt"), text).unwrap();
            find(&link, root.path()).unwrap()
        };
        assert_eq!(write(&project), (program.clone().into(), project));
        assert_eq!(write(&other), (program.clone().into(), near));
    }

    #[test]
    fn devkit_toml_tells_the_kind() {
        let folder = tempfile::tempdir().unwrap();
        assert!(!is_project(folder.path()).unwrap());
        for (text, expected) in [
            ("kind = \"unreal\"\nlevel = \"/Game/A\"", Some(true)),
            ("kind = \"other\"", Some(false)),
            ("kind =", None),
        ] {
            std::fs::write(folder.path().join("devkit.toml"), text).unwrap();
            assert_eq!(is_project(folder.path()).ok(), expected);
        }
    }
}

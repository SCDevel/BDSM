//! Opens projects in Unreal. A project for Unreal has its own `.uproject` file, with the plugin
//! of BDSM `DevKit` next to it, which holds the file `Saved/running` open while Unreal runs.
//!
//! Under Proton, `run-proton.sh` does the same, because only it can start Linux programs.

use std::collections::BTreeMap;
use std::fs::OpenOptions;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::sync::Mutex;

use anyhow::{Context as _, Result, ensure};

use crate::editors;
use crate::mods::ModId;

/// The plugins of an Unreal project.
const PLUGINS: &str = "Plugins";
/// What the plugins of the mod with the templates are in.
const SHIPPED: &str = "plugins";

/// Programs that were started here. The plugin needs a while until it holds the file.
static STARTED: Mutex<BTreeMap<PathBuf, Child>> = Mutex::new(BTreeMap::new());

/// Returns the project's file for Unreal. Lua projects have none.
#[must_use]
pub fn project_file(folder: &Path) -> Option<PathBuf> {
    let mut found: Vec<_> = std::fs::read_dir(folder)
        .ok()?
        .filter_map(|entry| Some(entry.ok()?.path()))
        .filter(|path| path.extension().is_some_and(|ending| ending == "uproject"))
        .collect();
    found.sort();
    found.into_iter().next()
}

/// Returns a name for the file that Unreal can also use in code.
#[must_use]
pub fn file_name(id: &ModId) -> String {
    let name = id.as_str().replace('-', "_");
    if name.starts_with(|first: char| first.is_ascii_alphabetic()) {
        name
    } else {
        format!("map_{}", name.trim_start_matches('_'))
    }
}

/// Opens a project in Unreal. `exchange` is the folder that `run-proton.sh` watches.
///
/// # Errors
///
/// Returns an error if it is open already, or Unreal can't be started.
pub fn open(folder: &Path, id: &ModId, exchange: &Path) -> Result<()> {
    if editors::script_answers()? {
        return editors::ask_script(&format!("unreal {id}"), exchange);
    }
    let file = project_file(folder).context("this project is not for Unreal")?;
    let mut started = STARTED
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let starts = started
        .get_mut(&file)
        .is_some_and(|child| matches!(child.try_wait(), Ok(None)));
    ensure!(
        !starts && !is_open(folder),
        "{id} is open in Unreal already"
    );
    // Windows Explorer opens it with the version of Unreal that it belongs to.
    let child = Command::new("explorer.exe").arg(&file).spawn();
    started.insert(file, child.context("could not start Unreal")?);
    Ok(())
}

/// Whether Unreal has the project open.
#[must_use]
pub fn is_open(folder: &Path) -> bool {
    match OpenOptions::new()
        .write(true)
        .open(folder.join("Saved").join("running"))
    {
        Ok(_) => false,
        Err(error) => error.kind() != ErrorKind::NotFound,
    }
}

/// Puts the plugins of the mod `source` into the project, if it has none or others.
/// A project has its own copy, so that its folder has everything it needs.
///
/// # Errors
///
/// Returns an error if a file can't be read or written.
pub fn update_plugins(source: &Path, project: &Path) -> Result<()> {
    let Ok(plugins) = std::fs::read_dir(source.join(SHIPPED)) else {
        return Ok(());
    };
    for plugin in plugins {
        let from = plugin?.path();
        let to = project
            .join(PLUGINS)
            .join(from.file_name().unwrap_or_default());
        if !from.is_dir() || files(&from)? == files(&to)? {
            continue;
        }
        let new = to.with_extension("new");
        let _ = std::fs::remove_dir_all(&new);
        for (name, content) in files(&from)? {
            let target = new.join(name);
            std::fs::create_dir_all(target.parent().unwrap_or(&new))?;
            std::fs::write(target, content)?;
        }
        if to.exists() {
            std::fs::remove_dir_all(&to)?;
        }
        std::fs::rename(new, to).context("could not update the plugin of the project")?;
    }
    Ok(())
}

/// The files of a plugin with their content, without what Unreal makes while it compiles.
fn files(folder: &Path) -> Result<BTreeMap<PathBuf, Vec<u8>>> {
    fn add(folder: &Path, name: &Path, all: &mut BTreeMap<PathBuf, Vec<u8>>) -> Result<()> {
        for entry in std::fs::read_dir(folder.join(name))? {
            let name = name.join(entry?.file_name());
            let path = folder.join(&name);
            let is = |ending| name.extension().is_some_and(|other| other == ending);
            if path.is_dir() {
                if !name.ends_with("Intermediate") {
                    add(folder, &name, all)?;
                }
            } else if !is("debug") && !is("sym") && !is("pdb") {
                all.insert(name, std::fs::read(path)?);
            }
        }
        Ok(())
    }
    let mut all = BTreeMap::new();
    if folder.is_dir() {
        add(folder, Path::new(""), &mut all)?;
    }
    Ok(all)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn files_get_names_that_unreal_can_compile() {
        for (id, expected) in [
            ("bunker", "bunker"),
            ("my-map-2", "my_map_2"),
            ("9-lives", "map_9_lives"),
            ("_x", "map_x"),
        ] {
            assert_eq!(file_name(&id.parse().unwrap()), expected);
        }
    }

    #[test]
    fn projects_get_the_plugin_and_its_updates() {
        let root = tempfile::tempdir().unwrap();
        let (source, project) = (root.path().join("mod"), root.path().join("project"));
        update_plugins(&source, &project).unwrap();
        assert!(!project.exists());
        let write = |name: &str, text: &str| {
            let path = source.join("plugins/Kit").join(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, text).unwrap();
        };
        write("Kit.uplugin", "1");
        write("Binaries/Linux/kit.so", "code");
        write("Binaries/Linux/kit.debug", "large");
        write("Intermediate/Build/x", "large");
        write("Source/old.cpp", "old");
        update_plugins(&source, &project).unwrap();
        let kit = project.join("Plugins/Kit");
        assert_eq!(files(&kit).unwrap().len(), 3);
        assert!(!kit.join("Intermediate").exists());
        assert!(!kit.join("Binaries/Linux/kit.debug").exists());

        std::fs::remove_file(source.join("plugins/Kit/Source/old.cpp")).unwrap();
        write("Kit.uplugin", "2");
        update_plugins(&source, &project).unwrap();
        assert_eq!(files(&kit).unwrap().len(), 2);
        assert_eq!(std::fs::read(kit.join("Kit.uplugin")).unwrap(), b"2");
        assert_eq!(
            std::fs::read_dir(project.join("Plugins")).unwrap().count(),
            1
        );
    }

    #[test]
    fn only_projects_for_unreal_have_its_file() {
        let folder = tempfile::tempdir().unwrap();
        assert!(project_file(folder.path()).is_none() && !is_open(folder.path()));
        std::fs::write(folder.path().join("a.uproject"), "").unwrap();
        assert!(project_file(folder.path()).unwrap().ends_with("a.uproject"));
    }
}

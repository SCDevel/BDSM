//! Projects: what authors work on, in the folder `projects`. A mod is made of them, for the
//! author's own mods folder or as a ZIP file for others.
//!
//! This is only what BDSM `DevKit` can't do in the game. The templates are in that mod.

use std::io::ErrorKind;
use std::path::{Path, PathBuf};

use anyhow::{Context as _, Result, ensure};
use serde::{Deserialize, Serialize};
use toml_edit::{Array, DocumentMut, Value};

use crate::config::{ModSettings, set};
use crate::modpacks;
use crate::mods::{self, InstalledMod, MANIFEST, Manifest, ModId, ModVersion, Mode, Side};
use crate::share::{self, Folders, OldCopy};
use crate::unreal;

/// The longest name of a mod that can be given here.
const MAX_NAME: usize = 60;
/// Larger files are refused by some services that people share mods with.
const LARGE: u64 = 10_000_000;

/// The ID that templates have, until a project is made of them.
const PLACEHOLDER: &str = "project-id";
/// In their scripts: the name.
const NAME_PLACEHOLDER: &str = "project-name";
/// The folder with templates, inside the mod that has them.
const TEMPLATES: &str = "templates";
/// In a project: the hash of the mod that was made of it last.
const INSTALLED: &str = ".installed";
/// In a project: Unreal asks to install it. If that failed, the file says why.
const REQUESTED: &str = ".install";
/// What the file begins with then.
const FAILED: &str = "failed: ";

/// Changes to a manifest. What is left out stays as it is.
#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Details {
    /// Name shown to players.
    pub name: Option<String>,
    /// Version of the mod.
    pub version: Option<ModVersion>,
    /// Who needs the mod.
    pub side: Option<Side>,
    /// Modes in which everyone needs it. Empty for all of them.
    pub modes: Option<Vec<Mode>>,
    /// Mods that it can't run without.
    pub needs: Option<Vec<ModId>>,
    /// Whether it can be started while the game runs.
    pub live_start: Option<bool>,
}

/// A project as the page shows it.
#[derive(Debug, Serialize)]
pub struct Project {
    id: ModId,
    name: String,
    version: String,
    required: bool,
    modes: Vec<&'static str>,
    needs: Vec<ModId>,
    live_start: bool,
    /// The version in the mods folder, from the next start.
    installed: Option<String>,
    /// Whether it is made in Unreal.
    unreal: bool,
    /// Whether its map was exported from Unreal.
    exported: bool,
    /// Whether that one is the same as the project now.
    current: bool,
    /// Whether it is started then.
    enabled: bool,
    /// Why BDSM couldn't use it as a mod.
    problem: Option<String>,
}

/// The folders that this works with.
#[derive(Debug, Clone)]
pub struct Places {
    /// The projects.
    pub projects: PathBuf,
    /// The mods that come with BDSM, as they were made.
    pub originals: PathBuf,
    /// Where ZIP files go.
    pub packages: PathBuf,
    /// The installed mods, and those that wait for the next start.
    pub installed: Folders,
}

impl Places {
    /// Returns the folder of a project.
    ///
    /// # Errors
    ///
    /// Returns an error if there is no such project.
    pub fn folder(&self, id: &ModId) -> Result<PathBuf> {
        let folder = self.projects.join(id.as_str());
        ensure!(folder.is_dir(), "there is no project `{id}`");
        Ok(folder)
    }

    /// The mod with this ID that runs from the next start.
    fn mod_of(&self, id: &ModId) -> Option<InstalledMod> {
        share::load_pending(id, &self.installed)
            .ok()
            .or_else(|| mods::load_one(&self.installed.mods.join(id.as_str())).ok())
    }
}

/// Lists all projects as they are now. `is_enabled` tells what the player chose for the mods.
///
/// # Errors
///
/// Returns an error if the folder can't be read.
pub fn list(places: &Places, is_enabled: impl Fn(&ModId) -> bool) -> Result<Vec<Project>> {
    let mut projects = Vec::new();
    let entries = match std::fs::read_dir(&places.projects) {
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(projects),
        entries => entries.context("could not read the projects folder")?,
    };
    for entry in entries {
        let folder = entry?.path();
        let id = folder
            .file_name()
            .and_then(|name| name.to_str()?.parse().ok());
        let Some(id) = id.filter(|_| folder.is_dir()) else {
            continue;
        };
        projects.push(describe(id, &folder, places, &is_enabled));
    }
    projects.sort_by_key(|project| project.name.to_lowercase());
    Ok(projects)
}

fn describe(
    id: ModId,
    folder: &Path,
    places: &Places,
    is_enabled: impl Fn(&ModId) -> bool,
) -> Project {
    let (manifest, hash, problem) = match mods::load_one(folder) {
        Ok(item) => (Some(item.manifest), Some(item.hash), None),
        Err(error) => (
            read_manifest(folder).ok(),
            None,
            Some(format!("{:#}", anyhow::Error::new(error))),
        ),
    };
    let installed = places.mod_of(&id);
    let about = manifest.as_ref();
    Project {
        name: about.map_or_else(|| id.to_string(), |about| about.name.clone()),
        version: about.map_or_else(String::new, |about| about.version.as_str().to_owned()),
        required: about.is_some_and(|about| about.side == Side::Required),
        modes: about.map_or_else(Vec::new, |about| {
            about.modes.iter().map(|mode| mode.as_str()).collect()
        }),
        needs: about.map_or_else(Vec::new, |about| about.needs.clone()),
        live_start: about.is_some_and(|about| about.live_start),
        current: installed.is_some() && installed.as_ref().map(|item| &item.hash) == hash.as_ref(),
        installed: installed.map(|item| item.manifest.version.as_str().to_owned()),
        enabled: is_enabled(&id),
        unreal: unreal::project_file(folder).is_some(),
        exported: folder.join("map/map.json").is_file(),
        problem,
        id,
    }
}

/// Whether the player's settings say that a mod is on.
#[must_use]
pub fn is_enabled(settings: Option<&ModSettings>) -> bool {
    settings.and_then(|chosen| chosen.enabled) == Some(true)
}

fn read_manifest(folder: &Path) -> Result<Manifest> {
    let text = std::fs::read_to_string(folder.join(MANIFEST))?;
    Ok(toml::from_str(&text)?)
}

fn check_name(name: &str) -> Result<&str> {
    let name = name.trim();
    ensure!(!name.is_empty(), "the mod needs a name");
    ensure!(
        name.chars().count() <= MAX_NAME && !name.chars().any(char::is_control),
        "a name can have up to {MAX_NAME} characters, on one line"
    );
    Ok(name)
}

/// Makes a new project of a template, which is a folder in the mod `from`.
///
/// # Errors
///
/// Returns an error if the ID is taken, the name can't be used, or a file can't be written.
/// Nothing is left behind then.
pub fn create(
    places: &Places,
    id: &ModId,
    name: &str,
    from: &ModId,
    template: &ModId,
) -> Result<()> {
    let name = check_name(name)?;
    let folder = places.projects.join(id.as_str());
    let mods = &places.installed.mods;
    ensure!(
        !share::is_reserved(id, &places.installed.reserved)?
            && !mods::BUILT_IN.contains(&id.as_str())
            && !places.originals.join(id.as_str()).exists(),
        "the ID `{id}` is used by BDSM"
    );
    ensure!(!folder.exists(), "there is already a project `{id}`");
    ensure!(
        !mods.join(id.as_str()).exists()
            && !mods.join(modpacks::file_name(id)).exists()
            && places.mod_of(id).is_none(),
        "there is already a mod with the ID `{id}`"
    );
    // Windows can't have a folder with such a name.
    ensure!(
        !share::is_device(id.as_str()),
        "the ID `{id}` can't be used"
    );

    let source = mods
        .join(from.as_str())
        .join(TEMPLATES)
        .join(template.as_str());
    ensure!(source.is_dir(), "there is no template `{template}`");
    let details = Details {
        name: Some(name.to_owned()),
        ..Details::default()
    };
    // Not a valid ID, so nothing takes a half-made one for a project.
    let unfinished = places.projects.join(format!(".new-{id}"));
    let made = copy_template(&source, &unfinished, id, name)
        .and_then(|()| match unreal::project_file(&unfinished) {
            Some(_) => unreal::update_plugins(&mods.join(from.as_str()), &unfinished),
            None => Ok(()),
        })
        .and_then(|()| edit(&unfinished, &details))
        .and_then(|()| Ok(std::fs::rename(&unfinished, &folder)?));
    if made.is_err() {
        let _ = std::fs::remove_dir_all(&unfinished);
    }
    made.context("could not make the project")
}

/// Copies a folder, and puts the ID and the name into its texts.
fn copy_template(source: &Path, target: &Path, id: &ModId, name: &str) -> Result<()> {
    std::fs::create_dir_all(target)?;
    for entry in std::fs::read_dir(source)? {
        let from = entry?.path();
        let ends = |ending| from.extension().is_some_and(|other| other == ending);
        let to = if ends("uproject") {
            target.join(format!("{}.uproject", unreal::file_name(id)))
        } else {
            target.join(from.file_name().unwrap_or_default())
        };
        if from.is_dir() {
            copy_template(&from, &to, id, name)?;
        } else if ends("lua") || ends("toml") {
            let text = std::fs::read_to_string(&from)?;
            // The name is inside of "..." there.
            let safe = name.replace('\\', "\\\\").replace('"', "\\\"");
            let text = text.replace(PLACEHOLDER, id.as_str());
            std::fs::write(to, text.replace(NAME_PLACEHOLDER, &safe))?;
        } else {
            std::fs::copy(from, to)?;
        }
    }
    Ok(())
}

/// Puts the project into the mods folder, for the next start. A mod that was not made of the
/// project is kept as a backup.
///
/// # Errors
///
/// Returns an error if the project can't be used as a mod, or a file can't be written.
pub fn install(folder: &Path, places: &Places) -> Result<InstalledMod> {
    let result = install_copy(folder, places);
    // Unreal waits for this answer. Without one, it only says so.
    let request = folder.join(REQUESTED);
    if request.exists() {
        let _ = match &result {
            Ok(_) => std::fs::remove_file(request),
            Err(error) => std::fs::write(request, format!("{FAILED}{error:#}")),
        };
    }
    result
}

/// Installs the projects for which Unreal asked while the game was closed. `on_new` is called
/// before a mod is installed that there was none of.
///
/// # Errors
///
/// Returns an error if the projects can't be listed.
pub fn install_requested(
    places: &Places,
    on_new: impl Fn(&ModId) -> Result<()>,
) -> Result<Vec<(ModId, Result<InstalledMod>)>> {
    let mut results = Vec::new();
    let entries = match std::fs::read_dir(&places.projects) {
        Ok(entries) => entries,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(results),
        Err(error) => return Err(error).context("could not list the projects"),
    };
    for entry in entries {
        let folder = entry?.path();
        let asked = std::fs::read_to_string(folder.join(REQUESTED));
        if !asked.is_ok_and(|text| !text.starts_with(FAILED)) {
            continue;
        }
        let name = folder.file_name().unwrap_or_default().to_string_lossy();
        let Ok(id) = name.parse::<ModId>() else {
            continue;
        };
        let result = if places.mod_of(&id).is_none() {
            on_new(&id)
        } else {
            Ok(())
        }
        .and_then(|()| install(&folder, places));
        results.push((id, result));
    }
    Ok(results)
}

fn install_copy(folder: &Path, places: &Places) -> Result<InstalledMod> {
    let id = mods::load_one(folder)?.manifest.id;
    let mark = folder.join(INSTALLED);
    let made = std::fs::read_to_string(&mark).unwrap_or_default();
    let is_own = match mods::load_one(&places.installed.mods.join(id.as_str())) {
        Ok(current) => current.hash == made.trim(),
        // There is none, or one that was damaged.
        Err(_) => !places.installed.mods.join(id.as_str()).exists(),
    };
    let old = if is_own {
        OldCopy::Delete
    } else {
        OldCopy::Keep
    };
    let item = share::install_copy(folder, old, &places.installed)?;
    std::fs::write(&mark, &item.hash).context("could not save which mod was made")?;
    Ok(item)
}

/// Changes details in the manifest of a project. Everything else in the file stays as it is.
///
/// # Errors
///
/// Returns an error if BDSM couldn't use the result. The file is unchanged then.
pub fn edit(folder: &Path, details: &Details) -> Result<()> {
    let path = folder.join(MANIFEST);
    let text = std::fs::read_to_string(&path).context("could not read mod.toml")?;
    let text = change(&text, details)?;
    let new = folder.join("mod.toml.new");
    std::fs::write(&new, text)
        .and_then(|()| std::fs::rename(&new, &path))
        .context("could not save mod.toml")
}

fn change(text: &str, details: &Details) -> Result<String> {
    let mut document: DocumentMut = text.parse().context("mod.toml has a mistake")?;
    let root = document.as_table_mut();
    let list = |items: Vec<&str>| Value::Array(items.into_iter().collect::<Array>());
    if let Some(name) = &details.name {
        set(root, "name", check_name(name)?);
    }
    if let Some(version) = &details.version {
        set(root, "version", version.as_str());
    }
    if let Some(side) = details.side {
        set(root, "side", side.as_str());
    }
    if let Some(live_start) = details.live_start
        && (live_start || root.contains_key("live_start"))
    {
        // Older versions of BDSM refuse the key, so it isn't added without need.
        if live_start {
            set(root, "live_start", true);
        } else {
            root.remove("live_start");
        }
    }
    let modes = details
        .modes
        .as_ref()
        .map(|modes| modes.iter().map(|mode| mode.as_str()).collect::<Vec<_>>());
    let needs = details
        .needs
        .as_ref()
        .map(|needs| needs.iter().map(ModId::as_str).collect::<Vec<_>>());
    for (key, items) in [("modes", modes), ("needs", needs)] {
        match items {
            Some(items) if items.is_empty() => {
                root.remove(key);
            }
            Some(items) => set(root, key, list(items)),
            None => {}
        }
    }
    let text = document.to_string();
    let manifest: Manifest = toml::from_str(&text).context("mod.toml has a mistake")?;
    ensure!(
        !manifest.needs.contains(&manifest.id),
        "a mod can't need itself"
    );
    Ok(text)
}

/// Writes a ZIP file with the mod, to unpack into `mods`. Returns a text about it.
///
/// # Errors
///
/// Returns an error if the mod can't be used or the file can't be written.
pub fn package(folder: &Path, places: &Places) -> Result<String> {
    let manifest = mods::load_one(folder)?.manifest;
    let id = &manifest.id;
    let files: Vec<_> = mods::files_of(folder, &manifest)?
        .into_iter()
        .map(|(name, path)| (format!("{id}/{name}"), path))
        .collect();
    share::check_names(files.iter().map(|(name, _)| name.as_str()))?;
    std::fs::create_dir_all(&places.packages).context("could not create the packages folder")?;
    let name = format!("{id}-{}.zip", manifest.version.as_str());
    let target = places.packages.join(&name);
    let new = places.packages.join(format!("{name}.new"));
    modpacks::write_zip(&files, &new)?;
    std::fs::rename(&new, &target).context("could not save the ZIP file")?;
    let size = target.metadata()?.len();
    #[expect(clippy::cast_precision_loss, reason = "only shown to the player")]
    let megabytes = size as f64 / 1e6;
    let mut text = format!("Saved packages/{name} ({megabytes:.2} MB).");
    if size > LARGE {
        text.push_str(" Some services don't accept files above 10 MB.");
    }
    Ok(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn places() -> (tempfile::TempDir, Places) {
        let root = tempfile::tempdir().unwrap();
        let at = |name| root.path().join(name);
        let places = Places {
            projects: at("projects"),
            originals: at("originals"),
            packages: at("packages"),
            installed: Folders {
                mods: at("mods"),
                backups: at("backups"),
                incoming: at("incoming"),
                pending: at("pending"),
                reserved: at("ue4ss"),
            },
        };
        let template = at("mods").join("kit/templates/lua");
        std::fs::create_dir_all(template.join("Scripts/more")).unwrap();
        std::fs::create_dir_all(at("originals").join("zombies_extended")).unwrap();
        std::fs::create_dir_all(at("ue4ss").join("ConsoleEnablerMod")).unwrap();
        let files = [
            (
                MANIFEST,
                "# about\nid = \"project-id\" # the folder\nname = \"x\"\nversion = \"0.1.0\" # first\nside = \"client\"\n[options.a]\nname = \"A\"\ntype = \"toggle\"\ndefault = true\n",
            ),
            (
                "Scripts/main.lua",
                "print(\"project-id\", \"project-name\")\n",
            ),
            ("Scripts/more/data.bin", "project-id"),
        ];
        for (name, text) in files {
            std::fs::write(template.join(name), text).unwrap();
        }
        (root, places)
    }

    fn id(text: &str) -> ModId {
        text.parse().unwrap()
    }

    fn make(places: &Places, name: &str) -> Result<PathBuf> {
        create(places, &id(name), "Hud", &id("kit"), &id("lua"))?;
        places.folder(&id(name))
    }

    fn restart(places: &Places) {
        for (_, result) in share::put_in_place(&places.installed).unwrap() {
            result.unwrap();
        }
    }

    #[test]
    fn a_template_becomes_a_usable_project() {
        let (_root, places) = places();
        assert!(list(&places, |_| false).unwrap().is_empty());
        create(
            &places,
            &id("hud"),
            "  Say \"hi\" \\ ü ",
            &id("kit"),
            &id("lua"),
        )
        .unwrap();
        let folder = places.folder(&id("hud")).unwrap();
        let read = |name| std::fs::read_to_string(folder.join(name)).unwrap();
        assert_eq!(
            mods::load_one(&folder).unwrap().manifest.name,
            "Say \"hi\" \\ ü"
        );
        assert_eq!(
            read("Scripts/main.lua"),
            "print(\"hud\", \"Say \\\"hi\\\" \\\\ ü\")\n"
        );
        assert_eq!(read("Scripts/more/data.bin"), "project-id");
        let listed = list(&places, |_| true).unwrap();
        assert_eq!(listed.len(), 1);
        assert!(listed[0].problem.is_none() && listed[0].installed.is_none() && !listed[0].current);
        // It is no mod yet.
        assert!(!places.installed.mods.join("hud").exists());
        assert!(create(&places, &id("new"), "New", &id("kit"), &id("gone")).is_err());
    }

    #[test]
    fn taken_names_are_refused_and_leave_nothing() {
        let (_root, places) = places();
        std::fs::write(places.installed.mods.join("night.toml"), "").unwrap();
        make(&places, "taken").unwrap();
        for name in [
            "taken",
            "kit",
            "night",
            "online_play",
            "zombies_extended",
            "nul",
        ] {
            assert!(make(&places, name).is_err(), "{name}");
        }
        for name in ["", "  ", "a\nb", &"x".repeat(61)] {
            assert!(create(&places, &id("new"), name, &id("kit"), &id("lua")).is_err());
        }
        assert_eq!(std::fs::read_dir(&places.projects).unwrap().count(), 1);
    }

    #[test]
    fn a_project_is_installed_at_the_next_start() {
        let (_root, places) = places();
        let folder = make(&places, "hud").unwrap();
        std::fs::write(folder.join("notes.txt"), "mine").unwrap();
        let state = || {
            let listed = list(&places, |_| false).unwrap().remove(0);
            (listed.installed, listed.current)
        };
        install(&folder, &places).unwrap();
        let installed = places.installed.mods.join("hud");
        assert!(!installed.exists());
        assert_eq!(state(), (Some("0.1.0".to_owned()), true));
        restart(&places);
        assert!(installed.join("Scripts/more/data.bin").exists());
        assert!(!installed.join("notes.txt").exists() && !installed.join(INSTALLED).exists());

        // A new version takes its place, without a backup.
        let script = folder.join("Scripts/main.lua");
        std::fs::write(&script, "print(2)").unwrap();
        assert_eq!(state(), (Some("0.1.0".to_owned()), false));
        install(&folder, &places).unwrap();
        restart(&places);
        assert_eq!(
            std::fs::read_to_string(installed.join("Scripts/main.lua")).unwrap(),
            "print(2)"
        );
        assert!(share::list_backups(&places.installed.backups).is_empty());

        // Something that somebody changed there is not lost.
        std::fs::write(installed.join("Scripts/main.lua"), "print(3)").unwrap();
        install(&folder, &places).unwrap();
        restart(&places);
        assert_eq!(share::list_backups(&places.installed.backups).len(), 1);
    }

    #[test]
    fn what_unreal_asks_for_is_installed_once() {
        let (_root, places) = places();
        let new = std::cell::RefCell::new(Vec::new());
        let ask = || {
            install_requested(&places, |id| {
                new.borrow_mut().push(id.to_string());
                Ok(())
            })
            .unwrap()
        };
        assert!(ask().is_empty(), "there are no projects");
        let folder = make(&places, "hud").unwrap();
        make(&places, "other").unwrap();
        let request = folder.join(REQUESTED);
        std::fs::write(&request, "").unwrap();
        let results = ask();
        assert!(results.len() == 1 && results[0].1.is_ok() && !request.exists());
        assert!(ask().is_empty());
        restart(&places);
        assert!(places.installed.mods.join("hud").exists());
        assert!(!places.installed.mods.join("hud").join(REQUESTED).exists());

        // The next one is an update. A mistake is told, and not tried again and again.
        std::fs::write(&request, "").unwrap();
        std::fs::write(folder.join(MANIFEST), "id = 1").unwrap();
        assert!(ask()[0].1.is_err());
        let why = std::fs::read_to_string(&request).unwrap();
        assert!(why.starts_with(FAILED), "{why}");
        assert!(ask().is_empty());
        assert_eq!(*new.borrow(), ["hud"]);
    }

    #[test]
    fn edits_keep_comments_and_the_order() {
        let (_root, places) = places();
        let folder = make(&places, "hud").unwrap();
        let read = || std::fs::read_to_string(folder.join(MANIFEST)).unwrap();
        let before = read();
        edit(&folder, &Details::default()).unwrap();
        assert_eq!(read(), before);
        let details: Details = toml::from_str(
            "name = \"Better\"\nversion = \"2.0\"\nside = \"required\"\nmodes = [\"zb\", \"tdm\"]\nneeds = [\"lib\"]\nlive_start = true",
        )
        .unwrap();
        edit(&folder, &details).unwrap();
        let manifest = mods::load_one(&folder).unwrap().manifest;
        assert_eq!(manifest.name, "Better");
        assert_eq!(manifest.version.as_str(), "2.0");
        assert_eq!(manifest.side, Side::Required);
        assert_eq!(manifest.modes, [Mode::Zb, Mode::Tdm]);
        assert_eq!(manifest.needs, [id("lib")]);
        assert!(manifest.live_start);
        assert_eq!(manifest.options.len(), 1);
        assert_eq!(read().matches('#').count(), 3);
        // Back to how it was.
        let details: Details = toml::from_str(
            "name = \"Hud\"\nversion = \"0.1.0\"\nside = \"client\"\nmodes = []\nneeds = []\nlive_start = false",
        )
        .unwrap();
        edit(&folder, &details).unwrap();
        assert_eq!(read(), before);
    }

    #[test]
    fn a_bad_edit_changes_nothing() {
        let (_root, places) = places();
        let folder = make(&places, "hud").unwrap();
        let before = std::fs::read(folder.join(MANIFEST)).unwrap();
        for text in ["name = \" \"", "needs = [\"hud\"]"] {
            assert!(edit(&folder, &toml::from_str(text).unwrap()).is_err());
        }
        assert_eq!(std::fs::read(folder.join(MANIFEST)).unwrap(), before);
        for text in [
            "version = \"1 0\"",
            "side = \"both\"",
            "needs = [\"../x\"]",
            "id = \"other\"",
        ] {
            assert!(toml::from_str::<Details>(text).is_err(), "{text}");
        }
        assert!(places.folder(&id("kit")).is_err());
    }

    #[test]
    fn broken_projects_are_listed_with_their_problem() {
        let (_root, places) = places();
        std::fs::create_dir_all(places.projects.join("broken/Scripts")).unwrap();
        std::fs::create_dir_all(places.projects.join("Not an id")).unwrap();
        std::fs::write(places.projects.join("broken").join(MANIFEST), "sied = 1").unwrap();
        let listed = list(&places, |_| false).unwrap();
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0].name, "broken");
        assert!(listed[0].problem.as_ref().unwrap().contains("sied"));
    }

    #[test]
    fn unreal_projects_are_recognized_before_and_after_the_export() {
        let (_root, places) = places();
        let folder = make(&places, "bunker").unwrap();
        let state = || {
            let listed = list(&places, |_| false).unwrap().remove(0);
            (listed.unreal, listed.exported, listed.problem.is_some())
        };
        assert_eq!(state(), (false, false, false));
        std::fs::write(folder.join("bunker.uproject"), "{}").unwrap();
        assert_eq!(state(), (true, false, false));
        std::fs::create_dir_all(folder.join("map")).unwrap();
        std::fs::write(folder.join("map/map.json"), "{}").unwrap();
        assert_eq!(state(), (true, true, false));
    }

    #[test]
    fn a_template_for_unreal_becomes_a_complete_project() {
        let (_root, places) = places();
        let kit = places.installed.mods.join("kit");
        for (name, text) in [
            ("templates/lua/project-id.uproject", "{}"),
            ("templates/lua/Content/Map.umap", "level"),
            ("plugins/Kit/Kit.uplugin", "{}"),
        ] {
            let path = kit.join(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, text).unwrap();
        }
        let folder = make(&places, "my-bunker").unwrap();
        for name in [
            "my_bunker.uproject",
            "Content/Map.umap",
            "Plugins/Kit/Kit.uplugin",
        ] {
            assert!(folder.join(name).is_file(), "{name}");
        }
        assert!(!folder.join("project-id.uproject").exists());
    }

    #[test]
    fn packages_have_the_folder_and_only_what_belongs_to_the_mod() {
        let (_root, places) = places();
        let folder = make(&places, "hud").unwrap();
        std::fs::write(folder.join("notes.txt"), "mine").unwrap();
        for _ in 0..2 {
            let text = package(&folder, &places).unwrap();
            assert!(
                text.starts_with("Saved packages/hud-0.1.0.zip (0.00 MB)"),
                "{text}"
            );
        }
        let zip = std::fs::File::open(places.packages.join("hud-0.1.0.zip")).unwrap();
        let archive = zip::ZipArchive::new(zip).unwrap();
        let names: Vec<_> = archive.file_names().map(Result::unwrap).collect();
        assert_eq!(
            names,
            [
                "hud/mod.toml",
                "hud/Scripts/main.lua",
                "hud/Scripts/more/data.bin"
            ]
        );
        assert_eq!(std::fs::read_dir(&places.packages).unwrap().count(), 1);
    }
}

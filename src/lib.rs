//! BDSM (BoDycam Scripting & Multiplayer) starts Bodycam in an isolated modding
//! environment: no anti-cheat, no official servers, separate saves, and UE4SS
//! for mods. The game's own files are never changed.

pub mod assets;
pub mod bundle;
pub mod cli;
pub mod config;
pub mod crashes;
pub mod dialog;
pub mod editors;
pub mod fetch;
pub mod files;
pub mod folders;
pub mod game;
pub mod keys;
pub mod launch;
pub mod logs;
pub mod mod_updates;
pub mod modpacks;
pub mod mods;
pub mod options;
pub mod players;
pub mod ports;
pub mod presets;
pub mod profile;
pub mod projects;
pub mod renames;
pub mod requests;
pub mod session;
pub mod share;
pub mod unreal;
pub mod update;
pub mod web;

use std::cell::RefCell;
use std::collections::BTreeMap;
use std::ffi::OsString;
use std::fs::{File, TryLockError};
use std::path::{Path, PathBuf};
use std::process::{Child, ExitCode, ExitStatus};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

use anyhow::{Context as _, Result, anyhow, bail, ensure};
use bdsm_guard::policy::HostRule;
use semver::Version;

use crate::cli::Cli;
use crate::config::{Change, Config, HostPort};
use crate::fetch::Progress;
use crate::game::{APP_ID, Installation, KNOWN_BUILD, KNOWN_VERSION};
use crate::launch::LaunchPlan;
use crate::logs::Source;
use crate::mod_updates::{Package, Updatable};
use crate::modpacks::{Choice, Modpack};
use crate::mods::{InstalledMod, Manifest, ModId, ModVersion, Mods, Status};
use crate::options::OptionKind;
use crate::players::PlayerId;
use crate::ports::Outside;
use crate::presets::Preset;
use crate::profile::Prepared;
use crate::projects::Places;
use crate::requests::{Answer, Folder, Request, Requests, SteamId};
use crate::session::Extras;
use crate::share::{Backup, Contents, Folders, Offer, OldCopy, Replacement};
use crate::update::Channel;

/// Leaves out the game's two anti-cheat plugins. The game closes itself if they
/// are loaded without Easy Anti-Cheat running, and BDSM never starts that.
const NO_ANTI_CHEAT: &str = "-DisablePlugins=BodycamEac,BodycamEacEos";

/// Folder for the logs of the start before this one.
const PREVIOUS: &str = "previous";

/// Told to players with every log archive. Not a promise: IPv6 addresses stay, for example.
const REVIEW_NOTE: &str = "User names, Steam IDs and IPv4 addresses are removed where recognized. Other personal details may remain. Review the file before sharing it.";

/// How often BDSM looks for requests from the game's menu.
const MENU_INTERVAL: Duration = Duration::from_millis(200);

/// Files and folders next to `BDSM.exe`.
#[derive(Debug, Clone)]
struct Layout {
    root: PathBuf,
}

impl Layout {
    fn of_this_program() -> Result<Self> {
        let exe = std::env::current_exe().context("could not find BDSM's own folder")?;
        let root = exe.parent().context("BDSM has no parent folder")?;
        Ok(Self {
            root: root.to_owned(),
        })
    }

    /// The logs that players can add to a problem report.
    fn log_archive(&self) -> PathBuf {
        self.root.join("logs.zip")
    }

    fn config(&self) -> PathBuf {
        self.root.join("bdsm.toml")
    }

    fn mods(&self) -> PathBuf {
        self.root.join("mods")
    }

    /// Everything players normally don't need to open.
    fn data(&self) -> PathBuf {
        self.root.join("data")
    }

    fn profile(&self) -> PathBuf {
        self.data().join("profile")
    }

    /// Files rewritten at every start, and logs.
    fn run(&self) -> PathBuf {
        self.data().join("run")
    }

    /// Messages between the game's menu and BDSM.
    fn requests(&self) -> PathBuf {
        self.run().join("requests")
    }

    fn shader_cache(&self) -> PathBuf {
        self.data().join("shader-cache")
    }

    /// Logs of the start before this one.
    fn previous(&self) -> PathBuf {
        self.run().join(PREVIOUS)
    }

    fn ue4ss_log(&self) -> PathBuf {
        self.ue4ss().with_extension("log")
    }

    /// Where the game describes its crashes.
    fn crashes(&self) -> PathBuf {
        self.profile().join("Saved").join("Crashes")
    }

    /// There after a crash, until the next start.
    fn crash_marker(&self) -> PathBuf {
        self.run().join("crashed")
    }

    fn presets(&self) -> PathBuf {
        self.root.join("presets")
    }

    fn player_id(&self) -> PathBuf {
        self.data().join("player-id")
    }

    /// Created by a new version to show that it works.
    fn update_marker(&self) -> PathBuf {
        self.run().join("updated")
    }

    fn guard(&self) -> PathBuf {
        self.data().join(bdsm_guard::DLL_NAME)
    }

    fn bundled_mods(&self) -> PathBuf {
        self.data().join("ue4ss").join("Mods")
    }

    /// The mods that come with BDSM, as they were made.
    fn original_mods(&self) -> PathBuf {
        self.data().join(bundle::SHIPPED_MODS)
    }

    /// Requests for `run-proton.sh`.
    fn open_requests(&self) -> PathBuf {
        self.run().join("open")
    }

    fn places(&self) -> Places {
        Places {
            projects: self.root.join("projects"),
            originals: self.original_mods(),
            installed: self.share_folders(),
            packages: self.root.join("packages"),
        }
    }

    fn mods_backup(&self) -> PathBuf {
        self.root.join("mods-backup")
    }

    /// What the player chose for modpacks.
    fn modpack_choices(&self) -> PathBuf {
        self.data().join("modpacks.toml")
    }

    /// Packages for friends, by the ID of the mod.
    fn shared(&self) -> PathBuf {
        self.run().join("share")
    }

    /// Parts of a mod that arrives from a friend.
    fn download(&self) -> PathBuf {
        self.run().join("download")
    }

    /// Files that mods had downloaded, in one folder for each mod.
    fn assets(&self) -> PathBuf {
        self.data().join("assets")
    }

    /// The ZIP files that BDSM.exe downloaded for itself.
    fn downloaded_files(&self) -> PathBuf {
        self.data().join("downloads")
    }

    /// A download from a website, until it was checked.
    fn unchecked(&self) -> PathBuf {
        self.run().join("unchecked")
    }

    fn share_folders(&self) -> Folders {
        Folders {
            mods: self.mods(),
            backups: self.mods_backup(),
            incoming: self.data().join("incoming"),
            pending: self.data().join("pending"),
            reserved: self.bundled_mods(),
        }
    }

    fn ue4ss(&self) -> PathBuf {
        self.data().join("ue4ss").join("UE4SS.dll")
    }
}

/// Returns the path of BDSM's log file.
///
/// # Errors
///
/// Returns an error if the location of `BDSM.exe` is unknown.
pub fn log_path() -> std::io::Result<PathBuf> {
    let exe = std::env::current_exe()?;
    Ok(exe.with_file_name("data").join("run").join("bdsm.log"))
}

/// Keeps the log of the last start, because a new one follows. Without a log there
/// is nothing to do.
///
/// # Errors
///
/// Returns an error if the file can't be moved.
pub fn keep_previous(log: &Path) -> std::io::Result<()> {
    let (Some(folder), Some(name)) = (log.parent(), log.file_name()) else {
        return Ok(());
    };
    // All of them in the run folder; UE4SS writes its log somewhere else.
    let folder = if folder.ends_with("run") {
        folder.join(PREVIOUS)
    } else {
        folder.with_file_name("run").join(PREVIOUS)
    };
    std::fs::create_dir_all(&folder)?;
    match std::fs::rename(log, folder.join(name)) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

/// Saves the logs as `logs.zip` next to `BDSM.exe`, as the menu does, and returns what
/// to tell the player. Starts nothing and leaves the logs as they are.
///
/// # Errors
///
/// Returns an error if the location of `BDSM.exe` is unknown, a log can't be read or
/// the archive can't be written.
pub fn save_logs() -> Result<String> {
    let layout = Layout::of_this_program()?;
    collect_logs(&layout)?;
    let mut message = format!("Saved {}\n{REVIEW_NOTE}", layout.log_archive().display());
    // Every start writes one of them.
    let started = [layout.run(), layout.previous()]
        .iter()
        .any(|folder| folder.join("bdsm.log").is_file());
    if !started {
        message.push_str("\nNo BDSM log was found. Start BDSM once to create one.");
    }
    Ok(message)
}

/// Writes the files for publishing the modpack `mods/<id>.toml`, and returns what to tell
/// its author.
///
/// # Errors
///
/// Returns an error if the location of `BDSM.exe` is unknown, if the modpack or one of
/// its mods can't be used, or if a file can't be written.
pub fn make_modpack(id: &ModId) -> Result<String> {
    let layout = Layout::of_this_program()?;
    let own: Vec<_> = original_mods(&layout)
        .into_iter()
        .map(|item| item.manifest.id)
        .collect();
    let target = layout.root.join("modpacks").join(id.as_str());
    modpacks::make(&layout.mods(), id, &own, &target)
}

/// The mods that come with BDSM, as they were made.
fn original_mods(layout: &Layout) -> Vec<InstalledMod> {
    mods::load_all(&layout.original_mods(), &BTreeMap::new())
        .map(|mods| mods.installed)
        .unwrap_or_default()
}

/// Runs BDSM: checks everything, starts the game and waits until it closes. Does
/// it all again if the player chose to restart the game.
///
/// # Errors
///
/// Returns an error if the game, a mod or a setting has a problem, or if the
/// game could not be started with the network guard active.
pub fn run(cli: &Cli) -> Result<ExitCode> {
    let mut join = None;
    let mut safe = cli.safe;
    loop {
        match run_once(cli, safe, join.take())? {
            Outcome::Done(code) => return Ok(code),
            Outcome::Restart(next) => {
                tracing::info!("starting again");
                join = next.join;
                // Asked for once; the menu says that a restart brings the mods back.
                safe = false;
            }
        }
    }
}

/// What to do after the game closed.
enum Outcome {
    Done(ExitCode),
    Restart(Restart),
}

/// The player wants to start the game again.
#[derive(Debug, Clone)]
struct Restart {
    /// The Steam friend whose game to join then.
    join: Option<SteamId>,
}

fn run_once(cli: &Cli, no_mods: bool, join: Option<SteamId>) -> Result<Outcome> {
    let layout = Layout::of_this_program()?;
    ensure!(
        readable_by_lua(&layout.root),
        "mods can't open files in {}, because of special letters in its name. Move BDSM to another folder, for example C:\\Games\\BDSM",
        layout.root.display()
    );
    let mut config = Config::load(&layout.config())?;
    let lock = lock(&layout)?;
    // Before a new version tells the old one that it works.
    let bundle = files::get(&layout.downloaded_files(), &|size| {
        std::env::var_os(update::ENV_UPDATED).is_some()
            || dialog::ask(&format!(
                "BDSM has to download its files ({:.1} MB) from github.com once.\n\nDownload now?",
                size as f64 / 1_048_576.0
            ))
    })?;
    // The new version would not know whom to join, so that update waits.
    if join.is_none()
        && let Some(code) = update(&layout, &config, cli, &lock, no_mods)
    {
        return Ok(Outcome::Done(code));
    }

    let game = match cli.game_dir.as_ref().or(config.game_dir.as_ref()) {
        Some(folder) => Installation::open(folder)?,
        None => Installation::find(&game::steam_folders())?,
    };
    let build = game.build.as_deref().unwrap_or("unknown");
    tracing::info!(exe = %game.exe.display(), build, "found Bodycam");
    std::fs::create_dir_all(layout.mods()).context("could not create the mods folder")?;
    if install_requested(&layout) {
        config = Config::load(&layout.config())?;
    }
    put_mods_in_place(&layout)?;
    if bundle.is_some()
        && renames::apply(
            &layout.original_mods(),
            &layout.config(),
            &layout.share_folders(),
        )?
    {
        config = Config::load(&layout.config())?;
    }
    if let Some(id) = &cli.play {
        ensure!(
            layout.mods().join(id.as_str()).is_dir(),
            "the mod `{id}` is not installed"
        );
        // Not saved, so the player's own choice counts again at the next start.
        config.mods.entry(id.clone()).or_default().enabled = Some(true);
    }
    let mut built_in = Vec::new();
    let mut built_in_pack = None;
    if let Some(bundle) = &bundle {
        for (id, result) in bundle.ship_mods(&layout.data(), &layout.mods())? {
            tracing::info!(id, ?result, "mod that comes with BDSM");
            if result != bundle::Shipped::Deleted && mods::BUILT_IN.contains(&id.as_str()) {
                built_in.push((id.parse::<ModId>()?, result));
            }
            if id.strip_suffix(".toml") == Some(modpacks::BUILT_IN) {
                built_in_pack = Some(result);
            }
        }
    }
    for (id, _) in built_in
        .iter()
        // Another mod can have the same folder. It stays off, like all new ones.
        .filter(|(_, result)| *result != bundle::Shipped::Edited)
    {
        let settings = config.mods.entry(id.clone()).or_default();
        settings.enabled.get_or_insert(true);
    }
    let mut mods = mods::load_all(&layout.mods(), &config.mods)?;
    for item in &mut mods.installed {
        // One that the player changed counts as any other mod.
        item.built_in = built_in
            .iter()
            .any(|(id, result)| *id == item.manifest.id && *result != bundle::Shipped::Edited);
    }
    let choices = modpacks::load_choices(&layout.modpack_choices());
    modpacks::load_all(&layout.mods(), &choices, &mut mods)
        .context("could not read the modpacks")?;
    if let Some(result) = built_in_pack {
        mark_built_in(&mut mods.packs, result);
    }
    mods::check_assets(&mut mods, &layout.assets());
    log_mods(&mods);
    if let Some(bundle) = bundle {
        let written = bundle.unpack(&layout.data())?;
        if written > 0 {
            tracing::info!(files = written, "unpacked BDSM's files");
        }
        mods::check_names(&mods, &layout.bundled_mods())?;
    }
    for file in [layout.guard(), layout.ue4ss()] {
        ensure!(file.is_file(), "{} is missing", file.display());
    }
    let known = build == KNOWN_BUILD;
    if !known {
        tracing::warn!(
            build,
            tested = KNOWN_BUILD,
            "this game build was not tested"
        );
    }
    if cli.check {
        tracing::info!("everything looks fine");
        return Ok(Outcome::Done(ExitCode::SUCCESS));
    }
    if !known && !dialog::confirm(&wrong_build_message(build)) {
        tracing::info!("cancelled by the player");
        return Ok(Outcome::Done(ExitCode::SUCCESS));
    }

    let safe = no_mods || wants_no_mods(&layout, &mods);
    if safe {
        tracing::info!("starting only with BDSM's own parts");
    }

    let prepared = profile::prepare(&layout.profile(), game.normal_saved_dir().as_deref())?;
    match prepared {
        Prepared::Copied => tracing::info!("copied your saves and settings into BDSM's profile"),
        Prepared::Empty => tracing::info!("no normal saves found; starting with an empty profile"),
        Prepared::Existing => {}
    }
    std::fs::create_dir_all(layout.shader_cache())
        .context("could not create the shader cache folder")?;
    let extras = Extras {
        assets_dir: layout.assets(),
        mods_dir: layout.mods(),
        local_address: ports::local_address(),
        player: PlayerId::load(&layout.player_id())?,
        safe,
        // Whoever follows a friend, or starts without mods, wants something else.
        play: cli.play.clone().filter(|_| !safe && join.is_none()),
        join,
        presets: presets::load_all(&layout.presets()),
        originals: original_mods(&layout),
        backups: share::list_backups(&layout.mods_backup())
            .into_iter()
            .filter_map(|backup| {
                let item = share::load_backup(&layout.mods_backup(), &backup).ok()?;
                Some((backup, item))
            })
            .collect(),
    };
    let session = session::to_lua(build, &config, &mods, &extras, &layout.run());
    write_file(&layout.run().join("session.lua"), &session)?;
    write_file(
        &layout.mods().join("mods.txt"),
        &mods::ue4ss_mod_list(&mods.installed, safe),
    )?;

    let requests =
        Requests::open(layout.requests()).context("could not prepare the requests folder")?;

    for log in [layout.ue4ss_log(), layout.run().join("guard.log")] {
        if let Err(error) = keep_previous(&log) {
            tracing::warn!("could not keep {}: {error}", log.display());
        }
    }
    let crashes = crashes::list(&layout.crashes());

    let plan = plan(&layout, &game.exe, &config, &cli.game_args);
    let mut child = launch::start(&plan)?;
    tracing::info!("Bodycam is running with the network guard active");
    let running = Running {
        layout: &layout,
        game: &game.root,
        mods: &mods,
        port: config.host_port,
        restart: RefCell::new(None),
        downloads: Downloads::default(),
    };
    let status = serve(&mut child, &requests, &running).context("could not wait for the game")?;
    tracing::info!(%status, "Bodycam closed");
    // It would go on while the game starts again.
    running.downloads.progress.cancel();
    let restart = running.restart.take();
    // Closing the game can crash it too, but the player wanted it closed then.
    if restart.is_none() && !crashes::list(&layout.crashes()).is_subset(&crashes) {
        tracing::warn!("Bodycam crashed");
        write_file(&layout.crash_marker(), "")?;
    }
    drop(lock);
    Ok(if let Some(restart) = restart {
        Outcome::Restart(restart)
    } else if status.success() {
        Outcome::Done(ExitCode::SUCCESS)
    } else {
        Outcome::Done(ExitCode::FAILURE)
    })
}

/// The pack that comes with BDSM is on until the player decides otherwise.
fn mark_built_in(packs: &mut [Modpack], shipped: bundle::Shipped) {
    for pack in packs {
        if pack.manifest.id.as_str() == modpacks::BUILT_IN {
            pack.edited = shipped == bundle::Shipped::Edited;
            pack.built_in = !pack.edited;
            if pack.built_in {
                pack.choice.get_or_insert(Choice {
                    enabled: true,
                    resume: Vec::new(),
                });
            }
        }
    }
}

/// After a crash, asks once whether to start without mods.
fn wants_no_mods(layout: &Layout, mods: &Mods) -> bool {
    let crashed = std::fs::remove_file(layout.crash_marker()).is_ok();
    let running: Vec<_> = mods
        .installed
        .iter()
        .filter(|item| item.runs() && !item.starts(true))
        .map(|item| item.manifest.name.as_str())
        .collect();
    crashed
        && !running.is_empty()
        && dialog::ask(&format!(
            "Bodycam crashed in the last session. A mod may be the cause.\n\nStart without mods this time? These mods stay turned on for the next start: {}.",
            running.join(", ")
        ))
}

/// Offers a newer version of BDSM. Returns an exit code if that one ran instead.
///
/// Problems are only reported, because the installed version still works.
fn update(
    layout: &Layout,
    config: &Config,
    cli: &Cli,
    lock: &File,
    safe: bool,
) -> Option<ExitCode> {
    if !files::IS_RELEASE || cli.check {
        return None;
    }
    if std::env::var_os(update::ENV_UPDATED).is_some() {
        if let Err(error) = File::create(layout.update_marker()) {
            tracing::warn!(%error, "could not confirm the update");
        }
        tracing::info!(version = env!("CARGO_PKG_VERSION"), "updated");
        return None;
    }
    let exe = std::env::current_exe().ok()?;
    update::clean_up(&exe);
    if config.updates == Channel::Off {
        return None;
    }
    match install_update(layout, &exe, config.updates, lock, safe) {
        Ok(code) => code,
        Err(error) => {
            tracing::warn!("no update: {error:#}");
            None
        }
    }
}

fn install_update(
    layout: &Layout,
    exe: &Path,
    channel: Channel,
    lock: &File,
    safe: bool,
) -> Result<Option<ExitCode>> {
    let current = Version::parse(env!("CARGO_PKG_VERSION")).context("BDSM has no valid version")?;
    let Some(new) = update::find(&web::get, &current, channel)? else {
        tracing::info!(channel = channel.as_str(), "BDSM is up to date");
        return Ok(None);
    };
    let version = &new.version;
    if !dialog::ask(&format!(
        "BDSM {version} is available, for Bodycam 0.{}.{}. You have {current}.\n\nUpdate now?",
        version.major, version.minor
    )) {
        tracing::info!(%version, "the player skipped the update");
        return Ok(None);
    }
    tracing::info!(%version, "updating");
    let result = new.install(&web::get, exe).and_then(|installed| {
        // The new version locks the folder itself.
        if let Err(error) = lock.unlock() {
            tracing::warn!(%error, "could not unlock the folder");
        }
        let result = installed.run(
            arguments(std::env::args_os().skip(1), safe),
            &layout.update_marker(),
        );
        if result.is_err()
            && let Err(error) = lock.try_lock()
        {
            tracing::warn!(%error, "could not lock the folder again");
        }
        result
    });
    match result {
        Ok(status) if status.success() => Ok(Some(ExitCode::SUCCESS)),
        Ok(_) => Ok(Some(ExitCode::FAILURE)),
        Err(error) => {
            let error = anyhow!(error);
            dialog::error(&format!(
                "The update failed: {error:#}.\n\nBDSM {current} starts now."
            ));
            Err(error)
        }
    }
}

/// This program's arguments for a new version. `--safe` is left out if a restart already
/// brought the mods back. What follows `--` is for the game.
fn arguments(all: impl Iterator<Item = OsString>, safe: bool) -> Vec<OsString> {
    let mut for_game = false;
    all.filter(|argument| {
        for_game |= argument == "--";
        for_game || safe || argument != "--safe"
    })
    .collect()
}

fn log_mods(mods: &Mods) {
    for item in &mods.installed {
        let manifest = &item.manifest;
        tracing::info!(
            id = %manifest.id,
            version = manifest.version.as_str(),
            side = ?manifest.side,
            status = ?item.status,
            "found mod"
        );
        if let Some(needed) = item.newer_bdsm().filter(|_| item.status == Status::On) {
            tracing::warn!(id = %manifest.id, %needed, "not started, because it needs a newer BDSM");
        }
        if item.status == Status::On && !item.assets_ready {
            tracing::warn!(id = %manifest.id, "not started, because assets are missing");
        }
        if item.status == Status::On && !item.unmet.is_empty() {
            let missing: Vec<_> = item.unmet.iter().map(ModId::as_str).collect();
            tracing::warn!(id = %manifest.id, missing = missing.join(", "), "not started, because it needs other mods");
        }
    }
    for pack in &mods.packs {
        tracing::info!(
            id = %pack.manifest.id,
            version = pack.manifest.version.as_str(),
            on = pack.is_on(),
            mods = pack.manifest.needs.len(),
            "found modpack"
        );
    }
    for (file, problem) in &mods.broken_packs {
        tracing::warn!(file, problem, "this modpack can't be used");
    }
    for item in &mods.broken {
        let problem: &dyn std::error::Error = &item.problem;
        tracing::warn!(folder = item.folder, problem, "this mod can't be used");
    }
}

fn wrong_build_message(build: &str) -> String {
    format!(
        "BDSM {} was made for Bodycam {KNOWN_VERSION} (build {KNOWN_BUILD}), but you have build {build}.\n\nMods, hosting or joining may not work. Look for a newer BDSM.\n\nStart anyway?",
        env!("CARGO_PKG_VERSION")
    )
}

/// What the menu's requests work with while the game runs.
struct Running<'a> {
    layout: &'a Layout,
    /// The folder of the game.
    game: &'a Path,
    mods: &'a Mods,
    /// The port that this run hosts on, whatever was saved since.
    port: HostPort,
    /// Whether to start the game again after it closes.
    restart: RefCell<Option<Restart>>,
    downloads: Downloads,
}

/// Downloads from websites, shared with the threads that carry them out.
#[derive(Debug, Default)]
struct Downloads {
    progress: Arc<Progress>,
    /// Mods on websites that the menu was told about.
    packages: Arc<Mutex<Vec<Package>>>,
}

/// Answers the game's menu until the game closes.
fn serve(child: &mut Child, requests: &Requests, running: &Running) -> std::io::Result<ExitStatus> {
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok(status);
        }
        if let Err(error) = requests.answer(|request| carry_out(request, running)) {
            tracing::warn!(%error, "could not answer the menu");
        }
        std::thread::sleep(MENU_INTERVAL);
    }
}

/// Carries out a request and returns what to tell the player.
fn carry_out(request: Request, running: &Running) -> Result<Answer> {
    let config = &running.layout.config();
    let running_port = running.port;
    let find = |id| {
        running
            .mods
            .get(id)
            .with_context(|| format!("there is no mod `{id}`"))
    };
    let find_pack = |id| {
        let pack = running.mods.pack(id);
        pack.with_context(|| format!("there is no modpack `{id}`"))
    };
    let (change, message) = match request {
        Request::EnableMod { id, enabled } => {
            // Mods that wait for the next start count too.
            let name = match find(&id) {
                Ok(item) => item.manifest.name.clone(),
                Err(_) => newest_manifest(&id, running)?.name,
            };
            let state = if enabled { "on" } else { "off" };
            let message = format!("{name} is {state} from the next start");
            (Change::Enabled(id, enabled), message)
        }
        Request::EnableModpack {
            id,
            enabled,
            resume,
        } => {
            // One that was just brought back waits for the next start.
            let name = match find_pack(&id) {
                Ok(pack) => pack.manifest.name.clone(),
                Err(error) => {
                    share::pending_pack(&id, &running.layout.share_folders())
                        .ok_or(error)?
                        .name
                }
            };
            let state = if enabled { "on" } else { "off" };
            tracing::info!(%id, state, "changed a modpack");
            let message = format!("{name} is {state} from the next start");
            let choice = Choice { enabled, resume };
            modpacks::save_choice(&running.layout.modpack_choices(), id, choice)?;
            return Ok(Answer::Now(message));
        }
        Request::CheckLiveStart { id } => {
            let hash = find(&id)?.hash.clone();
            let folder = running.layout.mods().join(id.as_str());
            return Ok(Answer::Later(Box::new(move || {
                let item = mods::load_one(&folder)?;
                // Other players compare the hash from the start of the game with theirs.
                ensure!(
                    item.hash == hash,
                    "its files were changed since the game started"
                );
                ensure!(
                    item.live_start,
                    "it doesn't support starting while the game runs"
                );
                tracing::info!(%id, "the mod can start while the game runs");
                Ok(String::new())
            })));
        }
        Request::SetOption { id, key, value } => {
            check_option(find(&id)?, &key, &value)?;
            (Change::Option(id, key, value), "saved".to_owned())
        }
        Request::SetOptions { id, values } => {
            let item = find(&id)?;
            for (key, value) in &values {
                check_option(item, key, value)?;
            }
            (Change::Options(id, values), "saved".to_owned())
        }
        Request::SetHostPort { port } => (
            Change::HostPort(port),
            format!("UDP port {} is used from the next start.", port.get()),
        ),
        Request::SetUpdates { channel } => (Change::Updates(channel), "saved".to_owned()),
        Request::SetShareMods { enabled } => (Change::ShareMods(enabled), "saved".to_owned()),
        Request::PackMod { id } => {
            let item = find(&id)?;
            let (name, hash) = (item.manifest.name.clone(), item.hash.clone());
            let folder = running.layout.mods().join(id.as_str());
            let target = running.layout.shared().join(id.as_str());
            return Ok(Answer::Later(Box::new(move || {
                let contents = share::pack(&folder, &hash, &target)
                    .with_context(|| format!("could not share {name}"))?;
                Ok(contents.to_text())
            })));
        }
        Request::PrepareDownload => {
            empty_folder(&running.layout.download())?;
            return Ok(Answer::Now(String::new()));
        }
        Request::InstallMod {
            id,
            version,
            hash,
            size,
            unpacked,
            programs,
            keep,
        } => {
            let offer = Offer {
                id,
                version,
                hash,
                contents: Contents {
                    size,
                    unpacked,
                    programs,
                },
            };
            stay_off_if_new(&offer.id, running, config)?;
            let old = if keep { OldCopy::Keep } else { OldCopy::Delete };
            let (download, folders) = (running.layout.download(), running.layout.share_folders());
            return Ok(Answer::Later(Box::new(move || {
                let result = share::install(&download, &offer, old, &folders);
                if let Err(error) = empty_folder(&download) {
                    tracing::warn!("could not delete the download: {error:#}");
                }
                changed(
                    &offer.id,
                    "downloaded from a friend",
                    result.map(Replacement::from),
                )
            })));
        }
        Request::RestoreOriginal { id } => {
            let layout = running.layout;
            let result =
                share::restore_original(&layout.original_mods(), &id, &layout.share_folders());
            return changed(&id, "restoring the original", result).map(Answer::Now);
        }
        Request::RestoreBackup { id, number } => {
            let backup = Backup { id, number };
            let result = share::restore(&backup, &running.layout.share_folders());
            return changed(&backup.id, "restoring a backup", result).map(Answer::Now);
        }
        Request::SavePreset { id, name } => {
            let item = find(&id)?;
            ensure!(
                item.manifest.presets_enabled,
                "{} doesn't support presets",
                item.manifest.name
            );
            let preset = current_settings(item, &running.mods.packs, &Config::load(config)?, name);
            // The menu needs the name of the file to delete it again.
            return presets::save(&running.layout.presets(), &preset).map(Answer::Now);
        }
        Request::DeletePreset { file } => {
            presets::delete(&running.layout.presets(), &file)?;
            return Ok(Answer::Now("deleted".to_owned()));
        }
        Request::RenamePreset { file, name } => {
            presets::rename(&running.layout.presets(), &file, name)?;
            return Ok(Answer::Now("renamed".to_owned()));
        }
        Request::CheckAssets { id } => {
            let manifest = newest_manifest(&id, running)?;
            let folder = running.layout.assets().join(id.as_str());
            return Ok(Answer::Later(Box::new(move || {
                Ok(describe_assets(&folder, &manifest))
            })));
        }
        Request::DownloadAssets { id } => {
            let manifest = newest_manifest(&id, running)?;
            let folder = running.layout.assets().join(id.as_str());
            let part = running.layout.unchecked();
            let job = running.downloads.progress.begin()?;
            return Ok(Answer::Later(Box::new(move || {
                assets::download(&web::download, &folder, &part, &manifest, &job)?;
                Ok(manifest.name)
            })));
        }
        Request::CheckModUpdates => {
            // A mod that was never turned on doesn't get to contact its website.
            let items = updatable(running);
            let known = Arc::clone(&running.downloads.packages);
            return Ok(Answer::Later(Box::new(move || {
                Ok(find_mod_updates(&web::get, &items, &known))
            })));
        }
        Request::LookForModpack { id } => {
            let address = find_pack(&id)?.manifest.update.clone();
            let address = address.context("the modpack has no address for downloads")?;
            let known = Arc::clone(&running.downloads.packages);
            let mut installed: BTreeMap<_, _> = running
                .mods
                .installed
                .iter()
                .map(|item| (item.manifest.id.clone(), item.manifest.version.clone()))
                .collect();
            for pack in &running.mods.packs {
                installed.insert(pack.manifest.id.clone(), pack.manifest.version.clone());
            }
            return Ok(Answer::Later(Box::new(move || {
                let package = mod_updates::look(&web::get, &address, &id)?;
                let text = describe_package(&package, &installed);
                remember(&known, package);
                Ok(text)
            })));
        }
        Request::InstallMods { package, mods } => {
            let found = running
                .downloads
                .packages
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .iter()
                .find(|known| known.file.sha256 == package)
                .cloned()
                .context("this download is no longer offered; check again")?;
            let (zip, folders) = (running.layout.unchecked(), running.layout.share_folders());
            let job = running.downloads.progress.begin()?;
            for id in &mods {
                stay_off_if_new(id, running, config)?;
            }
            return Ok(Answer::Later(Box::new(move || {
                found.file.save(&web::download, &zip, &job)?;
                let result = share::install_package(&zip, &found, &mods, &folders);
                if let Err(error) = std::fs::remove_file(&zip) {
                    tracing::warn!("could not delete the download: {error}");
                }
                let lines = result?.into_iter().map(|item| {
                    let (id, hash) = (item.id.clone(), item.hash.clone());
                    let version = item.version.as_str().to_owned();
                    changed(&id, "downloaded from a website", Ok(item))
                        .map(|name| format!("{id}\t{version}\t{hash}\t{name}"))
                });
                Ok(lines.collect::<Result<Vec<_>>>()?.join("\n"))
            })));
        }
        Request::DownloadProgress => {
            let received = running.downloads.progress.received();
            return Ok(Answer::Quietly(received.to_string()));
        }
        Request::CancelDownload => {
            running.downloads.progress.cancel();
            return Ok(Answer::Now(String::new()));
        }
        Request::BlockPlayer { player, name } => {
            (Change::Block(player, name), "blocked a player".to_owned())
        }
        Request::UnblockPlayer { player } => {
            (Change::Unblock(player), "unblocked a player".to_owned())
        }
        Request::Restart { join } => {
            running.restart.replace(Some(Restart { join }));
            return Ok(Answer::Now("The game restarts.".to_owned()));
        }
        Request::CheckUpdate => {
            let channel = Config::load(config)?.updates;
            return Ok(Answer::Later(Box::new(move || newer_version(channel))));
        }
        Request::CheckPort => {
            let port = Config::load(config)?.host_port;
            return Ok(Answer::Later(Box::new(move || {
                check_port(port, running_port)
            })));
        }
        Request::OpenFolder { folder } => {
            let (path, name) = match folder {
                Folder::Game => (running.game, "Bodycam"),
                Folder::Bdsm => (running.layout.root.as_path(), "BDSM"),
            };
            folders::show(path).with_context(|| format!("could not open {}", path.display()))?;
            return Ok(Answer::Now(format!(
                "The {name} folder is open in another window."
            )));
        }
        Request::ListProjects => return list_projects(running.layout),
        Request::CreateProject {
            id,
            name,
            from,
            template,
        } => {
            projects::create(&running.layout.places(), &id, &name, &from, &template)?;
            return Ok(Answer::Now(format!("Created projects/{id}.")));
        }
        Request::EditProject { id, details } => {
            projects::edit(&running.layout.places().folder(&id)?, &details)?;
            return Ok(Answer::Now(format!("Saved projects/{id}/mod.toml.")));
        }
        Request::InstallProject { id } => {
            stay_off_if_new(&id, running, config)?;
            let places = running.layout.places();
            let folder = places.folder(&id)?;
            return Ok(Answer::Later(Box::new(move || {
                let item = projects::install(&folder, &places)?;
                Ok(installed_text(&item))
            })));
        }
        Request::PackageProject { id } => {
            let places = running.layout.places();
            let folder = places.folder(&id)?;
            return Ok(Answer::Later(Box::new(move || {
                projects::package(&folder, &places)
            })));
        }
        Request::OpenProject { id, code, from } => {
            let folder = running.layout.places().folder(&id)?;
            if !code && unreal::project_file(&folder).is_some() {
                let exchange = running.layout.open_requests();
                let source = from.map(|from| running.layout.mods().join(from.as_str()));
                return Ok(Answer::Later(Box::new(move || {
                    if let Some(source) = source.filter(|_| !unreal::is_open(&folder)) {
                        unreal::update_plugins(&source, &folder)?;
                    }
                    unreal::open(&folder, &id, &exchange)?;
                    Ok(format!(
                        "{id} opens in Unreal. Starting Unreal can take a few minutes."
                    ))
                })));
            }
            let editor = Config::load(config)?
                .editor
                .context("choose an editor first")?;
            let exchange = running.layout.open_requests();
            return Ok(Answer::Later(Box::new(move || {
                editors::open(editor, &folder, &id, &exchange)?;
                Ok(format!("{id} is open in {}.", editor.title()))
            })));
        }
        Request::ShowProject { id } => {
            let folder = running.layout.places().folder(&id)?;
            folders::show(&folder)
                .with_context(|| format!("could not open {}", folder.display()))?;
            return Ok(Answer::Now(format!(
                "The folder of {id} is open in another window."
            )));
        }
        Request::SetEditor { editor } => {
            let message = format!("Projects open in {}.", editor.title());
            (Change::Editor(editor), message)
        }
        Request::CollectLogs => {
            collect_logs(running.layout)?;
            let message = format!("Saved logs.zip in the BDSM folder. {REVIEW_NOTE}");
            return Ok(Answer::Now(message));
        }
    };
    config::save(config, &change)?;
    Ok(Answer::Now(message))
}

/// Version, hash, name and the mods that it needs, separated by tabs.
fn installed_text(item: &InstalledMod) -> String {
    let about = &item.manifest;
    let needs: Vec<_> = about.needs.iter().map(ModId::as_str).collect();
    format!(
        "{}\t{}\t{}\t{}",
        about.version.as_str(),
        item.hash,
        about.name,
        needs.join(" ")
    )
}

/// The projects and editors for the DEVKIT page, as JSON.
fn list_projects(layout: &Layout) -> Result<Answer> {
    let settings = Config::load(&layout.config())?;
    let projects = projects::list(&layout.places(), |id| {
        projects::is_enabled(settings.mods.get(id))
    })?;
    let editors: Vec<_> = editors::available()
        .into_iter()
        .map(|editor| serde_json::json!({ "id": editor.as_str(), "name": editor.title() }))
        .collect();
    let answer = serde_json::json!({
        "projects": projects,
        "editors": editors,
        "editor": settings.editor.map(editors::Editor::as_str),
    });
    Ok(Answer::Quietly(answer.to_string()))
}

/// Returns the manifest that the next start uses: that of a copy which waits for it, or
/// else the installed one.
fn newest_manifest(id: &ModId, running: &Running) -> Result<Manifest> {
    if let Ok(item) = share::load_pending(id, &running.layout.share_folders()) {
        return Ok(item.manifest);
    }
    let item = running.mods.get(id);
    Ok(item
        .with_context(|| format!("there is no mod `{id}`"))?
        .manifest
        .clone())
}

/// Lists the assets that have to be downloaded: size, whether there is a wrong file,
/// website and name, separated by tabs.
fn describe_assets(folder: &Path, manifest: &Manifest) -> String {
    let lines: Vec<_> = assets::problems(folder, manifest)
        .iter()
        .map(|problem| {
            format!(
                "{}\t{}\t{}\t{}",
                problem.remote.size,
                u8::from(problem.wrong),
                problem.remote.url.host(),
                problem.name
            )
        })
        .collect();
    lines.join("\n")
}

/// The player may have used a mod with this ID before and deleted it. A download must not
/// run because of that old choice.
fn stay_off_if_new(id: &ModId, running: &Running, config: &Path) -> Result<()> {
    let waits = share::load_pending(id, &running.layout.share_folders()).is_ok();
    if running.mods.get(id).is_none() && running.mods.pack(id).is_none() && !waits {
        config::save(config, &Change::Enabled(id.clone(), false))?;
    }
    Ok(())
}

/// Keeps a package that the menu is told about, because only those can be installed.
fn remember(known: &Mutex<Vec<Package>>, package: Package) {
    let mut known = known.lock().unwrap_or_else(PoisonError::into_inner);
    known.retain(|other| other.file.sha256 != package.file.sha256);
    known.push(package);
}

/// Hash, size, whether there are programs, website and changes, separated by tabs.
fn package_text(package: &Package) -> String {
    format!(
        "{}\t{}\t{}\t{}\t{}",
        package.file.sha256.as_str(),
        package.file.size,
        u8::from(package.programs),
        package.file.url.host(),
        package.changes
    )
}

/// The package, then each mod in it: ID, version, and the installed version or nothing.
fn describe_package(package: &Package, installed: &BTreeMap<ModId, ModVersion>) -> String {
    let mut lines = vec![package_text(package)];
    for (id, version) in &package.mods {
        let own = installed.get(id).map_or("", ModVersion::as_str);
        lines.push(format!("{id}\t{}\t{own}", version.as_str()));
    }
    lines.join("\n")
}

/// Lists what has a web address for updates. A pack also looks for its mods.
fn updatable(running: &Running) -> Vec<Updatable> {
    let choices = modpacks::load_choices(&running.layout.modpack_choices());
    let packs = running.mods.packs.iter();
    let packs = packs
        // One that was never turned on doesn't get to contact its website.
        .filter(|pack| choices.contains_key(&pack.manifest.id))
        .filter_map(|pack| {
            // The version that waits for the next start counts, as for mods.
            let waiting = share::pending_pack(&pack.manifest.id, &running.layout.share_folders());
            let manifest = waiting.unwrap_or_else(|| pack.manifest.clone());
            Some(Updatable {
                id: manifest.id,
                version: manifest.version,
                address: manifest.update?,
            })
        });
    let mods = running.mods.installed.iter();
    let mods = mods
        .filter(|item| item.status != Status::New)
        .filter(|item| !modpacks::updates(&running.mods.packs, &item.manifest.id))
        .filter_map(|item| {
            let manifest = newest_manifest(&item.manifest.id, running).ok()?;
            Some(Updatable {
                id: manifest.id,
                version: manifest.version,
                address: manifest.update?,
            })
        });
    packs.chain(mods).collect()
}

/// Looks for newer versions and remembers them. Lists for each: ID, version and package,
/// separated by tabs. For a mod whose website can't be used: `!`, ID and problem.
fn find_mod_updates(
    fetch: update::Fetch,
    items: &[Updatable],
    known: &Mutex<Vec<Package>>,
) -> String {
    let mut lines = Vec::new();
    for item in items {
        let id = &item.id;
        match mod_updates::find(fetch, item) {
            Ok(None) => {}
            Ok(Some(package)) => {
                let version = package.mods[id].as_str();
                lines.push(format!("{id}\t{version}\t{}", package_text(&package)));
                remember(known, package);
            }
            Err(error) => {
                let problem = format!("{error:#}").replace(char::is_control, " ");
                lines.push(format!("!\t{id}\t{problem}"));
            }
        }
    }
    lines.join("\n")
}

fn check_option(item: &InstalledMod, key: &str, value: &options::OptionValue) -> Result<()> {
    let id = &item.manifest.id;
    let option = item
        .manifest
        .options
        .get(key)
        .with_context(|| format!("mod `{id}` has no option `{key}`"))?;
    ensure!(option.accepts(value), "invalid value for {}", option.name);
    Ok(())
}

/// All settings of a mod as a preset, except keys.
fn current_settings(
    item: &InstalledMod,
    packs: &[Modpack],
    config: &Config,
    name: String,
) -> Preset {
    let manifest = &item.manifest;
    let from_packs = modpacks::settings_for(packs, item);
    let saved = config.mods.get(&manifest.id);
    let options = manifest
        .options
        .iter()
        .filter(|(_, option)| option.kind != OptionKind::Key)
        .map(|(key, option)| {
            let value = option.value(
                saved
                    .and_then(|mods| mods.options.get(key))
                    .or_else(|| from_packs.get(key)),
            );
            (key.clone(), value.clone())
        })
        .collect();
    Preset {
        id: manifest.id.clone(),
        name,
        options,
    }
}

/// Installs the projects for which Unreal asked while the game was closed. Returns whether there
/// were any.
fn install_requested(layout: &Layout) -> bool {
    let results = projects::install_requested(&layout.places(), |id| {
        // As all new mods; see stay_off_if_new.
        config::save(&layout.config(), &Change::Enabled(id.clone(), false))?;
        Ok(())
    });
    let results = results.unwrap_or_else(|error| {
        tracing::warn!("{error:#}");
        Vec::new()
    });
    for (id, result) in &results {
        match result {
            Ok(_) => tracing::info!(%id, "installed the project, as Unreal asked"),
            Err(error) => tracing::warn!(%id, "could not install the project: {error:#}"),
        }
    }
    !results.is_empty()
}

/// Finishes what the player chose for mods while the game was running, and removes
/// what is left of packages.
fn put_mods_in_place(layout: &Layout) -> Result<()> {
    let results = share::put_in_place(&layout.share_folders())
        .context("could not read the mods that wait for this start")?;
    for (id, result) in results {
        match result {
            Ok(()) => tracing::info!(%id, "replaced the mod"),
            Err(error) => {
                tracing::warn!(%id, "could not replace the mod: {error:#}");
                dialog::error(&format!(
                    "The mod `{id}` could not be replaced: {error:#}.\n\nBDSM starts with the files that are there, and tries again next time."
                ));
            }
        }
    }
    for folder in [layout.shared(), layout.download()] {
        empty_folder(&folder)?;
    }
    Ok(())
}

/// Creates the folder, without anything in it.
fn empty_folder(path: &Path) -> Result<()> {
    if path.exists() {
        std::fs::remove_dir_all(path)
            .with_context(|| format!("could not empty {}", path.display()))?;
    }
    std::fs::create_dir_all(path).with_context(|| format!("could not create {}", path.display()))
}

/// Logs that a mod's files are replaced at the next start. Returns the mod's name and,
/// after a tab, the mods that the new copy needs.
fn changed(id: &ModId, what: &str, result: Result<Replacement>) -> Result<String> {
    let item = result.with_context(|| format!("could not change the mod `{id}`"))?;
    tracing::info!(%id, version = item.version.as_str(), hash = item.hash, "{what}");
    let needs: Vec<_> = item.needs.iter().map(ModId::as_str).collect();
    Ok(format!("{}\t{}", item.name, needs.join(" ")))
}

/// Returns the number of a newer version, or nothing. The menu asks every minute,
/// so a problem is only logged when it's a new one.
fn newer_version(channel: Channel) -> Result<String> {
    static LAST_PROBLEM: Mutex<String> = Mutex::new(String::new());

    let current = Version::parse(env!("CARGO_PKG_VERSION")).context("BDSM has no valid version")?;
    let (found, problem) = match update::peek(&web::get, &current, channel) {
        Ok(found) => (found, String::new()),
        Err(error) => (None, format!("{:#}", anyhow::Error::new(error))),
    };
    let mut last = LAST_PROBLEM.lock().unwrap_or_else(PoisonError::into_inner);
    if *last != problem {
        if problem.is_empty() {
            tracing::info!("looking for updates works again");
        } else {
            tracing::warn!("could not look for updates: {problem}");
        }
        *last = problem;
    }
    Ok(found.map_or_else(String::new, |version| version.to_string()))
}

/// Saves the logs of this and the last start, a description of the last crashes, and
/// the settings as `logs.zip`. Crash dumps are left out, because they hold parts of
/// the game's memory.
fn collect_logs(layout: &Layout) -> Result<()> {
    let (run, old) = (layout.run(), layout.previous());
    // Not saved as a file, because the menu and the command line can collect at once.
    let crashes = crashes::describe(&layout.crashes());
    logs::collect(
        &[
            ("bdsm.log", Source::File(&run.join("bdsm.log"))),
            ("guard.log", Source::File(&run.join("guard.log"))),
            ("UE4SS.log", Source::File(&layout.ue4ss_log())),
            ("crashes.txt", Source::Text(&crashes)),
            ("previous/bdsm.log", Source::File(&old.join("bdsm.log"))),
            ("previous/guard.log", Source::File(&old.join("guard.log"))),
            ("previous/UE4SS.log", Source::File(&old.join("UE4SS.log"))),
            ("bdsm.toml", Source::File(&layout.config())),
        ],
        &layout.log_archive(),
    )
}

/// Checks the port for hosting and describes the result.
fn check_port(port: HostPort, running_port: HostPort) -> Result<String> {
    let current = port == running_port;
    let port = port.get();
    let outside = ports::check(port, ports::SERVERS).map_err(|error| match error.kind() {
        std::io::ErrorKind::AddrInUse => {
            anyhow!("Port {port} is in use. If you are hosting, run \"bdsm leave\" first.")
        }
        _ => anyhow!(error).context("could not check the port"),
    })?;
    Ok(match outside {
        Outside::Reachable(ip) if current => {
            format!("Port {port} is open. Players can join with: bdsm join {ip}:{port}")
        }
        Outside::Reachable(_) => format!(
            "Port {port} is open. It is used from the next start. The current port is {}.",
            running_port.get()
        ),
        Outside::NotReached(ip) => format!(
            "Port {port} is not reachable at your public address {ip}. Forward UDP port {port} in your router and allow it in your firewall. The test is not always accurate."
        ),
        Outside::NoServer => "The port could not be checked: no test server responded.".to_owned(),
    })
}

/// Returns whether Lua mods can open files under `path`.
///
/// Lua only handles letters that belong to the computer's language setting.
#[cfg(windows)]
fn readable_by_lua(path: &Path) -> bool {
    use std::os::windows::ffi::OsStrExt as _;
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Globalization::{CP_ACP, WC_NO_BEST_FIT_CHARS, WideCharToMultiByte};

    let text: Vec<u16> = path.as_os_str().encode_wide().collect();
    let Ok(length) = i32::try_from(text.len()) else {
        return false;
    };
    let mut replaced = 0;
    // SAFETY: `text` has `length` units, and a zero output size only asks for the
    // needed size, so nothing is written except `replaced`.
    let size = unsafe {
        WideCharToMultiByte(
            CP_ACP,
            WC_NO_BEST_FIT_CHARS,
            text.as_ptr(),
            length,
            null_mut(),
            0,
            null(),
            &raw mut replaced,
        )
    };
    // Computers set to UTF-8 can't report replaced letters, and need none.
    size > 0 && replaced == 0
}

#[cfg(not(windows))]
fn readable_by_lua(_path: &Path) -> bool {
    true
}

/// Makes sure only one game uses this folder's saves. Released on exit.
fn lock(layout: &Layout) -> Result<File> {
    std::fs::create_dir_all(layout.run()).context("could not create the run folder")?;
    let path = layout.run().join("lock");
    let file = File::create(&path).with_context(|| format!("could not open {}", path.display()))?;
    match file.try_lock() {
        Ok(()) => Ok(file),
        Err(TryLockError::WouldBlock) => bail!(
            "BDSM is already running from this folder. Close Bodycam first, or use a copy of the folder for a second player"
        ),
        Err(TryLockError::Error(error)) => {
            Err(error).with_context(|| format!("could not lock {}", path.display()))
        }
    }
}

fn plan(layout: &Layout, game_exe: &Path, config: &Config, game_args: &[String]) -> LaunchPlan {
    // Quoted, because Unreal may end a plain value at `,` or `)`. It expects a
    // folder to end with a separator; a backslash would escape the quote.
    let mut user_dir = OsString::from("-UserDir=\"");
    user_dir.push(layout.profile());
    user_dir.push("/\"");
    let port = format!("-port={}", config.host_port.get());
    let args = [NO_ANTI_CHEAT.into(), port.into()]
        .into_iter()
        .chain(game_args.iter().map(OsString::from))
        .collect();

    let hosts: Vec<_> = config.allowed_hosts.iter().map(HostRule::as_str).collect();
    let app_id = OsString::from(APP_ID.to_string());
    let env = BTreeMap::from([
        // Tells Steam's library which game this is, as Steam itself would.
        ("SteamAppId".into(), app_id.clone()),
        ("SteamGameId".into(), app_id),
        (bdsm_guard::ENV_ALLOWED_HOSTS.into(), hosts.join(";").into()),
        (
            bdsm_guard::ENV_LOG.into(),
            layout.run().join("guard.log").into(),
        ),
        ("BDSM_RUN_DIR".into(), layout.run().into()),
        // Relative to the run folder, where the game starts. UE4SS reads this
        // before any game code runs, and may misread non-English letters.
        (
            "UE4SS_MODS_PATHS".into(),
            ["..", "..", "mods"].iter().collect::<PathBuf>().into(),
        ),
        // Proton's graphics layer otherwise writes its cache next to the game.
        (
            "VKD3D_SHADER_CACHE_PATH".into(),
            layout.shader_cache().into(),
        ),
    ]);
    LaunchPlan {
        exe: game_exe.to_owned(),
        args,
        raw_args: user_dir,
        env,
        working_dir: layout.run(),
        guard: layout.guard(),
        libraries: vec![layout.ue4ss()],
    }
}

fn write_file(path: &Path, text: &str) -> Result<()> {
    if let Some(folder) = path.parent() {
        std::fs::create_dir_all(folder)
            .with_context(|| format!("could not create {}", folder.display()))?;
    }
    std::fs::write(path, text).with_context(|| format!("could not write {}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::ModSettings;

    #[test]
    fn logs_of_the_last_start_are_kept() {
        let root = tempfile::tempdir().unwrap();
        let layout = Layout {
            root: root.path().to_owned(),
        };
        let own = layout.run().join("bdsm.log");
        for log in [&own, &layout.ue4ss_log()] {
            keep_previous(log).unwrap();
            for text in ["first", "second"] {
                write_file(log, text).unwrap();
                keep_previous(log).unwrap();
                let kept = layout.previous().join(log.file_name().unwrap());
                assert_eq!(std::fs::read_to_string(kept).unwrap(), text);
                assert!(!log.exists());
            }
        }
    }

    #[test]
    fn second_start_from_the_same_folder_is_refused() {
        let root = tempfile::tempdir().unwrap();
        let layout = Layout {
            root: root.path().to_owned(),
        };
        let first = lock(&layout).unwrap();
        assert!(lock(&layout).is_err());
        drop(first);
        assert!(lock(&layout).is_ok());
    }

    #[test]
    fn menu_can_only_change_what_exists() {
        let root = tempfile::tempdir().unwrap();
        let layout = Layout {
            root: root.path().to_owned(),
        };
        let config = layout.config();
        let folder = root.path().join("mods/hud");
        std::fs::create_dir_all(folder.join("Scripts")).unwrap();
        std::fs::write(
            folder.join("mod.toml"),
            "id = \"hud\"\nname = \"HUD\"\nversion = \"1\"\n[options.size]\nname = \"Size\"\ntype = \"number\"\ndefault = 1\nmin = 0\nmax = 2",
        )
        .unwrap();
        let mods = mods::load_all(&root.path().join("mods"), &BTreeMap::new()).unwrap();
        let running = Running {
            layout: &layout,
            game: Path::new("game"),
            mods: &mods,
            port: HostPort::default(),
            restart: RefCell::new(None),
            downloads: Downloads::default(),
        };
        let ask = |text: &str| {
            let request = toml::from_str(text).unwrap();
            match carry_out(request, &running)? {
                Answer::Now(message) | Answer::Quietly(message) => Ok(message),
                Answer::Later(work) => work(),
            }
        };

        for bad in [
            "action = \"enable-mod\"\nid = \"nope\"\nenabled = true",
            "action = \"set-option\"\nid = \"hud\"\nkey = \"nope\"\nvalue = 1",
            "action = \"set-option\"\nid = \"hud\"\nkey = \"size\"\nvalue = 3",
            "action = \"set-options\"\nid = \"hud\"\nvalues = { size = 1, nope = 2 }",
        ] {
            assert!(ask(bad).is_err(), "{bad}");
        }
        assert!(!config.exists());

        ask("action = \"set-option\"\nid = \"hud\"\nkey = \"size\"\nvalue = 2").unwrap();
        ask("action = \"set-options\"\nid = \"hud\"\nvalues = { size = 0.5 }").unwrap();
        let options = &Config::load(&config).unwrap().mods[&"hud".parse().unwrap()].options;
        assert_eq!(options["size"], options::OptionValue::Number(0.5));
        ask("action = \"set-option\"\nid = \"hud\"\nkey = \"size\"\nvalue = 2").unwrap();
        let message = ask("action = \"enable-mod\"\nid = \"hud\"\nenabled = true").unwrap();
        assert_eq!(message, "HUD is on from the next start");
        let saved = &Config::load(&config).unwrap().mods[&"hud".parse().unwrap()];
        assert_eq!(saved.enabled, Some(true));
        assert_eq!(saved.options["size"], options::OptionValue::Number(2.0));

        // A mod that arrived while the game runs can be turned on right away.
        let new = root.path().join("data/pending/new.keep/new");
        std::fs::create_dir_all(new.join("Scripts")).unwrap();
        std::fs::write(
            new.join("mod.toml"),
            "id = \"new\"\nname = \"New\"\nversion = \"1\"",
        )
        .unwrap();
        ask("action = \"enable-mod\"\nid = \"new\"\nenabled = true").unwrap();
        ask("action = \"prepare-download\"").unwrap();
        assert!(layout.download().is_dir());
        ask("action = \"set-share-mods\"\nenabled = false").unwrap();
        assert!(!Config::load(&config).unwrap().share_mods);
        // Turned on once and deleted since: a download doesn't start by itself.
        let install = |id: &str| {
            let text = format!(
                "action = \"install-mod\"\nid = \"{id}\"\nversion = \"1\"\nhash = \"0\"\nsize = 1\nunpacked = 1\nprograms = false\nkeep = true"
            );
            assert!(ask(&text).is_err());
            Config::load(&config).unwrap().mods[&id.parse().unwrap()].enabled
        };
        config::save(&config, &Change::Enabled("gone".parse().unwrap(), true)).unwrap();
        assert_eq!(install("gone"), Some(false));
        assert_eq!(install("new"), Some(true));
        assert_eq!(install("hud"), Some(true));
        let file = ask("action = \"save-preset\"\nid = \"hud\"\nname = \"Big\"").unwrap();
        let presets = presets::load_all(&layout.presets());
        assert_eq!(
            presets[&file].options["size"],
            options::OptionValue::Number(2.0)
        );
        ask(&format!("action = \"delete-preset\"\nfile = \"{file}\"")).unwrap();
        assert!(presets::load_all(&layout.presets()).is_empty());
        let eve = "ffffffffffffffffffffffffffffffff";
        ask(&format!(
            "action = \"block-player\"\nplayer = \"{eve}\"\nname = \"Eve\""
        ))
        .unwrap();
        assert_eq!(Config::load(&config).unwrap().blocked.len(), 1);
        ask(&format!("action = \"unblock-player\"\nplayer = \"{eve}\"")).unwrap();
        assert!(Config::load(&config).unwrap().blocked.is_empty());

        assert!(running.restart.borrow().is_none());
        ask("action = \"restart\"").unwrap();
        assert!(running.restart.take().unwrap().join.is_none());
        ask("action = \"restart\"\njoin = \"765\"").unwrap();
        assert_eq!(
            running.restart.take().unwrap().join.unwrap().as_str(),
            "765"
        );
        assert!(toml::from_str::<Request>("action = \"restart\"\njoin = \"7;6\"").is_err());

        // Assets: missing, then there. Nothing can be downloaded without Windows.
        let sharp = root.path().join("data/pending/sharp.keep/sharp");
        std::fs::create_dir_all(sharp.join("Scripts")).unwrap();
        std::fs::write(
            sharp.join("mod.toml"),
            "id = \"sharp\"\nname = \"Sharp\"\nversion = \"1\"\n[assets.\"a/b.txt\"]\nurl = \"https://example.com/b\"\nsize = 3\nsha256 = \"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\"",
        )
        .unwrap();
        let check = || ask("action = \"check-assets\"\nid = \"sharp\"").unwrap();
        assert_eq!(check(), "3\t0\texample.com\ta/b.txt");
        let file = layout.assets().join("sharp/a/b.txt");
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        std::fs::write(&file, "abd").unwrap();
        assert_eq!(check(), "3\t1\texample.com\ta/b.txt");
        std::fs::write(&file, "abc").unwrap();
        assert_eq!(check(), "");
        assert_eq!(ask("action = \"check-assets\"\nid = \"hud\"").unwrap(), "");
        assert_eq!(
            ask("action = \"download-assets\"\nid = \"sharp\"").unwrap(),
            "Sharp"
        );
        assert_eq!(ask("action = \"download-progress\"").unwrap(), "0");
        ask("action = \"cancel-download\"").unwrap();
        // Only what was offered can be installed.
        assert_eq!(ask("action = \"check-mod-updates\"").unwrap(), "");
        assert!(
            ask(&format!(
                "action = \"install-mods\"\npackage = \"{}\"\nmods = [\"hud\"]",
                "0".repeat(64)
            ))
            .is_err()
        );

        ask("action = \"collect-logs\"").unwrap();
        assert!(layout.log_archive().is_file());
        assert!(ask("action = \"open-folder\"\nfolder = \"game\"").is_err());
    }

    #[test]
    fn mods_without_presets_keep_saved_files_and_settings() {
        let root = tempfile::tempdir().unwrap();
        let layout = Layout {
            root: root.path().to_owned(),
        };
        let folder = layout.mods().join("hud");
        write_file(&folder.join("Scripts/main.lua"), "").unwrap();
        write_file(
            &folder.join("mod.toml"),
            "id = \"hud\"\nname = \"HUD\"\nversion = \"1\"\npresets_enabled = false\n[options.loud]\nname = \"Loud\"\ntype = \"toggle\"\ndefault = false",
        )
        .unwrap();
        let old = Preset {
            id: "hud".parse().unwrap(),
            name: "Old".to_owned(),
            options: BTreeMap::from([("loud".to_owned(), options::OptionValue::Toggle(true))]),
        };
        let file = presets::save(&layout.presets(), &old).unwrap();
        let mods = mods::load_all(&layout.mods(), &BTreeMap::new()).unwrap();
        let running = Running {
            layout: &layout,
            game: Path::new("game"),
            mods: &mods,
            port: HostPort::default(),
            restart: RefCell::new(None),
            downloads: Downloads::default(),
        };
        let ask = |text: &str| carry_out(toml::from_str(text).unwrap(), &running);

        // Neither a new one nor one in place of the old one.
        for name in ["New", "Old"] {
            let text = format!("action = \"save-preset\"\nid = \"hud\"\nname = \"{name}\"");
            let problem = ask(&text).err().unwrap().to_string();
            assert_eq!(problem, "HUD doesn't support presets");
        }
        assert_eq!(
            presets::load_all(&layout.presets()),
            BTreeMap::from([(file, old)])
        );
        ask("action = \"set-option\"\nid = \"hud\"\nkey = \"loud\"\nvalue = true").unwrap();
        let config = Config::load(&layout.config()).unwrap();
        assert_eq!(
            config.mods[&"hud".parse().unwrap()].options["loud"],
            options::OptionValue::Toggle(true)
        );
    }

    #[test]
    fn mods_only_start_live_with_the_files_from_the_start() {
        let root = tempfile::tempdir().unwrap();
        let layout = Layout {
            root: root.path().to_owned(),
        };
        for (id, live) in [("hud", true), ("old", false)] {
            let folder = layout.mods().join(id);
            write_file(&folder.join("Scripts/main.lua"), "first").unwrap();
            let manifest =
                format!("id = \"{id}\"\nname = \"X\"\nversion = \"1\"\nlive_start = {live}");
            write_file(&folder.join("mod.toml"), &manifest).unwrap();
        }
        let mods = mods::load_all(&layout.mods(), &BTreeMap::new()).unwrap();
        let running = Running {
            layout: &layout,
            game: Path::new("game"),
            mods: &mods,
            port: HostPort::default(),
            restart: RefCell::new(None),
            downloads: Downloads::default(),
        };
        let check = |id: &str| {
            let text = format!("action = \"check-live-start\"\nid = \"{id}\"");
            match carry_out(toml::from_str(&text).unwrap(), &running)? {
                Answer::Later(work) => work(),
                Answer::Now(_) | Answer::Quietly(_) => bail!("this holds up other requests"),
            }
        };

        assert_eq!(check("hud").unwrap(), "");
        assert!(check("old").is_err());
        assert!(check("nope").is_err());
        let main = layout.mods().join("hud/Scripts/main.lua");
        write_file(&main, "second").unwrap();
        let problem = check("hud").unwrap_err().to_string();
        assert_eq!(problem, "its files were changed since the game started");
        write_file(&main, "first").unwrap();
        assert!(check("hud").is_ok());
        // It only checks; what the player chose is not touched.
        assert!(!layout.config().exists());
    }

    #[test]
    fn a_new_version_gets_the_arguments() {
        let given = |safe| {
            let all = ["--safe", "--check", "--", "--safe"].map(OsString::from);
            arguments(all.into_iter(), safe)
        };
        assert_eq!(given(true).len(), 4);
        assert_eq!(given(false), ["--check", "--", "--safe"]);
    }

    #[test]
    fn updates_of_mods_are_listed_and_remembered() {
        let items: Vec<_> = ["a", "b", "c"]
            .iter()
            .map(|id| Updatable {
                id: id.parse().unwrap(),
                version: "1.0.0".to_owned().try_into().unwrap(),
                address: format!("https://example.com/{id}").try_into().unwrap(),
            })
            .collect();
        let fetch = |url: &str, _: usize| {
            match url {
            "https://example.com/a" => Ok(format!(
                "version = \"1.1.0\"\nurl = \"https://x.example/a.zip\"\nsize = 7\nsha256 = \"{}\"\nchanges = \"a\\tb\"",
                "0".repeat(64)
            )
            .into_bytes()),
            "https://example.com/b" => Ok(b"nonsense".to_vec()),
            _ => Err(std::io::ErrorKind::NotFound.into()),
        }
        };
        let known = Mutex::default();
        let text = find_mod_updates(&fetch, &items, &known);
        let lines: Vec<_> = text.lines().collect();
        assert_eq!(
            lines[0],
            format!("a\t1.1.0\t{}\t7\t0\tx.example\ta b", "0".repeat(64))
        );
        assert!(lines[1].starts_with("!\tb\tthe update file is not valid"));
        assert!(lines[2].starts_with("!\tc\tcould not reach example.com"));
        assert_eq!(lines.len(), 3);
        assert_eq!(known.lock().unwrap().len(), 1);
    }

    #[test]
    fn modpacks_are_turned_on_and_look_for_updates_for_their_mods() {
        let root = tempfile::tempdir().unwrap();
        let layout = Layout {
            root: root.path().to_owned(),
        };
        let update = "update = \"https://example.com/x.toml\"";
        for id in ["hud", "horn"] {
            let folder = layout.mods().join(id);
            write_file(&folder.join("Scripts/main.lua"), "").unwrap();
            let manifest = format!("id = \"{id}\"\nname = \"X\"\nversion = \"1\"\n{update}");
            write_file(&folder.join("mod.toml"), &manifest).unwrap();
        }
        let add_pack = |id: &str, address: &str| {
            let text = format!(
                "modpack = true\nid = \"{id}\"\nname = \"Pack\"\nversion = \"1\"\nneeds = [\"hud\"]\n{address}"
            );
            write_file(&layout.mods().join(format!("{id}.toml")), &text).unwrap();
        };
        add_pack("night", update);
        add_pack(modpacks::BUILT_IN, "");
        std::fs::create_dir_all(layout.data()).unwrap();
        let on = ModSettings {
            enabled: Some(true),
            options: BTreeMap::new(),
        };
        let settings = ["hud", "horn"].map(|id| (id.parse().unwrap(), on.clone()));
        let load = || {
            let mut mods =
                mods::load_all(&layout.mods(), &BTreeMap::from(settings.clone())).unwrap();
            let choices = modpacks::load_choices(&layout.modpack_choices());
            modpacks::load_all(&layout.mods(), &choices, &mut mods).unwrap();
            mark_built_in(&mut mods.packs, bundle::Shipped::Current);
            mods
        };
        let ask = |mods: &Mods, text: &str| {
            let running = Running {
                layout: &layout,
                game: Path::new("game"),
                mods,
                port: HostPort::default(),
                restart: RefCell::new(None),
                downloads: Downloads::default(),
            };
            let ids: Vec<_> = updatable(&running)
                .iter()
                .map(|item| item.id.to_string())
                .collect();
            (
                carry_out(toml::from_str(text).unwrap(), &running).map(|_| ()),
                ids.join(" "),
            )
        };

        let mods = load();
        let is_on = |mods: &Mods, id: &str| mods.pack(&id.parse().unwrap()).unwrap().is_on();
        assert!(is_on(&mods, modpacks::BUILT_IN) && !is_on(&mods, "night"));
        // Never turned on, so its website isn't asked. Nor is that of its mod.
        let text = "action = \"enable-modpack\"\nid = \"night\"\nenabled = true";
        let (result, ids) = ask(&mods, text);
        result.unwrap();
        assert_eq!(ids, "horn");
        // From now on, also without a restart.
        assert_eq!(ask(&mods, text).1, "night horn");
        ask(&mods, "action = \"enable-modpack\"\nid = \"built_in_mods\"\nenabled = false\nresume = [\"hud\"]").0.unwrap();
        let mods = load();
        assert!(!is_on(&mods, modpacks::BUILT_IN) && is_on(&mods, "night"));
        let (result, ids) = ask(&mods, &text.replace("night", "nope"));
        assert!(result.is_err());
        assert_eq!(ids, "night horn");
        // An update that waits for the next start isn't offered again.
        let waiting = layout.share_folders().pending.join("night.keep/night.toml");
        let text = std::fs::read_to_string(layout.mods().join("night.toml")).unwrap();
        write_file(
            &waiting,
            &text.replace("version = \"1\"", "version = \"2\""),
        )
        .unwrap();
        let running = Running {
            layout: &layout,
            game: Path::new("game"),
            mods: &mods,
            port: HostPort::default(),
            restart: RefCell::new(None),
            downloads: Downloads::default(),
        };
        assert_eq!(updatable(&running)[0].version.as_str(), "2");
        assert!(
            ask(
                &mods,
                "action = \"look-for-modpack\"\nid = \"built_in_mods\""
            )
            .0
            .is_err()
        );
        // One that the player changed is like any other.
        std::fs::remove_file(layout.modpack_choices()).unwrap();
        let mut mods = load();
        mods.packs.iter_mut().for_each(|pack| pack.choice = None);
        mark_built_in(&mut mods.packs, bundle::Shipped::Edited);
        assert!(!is_on(&mods, modpacks::BUILT_IN));
    }

    #[test]
    fn every_launch_is_guarded_and_leaves_out_the_anti_cheat() {
        let layout = Layout {
            root: PathBuf::from("bdsm"),
        };
        let plan = plan(
            &layout,
            Path::new("game.exe"),
            &toml::from_str("").unwrap(),
            &["-windowed".to_owned()],
        );

        assert_eq!(plan.guard, layout.guard());
        assert_eq!(plan.args[0], NO_ANTI_CHEAT);
        assert_eq!(plan.args[1], "-port=7777");
        assert_eq!(plan.args[2], "-windowed");
        let user_dir = plan.raw_args.to_string_lossy();
        assert!(user_dir.starts_with("-UserDir=\"") && user_dir.ends_with("profile/\""));
        assert_eq!(plan.env[&OsString::from("SteamAppId")], "2406770");
    }
}

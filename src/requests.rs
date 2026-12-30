//! Requests from the game's menu to BDSM, which keeps running next to the game.
//!
//! The game writes `<number>.request` files into one folder, and BDSM answers
//! each with a `<number>.reply`. Mods can write these files too, so a request
//! can only do what the menu offers.

use std::fs::File;
use std::io::Read as _;
use std::path::{Path, PathBuf};

use serde::Deserialize;

use crate::config::HostPort;
use crate::editors::Editor;
use crate::fetch::FileHash;
use crate::keys::KeyName;
use crate::mods::{ModId, ModVersion};
use crate::options::OptionValue;
use crate::players::PlayerId;
use crate::presets::Values;
use crate::projects::Details;
use crate::update::Channel;

/// Larger than any real request.
const MAX_SIZE: u64 = 64 * 1024;

/// Something the player did in the menu.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "action", rename_all = "kebab-case", deny_unknown_fields)]
pub enum Request {
    /// Turn a mod on or off, starting with the next launch.
    EnableMod {
        /// The mod.
        id: ModId,
        /// Whether it should be started.
        enabled: bool,
    },
    /// Check that a mod can be started while the game runs, right before the menu does it.
    CheckLiveStart {
        /// The mod.
        id: ModId,
    },
    /// Save an option of a mod.
    SetOption {
        /// The mod.
        id: ModId,
        /// The option.
        key: String,
        /// Its new value.
        value: OptionValue,
    },
    /// Save several options of a mod at once.
    SetOptions {
        /// The mod.
        id: ModId,
        /// The new values, by the key of the option.
        values: Values,
    },
    /// Save the key that opens the menu.
    SetMenuKey {
        /// The new key.
        key: KeyName,
    },
    /// Save the key that opens the console.
    SetConsoleKey {
        /// The new key.
        key: KeyName,
    },
    /// Save the port for hosting.
    SetHostPort {
        /// The new port.
        port: HostPort,
    },
    /// Save which new versions to offer.
    SetUpdates {
        /// The new channel.
        channel: Channel,
    },
    /// Save whether friends can download mods.
    SetShareMods {
        /// Whether they can.
        enabled: bool,
    },
    /// Save that a modpack is on or off. The menu does the same for each of its mods.
    EnableModpack {
        /// The modpack.
        id: ModId,
        /// Whether it is on.
        enabled: bool,
        /// The mods that are turned on together with it.
        #[serde(default)]
        resume: Vec<ModId>,
    },
    /// Write a running mod to a package, for a friend who joins.
    PackMod {
        /// The mod.
        id: ModId,
    },
    /// Make room for the parts of a download.
    PrepareDownload,
    /// Install the mod that was downloaded from a friend, at the next start.
    InstallMod {
        /// The mod.
        id: ModId,
        /// Its version.
        version: ModVersion,
        /// Its hash.
        hash: String,
        /// Size of the download.
        size: u64,
        /// Size of the files.
        unpacked: u64,
        /// Whether the player agreed to programs.
        programs: bool,
        /// Whether to keep the player's own copy.
        keep: bool,
    },
    /// Bring back a mod as it comes with BDSM.
    RestoreOriginal {
        /// The mod.
        id: ModId,
    },
    /// Bring back a copy that was kept.
    RestoreBackup {
        /// The mod.
        id: ModId,
        /// Which copy.
        number: u32,
    },
    /// Save the current settings of a mod under a name.
    SavePreset {
        /// The mod.
        id: ModId,
        /// Name of the preset.
        name: String,
    },
    /// Delete a preset that the player saved.
    DeletePreset {
        /// Name of the file.
        file: String,
    },
    /// Give a preset that the player saved another name.
    RenamePreset {
        /// Name of the file.
        file: String,
        /// New name of the preset.
        name: String,
    },
    /// Check a mod's assets. The answer lists those that have to be downloaded.
    CheckAssets {
        /// The mod.
        id: ModId,
    },
    /// Download a mod's missing assets, after the player agreed.
    DownloadAssets {
        /// The mod.
        id: ModId,
    },
    /// Look for newer versions of the installed mods.
    CheckModUpdates,
    /// Read what the website of a modpack has.
    LookForModpack {
        /// The modpack.
        id: ModId,
    },
    /// Download mods that were found on a website, and install them at the next start.
    InstallMods {
        /// The hash of the package that the player agreed to.
        package: FileHash,
        /// Which of its mods.
        mods: Vec<ModId>,
    },
    /// Ask how many bytes of the download have arrived.
    DownloadProgress,
    /// Stop the download.
    CancelDownload,
    /// Keep a player out of this player's games.
    BlockPlayer {
        /// The player.
        player: PlayerId,
        /// The name to show for them.
        name: String,
    },
    /// Let a blocked player in again.
    UnblockPlayer {
        /// The player.
        player: PlayerId,
    },
    /// Start the game again after it closes. The menu closes it.
    Restart {
        /// The Steam friend whose game to join then.
        join: Option<SteamId>,
    },
    /// Look for a newer version. The answer is its number, or empty.
    CheckUpdate,
    /// Check whether others can reach the port for hosting.
    CheckPort,
    /// Show a folder in the computer's file manager.
    OpenFolder {
        /// The folder.
        folder: Folder,
    },
    /// List the projects, as they are in the folder now. The answer is JSON.
    ListProjects,
    /// Make a new project.
    CreateProject {
        /// The project.
        id: ModId,
        /// Its name.
        name: String,
        /// The mod that has the template.
        from: ModId,
        /// The name of the template's folder.
        template: ModId,
    },
    /// Change details of a project.
    EditProject {
        /// The project.
        id: ModId,
        /// The changes.
        details: Details,
    },
    /// Put a project into the mods folder, for the next start.
    InstallProject {
        /// The project.
        id: ModId,
    },
    /// Write the mod of a project to a ZIP file.
    PackageProject {
        /// The project.
        id: ModId,
    },
    /// Open a project in the editor that the player chose, or in Unreal if it is for that.
    OpenProject {
        /// The project.
        id: ModId,
        /// The mod with the newest plugin for Unreal.
        #[serde(default)]
        from: Option<ModId>,
        /// Whether to open the code editor in any case.
        #[serde(default)]
        code: bool,
    },
    /// Show the folder of a project in the computer's file manager.
    ShowProject {
        /// The project.
        id: ModId,
    },
    /// Save which editor opens projects.
    SetEditor {
        /// The editor.
        editor: Editor,
    },
    /// Collect the logs in one file, for a problem report.
    CollectLogs,
}

/// The Steam ID of a player, as text.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(try_from = "String")]
pub struct SteamId(String);

impl SteamId {
    /// Returns the ID as text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl TryFrom<String> for SteamId {
    type Error = &'static str;

    fn try_from(text: String) -> Result<Self, Self::Error> {
        if text.is_empty() || text.len() > 20 || !text.bytes().all(|b| b.is_ascii_digit()) {
            return Err("that is not a Steam ID");
        }
        Ok(Self(text))
    }
}

/// A folder that the menu can open.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Folder {
    /// Where Bodycam is installed.
    Game,
    /// Where BDSM is.
    Bdsm,
}

/// What to tell the player, and when.
pub enum Answer {
    /// Right away.
    Now(String),
    /// Right away, but without a line in the log, for what is asked all the time.
    Quietly(String),
    /// When this is done. It runs on its own thread, so that it doesn't hold up
    /// other requests.
    Later(Box<dyn FnOnce() -> anyhow::Result<String> + Send>),
}

/// The folder used for requests and replies.
#[derive(Debug)]
pub struct Requests {
    folder: PathBuf,
}

impl Requests {
    /// Opens the folder and removes what an earlier run left there.
    ///
    /// # Errors
    ///
    /// Returns an error if the folder can't be created or emptied.
    pub fn open(folder: PathBuf) -> std::io::Result<Self> {
        std::fs::create_dir_all(&folder)?;
        for entry in std::fs::read_dir(&folder)? {
            std::fs::remove_file(entry?.path())?;
        }
        Ok(Self { folder })
    }

    /// Answers all waiting requests, oldest first.
    ///
    /// The result of `handle` is shown to the player.
    ///
    /// # Errors
    ///
    /// Returns an error if the folder can't be read or a reply can't be written.
    pub fn answer(
        &self,
        mut handle: impl FnMut(Request) -> anyhow::Result<Answer>,
    ) -> std::io::Result<()> {
        let mut waiting: Vec<(u32, PathBuf)> = std::fs::read_dir(&self.folder)?
            .filter_map(|entry| {
                let path = entry.ok()?.path();
                let name = path.file_name()?.to_str()?;
                let number = name.strip_suffix(".request")?.parse().ok()?;
                Some((number, path))
            })
            .collect();
        waiting.sort();
        for (number, path) in waiting {
            let request = read(&path);
            // Removed first, so a request is never carried out twice.
            std::fs::remove_file(&path)?;
            match request.and_then(&mut handle) {
                Ok(Answer::Now(message)) => reply(&self.folder, number, Ok(message))?,
                Ok(Answer::Quietly(message)) => write_reply(&self.folder, number, true, &message)?,
                Ok(Answer::Later(work)) => {
                    let folder = self.folder.clone();
                    std::thread::spawn(move || {
                        if let Err(error) = reply(&folder, number, work()) {
                            tracing::warn!(%error, "could not answer the menu");
                        }
                    });
                }
                Err(error) => reply(&self.folder, number, Err(error))?,
            }
        }
        Ok(())
    }
}

/// Writes a reply in one step, so the game never reads half of it.
fn reply(folder: &Path, number: u32, result: anyhow::Result<String>) -> std::io::Result<()> {
    let (ok, message) = match result {
        Ok(message) => (true, message),
        Err(error) => (false, format!("{error:#}")),
    };
    // Empty when a regular check found nothing to tell.
    if !message.is_empty() {
        tracing::info!(ok, "menu: {message}");
    }
    write_reply(folder, number, ok, &message)
}

fn write_reply(folder: &Path, number: u32, ok: bool, message: &str) -> std::io::Result<()> {
    let new = folder.join(format!("{number}.new"));
    std::fs::write(
        &new,
        format!("{}\n{message}", if ok { "ok" } else { "error" }),
    )?;
    std::fs::rename(&new, folder.join(format!("{number}.reply")))
}

fn read(path: &Path) -> anyhow::Result<Request> {
    let mut text = String::new();
    File::open(path)?
        .take(MAX_SIZE + 1)
        .read_to_string(&mut text)?;
    anyhow::ensure!(text.len() as u64 <= MAX_SIZE, "the request is too long");
    Ok(toml::from_str(&text)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer(requests: &Requests, text: &str) -> (Vec<Request>, String) {
        std::fs::write(requests.folder.join("7.request"), text).unwrap();
        let mut seen = Vec::new();
        requests
            .answer(|request| {
                seen.push(request);
                Ok(Answer::Now("saved".to_owned()))
            })
            .unwrap();
        let reply = std::fs::read_to_string(requests.folder.join("7.reply")).unwrap();
        assert!(!requests.folder.join("7.request").exists());
        (seen, reply)
    }

    #[test]
    fn requests_are_carried_out_once_and_answered() {
        let folder = tempfile::tempdir().unwrap();
        let requests = Requests::open(folder.path().join("requests")).unwrap();
        let (seen, reply) = answer(
            &requests,
            "action = \"set-option\"\nid = \"hud\"\nkey = \"size\"\nvalue = 2",
        );
        let expected = Request::SetOption {
            id: "hud".parse().unwrap(),
            key: "size".to_owned(),
            value: OptionValue::Number(2.0),
        };
        assert_eq!(seen, [expected]);
        assert_eq!(reply, "ok\nsaved");
        requests.answer(|_| panic!("answered twice")).unwrap();
    }

    #[test]
    fn menu_can_ask_for_updates() {
        let folder = tempfile::tempdir().unwrap();
        let requests = Requests::open(folder.path().join("requests")).unwrap();
        let (seen, _) = answer(&requests, "action = \"check-update\"");
        assert_eq!(seen, [Request::CheckUpdate]);
    }

    #[test]
    fn slow_answers_do_not_hold_up_others() {
        let folder = tempfile::tempdir().unwrap();
        let requests = Requests::open(folder.path().to_owned()).unwrap();
        let file = |name: &str| folder.path().join(name);
        std::fs::write(file("1.request"), "action = \"check-port\"").unwrap();
        std::fs::write(
            file("2.request"),
            "action = \"set-updates\"\nchannel = \"beta\"",
        )
        .unwrap();
        let (finish, wait) = std::sync::mpsc::channel::<()>();
        let mut wait = Some(wait);
        requests
            .answer(|request| {
                if request != Request::CheckPort {
                    return Ok(Answer::Now("saved".to_owned()));
                }
                let wait = wait.take().unwrap();
                Ok(Answer::Later(Box::new(move || {
                    wait.recv()?;
                    Ok("open".to_owned())
                })))
            })
            .unwrap();
        assert!(file("2.reply").exists());
        assert!(!file("1.reply").exists());
        finish.send(()).unwrap();
        for _ in 0..500 {
            if file("1.reply").exists() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        assert_eq!(
            std::fs::read_to_string(file("1.reply")).unwrap(),
            "ok\nopen"
        );
    }

    #[test]
    fn bad_requests_are_refused() {
        let folder = tempfile::tempdir().unwrap();
        let requests = Requests::open(folder.path().to_owned()).unwrap();
        for text in [
            "",
            "action = \"allow-host\"\nhost = \"example.com\"",
            "action = \"enable-mod\"\nid = \"../x\"\nenabled = true",
            "action = \"enable-mod\"\nid = \"hud\"\nenabled = true\nextra = 1",
            "action = \"set-host-port\"\nport = 80",
            "action = \"open-folder\"\nfolder = \"C:/Windows\"",
            &"#".repeat(5000),
        ] {
            let (seen, reply) = answer(&requests, text);
            assert!(seen.is_empty(), "{text}");
            assert!(reply.starts_with("error\n"), "{reply}");
        }
    }

    #[test]
    fn leftovers_are_removed() {
        let folder = tempfile::tempdir().unwrap();
        std::fs::write(folder.path().join("1.request"), "").unwrap();
        let requests = Requests::open(folder.path().to_owned()).unwrap();
        requests.answer(|_| panic!("old request")).unwrap();
        assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 0);
    }
}

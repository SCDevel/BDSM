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
use crate::keys::KeyName;
use crate::mods::{ModId, ModVersion};
use crate::options::OptionValue;
use crate::update::Channel;

/// Larger than any real request.
const MAX_SIZE: u64 = 4096;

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
    /// Save an option of a mod.
    SetOption {
        /// The mod.
        id: ModId,
        /// The option.
        key: String,
        /// Its new value.
        value: OptionValue,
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
    /// Start the game again after it closes. The menu closes it.
    Restart,
    /// Look for a newer version. The answer is its number, or empty.
    CheckUpdate,
    /// Check whether others can reach the port for hosting.
    CheckPort,
    /// Show a folder in the computer's file manager.
    OpenFolder {
        /// The folder.
        folder: Folder,
    },
    /// Collect the logs in one file, for a problem report.
    CollectLogs,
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

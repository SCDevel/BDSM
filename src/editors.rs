//! Opens projects in the player's code editor.
//!
//! Under Proton, programs of the Linux desktop can't be started from Windows programs.
//! There `run-proton.sh` does it, which runs outside: BDSM writes `<number>.open` files into
//! a folder, and the script answers each with a `<number>.done`.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use anyhow::{Context as _, Result, bail, ensure};
use serde::Deserialize;

use crate::folders;
use crate::mods::ModId;

/// Set by `run-proton.sh`: the editors that it found.
const FOUND: &str = "BDSM_EDITORS";
/// How often to look for the script's answer, and how many times.
const INTERVAL: Duration = Duration::from_millis(100);
const ATTEMPTS: u32 = 50;

/// A code editor that BDSM can start. `run-proton.sh` has the same names.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Editor {
    /// Visual Studio Code.
    Vscode,
    /// `VSCodium`.
    Vscodium,
    /// Zed.
    Zed,
    /// Kate.
    Kate,
    /// Sublime Text.
    Sublime,
}

impl Editor {
    /// All of them, in the order in which players see them.
    pub const ALL: [Self; 5] = [
        Self::Vscode,
        Self::Vscodium,
        Self::Zed,
        Self::Kate,
        Self::Sublime,
    ];

    /// Returns the name used in the settings.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Vscode => "vscode",
            Self::Vscodium => "vscodium",
            Self::Zed => "zed",
            Self::Kate => "kate",
            Self::Sublime => "sublime",
        }
    }

    /// Returns the name shown to players.
    #[must_use]
    pub const fn title(self) -> &'static str {
        match self {
            Self::Vscode => "VS Code",
            Self::Vscodium => "VSCodium",
            Self::Zed => "Zed",
            Self::Kate => "Kate",
            Self::Sublime => "Sublime Text",
        }
    }

    /// Where Windows installs it: a variable for the folder, and the rest of the path.
    const fn windows_places(self) -> &'static [(&'static str, &'static str)] {
        match self {
            Self::Vscode => &[
                ("LOCALAPPDATA", r"Programs\Microsoft VS Code\Code.exe"),
                ("ProgramFiles", r"Microsoft VS Code\Code.exe"),
            ],
            Self::Vscodium => &[
                ("LOCALAPPDATA", r"Programs\VSCodium\VSCodium.exe"),
                ("ProgramFiles", r"VSCodium\VSCodium.exe"),
            ],
            Self::Zed => &[("LOCALAPPDATA", r"Programs\Zed\Zed.exe")],
            Self::Kate => &[("ProgramFiles", r"Kate\bin\kate.exe")],
            Self::Sublime => &[("ProgramFiles", r"Sublime Text\sublime_text.exe")],
        }
    }

    fn windows_program(self) -> Option<PathBuf> {
        self.windows_places().iter().find_map(|(folder, rest)| {
            let program = PathBuf::from(std::env::var_os(folder)?).join(rest);
            program.is_file().then_some(program)
        })
    }
}

/// Lists the editors that can be opened here.
#[must_use]
pub fn available() -> Vec<Editor> {
    let found = std::env::var(FOUND).ok();
    Editor::ALL
        .into_iter()
        .filter(|editor| match &found {
            Some(names) => names.split_whitespace().any(|name| name == editor.as_str()),
            None => !folders::is_wine() && editor.windows_program().is_some(),
        })
        .collect()
}

/// Opens the folder of a project. `exchange` is the folder that `run-proton.sh` watches.
///
/// # Errors
///
/// Returns an error if the editor can't be started.
pub fn open(editor: Editor, folder: &Path, id: &ModId, exchange: &Path) -> Result<()> {
    if script_answers()? {
        return ask_script(&format!("{} {id}", editor.as_str()), exchange);
    }
    let program = editor
        .windows_program()
        .with_context(|| format!("{} was not found", editor.title()))?;
    Command::new(program)
        .arg(folder)
        .spawn()
        .map(drop)
        .with_context(|| format!("could not start {}", editor.title()))
}

/// Whether `run-proton.sh` has to start programs, and is there to do it.
pub(crate) fn script_answers() -> Result<bool> {
    let answers = std::env::var_os(FOUND).is_some();
    ensure!(
        answers || !folders::is_wine(),
        "start BDSM with run-proton.sh to open projects on Linux"
    );
    Ok(answers)
}

/// Asks `run-proton.sh` for something, and waits for its answer.
pub(crate) fn ask_script(request: &str, exchange: &Path) -> Result<()> {
    std::fs::create_dir_all(exchange)?;
    let number = std::time::UNIX_EPOCH.elapsed()?.as_nanos();
    let path = |ending| exchange.join(format!("{number}.{ending}"));
    // Renamed when complete, so the script never reads half of it.
    std::fs::write(path("new"), format!("{request}\n"))?;
    std::fs::rename(path("new"), path("open"))?;
    for _ in 0..ATTEMPTS {
        std::thread::sleep(INTERVAL);
        let Ok(answer) = std::fs::read_to_string(path("done")) else {
            continue;
        };
        std::fs::remove_file(path("done"))?;
        match answer.trim() {
            "ok" => return Ok(()),
            problem => bail!("{problem}"),
        }
    }
    // Not carried out later, when nobody expects it any more.
    let _ = std::fs::remove_file(path("open"));
    bail!("run-proton.sh did not answer. Restart BDSM with the script that came with this version")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_script_is_asked_and_answers() {
        let folder = tempfile::tempdir().unwrap();
        let exchange = folder.path().join("open");
        let answer = |text: &'static str| {
            let exchange = exchange.clone();
            std::thread::spawn(move || {
                loop {
                    std::thread::sleep(Duration::from_millis(10));
                    for entry in std::fs::read_dir(&exchange).into_iter().flatten() {
                        let path = entry.unwrap().path();
                        if path.extension().is_some_and(|ending| ending == "open") {
                            let request = std::fs::read_to_string(&path).unwrap();
                            std::fs::remove_file(&path).unwrap();
                            std::fs::write(path.with_extension("done"), text).unwrap();
                            return request;
                        }
                    }
                }
            })
        };
        let script = answer("ok\n");
        ask_script("zed my-mod", &exchange).unwrap();
        assert_eq!(script.join().unwrap(), "zed my-mod\n");
        let script = answer("this editor was not found\n");
        let error = ask_script("kate my-mod", &exchange).unwrap_err();
        assert_eq!(error.to_string(), "this editor was not found");
        script.join().unwrap();
        assert_eq!(std::fs::read_dir(&exchange).unwrap().count(), 0);
    }

    #[test]
    fn the_script_knows_all_editors() {
        let script = include_str!("../scripts/run-proton.sh");
        for editor in Editor::ALL {
            assert!(script.contains(&format!("        {}) names=", editor.as_str())));
        }
    }
}

//! Command-line options.

use std::path::PathBuf;

use clap::Parser;

use crate::mods::ModId;

/// Starts Bodycam for modding, without anti-cheat and cut off from official servers.
#[derive(Debug, Parser)]
#[command(version)]
pub struct Cli {
    /// Bodycam's install folder. Found through Steam when left out.
    #[arg(long, value_name = "FOLDER")]
    pub game_dir: Option<PathBuf>,

    /// Check the game, mods and settings without starting anything.
    #[arg(long)]
    pub check: bool,

    /// Start without mods, except BDSM's own parts, only this time.
    #[arg(long)]
    pub safe: bool,

    /// Turn this mod on, only this time, and host its map once the lobby is there.
    #[arg(long, value_name = "ID", conflicts_with = "safe")]
    pub play: Option<ModId>,

    /// Save the logs as `logs.zip` in the BDSM folder, without starting anything.
    #[arg(long, exclusive = true)]
    pub collect_logs: bool,

    /// Write the files for publishing a modpack to `modpacks`, without starting anything.
    #[arg(long, value_name = "ID", exclusive = true)]
    pub make_modpack: Option<ModId>,

    /// Extra options passed to the game, after `--`.
    #[arg(last = true)]
    pub game_args: Vec<String>,
}

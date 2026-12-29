//! Command-line options.

use std::path::PathBuf;

use clap::Parser;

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

    /// Extra options passed to the game, after `--`.
    #[arg(last = true)]
    pub game_args: Vec<String>,
}

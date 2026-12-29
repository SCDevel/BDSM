//! Entry point of `BDSM.exe`.

use std::fs::File;
use std::process::ExitCode;
use std::sync::Mutex;

use bdsm::cli::Cli;
use clap::Parser as _;
use tracing_subscriber::fmt::writer::MakeWriterExt as _;

fn main() -> ExitCode {
    let cli = Cli::parse();
    // Before a new log replaces the ones to collect.
    if cli.collect_logs {
        return match bdsm::save_logs() {
            Ok(message) => {
                println!("{message}");
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("Could not collect the logs: {error:#}");
                ExitCode::FAILURE
            }
        };
    }
    start_logging();
    match bdsm::run(&cli) {
        Ok(code) => code,
        Err(error) => {
            tracing::error!("{error:#}");
            bdsm::dialog::error(&format!("{error:#}"));
            ExitCode::FAILURE
        }
    }
}

/// Logs to the console and to `data/run/bdsm.log`, since Proton shows no console.
fn start_logging() {
    let format = tracing_subscriber::fmt()
        .with_target(false)
        .with_ansi(false);
    match open_log() {
        Ok(file) => format
            .with_writer(std::io::stdout.and(Mutex::new(file)))
            .init(),
        Err(error) => {
            format.init();
            tracing::warn!(%error, "could not create the log file");
        }
    }
}

fn open_log() -> std::io::Result<File> {
    let path = bdsm::log_path()?;
    if let Some(folder) = path.parent() {
        std::fs::create_dir_all(folder)?;
    }
    // Without it, there is only the new one.
    let _ = bdsm::keep_previous(&path);
    File::create(path)
}

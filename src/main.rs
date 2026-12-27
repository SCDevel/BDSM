//! Entry point of `BDSM.exe`.

use std::fs::File;
use std::process::ExitCode;
use std::sync::Mutex;

use bdsm::cli::Cli;
use clap::Parser as _;
use tracing_subscriber::fmt::writer::MakeWriterExt as _;

fn main() -> ExitCode {
    let cli = Cli::parse();
    start_logging();
    match bdsm::run(&cli) {
        Ok(code) => code,
        Err(error) => {
            tracing::error!("{error:#}");
            show_error(&format!("{error:#}"));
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
    File::create(path)
}

#[cfg(windows)]
fn show_error(message: &str) {
    use windows_sys::Win32::UI::WindowsAndMessaging::{MB_ICONERROR, MB_OK, MessageBoxW};
    use windows_sys::w;

    let text: Vec<u16> = message.encode_utf16().chain(Some(0)).collect();
    // SAFETY: both strings are nul-terminated, and no owner window is needed.
    unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            text.as_ptr(),
            w!("BDSM could not start Bodycam"),
            MB_OK | MB_ICONERROR,
        )
    };
}

#[cfg(not(windows))]
fn show_error(_message: &str) {
    // The log already printed the error to the terminal.
}

//! In-process network guard for Bodycam.
//!
//! BDSM starts the game without anti-cheat, so the game must never reach the
//! official online services. This DLL is loaded before any game code runs. It
//! refuses every name lookup and TCP connection that [`policy::HostPolicy`]
//! does not allow, and stops the game from starting other programs, which would
//! run without it. UDP is left alone because Steam and direct-IP games use it.

pub mod policy;

#[cfg(windows)]
mod hooks;

/// File name of the guard DLL, next to `BDSM.exe`.
pub const DLL_NAME: &str = "bdsm_guard.dll";

/// Name of the exported function that installs the hooks.
pub const INIT_EXPORT: &str = "bdsm_guard_init";

/// Value the init function returns once every hook is active.
///
/// Anything else, including a crash code, means the game must not run.
pub const GUARD_READY: u32 = 0x4244_534D;

/// Environment variable holding extra allowed hosts, separated by `;`.
pub const ENV_ALLOWED_HOSTS: &str = "BDSM_ALLOWED_HOSTS";

/// Environment variable holding the path of the guard's log file.
pub const ENV_LOG: &str = "BDSM_GUARD_LOG";

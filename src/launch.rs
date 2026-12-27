//! Starting the game with the guard and UE4SS inside it.

use std::collections::BTreeMap;
use std::ffi::OsString;
use std::path::PathBuf;

use thiserror::Error;

/// Everything needed to start one guarded process.
#[derive(Debug, Clone)]
pub struct LaunchPlan {
    /// Program to start.
    pub exe: PathBuf,
    /// Its command-line options.
    pub args: Vec<OsString>,
    /// Text placed before `args` exactly as it is, for programs that read their
    /// command line in their own way.
    pub raw_args: OsString,
    /// Environment variables added for this process only.
    pub env: BTreeMap<OsString, OsString>,
    /// Folder the program starts in.
    pub working_dir: PathBuf,
    /// The network guard. The program never runs without it.
    pub guard: PathBuf,
    /// Libraries loaded after the guard, in order.
    pub libraries: Vec<PathBuf>,
}

/// Errors from starting the game.
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum LaunchError {
    /// The program did not start.
    #[error("could not start {exe}")]
    Start {
        /// The program.
        exe: PathBuf,
        /// The underlying error.
        source: std::io::Error,
    },
    /// A step of loading a library failed.
    #[error("could not load {library} into the game: {step}")]
    Load {
        /// The library.
        library: PathBuf,
        /// The step that failed.
        step: &'static str,
        /// The underlying error.
        source: std::io::Error,
    },
    /// The library was refused by the game process.
    #[error("the game process could not load {0}")]
    Refused(PathBuf),
    /// The guard did not report that it is active.
    #[error("the network guard did not start, so the game was stopped (code {0:#x})")]
    GuardFailed(u32),
    /// The game can only be started from Windows or Proton.
    #[error("the game can only be started by the Windows build, on Windows or through Proton")]
    Unsupported,
}

#[cfg(windows)]
pub use windows::start;

/// Always fails, because the game is a Windows program.
///
/// # Errors
///
/// Returns [`LaunchError::Unsupported`].
#[cfg(not(windows))]
pub fn start(_plan: &LaunchPlan) -> Result<std::process::Child, LaunchError> {
    Err(LaunchError::Unsupported)
}

#[cfg(windows)]
mod windows {
    use std::ffi::{CString, OsStr, c_void};
    use std::io::Error;
    use std::os::windows::ffi::OsStrExt as _;
    use std::os::windows::io::{AsRawHandle as _, FromRawHandle as _, OwnedHandle};
    use std::os::windows::process::{ChildExt as _, CommandExt as _};
    use std::path::Path;
    use std::process::{Child, Command};
    use std::ptr::{null, null_mut};

    use bdsm_guard::{GUARD_READY, INIT_EXPORT};
    use windows_sys::Win32::Foundation::{
        FreeLibrary, HANDLE, HMODULE, INVALID_HANDLE_VALUE, WAIT_OBJECT_0,
    };
    use windows_sys::Win32::System::Diagnostics::Debug::WriteProcessMemory;
    use windows_sys::Win32::System::Diagnostics::ToolHelp::{
        CreateToolhelp32Snapshot, MODULEENTRY32W, Module32FirstW, Module32NextW, TH32CS_SNAPMODULE,
    };
    use windows_sys::Win32::System::LibraryLoader::{
        DONT_RESOLVE_DLL_REFERENCES, GetModuleHandleW, GetProcAddress, LoadLibraryExW,
    };
    use windows_sys::Win32::System::Memory::{
        MEM_COMMIT, MEM_RELEASE, MEM_RESERVE, PAGE_READWRITE, VirtualAllocEx, VirtualFreeEx,
    };
    use windows_sys::Win32::System::Threading::{
        CREATE_SUSPENDED, CreateRemoteThread, GetExitCodeThread, LPTHREAD_START_ROUTINE,
        ResumeThread, WaitForSingleObject,
    };
    use windows_sys::w;

    use super::{LaunchError, LaunchPlan};

    /// Longest wait for one library to load.
    const LOAD_TIMEOUT_MS: u32 = 30_000;

    /// Kills the process unless the launch finished.
    ///
    /// This is what keeps the game from ever running without the guard.
    struct Unfinished(Option<Child>);

    impl Unfinished {
        fn child(&self) -> &Child {
            self.0
                .as_ref()
                .expect("the child is only taken when finishing")
        }

        fn finish(mut self) -> Child {
            self.0
                .take()
                .expect("the child is only taken when finishing")
        }
    }

    impl Drop for Unfinished {
        fn drop(&mut self) {
            if let Some(child) = &mut self.0 {
                if let Err(error) = child.kill() {
                    tracing::error!(%error, "could not stop the unfinished game process");
                }
                // Reaping only frees the handle; the kill result was reported above.
                let _ = child.wait();
            }
        }
    }

    /// Starts the program paused, loads the guard and libraries, then lets it run.
    ///
    /// # Errors
    ///
    /// Returns [`LaunchError`] if any step fails. The process is killed first, so
    /// it never runs unguarded.
    pub fn start(plan: &LaunchPlan) -> Result<Child, LaunchError> {
        let child = Command::new(&plan.exe)
            .raw_arg(&plan.raw_args)
            .args(&plan.args)
            .envs(&plan.env)
            .current_dir(&plan.working_dir)
            .creation_flags(CREATE_SUSPENDED)
            .spawn()
            .map_err(|source| LaunchError::Start {
                exe: plan.exe.clone(),
                source,
            })?;
        let game = Unfinished(Some(child));
        let process: HANDLE = game.child().as_raw_handle();

        load_library(process, &plan.guard)?;
        start_guard(process, game.child().id(), &plan.guard)?;
        for library in &plan.libraries {
            load_library(process, library)?;
        }

        // SAFETY: the handle belongs to the child's main thread, which is alive.
        let previous = unsafe { ResumeThread(game.child().main_thread_handle().as_raw_handle()) };
        if previous == u32::MAX {
            return Err(LaunchError::Start {
                exe: plan.exe.clone(),
                source: Error::last_os_error(),
            });
        }
        Ok(game.finish())
    }

    /// Loads a DLL into the process by running `LoadLibraryW` there.
    fn load_library(process: HANDLE, library: &Path) -> Result<(), LaunchError> {
        let fail = |step| LaunchError::Load {
            library: library.to_owned(),
            step,
            source: Error::last_os_error(),
        };
        let path = wide(library.as_os_str());
        let size = path.len() * size_of::<u16>();

        // SAFETY: asks for new memory in the child; no existing memory is involved.
        let remote = unsafe {
            VirtualAllocEx(
                process,
                null(),
                size,
                MEM_COMMIT | MEM_RESERVE,
                PAGE_READWRITE,
            )
        };
        if remote.is_null() {
            return Err(fail("no memory for its path"));
        }
        let result = (|| {
            // SAFETY: `remote` has `size` bytes, and `path` is exactly that long.
            let written = unsafe {
                WriteProcessMemory(process, remote, path.as_ptr().cast(), size, null_mut())
            };
            if written == 0 {
                return Err(fail("its path could not be written"));
            }
            // SAFETY: kernel32 is loaded in every process, and both names are constants.
            let function = unsafe {
                GetProcAddress(
                    GetModuleHandleW(w!("kernel32.dll")),
                    c"LoadLibraryW".as_ptr().cast(),
                )
            };
            let function = function.ok_or_else(|| fail("LoadLibraryW was not found"))?;
            // SAFETY: LoadLibraryW takes one pointer and returns one value, like a thread
            // function. kernel32 has the same address in every process of a session.
            let code = unsafe { run_remote(process, function as *const c_void, remote) }
                .map_err(|_| fail("its loading thread failed"))?;
            if code == 0 {
                return Err(LaunchError::Refused(library.to_owned()));
            }
            Ok(())
        })();
        // SAFETY: `remote` came from VirtualAllocEx above and is no longer used. After a
        // timeout the caller kills the process, so a late read can't matter.
        unsafe { VirtualFreeEx(process, remote, 0, MEM_RELEASE) };
        result
    }

    /// Runs the guard's init function in the process and checks its answer.
    fn start_guard(process: HANDLE, id: u32, guard: &Path) -> Result<(), LaunchError> {
        let fail = |step| LaunchError::Load {
            library: guard.to_owned(),
            step,
            source: Error::last_os_error(),
        };
        let offset = export_offset(guard).ok_or_else(|| fail("its init function was not found"))?;
        let base = module_base(id, guard).ok_or_else(|| fail("it is not in the module list"))?;
        // SAFETY: the guard is loaded at `base`, and `offset` is its init function, which
        // has a thread function's signature and ignores its parameter.
        let code = unsafe { run_remote(process, base.wrapping_byte_add(offset), null()) }
            .map_err(|_| fail("its init thread failed"))?;
        if code == GUARD_READY {
            Ok(())
        } else {
            Err(LaunchError::GuardFailed(code))
        }
    }

    /// Runs a function on a new thread in the process and returns its exit code.
    ///
    /// # Safety
    ///
    /// `function` must be valid in that process, take at most one pointer and return
    /// a 32-bit value. `parameter` must be what it expects.
    unsafe fn run_remote(
        process: HANDLE,
        function: *const c_void,
        parameter: *const c_void,
    ) -> Result<u32, Error> {
        // SAFETY: the caller guarantees `function` works as a thread function.
        let routine =
            unsafe { std::mem::transmute::<*const c_void, LPTHREAD_START_ROUTINE>(function) };
        // SAFETY: the caller guarantees the function and parameter fit the process.
        let thread =
            unsafe { CreateRemoteThread(process, null(), 0, routine, parameter, 0, null_mut()) };
        if thread.is_null() {
            return Err(Error::last_os_error());
        }
        // SAFETY: the handle was just created and has no other owner.
        let thread = unsafe { OwnedHandle::from_raw_handle(thread) };
        // SAFETY: the handle is valid until the end of this function.
        if unsafe { WaitForSingleObject(thread.as_raw_handle(), LOAD_TIMEOUT_MS) } != WAIT_OBJECT_0
        {
            return Err(Error::other("timed out"));
        }
        let mut code = 0;
        // SAFETY: the handle is valid and `code` receives the result.
        if unsafe { GetExitCodeThread(thread.as_raw_handle(), &raw mut code) } == 0 {
            return Err(Error::last_os_error());
        }
        Ok(code)
    }

    /// Returns how far the init function is from the start of the guard DLL.
    fn export_offset(guard: &Path) -> Option<usize> {
        struct Library(HMODULE);
        impl Drop for Library {
            fn drop(&mut self) {
                // SAFETY: the handle came from LoadLibraryExW and is released once.
                unsafe { FreeLibrary(self.0) };
            }
        }
        let path = wide(guard.as_os_str());
        let name = CString::new(INIT_EXPORT).ok()?;
        // SAFETY: `path` is nul-terminated. The flag maps the DLL without running it.
        let module =
            unsafe { LoadLibraryExW(path.as_ptr(), null_mut(), DONT_RESOLVE_DLL_REFERENCES) };
        if module.is_null() {
            return None;
        }
        let library = Library(module);
        // SAFETY: the module is loaded and `name` is nul-terminated.
        let function = unsafe { GetProcAddress(library.0, name.as_ptr().cast()) }?;
        (function as usize).checked_sub(library.0 as usize)
    }

    /// Finds where a DLL is loaded in the process.
    fn module_base(process_id: u32, library: &Path) -> Option<*const c_void> {
        let wanted = library.file_name()?;
        // SAFETY: plain call that returns a new handle.
        let snapshot = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, process_id) };
        if snapshot == INVALID_HANDLE_VALUE {
            return None;
        }
        // SAFETY: the handle was just created and has no other owner.
        let snapshot = unsafe { OwnedHandle::from_raw_handle(snapshot) };
        // SAFETY: MODULEENTRY32W is plain data, for which all zeroes is valid.
        let mut entry: MODULEENTRY32W = unsafe { std::mem::zeroed() };
        entry.dwSize = size_of::<MODULEENTRY32W>() as u32;
        // SAFETY: the snapshot is valid and `entry` states its own size.
        let mut more = unsafe { Module32FirstW(snapshot.as_raw_handle(), &raw mut entry) };
        while more != 0 {
            let length = entry.szModule.iter().position(|&unit| unit == 0)?;
            let name = String::from_utf16_lossy(&entry.szModule[..length]);
            if wanted.eq_ignore_ascii_case(name) {
                return Some(entry.modBaseAddr.cast());
            }
            // SAFETY: as for Module32FirstW.
            more = unsafe { Module32NextW(snapshot.as_raw_handle(), &raw mut entry) };
        }
        None
    }

    fn wide(text: &OsStr) -> Vec<u16> {
        text.encode_wide().chain(Some(0)).collect()
    }
}

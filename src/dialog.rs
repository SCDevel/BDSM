//! Message boxes. Proton shows no console, so players need these.

/// Shows an error.
pub fn error(message: &str) {
    platform::error(message);
}

/// Asks a question, and returns whether the answer is yes.
#[must_use]
pub fn ask(question: &str) -> bool {
    platform::ask(question)
}

/// Asks to continue or cancel, and returns whether to continue.
#[must_use]
pub fn confirm(message: &str) -> bool {
    platform::confirm(message)
}

#[cfg(windows)]
mod platform {
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        IDOK, IDYES, MB_ICONERROR, MB_ICONQUESTION, MB_ICONWARNING, MB_OKCANCEL, MB_SETFOREGROUND,
        MB_YESNO, MESSAGEBOX_RESULT, MESSAGEBOX_STYLE, MessageBoxW,
    };
    use windows_sys::w;

    pub fn error(message: &str) {
        show(message, MB_ICONERROR);
    }

    pub fn ask(question: &str) -> bool {
        show(question, MB_YESNO | MB_ICONQUESTION) == IDYES
    }

    pub fn confirm(message: &str) -> bool {
        show(message, MB_OKCANCEL | MB_ICONWARNING) == IDOK
    }

    fn show(message: &str, style: MESSAGEBOX_STYLE) -> MESSAGEBOX_RESULT {
        let text: Vec<u16> = message.encode_utf16().chain(Some(0)).collect();
        // SAFETY: both strings are nul-terminated, and no owner window is needed.
        unsafe {
            MessageBoxW(
                std::ptr::null_mut(),
                text.as_ptr(),
                w!("BDSM"),
                style | MB_SETFOREGROUND,
            )
        }
    }
}

/// The terminal already shows the log, and the game can't start here anyway.
#[cfg(not(windows))]
mod platform {
    pub fn error(_message: &str) {}

    pub fn ask(_question: &str) -> bool {
        false
    }

    pub fn confirm(_message: &str) -> bool {
        true
    }
}

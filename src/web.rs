//! Downloads through Windows' own web library, which also uses the computer's
//! certificates and proxy settings.

use std::io;

#[cfg(windows)]
pub use windows::download;

/// Always fails, because BDSM only runs as a Windows program.
///
/// # Errors
///
/// Returns an error of kind [`io::ErrorKind::Unsupported`].
#[cfg(not(windows))]
pub fn download(_url: &str, _limit: u64, _sink: crate::fetch::Sink) -> io::Result<()> {
    Err(io::ErrorKind::Unsupported.into())
}

/// Downloads a file of at most `limit` bytes into memory.
///
/// # Errors
///
/// Like [`download`].
pub fn get(url: &str, limit: usize) -> io::Result<Vec<u8>> {
    let mut data = Vec::new();
    download(url, limit as u64, &mut |piece| {
        data.extend_from_slice(piece);
        Ok(())
    })?;
    Ok(data)
}

/// A web address split into the parts Windows asks for.
#[cfg_attr(not(windows), allow(dead_code))]
#[derive(Debug, PartialEq, Eq)]
struct Address<'a> {
    secure: bool,
    host: &'a str,
    port: u16,
    path: &'a str,
}

#[cfg_attr(not(windows), allow(dead_code))]
impl<'a> Address<'a> {
    fn parse(url: &'a str) -> io::Result<Self> {
        let bad = || io::Error::new(io::ErrorKind::InvalidInput, "not a web address");
        let (scheme, rest) = url.split_once("://").ok_or_else(bad)?;
        let secure = match scheme {
            "https" => true,
            "http" => false,
            _ => return Err(bad()),
        };
        let (server, path) = rest.split_at(rest.find('/').ok_or_else(bad)?);
        let (host, port) = match server.split_once(':') {
            Some((host, port)) => (host, port.parse().map_err(|_| bad())?),
            None => (server, if secure { 443 } else { 80 }),
        };
        if host.is_empty() {
            return Err(bad());
        }
        Ok(Self {
            secure,
            host,
            port,
            path,
        })
    }
}

#[cfg(windows)]
mod windows {
    use std::ffi::c_void;
    use std::io;
    use std::ptr::{null, null_mut};

    use windows_sys::Win32::Networking::WinHttp::{
        ERROR_WINHTTP_CANNOT_CONNECT, ERROR_WINHTTP_CONNECTION_ERROR,
        ERROR_WINHTTP_NAME_NOT_RESOLVED, ERROR_WINHTTP_SECURE_FAILURE, ERROR_WINHTTP_TIMEOUT,
        WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_FLAG_SECURE, WINHTTP_QUERY_FLAG_NUMBER,
        WINHTTP_QUERY_STATUS_CODE, WinHttpCloseHandle, WinHttpConnect, WinHttpOpen,
        WinHttpOpenRequest, WinHttpQueryHeaders, WinHttpReadData, WinHttpReceiveResponse,
        WinHttpSendRequest, WinHttpSetTimeouts,
    };
    use windows_sys::core::BOOL;
    use windows_sys::w;

    use super::Address;
    use crate::fetch::Sink;

    /// Longest wait for each step of a connection, in milliseconds.
    const TIMEOUT: i32 = 8_000;

    /// Windows doesn't know the texts of WinHTTP's own errors by itself, so the common
    /// ones are here.
    fn last_error() -> io::Error {
        let error = io::Error::last_os_error();
        let text = match error.raw_os_error().map(i32::cast_unsigned) {
            Some(ERROR_WINHTTP_NAME_NOT_RESOLVED) => {
                "the website was not found. Check the address and the internet connection"
            }
            Some(ERROR_WINHTTP_CANNOT_CONNECT | ERROR_WINHTTP_TIMEOUT) => {
                "the website did not respond"
            }
            Some(ERROR_WINHTTP_CONNECTION_ERROR) => "the connection was lost",
            Some(ERROR_WINHTTP_SECURE_FAILURE) => "the encrypted connection could not be made",
            Some(code @ 12_000..13_000) => {
                return io::Error::other(format!("network error {code}"));
            }
            _ => return error,
        };
        io::Error::other(text)
    }

    struct Handle(*mut c_void);

    impl Handle {
        fn new(handle: *mut c_void) -> io::Result<Self> {
            if handle.is_null() {
                Err(last_error())
            } else {
                Ok(Self(handle))
            }
        }
    }

    impl Drop for Handle {
        fn drop(&mut self) {
            // SAFETY: the handle came from WinHTTP and is closed only here.
            unsafe { WinHttpCloseHandle(self.0) };
        }
    }

    fn check(result: BOOL) -> io::Result<()> {
        if result == 0 {
            Err(last_error())
        } else {
            Ok(())
        }
    }

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain(Some(0)).collect()
    }

    /// Downloads a file of at most `limit` bytes, and passes it on in pieces.
    ///
    /// # Errors
    ///
    /// Returns an error if the server can't be reached, answers with anything
    /// but success, sends more than `limit` bytes, or if `sink` fails.
    pub fn download(url: &str, limit: u64, sink: Sink) -> io::Result<()> {
        let address = Address::parse(url)?;
        let (host, path) = (wide(address.host), wide(address.path));
        let agent = wide(concat!("BDSM/", env!("CARGO_PKG_VERSION")));

        // SAFETY: all texts are nul-terminated and outlive the calls. Handles are
        // checked, and closed in reverse order.
        let (_session, _connection, request) = unsafe {
            let session = Handle::new(WinHttpOpen(
                agent.as_ptr(),
                WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                null(),
                null(),
                0,
            ))?;
            check(WinHttpSetTimeouts(
                session.0, TIMEOUT, TIMEOUT, TIMEOUT, TIMEOUT,
            ))?;
            let connection =
                Handle::new(WinHttpConnect(session.0, host.as_ptr(), address.port, 0))?;
            let request = Handle::new(WinHttpOpenRequest(
                connection.0,
                w!("GET"),
                path.as_ptr(),
                null(),
                null(),
                null(),
                if address.secure {
                    WINHTTP_FLAG_SECURE
                } else {
                    0
                },
            ))?;
            check(WinHttpSendRequest(request.0, null(), 0, null(), 0, 0, 0))?;
            check(WinHttpReceiveResponse(request.0, null_mut()))?;
            (session, connection, request)
        };

        let mut status = 0_u32;
        let mut size = 4_u32;
        // SAFETY: `status` has the four bytes that `size` says.
        check(unsafe {
            WinHttpQueryHeaders(
                request.0,
                WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                null(),
                (&raw mut status).cast(),
                &raw mut size,
                null_mut(),
            )
        })?;
        if status != 200 {
            return Err(io::Error::other(format!(
                "the server answered with code {status}"
            )));
        }

        let mut total = 0;
        let mut buffer = [0_u8; 16 * 1024];
        loop {
            let mut read = 0_u32;
            // SAFETY: the buffer has the given length, and `read` outlives the call.
            check(unsafe {
                WinHttpReadData(
                    request.0,
                    buffer.as_mut_ptr().cast(),
                    buffer.len() as u32,
                    &raw mut read,
                )
            })?;
            if read == 0 {
                return Ok(());
            }
            total += u64::from(read);
            if total > limit {
                return Err(io::Error::other("the file is larger than expected"));
            }
            sink(&buffer[..read as usize])?;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses_are_split() {
        let address = Address::parse("https://api.github.com/repos/a/b?x=1").unwrap();
        assert_eq!(
            (address.secure, address.host, address.port, address.path),
            (true, "api.github.com", 443, "/repos/a/b?x=1")
        );
        assert_eq!(Address::parse("http://127.0.0.1:81/").unwrap().port, 81);
        for bad in [
            "",
            "github.com/",
            "ftp://a/",
            "https://a",
            "https:///x",
            "http://a:x/",
        ] {
            assert!(Address::parse(bad).is_err(), "{bad}");
        }
    }

    #[cfg(windows)]
    #[test]
    fn network_problems_are_named() {
        // The port is free again once the listener is gone, so nobody answers there.
        let port = std::net::TcpListener::bind("127.0.0.1:0")
            .and_then(|listener| listener.local_addr())
            .unwrap()
            .port();
        let error =
            download(&format!("http://127.0.0.1:{port}/"), 10, &mut |_| Ok(())).unwrap_err();
        assert_eq!(error.to_string(), "the website did not respond");
    }

    /// Answers one request with `answer`, and returns the address to ask.
    #[cfg(windows)]
    fn serve_once(answer: Vec<u8>) -> String {
        use std::io::{Read as _, Write as _};
        let server = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = server.local_addr().unwrap();
        std::thread::spawn(move || {
            let (mut stream, _) = server.accept().unwrap();
            let mut request = [0; 1024];
            let _ = stream.read(&mut request).unwrap();
            stream.write_all(&answer).unwrap();
        });
        format!("http://{address}/file")
    }

    #[cfg(windows)]
    #[test]
    fn files_are_downloaded_up_to_the_limit() {
        let body = vec![7_u8; 50_000];
        let header = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n", body.len());
        let mut answer = header.into_bytes();
        answer.extend_from_slice(&body);
        assert_eq!(get(&serve_once(answer.clone()), 50_000).unwrap(), body);
        assert!(get(&serve_once(answer), 49_999).is_err());
    }

    #[cfg(windows)]
    #[test]
    fn missing_files_are_errors() {
        let missing = b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n";
        assert!(get(&serve_once(missing.to_vec()), 100).is_err());
    }

    /// Needs the internet.
    #[cfg(windows)]
    #[test]
    #[ignore = "asks GitHub"]
    fn github_answers() {
        let page = get(crate::update::RELEASES, 4 << 20).unwrap();
        assert!(page.starts_with(b"["));
    }
}

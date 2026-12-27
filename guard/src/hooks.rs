//! Hooks that enforce the host policy inside the game process.

use std::collections::{HashMap, HashSet};
use std::ffi::{CStr, c_void};
use std::fs::{File, OpenOptions};
use std::io::Write as _;
use std::mem::{size_of, transmute};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::ptr::{null, null_mut};
use std::sync::{Mutex, OnceLock, PoisonError};

use minhook::{MH_STATUS, MinHook};
use windows_sys::Win32::Foundation::{ERROR_ACCESS_DENIED, SetLastError};
use windows_sys::Win32::Networking::WinSock as ws;
use windows_sys::Win32::Security::SECURITY_ATTRIBUTES;
use windows_sys::Win32::System::IO::OVERLAPPED;
use windows_sys::Win32::System::Threading::{PROCESS_INFORMATION, STARTUPINFOA, STARTUPINFOW};
use windows_sys::core::{BOOL, GUID, PCSTR, PCWSTR, PSTR, PWSTR};

use crate::policy::{HostPolicy, is_plain_address};
use crate::{ENV_ALLOWED_HOSTS, ENV_LOG, GUARD_READY};

type GetAddrInfoA =
    unsafe extern "system" fn(PCSTR, PCSTR, *const ws::ADDRINFOA, *mut *mut ws::ADDRINFOA) -> i32;
type GetAddrInfoW =
    unsafe extern "system" fn(PCWSTR, PCWSTR, *const ws::ADDRINFOW, *mut *mut ws::ADDRINFOW) -> i32;
type GetAddrInfoExW = unsafe extern "system" fn(
    PCWSTR,
    PCWSTR,
    u32,
    *const GUID,
    *const ws::ADDRINFOEXW,
    *mut *mut ws::ADDRINFOEXW,
    *const ws::TIMEVAL,
    *const OVERLAPPED,
    ws::LPLOOKUPSERVICE_COMPLETION_ROUTINE,
    *mut windows_sys::Win32::Foundation::HANDLE,
) -> i32;
type GetHostByName = unsafe extern "system" fn(PCSTR) -> *mut ws::HOSTENT;
type Connect = unsafe extern "system" fn(ws::SOCKET, *const ws::SOCKADDR, i32) -> i32;
type WsaConnect = unsafe extern "system" fn(
    ws::SOCKET,
    *const ws::SOCKADDR,
    i32,
    *const ws::WSABUF,
    *mut ws::WSABUF,
    *const ws::QOS,
    *const ws::QOS,
) -> i32;
type ConnectEx = unsafe extern "system" fn(
    ws::SOCKET,
    *const ws::SOCKADDR,
    i32,
    *const c_void,
    u32,
    *mut u32,
    *mut OVERLAPPED,
) -> BOOL;

type Listen = unsafe extern "system" fn(ws::SOCKET, i32) -> i32;

/// Unhooked versions of the functions the guard replaces.
struct Originals {
    getaddrinfo: GetAddrInfoA,
    get_addr_info_w: GetAddrInfoW,
    get_addr_info_ex_w: GetAddrInfoExW,
    gethostbyname: GetHostByName,
    connect: Connect,
    wsa_connect: WsaConnect,
    connect_ex: ConnectEx,
    listen: Listen,
}

/// An unfinished `GetAddrInfoExW` call that ends in a completion routine.
struct PendingLookup {
    host: String,
    /// Address of the caller's result pointer.
    result: usize,
    completion: ws::LPLOOKUPSERVICE_COMPLETION_ROUTINE,
}

struct Guard {
    policy: HostPolicy,
    /// This computer's name, which programs look up to list local addresses.
    own_name: String,
    /// Addresses returned by allowed lookups. TCP may only go to these.
    resolved: Mutex<HashSet<IpAddr>>,
    /// TCP ports this process listens on. Some libraries connect to themselves.
    own_ports: Mutex<HashSet<u16>>,
    /// Unfinished lookups by the address of their `OVERLAPPED`.
    pending: Mutex<HashMap<usize, PendingLookup>>,
    log: Log,
    originals: Originals,
}

static GUARD: OnceLock<Guard> = OnceLock::new();

/// Writes each distinct event once, so retries can't fill the disk.
struct Log {
    file: Mutex<(File, HashSet<String>)>,
}

impl Log {
    fn open() -> Result<Self, String> {
        let path = std::env::var_os(ENV_LOG).ok_or("the log path is not set")?;
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .open(&path)
            .map_err(|error| error.to_string())?;
        Ok(Self {
            file: Mutex::new((file, HashSet::new())),
        })
    }

    fn event(&self, line: String) {
        let mut guard = lock(&self.file);
        let (file, seen) = &mut *guard;
        if !seen.contains(&line) {
            // A failed log write must not change what the guard blocks.
            let _ = writeln!(file, "{line}");
            seen.insert(line);
        }
    }
}

impl Guard {
    fn allows_lookup(&self, host: &str) -> bool {
        let allowed = host.is_empty()
            || host.eq_ignore_ascii_case(&self.own_name)
            || self.policy.allows(host);
        let verdict = if allowed { "allowed" } else { "blocked" };
        self.log.event(format!("{verdict} lookup {host}"));
        allowed
    }

    /// Allows TCP to the addresses found for `host`.
    ///
    /// Only names from the policy count. This computer's own addresses and plain
    /// addresses could otherwise open a way to any server or a local proxy.
    fn remember(&self, host: &str, addresses: impl IntoIterator<Item = SocketAddr>) {
        if host.is_empty()
            || host.eq_ignore_ascii_case(&self.own_name)
            || host.eq_ignore_ascii_case("localhost")
            || is_plain_address(host)
        {
            return;
        }
        lock(&self.resolved).extend(addresses.into_iter().map(|address| address.ip()));
    }

    /// Returns whether `socket` may connect to the address at `name`.
    ///
    /// # Safety
    ///
    /// `name` must be null or point to a socket address of `length` bytes.
    unsafe fn allows_connect(
        &self,
        socket: ws::SOCKET,
        name: *const ws::SOCKADDR,
        length: i32,
    ) -> bool {
        if !is_tcp(socket) {
            return true;
        }
        // SAFETY: the caller guarantees `name` and `length` describe an address.
        let Some(address) = (unsafe { read_address(name, length) }) else {
            // Not IP, for example a local AF_UNIX socket.
            return true;
        };
        let ip = address.ip();
        // A proxy on this computer would forward to any server, so other
        // programs' ports are off limits.
        let allowed = if ip.is_loopback() || ip.is_unspecified() {
            lock(&self.own_ports).contains(&address.port())
        } else {
            lock(&self.resolved).contains(&ip)
        };
        if !allowed {
            self.log.event(format!("blocked tcp {ip}"));
        }
        allowed
    }
}

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Installs every hook. BDSM runs this on its own thread before the game starts.
///
/// Returns [`GUARD_READY`] on success and `0` on any failure.
#[unsafe(no_mangle)]
pub extern "system" fn bdsm_guard_init(_parameter: *mut c_void) -> u32 {
    let log = match Log::open() {
        Ok(log) => log,
        Err(_) => return 0,
    };
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| install(log)));
    match result {
        Ok(Ok(())) => GUARD_READY,
        Ok(Err(_)) | Err(_) => 0,
    }
}

fn install(log: Log) -> Result<(), String> {
    let fail = |log: &Log, reason: String| {
        log.event(format!("guard failed: {reason}"));
        reason
    };
    let list = std::env::var(ENV_ALLOWED_HOSTS).unwrap_or_default();
    let policy = HostPolicy::from_list(&list).map_err(|error| fail(&log, error.to_string()))?;
    start_winsock().map_err(|error| fail(&log, error))?;
    let own_name = computer_name();
    let connect_ex = find_connect_ex().map_err(|error| fail(&log, error))?;
    let originals = create_hooks(connect_ex)
        .map_err(|status| fail(&log, format!("could not create hooks: {status:?}")))?;

    let guard = Guard {
        policy,
        own_name,
        resolved: Mutex::new(HashSet::new()),
        own_ports: Mutex::new(HashSet::new()),
        pending: Mutex::new(HashMap::new()),
        log,
        originals,
    };
    if GUARD.set(guard).is_err() {
        return Err("the guard is already installed".to_owned());
    }
    // SAFETY: all hooks were created above, and `GUARD` is set before any runs.
    unsafe { MinHook::enable_all_hooks() }
        .map_err(|status| format!("could not enable hooks: {status:?}"))?;
    if let Some(guard) = GUARD.get() {
        guard.log.event("guard ready".to_owned());
    }
    Ok(())
}

fn create_hooks(connect_ex: *mut c_void) -> Result<Originals, MH_STATUS> {
    let hook = |name: &str, detour: *mut c_void| {
        // SAFETY: each detour below has the same signature as the function it replaces.
        unsafe { MinHook::create_hook_api("ws2_32.dll", name, detour) }
    };
    let getaddrinfo = hook("getaddrinfo", on_getaddrinfo as *mut c_void)?;
    let get_addr_info_w = hook("GetAddrInfoW", on_get_addr_info_w as *mut c_void)?;
    let get_addr_info_ex_w = hook("GetAddrInfoExW", on_get_addr_info_ex_w as *mut c_void)?;
    let gethostbyname = hook("gethostbyname", on_gethostbyname as *mut c_void)?;
    let connect = hook("connect", on_connect as *mut c_void)?;
    let wsa_connect = hook("WSAConnect", on_wsa_connect as *mut c_void)?;
    // SAFETY: `connect_ex` is the live ConnectEx pointer and the detour matches it.
    let connect_ex = unsafe { MinHook::create_hook(connect_ex, on_connect_ex as *mut c_void) }?;
    let listen = hook("listen", on_listen as *mut c_void)?;
    for (name, detour) in [
        ("CreateProcessA", on_create_process_a as *mut c_void),
        ("CreateProcessW", on_create_process_w as *mut c_void),
    ] {
        // SAFETY: each detour has the same signature as the function it replaces.
        // The originals are not kept, because they are never called.
        unsafe { MinHook::create_hook_api("kernelbase.dll", name, detour) }?;
    }

    // SAFETY: MinHook returned a trampoline for each function, which has that
    // function's own signature.
    Ok(unsafe {
        Originals {
            getaddrinfo: transmute::<*mut c_void, GetAddrInfoA>(getaddrinfo),
            get_addr_info_w: transmute::<*mut c_void, GetAddrInfoW>(get_addr_info_w),
            get_addr_info_ex_w: transmute::<*mut c_void, GetAddrInfoExW>(get_addr_info_ex_w),
            gethostbyname: transmute::<*mut c_void, GetHostByName>(gethostbyname),
            connect: transmute::<*mut c_void, Connect>(connect),
            wsa_connect: transmute::<*mut c_void, WsaConnect>(wsa_connect),
            connect_ex: transmute::<*mut c_void, ConnectEx>(connect_ex),
            listen: transmute::<*mut c_void, Listen>(listen),
        }
    })
}

fn start_winsock() -> Result<(), String> {
    const VERSION_2_2: u16 = 0x0202;
    // SAFETY: WSADATA is plain data, for which all zeroes is a valid value.
    let mut data: ws::WSADATA = unsafe { std::mem::zeroed() };
    // SAFETY: `data` is a valid place for Winsock to write to.
    match unsafe { ws::WSAStartup(VERSION_2_2, &raw mut data) } {
        0 => Ok(()),
        code => Err(format!("winsock did not start (error {code})")),
    }
}

fn computer_name() -> String {
    let mut buffer = [0_u8; 256];
    // SAFETY: the pointer and length describe `buffer`; 256 is a small constant.
    let status = unsafe { ws::gethostname(buffer.as_mut_ptr(), buffer.len() as i32) };
    if status != 0 {
        return String::new();
    }
    CStr::from_bytes_until_nul(&buffer)
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// Asks Winsock for `ConnectEx`, which is not a normal export.
fn find_connect_ex() -> Result<*mut c_void, String> {
    // SAFETY: plain call without pointers.
    let socket = unsafe { ws::socket(i32::from(ws::AF_INET), ws::SOCK_STREAM, 0) };
    if socket == ws::INVALID_SOCKET {
        return Err("could not create a socket to find ConnectEx".to_owned());
    }
    let id = ws::WSAID_CONNECTEX;
    let mut function: *mut c_void = null_mut();
    let mut written = 0_u32;
    // SAFETY: the input is a GUID and the output is one pointer, with matching
    // sizes. No overlapped I/O is used.
    let status = unsafe {
        ws::WSAIoctl(
            socket,
            ws::SIO_GET_EXTENSION_FUNCTION_POINTER,
            (&raw const id).cast(),
            size_of::<GUID>() as u32,
            (&raw mut function).cast(),
            size_of::<*mut c_void>() as u32,
            &raw mut written,
            null_mut(),
            None,
        )
    };
    // SAFETY: `socket` was created above and is not used again.
    unsafe { ws::closesocket(socket) };
    if status != 0 || function.is_null() {
        return Err("Winsock did not provide ConnectEx".to_owned());
    }
    Ok(function)
}

fn is_tcp(socket: ws::SOCKET) -> bool {
    let mut kind = 0_i32;
    let mut length = size_of::<i32>() as i32;
    // SAFETY: the option is an i32 and `length` states that size.
    let status = unsafe {
        ws::getsockopt(
            socket,
            ws::SOL_SOCKET,
            ws::SO_TYPE,
            (&raw mut kind).cast(),
            &raw mut length,
        )
    };
    // An unknown socket is treated as TCP, so it is checked rather than let through.
    status != 0 || kind == ws::SOCK_STREAM
}

/// Reads an IPv4 or IPv6 address and port.
///
/// Winsock implementations may pack these structs, so they are read unaligned.
///
/// # Safety
///
/// `name` must be null or point to a socket address of `length` bytes.
unsafe fn read_address(name: *const ws::SOCKADDR, length: i32) -> Option<SocketAddr> {
    let length = usize::try_from(length).ok()?;
    if name.is_null() || length < size_of::<ws::SOCKADDR>() {
        return None;
    }
    // SAFETY: `name` holds at least a SOCKADDR, as checked above.
    let family = unsafe { name.read_unaligned() }.sa_family;
    if family == ws::AF_INET && length >= size_of::<ws::SOCKADDR_IN>() {
        // SAFETY: the family and length say this is a SOCKADDR_IN.
        let address = unsafe { name.cast::<ws::SOCKADDR_IN>().read_unaligned() };
        // SAFETY: every bit pattern is a valid u32 address.
        let raw = unsafe { address.sin_addr.S_un.S_addr };
        let ip = IpAddr::V4(Ipv4Addr::from(raw.to_ne_bytes()));
        return Some(SocketAddr::new(ip, u16::from_be(address.sin_port)));
    }
    if family == ws::AF_INET6 && length >= size_of::<ws::SOCKADDR_IN6>() {
        // SAFETY: the family and length say this is a SOCKADDR_IN6.
        let address = unsafe { name.cast::<ws::SOCKADDR_IN6>().read_unaligned() };
        // SAFETY: every bit pattern is a valid byte array.
        let raw = unsafe { address.sin6_addr.u.Byte };
        let ip = IpAddr::V6(Ipv6Addr::from(raw)).to_canonical();
        return Some(SocketAddr::new(ip, u16::from_be(address.sin6_port)));
    }
    None
}

/// # Safety
///
/// `text` must be null or a nul-terminated string.
unsafe fn read_ansi(text: PCSTR) -> String {
    if text.is_null() {
        return String::new();
    }
    // SAFETY: the caller guarantees a nul-terminated string.
    let text = unsafe { CStr::from_ptr(text.cast()) };
    text.to_string_lossy().into_owned()
}

/// # Safety
///
/// `text` must be null or a nul-terminated UTF-16 string.
unsafe fn read_wide(text: PCWSTR) -> String {
    if text.is_null() {
        return String::new();
    }
    let mut length = 0;
    // SAFETY: the string is nul-terminated, so reading stops inside it.
    while unsafe { *text.add(length) } != 0 {
        length += 1;
    }
    // SAFETY: the loop found `length` readable units before the nul.
    String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(text, length) })
}

/// Reports a failed lookup both ways callers check for it.
fn host_not_found() -> i32 {
    // SAFETY: sets this thread's error code only.
    unsafe { ws::WSASetLastError(ws::WSAHOST_NOT_FOUND) };
    ws::WSAHOST_NOT_FOUND
}

unsafe extern "system" fn on_getaddrinfo(
    node: PCSTR,
    service: PCSTR,
    hints: *const ws::ADDRINFOA,
    result: *mut *mut ws::ADDRINFOA,
) -> i32 {
    let Some(guard) = GUARD.get() else {
        return host_not_found();
    };
    // SAFETY: Winsock requires `node` to be null or nul-terminated.
    let host = unsafe { read_ansi(node) };
    if !guard.allows_lookup(&host) {
        return host_not_found();
    }
    // SAFETY: the caller's own arguments are passed on unchanged.
    let status = unsafe { (guard.originals.getaddrinfo)(node, service, hints, result) };
    if status == 0 && !result.is_null() {
        // SAFETY: on success `result` holds a valid list.
        let mut entry = unsafe { *result };
        while !entry.is_null() {
            // SAFETY: `entry` is a valid list element, though maybe not an aligned one.
            let info = unsafe { entry.read_unaligned() };
            // SAFETY: the element's address and length belong together.
            guard.remember(&host, unsafe {
                read_address(info.ai_addr, info.ai_addrlen as i32)
            });
            entry = info.ai_next;
        }
    }
    status
}

unsafe extern "system" fn on_get_addr_info_w(
    node: PCWSTR,
    service: PCWSTR,
    hints: *const ws::ADDRINFOW,
    result: *mut *mut ws::ADDRINFOW,
) -> i32 {
    let Some(guard) = GUARD.get() else {
        return host_not_found();
    };
    // SAFETY: Winsock requires `node` to be null or nul-terminated.
    let host = unsafe { read_wide(node) };
    if !guard.allows_lookup(&host) {
        return host_not_found();
    }
    // SAFETY: the caller's own arguments are passed on unchanged.
    let status = unsafe { (guard.originals.get_addr_info_w)(node, service, hints, result) };
    if status == 0 && !result.is_null() {
        // SAFETY: on success `result` holds a valid list.
        unsafe { remember_wide(guard, &host, *result) };
    }
    status
}

/// # Safety
///
/// `entry` must be null or the start of a valid address list.
unsafe fn remember_wide(guard: &Guard, host: &str, mut entry: *const ws::ADDRINFOW) {
    while !entry.is_null() {
        // SAFETY: `entry` is a valid list element, though maybe not an aligned one.
        let info = unsafe { entry.read_unaligned() };
        // SAFETY: the element's address and length belong together.
        guard.remember(host, unsafe {
            read_address(info.ai_addr, info.ai_addrlen as i32)
        });
        entry = info.ai_next;
    }
}

unsafe extern "system" fn on_get_addr_info_ex_w(
    node: PCWSTR,
    service: PCWSTR,
    namespace: u32,
    provider: *const GUID,
    hints: *const ws::ADDRINFOEXW,
    result: *mut *mut ws::ADDRINFOEXW,
    timeout: *const ws::TIMEVAL,
    overlapped: *const OVERLAPPED,
    completion: ws::LPLOOKUPSERVICE_COMPLETION_ROUTINE,
    handle: *mut windows_sys::Win32::Foundation::HANDLE,
) -> i32 {
    let Some(guard) = GUARD.get() else {
        return host_not_found();
    };
    // SAFETY: Winsock requires `node` to be null or nul-terminated.
    let host = unsafe { read_wide(node) };
    if !guard.allows_lookup(&host) {
        return host_not_found();
    }
    if !overlapped.is_null() && completion.is_none() {
        // The caller waits on an event and may read the result unseen, so the
        // addresses are looked up here first.
        let mut list: *mut ws::ADDRINFOW = null_mut();
        // SAFETY: `node` is a valid string and `list` receives the result.
        let status =
            unsafe { (guard.originals.get_addr_info_w)(node, null(), null(), &raw mut list) };
        if status == 0 {
            // SAFETY: the successful call filled `list`, which is freed once.
            unsafe {
                remember_wide(guard, &host, list);
                ws::FreeAddrInfoW(list);
            }
        }
    }
    let wrapped: ws::LPLOOKUPSERVICE_COMPLETION_ROUTINE = if completion.is_some() {
        let lookup = PendingLookup {
            host: host.clone(),
            result: result as usize,
            completion,
        };
        lock(&guard.pending).insert(overlapped as usize, lookup);
        Some(on_lookup_done)
    } else {
        None
    };
    // SAFETY: the caller's own arguments are passed on. The replaced completion
    // routine calls the caller's own one.
    let status = unsafe {
        (guard.originals.get_addr_info_ex_w)(
            node, service, namespace, provider, hints, result, timeout, overlapped, wrapped, handle,
        )
    };
    if status != ws::WSA_IO_PENDING {
        // Finished at once, so the completion routine won't run.
        lock(&guard.pending).remove(&(overlapped as usize));
        if status == 0 && !result.is_null() {
            // SAFETY: on success `result` holds a valid list.
            unsafe { remember_wide_ex(guard, &host, *result) };
        }
    }
    status
}

/// Records the addresses of a finished lookup, then tells the caller.
unsafe extern "system" fn on_lookup_done(error: u32, bytes: u32, overlapped: *const OVERLAPPED) {
    let Some(guard) = GUARD.get() else { return };
    let Some(lookup) = lock(&guard.pending).remove(&(overlapped as usize)) else {
        return;
    };
    let result = lookup.result as *const *mut ws::ADDRINFOEXW;
    if error == 0 && !result.is_null() {
        // SAFETY: the caller keeps its result pointer valid until its completion
        // routine runs, and success means it holds a valid list.
        unsafe { remember_wide_ex(guard, &lookup.host, *result) };
    }
    if let Some(completion) = lookup.completion {
        // SAFETY: this is the caller's own routine with the arguments meant for it.
        unsafe { completion(error, bytes, overlapped) };
    }
}

/// # Safety
///
/// `entry` must be null or the start of a valid address list.
unsafe fn remember_wide_ex(guard: &Guard, host: &str, mut entry: *const ws::ADDRINFOEXW) {
    while !entry.is_null() {
        // SAFETY: `entry` is a valid list element, though maybe not an aligned one.
        let info = unsafe { entry.read_unaligned() };
        // SAFETY: the element's address and length belong together.
        guard.remember(host, unsafe {
            read_address(info.ai_addr, info.ai_addrlen as i32)
        });
        entry = info.ai_next;
    }
}

unsafe extern "system" fn on_gethostbyname(name: PCSTR) -> *mut ws::HOSTENT {
    let Some(guard) = GUARD.get() else {
        host_not_found();
        return null_mut();
    };
    // SAFETY: Winsock requires `name` to be null or nul-terminated.
    let host = unsafe { read_ansi(name) };
    if !guard.allows_lookup(&host) {
        host_not_found();
        return null_mut();
    }
    // SAFETY: the caller's own argument is passed on unchanged.
    let entry = unsafe { (guard.originals.gethostbyname)(name) };
    if entry.is_null() {
        return entry;
    }
    // SAFETY: a non-null result is a valid HOSTENT, though maybe not an aligned one.
    let found = unsafe { entry.read_unaligned() };
    if found.h_length == 4 && !found.h_addr_list.is_null() {
        let mut next = found.h_addr_list;
        loop {
            // SAFETY: `h_addr_list` is an array of pointers that ends with null, and
            // the loop stops there.
            let address = unsafe { next.read_unaligned() };
            if address.is_null() {
                break;
            }
            // SAFETY: `h_length` says each entry is 4 bytes; byte arrays need no alignment.
            let ip = IpAddr::from(unsafe { address.cast::<[u8; 4]>().read() });
            guard.remember(&host, [SocketAddr::new(ip, 0)]);
            // SAFETY: the end marker has not been reached yet.
            next = unsafe { next.add(1) };
        }
    }
    entry
}

/// Marks a connection as refused for the calling thread.
fn refuse() {
    // SAFETY: sets this thread's error code only.
    unsafe { ws::WSASetLastError(ws::WSAEACCES) };
}

unsafe extern "system" fn on_connect(
    socket: ws::SOCKET,
    name: *const ws::SOCKADDR,
    length: i32,
) -> i32 {
    match GUARD.get() {
        // SAFETY: Winsock requires `name` and `length` to describe an address.
        Some(guard) if unsafe { guard.allows_connect(socket, name, length) } => {
            // SAFETY: the caller's own arguments are passed on unchanged.
            unsafe { (guard.originals.connect)(socket, name, length) }
        }
        _ => {
            refuse();
            ws::SOCKET_ERROR
        }
    }
}

unsafe extern "system" fn on_wsa_connect(
    socket: ws::SOCKET,
    name: *const ws::SOCKADDR,
    length: i32,
    caller_data: *const ws::WSABUF,
    callee_data: *mut ws::WSABUF,
    socket_qos: *const ws::QOS,
    group_qos: *const ws::QOS,
) -> i32 {
    match GUARD.get() {
        // SAFETY: Winsock requires `name` and `length` to describe an address.
        Some(guard) if unsafe { guard.allows_connect(socket, name, length) } => {
            // SAFETY: the caller's own arguments are passed on unchanged.
            unsafe {
                (guard.originals.wsa_connect)(
                    socket,
                    name,
                    length,
                    caller_data,
                    callee_data,
                    socket_qos,
                    group_qos,
                )
            }
        }
        _ => {
            refuse();
            ws::SOCKET_ERROR
        }
    }
}

unsafe extern "system" fn on_connect_ex(
    socket: ws::SOCKET,
    name: *const ws::SOCKADDR,
    length: i32,
    send_buffer: *const c_void,
    send_length: u32,
    sent: *mut u32,
    overlapped: *mut OVERLAPPED,
) -> BOOL {
    match GUARD.get() {
        // SAFETY: Winsock requires `name` and `length` to describe an address.
        Some(guard) if unsafe { guard.allows_connect(socket, name, length) } => {
            // SAFETY: the caller's own arguments are passed on unchanged.
            unsafe {
                (guard.originals.connect_ex)(
                    socket,
                    name,
                    length,
                    send_buffer,
                    send_length,
                    sent,
                    overlapped,
                )
            }
        }
        _ => {
            refuse();
            0
        }
    }
}

unsafe extern "system" fn on_listen(socket: ws::SOCKET, backlog: i32) -> i32 {
    let Some(guard) = GUARD.get() else {
        refuse();
        return ws::SOCKET_ERROR;
    };
    // SAFETY: the caller's own arguments are passed on unchanged.
    let status = unsafe { (guard.originals.listen)(socket, backlog) };
    if status == 0 {
        // SAFETY: SOCKADDR_STORAGE is plain data, for which all zeroes is valid.
        let mut address: ws::SOCKADDR_STORAGE = unsafe { std::mem::zeroed() };
        let mut length = size_of::<ws::SOCKADDR_STORAGE>() as i32;
        let name = (&raw mut address).cast::<ws::SOCKADDR>();
        // SAFETY: `name` points to `length` writable bytes, which is enough for
        // any address, and `read_address` gets the length that was written.
        let bound = unsafe {
            if ws::getsockname(socket, name, &raw mut length) == 0 {
                read_address(name, length)
            } else {
                None
            }
        };
        if let Some(bound) = bound {
            lock(&guard.own_ports).insert(bound.port());
        }
    }
    status
}

/// Refuses to start another program, because it would run without the guard.
fn refuse_program(name: &str, command: &str) -> BOOL {
    if let Some(guard) = GUARD.get() {
        guard.log.event(format!("blocked program {name}{command}"));
    }
    // SAFETY: sets this thread's error code only.
    unsafe { SetLastError(ERROR_ACCESS_DENIED) };
    0
}

unsafe extern "system" fn on_create_process_a(
    name: PCSTR,
    command: PSTR,
    _process: *const SECURITY_ATTRIBUTES,
    _thread: *const SECURITY_ATTRIBUTES,
    _inherit: BOOL,
    _flags: u32,
    _environment: *const c_void,
    _folder: PCSTR,
    _startup: *const STARTUPINFOA,
    _information: *mut PROCESS_INFORMATION,
) -> BOOL {
    // SAFETY: Windows requires both to be null or nul-terminated.
    unsafe { refuse_program(&read_ansi(name), &read_ansi(command)) }
}

unsafe extern "system" fn on_create_process_w(
    name: PCWSTR,
    command: PWSTR,
    _process: *const SECURITY_ATTRIBUTES,
    _thread: *const SECURITY_ATTRIBUTES,
    _inherit: BOOL,
    _flags: u32,
    _environment: *const c_void,
    _folder: PCWSTR,
    _startup: *const STARTUPINFOW,
    _information: *mut PROCESS_INFORMATION,
) -> BOOL {
    // SAFETY: Windows requires both to be null or nul-terminated.
    unsafe { refuse_program(&read_wide(name), &read_wide(command)) }
}

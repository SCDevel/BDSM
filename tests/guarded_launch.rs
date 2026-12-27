//! Starts this test program itself through BDSM's launcher, in place of the game.
//!
//! Run through Wine or on Windows, after building the guard DLL.
#![cfg(windows)]

use std::collections::BTreeMap;
use std::net::{TcpListener, TcpStream, ToSocketAddrs as _, UdpSocket};
use std::path::{Path, PathBuf};
use std::time::Duration;

use bdsm::launch::{LaunchError, LaunchPlan, start};

const REPORT: &str = "BDSM_TEST_REPORT";
/// Port of a listener in another process, like a proxy on the player's computer.
const OTHER_PORT: &str = "BDSM_TEST_OTHER_PORT";
const PROGRAM_DENIED: i32 = 5;
const ACCESS_DENIED: i32 = 10013;
const HOST_NOT_FOUND: i32 = 11001;

fn guard_dll() -> PathBuf {
    let exe = std::env::current_exe().unwrap();
    exe.ancestors()
        .skip(1)
        .take(5)
        .map(|folder| folder.join(bdsm_guard::DLL_NAME))
        .find(|path| path.is_file())
        .expect("build the guard first: cargo xwin build -p bdsm-guard")
}

/// Plans a run of one of the `probe_*` functions below.
fn plan(probe: &str, folder: &Path, allowed_hosts: &str) -> LaunchPlan {
    LaunchPlan {
        exe: std::env::current_exe().unwrap(),
        args: ["--exact", probe, "--ignored", "--nocapture"]
            .map(Into::into)
            .into(),
        raw_args: "".into(),
        env: BTreeMap::from([
            (REPORT.into(), folder.join("report.txt").into()),
            (bdsm_guard::ENV_ALLOWED_HOSTS.into(), allowed_hosts.into()),
            (bdsm_guard::ENV_LOG.into(), folder.join("guard.log").into()),
        ]),
        working_dir: folder.to_owned(),
        guard: guard_dll(),
        libraries: Vec::new(),
    }
}

fn run(plan: &LaunchPlan, folder: &Path) -> (String, String) {
    let status = start(plan).unwrap().wait().unwrap();
    assert!(status.success());
    let read = |name| std::fs::read_to_string(folder.join(name)).unwrap();
    (read("report.txt"), read("guard.log"))
}

fn lookup(host: &str) -> String {
    match (host, 443).to_socket_addrs() {
        Ok(_) => "ok".to_owned(),
        Err(error) => format!("{:?}", error.raw_os_error()),
    }
}

/// Looks up a plain IP address through Winsock; Rust's own lookup skips that.
fn lookup_address(address: &str) -> String {
    let address = std::ffi::CString::new(address).unwrap();
    let mut list = std::ptr::null_mut();
    // SAFETY: the name is nul-terminated, no hints are given, and `list` receives
    // a result that is deliberately leaked in this short-lived process.
    let status = unsafe {
        windows_sys::Win32::Networking::WinSock::getaddrinfo(
            address.as_ptr().cast(),
            std::ptr::null(),
            std::ptr::null(),
            &raw mut list,
        )
    };
    status.to_string()
}

fn connect(address: &str) -> String {
    let address = address.parse().unwrap();
    match TcpStream::connect_timeout(&address, Duration::from_secs(5)) {
        Ok(_) => "ok".to_owned(),
        Err(error) => format!("{:?}", error.raw_os_error()),
    }
}

fn report(lines: &[(&str, String)]) {
    let Some(path) = std::env::var_os(REPORT) else {
        return;
    };
    let text: String = lines
        .iter()
        .map(|(name, value)| format!("{name}={value}\n"))
        .collect();
    std::fs::write(path, text).unwrap();
}

#[test]
#[ignore = "started by the tests below"]
fn probe_offline() {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let local = listener.local_addr().unwrap().to_string();
    let udp = UdpSocket::bind("127.0.0.1:0").unwrap();
    let udp_result = udp.connect("192.0.2.1:7777");
    let other = std::env::var(OTHER_PORT).unwrap_or_else(|_| "9".to_owned());
    let child = std::process::Command::new("cmd").arg("/c").spawn();
    report(&[
        ("tcp_other_program", connect(&format!("127.0.0.1:{other}"))),
        (
            "child",
            format!("{:?}", child.err().and_then(|e| e.raw_os_error())),
        ),
        ("unlisted", lookup("example.com")),
        ("epic", lookup("api.epicgames.dev")),
        ("localhost", lookup("localhost")),
        ("tcp_direct", connect("192.0.2.1:443")),
        ("address_lookup", lookup_address("192.0.2.2")),
        ("tcp_after_lookup", connect("192.0.2.2:443")),
        ("dotted_lookup", lookup_address("192.0.2.3.")),
        ("tcp_after_dotted", connect("192.0.2.3:443")),
        ("tcp_loopback", connect(&local)),
        (
            "udp_denied",
            (udp_result.err().and_then(|e| e.raw_os_error()) == Some(ACCESS_DENIED)).to_string(),
        ),
    ]);
}

#[test]
#[ignore = "started by the test below"]
fn probe_online() {
    let steam = ("store.steampowered.com", 443).to_socket_addrs();
    let address = steam
        .ok()
        .and_then(|mut list| list.next())
        .map(|a| a.to_string());
    report(&[
        ("steam_lookup", address.is_some().to_string()),
        (
            "steam_tcp",
            address.map(|a| connect(&a)).unwrap_or_default(),
        ),
        ("listed", lookup("example.com")),
    ]);
}

#[test]
fn unlisted_hosts_and_direct_tcp_are_blocked() {
    let folder = tempfile::tempdir().unwrap();
    let proxy = TcpListener::bind("127.0.0.1:0").unwrap();
    let mut plan = plan("probe_offline", folder.path(), "");
    let port = proxy.local_addr().unwrap().port().to_string();
    plan.env.insert(OTHER_PORT.into(), port.into());
    let (report, log) = run(&plan, folder.path());

    let blocked = format!("Some({HOST_NOT_FOUND})");
    assert!(
        report.contains(&format!("unlisted={blocked}\n")),
        "{report}"
    );
    assert!(report.contains(&format!("epic={blocked}\n")), "{report}");
    assert!(
        report.contains(&format!("tcp_direct=Some({ACCESS_DENIED})\n")),
        "{report}"
    );
    // Joining by IP needs the lookup, but it must not open TCP to that address.
    assert!(report.contains("address_lookup=0\n"), "{report}");
    for name in ["tcp_after_lookup", "tcp_after_dotted"] {
        assert!(
            report.contains(&format!("{name}=Some({ACCESS_DENIED})\n")),
            "{report}"
        );
    }
    assert!(report.contains("localhost=ok\n"), "{report}");
    assert!(
        report.contains(&format!("tcp_other_program=Some({ACCESS_DENIED})\n")),
        "{report}"
    );
    assert!(
        report.contains(&format!("child=Some({PROGRAM_DENIED})\n")),
        "{report}"
    );
    assert!(report.contains("tcp_loopback=ok\n"), "{report}");
    assert!(report.contains("udp_denied=false\n"), "{report}");
    assert!(log.contains("guard ready"), "{log}");
    assert!(log.contains("blocked lookup example.com"), "{log}");
    assert!(log.contains("blocked tcp 192.0.2.1"), "{log}");
}

#[test]
#[ignore = "needs internet access"]
fn steam_and_listed_hosts_are_reachable() {
    let folder = tempfile::tempdir().unwrap();
    let (report, _) = run(
        &plan("probe_online", folder.path(), "example.com"),
        folder.path(),
    );
    assert_eq!(report, "steam_lookup=true\nsteam_tcp=ok\nlisted=ok\n");
}

#[test]
fn program_never_runs_when_the_guard_is_missing() {
    let folder = tempfile::tempdir().unwrap();
    let mut plan = plan("probe_offline", folder.path(), "");
    plan.guard = folder.path().join("missing.dll");
    assert!(matches!(start(&plan), Err(LaunchError::Refused(_))));
    assert!(!folder.path().join("report.txt").exists());
}

#[test]
fn program_never_runs_when_the_guard_refuses_its_settings() {
    let folder = tempfile::tempdir().unwrap();
    let plan = plan("probe_offline", folder.path(), "epicgames.dev");
    assert!(matches!(start(&plan), Err(LaunchError::GuardFailed(0))));
    assert!(!folder.path().join("report.txt").exists());
}

//! Runs `run-proton.sh` with a stand-in Steam, Proton and Linux runtime. Nothing real starts.
#![cfg(target_os = "linux")]

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::process::Command;

const PRINT_ARGS: &str =
    "#!/bin/sh\necho \"prefix=$STEAM_COMPAT_DATA_PATH\"\nprintf '%s\\n' \"$@\"\n";

fn write(path: &Path, text: &str) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, text).unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
}

/// Checks the whole command the wrapper starts, with and without a Linux runtime.
fn check(options: &[&str], initialized: bool, runtime_verb: &str, proton_verb: &str) {
    for with_runtime in [false, true] {
        let temporary = tempfile::tempdir().unwrap();
        let root = temporary.path().canonicalize().unwrap();
        let (steam, proton, bdsm) = (root.join("steam"), root.join("proton"), root.join("bdsm"));
        let apps = steam.join("steamapps");
        write(
            &apps.join("libraryfolders.vdf"),
            &format!("\t\"path\"\t\t\"{}\"\n", steam.display()),
        );
        write(
            &apps.join("appmanifest_123.acf"),
            "\t\"installdir\"\t\t\"Runtime\"\n",
        );
        write(&apps.join("common/Runtime/_v2-entry-point"), PRINT_ARGS);
        write(&proton.join("proton"), PRINT_ARGS);
        let manifest = if with_runtime {
            "  \"require_tool_appid\" \"123\"\n"
        } else {
            ""
        };
        write(&proton.join("toolmanifest.vdf"), manifest);
        write(&bdsm.join("BDSM.exe"), "");
        if initialized {
            write(&bdsm.join("data/proton/pfx/system.reg"), "");
        }
        let script = bdsm.join("run-proton.sh");
        write(&script, include_str!("../scripts/run-proton.sh"));

        let output = Command::new("bash")
            .arg(&script)
            .args(options)
            .env("STEAM_COMPAT_CLIENT_INSTALL_PATH", &steam)
            .env("PROTONPATH", &proton)
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");

        let mut expected = vec![
            format!("BDSM: using {}", proton.display()),
            format!("prefix={}", bdsm.join("data/proton").display()),
        ];
        if with_runtime {
            expected.extend([
                format!("--verb={runtime_verb}"),
                "--".into(),
                proton.join("proton").display().to_string(),
            ]);
        }
        expected.push(proton_verb.into());
        expected.push(bdsm.join("BDSM.exe").display().to_string());
        expected.extend(options.iter().map(ToString::to_string));
        let printed = String::from_utf8(output.stdout).unwrap();
        assert_eq!(printed.lines().collect::<Vec<_>>(), expected);
    }
}

#[test]
fn collecting_logs_does_not_wait_for_the_game() {
    check(&["--collect-logs"], true, "run", "runinprefix");
}

#[test]
fn collecting_logs_creates_a_missing_prefix() {
    check(&["--collect-logs"], false, "run", "run");
}

#[test]
fn making_a_modpack_does_not_wait_for_the_game() {
    check(&["--make-modpack", "night"], true, "run", "runinprefix");
}

#[test]
fn every_other_start_waits() {
    let wait = "waitforexitandrun";
    for initialized in [false, true] {
        check(&[], initialized, wait, wait);
        check(&["--safe"], initialized, wait, wait);
        check(&["--", "--collect-logs"], initialized, wait, wait);
    }
}

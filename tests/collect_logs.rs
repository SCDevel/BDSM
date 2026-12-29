//! Runs a copy of `BDSM.exe` with `--collect-logs` in a temporary folder. There is no
//! guard in that folder, so the game could not start even if the option was ignored.

use std::fs::File;
use std::io::Read as _;
use std::path::Path;
use std::process::Command;

/// One test, because a program can't be started while another thread still copies it.
#[test]
fn logs_are_collected_without_starting_anything() {
    let built = Path::new(env!("CARGO_BIN_EXE_BDSM"));
    // Beside the built program, because the system's temporary folder can forbid
    // starting programs.
    let root = tempfile::Builder::new()
        .prefix("collect-logs-")
        .tempdir_in(built.parent().unwrap())
        .unwrap();
    let exe = root.path().join(built.file_name().unwrap());
    std::fs::copy(built, &exe).unwrap();
    let collect = || {
        let output = Command::new(&exe).arg("--collect-logs").output().unwrap();
        (
            output.status.success(),
            String::from_utf8(output.stdout).unwrap(),
            String::from_utf8(output.stderr).unwrap(),
        )
    };
    let archive_path = root.path().join("logs.zip");
    let run = root.path().join("data/run");

    // A fresh install.
    let (success, message, errors) = collect();
    assert!(success, "{errors}");
    assert!(message.contains("No BDSM log was found"), "{message}");
    assert!(archive_path.is_file());
    // A normal start creates these first.
    for name in ["data/run/bdsm.log", "data/run/lock", "bdsm.toml"] {
        assert!(!root.path().join(name).exists(), "{name}");
    }

    // Name in the archive, path in the folder, text, and text in the archive. The
    // settings are broken, because that is a reason to collect the logs too.
    let files = [
        (
            "bdsm.log",
            "data/run/bdsm.log",
            "current C:\\Users\\Jane\\BDSM\n",
            "current C:\\Users\\<user>\\BDSM\n",
        ),
        (
            "guard.log",
            "data/run/guard.log",
            "current 192.0.2.1:7777\n",
            "current <ip>:7777\n",
        ),
        (
            "UE4SS.log",
            "data/ue4ss/UE4SS.log",
            "current 76561198000000000\n",
            "current <steam id>\n",
        ),
        (
            "previous/bdsm.log",
            "data/run/previous/bdsm.log",
            "previous /home/jane/BDSM\n",
            "previous /home/<user>/BDSM\n",
        ),
        (
            "previous/guard.log",
            "data/run/previous/guard.log",
            "previous 192.0.2.2\n",
            "previous <ip>\n",
        ),
        (
            "previous/UE4SS.log",
            "data/run/previous/UE4SS.log",
            "previous 76561198000000001\n",
            "previous <steam id>\n",
        ),
        (
            "bdsm.toml",
            "bdsm.toml",
            "broken\n[blocked]\n0123456789abcdef0123456789abcdef = \"Eve\"\n",
            "broken\n[blocked]\n# a blocked player\n",
        ),
    ];
    for (_, path, text, _) in files {
        let path = root.path().join(path);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }
    // Names that every start would share are not used, so these are not in the way.
    for name in ["logs.zip.new", "data/run/crashes.txt"] {
        std::fs::create_dir(root.path().join(name)).unwrap();
    }
    let (success, message, errors) = collect();
    assert!(success, "{errors}");
    let printed = message.lines().next().unwrap();
    let printed = Path::new(printed.strip_prefix("Saved ").unwrap());
    assert!(printed.is_absolute(), "{message}");
    assert_eq!(
        printed.canonicalize().unwrap(),
        archive_path.canonicalize().unwrap()
    );
    assert!(message.contains("Review the file before sharing it."));
    assert!(!message.contains("No BDSM log was found"), "{message}");

    let mut archive = zip::ZipArchive::new(File::open(&archive_path).unwrap()).unwrap();
    // The description of the crashes is always there.
    assert_eq!(archive.len(), files.len() + 1);
    for (name, path, text, redacted) in files {
        let kept = std::fs::read_to_string(root.path().join(path)).unwrap();
        assert_eq!(kept, text, "{path}");
        let mut packed = String::new();
        archive
            .by_name(name)
            .unwrap()
            .read_to_string(&mut packed)
            .unwrap();
        assert_eq!(packed, redacted, "{name}");
    }
    assert!(!run.join("lock").exists());
    drop(archive);

    // The last file can't be read, when the others are already in the new archive. The
    // old archive stays, and nothing is left of the new one.
    let names = || {
        let mut names: Vec<_> = std::fs::read_dir(root.path())
            .unwrap()
            .map(|entry| entry.unwrap().file_name())
            .collect();
        names.sort();
        names
    };
    let config = root.path().join("bdsm.toml");
    std::fs::remove_file(&config).unwrap();
    std::fs::create_dir(&config).unwrap();
    let (old_archive, old_names) = (std::fs::read(&archive_path).unwrap(), names());
    let (success, message, errors) = collect();
    assert!(!success);
    assert_eq!(message, "");
    assert!(errors.contains("could not read"), "{errors}");
    assert_eq!(std::fs::read(&archive_path).unwrap(), old_archive);
    assert_eq!(names(), old_names);
}

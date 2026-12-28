//! The file that tells the game's side of BDSM about this run.

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::net::Ipv4Addr;
use std::path::Path;

use crate::config::{Config, ModSettings};
use crate::game::KNOWN_VERSION;
use crate::mods::{InstalledMod, Mods, Side, Status};
use crate::options::{ModOption, OptionKind, OptionValue};
use crate::share::Backup;

/// Version of the comparison between players. Raise it when its meaning changes.
pub const PROTOCOL: u32 = 2;

/// Copies of mods besides those in the `mods` folder.
#[derive(Debug, Default)]
pub struct Extras {
    /// The mods that come with BDSM, as they were made.
    pub originals: Vec<InstalledMod>,
    /// Copies that were kept when a mod was replaced.
    pub backups: Vec<(Backup, InstalledMod)>,
}

/// Builds the Lua file describing this run.
#[must_use]
pub fn to_lua(
    build: &str,
    config: &Config,
    mods: &Mods,
    extras: &Extras,
    run_dir: &Path,
    local_address: Option<Ipv4Addr>,
) -> String {
    let hosts: Vec<_> = config
        .allowed_hosts
        .iter()
        .map(|host| quote(host.as_str()))
        .collect();
    let mut text = format!(
        "-- Written by BDSM at every start.\nreturn {{\n  protocol = {PROTOCOL},\n  version = {},\n  build = {},\n  game = {},\n  menu_key = {},\n  console_key = {},\n  host_port = {},\n  updates = {},\n  share_mods = {},\n  run_dir = {},\n  local_address = {},\n  allowed_hosts = {{ {} }},\n  mods = {{\n",
        quote(env!("CARGO_PKG_VERSION")),
        quote(build),
        quote(KNOWN_VERSION),
        quote(config.menu_key.as_str()),
        quote(config.console_key.as_str()),
        config.host_port.get(),
        quote(config.updates.as_str()),
        config.share_mods,
        quote(&run_dir.to_string_lossy()),
        local_address.map_or("nil".to_owned(), |ip| quote(&ip.to_string())),
        hosts.join(", "),
    );
    let unset = ModSettings::default();
    for item in &mods.installed {
        let settings = config.mods.get(&item.manifest.id).unwrap_or(&unset);
        let original = extras
            .originals
            .iter()
            .find(|original| original.manifest.id == item.manifest.id);
        add_mod(&mut text, item, original, &settings.options);
    }
    text.push_str("  },\n  backups = {\n");
    for (backup, item) in &extras.backups {
        // Writing to a String can't fail.
        let _ = writeln!(
            text,
            "    {{ id = {}, number = {}, name = {}, version = {}, hash = {} }},",
            quote(backup.id.as_str()),
            backup.number,
            quote(&item.manifest.name),
            quote(item.manifest.version.as_str()),
            quote(&item.hash)
        );
    }
    text.push_str("  },\n  broken = {\n");
    for item in &mods.broken {
        let problem = error_text(&item.problem);
        // Writing to a String can't fail.
        let _ = writeln!(
            text,
            "    {{ folder = {}, problem = {} }},",
            quote(&item.folder),
            quote(&problem)
        );
    }
    text.push_str("  },\n}\n");
    text
}

fn add_mod(
    text: &mut String,
    item: &InstalledMod,
    original: Option<&InstalledMod>,
    saved: &BTreeMap<String, OptionValue>,
) {
    let manifest = &item.manifest;
    let status = match item.status {
        Status::New => "new",
        Status::Off => "off",
        Status::On => "on",
    };
    let modes: Vec<_> = manifest
        .modes
        .iter()
        .map(|mode| quote(mode.as_str()))
        .collect();
    // Writing to a String can't fail.
    let _ = writeln!(
        text,
        "    {{ id = {}, name = {}, version = {}, hash = {}, original = {}, original_version = {}, required = {}, modes = {{ {} }}, status = \"{status}\", options = {{",
        quote(manifest.id.as_str()),
        quote(&manifest.name),
        quote(manifest.version.as_str()),
        quote(&item.hash),
        original.map_or("nil".to_owned(), |original| quote(&original.hash)),
        original.map_or("nil".to_owned(), |original| {
            quote(original.manifest.version.as_str())
        }),
        manifest.side == Side::Required,
        modes.join(", "),
    );
    for (key, option) in &manifest.options {
        let _ = writeln!(
            text,
            "      {{ key = {}, {} }},",
            quote(key),
            option_to_lua(option, option.value(saved.get(key)))
        );
    }
    text.push_str("    } },\n");
}

fn option_to_lua(option: &ModOption, value: &OptionValue) -> String {
    let kind = match &option.kind {
        OptionKind::Toggle => "type = \"toggle\"".to_owned(),
        // Debug output keeps the decimal point, so Lua also sees a float.
        OptionKind::Number { min, max, step } => {
            format!("type = \"number\", min = {min:?}, max = {max:?}, step = {step:?}")
        }
        OptionKind::Choice(choices) => {
            let choices: Vec<_> = choices.iter().map(|choice| quote(choice)).collect();
            format!("type = \"choice\", choices = {{ {} }}", choices.join(", "))
        }
        OptionKind::Key => "type = \"key\"".to_owned(),
    };
    let value = match value {
        OptionValue::Toggle(on) => on.to_string(),
        OptionValue::Number(number) => format!("{number:?}"),
        OptionValue::Text(text) => quote(text),
    };
    let section = option
        .section
        .as_ref()
        .map_or_else(String::new, |title| format!("section = {}, ", quote(title)));
    format!(
        "name = {}, {section}{kind}, value = {value}",
        quote(&option.name)
    )
}

/// Writes text as a Lua string. Everything unusual becomes a numeric escape, so
/// a mod's texts can never become code.
fn quote(text: &str) -> String {
    let mut quoted = String::from("\"");
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b" .,:;-_+/()'`!?".contains(&byte) {
            quoted.push(char::from(byte));
        } else {
            // Writing to a String can't fail.
            let _ = write!(quoted, "\\{byte:03}");
        }
    }
    quoted.push('"');
    quoted
}

/// Joins an error and its causes, like the log does.
fn error_text(error: &dyn std::error::Error) -> String {
    let mut text = error.to_string();
    let mut cause = error.source();
    while let Some(error) = cause {
        let _ = write!(text, ": {error}");
        cause = error.source();
    }
    text.trim_end().to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mods::{BrokenMod, ModError};

    #[test]
    fn mods_options_and_problems_are_listed() {
        let manifest = toml::from_str(
            r#"
            id = "gun"
            name = 'A "gun"\ ]] é'
            version = "1.0"
            modes = ["zb", "tdm"]
            [options.speed]
            name = "Speed"
            type = "number"
            default = 1
            min = 0
            max = 2
            [options.look]
            name = "Look"
            section = "Looks"
            type = "choice"
            default = "a"
            choices = ["a", "b"]
            "#,
        )
        .unwrap();
        let mods = Mods {
            installed: vec![InstalledMod {
                manifest,
                hash: "abc".to_owned(),
                status: Status::On,
            }],
            broken: vec![BrokenMod {
                folder: "x".to_owned(),
                problem: ModError::NoCode("x".parse().unwrap()),
            }],
        };
        let copy = mods.installed[0].clone();
        let extras = Extras {
            originals: vec![InstalledMod {
                hash: "def".to_owned(),
                ..copy.clone()
            }],
            backups: vec![(
                Backup {
                    id: "gun".parse().unwrap(),
                    number: 2,
                },
                copy,
            )],
        };
        let config = toml::from_str(
            "allowed_hosts = [\"example.com\"]\n[mods.gun.options]\nspeed = 1.5\nlook = \"gone\"",
        )
        .unwrap();
        let lua = to_lua(
            "27627648",
            &config,
            &mods,
            &extras,
            Path::new("run"),
            Some(Ipv4Addr::LOCALHOST),
        );
        for part in [
            r#"name = "A \034gun\034\092 \093\093 \195\169""#,
            r#"status = "on""#,
            r#"local_address = "127.0.0.1""#,
            r#"allowed_hosts = { "example.com" }"#,
            r#"hash = "abc", original = "def", original_version = "1.0""#,
            "share_mods = true",
            r#"{ id = "gun", number = 2, name = "#,
            r#"required = true, modes = { "zb", "tdm" }"#,
            r#"{ key = "speed", name = "Speed", type = "number", min = 0.0, max = 2.0, step = 0.1, value = 1.5 }"#,
            r#"{ key = "look", name = "Look", section = "Looks", type = "choice", choices = { "a", "b" }, value = "a" }"#,
            r#"{ folder = "x", problem = "mod `x` has neither a Scripts nor a dlls folder" }"#,
        ] {
            assert!(lua.contains(part), "{part} is missing in:\n{lua}");
        }
        // In the order of the file, not of the alphabet.
        assert!(lua.find("\"speed\"") < lua.find("\"look\""));
    }
}

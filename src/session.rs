//! The file that tells the game's side of BDSM about this run.

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::net::Ipv4Addr;
use std::path::{Path, PathBuf};

use crate::config::{Config, ModSettings};
use crate::game::KNOWN_VERSION;
use crate::mods::{InstalledMod, ModId, Mods, Side, Status};
use crate::options::{ModOption, OptionKind, OptionValue};
use crate::players::PlayerId;
use crate::presets::{self, Preset, Values};
use crate::requests::SteamId;
use crate::share::Backup;

/// Version of the comparison between players. Raise it when its meaning changes.
pub const PROTOCOL: u32 = 3;

/// The newest version that this BDSM can join. A host only announces more than [`PROTOCOL`]
/// if a mod that everyone needs has a `mod.toml` that older versions of BDSM can't read, see
/// [`InstalledMod::protocol`]. They then refuse to join before they download it.
pub const NEWEST_PROTOCOL: u32 = 4;

/// What else the menu gets to know.
#[derive(Debug)]
pub struct Extras {
    /// The folder with a folder of assets for each mod.
    pub assets_dir: PathBuf,
    /// The IP address in the player's own network.
    pub local_address: Option<Ipv4Addr>,
    /// Tells this player from others.
    pub player: PlayerId,
    /// Whether only BDSM's own parts are started this time.
    pub safe: bool,
    /// The Steam friend to join once the lobby is there.
    pub join: Option<SteamId>,
    /// What players saved, by the name of the file.
    pub presets: BTreeMap<String, Preset>,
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
) -> String {
    let hosts: Vec<_> = config
        .allowed_hosts
        .iter()
        .map(|host| quote(host.as_str()))
        .collect();
    let mut text = format!(
        "-- Written by BDSM at every start.\nreturn {{\n  protocol = {PROTOCOL},\n  newest_protocol = {NEWEST_PROTOCOL},\n  version = {},\n  build = {},\n  game = {},\n  menu_key = {},\n  console_key = {},\n  host_port = {},\n  updates = {},\n  share_mods = {},\n  run_dir = {},\n  assets_dir = {},\n  local_address = {},\n  player_id = {},\n  safe = {},\n  join = {},\n  allowed_hosts = {{ {} }},\n  mods = {{\n",
        quote(env!("CARGO_PKG_VERSION")),
        quote(build),
        quote(KNOWN_VERSION),
        quote(config.menu_key.as_str()),
        quote(config.console_key.as_str()),
        config.host_port.get(),
        quote(config.updates.as_str()),
        config.share_mods,
        quote(&run_dir.to_string_lossy()),
        quote(&extras.assets_dir.to_string_lossy()),
        extras
            .local_address
            .map_or("nil".to_owned(), |ip| quote(&ip.to_string())),
        quote(extras.player.as_str()),
        extras.safe,
        extras
            .join
            .as_ref()
            .map_or("nil".to_owned(), |id| quote(id.as_str())),
        hosts.join(", "),
    );
    let unset = ModSettings::default();
    for item in &mods.installed {
        let settings = config.mods.get(&item.manifest.id).unwrap_or(&unset);
        let original = extras
            .originals
            .iter()
            .find(|original| original.manifest.id == item.manifest.id);
        add_mod(
            &mut text,
            item,
            original,
            &settings.options,
            &extras.presets,
        );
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
    text.push_str("  },\n  blocked = {\n");
    for (id, name) in &config.blocked {
        let _ = writeln!(
            text,
            "    {{ id = {}, name = {} }},",
            quote(id.as_str()),
            quote(name)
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
    presets: &BTreeMap<String, Preset>,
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
    let assets: Vec<_> = manifest.assets.keys().map(|name| quote(name)).collect();
    // Writing to a String can't fail.
    let _ = writeln!(
        text,
        "    {{ id = {}, name = {}, version = {}, hash = {}, original = {}, original_version = {}, required = {}, modes = {{ {} }}, settings_page = {}, needs = {{ {} }}, unmet = {{ {} }}, updatable = {}, assets_ready = {}, built_in = {}, live_start = {}, presets_enabled = {}, protocol = {}, assets = {{ {} }}, status = \"{status}\", options = {{",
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
        manifest.settings_page,
        list(&manifest.needs),
        list(&item.unmet),
        manifest.update.is_some(),
        item.assets_ready,
        item.built_in,
        item.live_start,
        manifest.presets_enabled,
        item.protocol,
        assets.join(", "),
    );
    for (key, option) in &manifest.options {
        let _ = writeln!(
            text,
            "      {{ key = {}, {} }},",
            quote(key),
            option_to_lua(option, option.value(saved.get(key)))
        );
    }
    text.push_str("    }, presets = {\n");
    if manifest.presets_enabled {
        for preset in manifest.presets.values() {
            add_preset(text, "nil", &preset.name, &preset.options);
        }
        for (file, preset) in presets.iter().filter(|(_, one)| one.id == manifest.id) {
            // From an older version of the mod, or from somebody else.
            let values = presets::usable(&preset.options, manifest);
            add_preset(text, &quote(file), &preset.name, &values);
        }
    }
    text.push_str("    } },\n");
}

fn list(ids: &[ModId]) -> String {
    let ids: Vec<_> = ids.iter().map(|id| quote(id.as_str())).collect();
    ids.join(", ")
}

fn add_preset(text: &mut String, file: &str, name: &str, values: &Values) {
    let values: Vec<_> = values
        .iter()
        .map(|(key, value)| format!("[{}] = {}", quote(key), value_to_lua(value)))
        .collect();
    // Writing to a String can't fail.
    let _ = writeln!(
        text,
        "      {{ file = {file}, name = {}, values = {{ {} }} }},",
        quote(name),
        values.join(", ")
    );
}

fn value_to_lua(value: &OptionValue) -> String {
    match value {
        OptionValue::Toggle(on) => on.to_string(),
        // Debug output keeps the decimal point, so Lua also sees a float.
        OptionValue::Number(number) => format!("{number:?}"),
        OptionValue::Text(text) => quote(text),
    }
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
    let value = value_to_lua(value);
    let personal = if option.personal {
        "personal = true, "
    } else {
        ""
    };
    let section = option
        .section
        .as_ref()
        .map_or_else(String::new, |title| format!("section = {}, ", quote(title)));
    format!(
        "name = {}, {section}{personal}{kind}, value = {value}",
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
            settings_page = true
            needs = ["lib"]
            [presets.fast]
            name = "Fast"
            options = { speed = 2 }
            [assets."a/b.wav"]
            url = "https://example.com/b.wav"
            size = 1
            sha256 = "0000000000000000000000000000000000000000000000000000000000000000"
            [options.speed]
            name = "Speed"
            personal = true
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
        let mut mods = Mods {
            installed: vec![InstalledMod {
                manifest,
                hash: "abc".to_owned(),
                status: Status::On,
                unmet: vec!["lib".parse().unwrap()],
                assets_ready: false,
                built_in: false,
                live_start: true,
                protocol: NEWEST_PROTOCOL,
            }],
            broken: vec![BrokenMod {
                folder: "x".to_owned(),
                problem: ModError::NoCode("x".parse().unwrap()),
            }],
        };
        let copy = mods.installed[0].clone();
        let friends = Preset {
            id: "gun".parse().unwrap(),
            name: "From a friend".to_owned(),
            options: Values::from([
                ("look".to_owned(), OptionValue::Text("b".to_owned())),
                ("old".to_owned(), OptionValue::Toggle(true)),
            ]),
        };
        let player = "0123456789abcdef0123456789abcdef".to_owned();
        let extras = Extras {
            assets_dir: PathBuf::from("assets"),
            local_address: Some(Ipv4Addr::LOCALHOST),
            player: player.try_into().unwrap(),
            safe: true,
            join: Some("765".to_owned().try_into().unwrap()),
            presets: BTreeMap::from([("gun.x.toml".to_owned(), friends)]),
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
            "allowed_hosts = [\"example.com\"]\n[blocked]\nffffffffffffffffffffffffffffffff = \"Eve\"\n[mods.gun.options]\nspeed = 1.5\nlook = \"gone\"",
        )
        .unwrap();
        let lua = to_lua("27627648", &config, &mods, &extras, Path::new("run"));
        for part in [
            r#"name = "A \034gun\034\092 \093\093 \195\169""#,
            r#"status = "on""#,
            r#"local_address = "127.0.0.1""#,
            r#"allowed_hosts = { "example.com" }"#,
            r#"hash = "abc", original = "def", original_version = "1.0""#,
            "protocol = 3,\n  newest_protocol = 4,",
            "share_mods = true",
            r#"player_id = "0123456789abcdef0123456789abcdef""#,
            "safe = true",
            r#"join = "765""#,
            r#"{ id = "ffffffffffffffffffffffffffffffff", name = "Eve" }"#,
            r#"needs = { "lib" }, unmet = { "lib" }, updatable = false, assets_ready = false, built_in = false, live_start = true, presets_enabled = true, protocol = 4, assets = { "a/b.wav" }"#,
            r#"assets_dir = "assets""#,
            r#"{ file = nil, name = "Fast", values = { ["speed"] = 2.0 } }"#,
            r#"{ file = "gun.x.toml", name = "From a friend", values = { ["look"] = "b" } }"#,
            r#"{ id = "gun", number = 2, name = "#,
            r#"required = true, modes = { "zb", "tdm" }, settings_page = true"#,
            r#"{ key = "speed", name = "Speed", personal = true, type = "number", min = 0.0, max = 2.0, step = 0.1, value = 1.5 }"#,
            r#"{ key = "look", name = "Look", section = "Looks", type = "choice", choices = { "a", "b" }, value = "a" }"#,
            r#"{ folder = "x", problem = "mod `x` has neither a Scripts nor a dlls folder" }"#,
        ] {
            assert!(lua.contains(part), "{part} is missing in:\n{lua}");
        }
        // In the order of the file, not of the alphabet.
        assert!(lua.find("\"speed\"") < lua.find("\"look\""));

        // Without presets, neither the mod's own nor saved ones are listed. Settings stay.
        mods.installed[0].manifest.presets_enabled = false;
        let lua = to_lua("27627648", &config, &mods, &extras, Path::new("run"));
        assert!(lua.contains("presets_enabled = false"), "{lua}");
        assert!(lua.contains("presets = {\n    } },"), "{lua}");
        assert!(lua.contains(r#"{ key = "speed", name = "Speed""#), "{lua}");
    }
}

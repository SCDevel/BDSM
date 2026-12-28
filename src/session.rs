//! The file that tells the game's side of BDSM about this run.

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::net::Ipv4Addr;

use crate::config::{Config, ModSettings};
use crate::game::KNOWN_VERSION;
use crate::mods::{InstalledMod, Mods, Side, Status};
use crate::options::{ModOption, OptionKind, OptionValue};

/// Version of the comparison between players. Raise it when its meaning changes.
pub const PROTOCOL: u32 = 1;

/// Builds the Lua file describing this run.
#[must_use]
pub fn to_lua(
    build: &str,
    config: &Config,
    mods: &Mods,
    local_address: Option<Ipv4Addr>,
) -> String {
    let hosts: Vec<_> = config
        .allowed_hosts
        .iter()
        .map(|host| quote(host.as_str()))
        .collect();
    let mut text = format!(
        "-- Written by BDSM at every start.\nreturn {{\n  protocol = {PROTOCOL},\n  version = {},\n  build = {},\n  game = {},\n  menu_key = {},\n  console_key = {},\n  host_port = {},\n  updates = {},\n  local_address = {},\n  allowed_hosts = {{ {} }},\n  mods = {{\n",
        quote(env!("CARGO_PKG_VERSION")),
        quote(build),
        quote(KNOWN_VERSION),
        quote(config.menu_key.as_str()),
        quote(config.console_key.as_str()),
        config.host_port.get(),
        quote(config.updates.as_str()),
        local_address.map_or("nil".to_owned(), |ip| quote(&ip.to_string())),
        hosts.join(", "),
    );
    let unset = ModSettings::default();
    for item in &mods.installed {
        let settings = config.mods.get(&item.manifest.id).unwrap_or(&unset);
        add_mod(&mut text, item, &settings.options);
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

fn add_mod(text: &mut String, item: &InstalledMod, saved: &BTreeMap<String, OptionValue>) {
    let manifest = &item.manifest;
    let status = match item.status {
        Status::New => "new",
        Status::Off => "off",
        Status::On => "on",
    };
    // Writing to a String can't fail.
    let _ = writeln!(
        text,
        "    {{ id = {}, name = {}, version = {}, hash = {}, required = {}, status = \"{status}\", options = {{",
        quote(manifest.id.as_str()),
        quote(&manifest.name),
        quote(manifest.version.as_str()),
        quote(&item.hash),
        manifest.side == Side::Required,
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
        let config = toml::from_str(
            "allowed_hosts = [\"example.com\"]\n[mods.gun.options]\nspeed = 1.5\nlook = \"gone\"",
        )
        .unwrap();
        let lua = to_lua("27627648", &config, &mods, Some(Ipv4Addr::LOCALHOST));
        for part in [
            r#"name = "A \034gun\034\092 \093\093 \195\169""#,
            r#"status = "on""#,
            r#"local_address = "127.0.0.1""#,
            r#"allowed_hosts = { "example.com" }"#,
            "required = true",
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

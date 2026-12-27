//! The facts the in-game Lua mod needs to compare two players' setups.

use std::fmt::Write as _;

use crate::config::FunctionKey;
use crate::mods::{InstalledMod, Side};

/// Version of the comparison between players. Raise it when its meaning changes.
pub const PROTOCOL: u32 = 1;

/// Builds the Lua file describing this run.
///
/// Every inserted value is either a number or limited to characters that need no
/// escaping: build IDs are digits, IDs and versions are validated on load.
#[must_use]
pub fn to_lua(build: &str, host_key: FunctionKey, mods: &[InstalledMod]) -> String {
    let mut text = format!(
        "-- Written by BDSM at every start.\nreturn {{\n  protocol = {PROTOCOL},\n  build = \"{build}\",\n  host_key = \"{host_key}\",\n  required = {{\n"
    );
    let required = mods
        .iter()
        .filter(|item| item.enabled && item.manifest.side == Side::Required);
    for item in required {
        // Writing to a String can't fail.
        let _ = writeln!(
            text,
            "    {{ id = \"{}\", version = \"{}\", hash = \"{}\" }},",
            item.manifest.id,
            item.manifest.version.as_str(),
            item.hash
        );
    }
    text.push_str("  },\n}\n");
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    fn installed(id: &str, side: &str, enabled: bool) -> InstalledMod {
        let manifest = toml::from_str(&format!(
            "id = \"{id}\"\nname = \"A \\\"quoted\\\" name\"\nversion = \"1.0\"\nside = \"{side}\""
        ))
        .unwrap();
        InstalledMod {
            manifest,
            hash: "abc".to_owned(),
            enabled,
        }
    }

    #[test]
    fn only_enabled_required_mods_are_listed() {
        let mods = [
            installed("gun", "required", true),
            installed("hud", "client", true),
            installed("off", "required", false),
        ];
        let lua = to_lua("27627648", FunctionKey::default(), &mods);
        assert!(lua.contains(r#"{ id = "gun", version = "1.0", hash = "abc" }"#));
        assert!(!lua.contains("hud"));
        assert!(!lua.contains("off"));
        assert!(!lua.contains("quoted"));
    }
}

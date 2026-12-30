//! Names of keys and mouse buttons.

/// Longer than any real name of a single key.
const MAX_LENGTH: usize = 32;

/// Keys that can be held while pressing another, in the order they are written.
const HELD: [&str; 3] = ["CONTROL", "SHIFT", "ALT"];

/// Returns whether the text has the form of a key or mouse button, named like in
/// UE4SS's `Key` table: `F8`, `G`, `XBUTTON_ONE`. Keys held meanwhile come first:
/// `CONTROL+SHIFT+G`. The game's side of BDSM knows which names exist.
#[must_use]
pub fn is_valid(name: &str) -> bool {
    let valid = |b: u8| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_';
    let (held, key) = name
        .rsplit_once('+')
        .map_or((None, name), |(held, key)| (Some(held), key));
    // Each held key may appear once, in the fixed order.
    let mut order = HELD.iter();
    let held_is_valid =
        held.is_none_or(|held| held.split('+').all(|part| order.any(|name| *name == part)));
    held_is_valid && !key.is_empty() && key.len() <= MAX_LENGTH && key.bytes().all(valid)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn single_keys_and_combinations() {
        for name in [
            "F7",
            "XBUTTON_ONE",
            "SHIFT+G",
            "CONTROL+SHIFT+ALT+MIDDLE_MOUSE_BUTTON",
        ] {
            assert!(is_valid(name), "{name}");
        }
        for name in [
            "",
            "g",
            "SHIFT+",
            "+G",
            "SHIFT+CONTROL+G",
            "SHIFT+SHIFT+G",
            "F7+G",
            "SHIFT G",
        ] {
            assert!(!is_valid(name), "{name}");
        }
    }
}

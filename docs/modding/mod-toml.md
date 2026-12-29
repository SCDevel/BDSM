# mod.toml

```toml
id = "my-mod"
name = "My mod"
version = "1.0.0"
side = "required"
modes = ["tdm", "zb"]
files = ["assets"]
needs = ["my-library"]
settings_page = true
update = "https://example.com/my-mod/update.toml"

[options.speed]
name = "Speed"
section = "Movement"
type = "number"
default = 1.0
min = 0.5
max = 2.0
step = 0.1

[presets.fast]
name = "Fast"
options = { speed = 2.0 }

[assets."pictures/logo.png"]
url = "https://example.com/my-mod/logo.png"
size = 13504
sha256 = "262084257c2103702ef8a25705e3f8dbc1fa3823103ad7b954d54bdb77e6d89d"
```

BDSM refuses a mod with an unknown field, so typing mistakes show up under MODS.

| Field | |
|---|---|
| `id` | the name of the folder: `a`-`z`, `0`-`9`, `-` and `_` |
| `name` | shown to players |
| `version` | up to 32 letters, digits, `.`, `-` and `+`. Players need exactly the same one |
| `side` | `"required"` (or left out): everyone in the game needs the mod. `"client"`: it only affects the player who has it |
| `modes` | everyone needs the mod only in these modes: `tdm`, `dm`, `gg`, `hp`, `vs`, `bb`, `wm`, `zb`. See [multiplayer](multiplayer.md) |
| `files` | more files and folders next to `mod.toml` that belong to the mod |
| `needs` | IDs of mods that this one can't run without |
| `update` | the `https` address of a file that tells the newest version, see [Updates](#updates) |
| `settings_page` | `true` if the mod draws its [own settings page](../api/settings-page.md) |
| `presets_enabled` | optional top-level setting. Defaults to `true`. Set `false` to hide preset controls in the mod's settings. |
| `live_start` | `true` to let players start a Lua mod from its MODS checkbox in the main lobby. Requires [`BDSM.start`](../api/start.md), `Scripts/main.lua` and the absence of `dlls`. Defaults to `false`. |

Older versions of BDSM that predate these settings reject `live_start` and `presets_enabled` as unknown fields, even when set to `false`. If your mod is required for everyone, players with those versions can't join a Steam game that uses it; they are stopped before anything is downloaded. See [`BDSM.start`](../api/start.md) for Lua compatibility.

BDSM compares and sends `mod.toml`, `Scripts/`, `dlls/` and what `files` names. Anything else in the folder, such as logs, stays on the player's computer.

## Options

One table per option, `[options.<key>]`. The key has `a`-`z`, `0`-`9` and `_`, and starts with a letter. The menu lists options in the order of the file: first those without a section, then one group per section.

| Field | |
|---|---|
| `name` | shown to players |
| `section` | optional: the title of a group in the menu |
| `personal` | optional: `true` if each player's own value counts in a game with others, see [`host_options`](../api/options.md) |
| `type` | one of the four below |
| `default` | the value until the player changes it |

| `type` | Value | Also needs |
|---|---|---|
| `"toggle"` | `true` or `false` | |
| `"number"` | a number | `min`, `max`; optional `step`, or else a 20th of the range |
| `"choice"` | one of several texts | `choices = ["a", "b"]` |
| `"key"` | the name of a key, such as `"G"`, `"F8"` or `"CONTROL+G"` | |

Names of keys are those of [UE4SS](https://docs.ue4ss.com/lua-api/table-definitions/key.html).

## Presets

Named settings, one table per preset, `[presets.<key>]`, with a `name` and `options`. Options that a preset doesn't name stay as they are. Keys can't be in a preset. Players find presets in the settings of the mod, and can save their own.

Set `presets_enabled = false` at the top level to hide presets in both the default settings and custom settings pages. Preset definitions still use `[presets.<key>]`, and saved preset files stay in `presets/`.

## Assets

Files that have to be downloaded before the mod can run, one table per file. The name is the path under which the mod finds the file, with letters, digits, spaces, `.`, `_`, `-`, and `/` for folders. [`BDSM.asset`](../api/assets.md) returns the full path.

| Field | |
|---|---|
| `url` | an `https` address that leads directly to the file |
| `size` | in bytes. It may be up to 1 MB off |
| `sha256` | the hash of the file: `sha256sum <file>` on Linux, `certutil -hashfile <file> SHA256` on Windows |

- BDSM checks the files when the player turns the mod on. If one is missing or has another hash, it asks before downloading. If the player declines, the mod stays off.
- The hash has to match exactly. The size is only shown to the player and limits the download.
- At each start, BDSM only checks that the files are there, with about the right size.
- Programs such as `.exe` and `.dll` are refused.
- The files are in `data/assets/<id>/`. They stay there when the mod is updated.
- Mod sync doesn't send them; every player gets them from the website. Use an address that keeps working, and only files that you may share.

## Updates

`update` leads to a file like this:

```toml
version = "1.1.0"
url = "https://example.com/my-mod/my-mod-1.1.0.zip"
size = 250000
sha256 = "..."
changes = "New sounds. Fixed a crash in Hardpoint."
programs = false
```

| Field | |
|---|---|
| `version` | the version in the package. Versions such as `1.2.0` are compared by number; for others, any difference counts as newer |
| `url`, `size`, `sha256` | the package, as for assets |
| `changes` | optional: shown to the player, up to 500 characters |
| `programs` | `true` if the package has a `dlls` folder or other Windows programs. The player is warned; without it, BDSM refuses the package |

The package is a ZIP file with `mod.toml` at the top, or in one folder named like the mod's `id`.

BDSM asks the website when the player presses CHECK on the MODS page. If updates of BDSM are turned on, it also asks once per start, in the lobby. Nothing is installed without the player's agreement. The old version goes to `mods-backup/`.

## Modpacks

A modpack is one ZIP file with several mods. Its update file lists them under `[mods]`, instead of having a `version`:

```toml
url = "https://example.com/pack/pack-3.zip"
size = 900000
sha256 = "..."
changes = "Two new mods."

[mods]
my-mod = "1.1.0"
other-mod = "2.0"
```

In the ZIP, each mod is in a folder named like its `id`:

```
my-mod/mod.toml
my-mod/Scripts/main.lua
other-mod/mod.toml
other-mod/Scripts/main.lua
```

- Players enter the address of this file under "Add mods" on the MODS page. They see all mods and a warning first. New mods stay off until they are turned on.
- The ZIP must have exactly the listed mods, in the listed versions. BDSM refuses anything else.
- To have the mods updated, give each one `update` with the same address. Updating one of them updates all installed mods of the pack that have a newer version.
- A pack can have up to 100 mods.

## Mods that need other mods

`needs` lists other mods by `id`. BDSM starts those first. If one is missing or turned off, your mod doesn't run, and the menu says why. Turning your mod on turns on what it needs.

As every mod has its own Lua state, a library can only offer things through UE4SS's shared variables or C++.

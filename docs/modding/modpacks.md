# Modpacks

A modpack groups several mods under a single on/off switch and can provide one update URL for the entire pack. The main mod is a single file in `mods/`, without a folder:

```
mods/night-pack.toml
mods/dark-maps/
mods/flashlight/
```

```toml
modpack = true
id = "night-pack"
name = "Night Pack"
version = "1.2.0"
needs = ["dark-maps", "flashlight"]
update = "https://github.com/me/night-pack/releases/latest/download/night-pack-update.toml"

[settings.flashlight]
brightness = 0.8
```

| Field | |
|---|---|
| `modpack` | always `true` |
| `id` | the name of the file without `.toml`: `a`-`z`, `0`-`9`, `-` and `_`. No mod can have the same one |
| `name`, `version` | as in [mod.toml](mod-toml.md) |
| `needs` | the IDs of the mods in the pack, up to 100. The menu lists them in this order |
| `update` | optional: the `https` address of the update file, see below |
| `[settings.<mod>]` | optional: values for options of a mod in the pack |

The main file has no code, so other players in a game don't need it. They only need the same mods.

## What players see

- The MODS page lists the mods below their pack. A mod in several packs is listed under the first one.
- Turning the pack on for the first time turns on all its mods. Turning off the pack disables its mods, and turning it back on re-enables the mods that were enabled when you turned it off.
- Each mod also has its own box. A mod that another pack uses stays on while that pack is on.
- If mods are missing, BDSM offers to download them from the address in `update`. New players can start with the main file and use DOWNLOAD to get any missing mods.

## Settings

While the pack is enabled, values in `[settings.<mod>]` apply to any option the player has left unchanged. USE PACK SETTINGS on the MODS page uses all of them. Keys can't be set. BDSM ignores values the mod rejects and reports them as problems with the pack.

## Publishing

`update` leads to a file like this:

```toml
url = "https://github.com/me/night-pack/releases/latest/download/night-pack-1.2.0.zip"
size = 900000
sha256 = "..."
changes = "Two new mods."
programs = false

[mods]
night-pack = "1.2.0"
dark-maps = "1.1.0"
flashlight = "2.0"
```

BDSM writes it for you. Close the game, then run one of these next to `BDSM.exe`:

```
BDSM.exe --make-modpack night-pack
./run-proton.sh --make-modpack night-pack
```

With BDSM_PACKED.exe on Windows, use that name instead. `modpacks/night-pack/` then has three files:

| File | |
|---|---|
| `night-pack-1.2.0.zip` | the main file and all mods |
| `night-pack-update.toml` | the update file, named as in `update`. Fill in `changes` |
| `night-pack.toml` | the main file, for new players |

Upload all three to a GitHub release. The address above always leads to the newest full release, not to pre-releases. If you use another website, upload the ZIP and the update file to the directory specified by the `update` URL.

For a new version, raise `version` in the main file, make the files again, and upload them. Players see UPDATE after CHECK on the MODS page. Nothing is installed without their agreement.

- The name in `update` must differ from that of the main file.
- The ZIP must have exactly the mods under `[mods]`, in these versions. BDSM refuses anything else.
- Mods that come with BDSM can be in `needs`, but are left out of the ZIP.
- If the pack specifies an `update` URL, BDSM ignores the individual mods' `update` URLs.
- New mods in an update are turned on if the pack is on. Mods that left the pack stay installed.
- Only publish mods whose authors allow it.

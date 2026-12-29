# Settings and files

BDSM keeps everything next to itself. To uninstall it, delete the folder.

| | |
|---|---|
| `bdsm.toml` | settings; the menu changes most of them |
| `mods/` | your mods |
| `mods-backup/` | copies of mods that were replaced |
| `presets/` | presets you saved |
| `data/downloads/` | the files that `BDSM.exe` downloaded for itself |
| `data/assets/` | files that mods had downloaded |
| `logs.zip` | made by the menu under ABOUT |
| `data/` | the rest: UE4SS, logs, and saves separate from your normal ones |

`bdsm.toml` explains its settings. Two of them can only be changed there:

- `game_dir`: Bodycam's folder, if BDSM can't find it.
- `allowed_hosts`: internet hosts that mods may use, besides Steam. Official servers, Epic and analytics are always blocked.

## Start options

| | |
|---|---|
| `--safe` | start without your mods, only this time; Online Play and Bug Fixes still run |
| `--check` | check the game, mods and settings without starting anything |
| `--game-dir <folder>` | use this copy of Bodycam |
| `-- <options>` | pass options on to the game |

## Updates

They are off at first. Choose stable or beta under ABOUT. BDSM then looks for a new version at every start and every minute in the main lobby, only on its [releases page](https://github.com/SCDevel/BDSM/releases). It installs one only at the start, after you agree.

# Settings and files

BDSM keeps everything next to itself. To uninstall it, delete the folder.

| | |
|---|---|
| `bdsm.toml` | settings; the menu changes most of them |
| `mods/` | your mods |
| `mods-backup/` | copies of mods that were replaced |
| `projects/` | mods that you make with BDSM DevKit |
| `packages/` | ZIP files of your projects, for others |
| `presets/` | presets you saved |
| `data/downloads/` | the files that `BDSM.exe` downloaded for itself |
| `data/assets/` | files that mods had downloaded |
| `logs.zip` | redacted logs and settings, saved beside the executable from ABOUT or with `--collect-logs` |
| `data/` | the rest: UE4SS, logs, and saves separate from your normal ones |

`bdsm.toml` explains its settings. Two of them can only be changed there:

- `game_dir`: Bodycam's folder, if BDSM can't find it.
- `allowed_hosts`: internet hosts that mods may use, besides Steam. Official servers, Epic and analytics are always blocked.

## In-game menu

Select a text field and type with your keyboard, in the tablet as well. The game's shortcuts do nothing while you type. Press Enter or Escape, or click elsewhere, to stop typing. Then select **SEARCH**, **SAVE**, or the action next to the field.

## Start options

| | |
|---|---|
| `--safe` | start without your mods, only this time; Online Play and Bug Fixes still run |
| `--play <id>` | turn this mod on for this launch. With **Online Play** enabled, host its first map when the lobby opens. BDSM DevKit uses this option to launch a map from Unreal |
| `--check` | check the game, mods and settings without starting anything |
| `--collect-logs` | use by itself to save the same redacted `logs.zip` as ABOUT without starting the game or rotating logs |
| `--game-dir <folder>` | use this copy of Bodycam |
| `-- <options>` | pass options on to the game |

See [Reporting a problem](troubleshooting.md#reporting-a-problem) for the log collection commands for Linux and Windows and what the archive contains.

## Updates

They are off at first. Choose stable or beta under ABOUT. BDSM then looks for a new version at every start and every minute in the main lobby, only on its [releases page](https://github.com/SCDevel/BDSM/releases). It installs one only at the start, after you agree.

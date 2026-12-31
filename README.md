# BDSM

**BoDycam Scripting & Multiplayer** starts [Bodycam](https://store.steampowered.com/app/2406770/) in an isolated environment for modding, with [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) for mods and private games with friends, through Steam or by direct connection.

- Anti-cheat is off, and the official servers are always unreachable. You can't use BDSM for official matchmaking.
- Your game files are never changed. Your normal saves are only copied.
- Made for Bodycam 0.9.4. Other versions start after a warning.

Please report problems under [Issues](https://github.com/SCDevel/BDSM/issues) and attach the `logs.zip` from the ABOUT menu. If the game doesn't start, follow the [command-line log collection instructions](docs/help/troubleshooting.md#reporting-a-problem) to create the same redacted archive. Review `logs.zip` before sharing it.

## No game files

This project does not contain any files of Bodycam: no code, no assets, no keys. That goes for this repository and for every download. You need your own copy of the game, installed through Steam; BDSM finds it and starts it from there. A check refuses anything but BDSM's own files and UE4SS in every build.

BDSM is not affiliated with Bodycam's developers.

## Install

Download the files from [Releases](https://github.com/SCDevel/BDSM/releases) into a new folder, outside the game's folder. Steam must be running and signed in.

There are two versions:

- `BDSM.exe` is small. At the first start of each version, it downloads its files (about 9 MB) from this project's releases, and checks them.
- `BDSM_PACKED.exe` has everything inside, for example for computers without internet access.

**Linux** (main platform): download one of them and `run-proton.sh`. You need GE-Proton, or any Proton installed in Steam.

```
chmod +x run-proton.sh
./run-proton.sh
```

**Windows**: download one of them and start it. It isn't signed, so Windows may warn about it.

BDSM keeps [everything next to itself](docs/help/settings.md), with separate saves. To uninstall it, delete the folder. It can update itself, but this is off at first: choose stable or beta in the menu, under ABOUT.

## Play

The game starts in the main lobby. Open BDSM's menu with the BDSM tab in the tablet.

1. Everyone starts Bodycam through BDSM, in the same version.
2. One player presses OPEN PARTY on the PLAY page, or hosts a match.
3. Their Steam friends press JOIN on the FRIENDS page. If mods don't match, BDSM helps to get the host's.

Hosting by address with a password, kicking players, and all commands: [Playing with others](docs/help/playing.md).

## Mods

BDSM comes with three mods:

- **Online Play:** hosting, joining, parties and invites. On by default.
- **Bug Fixes:** repairs problems of Bodycam itself. On by default.
- **Zombies: Extended Edition:** limited ammo, ammo on dead zombies, refilling mystery boxes, and red boxes with special ammo, in three difficulties. Off by default. Tick it under MODS in the solo main lobby to start it without restarting Bodycam.

More about them, presets and getting mods from friends: [Using mods](docs/help/mods.md).

**Only use mods from people you trust.** They are programs that run on your computer.

To make one, start with [Your first mod](docs/modding/first-mod.md). BDSM gives mods options in the menu, their own pages, presets, keys, commands, messages between players, and settings that follow the host.

Use [BDSM DevKit](https://github.com/SCDevel/BDSM/tree/devkit) to build maps in Unreal Engine and export them as mods.

## Documentation

- [Playing with others](docs/help/playing.md), [using mods](docs/help/mods.md), [settings and files](docs/help/settings.md)
- [When something goes wrong](docs/help/troubleshooting.md)
- [Making mods, and the API](docs/README.md)

## Building

Needs Rust, [cargo-xwin](https://github.com/rust-cross/cargo-xwin), Wine and Lua on Linux.

```
scripts/check.sh    # lints and tests
scripts/dist.sh     # builds dist/release/
```

A new version in `Cargo.toml` on `main` makes a release, once [CHANGELOG.md](CHANGELOG.md) describes it. The first two numbers follow the game: 9.4.x is for Bodycam 0.9.4.

MIT licence, see [LICENSE](LICENSE). The licences of UE4SS and the libraries used are unpacked to `data/licences/`.

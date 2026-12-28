# BDSM

**BoDycam Scripting & Multiplayer** starts [Bodycam](https://store.steampowered.com/app/2406770/) in an isolated environment for modding, with [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) for mods and private games with friends, through Steam or by direct connection.

- Anti-cheat is off, and the official servers are always unreachable. You can't use BDSM for official matchmaking.
- Your game files are never changed. Your normal saves are only copied.
- Made for Bodycam 0.9.4. Other versions start after a warning.

**This is a beta.** Please report problems under [Issues](https://github.com/SCDevel/BDSM/issues), with the `logs.zip` that the menu makes under ABOUT. User names, Steam IDs and IP addresses are blanked out in it, but look through it before you share it. If the game doesn't start, add `data/run/bdsm.log` and `data/ue4ss/UE4SS.log` instead.

## No game files

This project does not contain any files of Bodycam: no code, no assets, no keys. That goes for this repository and for every download. You need your own copy of the game, installed through Steam; BDSM finds it and starts it from there. A check refuses anything but BDSM's own files and UE4SS in every build.

BDSM is not affiliated with Bodycam's developers.

## Install

Download the files from [Releases](https://github.com/SCDevel/BDSM/releases) into a new folder, outside the game's folder. Steam must be running and signed in.

**Linux** (main platform): download `BDSM.exe` and `run-proton.sh`. You need GE-Proton, or any Proton installed in Steam.

```
chmod +x run-proton.sh
./run-proton.sh
```

**Windows**: download `BDSM.exe` and start it. It isn't signed, so Windows may warn about it.

BDSM keeps everything next to itself: settings in `bdsm.toml`, your mods in `mods/`, replaced copies of mods in `mods-backup/`, and the rest, with separate saves, in `data/`. To uninstall it, delete the folder.

BDSM can update itself, but this is off at first. To turn it on, choose stable or beta in the menu, under ABOUT. It then looks for a new version at every start, and every minute while you are in the main lobby, only on the [releases page](https://github.com/SCDevel/BDSM/releases), and installs one only at the start, after you agree.

## Play

The game starts in the main lobby. Open BDSM's menu with the BDSM tab in the tablet, or with F7. The console opens with F10 and knows these commands:

| Command | |
|---|---|
| `bdsm host <mode> <map>` | host a game through Steam, for example `bdsm host tdm airsoft` |
| `bdsm host <mode> <map> direct` | host a game that others join by address |
| `bdsm party` | open the main lobby as a party; add `direct` to let others join by address |
| `bdsm join <ip>[:port]` | join a game or party by address |
| `bdsm leave` | go back to the main lobby |
| `bdsm maps` | list maps and their modes |
| `bdsm restart` | close Bodycam and start it again |
| `bdsm settings` | open the menu |
| `bdsm ammo <type>` | zombies mod, host only, in every mode: change the ammo of the gun in your hand to `hollow`, `piercing`, `incendiary`, `tracer`, `cryogenic` or `none` |
| `bdsm help` | list the commands |

### With Steam friends

1. Everyone starts Bodycam through BDSM, with the same game version and the same required mods.
2. One player presses OPEN PARTY on the PLAY page, with the connection STEAM, or hosts a match directly with HOST.
3. The others press JOIN next to that player on the FRIENDS page, or accept an invite sent from there.
4. In a party, everyone meets in the host's lobby. The host chooses mode and map on the PLAY page and presses START, which takes everyone along.

Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. While you host, your Steam friends in Bodycam can see your map, port, game version, and the names and versions of your required mods.

If somebody can't join because of mods, BDSM names each mod and what to do about it.

### By address

To host with `direct` for friends on the internet, forward the UDP port (7777 by default) in your router to your computer, and allow it in your firewall. The menu shows your address and can check the port, under HOSTING. These games have no password: anyone who can reach your address can join.

Not working yet: `.pak` mods.

## Mods

BDSM comes with one mod, **Zombies: Extended Edition**: guns have a limited number of magazines, holding R also shows all rounds that are left, dead zombies can have ammo, and you choose when mystery boxes refill. If you like, it shows the health of zombies and your own. It is off until you turn it on. For trying things out, its settings have a "Testing" section: infinite health, and special ammo in every gun. The host's settings count, except those under "Health indicators", and everyone in a zombies match needs the mod. Other modes can be joined without it, but then special ammo from `bdsm ammo` has no visible effects for those players. BDSM keeps it up to date unless you change its files, and doesn't bring it back if you delete it.

If your mods don't match when you join a Steam friend, the menu shows what differs and what you can do: turn mods on or off, go back to the copy that comes with BDSM, or download the host's copy. Your own copy goes to `mods-backup/` or is deleted, as you choose, and you can bring it back under MODS. Then restart the game from the menu and join again.

**Only download mods from friends you fully trust.** A mod is a program: it can read, change and delete your files and start other programs. BDSM asks before every download and checks that you get the same files the host uses, but not what they do. Mods with DLLs or other Windows programs get an extra warning, because they can also get around the network block. Mods are only sent between Steam friends, and only while the host's game is open to others. Hosts can turn this off under HOSTING.

Put another mod's folder into `mods/`. New mods stay off until you turn them on in the menu; they load from the next start on. Only use mods you trust: they are programs that run on your computer.

A mod is a UE4SS Lua or C++ mod with a `mod.toml`. The folder has the same name as the `id`:

```
mods/my-mod/mod.toml
mods/my-mod/Scripts/main.lua
```

```toml
id = "my-mod"
name = "My mod"
version = "1.0.0"
side = "required"        # everyone in the game needs it; "client" if only its own player does
modes = ["tdm", "zb"]    # optional: everyone needs it only in these modes
files = ["assets"]       # optional: more files and folders that belong to the mod

[options.speed]          # shown in the menu
name = "Speed"
section = "Movement"     # optional: groups options in the menu
type = "number"          # or "toggle", "choice", "key"
default = 1.0
min = 0.5
max = 2.0
step = 0.1
```

```lua
local options = require("BDSM").options("my-mod", function(key, value)
    print(key .. " is now " .. tostring(value) .. "\n")
end)
print("speed: " .. options.speed .. "\n")
```

With `modes`, players can join a game of another mode even if they don't have the mod, have another version, or have it turned off. The names are those of `bdsm maps`: `tdm`, `dm`, `gg`, `hp`, `vs`, `bb`, `wm` and `zb`. BDSM still starts the mod in every mode, so it must check the mode itself if it should do nothing elsewhere. To join a party in the lobby, everyone needs the same mods, because any mode can follow.

BDSM compares and sends `mod.toml`, `Scripts/`, `dlls/` and whatever you list in `files`. Anything else in the folder, such as logs, stays on your computer. BDSM sets no size limit for downloads: it sends them in parts of 256 KB. A downloaded mod can have at most 100,000 files.

[dev/example-mod](dev/example-mod) shows every kind of option. The menu lists options in the order of the file: first those without a `section`, then one collapsible group per section. [mods/zombies](mods/zombies) is the mod that comes with BDSM. The network block also covers mods: they reach Steam and the hosts that you list in `bdsm.toml`.

## Building

Needs Rust, [cargo-xwin](https://github.com/rust-cross/cargo-xwin), Wine and Lua on Linux.

```
scripts/check.sh    # lints and tests
scripts/dist.sh     # builds dist/BDSM/
```

A new version in `Cargo.toml` on `main` makes a release, once [CHANGELOG.md](CHANGELOG.md) describes it. The first two numbers follow the game: 9.4.x is for Bodycam 0.9.4.

MIT licence, see [LICENSE](LICENSE). The licences of UE4SS and the libraries used are unpacked to `data/licences/`.

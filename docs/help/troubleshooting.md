# When something goes wrong

## The game crashes

After a crash, BDSM asks at the next start whether to leave your mods out this time. They stay turned on for the start after that. If the game runs without them, turn them on one by one to find the reason. `BDSM.exe --safe` starts without them at any time (`./run-proton.sh --safe` on Linux). Online Play and Bug Fixes, which come with BDSM, still run then, unless you turned them off or changed their files.

## The PLAY and FRIENDS pages are missing

Turn on the mod Online Play on the MODS page, and restart. If it isn't listed, it was deleted: take it from `BDSM-mods.zip` on the [releases page](https://github.com/SCDevel/BDSM/releases) and put it into `mods/`.

## Somebody can't join

- **Different mods or versions:** BDSM names what differs. See [Using mods](mods.md).
- **Nobody answered (by address):** check the address, and that the host has forwarded the UDP port. The host can test it with `bdsm port check` before hosting.
- **The host did not answer (Steam):** the game may have ended. Press REFRESH on the FRIENDS page.
- **An invite started the normal game:** the friend has to start Bodycam through BDSM first, and then accept the invite.
- **Password missing or wrong:** type it after the address: `bdsm join 192.168.1.20 secret`.

## Steam is not signed in

Restart Steam, wait until it is signed in, and start BDSM again.

## A mod's settings page doesn't answer

The menu then lists the mod's settings without its page. `data/ue4ss/UE4SS.log` may say what is wrong.

## Known limits

- `.pak` mods don't load.
- The game's own PLAY button and party menu are not connected to BDSM.

## Reporting a problem

Press MAKE LOGS.ZIP under ABOUT. If the game doesn't start or you can't reach the menu, open a terminal in the BDSM folder.

- On Linux, run `./run-proton.sh --collect-logs`. The wrapper requires Steam, Proton and any Steam Linux Runtime required by that Proton version.
- On Windows, run `.\BDSM.exe --collect-logs` or `.\BDSM_PACKED.exe --collect-logs` in PowerShell, depending on which executable you downloaded.

The command saves the same redacted `logs.zip` beside the executable without starting the game or rotating logs. You can run it while Bodycam is open, including through Proton. It uses the files already on disk and prints a message if it finds no BDSM log.

The archive includes available logs from the current and previous starts, a summary of recent crashes, and your BDSM settings. It excludes crash dumps. BDSM redacts recognized usernames in paths, Steam IDs, IPv4 addresses, and blocked-player entries. IPv6 addresses and other personal details may remain. Review the archive before sharing it, including when attaching it to an [issue](https://github.com/SCDevel/BDSM/issues).

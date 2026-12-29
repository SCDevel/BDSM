# Using mods

**Only use mods from people you trust.** A mod is a program: it can read, change and delete your files, and start other programs.

Put a mod's folder into `mods/`, next to `BDSM.exe`. Online Play and Bug Fixes are enabled by default. Other new mods start off. Use the checkboxes on the MODS page to choose which mods run the next time Bodycam starts. Green mods are running now. If you untick a running mod, it keeps running until Bodycam closes. Ticking it again keeps it enabled for the next launch.

Ticking a supported Lua mod can also start it in the main lobby, while you are alone and no game or party is open. Wait until the lobby has finished loading. The mod must already have been installed when Bodycam started, its files must still match those present at launch, and any required downloads must be ready. A queued start follows the last checkbox choice saved before initialization begins. Restart to use a newly added mod, a changed or replaced copy, or a mod that safe mode skipped.

Turning a mod on also enables its dependencies for the next restart. They must already be running for the selected mod to start immediately. The page says if a dependency is missing. If a mod is enabled but cannot start in the current session, use RESTART after resolving any missing files or dependencies. If the menu asks you to return to the lobby, you can try again there by unticking and ticking the mod.

If a mod is on but not running, the line below it says why, and whether a restart is needed:

- **Requires ... / Required files are missing:** turn on or install the mod that it needs, or press DOWNLOAD. A restart alone doesn't help.
- **It can't be started while the game runs, Version ... is loaded at the next start, Its files were changed since the game started:** restart Bodycam.
- **It failed to start, UE4SS could not start it, It did not confirm its start:** the mod is marked ERROR. Look in `data/ue4ss/UE4SS.log`. BDSM doesn't try again until the next start.

Changed files are found when you tick the mod, not while it is running.

**Files from websites:** some mods need files that they don't bring along. BDSM checks these when you turn the mod on. If any are missing or don't match, it shows the files, their size and their websites, and downloads them only if you agree. The website sees your IP address, as with any download.

**Updates:** press CHECK on the MODS page to look for newer versions of your mods. If you turned on updates of BDSM under ABOUT, this also happens once per start. UPDATE shows what would be installed and asks you first. Not every mod supports this.

**Modpacks:** a modpack is one file, such as `night-pack.toml`, that goes straight into `mods/`, without a folder. On the MODS page, the pack's mods appear below the pack name. The first time you turn the pack on, all its mods are turned on. Turning it off turns them off, and turning it on again brings back those that were on. You can also turn off single mods. If any mods are missing, select DOWNLOAD to review the list of missing mods, the download size and the warning before confirming. Updates come for the whole pack. Only use modpacks from people you trust.

**Finding mods:** search by name, or use Show to list only mods that are on, off, new, have problems or have updates.

**Errors:** a mod marked ERROR shows its last error on the page. A mod can keep working after an error.

## Settings and presets

SETTINGS shows a mod's settings. Most count at once. In somebody else's game, the host's settings can count instead of yours.

In mods that offer presets, use Presets to switch to settings that the author chose or save your own:

- SAVE keeps the current settings, under the name you type. In the tablet, presets are numbered instead.
- RENAME and DELETE are next to each preset that you saved.
- Saved presets are files in `presets/`. To share one, give the file to somebody. They put it into their `presets/` folder and find it in the menu after the next start.
- Keys are not part of presets.

Online Play and Bug Fixes hide the Presets controls. If you previously saved presets for either mod, their files stay in `presets/`.

## If your mods don't match the host's

When you press JOIN on the FRIENDS page and your mods differ, a page shows what differs. SYNC MODS asks the host for everything you need, and shows one list of what would change, with the sizes. If you agree, BDSM downloads the mods, turns mods on and off as needed, restarts the game and joins. Your own copies go to `mods-backup/`, and the MODS page can bring them back.

You can also decide for each mod.

If the host uses a mod that your version of BDSM can't read, you are told to update BDSM instead, and nothing is downloaded. BDSM 9.4.1-beta.1 and older only say that the host uses a different version of BDSM. If the host's version is too old for yours, the host has to update.

Mods are only sent between Steam friends, directly from the host, and only while the host's game is open to others. BDSM checks that you get the same files the host uses, but not what they do. Mods with DLLs or other Windows programs get an extra warning, because they can also get around BDSM's network block. Hosts can turn this off with "Mod sync" under "Host a game" on the PLAY page.

## Mods that come with BDSM

They are in the modpack **Built-in Mods**, which is on from the start. Turning off Built-in Mods also disables Online Play, so the PLAY and FRIENDS pages disappear the next time you start Bodycam. BDSM keeps these up to date unless you change their files, and doesn't bring them back if you delete them.

### Online Play

Adds the PLAY and FRIENDS pages: hosting, joining, parties, invites, passwords and getting a host's mods. It is on until you turn it off. Without it, you can only play alone. The "Show who joins and leaves" setting controls whether you see a message when a player joins or leaves.

### Bug Fixes

Repairs problems of Bodycam itself. It is on until you turn it off, and each fix can be turned off in its settings. Only for you: others don't need it.

### Zombies: Extended Edition

This mod is off until you turn it on. To start the copy that was installed when Bodycam launched, tick it on the MODS page in the solo main lobby. Wait for its row to turn green before opening a party or starting a match.

The updated mod requires a BDSM build that supports `live_start`. BDSM 9.4.1-beta.1 and older can't load it, and can't join a Steam game that needs it. To join a zombies match or lobby party on Steam, you need the same copy of the mod as the host if the host uses it. For a match already running in another mode, the join check skips Zombies. The host's settings count, except for the health indicators.

- **Difficulty:** Easy, Normal and Hard change ammo, boxes and special ammo together.
- **Ammo:** guns have a limited number of magazines. Hold R to see all rounds that are left. Walk over dead zombies to find ammo.
- **Boxes:** choose when mystery boxes refill. Red boxes give random guns with special ammo: hollow point, armor piercing, incendiary, tracer or cryogenic.
- **Health:** shows the health of zombies, and yours in the magazine check. Only for you.
- **Testing:** infinite health, and special ammo in every gun. The host can also change the ammo of the gun in hand in every mode, with `bdsm ammo <type>`: `hollow`, `piercing`, `incendiary`, `tracer`, `cryogenic` or `none`. Players without the mod don't see the effects.

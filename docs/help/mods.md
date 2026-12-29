# Using mods

**Only use mods from people you trust.** A mod is a program: it can read, change and delete your files, and start other programs.

Put a mod's folder into `mods/`, next to `BDSM.exe`. New mods are off, except for the two that BDSM itself is made of, see below. Tick them on the MODS page of the menu; they run from the next start. Green mods are running now.

If a mod needs other mods, turning it on turns those on too. The page says if one is missing.

**Files from websites:** some mods need files that they don't bring along. BDSM checks these when you turn the mod on. If any are missing or don't match, it shows the files, their size and their websites, and downloads them only if you agree. The website sees your IP address, as with any download.

**Updates:** press CHECK on the MODS page to look for newer versions of your mods. If you turned on updates of BDSM under ABOUT, this also happens once per start. UPDATE shows what would be installed and asks you first. Not every mod supports this.

**Modpacks:** to install several mods at once, enter the address of a modpack under "Add mods" on the MODS page. You see the mods, their size and a warning before anything is downloaded. Only use addresses from people you trust.

**Finding mods:** search by name, or use Show to list only mods that are on, off, new, have problems or have updates.

**Errors:** a mod marked ERROR shows its last error on the page. A mod can keep working after an error.

## Settings and presets

SETTINGS shows a mod's settings. Most count at once. In somebody else's game, the host's settings can count instead of yours.

Under Presets you can switch to settings that the mod's author chose, and save your own:

- SAVE keeps the current settings, under the name you type. In the tablet, presets are numbered instead.
- RENAME and DELETE are next to each preset that you saved.
- Saved presets are files in `presets/`. To share one, give the file to somebody. They put it into their `presets/` folder and find it in the menu after the next start.
- Keys are not part of presets.

## If your mods don't match the host's

When you press JOIN on the FRIENDS page and your mods differ, a page shows what differs. SYNC MODS asks the host for everything you need, and shows one list of what would change, with the sizes. If you agree, BDSM downloads the mods, turns mods on and off as needed, restarts the game and joins. Your own copies go to `mods-backup/`, and the MODS page can bring them back.

You can also decide for each mod.

Mods are only sent between Steam friends, directly from the host, and only while the host's game is open to others. BDSM checks that you get the same files the host uses, but not what they do. Mods with DLLs or other Windows programs get an extra warning, because they can also get around BDSM's network block. Hosts can turn this off with "Mod sync" under "Host a game" on the PLAY page.

## Mods that come with BDSM

BDSM keeps these up to date unless you change their files, and doesn't bring them back if you delete them.

### Online Play

Adds the PLAY and FRIENDS pages: hosting, joining, parties, invites, passwords and getting a host's mods. It is on until you turn it off. Without it, you can only play alone. Its setting "Show who joins and leaves" is about the messages for that.

### Bug Fixes

Repairs problems of Bodycam itself. It is on until you turn it off, and each fix can be turned off in its settings. Only for you: others don't need it.

### Zombies: Extended Edition

This mod is off until you turn it on. Everyone in a zombies match needs it, but it doesn't keep anyone from joining other modes. The host's settings count, except for the health indicators.

- **Difficulty:** Easy, Normal and Hard change ammo, boxes and special ammo together.
- **Ammo:** guns have a limited number of magazines. Hold R to see all rounds that are left. Walk over dead zombies to find ammo.
- **Boxes:** choose when mystery boxes refill. Red boxes give random guns with special ammo: hollow point, armor piercing, incendiary, tracer or cryogenic.
- **Health:** shows the health of zombies, and yours in the magazine check. Only for you.
- **Testing:** infinite health, and special ammo in every gun. The host can also change the ammo of the gun in hand in every mode, with `bdsm ammo <type>`: `hollow`, `piercing`, `incendiary`, `tracer`, `cryogenic` or `none`. Players without the mod don't see the effects.

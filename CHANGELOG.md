# Changes

## Put new changes below this line (for next release).

## 9.4.1-beta.5

For Bodycam 0.9.4 (build 27627648).

- For authors: `--play <id>` enables a map mod for one launch and hosts its first map when the lobby opens. Hosting requires Online Play. This also supports **Launch Map** in BDSM DevKit. See [Start options](docs/help/settings.md#start-options).
- For authors: `BDSM.sound` can play Bodycam's own sounds and supports direction and distance when played at a location. See [Sounds](docs/api/sounds.md#sounds-of-the-game).

## 9.4.1-beta.4

For Bodycam 0.9.4 (build 27627648).

- For authors: objects of an imported map can move and turn for all players, such as doors, lifts and platforms, with `match:move`. Players can stand on them. See [Moving objects](docs/api/maps-and-modes.md#moving-objects).
- For authors: imported maps can have animations of such objects, lights that belong to a gate and can be switched off, and an event for when the last player leaves a trigger. They can also show Bodycam's own characters with its animations. See [Map files](docs/modding/map-files.md).
- For authors: buttons of an imported map can move along with an object, such as an elevator. A script can lock them and change their text, ask for the number of the wave, and gets an event when a wave starts. See [Maps and modes](docs/api/maps-and-modes.md#the-match).
- For authors: imported maps can have texts that everyone sees, such as signs and screens, and a script can change them with `match:set_text`. See [Map files](docs/modding/map-files.md#texts).
- Prepared for the next BDSM DevKit: a map can be installed from Unreal, also while the game is closed.

## 9.4.1-beta.3

For Bodycam 0.9.4 (build 27627648).

- Added spacing and dividers to organize the in-game menu and mod pages. You can type into text fields directly on the tablet, and the text is easier to read.
- Removed the CONTROLS and NETWORK pages, and BDSM's shortcuts F7 and F10. The menu opens with the BDSM tab in the tablet, and the console with the key to the left of 1. `menu_key` and `console_key` in `bdsm.toml` no longer have an effect. Keys of mods are still set on the MODS page.
- For authors: `page:id_input` shows a mod ID generated from another field and supports manual overrides.
- For authors: mods can add [maps and game modes](docs/api/maps-and-modes.md) with `BDSM.add_map` and `BDSM.add_mode`. They appear on the PLAY page and in `bdsm maps`, and work with `bdsm host`. Mods can place zombie spawns and walkable ground, and start events for all players.
- For authors: a script can hide and show objects of an imported map, switch its zombie zones on and off, take players to its markers, and ask whether a gate is open. Events of triggers and buttons tell the host which player started them. See [Maps and modes](docs/api/maps-and-modes.md).
- For authors: mods can include maps created in other programs. A `.glb` file supplies the geometry, and `map.json` defines lights, player and zombie spawn points, triggers, buttons, gates, and the game's own doors and weapon boxes. See [Map files](docs/modding/map-files.md).
- For authors: imported maps can also use Bodycam's built-in meshes and materials. Nothing is copied from the game.
- For authors: mods can load Bodycam's own assets with [`BDSM.game_asset`](docs/api/game-assets.md) and place its meshes with `BDSM.place_asset`.
- Prepared for BDSM DevKit, a separate mod for authors: `BDSM.exe` can create projects in `projects/`, install them as mods and pack them as ZIP files. Projects for maps are complete Unreal projects. They open in your code editor or in Unreal; on Linux, `run-proton.sh` does that. Replace your `run-proton.sh` with the one from this version.
- For authors: a page keeps what the player typed in a field while it shows something else.
- For authors: pages of mods can show [pictures](docs/api/settings-page.md#pictures): a grid to choose from with `page:tiles`, and a large one with `page:picture`, which a mod can draw itself. `page:copy` shows a text to copy.

## 9.4.1-beta.2

For Bodycam 0.9.4 (build 27627648).

- Modpacks now have a main mod: a single file in `mods/` with one switch, its mods listed below it, and one address for updates. BDSM can download mods that are missing, and a pack can bring settings for its mods. See [Modpacks](docs/modding/modpacks.md).
- The mods that come with BDSM are in a modpack, **Built-in Mods**. Zombies: Extended Edition is still off by default.
- "Add mods" on the MODS page is removed. To add a modpack, put its file into `mods/`.
- For authors: `BDSM.exe --make-modpack <id>` writes the ZIP and the update file of a modpack.
- `./run-proton.sh --collect-logs` on Linux and `BDSM.exe --collect-logs` on Windows save the same redacted `logs.zip` that ABOUT creates. It is saved beside the executable, without starting the game or rotating logs. You can collect logs while Bodycam is running. Review the archive before sharing it. The Linux wrapper requires Steam and Proton.
- In the main lobby, while no game or party is open, ticking Zombies: Extended Edition or another supported Lua mod on the MODS page can start it without a restart. Mod authors can opt in with [`live_start` and `BDSM.start`](docs/api/start.md).
- The MODS page says below each mod why it isn't running: missing mods or files, changed files, a failed start, or that it needs a restart. Mods that failed to start are marked ERROR and listed under PROBLEMS.
- When you join a Steam game, BDSM first checks whether your version can use the host's mods. If not, you are told to update BDSM before SYNC MODS downloads anything.
- The updated Zombies: Extended Edition requires a BDSM build with `live_start` support. Players with 9.4.1-beta.1 or older can't join Steam games that use this mod, and are told that the host uses a different version. Other games are not affected.
- For authors: `bdsm` in `mod.toml` is the oldest version of BDSM that your mod runs with, and `builds` lists the builds of Bodycam that you tested your mod with. See [mod.toml](docs/modding/mod-toml.md).
- For authors: mods on the same computer can ask each other for something with [`BDSM.offer` and `BDSM.ask`](docs/api/calls.md), and [`BDSM.prompt`](docs/api/prompts.md) lets the player use things in the world with the game's interaction key.
- For authors: mods can show [their own models](docs/api/models.md) from `.glb` files, play [their own sounds](docs/api/sounds.md) and show [texts in their own style](docs/api/notices.md). [`BDSM.file`](docs/api/assets.md) finds a file in the mod's folder.
- Fixed a crash when changing maps after a mod added a custom `.glb` model.
- Online Play and Bug Fixes hide their Presets controls. Mod authors can hide these controls with `presets_enabled = false` in `mod.toml`. Saved preset files stay in `presets/`.

## 9.4.1-beta.1

For Bodycam 0.9.4 (build 27627648). The connection between players is the same as in 9.4.0, but playing with both versions together is not tested.

- Playing with others is now a mod of its own, **Online Play**, with the PLAY and FRIENDS pages. It is on by default. Turning it off removes the pages and commands.
- New mod **Bug Fixes**, on by default: repairs problems of Bodycam itself, each of which can be turned off. The first one is the crash of the lobby music when the game closes.
- Players who were kicked, blocked or had the wrong password now really leave the game, and see why. In 9.4.0 they could stay.
- When the host leaves, guests return to the lobby with a message. Bodycam could leave them on the map without a connection.
- After a party moved to another map, guests no longer miss messages and the LEAVE button.
- Messages that appear while a map loads are no longer lost.
- Problems with the internet connection are explained in plain words.
- If BDSM.exe and BDSM_PACKED.exe are both there, `run-proton.sh` starts BDSM_PACKED.exe and says so.
- A failed download no longer deletes the file from the last one.
- `--safe` and starting without mods after a crash keep Online Play and Bug Fixes, unless their files were changed.
- There are two versions of BDSM now. `BDSM.exe` is small and downloads its files from GitHub at its first start, after asking. `BDSM_PACKED.exe` has everything inside and needs no download. An updated 9.4.0 becomes the small one.
- Modpacks: enter an address under "Add mods" on the MODS page. BDSM shows the mods, their size and a warning before it downloads them. New mods stay off until you turn them on.
- The mods that come with BDSM are also a separate download, `BDSM-mods.zip`.
- For mod authors: mods can add pages to the menu, find out the map, mode and players, send texts to their copies in the games of other players, and read which mods are installed. New rows for pages: groups, text fields, progress and several buttons. See the [documentation](docs/README.md).
- For mod authors: an update file can describe a modpack with `[mods]`. Mods from a modpack can use the same file for their updates.

## 9.4.0

First full release, for Bodycam 0.9.4 (build 27627648). BDSM starts Bodycam for modding: with UE4SS, private games through Steam or by address, and a menu for mods. Anti-cheat is off, and the official servers can't be reached.

Everyone in a game needs this version of BDSM; players with an older one are told so. New since 9.4.0-beta.10:

**Playing with others**
- The FRIENDS page shows whether your mods match before you join.
- If they don't, SYNC MODS gets everything you need from the host at once: one list, one warning, then the game restarts and joins.
- LOBBY FOR ALL on the PLAY page, or `bdsm lobby`, takes everyone in your match back to the main lobby.
- Hosts can kick players, and block them. The PLAY page lists blocked players.
- The HOSTING page is gone. Mod sync, which lets friends download required mods, is now under "Host a game" on the PLAY page.
- Joining by address is only in the console now: `bdsm join`. New commands for the port: `bdsm port`, `bdsm port check` and `bdsm port set <port>`.
- Texts in the menu and messages are shorter and clearer.
- Games joined by address can have a password. It is never sent or saved.
- No more false messages about players who joined and left when the map changes.
- Guests in a party no longer see the host's buttons.

**Mods**
- Presets: switch a mod's settings at once, and save, name and share your own. They are files in `presets/`.
- Saved presets can be renamed, and all buttons of a preset are on one line. DELETE asks once more.
- Mods can name files on websites that they need. BDSM checks them by hash when you turn the mod on, and downloads missing ones only if you agree.
- Mods can be updated from the MODS page, if their author supports it. Nothing is installed without your agreement.
- Search and filter on the MODS page.
- The MODS page shows errors of mods.
- Downloads have a progress bar, and can be cancelled.
- Mods can name other mods that they need. Turning a mod on turns those on too.
- **Zombies: Extended Edition** 0.10.0 has a settings page and the presets Easy, Normal and Hard. Its ID is now `zombies_extended`; your settings are kept.

**When something goes wrong**
- After a crash, BDSM offers to start without mods this time. `BDSM.exe --safe` does it at any time.
- `logs.zip` has the logs of the last start too, and a summary of the last crashes.
- An updated Zombies mod is no longer listed as "not the copy that comes with BDSM" when the new version has fewer files.
- Text fields in the menu are readable while you type.
- The menu no longer opens twice if the tablet takes long to open.

**For mod authors**
- The API is documented in `docs/`, and split into separate files.
- `BDSM.settings_page`: your own window in the menu, with tabs, buttons, values and presets, with `settings_page = true` in `mod.toml`.
- `BDSM.host_options`: options that follow the host's. `personal = true` in `mod.toml` leaves an option to each player.
- `BDSM.set_option` changes an option of your mod and saves it.
- `BDSM.message` can show a text to another player.
- `needs`, `[presets]`, `[assets]` and `update` in `mod.toml`, and `BDSM.asset` for the path of a downloaded file.

**Not tested between two players yet:** SYNC MODS, kicking and blocking, passwords, and settings that follow the host. Updating a mod from a website has only passed automatic tests. Please report problems under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies may appear on the next map. If it happens, press LOBBY FOR ALL and start the match again.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM, so use the BDSM tab. `.pak` mods don't load.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. An earlier beta offers this update at the start, if updates are set to stable or beta.

## 9.4.0-beta.10

Tenth beta, for Bodycam 0.9.4 (build 27627648). Everyone in a game needs this version of BDSM; players with an older one are told so.

- You can host a match or open a party from inside another match. BDSM goes to the main lobby first and continues from there by itself. Players in the old match are disconnected and have to join again.
- Mods can name the game modes they belong to, with `modes` in `mod.toml`. Players can join other modes without the same version of such a mod. A party in the lobby still needs the same mods, because any mode can follow.
- If your mods don't match when you join a Steam friend, a page shows what differs and what you can do about each mod:
  - turn it on or off;
  - download the host's copy, and keep yours as a backup or delete it;
  - go back to the copy that comes with BDSM, if you changed it and the host didn't.
- Downloads come directly from the host through Steam. They only work between Steam friends. Before each one you see its size and a warning: a mod is a program that can reach your files, so only accept them from friends you fully trust. Mods with DLLs or other Windows programs get an extra warning. A new mod stays off until you turn it on. Hosts can turn this off under HOSTING.
- Any kind of mod can be sent, including DLLs and other files. BDSM sets no size limit: large mods are sent in parts of 256 KB. A downloaded mod is put in place at the next start.
- Mods with folders besides `Scripts` and `dlls` name them with `files` in `mod.toml`, so that they are compared and sent too.
- Copies that were replaced are in `mods-backup`, and the MODS page can bring them back.
- Bodycam can be closed and started again from the menu (PLAY and MODS) or with `bdsm restart`.
- **Zombies: Extended Edition** belongs to the zombies mode, so it no longer keeps anyone from joining a Team Deathmatch, for example.

**Please test:** this version passed all automatic checks, but these parts have not been played yet:
- downloading a mod from a host. Steam carried a message and a 256 KB part correctly on one computer, but not yet between two players;
- RESTART in the menu, and `bdsm restart`;
- hosting from inside another match;
- joining another mode without the same zombies mod. If BDSM doesn't recognise the host's mode, everyone still needs the same mods.

Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies may appear on the next map. This may work by now, but isn't confirmed. If it happens, go back to the main lobby with LEAVE and host the match with HOST.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** everyone in a zombies match needs the same version of the zombies mod, turned on. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab. `.pak` mods don't load.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.9

Ninth beta, for Bodycam 0.9.4 (build 27627648).

- **Zombies: Extended Edition**
  - Tracer hits draw a thin, dark blue border around the target instead of lighting it up.
  - Incendiary hits no longer look like splashing lava. Instead, small flames burn all over the body for as long as it is on fire.
  - A tracer hit no longer puts out a fire: every effect has its own time.
  - New "Health indicators" settings, off by default. Each player chooses them for themselves:
    - the health of zombies, as a bar above the head or as a percentage while your gun points at one;
    - your own health in the magazine check (hold R).

**Please test:** the new effects and health indicators have only been tried by a host so far, not by players who joined. Also not confirmed yet: infinite health against fast zombies, `bdsm ammo` outside of zombies, and the fix for the freeze at red boxes (beta 6). Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies appear on the next map. Then go back to the main lobby with LEAVE and host the match with HOST.
- Hosting again from inside a match can fail. Go back to the main lobby first.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** everyone in a game needs the same version of the zombies mod, turned on. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.8

Eighth beta, for Bodycam 0.9.4 (build 27627648).

- While you are in the main lobby, BDSM looks for a new version every minute and tells you on the screen. It never does this in a match, or when updates are off. To update, close the game and start BDSM again.
- **Zombies: Extended Edition**
  - Infinite health now also stops fast zombies, which killed at once when they grabbed a player. Deadly falls still kill.
  - Incendiary hits show a burst of glowing drops, and the target is in flames while it burns.
  - `bdsm ammo` works in every mode, not only in zombies matches. There, special ammo affects enemy players, but no teammates.

**Please test:** nothing in this beta has been tried in the game yet: the update message, infinite health against fast zombies, the fire, and `bdsm ammo` outside of zombies. The fix for the freeze at red boxes (beta 6) is also not confirmed yet. Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies appear on the next map. Then go back to the main lobby with LEAVE and host the match with HOST.
- Hosting again from inside a match can fail. Go back to the main lobby first.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** everyone in a game needs the same version of the zombies mod, turned on. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.7

Seventh beta, for Bodycam 0.9.4 (build 27627648).

- **Zombies: Extended Edition**
  - New "Testing" section in the settings, both off by default: infinite health for all players, and special ammo in every gun.
  - `bdsm ammo <type>` changes the ammo of the gun in your hand: hollow, piercing, incendiary, tracer, cryogenic or none. Only for the host.
  - Cryogenic hits show a burst of ice, and slowed zombies give off frost.
- For mods: `require("BDSM").command(name, usage, run)` adds a console command, `bdsm <name>`.

**Please test:** the zombies changes have not been tried in a match yet: infinite health, special ammo in every gun, `bdsm ammo` and the ice. The fix for the freeze at red boxes (beta 6) is also not confirmed yet. Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies appear on the next map. Then go back to the main lobby with LEAVE and host the match with HOST.
- Hosting again from inside a match can fail. Go back to the main lobby first.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** everyone in a game needs the same version of the zombies mod, turned on. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.6

Sixth beta, for Bodycam 0.9.4 (build 27627648).

- Party: OPEN PARTY on the PLAY page, or `bdsm party`, opens your main lobby to others. They join you there from the FRIENDS page or by invite. START then takes everyone to the match you chose.
- After a map vote, Steam friends now see the new map instead of the old one.
- **Zombies: Extended Edition**
  - Should fix the game freezing for the host when a red box is opened.

**Please test:** opening a party worked in a first try. Joining one, START, and the fix for red boxes have not been tried in a match yet. If the game freezes, please report what you did just before under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies appear on the next map. The same may happen when a party starts a zombies match. Then go back to the main lobby with LEAVE and host the match with HOST.
- Hosting again from inside a match can fail. Go back to the main lobby first.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** everyone in a game needs the same version of the zombies mod, turned on. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.5

Fifth beta, for Bodycam 0.9.4 (build 27627648).

- Clearer messages when joining doesn't work. If the mods differ, BDSM names each mod and what to do: turn it on or off, restart, or get another version. This needs the new version on both sides.
- Short messages on the screen: when you get connected or disconnected, when others can join your game, and when a player joins or leaves.
- While you host, your Steam friends in Bodycam can now see the names and versions of your required mods, not only a code for them.
- **Zombies: Extended Edition**
  - Walking over a dead zombie can give you ammo. Usually it is a random number of rounds, at most as many as fit into your gun. In the settings you choose the chance and the amount: random, a full magazine, or spare rounds too. Each body can be searched once, and only while ammo is limited.
  - A reload now always fills the gun if there are enough rounds. Before, it could swap a fuller magazine for an emptier one.
  - A gun of a player who joined could stay empty and not be reloaded any more. The host now completes such reloads.
  - After a map vote, boxes and starting guns begin anew, instead of keeping what happened on the last map.
- For mods: `require("BDSM").message(text)` shows a short text on the screen.

**Please test:** everything above. It was only tested outside of the game so far. Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known problems:**
- Zombies: after a map vote, no zombies appear on the next map. Go back to the main lobby with LEAVE and host again.
- Hosting again from inside a match can fail. Go back to the main lobby first.
- A player who joined reported that aiming down sights sometimes doesn't work fully. The cause isn't known yet.

**Known limits:** everyone in a game needs the same version of the zombies mod, turned on. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.4

Fourth beta, for Bodycam 0.9.4 (build 27627648).

- **Zombies: Extended Edition**, new red boxes. They now give a random gun like the other mystery boxes, instead of the guns from your loadout, and each gun has special ammo:
  - Hollow point: more damage. Armor piercing: no damage lost behind zombies and their helmets, and less behind walls. Incendiary: burns zombies for 5 seconds. Tracer: lights up the zombies you hit. Cryogenic: slows zombies for 4 seconds.
  - You choose the first round they are available, how many rounds until they refill, whether they give one gun or one per player, how much more ammo the guns have, and which kinds of ammo there are. A gun that nobody takes before the next refill is lost.
  - Damage and times of each kind can be adjusted. Tracers can also make lit zombies take more damage; that is off by default.
  - Holding R also shows the kind of ammo.
- Zombies: the host's settings now count for everyone in the game. Before, each player's own settings applied on their computer.
- Zombies: a box that refills now closes for all players, not only for the host.

**Please test:** the new red boxes and special ammo, alone and with several players. They were only tested outside of a match so far. Joining and inviting between two Steam accounts, Bodycam on Windows, and games over the internet haven't been tried yet either. Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known limits:** everyone in a game needs the same version of the zombies mod. Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.3

Third beta, for Bodycam 0.9.4 (build 27627648).

- BDSM now comes with a mod, **Zombies: Extended Edition**. It is off until you turn it on under MODS, and everyone in the game needs it.
  - Guns have a limited number of magazines. You choose how many for the starting gun, and the fewest and most for all other guns.
  - Holding R also shows all rounds that are left.
  - You choose when mystery boxes refill: every round, every few rounds, only once, or like in the normal game.
  - Limited ammo can be switched off, also during a match.
- Mods can group their settings into sections, which open and close in the menu. Settings are listed in the order the mod gives them. Older BDSM versions refuse mods that use sections.
- The ABOUT page can open the Bodycam and BDSM folders.
- The ABOUT page can collect the logs in one file, `logs.zip`, for a problem report. User names, Steam IDs and IP addresses are blanked out.
- Smaller changes: parts of UE4SS that BDSM never used are no longer included.

**Please test:** joining and inviting between two Steam accounts, zombies with the new mod and more than one player, Bodycam on Windows, and games over the internet. None of these has been tried yet. Report what works and what doesn't under Issues, with the `logs.zip` from the ABOUT page.

**Known limits:** send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join. The game's own PLAY button and party menu are not connected to BDSM yet, so use the BDSM tab.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have an earlier beta, it offers this update at the start, if updates are set to beta.

## 9.4.0-beta.2

Second beta, for Bodycam 0.9.4 (build 27627648).

- Host for Steam friends: choose the connection STEAM on the PLAY page. It goes through Steam's network, so no port should have to be forwarded. DIRECT still hosts by address.
- New FRIENDS page: see which friends are hosting, join them, or invite friends to your game. You both need BDSM, the same game version and the same required mods.
- Should fix a crash while the game closes, when the lobby's music player tried to load its next song.
- Looking for updates is now off until you choose stable or beta in the menu, under ABOUT.
- Mods and on/off options have a box to tick. It is green while the mod is running, so a mod that you untick stays green until the next start.
- The BDSM page in the tablet is a little darker and starts slightly lower.

**Please test:** joining and inviting between two Steam accounts, Bodycam on Windows, and games over the internet. None of these has been tried yet. Report what works and what doesn't under Issues, with `data/run/bdsm.log` and `data/ue4ss/UE4SS.log`.

**Known limits:** send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join.

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files. If you have beta 1, it offers this update at the start, unless updates are off.

## 9.4.0-beta.1

First beta, for Bodycam 0.9.4 (build 27627648).

- Starts Bodycam without anti-cheat and cut off from the official servers, with separate saves. Your game files are not changed.
- Private games by direct connection.
- UE4SS mods from the `mods` folder, with options. New mods stay off until you turn them on.
- A BDSM tab in the game's tablet, and `bdsm` commands in the console.
- Updates itself after asking, from the releases page: stable, beta or off.

**Please test:** Bodycam on Windows, and games over the internet. Neither has been tried yet. Report what works and what doesn't under Issues, with `data/run/bdsm.log` and `data/ue4ss/UE4SS.log`.

**Known limits:** no Steam invites yet, and hosting over the internet needs a forwarded UDP port (7777).

**Install:** put `BDSM.exe` into a new folder, outside the game's folder, and start it. On Linux, also download `run-proton.sh` and start that instead. You need your own copy of Bodycam from Steam; this download contains no game files.

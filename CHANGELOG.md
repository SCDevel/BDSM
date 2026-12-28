# Changes

## Put new changes below this line (for next release).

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

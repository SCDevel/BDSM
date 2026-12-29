# Playing with others

The game starts in the main lobby. Open BDSM's menu with the BDSM tab in the tablet, or with F7. Everything here is on its PLAY and FRIENDS pages. They belong to the mod Online Play, which is on unless you turn it off on the MODS page.

Everyone needs the same version of BDSM and Bodycam, and the same [required mods](mods.md).

## With Steam friends

1. One player presses OPEN PARTY on the PLAY page, with the connection STEAM, or hosts a match directly with HOST.
2. The others press JOIN next to that player on the FRIENDS page, or accept an invite sent from there. The page also says whether your mods match.
3. In a party, everyone meets in the host's lobby. The host chooses mode and map and presses START, which takes everyone along.
4. After the match, the host presses LOBBY FOR ALL to bring everyone back to the lobby. LEAVE only takes you back, and ends the game if you host it.

Send invites only to friends who already have Bodycam open through BDSM. Otherwise Steam starts their normal game, which can't join.

While you host, your Steam friends in Bodycam can see your map, port, game version, and the names and versions of your required mods.

## By address

Choose the connection DIRECT to host for players who type your address. For players on the internet, forward the UDP port (7777 by default) in your router to your computer, and allow it in your firewall. `bdsm port` in the console shows your address and port, `bdsm port check` tests the port from the internet, and `bdsm port set <port>` changes it from the next start.

Others join from the console with `bdsm join <ip>[:port] [password]`. The menu only joins Steam friends.

**Password:** type one on the PLAY page before you host, or leave it empty. Without one, anyone who can reach your address can join. The menu only takes typed text on the screen, not in the tablet, so the tablet has a button that switches over.

Players without the right password get into your game for a few seconds before they are removed. Your password is not sent and not saved, neither by you nor by those who join. The console shows what you type, though.

## Removing players

The PLAY page lists the players in your game.

- **KICK** removes a player. They can join again.
- **BLOCK** removes them and keeps them out of all your games. The PLAY page lists blocked players, with UNBLOCK.

BDSM gives every installation a random ID, which a host sees when you join. Blocking uses this ID, so somebody who installs BDSM anew counts as a new player. Removing relies on the other player's game doing as it is told, so somebody who changed their game could resist; they lose their character then. To be safe from strangers, use Steam or a password.

## Commands

F10 opens the console.

| Command | |
|---|---|
| `bdsm host <mode> <map>` | host a game through Steam, for example `bdsm host tdm airsoft` |
| `bdsm host <mode> <map> direct [password]` | host a game that others join by address |
| `bdsm party [direct [password]]` | open the main lobby to others; `bdsm host` then takes everyone along |
| `bdsm join <ip>[:port] [password]` | join a game or party by address |
| `bdsm port` | show your address and UDP port |
| `bdsm port check` | test whether players on the internet can reach the port |
| `bdsm port set <port>` | change the port (1024 to 65535) from the next start |
| `bdsm lobby` | host only: take everyone in the match back to the main lobby |
| `bdsm leave` | go back to the main lobby |
| `bdsm maps` | list maps and their modes |
| `bdsm assets [text]` | for [map makers](../modding/map-files.md): list the game's meshes and materials in `data/assets.txt` |
| `bdsm restart` | close Bodycam and start it again |
| `bdsm settings` | open the menu |
| `bdsm help` | list the commands, also those of mods |

# BDSM documentation

**Playing**
- [Playing with others](help/playing.md): hosting, joining, parties, passwords, kicking and blocking
- [Using mods](help/mods.md): turning mods on, presets, getting a host's mods, Zombies: Extended Edition
- [When something goes wrong](help/troubleshooting.md): crashes, connection problems, reports
- [Settings and files](help/settings.md): `bdsm.toml`, folders, start options

**Making mods**
- [Your first mod](modding/first-mod.md)
- [mod.toml](modding/mod-toml.md): every field, options, presets, needed mods, assets, updates
- [Modpacks](modding/modpacks.md): several mods with one switch and one update address, and how to publish them
- [Mods in games with others](modding/multiplayer.md): who needs the mod, the host's settings, modes
- [Map files](modding/map-files.md): maps that were made in another program

**API for mods**, `require("BDSM")`
- [Starting a mod](api/start.md): `start`
- [Options](api/options.md): `options`, `host_options`, `set_option`
- [Settings page](api/settings-page.md): `settings_page`
- [Menu page](api/menu-page.md): `menu_page`, `open_menu`
- [Files](api/assets.md): `asset`, `file`
- [Bodycam's assets](api/game-assets.md): `game_asset`, `place_asset`
- [Models](api/models.md): `model`
- [Sounds](api/sounds.md): `sound`
- [Keys](api/keys.md): `on_key`
- [Commands](api/commands.md): `command`, `reply`
- [Messages](api/messages.md): `message`
- [Notices](api/notices.md): `notice`
- [Game](api/game.md): `game`, `on_arrive`
- [Maps and modes](api/maps-and-modes.md): `add_map`, `add_mode`
- [Players](api/players.md): `players`, `on_players`
- [Messages between players' mods](api/player-messages.md): `send`, `on_receive`
- [Calls between mods](api/calls.md): `offer`, `ask`
- [Use prompts](api/prompts.md): `prompt`
- [Installed mods](api/mods.md): `mods`, `mod`, `mods_text`, `compare_mods`

Everything else that a mod can do comes from [UE4SS](https://docs.ue4ss.com/).

# Lua hot-reload proof of concept

Development only. Not shipped with BDSM. In-game behavior has not been verified.

1. Copy `dev/hot-reload-poc/` to `mods/hot-reload-poc/` next to the BDSM launcher, not into the Bodycam folder.
2. On BDSM’s **MODS** page, manually enable **Hot reload test (development only)** and turn off **Online Play**. Leave Online Play installed. Quit the game and restart normally through the BDSM launcher, with the guard active.
3. Edit and save `mods/hot-reload-poc/Scripts/payload.lua`. While alone in the main lobby, open the in-game console (`F10`) and run `bdsm hotreload`. No payload code is read or run at startup; the first successful `bdsm hotreload` loads it. A failed reload leaves the previously loaded payload in place, if any.
4. Run `bdsm hotping` to call the loaded `ping` callback. Close the console and press the key configured under **Test the loaded payload** (`F9` by default) to call the loaded `key` callback. Neither test reloads the file.

Reload, `hotping`, and the configured key all require you to be alone in the main lobby with Online Play installed but disabled for the current session.

Only this mod’s payload can be reloaded, and only on command. There’s no general Lua reload or automatic file watching. Restart through the launcher after changing the shell (`Scripts/main.lua` or `Scripts/candidate.lua`) or the manifest (`mod.toml`).

The restricted Lua environment is **not a security sandbox**. Use only trusted payloads; a payload can freeze the game or exhaust memory.

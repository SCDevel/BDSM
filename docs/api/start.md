# Starting a mod

## `BDSM.start(id, run)`

Set `live_start = true` in `mod.toml` to let players start your Lua mod by ticking its checkbox on the MODS page. The mod must have `Scripts/main.lua` and no `dlls` folder. In `main.lua`, call `BDSM.start` once with your mod's ID and a function that does all its initialization. Load the rest of your code and register hooks, keys and pages inside that function.

Older versions of BDSM reject `live_start` as an unknown manifest field and lack `BDSM.start`. To support those versions, omit `live_start` and initialize the mod directly in `main.lua`.

```lua
local BDSM = require("BDSM")

BDSM.start("my-mod", function()
    BDSM.command("hello", "bdsm hello    show a message", function()
        BDSM.message("Hello.")
    end)
end)
```

When Bodycam launches with your mod enabled and ready, BDSM calls `run` as part of loading `main.lua`. From the MODS page, BDSM schedules `run` on the game thread after loading `main.lua`. The menu marks the mod as running when `run` returns without error, so complete initialization inside `run`.

Starting from the MODS page requires the solo main lobby with no map transition, any required downloads ready, and all dependencies already running. The checked mod must be one UE4SS found when Bodycam launched, with the same files and no replacement pending. A session started without mods allows this only for the built-in mods permitted in that session. BDSM checks the last saved checkbox choice before calling `run`. After a queued start is cancelled, the player can try again by ticking the box. If an attempt reaches UE4SS and fails or times out, restart Bodycam to try again. Unticking a running mod takes effect at the next game start.

Initialize against the lobby as it exists when `run` is called. Validate prerequisites before changing game state or writing files. If `run` fails during a start from the MODS page, BDSM suppresses guarded callbacks and restores the shared command, menu page and host-option registrations. Changes your code already made to game state or files can persist.

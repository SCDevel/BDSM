# Your first mod

A mod is a [UE4SS](https://docs.ue4ss.com/) mod in Lua or C++, with a `mod.toml` that tells BDSM about it. The folder has the same name as the `id`:

```
mods/my-mod/mod.toml
mods/my-mod/Scripts/main.lua
```

`mod.toml`:

```toml
id = "my-mod"
name = "My mod"
version = "1.0.0"
side = "client"          # only affects the player who has it

[options.speed]
name = "Speed"
type = "number"
default = 1.0
min = 0.5
max = 2.0
```

`Scripts/main.lua`:

```lua
local BDSM = require("BDSM")

local options = BDSM.options("my-mod", function(key, value)
    print(("[my-mod] %s is now %s\n"):format(key, tostring(value)))
end)

BDSM.command("speed", "bdsm speed    show the speed", function()
    BDSM.message("The speed is " .. options.speed)
end)
```

1. Start the game through BDSM and tick the mod on the MODS page.
2. Press RESTART. The mod runs now, and SETTINGS shows its option.
3. Type `bdsm speed` in the console, which the key to the left of 1 opens.

What mods print goes to `data/ue4ss/UE4SS.log`.

To let players start a Lua mod from the MODS page while they are in the main lobby, see [`BDSM.start`](../api/start.md).

## Good to know

- Every mod has its own Lua state. Mods can't see each other's variables.
- Objects of the game can disappear at any time. Check `object:IsValid()` before you use one that you kept; reading one that is gone can crash the game.
- Loading assets or making objects inside of a blueprint hook can freeze the game. Do it a moment later, with `ExecuteInGameThreadWithDelay(1, function() ... end)`.
- BDSM never changes the game's files, and mods shouldn't either.
- The network block covers mods too: they reach Steam and the hosts that the player lists in `bdsm.toml`.
- Don't put files of the game into your mod.

[dev/example-mod](../../dev/example-mod) shows every kind of option and a settings page. [mods/zombies_extended](../../mods/zombies_extended) is a large mod that uses everything described here.

Next: [mod.toml](mod-toml.md), [mods in games with others](multiplayer.md).

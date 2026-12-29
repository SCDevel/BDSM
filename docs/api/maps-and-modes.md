# Maps and modes

Adds maps and game modes. They appear on the PLAY page, and work with `bdsm host` and `bdsm maps`.

```lua
local BDSM = require("BDSM")

local map = BDSM.add_map("my-mod", {
    id = "bunker",
    name = "The Bunker",
    base = "Asylum",
    on_start = function(match)
        -- build the map here, for the host and for guests
        match:zombie_zone({
            place = { X = 0, Y = 0, Z = 300 },
            size = { X = 4000, Y = 4000, Z = 1000 },
            spawns = { { X = -1500, Y = 1500, Z = 100 }, { X = 1500, Y = 1500, Z = 100 } },
        })
    end,
})
```

The player starts this map with `bdsm host zb bunker`.

## `BDSM.add_map(mod, options)`

| | |
|---|---|
| `id` | up to 40 lowercase letters, digits, `-` and `_`, starting with a letter or digit; for `bdsm host` |
| `name` | up to 40 characters; for the menu |
| `base` | the map of the game that is loaded, for example `"Asylum"`; see `bdsm maps` |
| `modes` | the modes it can be played in; `{ "zb" }` if left out |
| `folder` | a folder in your mod with an exported map, see [Map files](../modding/map-files.md); leave out if your mod builds the map itself |
| `on_start(match)` | called in each match on this map, on the computers of all players |

All players need the map, so the mod needs `side = "required"` in [mod.toml](../modding/mod-toml.md).

The game loads `base` as it is. Your mod adds its own things to it, and each player's computer has to build them: the game doesn't send them to guests.

## `BDSM.add_mode(mod, options)`

`id`, `name` and `on_start` are as above.

| | |
|---|---|
| `base` | the mode of the game that it is made from, for example `"tdm"` |
| `maps` | names of the game's maps and IDs of maps from mods; if left out, all maps that support `base` |

```lua
BDSM.add_mode("my-mod", {
    id = "asylum-tdm",
    name = "Asylum Team Deathmatch",
    base = "tdm",
    maps = { "Asylum" },
})
```

For [`BDSM.game()`](game.md), mod lists and `modes` in `mod.toml`, it counts as its `base`. If only the host has the mod, `on_start` is only called for the host.

## The match

Each match gets a new `match`. If both the map and the mode are from your mod, their `on_start` functions get the same one. After a map vote, the game goes on with its own maps and modes.

| | |
|---|---|
| `match.map`, `match.mode` | the IDs of the map and mode, or nil if it isn't from your mod |
| `match.role` | `"alone"`, `"host"` or `"guest"` |
| `match:is_zombies()` | whether this mode has zombies |
| `match:place(place)` | turns a place of the exported map into one in the game's world |
| `match:marker(name)` | a marker of the exported map with its `place` in the game's world, `yaw` and `size`, or nil |
| `match:open_gate(name)`, `match:close_gate(name)` | opens or closes a [gate](../modding/map-files.md#gates-and-buttons) of the exported map for all players. Only the host, or a player who is alone, can do this; returns false for guests, and if there is no such gate |
| `match:is_running()` | false once another map is loaded |
| `match:every(milliseconds, run)` | calls `run` again and again until the match is over, or `run` returns true |

Use `match:every` instead of UE4SS's loops. Those go on after the match, and using objects of a map that is gone can crash the game.

## Zombies

Both functions work for the host and for a player who is alone. For guests, and after the match, they do nothing and return nil. Places are in the game's world, in centimetres. `place` is the centre of a box and `size` its full size.

- `match:walkable({ place, size })`: lets zombies find their way in the box, also on solid things that your mod placed. The map needs to have ground for zombies already, as zombie maps do. Place your things first.
- `match:zombie_zone({ place, size, spawns })`: zombies of the game's waves appear at `spawns` while a player is in the box. Only in modes made from `zb`.

Both return something with `remove()`.

The game doesn't use a spawn that a living player can see. Put spawns behind walls or in side rooms, inside the box.

## Events

- `map:on_event(name, run)` and `mode:on_event(name, run)`: `run(event)` is called on the computers of all players who have the mod. `event` has the `name`, the `value` and the `match`.
- `match:fire(name, value?)`: starts an event. `value` is a text. Only the host, or a player who is alone, can do this. It returns false for guests and after the match.

```lua
map:on_event("power", function(event)
    BDSM.message("The power is " .. event.value .. ".")
end)

-- later, for the host:
match:fire("power", "on")
```

Names can have up to 64 letters, digits, dots, `-` and `_`. Name and value together can have up to 4095 bytes. Players who join later don't get earlier events.

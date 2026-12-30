# Maps and modes

Mods can add maps and game modes. These appear on the PLAY page and work with `bdsm host` and `bdsm maps`.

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
| `base` | the built-in map to load, such as `"Asylum"`. See `bdsm maps` |
| `modes` | the modes it can be played in; `{ "zb" }` if left out |
| `folder` | the folder in your mod that contains the exported map. Omit this option if the mod builds the map itself. See [Map files](../modding/map-files.md) |
| `on_start(match)` | called in each match on this map, on the computers of all players |

All players need the map, so the mod needs `side = "required"` in [mod.toml](../modding/mod-toml.md).

The game loads `base` as it is. Your mod builds its additions on each player's computer because the game does not send those additions to guests.

## `BDSM.add_mode(mod, options)`

`id`, `name` and `on_start` are as above.

| | |
|---|---|
| `base` | the built-in mode the custom mode is based on, such as `"tdm"` |
| `maps` | names of the game's maps and IDs of maps from mods; if left out, all maps that support `base` |

```lua
BDSM.add_mode("my-mod", {
    id = "asylum-tdm",
    name = "Asylum Team Deathmatch",
    base = "tdm",
    maps = { "Asylum" },
})
```

[`BDSM.game()`](game.md), mod lists and the `modes` field in `mod.toml` treat the custom mode as its `base` mode. If only the host has the mod, `on_start` is only called for the host.

## The match

Each match gets a new `match`. If both the map and the mode are from your mod, their `on_start` functions get the same one. After a map vote, the game goes on with its own maps and modes.

| | |
|---|---|
| `match.map`, `match.mode` | the map ID and mode ID, respectively. Each is `nil` if the corresponding map or mode is not from your mod |
| `match.role` | `"alone"`, `"host"` or `"guest"` |
| `match:is_zombies()` | whether this mode has zombies |
| `match:place(place)` | turns a place of the exported map into one in the game's world |
| `match:marker(name)` | a marker of the exported map with its `place` in the game's world, `yaw` and `size`, or nil |
| `match:open_gate(name)`, `match:close_gate(name)` | opens or closes a [gate](../modding/map-files.md#gates-and-buttons) of the exported map for all players. Only the host or a solo player can do this. Returns `false` for guests or if the gate does not exist |
| `match:is_gate_open(name)` | whether the gate is open. Guests can ask too |
| `match:hide(name)`, `match:show(name)` | hides or shows an object of the exported map for all players. Players can walk through a hidden one. In `map.json`, such an object is written [as a gate](../modding/map-files.md#gates-and-buttons). Returns as for gates |
| `match:lock_button(event)`, `match:unlock_button(event)` | locks or unlocks the buttons that start this event, for all players. Nobody sees or can use a locked button. A button that works once can be used again after it is unlocked. Returns `false` for guests, or if there is no such button |
| `match:set_button_text(event, text)` | changes what these buttons say, with up to 40 characters. Returns as above |
| `match:set_text(name, text)` | changes what a [text](../modding/map-files.md#texts) of the exported map says for all players, with up to 40 characters. Returns `false` for guests, or if there is no such text |
| `match:wave()` | the number of the game's wave, 0 before the first one. `nil` for guests and in modes without zombies |
| `match:move(name, options)`, `match:stop(name)`, `match:is_moving(name)`, `match:play(name, options?)`, `match:stop_playing(name)` | see [Moving objects](#moving-objects) |
| `match:animate(name, animation, options?)` | lets a [character](../modding/map-files.md#characters) of the exported map play another animation of the game, given by its path. `{ loop = false }` plays it once. Returns `false` for guests, or if the character or the animation does not exist or they have different skeletons |
| `match:teleport(player, marker)` | takes a player to a marker of the exported map. `player` is from [`BDSM.players()`](players.md) or an event. Returns `false` for guests, for a player who is not alive, or if the marker does not exist |
| `match:zone(name, on)` | switches a zombie zone of the exported map on or off. Zombies that are already there stay. Returns `false` for guests, in modes without zombies, or if the zone does not exist |
| `match:is_running()` | false once another map is loaded |
| `match:every(milliseconds, run)` | calls `run` again and again until the match is over, or `run` returns true |

Use `match:every` instead of UE4SS's loops. UE4SS loops continue after the match and can crash the game if they access objects from an unloaded map.

### Moving objects

```lua
map:on_event("call_lift", function(event)
    event.match:move("lift", { by = { Z = 400 }, seconds = 5 })
end)
```

Moves an object of the exported map for all players: doors, lifts, platforms. In `map.json`, it is [a gate with a `pivot`](../modding/map-files.md#gates-and-buttons). Players can stand on it and move with it.

| `options` | |
|---|---|
| `by` | how far, as `X`, `Y` and `Z` in centimetres |
| `turn` | how far it turns around its pivot, as `Pitch`, `Yaw` and `Roll` in degrees. It always takes the shorter way, so use several moves for more than half a turn |
| `seconds` | how long it takes, 1 if left out; 0 is at once |
| `smooth` | `false` for the same speed all the way. Otherwise it starts and ends slowly |

`by` and `turn` count from the object's place in the map, not from where it is now: `match:move("lift", { seconds = 5 })` brings it back. A new move replaces the one before.

`match:stop(name)` stops it where it is. Both return `false` for guests, or if there is no such object or it has no `pivot`. Guests can use `match:is_moving(name)` too. An object doesn't stop at walls or players.

`match:play(name)` plays an [animation](../modding/map-files.md#animations) of the exported map, `match:play(name, { loop = true })` again and again. The objects stay where it ends. `match:stop_playing(name)` stops them where they are. Both return `false` for guests, or if there is no such animation.

## Zombies

Both functions work for the host and for a player who is alone. For guests, and after the match, they do nothing and return nil. Places are in the game's world, in centimetres. `place` is the centre of a box and `size` its full size.

- `match:walkable({ place, size })`: lets zombies navigate inside the box, including on solid objects placed by your mod. The map must already have walkable ground for zombies, as zombie maps do. Place your objects before calling this function.
- `match:zombie_zone({ place, size, spawns })`: zombies of the game's waves appear at `spawns` while a player is in the box. Only in modes made from `zb`.

Both return an object with a `remove()` method when successful.

The game doesn't use a spawn that a living player can see. Put spawns behind walls or in side rooms, inside the box.

## Events

- `map:on_event(name, run)` and `mode:on_event(name, run)`: `run(event)` is called on the computers of all players who have the mod. `event` has the `name`, the `value` and the `match`. For triggers and buttons, the host also gets the `player` who started them, as in [`BDSM.players()`](players.md); for guests it is nil.
- `match:fire(name, value?)`: starts an event. `value` is a string. Only the host, or a player who is alone, can do this. It returns false for guests and after the match.

```lua
map:on_event("power", function(event)
    BDSM.message("The power is " .. event.value .. ".")
end)

-- later, for the host:
match:fire("power", "on")
```

In modes with zombies, BDSM starts the event `bdsm.wave` with each new wave. Its `value` is the number as a text:

```lua
map:on_event("bdsm.wave", function(event)
    if event.value == "5" then event.match:open_gate("exit") end -- does nothing for guests
end)
```

Names can have up to 64 letters, digits, dots, `-` and `_`. Name and value together can have up to 4095 bytes. Players who join later don't get earlier events.

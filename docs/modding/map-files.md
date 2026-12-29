# Map files

A map that was made in another program, such as Unreal Engine, is a folder in your mod with two files. BDSM builds it at the start of the match on each player's computer, without changing the game's files.

```
mods/my-mod/
  mod.toml          side = "required", files = ["map"]
  Scripts/main.lua
  map/map.glb       the geometry with its materials and textures
  map/map.json      lights, places for players and zombies, triggers
```

```lua
local BDSM = require("BDSM")

BDSM.add_map("my-mod", { id = "bunker", name = "The Bunker", base = "Asylum", folder = "map" })
```

See [`BDSM.add_map`](../api/maps-and-modes.md) for the other options. `on_start` is called after the map is built. If the files can't be used, the player sees a message, the log says why, and the match goes on with the game's own map.

## map.glb

A glTF 2.0 file with everything in it. The game's own importer reads it.

- Each piece needs a name of its own. Capital letters make no difference.
- Players can walk on the triangles of each piece. A solid piece can have up to 240,000 triangles; one with more is shown, but not solid.
- Pieces whose name starts with `NOCOL_` are not solid. Pieces whose name starts with `COL_` are solid, but not visible.
- The whole map can have up to 5,000 pieces, 2,000,000 triangles and 512 MB. In our test, a map of 200,000 triangles was imported in half a second.
- Files that require glTF extensions, for example compressed geometry, don't work. Baked lighting, Nanite and Blueprints are not part of glTF.

## map.json

All places and sizes are in centimetres and in Unreal's order: X, Y, Z, with Z up. `size` is the full size of a box, and `place` its centre. `yaw` is in degrees.

```json
{
  "format": 1,
  "starts": [ { "place": [0, 1500, 0], "yaw": -90 } ],
  "zones": [
    { "name": "main", "place": [0, 0, 200], "size": [3900, 3900, 390],
      "spawns": [ [-1700, -1700, 100], [1700, -1700, 100] ] }
  ],
  "lights": [
    { "type": "directional", "rotation": [-50, 30, 0], "intensity": 5 },
    { "type": "sky", "intensity": 1 }
  ],
  "markers": [ { "name": "desk", "place": [100, 200, 0], "yaw": 45 } ],
  "triggers": [ { "event": "entered", "place": [0, 1500, 100], "size": [1000, 600, 300] } ]
}
```

| | |
|---|---|
| `format` | always `1` |
| `starts` | where players' feet are at the start, and where players return if they leave the map or fall off; at least one is required |
| `zones` | in modes with zombies, they appear at `spawns` while a player is in the box, see [Zombies](../api/maps-and-modes.md#zombies) |
| `walkable` | boxes with `place` and `size` in which zombies can walk; if left out, the whole map |
| `lights` | see below |
| `markers` | places for your mod: `match:marker("desk")` returns the `place` in the game's world, the `yaw`, and the `size` if there is one |
| `triggers` | start an [event](../api/maps-and-modes.md#events) when a living player enters the box; `"once": false` for each time that the box was empty before |
| `hide_base` | `false` keeps the game's own map loaded; it is far away, but its sun and sky can still be seen |

Names and events can have up to 64 letters, digits, dots, `-` and `_`.

Zombies can walk on the map a few seconds after it was built. The game's own map is hidden once all players are on yours. With zombies, this takes at least 12 seconds.

### Lights

| | |
|---|---|
| `type` | `directional` (the sun), `sky`, `point` or `spot` |
| `intensity` | as in Unreal |
| `colour` | red, green and blue from 0 to 1; white if left out |
| `rotation` | pitch, yaw and roll in degrees, for `directional` and `spot` |
| `place`, `radius` | in centimetres, for `point` and `spot` |
| `outer`, `inner` | half of the angle of a `spot` in degrees |
| `shadows` | `false` for a light without shadows |

A `sky` also adds a daytime sky. Its light depends on the `directional` light. Once the game's own map is hidden, a map without lights is dark.

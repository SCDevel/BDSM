# Map files

An externally created map goes in a folder in your mod. It requires `map.json` and, if it uses custom geometry, `map.glb`. BDSM builds it at the start of the match on each player's computer, without changing the game's files.

The [BDSM DevKit](https://github.com/SCDevel/BDSM/tree/devkit), a project for Unreal Engine 5.7.4, writes these files for you. This page explains the file format for people who use other programs to make maps or want to edit the files by hand.

```
mods/my-mod/
  mod.toml          side = "required", files = ["map"]
  Scripts/main.lua
  map/map.glb       the geometry with its materials and textures
  map/map.json      lights, places for players and zombies, triggers, meshes of the game
```

```lua
local BDSM = require("BDSM")

BDSM.add_map("my-mod", { id = "bunker", name = "The Bunker", base = "Asylum", folder = "map" })
```

See [`BDSM.add_map`](../api/maps-and-modes.md) for the other options. `on_start` is called after the map is built. If BDSM cannot load the files, it displays a message, logs the reason, and continues the match on the game's own map.

## map.glb

A glTF 2.0 file containing the map geometry and its materials and textures. The game's own importer reads it.

- Each piece needs a name of its own. Capital letters make no difference.
- Players can walk on the triangles of each piece. A solid piece can have up to 240,000 triangles; one with more is shown, but not solid.
- Pieces whose name starts with `NOCOL_` are not solid. Pieces whose name starts with `COL_` are solid, but not visible.
- The whole map can have up to 5,000 pieces, 2,000,000 triangles and 512 MB. In our tests, importing 200,000 triangles took half a second. Building a map with a million solid triangles took 14 seconds, and the game paused during the build. Solid pieces take much longer than others.
- Files that require glTF extensions, such as extensions for geometry compression, are unsupported. Baked lighting, Nanite and Blueprints are not part of glTF.
- A texture that is grey everywhere is shown in red by the game's importer. Give one pixel a trace of colour to prevent this. The DevKit does so by itself.
- A map that uses only built-in meshes does not need `map.glb`.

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
| `buttons` | locations where players can press the interaction key. See Gates and buttons below |
| `gates` | pieces that can open. See Gates and buttons below |
| `texts` | words that everyone can read in the world. See Texts below |
| `doors` | the game's zombie doors, with `place` and `yaw`. Players push them open, and zombies break them |
| `boxes` | the game's weapon boxes, with `place` and `yaw`. A box gives the player a random weapon by default. Set `"loadout": true` to give the player their own loadout |
| `markers` | places for your mod: `match:marker("desk")` returns the `place` in the game's world, the `yaw`, and the `size` if there is one |
| `triggers` | start an [event](../api/maps-and-modes.md#events) when a living player enters the box; use `"once": false` to fire the event every time a living player enters an empty box. `left` is the name of an event for when the last player has left it |
| `assets` | meshes of the game, see below |
| `materials` | materials of the game, see below |
| `characters` | the game's own characters, see below |
| `sequences` | animations of gates with a `pivot`, see below |
| `hide_base` | `false` keeps the game's own map loaded; it is far away, but its sun and sky can still be seen |

Names and event names can be up to 64 characters long. Use only letters, digits, dots, `-` and `_`.

Zombies spawn only where no living player can see the spawn point. Place spawn points behind walls.

Players who join during a wave watch until it is over, as on the game's own maps. They then spawn on your map.

Zombies can walk on the map a few seconds after it was built. Unless `hide_base` is `false`, BDSM hides the game's own map once all players are on your map. In modes with zombies, this takes at least 12 seconds.

### Lights

| | |
|---|---|
| `type` | `directional` (the sun), `sky`, `point` or `spot` |
| `intensity` | as in Unreal for `directional` and `sky`; without a unit for `point` and `spot`: one candela is 625 |
| `colour` | red, green and blue from 0 to 1; white if left out |
| `rotation` | pitch, yaw and roll in degrees, for `directional` and `spot` |
| `place`, `radius` | in centimetres, for `point` and `spot` |
| `outer`, `inner` | half of the angle of a `spot` in degrees |
| `shadows` | `false` for a light without shadows |
| `gate` | the name of a gate that the light belongs to. It is off while the gate is open, and moves with it |

A `sky` also adds a daytime sky. Its light depends on the `directional` light. Once the game's own map is hidden, a map without lights is dark.

### Gates and buttons

```json
"gates": [ { "name": "exit", "pieces": ["Bars_1", "Bars_2"] } ],
"buttons": [ { "event": "open_exit", "text": "OPEN THE GATE", "place": [640, 30, 120], "opens": "exit" } ]
```

An open gate can't be seen, and everyone can walk through. Players who join later see it as it is at that time.

- `pieces` are names from `map.glb`. To add a built-in mesh to the `exit` gate, set `"gate": "exit"` in its `assets` entry. A map can have up to 50 gates with 100 pieces each.
- `buttons` can't be seen. They have a `text` of up to 40 characters, and start an event when a player uses them. With `"once": false` they can be used again and again.
- With `"gate": "lift"`, a button moves along with that gate, which needs a `pivot`: for example the button inside an elevator.
- Your mod can lock a button and change its text with [`match:lock_button` and `match:set_button_text`](../api/maps-and-modes.md#the-match).
- `opens` is the name of a gate that opens at the same time. Triggers can have it too.
- Your mod can use [`match:open_gate` and `match:close_gate`](../api/maps-and-modes.md#the-match).
- Objects that your mod hides and shows with `match:hide` and `match:show` are written in the same way, and count as gates.
- With a `pivot`, the gate can also move: `{ "name": "lift", "pieces": ["Platform"], "pivot": [0, 0, 100] }`. It is the place that the pieces turn around, for example the hinge of a door. Your mod moves them with [`match:move`](../api/maps-and-modes.md#moving-objects). Players can stand on them.

A map can have up to 100 buttons, 100 doors and 100 weapon boxes.

### Texts

```json
"texts": [ { "name": "wave", "text": "GET READY", "place": [0, 990, 200], "rotation": [0, -90, 0], "size": 30, "colour": [1, 0.6, 0.2] } ]
```

A sign, a clock or the picture of a screen. It needs a `name` and up to 40 characters of `text`, in one line. `place` is its middle, and it can be read from the side that its X points to: with a `rotation` of `[0, 0, 0]`, from the east. `size` is the height of the letters in centimetres, 30 if left out. It is lit like everything else, so it needs a light to be readable in the dark.

With `gate`, it belongs to a gate and moves with it. Your mod can change it with [`match:set_text`](../api/maps-and-modes.md#the-match). A map can have up to 100 texts.

### Animations

```json
"sequences": [
  { "name": "drawbridge", "seconds": 4, "tracks": [
    { "gate": "bridge", "keys": [[0, 0, 0, 0, 0, 0, 0], [3, 0, 0, 0, -90, 0, 0], [4, 0, 0, 0, -88, 0, 0]] }
  ] }
]
```

An animation moves gates that have a `pivot`. Your mod starts it with [`match:play`](../api/maps-and-modes.md#moving-objects).

Each entry of `keys` has the time in seconds, then how far the gate is from its place in X, Y and Z, and how far it is turned in pitch, yaw and roll. Between two entries it moves at the same speed and turns the shorter way. A map can have up to 50 animations, and a track up to 5,000 keys.

### Characters

```json
"characters": [
  { "name": "Patient", "mesh": "/Game/ZombiesPackV4/Zombie_Jocker/ZombieJocker",
    "animation": "/Game/Mocap_Zombie/Animations/RootMotion/AS_ZombieIdle_01", "place": [100, 200, 0], "rotation": [0, 90, 0] }
]
```

Characters and other animated meshes of the game. They are only for show: they don't walk or react, can't be hit, and players walk through them. A map can have up to 100.

| | |
|---|---|
| `mesh` | the path of a skeletal mesh |
| `animation` | the path of an animation for the same skeleton; if left out, it doesn't move |
| `loop` | `false` plays the animation only once |
| `place`, `rotation`, `scale` | as for `assets`. The place is usually at the feet |
| `gate` | the name of a gate that it belongs to |

Your mod can change what they do with [`match:animate`](../api/maps-and-modes.md#the-match).

### Meshes and materials of the game

A map can use what Bodycam already has. `map.json` only names it, and each player's game loads its own copy, so your mod has no files of the game.

```json
"assets": [
  { "asset": "/Game/Safe_House/meshes/SM_cardboards_02", "place": [100, 200, 0], "rotation": [0, 45, 0] }
],
"materials": [
  { "name": "M_Wall", "asset": "/Game/Asylum/Materials/Building/MI_BrickWall01_1" }
]
```

| `assets` | |
|---|---|
| `asset` | the path of a static mesh; up to 5,000 entries |
| `place` | where its own centre is, often at the bottom or in a corner |
| `rotation` | pitch, yaw and roll in degrees |
| `scale` | for X, Y and Z, up to 100; a negative number mirrors it |
| `solid` | `false` if players can walk through it. Some meshes never have a collision |

Each `materials` entry replaces the material with the matching `name` in `map.glb` with a built-in material.

BDSM skips missing meshes and materials and logs their names. An update of Bodycam can remove or change what your map uses.

To find meshes and materials, use the DEVKIT page of the mod BDSM DevKit. It shows them with pictures, sizes and paths, and makes them available in Unreal Engine.

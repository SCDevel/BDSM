# Bodycam's assets

Your mod can use the meshes, materials and other assets that come with Bodycam. Nothing is copied: each player's game loads its own.

`path` starts with `/Game/` and has no file ending, for example `/Game/Asylum/Materials/Building/MI_BrickWall01_1`. To find paths, use the DEVKIT page of the mod BDSM DevKit.

Call both functions on the game thread. The game waits while it loads an asset, so load large ones when a map starts.

## `BDSM.place_asset(path, options)`

Places a mesh in the world.

| Option | |
|---|---|
| `place` | required; centimetres in the world: `{ X = 0, Y = 0, Z = 0 }` |
| `rotation` | degrees: `{ Pitch = 0, Yaw = 0, Roll = 0 }` |
| `scale` | a number, or one for each axis: `{ X = 1, Y = 1, Z = 1 }`. Up to 100; a negative number mirrors the mesh |
| `solid` | `false` if players can walk through it. Some meshes never have a collision |
| `movable` | `true` if your mod moves it later |

Returns the actor. If the game has no such mesh, it returns nil and the problem, which is also in `UE4SS.log`.

```lua
local BDSM = require("BDSM")

local crate = BDSM.place_asset("/Game/Safe_House/meshes/SM_cardboards_02", {
    place = { X = 100, Y = 200, Z = 0 },
    rotation = { Yaw = 45 },
})
```

The mesh goes away when the map changes. To remove it earlier, call `crate:K2_DestroyActor()`.

Only this player sees the mesh. In a game with others, each copy of your mod has to place it. Solid meshes must be in the same place for everyone.

## `BDSM.game_asset(path)`

Loads an asset of any type and returns it, for example a material. For a Blueprint, it returns the class. If the game has no such asset, it returns nil and the problem.

```lua
local wall = BDSM.game_asset("/Game/Asylum/Materials/Building/MI_BrickWall01_1")
if crate and wall then crate.StaticMeshComponent:SetMaterial(0, wall) end
```

The asset stays loaded until the map changes. After that, ask for it again and don't use the old one: Unreal may have deleted it.

An update of Bodycam can rename or remove assets, so always check for nil.

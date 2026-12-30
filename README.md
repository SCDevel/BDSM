# BDSM DevKit

An Unreal Engine 5.7.4 project for making maps for [BDSM](https://github.com/SCDevel/BDSM), the mod loader for Bodycam. You build a level, place spawn points for players and zombies, and export the level as a BDSM mod.

The kit has no files from Bodycam. To use a Bodycam mesh, place a box of the same size in the editor. Each player's copy of Bodycam shows the real mesh in place of the box.

## Set up

1. Download a [release](https://github.com/SCDevel/BDSM/releases) named BDSM DevKit, or clone this branch: `git clone -b devkit --single-branch https://github.com/SCDevel/BDSM.git BDSM-DevKit`
2. Install Unreal Engine **5.7.4**. Other versions are incompatible with the game.
3. Compile the plugin:
   - Linux: `./build.sh`. If Unreal is not in `~/UnrealEngine/5.7.4`, use `UE=/path/to/unreal ./build.sh`
   - Windows: open `BDSMDevKit.uproject` and let Unreal compile it. Compiling the plugin on Windows requires Visual Studio with C++ support. The Windows build has not been tested yet.
4. Open `BDSMDevKit.uproject`. On our computer, the first launch took about 6 minutes while Unreal compiled shaders. Subsequent launches took less than 30 seconds.
5. Open **BDSM DevKit** from the toolbar or the **Window** menu. Choose the folder with `BDSM.exe`.

## Make a map

`Content/Example/Example` is a small finished map. For a new one:

1. Create a level in `Content` and add meshes, materials and lights.
2. Search for `BDSM` in **Place Actors**, and add these:

| Actor | |
|---|---|
| BDSM Map Settings | the mod's id and the map's name; one is required |
| BDSM Player Start | where players start; at least one is required |
| BDSM Zombie Zone | zombies appear while a player is in this box |
| BDSM Zombie Spawn | where zombies spawn. Place it inside a zombie zone and out of players' sight |
| BDSM Trigger | starts an event in your script when a player enters |
| BDSM Button | starts an event when a player uses it with the interaction key; it can't be seen, so place it on a mesh |
| BDSM Weapon Box | the game's box with a random weapon, or with the player's loadout |
| BDSM Zombie Door | the game's door; players push it open, and zombies break it |
| BDSM Marker | a place that your script can look up |
| BDSM Walkable Box | limits where zombies can walk. If you add no walkable boxes, zombies can walk anywhere on the map. |
| BDSM Game Asset | one of Bodycam's own meshes |

3. Select **Check Map**. Click a name in the list to select that actor.
4. Select **Export Map**. The mod is written to `mods/<id>` in the BDSM folder. Turn it on under MODS, and choose the map under PLAY.

The name in the Outliner is the name in your script. The first export creates `mod.toml` and `Scripts/main.lua`. Subsequent exports replace only the `map` folder, preserving your edits to those two files.

### Gates

A gate is a mesh that can open: it disappears for all players, and everyone can walk through. Select the mesh and add `Gate` to its **Tags** in the Details panel. Its name in the Outliner is the gate's name. To make several meshes one gate, give each the tag `Gate:name`.

To open it, enter its name under **Opens Gate** in a button or trigger, or call `match:open_gate("name")` in your script.

## Use the game's meshes

1. Start Bodycam with BDSM, open the console in the main lobby and enter `bdsm assets`. This takes a few minutes and writes a list of names and sizes to `data/assets.txt`.
2. Search for a mesh in the **BDSM DevKit** window and double-click it to place it.

The editor only shows a box, as the real mesh stays in the game. To see the result, export the map and play it.

To show one of the game's materials on your own meshes, add it under **Materials** in the BDSM Map Settings.

## What is exported

- **Yes:** static meshes, also instanced ones and foliage; landscapes (not tested yet); materials, drawn onto textures; directional, sky, point and spot lights.
- **No:** Blueprint logic, sounds, effects, decals, fog, post-processing, animations, rect lights, brushes and baked light. Write map logic in Lua. See [Maps and modes](https://github.com/SCDevel/BDSM/blob/main/docs/api/maps-and-modes.md).
- A mesh without collision can be walked through. A mesh that is hidden in game but has collision is an invisible wall.
- The kit exports the simpler fallback mesh for each Nanite mesh.

Limits and the file format are in [Map files](https://github.com/SCDevel/BDSM/blob/main/docs/modding/map-files.md).

## Without the editor

```
./export.sh /Game/Example/Example                          check a level
./export.sh /Game/Example/Example ../BDSM/mods/example-map check and export it
./check.sh                                                 check this repo
```

`Tools/make_example.py` shows how to build a level with a script. Blueprints and Python can use the functions of `BDSMMapLibrary`, such as `CheckMap`, `ExportMap`, `FindGameMeshes` and `PlaceGameAsset`.

## Licence

Licensed under the MIT License. See [LICENSE](LICENSE). This project is not affiliated with the developers of Bodycam or with Epic Games.

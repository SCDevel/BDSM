# BDSM DevKit

Tools for making mods and maps for [BDSM](https://github.com/SCDevel/BDSM), the mod loader for Bodycam:

- **`mod/`** is a mod for BDSM. It adds the page DEVKIT to the BDSM menu, where you create and maintain your own mods, look at the game's own meshes and materials, and make preview pictures of them.
- **`unreal/`** is an Unreal Engine 5.7.4 project. You build a level, place spawn points for players and zombies, use Bodycam's meshes and materials, and export the level as a BDSM mod.

The DevKit has no files from Bodycam, and doesn't take models or textures out of the game. Unreal shows a box with preview pictures, which each author makes on their own computer. In the game, each player's copy of Bodycam shows the real mesh.

## Set up

1. Clone this branch: `git clone -b devkit --single-branch https://github.com/SCDevel/BDSM.git BDSM-DevKit`
2. Copy the folder `mod` to `mods/devkit` in the BDSM folder, start Bodycam with BDSM, and turn on **BDSM DevKit** on the MODS page. The mod needs a version of BDSM newer than 9.4.1-beta.2.
3. Install Unreal Engine **5.7.4**. Other versions are incompatible with the game.
4. Compile the plugin:
   - Linux: `unreal/build.sh`. If Unreal is not in `~/UnrealEngine/5.7.4`, use `UE=/path/to/unreal unreal/build.sh`
   - Windows: open `unreal/BDSMDevKit.uproject` and let Unreal compile it. This requires Visual Studio with C++ support. The Windows build has not been tested yet.
5. Open `unreal/BDSMDevKit.uproject`. On our computer, the first launch took about 6 minutes while Unreal compiled shaders. Subsequent launches took less than 30 seconds.
6. In the level editor's toolbar, open the **BDSM** menu, select **Settings** and choose the folder with `BDSM.exe`.

## Projects

You work on a **project**, in the folder `projects` next to `BDSM.exe`. A **mod** is made of it, which players install. Open DEVKIT in the BDSM menu:

1. **NEW PROJECT**: enter a name and choose what to start from, an empty Lua mod or one with examples.
2. Under **Editor**, choose the program that opens your projects: VS Code, VSCodium, Zed, Kate or Sublime Text.
3. Select **MANAGE** next to a project:
   - **OPEN** shows it in your editor, **FOLDER** in the file manager.
   - **INSTALL** puts it into your own `mods` folder. Turn it on, and restart the game from the MODS page. After a change, select **UPDATE** and restart again.
   - **PACKAGE** writes a ZIP file to `packages`. Others extract it into their `mods` folder.
   - **Details** changes the name, the version, who needs the mod, the mods it needs and other entries of `mod.toml`. Comments in the file are kept.

Only `mod.toml`, `Scripts`, `dlls` and what `files` in `mod.toml` names become part of the mod. Notes and other files in the project stay with you.

## Bodycam's meshes and materials

In the main lobby, open DEVKIT in the BDSM menu and select **ASSETS**:

- Search, or open folders, to find meshes and materials. **Show** switches between meshes, materials, all and your favourites.
- Select one to see it as a live picture that you can turn and zoom, with its size, triangles, collision and path.
- **Asset list for Unreal**: select MAKE once, and again after an update of Bodycam. It takes about a minute.
- **Previews**: make pictures for the assets listed on the page, or for all. You can stop at any time and continue later.

In Unreal, select **Bodycam Assets** in the **BDSM** menu to show them in the Content Browser. New previews appear there while the game makes them.

- Drag a mesh into the level. It appears as a box of the right size, with its preview pictures on the sides.
- Drag a material onto one of your own meshes. The game shows the real material.

Lists and pictures are in `data/devkit` in the BDSM folder. They come from the game: don't share them or add them to a mod.

## Make a map

`unreal/Content/Example/Example` is a small finished map. For a new one:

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

3. Select **Check Map** in the **BDSM** menu. Click a name in the list to select that actor.
4. Select **Export Map**. The mod is written to `mods/<id>` in the BDSM folder. Turn it on under MODS, and choose the map under PLAY.

The name in the Outliner is the name in your script. The first export creates `mod.toml` and `Scripts/main.lua`. Subsequent exports replace only the `map` folder, preserving your edits to those two files.

### Gates

A gate is a mesh that can open: it disappears for all players, and everyone can walk through. Select the mesh and add `Gate` to its **Tags** in the Details panel. Its name in the Outliner is the gate's name. To make several meshes one gate, give each the tag `Gate:name`.

To open it, enter its name under **Opens Gate** in a button or trigger, or call `match:open_gate("name")` in your script.

## What is exported

- **Yes:** static meshes, also instanced ones and foliage; landscapes (not tested yet); materials, drawn onto textures; directional, sky, point and spot lights.
- **No:** Blueprint logic, sounds, effects, decals, fog, post-processing, animations, rect lights, brushes and baked light. Write map logic in Lua. See [Maps and modes](https://github.com/SCDevel/BDSM/blob/main/docs/api/maps-and-modes.md).
- A mesh without collision can be walked through. A mesh that is hidden in game but has collision is an invisible wall.
- The kit exports the simpler fallback mesh for each Nanite mesh.

Limits and the file format are in [Map files](https://github.com/SCDevel/BDSM/blob/main/docs/modding/map-files.md).

## For development

```
unreal/export.sh /Game/Example/Example                             check a level
unreal/export.sh /Game/Example/Example <BDSM>/mods/example-map     check and export it
unreal/check.sh                                                    check this repo
```

`unreal/Tools/make_example.py` shows how to build a level with a script. Blueprints and Python can use the functions of `BDSMMapLibrary`, such as `CheckMap`, `ExportMap`, `FindGameMeshes` and `PlaceGameAsset`.

## Licence

Licensed under the MIT License. See [LICENSE](LICENSE). This project is not affiliated with the developers of Bodycam or with Epic Games.

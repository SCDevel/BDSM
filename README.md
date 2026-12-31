# BDSM DevKit

Tools for making mods and maps for [BDSM](https://github.com/SCDevel/BDSM), the mod loader for Bodycam:

- **`mod/`** is a mod for BDSM. It adds the page DEVKIT to the BDSM menu, where you create and maintain your own mods, look at the game's own meshes and materials, and make preview pictures of them.
- A map gets its own Unreal Engine 5.7.4 project, with a plugin from the DevKit. You build a level, place spawn points for players and zombies, use Bodycam's meshes and materials, and export the level as a BDSM mod.

The DevKit has no files from Bodycam. To show the game's models and textures in a level, and to play its sounds, Unreal reads them from the Bodycam that is installed on your computer. They stay in memory: levels, projects, mods and ZIP files only have the asset's path, and each player's copy of Bodycam shows the real mesh. Bodycam's licence forbids copying its content and taking it apart. If you don't want Unreal to read it, turn off **Show Models of the Game** in **Project Settings > Plugins > BDSM DevKit**.

## Set up

1. Clone this branch: `git clone -b devkit --single-branch https://github.com/SCDevel/BDSM.git BDSM-DevKit`
2. For maps, install Unreal Engine **5.7.4**. Other versions are incompatible with the game. Then compile the plugin:
   - Linux: `unreal/build.sh`. If Unreal is not in `~/UnrealEngine/5.7.4`, use `UE=/path/to/unreal unreal/build.sh`
   - Windows: Unreal compiles it when you open a project. This requires Visual Studio with C++ support. The Windows build has not been tested yet.
3. Copy the folder `mod` to `mods/devkit` in the BDSM folder, start Bodycam with BDSM, and turn on **BDSM DevKit** on the MODS page. The mod needs BDSM 9.4.1-beta.4 or later. **Launch Map** and in-game playback of Bodycam's sounds need 9.4.1-beta.5 or later.

The first start of Unreal took about 6 minutes on our computer, because it compiles shaders. Later starts took less than 40 seconds.

## Projects

You work on a **project**, in the folder `projects` next to `BDSM.exe`. A **mod** is made of it, which players install. Open DEVKIT in the BDSM menu:

1. Select **NEW PROJECT** and enter a name. DevKit generates the project ID as you type. Enter a custom ID to override it, or clear the ID field to use the suggestion. Under **Start from**, choose an empty Lua mod, one with examples, or an Unreal map.
2. Under **Code editor**, choose the program that opens your projects: VS Code, VSCodium, Zed, Kate or Sublime Text.
3. Select **MANAGE** next to a project:
   - **OPEN** shows it in your editor, **FOLDER** in the file manager. A map has **UNREAL** and **CODE** instead of OPEN.
   - **INSTALL** puts it into your own `mods` folder. Turn it on, and restart the game from the MODS page. After a change, select **UPDATE** and restart again.
   - **PACKAGE** writes a ZIP file to `packages`. Others extract it into their `mods` folder.
   - **Details** changes the name, the version, who needs the mod, the mods it needs and whether it can start without a restart. Everything else in `mod.toml` stays as it is, comments too.

Only `mod.toml`, `Scripts`, `dlls` and what `files` in `mod.toml` names become part of the mod. Notes, the Unreal project and other files stay with you.

## Bodycam's meshes and materials

In the main lobby, open DEVKIT in the BDSM menu and select **ASSETS**:

- Search, or open folders, to find meshes and materials. **Show** switches between meshes, materials, all and your favourites.
- Select one to see it as a live picture that you can turn and zoom, with its size, triangles, collision and path.
- **Asset list for Unreal**: select **MAKE** once. Use **UPDATE** after a Bodycam update or if the list is missing sounds. It takes about a minute.
- **Previews**: optionally generate thumbnails for the listed assets or for all assets. Unreal loads real models and animations directly from Bodycam. You can stop generating thumbnails and resume later.

In Unreal, select **Bodycam Assets** in the **BDSM** menu to show them in the Content Browser. New previews appear there while the game makes them.

- Drag a mesh into the level. It appears with its real shape and main textures.
- Drag a material onto one of your own meshes. The game shows the real material; Unreal shows its main textures, without effects such as dirt, wetness and layers.
- Unreal finds Bodycam through Steam. If it doesn't, set the folder in **Project Settings > Plugins > BDSM DevKit**. Without Bodycam, a mesh appears as a box of the right size, with its preview pictures on the sides.
- Should Unreal close while it reads an asset, it leaves that one out from the next start on. To try again, for example after an update, delete `data/devkit/unreadable.txt`.

Lists and pictures are in `data/devkit` in the BDSM folder. They come from the game: don't share them or add them to a mod.

## Make a map

1. Make a project with one of these templates, and select **UNREAL**. The level is `Content/Levels/Map`:
   - **Unreal: map** is a small yard with walls, lights, player and zombie spawns, a button and a gate.
   - **Unreal: zombies map** is a facility with two floors, an elevator and a courtyard, made of Bodycam's own assets. Players start generators to open the next areas. The Level Blueprint has comments. Unreal shows [the game's real models](#bodycams-meshes-and-materials) if Bodycam is installed.
2. Change it as you like. Add meshes, materials and lights. Right-click the place in the level and choose **Add BDSM Item**, or drag an item from the category **BDSM** in **Place Actors** (**Window** > **Place Actors**):

| Actor | |
|---|---|
| BDSM Map Settings | the game's map below this one, and materials to replace; one is required |
| BDSM Player Start | where players start; at least one is required |
| BDSM Zombie Zone | zombies appear while a player is in this box |
| BDSM Zombie Spawn | where zombies spawn. Place it inside a zombie zone and out of players' sight |
| BDSM Trigger | starts an event in the Level Blueprint or your script when a player enters |
| BDSM Button | starts an event when a player uses it with the interaction key; it can't be seen, so place it on a mesh. Attach it to a mesh that moves, and it moves along |
| BDSM Weapon Box | the game's box with a random weapon, or with the player's loadout |
| BDSM Zombie Door | the game's door; players push it open, and zombies break it |
| BDSM Text | words that everyone can read, up to 40 characters: a sign or the picture of a screen. Set its text, size and colour; the Level Blueprint can change the text. It needs a light to be readable in the dark |
| BDSM Marker | a place for the Level Blueprint or your script, such as the target of a teleport |
| BDSM Walkable Box | limits where zombies can walk. If you add no walkable boxes, zombies can walk anywhere on the map. |
| BDSM Game Asset | one of Bodycam's own meshes. **Repeat** puts it next to itself along its X, Y and Z, for floors, walls and rows; **Step** is the distance, or 0 for side by side |
| BDSM Character | one of Bodycam's own [characters](#characters) or other animated meshes |

3. Select **Check Map** in the **BDSM** menu. Click a name in the list to select that actor. **Show Collision** in the same menu shows where players are blocked; pieces made with **Repeat** keep their look there.
4. Select **Export And Install**. It writes the map to the folder `map` of your project, and puts the mod into your `mods` folder: at once if the game runs, or else when BDSM starts the next time. **Export Map** only does the first part.
5. With **Online Play** enabled in BDSM, select **Launch Map** in Unreal. Bodycam starts with the project's mod enabled for this launch and hosts its first map. Unreal's views pause until you close the game. This requires BDSM 9.4.1-beta.5 or later.

A map is only loaded when Bodycam starts, so close the game before you launch the next version. To play the map without Unreal, turn the mod on under MODS, restart the game from that page, and choose the map under PLAY.

Unreal and Bodycam share the graphics card. If the computer gets slow, close Unreal while you play.

The name in the Outliner is the name in your script. An export only replaces the folder `map` and `Scripts/blueprint.lua`, so your changes to `Scripts/main.lua` stay.

### Logic

Build it in the Level Blueprint, with nodes for gates, objects, messages, players, sounds and zombies: see [Blueprints](docs/blueprints.md). Or write it in Lua, in `Scripts/main.lua`: see [Maps and modes](https://github.com/SCDevel/BDSM/blob/main/docs/api/maps-and-modes.md). Both work together.

### What is in the project

| `projects/<id>` | |
|---|---|
| `mod.toml`, `Scripts`, `map` | the mod. Unreal writes `map` |
| `<id>.uproject`, `Config` | the Unreal project |
| `Content` | your level, materials and other assets |
| `Sounds` | make this folder for WAV files that the Level Blueprint plays |
| `Plugins/BDSMDevKit` | the DevKit's plugin. **UNREAL** on the DEVKIT page replaces it with a newer one, so don't change it |
| `Saved`, `Intermediate`, `DerivedDataCache` | made by Unreal; you can delete them while it is closed |

You can also open the `.uproject` file yourself. If you move the project out of `projects`, choose the folder with `BDSM.exe` under **Settings** in the **BDSM** menu to see Bodycam's assets.

### Gates

A gate is a mesh that can open: it disappears for all players, and everyone can walk through. Select the mesh and add `Gate` to its **Tags** in the Details panel. Its name in the Outliner is the gate's name. To make several meshes one gate, give each the tag `Gate:name`.

To open it, enter its name under **Opens Gate** in a button or trigger, use **Open Gate** in the Level Blueprint, or call `match:open_gate("name")` in your script.

### Characters

A BDSM Character shows one of Bodycam's animated meshes, such as a person, and can play one of the game's animations. It is only scenery: it doesn't walk or react, can't be hit, and players walk through it.

1. In the game, make or update the **Asset list for Unreal** on the page ASSETS. Lists from older versions have no characters.
2. Place a **BDSM Character** in the level, and choose its **Mesh** in the Details panel. Then choose an **Animation**. The list only offers animations for the same skeleton.
3. Turn off **Loop** to play the animation once. To change it during a match, use **Play Animation** in the Level Blueprint.

Unreal shows the character playing its selected animation, with an arrow showing which way it faces. The editor reads the mesh and animation from the installed game and saves only their paths. Cloth simulation and facial morphs are omitted in the preview. If a mesh is unavailable, Unreal shows a capsule. To disable real previews, turn off **Show Models of the Game** in Project Settings > Plugins > BDSM DevKit and restart Unreal. A map can have up to 100 characters.

## What is exported

- **Yes:** static meshes, also instanced ones and foliage; landscapes (not tested yet); materials, drawn onto textures; directional, sky, point and spot lights.
- **As a script:** the [Level Blueprint](docs/blueprints.md), including the sounds it plays and the Level Sequences it starts.
- **By path:** Bodycam meshes, materials, character animations and sounds.
- **No:** Blueprints of other actors, sounds placed in the level, effects, decals, fog, post-processing, custom character animations, rect lights, brushes and baked light.
- A mesh without collision can be walked through. A mesh that is hidden in game but has collision is an invisible wall.
- The kit exports the simpler fallback mesh for each Nanite mesh.

Limits and the file format are in [Map files](https://github.com/SCDevel/BDSM/blob/main/docs/modding/map-files.md).

## For development

```
unreal/new.sh <folder>                                             make a project, as the DEVKIT page does
unreal/make_template.sh                                            make the template's level again
unreal/export.sh /Game/Example/Example                             check a level
unreal/export.sh /Game/Example/Example <BDSM>/mods/example-map     check and export it
unreal/check.sh                                                    check this repo
```

`unreal/Development.uproject` is for work on the plugin in `mod/plugins`, with a larger example map. `unreal/Tools/make_levels.py` makes the example and the level of the template, and shows how to build a level with a script. Blueprints and Python can use the functions of `BDSMMapLibrary`, such as `CheckMap`, `ExportMap`, `FindGameMeshes` and `PlaceGameAsset`.

## Licence

Licensed under the MIT License. See [LICENSE](LICENSE). This project is not affiliated with the developers of Bodycam or with Epic Games.

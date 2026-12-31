# Changes

## Unreleased

- **Real models in Unreal:** BDSM Game Asset shows the mesh itself with its main textures instead of a box, also with Repeat and on gates, doors and elevators. Bodycam's materials show their textures on your own meshes too. Unreal reads them from the installed game and never saves them: levels, projects and mods still only have the asset's path. Materials are simplified, without effects such as dirt, wetness and layers. Without Bodycam on the computer, Unreal shows the boxes as before. Turn it off in Project Settings > Plugins > BDSM DevKit.
- **Real characters in Unreal:** BDSM Character shows Bodycam's own character, playing its animation, instead of a capsule.
- **Sounds of the game:** the Content Browser lists Bodycam's own sounds, and a double-click plays them. The nodes Play Sound For All and Play Sound At Marker can play them in a map, with direction, without a file in your mod. New node Stop Sound For All. They need an updated asset list and a newer BDSM than 9.4.1-beta.4. See [Sounds](docs/blueprints.md#sounds).
- **Show Collision** in the **BDSM** menu of Unreal shows where players are blocked. Assets have the same collision shapes in Unreal as in Bodycam.
- **Launch Map** in the **BDSM** menu of Unreal starts Bodycam and hosts the map of the project, after it was installed once. It needs a newer BDSM than 9.4.1-beta.4.

## 0.2.0

It needs BDSM 9.4.1-beta.4 or newer.

- **Export And Install** in the **BDSM** menu of Unreal exports the map and updates the mod in one step.
- New template **Unreal: zombies map**: a facility with two floors, an elevator with a button inside, six generators and a courtyard, made of Bodycam's own assets. Its Level Blueprint has comments.
- [Recipes](docs/blueprints.md#recipes) for doors, elevators, generators, alarms and traps.
- Floors, walls and rows with one item: **Repeat** of BDSM Game Asset puts it next to itself along X, Y and Z.
- Buttons can be attached to an object that moves, such as the cabin of an elevator.
- New item BDSM Text for signs and screens, and the node Set Text to change it for all players. In the zombies template, screens show the number of the wave.
- New nodes Lock Button, Unlock Button, Set Button Text and Get Current Wave, and the event On Wave Started.
- The node menu of a map's Level Blueprint only shows nodes that work in Bodycam.
- Problems of a Level Blueprint have a link to the node, and the message after a check has a link to the first problem.
- Move doors, lifts and platforms from the Level Blueprint: Move Object, Move Object Back, Stop Object and Is Object Moving. What is attached to an object moves along, and players can ride on it.
- Animate objects with Unreal's Level Sequences, and start them with Play Sequence.
- New item BDSM Character: one of Bodycam's own characters or other animated meshes, with one of the game's animations. Update the asset list on the DEVKIT page once to choose them.
- Lights can be hidden and shown, and can belong to a gate.
- New events and nodes: On Left of a trigger, Get Player Location, Is Player Alive, Turn Light On and Off, Is Light On, and Play Sound At Marker.
- Unreal's timers, Select, Multi Gate, enums and rotators work in Level Blueprints.

## 0.1.0

First version, for Unreal Engine 5.7.4. It needs BDSM 9.4.1-beta.3 or newer.

- New page DEVKIT in the BDSM menu. Create projects from templates, open them in your editor, change their details, install them as mods and pack them as ZIP files.
- Each map is an Unreal project of its own in `projects/<id>`, with a small example level, a script and the DevKit's plugin. It opens from the DEVKIT page, and you install or pack it like any other project.
- The same page shows the game's assets: search Bodycam's meshes and materials, view them as live pictures, keep favourites, and make previews for Unreal.
- Bodycam's meshes and materials appear in Unreal's Content Browser with their previews. Drag them into the level or onto your own meshes.
- Place players, zombies, triggers, buttons, gates, doors and weapon boxes in a level: right-click in it and choose **Add BDSM Item**, or use the category **BDSM** in Place Actors.
- Check a map and export it from the **BDSM** menu in Unreal's menu bar or toolbar.
- Build a map's logic in its Level Blueprint: open gates, hide objects, show messages, teleport players, play sounds and switch zombie zones, together with Unreal's flow control, variables, lists, maths and text. The export turns it into a script. Nodes that can't work in Bodycam are marked when you compile. See [Blueprints](docs/blueprints.md).
- The map template has an example of it: the button opens the gate after two seconds.
- New Project shows the generated ID as you type a name. You can still enter your own ID.
- Project names, search terms and other text fields accept keyboard input inside the tablet.

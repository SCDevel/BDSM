# Changes

## Unreleased

- Build a map's logic in its Level Blueprint: open gates, hide objects, show messages, teleport players, play sounds and switch zombie zones, together with Unreal's flow control, variables, lists, maths and text. The export turns it into a script. Nodes that can't work in Bodycam are marked when you compile. See [Blueprints](docs/blueprints.md).
- The map template has an example of it: the button opens the gate after two seconds.
- New Project shows the generated ID as you type a name. You can still enter your own ID.
- Project names, search terms and other text fields accept keyboard input inside the tablet.

## 0.1.0

First version, for Unreal Engine 5.7.4. It needs a version of BDSM newer than 9.4.1-beta.2.

- New page DEVKIT in the BDSM menu. Create projects from templates, open them in your editor, change their details, install them as mods and pack them as ZIP files.
- Each map is an Unreal project of its own in `projects/<id>`, with a small example level, a script and the DevKit's plugin. It opens from the DEVKIT page, and you install or pack it like any other project.
- The same page shows the game's assets: search Bodycam's meshes and materials, view them as live pictures, keep favourites, and make previews for Unreal.
- Bodycam's meshes and materials appear in Unreal's Content Browser with their previews. Drag them into the level or onto your own meshes.
- Place players, zombies, triggers, buttons, gates, doors and weapon boxes in a level: right-click in it and choose **Add BDSM Item**, or use the category **BDSM** in Place Actors.
- Check a map and export it from the **BDSM** menu in Unreal's menu bar or toolbar.

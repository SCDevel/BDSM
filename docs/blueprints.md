# Blueprints

You can build the logic of a map in its **Level Blueprint**. Bodycam can't load Blueprints of others, so **Export Map** translates it into a script, `Scripts/blueprint.lua`. Each export writes that file again: don't change it.

**The Blueprint runs on the host's computer, and the nodes of BDSM act for all players.** You don't need replication.

## Start

The template **Unreal: map** has an example: its button opens the gate after two seconds.

1. Select a button or trigger in the level, and open the Level Blueprint: **Blueprints** > **Open Level Blueprint** in the toolbar.
2. Right-click in the graph and add its event, **On Used** or **On Entered**.
3. Right-click and choose nodes from the category **BDSM**. For a node that needs something from the level, such as a gate, drag it from the Outliner into the graph and connect it.
4. Select **Compile**. Nodes that can't work in Bodycam are marked, with the reason. The export stops until they are fixed.
5. Select **Export Map** in the **BDSM** menu, and **UPDATE** on the project's page in the game.

What Print String writes, and errors while playing, are in `data/ue4ss/UE4SS.log` with `[Blueprint]` in front.

## Events

| Event | |
|---|---|
| Event BeginPlay | the match on this map has started |
| On Entered, of a BDSM Trigger | a player entered; gives the player |
| On Left, of a BDSM Trigger | the last player left; gives the player. If the trigger works only once, so does this |
| On Used, of a BDSM Button | a player used it; gives the player |
| On Player Joined, On Player Left, of BDSM Map Settings | another player joined or left; gives the player or the name. Those who were there from the start are not announced |

## Nodes of BDSM

| Node | |
|---|---|
| Open Gate, Close Gate, Is Gate Open | a [gate](../README.md#gates): an actor with the tag `Gate` |
| Move Object, Move Object Back, Stop Object, Is Object Moving | see [Moving objects](#moving-objects) |
| Play Sequence, Stop Sequence | see [Animations](#animations) |
| Play Animation | lets a [BDSM Character](../README.md#characters) play another animation of the game |
| Hide Object, Show Object | a mesh, game asset, character or light of the level. Players can walk through a hidden one. To have it hidden at first, use Hide Object after Event BeginPlay |
| Show Message, Show Message To Player | a text at the top of the screen of all players, or of one, for three seconds |
| Get Players, Get Number Of Players, Get Player Name | who is in the game, without bots |
| Get Player Location, Is Player Alive | where a player is in the game's world. For the distance to something, use Unreal's Distance (Vector) with Get Marker Place |
| Teleport Player | takes a living player to a BDSM Marker, whose centre is at their feet |
| Play Sound For All | plays a WAV file for all players. Put it into the folder `Sounds` of your project, then choose it in the node |
| Play Sound At Marker | the same at a BDSM Marker. The farther away a player is, the quieter it is; it doesn't change while it plays |
| Turn Light On, Turn Light Off, Is Light On | a light of the level |
| Switch Zone On, Switch Zone Off | a BDSM Zombie Zone. Zombies that are already there stay |
| Get Marker Place | where a marker is in the game's world |
| Start Script Event | starts an event of your own script: `map:on_event("name", ...)` |

### Moving objects

**Move Object** moves and turns a mesh, game asset, character, light or gate for all players: doors, lifts, platforms. Players can stand on it and ride along.

- **Offset** and **Turn** count from the object's place in the level, not from where it is now. An Offset of 0 is its place in the level, and **Move Object Back** takes it there.
- It turns around its own pivot. For a door, set the pivot to the hinge in Unreal's modelling tools, or attach the door to a small mesh at the hinge and move that one.
- It always turns the shorter way. For more than half a turn, use several nodes or a [Level Sequence](#animations).
- What is attached to the object in the Outliner moves along: meshes, game assets, characters and lights. Buttons, triggers and markers stay where they are.
- **Completed** runs when it has arrived. If another node moves or stops it before that, it doesn't run.
- It doesn't stop at walls or players.

### Animations

For a movement with several steps, build it on Unreal's own timeline:

1. **Cinematics** > **Add Level Sequence** in the toolbar. Its actor is then in the level.
2. In the Sequencer, add the objects with **Add Actor Track**, and set keys for their **Transform**.
3. Close the Sequencer before you export, so that everything is back in its place.
4. Drag the actor of the sequence from the Outliner into the Level Blueprint, and connect it to **Play Sequence**.

The export writes the movement of meshes, game assets, characters and lights: place and rotation, but not scale. Everything else in a sequence is left out, and the check names it: cameras, sounds, visibility. The objects stay where the sequence ends; **Move Object Back** takes them to their place in the level. A map can have up to 50 sequences.

Players can be kept in variables and lists, and compared. **Is Valid** tells whether a player is still in the game.

## Nodes of Unreal

| | |
|---|---|
| Flow | Branch, Sequence, Delay, Retriggerable Delay, For Loop, For Each Loop, While Loop, Do Once, Do N, Flip Flop, Gate, Multi Gate, Select, Switch on Int, String, Name and enums |
| Timers | Set Timer by Event and by Function Name, Clear, Pause and Unpause Timer, and the other timer nodes |
| Values | Boolean, Byte, Integer, Float, String, Name, Text, Vector, Rotator and enums; variables of these types, and arrays of them |
| Calculation | maths, comparisons, logic, random numbers, texts, Format Text, conversions |
| Your own | functions, custom events and collapsed graphs |

## What doesn't work

- Event Tick: for something that is done again and again, use **Set Timer by Event** with **Looping**.
- Timelines: use [Move Object](#moving-objects) or a [Level Sequence](#animations).
- Input, casts, physics, widgets, sets, maps and structures other than Vector and Rotator.
- Blueprints of your own actors. Only the Level Blueprint is translated, and the folder `Content/Blueprints` is not exported.
- Events of other actors than those above.

## Good to know

- Each match starts with new variables. Delays end with the match.
- A loop without an end is stopped after 1,000,000 nodes, with an error in the log.
- Gates and objects that are hidden, shown or moved count together: up to 50 on a map. Each such object needs a name of its own.
- An object that is hidden or shown can't belong to a gate at the same time. Open Gate and Close Gate do the same with a gate.
- Two players at the same marker get in each other's way. Use a marker for each.
- Sounds have no direction, also those at a marker. They are tested with 16-bit WAV files under Proton. The export copies those that are used to `map/sounds`, and removes other WAV files there.
- Your own code can run next to the Blueprint, in `Scripts/main.lua`. If yours is from an older project, the export tells you which line it needs.

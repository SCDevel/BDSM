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
| On Used, of a BDSM Button | a player used it; gives the player |
| On Player Joined, On Player Left, of BDSM Map Settings | another player joined or left; gives the player or the name. Those who were there from the start are not announced |

## Nodes of BDSM

| Node | |
|---|---|
| Open Gate, Close Gate, Is Gate Open | a [gate](../README.md#gates): an actor with the tag `Gate` |
| Hide Object, Show Object | a mesh or game asset of the level. Players can walk through a hidden one. To have it hidden at first, use Hide Object after Event BeginPlay |
| Show Message, Show Message To Player | a text at the top of the screen of all players, or of one, for three seconds |
| Get Players, Get Number Of Players, Get Player Name | who is in the game, without bots |
| Teleport Player | takes a living player to a BDSM Marker, whose centre is at their feet |
| Play Sound For All | plays a WAV file for all players. Put it into the folder `Sounds` of your project, then choose it in the node |
| Switch Zone On, Switch Zone Off | a BDSM Zombie Zone. Zombies that are already there stay |
| Get Marker Place | where a marker is in the game's world |
| Start Script Event | starts an event of your own script: `map:on_event("name", ...)` |

Players can be kept in variables and lists, and compared. **Is Valid** tells whether a player is still in the game.

## Nodes of Unreal

| | |
|---|---|
| Flow | Branch, Sequence, Delay, Retriggerable Delay, For Loop, For Each Loop, While Loop, Do Once, Do N, Flip Flop, Gate, Switch on Int, String and Name |
| Values | Boolean, Byte, Integer, Float, String, Name, Text and Vector; variables of these types, and arrays of them |
| Calculation | maths, comparisons, logic, random numbers, texts, Format Text, conversions |
| Your own | functions, custom events and collapsed graphs |

## What doesn't work

- Event Tick, timelines, input, casts, physics, widgets, sets, maps and structures other than Vector.
- Blueprints of your own actors. Only the Level Blueprint is translated, and the folder `Content/Blueprints` is not exported.
- Events of other actors than those above.

## Good to know

- Each match starts with new variables. Delays end with the match.
- A loop without an end is stopped after 1,000,000 nodes, with an error in the log.
- Gates and objects that are hidden or shown count together: up to 50 on a map. Each such object needs a name of its own.
- An object can't belong to a gate at the same time.
- Two players at the same marker get in each other's way. Use a marker for each.
- Sounds have no direction. They are tested with 16-bit WAV files under Proton. The export copies those that are used to `map/sounds`, and removes other WAV files there.
- Your own code can run next to the Blueprint, in `Scripts/main.lua`. If yours is from an older project, the export tells you which line it needs.

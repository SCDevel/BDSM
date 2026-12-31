# Blueprints

You can build the logic of a map in its **Level Blueprint**. Bodycam can't load Blueprints of others, so **Export Map** translates it into a script, `Scripts/blueprint.lua`. Each export writes that file again: don't change it.

**The Blueprint runs on the host's computer, and the nodes of BDSM act for all players.** You don't need replication.

## Start

The template **Unreal: map** has an example: its button opens the gate after two seconds.

1. Select a button or trigger in the level, and open the Level Blueprint: **Blueprints** > **Open Level Blueprint** in the toolbar.
2. Right-click in the graph and add its event, **On Used** or **On Entered**.
3. Right-click and choose nodes from the category **BDSM**. For a node that needs something from the level, such as a gate, drag it from the Outliner into the graph and connect it.
4. Select **Compile**. Nodes that can't work in Bodycam are marked, with the reason. The export stops until they are fixed.
5. Select **Export And Install** in the **BDSM** menu. With **Online Play** enabled in BDSM 9.4.1-beta.5 or later, select **Launch Map**.

What Print String writes, and errors while playing, are in `data/ue4ss/UE4SS.log` with `[Blueprint]` in front.

## Events

| Event | |
|---|---|
| Event BeginPlay | the match on this map has started |
| On Entered, of a BDSM Trigger | a player entered; gives the player |
| On Left, of a BDSM Trigger | the last player left; gives the player. If the trigger works only once, so does this |
| On Used, of a BDSM Button | a player used it; gives the player |
| On Player Joined, On Player Left, of BDSM Map Settings | another player joined or left; gives the player or the name. Those who were there from the start are not announced |
| On Wave Started, of BDSM Map Settings | a new wave of zombies has started; gives its number |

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
| Play Sound For All | plays a sound for all players: one of [Bodycam's own](#sounds), or a WAV file from the folder `Sounds` of your project |
| Play Sound At Marker | the same at a BDSM Marker. The farther away a player is, the quieter it is |
| Stop Sound For All | stops a sound, wherever it plays |
| Lock Button, Unlock Button | nobody can use a locked button, and its text disappears. Unlock Button also makes one usable again that works only once |
| Set Button Text | the text of a button, up to 40 characters |
| Set Text | what a BDSM Text says, up to 40 characters |
| Get Current Wave | the number of the wave, or 0 before the first one and in other modes |
| Turn Light On, Turn Light Off, Is Light On | a light of the level |
| Switch Zone On, Switch Zone Off | a BDSM Zombie Zone. Zombies that are already there stay |
| Get Marker Place | where a marker is in the game's world |
| Start Script Event | starts an event of your own script: `map:on_event("name", ...)` |

### Moving objects

**Move Object** moves and turns a mesh, game asset, character, light or gate for all players: doors, lifts, platforms. Players can stand on it and ride along.

- **Offset** and **Turn** count from the object's place in the level, not from where it is now. An Offset of 0 is its place in the level, and **Move Object Back** takes it there.
- It turns around its own pivot. For a door, set the pivot to the hinge in Unreal's modelling tools, or attach the door to a small mesh at the hinge and move that one.
- It always turns the shorter way. For more than half a turn, use several nodes or a [Level Sequence](#animations).
- What is attached to the object in the Outliner moves along: meshes, game assets, characters, lights, buttons and texts. Triggers and markers stay where they are.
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

## Sounds

The nodes for sounds list the WAV files of your project first, then Bodycam's own sounds. Type a part of the name to search. To listen to the game's sounds, open **Bodycam Assets** in the **BDSM** menu, set the filter **Bodycam Sound**, and double-click one. Unreal reads it from the installed game. Of a sound cue, which mixes others in the game, you hear one of those.

| | Bodycam's own sounds | WAV files |
|---|---|---|
| At a marker | players hear where it comes from, and it changes while they move | no direction, and as loud as the distance is at the start |
| In the map | only the path; every player has the sound | the export copies those that are used to `map/sounds`, and removes other WAV files there |
| Needs | BDSM 9.4.1-beta.5 or later for in-game playback | tested with 16-bit WAV files under Proton |

Some of the game's sounds have no end, such as wind: **Loops** in their details says so. Use **Stop Sound For All** for them. A player who joins later doesn't hear a sound that is already playing.

To add sounds to an older list, open **DEVKIT → ASSETS** and select **UPDATE** under **Asset list for Unreal**.

## Recipes

Drag the actors from the Outliner into the graph, and connect them to the nodes that need them. The template **Unreal: zombies map** has the elevator and the generators with all their nodes.

**Door with a button.** Place a BDSM Button next to the door, and right-click in the graph while it is selected to add its **On Used** event.

1. On Used → **Move Object**: the door, Offset `290, 0, 0`, 2 seconds. Make the door a little thinner than the wall, so that it disappears in it.
2. For a door that swings, leave the Offset at 0 and set the Z of Turn to 90. It turns around its pivot; see [Moving objects](#moving-objects).
3. To close it again, turn off **Once** of the button. On Used → **Flip Flop**: A → Move Object, B → **Move Object Back**.

**Lift.** A platform with a BDSM Trigger on it, whose **Once** is off.

1. On Entered → **Is Object Moving** → **Branch**. Only go on if it is false.
2. **Move Object**: the platform, Offset `0, 0, 400`, 4 seconds → **Delay**, 3 seconds → **Move Object Back**, 4 seconds.

The trigger stays at the bottom, so players there call the lift.

**Elevator with a button inside.** A cabin, a BDSM Button on its wall, a door on each floor, and a BDSM Button next to each door as a call button. Attach the button in the cabin to the cabin: drag it onto the cabin in the Outliner. Turn off **Once** of all three.

1. The On Used of each button → a **Custom Event**, Ride.
2. Ride → **Lock Button** for all three, so that nobody can use them on the way. They disappear.
3. **Branch** with a Boolean variable, Lift Up. If it is false: **Move Object Back**: the lower door → **Move Object**: the cabin, Offset `0, 0, 400`, 5 seconds → **Move Object**: the upper door, Offset `0, 150, 0` → set Lift Up to true. If it is true, the same the other way, with **Move Object Back** for the cabin.
4. **Set Button Text** of the button in the cabin: GO UP or GO DOWN → **Unlock Button**: that one, and the call button on the floor where the cabin is not.

Each Move Object goes on when the movement is over, so the doors only open when the cabin is there. Leave no gap between the cabin and the floor: zombies don't cross 35 cm.

A door can have two halves that slide into the wall: build two walls with the doorway, one behind the other, and leave a little more than the thickness of the door between them. To move both halves at once, start each **Move Object** from its own output of a **Sequence** node, and go on from the second.

**Screen with the wave.** A mesh of a screen, a BDSM Text just in front of it, and a weak light: On Wave Started → **Set Text**. For its Text, connect a **Format Text** node with `WAVE {Wave}`, and connect Wave to it.

**Generator from a wave on.** A BDSM Button with the text GENERATOR 2: FROM WAVE 2 and **Once** off, and a light.

1. Event BeginPlay → **Turn Light Off**.
2. On Used → **Branch** with **Get Current Wave** >= 2. If it is false → **Show Message**. If it is true → **Lock Button** → **Turn Light On** → **Open Gate**.
3. Select BDSM Map Settings and add its event **On Wave Started** → **Switch on Int** with Wave: at 2 → **Set Button Text**: START GENERATOR 2.
4. To let it stop later: in On Wave Started → **Branch** with **Random Bool** → **Turn Light Off** → **Set Button Text** → **Unlock Button**.

**Alarm.** A red light, a BDSM Marker and a [sound](#sounds).

1. Event BeginPlay → **Turn Light Off**: the red light.
2. On Entered of a trigger → **Play Sound At Marker** → **Set Timer by Event**, 0.5 seconds, Looping. Keep its Return Value in a variable.
3. Connect the timer's Event to a **Custom Event** → **Flip Flop**: A → **Turn Light On**, B → **Turn Light Off**.
4. To stop it, use **Clear and Invalidate Timer by Handle** with the variable → **Turn Light Off**.

**Trap.** Zombies that appear behind the players.

1. Event BeginPlay → **Switch Zone Off**: the zone of the trap.
2. On Entered of a trigger → **Close Gate**: the way back → **Switch Zone On** → **Show Message**.
3. **Delay**, 30 seconds → **Open Gate**.

**Zone that opens later.** Event BeginPlay → **Switch Zone Off** → **Delay**, 120 seconds → **Switch Zone On** → **Open Gate**.

## What doesn't work

Nodes that can't work in Bodycam are not in the menu of a Level Blueprint whose level has **BDSM Map Settings**. Other Blueprints keep all of Unreal's nodes. If such a node comes in by copying, compiling marks it with an error. **Switch on** an enum appears once a variable has that enum, or when you drag a wire from it.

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
- Your own code can run next to the Blueprint, in `Scripts/main.lua`. If yours is from an older project, the export tells you which line it needs.

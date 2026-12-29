# Models

## `BDSM.model(path, done)`

Reads a model from a `.glb` file. Blender writes these with File > Export > glTF 2.0. `path` comes from [`BDSM.file`](assets.md) or [`BDSM.asset`](assets.md).

`done(model, problem)` is called later on the game thread. If the file can't be used, `model` is nil and `problem` says why.

The work is spread over many frames so that the game doesn't stop. A simple model takes less than a second, one with 48,000 triangles took 11 seconds in our test. Load models when your mod starts. They stay loaded when the map changes, and asking for the same file again returns the same model.

## `model:add(actor, options?)`

Adds the model to an actor. You can do this as often as you like: all places share the model.

| Option | |
|---|---|
| `place` | centimetres as seen from the actor: `{ X = 0, Y = 0, Z = 0 }` |
| `turned` | degrees around the vertical axis |
| `scale` | `1` if left out |
| `solid` | `true` for an invisible box around the model that stops players and bullets |

Returns the component, and the box if there is one. The model goes away with its actor.

```lua
BDSM.model(BDSM.file("my-mod", "files/chair.glb"), function(chair, problem)
    if not chair then return end -- the problem is in UE4SS.log
    my_chair = chair
end)

-- later, in a match
local world = UEHelpers.GetWorld()
local actor = world:SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), { X = 0, Y = 0, Z = 100 }, {})
my_chair:add(actor, { solid = true })
```

Only this player sees the model. In a game with others, each copy of your mod adds it.

## Materials

Each material of the file has a number. `model:slot(name)` returns it, or nil. At first, materials have the base colour and roughness from the file. To use another one:

```lua
component:SetMaterial(chair:slot("wood"), material)
```

## What is read

- Triangles, normals, the first set of texture places, and the names, colours and roughness of materials
- Not read: textures, animations, bones, shape keys, and compressed (Draco) or sparse geometry
- At most 300,000 points, 200,000 triangles and 64 MB. Use far fewer for something that stands around often.

One metre in the file is one metre in the game. Blender's upward axis stays up, and its -Y side faces the game's +Y.

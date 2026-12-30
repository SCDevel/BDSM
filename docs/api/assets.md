# Files

## Files in your mod's folder: `BDSM.file(id, name)`

- `id`: the ID of your mod
- `name`: as seen from the folder with `mod.toml`, for example `"files/chair.glb"`

Returns the full path of the file. It doesn't check whether the file is there. Add the folder to `files` in [`mod.toml`](../modding/mod-toml.md), so that other players get it with the mod.

## Assets

Files that your mod needs but doesn't bring along, such as large pictures. List them in [`mod.toml`](../modding/mod-toml.md#assets). When a player turns your mod on, BDSM checks the files, shows which ones are missing with their size and website, and downloads them if the player agrees.

Your mod only runs when all files are there, so it doesn't have to check that itself.

## `BDSM.asset(id, name)`

- `id`: the ID of your mod
- `name`: the name of the file, as in `mod.toml`

Returns the full path of the file. A name that isn't in `mod.toml` is an error.

```lua
local BDSM = require("BDSM")
local UEHelpers = require("UEHelpers")

local path = BDSM.asset("my-mod", "pictures/logo.png")
local library = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
local texture = library:ImportFileAsTexture2D(UEHelpers.GetWorld(), path)
```

## What the game can load

- PNG pictures work, as shown above.
- Texts and other data can be read with Lua's `io.open`.
- Models: `.glb` files, see [Models](models.md).
- Sounds: WAV files, see [Sounds](sounds.md).
- Assets that come with Bodycam: see [Bodycam's assets](game-assets.md).
- `.pak` files don't load.

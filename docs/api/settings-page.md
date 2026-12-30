# Settings page

Without anything special, SETTINGS lists the options of your mod. With `settings_page = true` in `mod.toml`, it opens a window that your mod fills, with its own tabs. BDSM draws it, so it looks like the rest of the menu and works in the tablet too.

## `BDSM.settings_page(id, draw)`

- `id`: the ID of your mod
- `draw(page)`: adds the rows, from top to bottom

Returns `refresh(message?)`, which has the page drawn again when something changed by itself. The message is shown at the bottom of the menu.

```lua
local BDSM = require("BDSM")
local kills = 0

local refresh = BDSM.settings_page("my-mod", function(page)
    if page:tab("General") then
        page:presets()
        page:heading("Movement")
        page:option("speed")
        page:button("Slow motion", "USE", function()
            BDSM.set_option("my-mod", "speed", 0.5)
            return "Slow motion is on."
        end)
    end
    if page:tab("Status") then
        page:value("Kills", kills)
    end
end)
```

`draw` runs when the page opens and after every press, so rows can depend on each other: leave out what doesn't matter right now. `refresh()` updates the page at most about twice a second, and only while it is open.

| Row | What it shows |
|---|---|
| `page:tab(name)` | a tab on the left; returns true if it is the open one |
| `page:heading(text)` | a title above several rows |
| `page:group(label, value?)` | the first line of a group, marked in red; the rows below are indented, up to the next group or heading |
| `page:text(text, dim?)` | a paragraph; `dim` is for side notes |
| `page:value(label, value)` | a value that can't be changed here |
| `page:option(key)` | an option of `mod.toml`; BDSM shows and saves it |
| `page:options(section?)` | all options of a section, or those without one |
| `page:presets()` | the mod's presets and controls for managing saved presets. Adds rows only when [`presets_enabled`](../modding/mod-toml.md#presets) is `true` or omitted. |
| `page:button(label, button, run, value?)` | a button that calls `run()`, with a value before it |
| `page:buttons(label, buttons, value?)` | several buttons; each is `{ text = "KICK", run = function() end }` |
| `page:input(name, label, hint?, secret?)` | a text field; returns what the player typed so far |
| `page:id_input(name, label, source)` | an editable mod ID generated from the named input while the ID field is empty |
| `page:copy(label, text)` | a text that the player can select and copy with Ctrl+C |
| `page:progress(label, read)` | a bar; `read()` returns the part that is done, from 0 to 1, and a text. One per page |
| `page:tiles(items, run, size?)` | a grid of pictures with names; see [Pictures](#pictures) |
| `page:picture(picture, width, height, update?)` | a large picture |
| `page:toggle(label, value, run)` | a box to tick; calls `run(value)` |
| `page:number(label, value, limits, run)` | a number with - and +; `limits` is `{ min = 0, max = 9, step = 1 }` |
| `page:choice(label, value, choices, run)` | one of several texts; calls `run(value)` |

`run` functions are called on the game thread. A text that they return is shown at the bottom of the menu.

What is typed into an `input` reaches your mod with the next press on any button of the page: `draw` runs with the new text first, and then the button's `run`. `name` tells the fields of a page apart. Select a field and type with your keyboard. Linked ID fields show their updated suggestion as you type.

`toggle`, `number` and `choice` are not saved: your mod keeps their value. Use an option for what should be kept.

## Pictures

```lua
page:tiles({
    { label = "Red", picture = BDSM.file("my-mod", "red.png") },
    { label = "Blue", picture = BDSM.file("my-mod", "blue.png"), marked = true },
}, function(index) chosen = index end)
```

`picture` is the path of a PNG file. A tile without one, or whose file doesn't exist, stays dark. `marked` tiles stand out. `size` is the width of a picture; 160 if left out. Tiles show a square: of a wider picture, only the left part is visible.

`page:picture` shows a PNG file or a texture of the game, such as a render target that your mod draws to. With `update(x, y)`, your mod can change a render target while the player looks at it: it is called up to 50 times a second, with how far the mouse was dragged across the picture since the last call. A page can have one picture with `update`.

Unreal deletes objects that only Lua knows, about once a minute, and the game can hang when your mod then uses a deleted render target. Let an object in the game hold it, for example with `SetTextureParameterValue` of a material instance on one of your actors.

To add a page next to MODS and the others instead, see [Menu page](menu-page.md).

If the mod isn't running or doesn't answer, the menu lists its options as usual.

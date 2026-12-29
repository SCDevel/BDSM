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
| `page:progress(label, read)` | a bar; `read()` returns the part that is done, from 0 to 1, and a text. One per page |
| `page:toggle(label, value, run)` | a box to tick; calls `run(value)` |
| `page:number(label, value, limits, run)` | a number with - and +; `limits` is `{ min = 0, max = 9, step = 1 }` |
| `page:choice(label, value, choices, run)` | one of several texts; calls `run(value)` |

`run` functions are called on the game thread. A text that they return is shown at the bottom of the menu.

What is typed into an `input` reaches your mod with the next press on any button of the page: `draw` runs with the new text first, and then the button's `run`. `name` tells the fields of a page apart. The tablet can't take typed text; it shows a button that opens the page on the screen instead.

`toggle`, `number` and `choice` are not saved: your mod keeps their value. Use an option for what should be kept.

To add a page next to MODS and the others instead, see [Menu page](menu-page.md).

If the mod isn't running or doesn't answer, the menu lists its options as usual.

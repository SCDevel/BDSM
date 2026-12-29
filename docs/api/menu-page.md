# Menu page

Your mod can add its own page to BDSM's menu, next to MODS and the others. The page is there as long as the mod runs. PLAY and FRIENDS are made this way, by the mod Online Play.

## `BDSM.menu_page(id, title, draw, order?)`

- `id`: the ID of your mod
- `title`: shown on the left side of the menu, in capital letters. If another page has the same title, a number is added
- `draw(page)`: adds the rows, from top to bottom
- `order`: a number for the place in the list; 55 if left out, right after MODS. MODS is 50, CONTROLS 60, NETWORK 70, ABOUT 80

Returns `refresh(message?)`, which has the page drawn again when something changed by itself. The message is shown at the bottom of the menu.

```lua
local BDSM = require("BDSM")
local wave = 1

local refresh = BDSM.menu_page("my-mod", "WAVES", function(page)
    page:group("Current wave", wave)
    page:button("Start the next wave", "START", function()
        wave = wave + 1
        return "Wave " .. wave .. " started."
    end)
end)
```

The rows are those of a [settings page](settings-page.md), except for `page:tab`: menu pages have no tabs.

For settings that BDSM should save, use [options](options.md).

## `BDSM.open_menu(title?)`

Opens the menu, with the page of that title if there is one.

```lua
BDSM.open_menu("WAVES")
```

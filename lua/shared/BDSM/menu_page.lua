-- Pages that mods add to the menu, next to MODS and the others. See docs/api/menu-page.md.

local core = require("BDSM.core")
local page = require("BDSM.page")

local menu_page = {}

-- BDSM's own pages: MODS is 50, CONTROLS 60, NETWORK 70, ABOUT 80.
local ORDER = 55

---Adds a page to the menu. It is there as long as your mod runs.
---@param id string the id of your mod
---@param title string shown on the left side of the menu, in capital letters
---@param draw fun(page: BDSM.Page) adds what is shown. Called when the page opens and
---after each action, on the game thread.
---@param order? number where it is in the list; 55 if left out, right after MODS
---@return fun(message?: string) refresh has it drawn again, for when something else
---changed; `message` is shown at the bottom of the menu
function menu_page.menu_page(id, title, draw, order)
    local mod = core.find_mod(id)
    title = core.plain(title):upper()
    local line = ("%s\t%g\t%s\n"):format(id, order or ORDER, title)
    if not ("\n" .. (core.get(core.PAGES) or "")):find("\n" .. line, 1, true) then
        core.set(core.PAGES, (core.get(core.PAGES) or "") .. line)
    end
    return page.serve(id .. "/" .. title, mod, draw, false)
end

---Opens the menu.
---@param title? string the page to show
function menu_page.open_menu(title) core.set(core.OPEN, title and title:upper() or " ") end

return menu_page

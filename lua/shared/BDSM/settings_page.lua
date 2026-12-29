-- A mod's own window in the menu. See docs/api/settings-page.md.

local core = require("BDSM.core")
local page = require("BDSM.page")

local settings_page = {}

---Gives your mod its own window in the menu, behind the SETTINGS button. mod.toml needs
---`settings_page = true`.
---@param id string the id of your mod
---@param draw fun(page: BDSM.Page) adds what is shown. Called when the window opens and
---after each action, on the game thread.
---@return fun(message?: string) refresh has it drawn again, for when something else
---changed; `message` is shown at the bottom of the menu
function settings_page.settings_page(id, draw)
    local mod = core.find_mod(id)
    if not mod.settings_page then error("mod.toml of '" .. id .. "' needs settings_page = true", 2) end
    return page.serve(id, mod, draw, true)
end

return settings_page

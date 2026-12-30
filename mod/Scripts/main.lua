-- BDSM DevKit: the page DEVKIT in BDSM's menu, for making mods.

local BDSM = require("BDSM")
local assets_page = require("assets_page")
local projects_page = require("projects_page")

local PARTS = { { name = "PROJECTS", page = projects_page }, { name = "ASSETS", page = assets_page } }
local shown = PARTS[1]

local refresh = BDSM.menu_page("devkit", "DEVKIT", function(page)
    if not shown.page.is_inside() then
        local buttons = {}
        for index, part in ipairs(PARTS) do
            buttons[index] = { text = part.name, run = function() shown = part end }
        end
        page:buttons("Show", buttons, shown.name)
    end
    shown.page.draw(page)
end)
for _, part in ipairs(PARTS) do part.page.refresh = refresh end
require("installing")

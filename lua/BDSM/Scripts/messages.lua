-- Short messages at the top of the screen, for a few seconds each. They stay
-- through a change of the map.

local view = require("view")

local messages = {}

local SHOWN_FOR, BRIEFLY = 16, 6 -- steps, see messages.step
local MOST = 5

local list = {}
local widget -- what is on the screen now

local function drop()
    if widget and widget:IsValid() then widget:RemoveFromParent() end
    widget = nil
end

local function add(text, steps)
    list[#list + 1] = { text = text, left = steps }
    if #list > MOST then table.remove(list, 1) end
    drop()
end

-- For what mods show.
function messages.add_brief(text) add(text, BRIEFLY) end

-- `logged` is written to the log instead, for texts with a player's name.
function messages.add(text, logged)
    print("[BDSM] message: " .. (logged or text) .. "\n")
    add(text, SHOWN_FOR)
end

-- Call every half second while there is a player to show messages to.
-- `font_source` is a text of the game whose font is used.
function messages.step(font_source)
    for index = #list, 1, -1 do
        list[index].left = list[index].left - 1
        if list[index].left < 0 then
            table.remove(list, index)
            drop()
        end
    end
    if #list == 0 or widget and widget:IsValid() and widget:IsInViewport() then return end
    local lines = {}
    for index, item in ipairs(list) do lines[index] = item.text end
    local ok, made = pcall(view.toast, table.concat(lines, "\n"), font_source())
    if not ok then
        list = {} -- or it would be tried again and again
        error(made, 0)
    end
    widget = made
end

return messages

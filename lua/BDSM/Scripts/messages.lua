-- Short messages at the top of the screen, for a few seconds each. They stay
-- through a change of the map.

local view = require("view")

local messages = {}

local SHOWN_FOR = 8 -- seconds
local STEPS = 2 -- per second, see messages.step
local MOST, LONGEST = 5, 60
local ATTEMPTS = 4 -- to show something: while a map is being loaded, it can fail

local list = {}
local widget -- what is on the screen now
local failed = 0

local function drop()
    if widget and widget:IsValid() then widget:RemoveFromParent() end
    widget = nil
end

-- For what mods show.
function messages.show(text, seconds)
    list[#list + 1] = { text = text, left = math.floor(math.min(seconds or SHOWN_FOR, LONGEST) * STEPS) }
    if #list > MOST then table.remove(list, 1) end
    drop()
end

function messages.add(text)
    print("[BDSM] message: " .. text .. "\n")
    messages.show(text)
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
        failed = failed + 1
        if failed < ATTEMPTS then return end
        list, failed = {}, 0
        error(made, 0)
    end
    widget, failed = made, 0
end

return messages

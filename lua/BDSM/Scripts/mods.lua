-- The installed mods, and changing them from the menu.

local BDSM = require("BDSM")
local launcher = require("launcher")

local mods = {}

-- Turns a mod on or off, starting with the next launch.
function mods.enable(mod, enabled, done)
    launcher.send({ action = "enable-mod", id = mod.id, enabled = enabled }, function(ok, message)
        if ok then mod.status = enabled and "on" or "off" end
        done(ok, message)
    end)
end

-- Changes an option. A running mod sees the new value at once.
function mods.set(mod, option, value, done)
    option.value = value
    ModRef:SetSharedVariable(BDSM.variable(mod.id, option.key), value)
    launcher.send({ action = "set-option", id = mod.id, key = option.key, value = value }, done)
end

-- Returns the value after one press on "less" (-1) or "more" (1).
function mods.step(option, direction)
    if option.type == "toggle" then return not option.value end
    if option.type == "number" then
        local steps = math.floor((option.value - option.min) / option.step + 0.5) + direction
        local value = math.max(option.min, math.min(option.max, option.min + steps * option.step))
        -- Rounded, so 1.2 doesn't become 1.2000000000000002.
        return tonumber(("%.9g"):format(value)) + 0.0
    end
    for index, choice in ipairs(option.choices) do
        if choice == option.value then
            return option.choices[(index - 1 + direction) % #option.choices + 1]
        end
    end
end

return mods

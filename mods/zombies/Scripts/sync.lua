-- The host's settings count for everyone. The host sends them to each player as
-- a message through the game's own connection; it only shows up in the console.
local tools = require("tools")
local valid = tools.valid

local sync = {}

local KIND = "BDSM.zombies"
local FOUND = "BDSM.zombies.found" -- how many rounds this player has just found
local PLAYER = "/Script/Engine.PlayerController"

-- One line per setting, in a fixed order.
function sync.pack(settings)
    local lines = {}
    for key, value in pairs(settings) do lines[#lines + 1] = key .. "=" .. tostring(value) end
    table.sort(lines)
    return table.concat(lines, "\n")
end

-- The settings in a message. It comes from another computer, so only settings
-- that this mod has count, and only with the right type of value.
function sync.unpack(text, own)
    local settings = {}
    for key, value in text:gmatch("([%w_]+)=([^\n]*)") do
        local wanted = type(own[key])
        if wanted == "boolean" and (value == "true" or value == "false") then
            settings[key] = value == "true"
        elseif wanted == "number" then
            local number = tonumber(value)
            if number and number >= 0 and number <= 1000 then settings[key] = number end
        elseif wanted == "string" and #value < 100 then
            settings[key] = value
        end
    end
    return settings
end

local sent = {} -- the last message to each player, by the name of their controller

-- Sends the settings to players who don't have them yet.
function sync.send(own, states)
    local text
    for index = 1, #states do
        local player = valid(states[index]) and states[index]:GetOwner()
        if valid(player) and player:IsA(StaticFindObject(PLAYER)) and not player:IsLocalController() then
            text = text or sync.pack(own)
            local name = player:GetFullName()
            if sent[name] ~= text then
                player:ClientMessage(text, FName(KIND), 0.0)
                sent[name] = text
            end
        end
    end
end

-- Sends them to everyone again, in case one was not ready for them.
function sync.again() sent = {} end

function sync.found_text(count) return ("+%d %s"):format(count, count == 1 and "round" or "rounds") end

-- Tells another player that they found ammo.
function sync.send_found(player, count)
    if valid(player) then player:ClientMessage(tostring(count), FName(FOUND), 0.0) end
end

-- Calls `run(settings)` when the host's settings arrive, and `show(text)` when
-- this player has found ammo.
function sync.listen(own, run, show)
    RegisterHook(PLAYER .. ":ClientMessage", function(_, text, kind)
        tools.try("the host's settings", function()
            local name = kind:get():ToString()
            if name == KIND then return run(sync.unpack(text:get():ToString(), own)) end
            local count = name == FOUND and text:get():ToString():match("^%d%d?%d?$")
            if count then show(sync.found_text(math.tointeger(tonumber(count)))) end
        end)
    end)
end

return sync

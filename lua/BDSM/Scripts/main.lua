-- BDSM's own in-game mod: hosting and joining private games.

local BDSM = require("BDSM")
local address = require("address")
local maps = require("maps")
local net = require("net")

local session = BDSM.session()

local USAGE = {
    "bdsm host <mode> <map>    host a game, for example: bdsm host tdm airsoft",
    "bdsm join <ip>[:port]     join a game directly",
    "bdsm leave                leave or stop the current game",
    "bdsm maps                 list maps and their modes",
}

-- Each command gets its arguments and a function that shows a line of text.
local COMMANDS = {
    host = function(args, say)
        if #args ~= 2 then return say("usage: " .. USAGE[1]) end
        local map, problem = maps.find(args[1], args[2])
        if not map then return say(problem .. "; see: bdsm maps") end
        say("hosting " .. map)
        net.host(map)
    end,
    join = function(args, say)
        if #args ~= 1 then return say("usage: " .. USAGE[2]) end
        local target, problem = address.parse(args[1])
        if not target then return say(problem) end
        say("joining " .. target)
        net.join(target)
    end,
    leave = function(_, say)
        say("leaving")
        net.leave()
    end,
    maps = function(_, say)
        for _, line in ipairs(maps.list()) do say(line) end
    end,
}

RegisterConsoleCommandHandler("bdsm", function(_, parts, output)
    local function say(text)
        print("[BDSM] " .. text .. "\n")
        output:Log("[BDSM] " .. text)
    end
    local args = {}
    for i = 2, #parts do args[#args + 1] = parts[i] end
    local command = COMMANDS[(parts[1] or ""):lower()]
    if not command then
        for _, line in ipairs(USAGE) do say(line) end
        return true
    end
    local ok, message = pcall(command, args, say)
    if not ok then say("that failed: " .. tostring(message)) end
    return true
end)

local running = 0
for _, mod in ipairs(session.mods) do
    if mod.status == "on" then running = running + 1 end
end
print(("[BDSM] version %s, game build %s, %d of %d mod(s) on\n"):format(
    session.version, session.build, running, #session.mods))

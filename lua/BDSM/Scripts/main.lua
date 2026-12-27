-- BDSM's own in-game mod: hosting and joining private games.

local BDSM = require("BDSM")
local address = require("address")
local keys = require("keys")
local maps = require("maps")
local menu = require("menu")
local net = require("net")
local pages = require("pages")

local session = BDSM.session()
-- The menu can change the port for the next start; this run keeps its own.
session.running_port = session.host_port

local USAGE = {
    "bdsm host <mode> <map>    host a game, for example: bdsm host tdm airsoft",
    "bdsm join <ip>[:port]     join a game directly",
    "bdsm leave                leave the game and go to the main lobby",
    "bdsm maps                 list maps and their modes",
    "bdsm settings             open the menu: mods, hosting, controls",
    "bdsm help                 list these commands",
}

local function host(map, say)
    say("hosting " .. map .. " on UDP port " .. session.running_port)
    print("[BDSM] hosting " .. map .. " on UDP port " .. session.running_port .. "\n")
    menu.travelling()
    menu.hosting()
    net.host(map)
end

local function join(target, say)
    say("joining " .. target .. "; this can take 20 seconds")
    print("[BDSM] joining " .. target .. "\n")
    menu.travelling(target)
    net.join(target)
end

local function leave(say)
    say("going to the main lobby")
    menu.go_to_lobby()
end

-- Each command gets its arguments and a function that shows a line of text.
local COMMANDS = {
    host = function(args, say)
        if #args ~= 2 then return say("usage: " .. USAGE[1]) end
        local map, problem = maps.find(args[1], args[2])
        if not map then return say(problem .. "; see: bdsm maps") end
        host(map, say)
    end,
    join = function(args, say)
        if #args ~= 1 then return say("usage: " .. USAGE[2]) end
        local target, problem = address.parse(args[1])
        if not target then return say(problem) end
        join(target, say)
    end,
    leave = function(_, say) leave(say) end,
    maps = function(_, say)
        for _, line in ipairs(maps.list()) do say(line) end
    end,
    settings = function() menu.open() end,
    help = function(_, say)
        for _, line in ipairs(USAGE) do say(line) end
    end,
}

RegisterConsoleCommandHandler("bdsm", function(_, parts, output)
    local function say(text)
        print("[BDSM] " .. text .. "\n")
        output:Log("[BDSM] " .. text)
    end
    local args = {}
    for i = 2, #parts do args[#args + 1] = parts[i] end
    local name = (parts[1] or "help"):lower()
    local command = COMMANDS[name]
    if not command then
        say("there is no command '" .. name .. "'; see: bdsm help")
        return true
    end
    local ok, message = pcall(command, args, say)
    if not ok then say("that failed: " .. tostring(message)) end
    return true
end)

pages.commands = USAGE
pages.actions = {
    host = host,
    join = join,
    type_address = menu.type_address,
    leave = leave,
    quit = net.quit,
    use_menu_key = menu.use_key,
    use_console_key = function(name)
        local new = keys.engine_name(name)
        return new ~= nil and keys.set_console_key(new)
    end,
}
menu.start(session, function()
    -- UE4SS has set F10 by now.
    local key = keys.engine_name(session.console_key)
    if not key or not keys.set_console_key(key) then
        print("[BDSM] the console key " .. session.console_key .. " can't be used; F10 still works\n")
    end
end)

local running = 0
for _, mod in ipairs(session.mods) do
    -- The menu changes the status for the next start; this run keeps its mods.
    mod.running = mod.status == "on"
    if mod.running then running = running + 1 end
end
print(("[BDSM] version %s, game build %s, %d of %d mod(s) on\n"):format(
    session.version, session.build, running, #session.mods))

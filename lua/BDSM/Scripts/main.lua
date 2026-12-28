-- BDSM's own in-game mod: hosting and joining private games.

local menu_side = require("menu_side")
local address = require("address")
local guests = require("guests")
local keys = require("keys")
local maps = require("maps")
local menu = require("menu")
local net = require("net")
local pages = require("pages")
local port = require("port")
local launcher = require("launcher")
local presence = require("presence")
local share = require("share")
local steam = require("steam")
local messages = require("messages")

local session = menu_side.session()
-- How the menu hosts: through Steam, or for anyone with the address.
session.with_steam = true
-- The menu can change the port for the next start; this run keeps its own.
session.running_port = session.host_port

local USAGE = {
    "bdsm host <mode> <map> [direct [password]]   host through Steam, or by address: bdsm host tdm airsoft",
    "bdsm party [direct [password]]   open the main lobby to others; bdsm host then takes everyone along",
    "bdsm join <ip>[:port] [password]   join a game or party by address",
    "bdsm port                 show your address and UDP port for direct games",
    "bdsm port check           test whether players on the internet can reach the port",
    "bdsm port set <port>      change the port (1024 to 65535) from the next start",
    "bdsm lobby                return to the main lobby with all players",
    "bdsm leave                return to the main lobby",
    "bdsm restart              restart Bodycam",
    "bdsm maps                 list maps and their modes",
    "bdsm settings             open the menu",
    "bdsm help                 list these commands",
}

-- `password` is only for games joined by address.
local function host(map, with_steam, say, password)
    if menu.in_party() then
        if password and not guests.is_password(password) then
            return say("The party is already open, and its password can't be changed. Close it with bdsm leave,"
                .. " then use bdsm party direct <password>.")
        end
        say("Starting " .. map:match("[^/]+$") .. " for the party.")
        print("[BDSM] taking the party to " .. map .. "\n")
        menu.starting()
        return net.travel(map)
    end
    if with_steam and not steam.available() then
        return say("Can't host: Steam is not signed in. Restart Steam and the game, or use the DIRECT connection.")
    end
    local how = with_steam and " through Steam" or " on UDP port " .. session.running_port
    local what = map == net.LOBBY and "opening a party" .. how or "starting " .. map:match("[^/]+$") .. how
    local function start()
        print("[BDSM] hosting " .. map .. how .. "\n")
        menu.travelling()
        menu.hosting(map, with_steam)
        guests.host(password)
        net.host(map, with_steam)
    end
    if menu.can_host() then
        say(what:gsub("^%l", string.upper) .. ".")
        return start()
    end
    say("Returning to the main lobby, then " .. what .. ".")
    print("[BDSM] leaving this game to host " .. map .. "\n")
    menu.go_to_lobby(start)
end

local function party(with_steam, say, password)
    if menu.in_party() then return say("The party is already open.") end
    host(net.LOBBY, with_steam, say, password)
end

local function lobby_for_all(say)
    if not menu.hosts_match() then return say("Only available to the host of an open match.") end
    say("Returning to the main lobby with all players.")
    print("[BDSM] taking everyone back to the lobby\n")
    menu.starting(true)
    net.travel(net.LOBBY)
end

local function join(target, say, password)
    say("Joining " .. target .. ". This can take up to 20 seconds.")
    print("[BDSM] joining " .. target .. "\n")
    menu.travelling("Can't connect to " .. target
        .. ": no response. Check the address, and that the host has an open game and a forwarded port.")
    guests.join(password)
    net.join(target)
end

-- Steam may need a moment to tell what somebody hosts, so this asks repeatedly.
local ATTEMPTS, PAUSE = 10, 500 -- milliseconds
-- `say` shows problems, and `joining` that it worked.
local function join_friend(id, say, joining, attempts)
    attempts = attempts or ATTEMPTS
    local ok, found = pcall(steam.game_of, id)
    if not ok then
        print("[BDSM] steam: " .. tostring(found) .. "\n")
        return say("Can't join: Steam did not respond. Try again.")
    end
    local game = found.game
    if not game and attempts > 1 then
        return ExecuteInGameThreadWithDelay(PAUSE, function() join_friend(id, say, joining, attempts - 1) end)
    end
    if not game then return say("Can't join: this player has no open game or party.") end
    local problem, different = presence.problem(session, game, found.mods)
    if different then
        menu.fix_mods({ friend = id, name = found.name, mode = game.mode, wanted = game.mods ~= "0" and found.mods or {} })
        return say("Your mods don't match those of " .. found.name .. ".")
    end
    if problem then return say(problem) end
    print("[BDSM] joining a game through Steam\n")
    joining("Joining. This can take up to 20 seconds.")
    menu.travelling("Can't connect: the host did not respond. The game may have ended, or Steam's network is unavailable.")
    guests.join(nil)
    net.join_friend(id, game.port)
end

local function leave(say)
    say("Returning to the main lobby.")
    menu.go_to_lobby()
end

-- BDSM.exe starts the game again when it has closed. `friend` is somebody to join then.
local function restart(say, friend)
    launcher.send({ action = "restart", join = friend }, function(ok, message)
        if not ok then return say(message) end
        say("Restarting.")
        net.quit()
    end)
end

-- Each command gets its arguments and a function that shows a line of text.
local COMMANDS = {
    host = function(args, say)
        local direct = args[3] == "direct"
        if #args < 2 or #args > 4 or (args[3] and not direct) then return say("usage: " .. USAGE[1]) end
        local map, problem = maps.find(args[1], args[2])
        if not map then return say(problem .. "; see: bdsm maps") end
        host(map, not direct, say, args[4])
    end,
    party = function(args, say)
        if #args > 2 or args[1] and args[1] ~= "direct" then return say("usage: " .. USAGE[2]) end
        party(args[1] ~= "direct", say, args[2])
    end,
    join = function(args, say)
        if #args < 1 or #args > 2 then return say("usage: " .. USAGE[3]) end
        local target, problem = address.parse(args[1])
        if not target then return say(problem) end
        join(target, say, args[2])
    end,
    port = function(args, say) port.run(session, args, say) end,
    lobby = function(_, say) lobby_for_all(say) end,
    leave = function(_, say) leave(say) end,
    restart = function(_, say) restart(say) end,
    maps = function(_, say)
        for _, line in ipairs(maps.list()) do say(line) end
    end,
    settings = function() menu.open() end,
    help = function(_, say)
        for _, line in ipairs(USAGE) do say(line) end
        for _, command in ipairs(menu_side.commands()) do say(command.usage) end
    end,
}

RegisterConsoleCommandHandler("bdsm", function(_, parts, output)
    -- The console's output only exists while the command runs. Later texts, such as
    -- replies from BDSM.exe, are shown on the screen.
    local over = false
    local function say(text)
        if over then return messages.add(text) end
        print("[BDSM] " .. text .. "\n")
        output:Log("[BDSM] " .. text)
    end
    local args = {}
    for i = 2, #parts do args[#args + 1] = parts[i] end
    local name = (parts[1] or "help"):lower()
    local command = COMMANDS[name]
    if not command then
        if not menu_side.call(name, args) then say("Unknown command '" .. name .. "'. See: bdsm help") end
        over = true
        return true
    end
    local ok, message = pcall(command, args, say)
    if not ok then say("Command failed: " .. tostring(message)) end
    over = true
    return true
end)

pages.commands = USAGE
pages.mod_commands = menu_side.commands
pages.actions = {
    host = host,
    party = party,
    friends = steam.friends,
    steam_available = steam.available,
    invite = steam.invite,
    join_friend = join_friend,
    type_text = menu.type_text,
    leave = leave,
    lobby_for_all = lobby_for_all,
    quit = net.quit,
    restart = restart,
    use_menu_key = menu.use_key,
    use_console_key = function(name)
        local new = keys.engine_name(name)
        return new ~= nil and keys.set_console_key(new)
    end,
}
local running = 0
for _, mod in ipairs(session.mods) do
    -- The menu changes the status for the next start; this run keeps its mods.
    mod.running = mod.status == "on" and not session.safe and #mod.unmet == 0
        and mod.assets_ready ~= false
    if mod.running then running = running + 1 end
end

local started, problem = pcall(steam.start, function(id)
    print("[BDSM] steam: an invite was accepted\n")
    -- Later, because this runs inside Steam's event.
    ExecuteInGameThreadWithDelay(1, function() join_friend(id, menu.notify, menu.tell) end)
end, function(id)
    ExecuteInGameThreadWithDelay(1, function()
        local ok, message = pcall(share.contacted, id)
        if not ok then print("[BDSM] share: " .. tostring(message) .. "\n") end
    end)
end)
if not started then print("[BDSM] steam: invites don't work: " .. tostring(problem) .. "\n") end
menu.start(session, function()
    -- UE4SS has set F10 by now.
    local key = keys.engine_name(session.console_key)
    if not key or not keys.set_console_key(key) then
        print("[BDSM] the console key " .. session.console_key .. " can't be used; F10 still works\n")
    end
    -- The player wanted to join a friend, but needed other mods first.
    if session.join then
        menu.when_in_lobby(function() join_friend(session.join, menu.notify, menu.tell) end)
    end
end)

print(("[BDSM] version %s, game build %s, %d of %d mod(s) on\n"):format(
    session.version, session.build, running, #session.mods))

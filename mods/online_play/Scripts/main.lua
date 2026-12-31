-- Online Play: hosting and joining private games, through Steam or by address. The PLAY
-- and FRIENDS pages of the menu, and console commands.

local BDSM = require("BDSM")
local address = require("address")
local core = require("BDSM.core")
local friends_page = require("friends_page")
local game = require("BDSM.game")
local guests = require("guests")
local hosting = require("hosting")
local maps = require("BDSM.maps")
local net = require("net")
local play_page = require("play_page")
local port = require("port")
local presence = require("presence")
local session = require("session")
local share = require("share")
local steam = require("steam")

local ID = "online_play"
local options = BDSM.options(ID)

local function log(text) print("[online_play] " .. text .. "\n") end

local actions = {}

-- `password` is only for games joined by address.
function actions.host(map, with_steam, say, password)
    if hosting.in_party() then
        if password and not guests.is_password(password) then
            return say("The party is already open, and its password can't be changed. Close it with bdsm leave,"
                .. " then use bdsm party direct <password>.")
        end
        say("Starting " .. maps.title(map) .. " for the party.")
        log("taking the party to " .. map)
        hosting.moving_on()
        return net.travel(map)
    end
    if with_steam and not steam.available() then
        return say("Can't host: Steam is not signed in. Restart Steam and the game, or use the DIRECT connection.")
    end
    local how = with_steam and " through Steam" or " on UDP port " .. session.running_port
    local what = map == game.LOBBY and "opening a party" .. how or "starting " .. maps.title(map) .. how
    local function start()
        log("hosting " .. map .. how)
        hosting.travelling()
        hosting.start(map, with_steam)
        guests.host(password)
        net.host(map, with_steam)
    end
    if hosting.can_host() then
        say(what:gsub("^%l", string.upper) .. ".")
        return start()
    end
    say("Returning to the main lobby, then " .. what .. ".")
    log("leaving this game to host " .. map)
    hosting.go_to_lobby(start)
end

function actions.party(with_steam, say, password)
    if hosting.in_party() then return say("The party is already open.") end
    actions.host(game.LOBBY, with_steam, say, password)
end

function actions.lobby_for_all(say)
    if not hosting.hosts_match() then return say("Only available to the host of an open match.") end
    say("Returning to the main lobby with all players.")
    log("taking everyone back to the lobby")
    hosting.moving_on(true)
    net.travel(game.LOBBY)
end

local function join(target, say, password)
    say("Joining " .. target .. ". This can take up to 20 seconds.")
    log("joining " .. target)
    hosting.travelling("Can't connect to " .. target
        .. ": no response. Check the address, and that the host has an open game and a forwarded port.")
    guests.join(password)
    net.join(target)
end

-- Steam may need a moment to tell what somebody hosts, so this asks repeatedly.
local ATTEMPTS, PAUSE = 10, 500 -- milliseconds
-- `say` shows problems, on the page with this title if there is one, and `joining` that it worked.
function actions.join_friend(id, say, joining, attempts)
    attempts = attempts or ATTEMPTS
    local ok, found = pcall(steam.game_of, id)
    if not ok then
        log("steam: " .. tostring(found))
        return say("Can't join: Steam did not respond. Try again.")
    end
    local hosted = found.game
    if not hosted and attempts > 1 then
        return ExecuteInGameThreadWithDelay(PAUSE, function() actions.join_friend(id, say, joining, attempts - 1) end)
    end
    if not hosted then return say("Can't join: this player has no open game or party.") end
    local problem, different = presence.problem(session, hosted, found.mods)
    if different then
        hosting.state.different = { friend = id, name = found.name, mode = hosted.mode,
            protocol = hosted.protocol, wanted = hosted.mods ~= "0" and found.mods or {} }
        hosting.changed()
        return say("Your mods don't match those of " .. found.name .. ".", "FRIENDS")
    end
    if problem then return say(problem) end
    log("joining a game through Steam")
    joining("Joining. This can take up to 20 seconds.")
    hosting.travelling("Can't connect: the host did not respond. The game may have ended, or Steam's network is unavailable.")
    guests.join(nil)
    net.join_friend(id, hosted.port)
end

function actions.leave(say)
    say("Returning to the main lobby.")
    hosting.go_to_lobby()
end

-- Commands --------------------------------------------------------------------

-- `run(args, say)`. What it says at once goes to the console, later texts to the screen.
local function command(name, usage, run)
    BDSM.command(name, usage, function(...)
        local over = false
        local function say(text) if over then hosting.tell(text) else BDSM.reply(text) end end
        run({ ... }, say, function() say("usage: " .. usage:gsub("  +.*", "")) end)
        over = true
    end)
end

command("host", "bdsm host <mode> <map> [direct [password]]   host through Steam, or by address: bdsm host tdm airsoft",
    function(args, say, show_usage)
        local direct = args[3] == "direct"
        if #args < 2 or #args > 4 or (args[3] and not direct) then return show_usage() end
        local map, problem = maps.find(args[1], args[2])
        if not map then return say(problem .. "; see: bdsm maps") end
        actions.host(map, not direct, say, args[4])
    end)
command("party", "bdsm party [direct [password]]   open the main lobby to others; bdsm host then takes everyone along",
    function(args, say, show_usage)
        if #args > 2 or args[1] and args[1] ~= "direct" then return show_usage() end
        actions.party(args[1] ~= "direct", say, args[2])
    end)
command("join", "bdsm join <ip>[:port] [password]   join a game or party by address", function(args, say, show_usage)
    if #args < 1 or #args > 2 then return show_usage() end
    local target, problem = address.parse(args[1])
    if not target then return say(problem) end
    join(target, say, args[2])
end)
command("port", "bdsm port [check | set <port>]   show, test or change your address and UDP port for direct games",
    function(args, say) port.run(session, args, say) end)
command("lobby", "bdsm lobby                return to the main lobby with all players",
    function(_, say) actions.lobby_for_all(say) end)
command("leave", "bdsm leave                return to the main lobby", function(_, say) actions.leave(say) end)
command("maps", "bdsm maps                 list maps and their modes", function(_, say)
    for _, line in ipairs(maps.list()) do say(line) end
end)

-- Pages -----------------------------------------------------------------------

-- Makes what a button calls from a function that gets `say`: what is said at once is
-- returned, and later texts are shown when the page is drawn again.
local function later(redraw)
    return function(run)
        return function(value)
            local text, over = nil, false
            run(function(message)
                if over then redraw(message) else text = message end
            end, value)
            over = true
            return text
        end
    end
end

local redraw_play, redraw_friends
redraw_play = BDSM.menu_page(ID, "PLAY", function(page) play_page.draw(page, actions, later(redraw_play)) end, 10)
redraw_friends = BDSM.menu_page(ID, "FRIENDS", function(page)
    friends_page.draw(page, actions, later(redraw_friends), redraw_friends)
end, 20)
hosting.changed = function()
    redraw_play()
    redraw_friends()
end

-- Start -----------------------------------------------------------------------

local function join_from_outside(id)
    core.try("joining a friend", actions.join_friend, id, hosting.notify, hosting.tell)
end

local started, problem = pcall(steam.start, function(id)
    log("steam: an invite was accepted")
    -- Later, because this runs inside Steam's event.
    ExecuteInGameThreadWithDelay(1, function() join_from_outside(id) end)
end, function(id)
    ExecuteInGameThreadWithDelay(1, function() core.try("share", share.contacted, id) end)
end)
if not started then log("steam: invites don't work: " .. tostring(problem)) end
hosting.watch(function() return options.join_messages end)
-- The player wanted to join a friend, but needed other mods first.
if session.join then hosting.when_in_lobby(function() join_from_outside(session.join) end) end
-- BDSM was started with --play, for example by Unreal: host the map of this mod.
if session.play then
    hosting.when_in_lobby(function()
        local map = maps.of_mod(session.play)
        if not map then return hosting.notify("The mod " .. session.play .. " has no map that can be started.") end
        actions.host(map, steam.available(), hosting.tell)
    end)
end

-- What the player hosts or has joined, from the first map to the next one: checks that
-- others can really join, tells Steam friends about the game, and tells the player what
-- happens to the connection.

local BDSM = require("BDSM")
local core = require("BDSM.core")
local game = require("BDSM.game")
local guests = require("guests")
local matching = require("BDSM.matching")
local players = require("BDSM.players")
local presence = require("presence")
local session = require("session")
local share = require("share")
local steam = require("steam")
local UEHelpers = require("UEHelpers")

local hosting = {}

local REFRESH = 10000 -- milliseconds
local SETTLE = 1000 -- milliseconds in the lobby before hosting the next game
-- How long the host waits for the match when starting it for a party.
local PATIENCE = 30000 -- milliseconds
local SHOWN_FOR = 8 -- seconds
-- How long a guest without a connection stays, also while the host loads the next map.
local ALONE, WAITING = 5, 90 -- seconds

-- For the pages:
--   in_lobby, at_start   where the player is
--   party, hosts, guest  hosts a party in the lobby, hosts a match, is in another game
--   published            what Steam friends are told, or nil
--   notice               what went wrong last
local state = { unconnected = 0 }
hosting.state = state

-- Set by main.lua: draws the pages again.
hosting.changed = function() end

local function log(text) print("[online_play] " .. text .. "\n") end

-- Shows a text on the screen. `logged` is written to the log instead, for texts with a
-- player's name.
function hosting.tell(text, logged)
    log("message: " .. (logged or text))
    BDSM.message(text, nil, SHOWN_FOR)
end

-- Shows a problem that happened outside the menu, in the menu. `title` is the page that
-- explains it, or nil.
function hosting.notify(text, title)
    log(title and "a problem on the page " .. title or text)
    if not title then state.notice = text end
    hosting.changed()
    BDSM.open_menu(title or "PLAY")
end

-- Keeps a problem in the menu, and shows it on the screen.
local function report(text)
    state.notice = text
    hosting.tell(text)
    hosting.changed()
end

-- Shows Steam friends the hosted game, or that there is none any more. `hosted`: its
-- map, and its mode if that is known.
local function publish(hosted)
    if not hosted and not state.published then return end
    core.try("telling Steam about the game", function()
        steam.publish(hosted and presence.encode(session, hosted.map, hosted.mode) or "",
            hosted and matching.encode(session, hosted.mode) or "")
    end)
    state.published = hosted
end

-- The mode that this player hosts right now, or nil in the lobby.
local function hosted_mode(now)
    if now.place == "match" and not now.mode then
        log("unknown game mode " .. tostring(now.class) .. ", so all mods count for joining")
    end
    return now.mode
end

local function forget_party() state.steam_host, state.party, state.starting = nil, nil, nil end

-- Call before hosting, joining or leaving. `problem` is what to tell if joining
-- doesn't work.
function hosting.travelling(problem)
    publish(nil)
    state.at_start, state.in_lobby = false, false
    state.joining, state.connected, state.removed = problem, false, nil
    state.guest, state.hosts, state.returning = nil, nil, nil
    state.host_travels, state.unconnected = nil, 0
    guests.left()
    -- Until the new game is there, the connection to the last one still exists.
    local world = UEHelpers.GetWorld()
    state.last_world = core.valid(world) and world:GetAddress() or nil
    if problem then state.notice = nil end
    state.hosting, state.after_lobby = nil, nil
    forget_party()
    game.travelling(true)
end

-- Whether this player hosts a party in the main lobby.
function hosting.in_party() return state.party == true and state.in_lobby == true end

-- Call after `travelling` when hosting, to check that others can really join.
function hosting.start(map, with_steam)
    state.hosting, state.notice = { map = map, steam = with_steam }, nil
end

-- Whether hosting works from here. Inside of a match it doesn't: the new game
-- starts, but without a connection for others.
function hosting.can_host() return (state.in_lobby or state.at_start) and game.now().role == "alone" end

-- Whether this player hosts a match with a connection for others.
function hosting.hosts_match() return state.hosts == true end

-- Does `run` in the main lobby, for the first time that the player is there.
function hosting.when_in_lobby(run) state.after_lobby = run end

-- `next`: what to do once there, unless the player does something else first.
function hosting.go_to_lobby(next)
    hosting.travelling()
    state.after_lobby = next
    game.open(game.LOBBY, "")
end

-- Call before the host takes the party to a match, or everyone back to the lobby.
function hosting.moving_on(back)
    state.returning = back
    state.starting, state.notice = {}, nil
    game.travelling(true)
    local attempt = state.starting
    ExecuteInGameThreadWithDelay(PATIENCE, function()
        if state.starting ~= attempt then return end
        state.starting, state.returning = nil, nil
        game.travelling(false)
        report(back and "Returning to the main lobby failed. Try again, or press LEAVE."
            or "The match did not start. Try again, or close the party and host the match directly.")
    end)
end

-- The hosted game went on to another map, with everyone in it: from the party to
-- a match, or after a map vote.
local function moved_on(now)
    if now.role == "guest" then
        state.starting, state.party, state.guest = nil, nil, true
        return
    end
    state.starting, state.party = nil, state.in_lobby
    if state.returning then hosting.tell("All players returned to the lobby. The party is open.") end
    state.returning = nil
    if state.steam_host and now.map then publish({ map = now.map, mode = hosted_mode(now) }) end
end

local function check_hosting(now)
    local wanted = state.hosting
    state.hosting = nil
    if now.role ~= "alone" then
        state.steam_host, state.party = wanted.steam, state.in_lobby
        if wanted.steam then publish({ map = wanted.map, mode = hosted_mode(now) }) end
        return hosting.tell(state.party and "The party is open. Players can join now."
            or "The game is open. Players can join now.")
    end
    report(state.in_lobby and "The party could not be opened. Press LEAVE and try again."
        or "This game is not open to others. Press LEAVE and host it again.")
end

local function continue_in_lobby()
    local next = state.after_lobby
    if not next then return end
    ExecuteInGameThreadWithDelay(SETTLE, function()
        if state.after_lobby ~= next then return end
        state.after_lobby = nil
        core.try("going on from the lobby", next)
    end)
end

local function arrive(now)
    state.at_start, state.in_lobby = now.place == "start", now.place == "lobby"
    state.host_travels, state.unconnected = nil, 0
    core.try("listening for invites", steam.listen)
    if not state.at_start then
        if state.hosting then return check_hosting(now) end
        if now.role ~= "alone" then return moved_on(now) end
        state.joining, state.connected = nil, false
        if state.in_lobby then continue_in_lobby() end
    end
    -- The game's own buttons can end a hosted game too.
    forget_party()
    guests.left()
    publish(nil)
    if not state.at_start then return end
    state.guest, state.hosts, state.hosting, state.returning = nil, nil, nil, nil
    -- The game comes back here when joining fails or the host is gone.
    if state.joining then
        report(state.removed or state.connected and "Disconnected: the host ended the game, or the connection was lost."
            or state.joining)
        state.joining, state.removed = nil, nil
    end
end

-- When the host is gone, Bodycam leaves its guests on the map, for its host migration.
-- That needs the official servers, so BDSM ends the game for them.
local function check_connection()
    if not state.joining or not state.connected then return end
    state.unconnected = state.unconnected + 1
    if state.unconnected < (state.host_travels and WAITING or ALONE) then return end
    state.unconnected = 0
    log("the connection to the host is gone")
    game.send_away(UEHelpers.GetPlayerController())
end

-- Every second: looks after those who joined, and tells when this player got connected.
local function watch()
    local now = game.now()
    if now.role == "alone" then
        state.guest, state.hosts = nil, nil
        return check_connection()
    end
    state.unconnected = 0
    state.guest, state.hosts = now.role == "guest", now.role == "host" and now.place == "match"
    local world = UEHelpers.GetWorld()
    if state.guest and state.joining and not state.connected and world:GetAddress() ~= state.last_world then
        state.connected = true
        hosting.tell("Connected to the game.")
    end
    if state.guest or not core.valid(world.GameState) then return end
    local others = {}
    for _, player in ipairs(players.players()) do
        if not player.own then others[#others + 1] = player end
    end
    guests.look(world:GetAddress(), others)
end

-- `joined_or_left()` returns whether to show who joins and leaves.
function hosting.watch(joined_or_left)
    -- Only Steam friends, only while hosting through Steam, and only mods that
    -- the hosted mode needs.
    share.is_open = function() return state.published ~= nil and session.share_mods end
    share.find = function(id) return matching.needed(session, id, state.published.mode) end
    share.sending = function(friend, mod)
        hosting.tell(steam.name(friend) .. " is downloading " .. mod.name .. ".", mod.id .. " goes to a friend")
    end
    share.start(session.run_dir)
    guests.removed = function(reason) state.removed = reason end
    guests.start(session)
    -- The host tells its guests to follow to the next map.
    RegisterHook("/Script/Engine.PlayerController:ClientTravelInternal", function() state.host_travels = true end)
    game.on_arrive(arrive)
    LoopInGameThreadWithDelay(1000, core.repeated("watching the connection", watch))
    players.on_players(function(_, _, change)
        if joined_or_left() then hosting.tell(change.text, change.logged) end
        hosting.changed()
    end)
    -- The game can clear what it shows to friends.
    LoopInGameThreadWithDelay(REFRESH, function() publish(state.published) end)
end

return hosting

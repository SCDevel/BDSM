-- Plays through joining, hosting and leaving with stand-ins for the game, and
-- checks the messages. Run from the repository: lua tests/lua/menu.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
getmetatable("").__index.ToString = function(text) return text end

local log = {}
function print(text) log[#log + 1] = text end
local loops, later, hooks, map_loaded = {}, {}, {}, nil
local minute
function LoopInGameThreadWithDelay(delay, run)
    if delay == 60000 then minute = run else loops[#loops + 1] = run end
end
local slow = {} -- what waits much longer than a map takes to load
function ExecuteInGameThreadWithDelay(delay, run)
    local list = delay >= 10000 and slow or later
    list[#list + 1] = run
end
function RegisterHook(path, run) hooks[path] = run end
function RegisterInitGameStatePostHook(run) map_loaded = run end
function StaticFindObject() return nil end
function FindFirstOf() return nil end
function CreateInvalidObject() return { IsValid = function() return false end } end

local shared = {}
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}

local function object(members)
    members.IsValid = function(self) return not self.gone end
    members.GetAddress = members.GetAddress or function(self) return self end
    return members
end
local none = object({ gone = true })
local map, driver, game, world = "/LobbyHost.", none, nil, 1
local mode_class = "GM_TeamDeathMatch_C"
local controller = object({ GetFullName = function() return "PlayerController " .. map end })
package.loaded.UEHelpers = {
    GetPlayerController = function() return controller end,
    GetWorld = function() 
        return object({ NetDriver = driver, GameState = game, GetAddress = function() return world end,
            AuthorityGameMode = object({ GetClass = function()
                return { GetFName = function() return mode_class end }
            end }) })
    end,
}
local function player(name, bot)
    return object({
        bIsABot = bot, GetFullName = function() return name end, GetPlayerName = function() return name end,
        GetOwner = function() return object({ IsA = function() return not bot end }) end,
    })
end

local sent, visited = {}, {}
package.loaded.steam = { publish = function(text, mods) sent[#sent + 1] = text .. "/" .. mods end, listen = function() end }
package.loaded.net = { lobby = function() visited[#visited + 1] = "lobby" end }
package.loaded.keys = { assign = function() return true end, start = function() end }
package.loaded.music = { update = function() end }
local asked, answer = 0, nil
package.loaded.launcher = { send = function(request, done)
    same(request.action, "check-update")
    asked, answer = asked + 1, done
end }
local shown
package.loaded.view = { toast = function(text)
    shown = text
    return { IsValid = function() return true end, IsInViewport = function() return true end,
        RemoveFromParent = function() shown = nil end }
end }

local menu = require("menu")
local function run_later()
    for _ = 1, 3 do
        local list = later
        later = {}
        for _, run in ipairs(list) do run() end
    end
end
local function second()
    for _, run in ipairs(loops) do run() end
end
local function arrive(where, connection)
    map, driver, world = where, connection, world + 1
    map_loaded()
    run_later()
end
local function wait_until_gone()
    for _ = 1, 20 do second() end
    same(shown, nil)
end
local function shows(part)
    second()
    if not (shown or ""):find(part, 1, true) then error(("shown: %s, wanted: %s"):format(tostring(shown), part), 2) end
end
local function to_lobby()
    arrive("/LobbyHost.", none)
    arrive("/Lobby/Lobby.", none)
end

local session = { menu_key = "F7", updates = "off", protocol = 1, running_port = 7777, build = "1", mods = {
    { id = "a", version = "1.0", hash = "abcdef0123", running = true, required = true, modes = {} },
    { id = "z", version = "1.0", hash = "fedcba9876", running = true, required = true, modes = { "zb" } } } }
menu.start(session, function() end)
to_lobby()
second()
same(shown, nil)

-- A mod shows something.
local BDSM = require("BDSM")
BDSM.message("+5 rounds")
BDSM.message("two\nlines")
shows("+5 rounds\ntwo lines")
wait_until_gone()

-- Nobody answers.
menu.travelling("Can't connect: nobody answered.")
to_lobby()
shows("Can't connect: nobody answered.")
wait_until_gone()

-- Joins, sees others come and go, and then the host ends the game.
menu.travelling("Can't connect: nobody answered.")
driver, world = object({ ServerConnection = object({}) }), world + 1
map = "/TDM_Airsoft."
game = object({ PlayerArray = { player("Host"), player("Me"), player("Bot 1", true) } })
shows("Connected to the game.")
wait_until_gone()
game.PlayerArray[4] = player("Ann")
game.PlayerArray[5] = player("Bot 2", true)
shows("Ann joined the game.")
same(shown:find("Bot", 1, true), nil)
game.PlayerArray[4] = none
shows("Ann left the game.")
to_lobby()
shows("Disconnected: the host ended the game")
same(shown:find("Can't connect", 1, true), nil)
wait_until_gone()

-- Goes from one game to another that doesn't answer.
menu.travelling("Can't connect.")
driver, world = object({ ServerConnection = object({}) }), world + 1
shows("Connected to the game.")
wait_until_gone()
menu.travelling("Can't connect: the other host did not answer.")
second()
same(shown, nil)
to_lobby()
shows("Can't connect: the other host did not answer.")
wait_until_gone()

-- Leaves on their own: nothing to report.
menu.travelling("Can't connect.")
driver, world = object({ ServerConnection = object({}) }), world + 1
wait_until_gone()
menu.go_to_lobby()
arrive("/Lobby/Lobby.", none)
second()
same(shown, nil)

-- Hosts.
menu.travelling()
menu.hosting("/Game/TDM_Airsoft", true)
game = object({ PlayerArray = { player("Me"), player("Bot 1", true) } })
arrive("/TDM_Airsoft.", object({ ServerConnection = none }))
shows("Others can join this game now.")
same(sent[#sent]:match("^1;7777;1;1x%x+;tdm;TDM_Airsoft/a=1.0=abcdef01$") ~= nil, true)
wait_until_gone()
game.PlayerArray[3] = player("Ann")
shows("Ann joined the game.")
wait_until_gone()

menu.travelling()
menu.hosting("/Game/TDM_Airsoft", true)
arrive("/TDM_Airsoft.", none)
shows("Nobody can join this game.")
wait_until_gone()

-- Hosts from inside a match: that only works after a stay in the lobby.
local hosted = 0
local function host_next() hosted = hosted + 1 end
arrive("/TDM_Airsoft.", object({ ServerConnection = none }))
same(menu.can_host(), false)
menu.go_to_lobby(host_next)
same(visited[#visited], "lobby")
arrive("/LobbyHost.", none) -- a detour
same(hosted, 0)
arrive("/Lobby/Lobby.", none)
same(hosted, 1)
same(menu.can_host(), true)
to_lobby()
same(hosted, 1)
menu.go_to_lobby(host_next)
menu.travelling() -- the player chose something else
to_lobby()
same(hosted, 1)

-- Opens the lobby as a party, takes everyone to a match, and on to the next map.
local LOBBY = "/Game/Map/Lobby/Lobby.Lobby:PersistentLevel.Controller"
local host = object({ ServerConnection = none })
menu.travelling()
menu.hosting("/Game/Map/Lobby/Lobby", true)
same(menu.in_party(), false)
arrive(LOBBY, host)
shows("The party is open.")
same(menu.in_party(), true)
same(menu.can_host(), false)
-- Any mode can follow, so all mods count.
same(sent[#sent]:find(";any;Lobby/a=1.0=abcdef01,z=1.0=fedcba98", 1, true) ~= nil, true)
wait_until_gone()
menu.starting()
mode_class = "GM_Zombie_C"
arrive("/Game/GM_Maps/Zombie/ZB_Asylum.ZB_Asylum:PersistentLevel.Controller", host)
same(menu.in_party(), false)
same(sent[#sent]:find(";zb;ZB_Asylum/", 1, true) ~= nil, true)
second()
same(shown, nil)
-- After a map vote, the map has a name without the mode.
arrive("/Game/Asylum/Maps/Asylum.Asylum:PersistentLevel.Controller", host)
same(sent[#sent]:find(";zb;Asylum/a=1.0=abcdef01,z=", 1, true) ~= nil, true)
mode_class = "GM_New_C"
arrive("/Game/Asylum/Maps/New.New:PersistentLevel.Controller", host)
same(sent[#sent]:find(";any;New/a=1.0=abcdef01,z=", 1, true) ~= nil, true)
arrive(LOBBY, none) -- the game's own way back
same(sent[#sent], "/")
same(menu.in_party(), false)

-- By address, Steam friends are not told. The match doesn't start.
menu.travelling()
menu.hosting("/Game/Map/Lobby/Lobby", false)
local before = #sent
arrive(LOBBY, host)
same(menu.in_party(), true)
wait_until_gone()
menu.starting()
for _, run in ipairs(slow) do run() end -- also the one from the match that did start
shows("The match did not start.")
same(menu.in_party(), true)
same(#sent, before)
wait_until_gone()

-- Looks for updates every minute, but only in the lobby and when turned on.
to_lobby()
minute()
same(asked, 0)
session.updates = "beta"
minute()
minute() -- still waiting for the first answer
same(asked, 1)
answer(true, "")
second()
same(shown, nil)
minute()
answer(false, "BDSM.exe did not answer")
second()
same(shown, nil)
minute()
answer(true, "9.4.0-beta.99")
shows("BDSM 9.4.0-beta.99 is available.")
wait_until_gone()
minute()
answer(true, "9.4.0-beta.99") -- told already
second()
same(shown, nil)
minute()
menu.travelling()
answer(true, "9.4.0-beta.100") -- too late, a match is starting
arrive("/TDM_Airsoft.", none)
second()
same(shown, nil)
minute()
same(asked, 5)
arrive(LOBBY, none)
minute()
answer(true, "9.4.0-beta.99") -- told again after a match
shows("BDSM 9.4.0-beta.99 is available.")
wait_until_gone()

for _, line in ipairs(log) do
    assert(not line:find("failed", 1, true), line)
    assert(not line:find("Ann", 1, true), line) -- names stay out of the log
end
io.write("menu: ok\n")

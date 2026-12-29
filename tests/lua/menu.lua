-- Plays through joining, hosting and leaving with stand-ins for the game, and checks the
-- messages: BDSM's menu and the mod Online Play together, exchanging only what the game
-- would pass on. Run from the repository: lua tests/lua/menu.lua
package.path = "lua/BDSM/Scripts/?.lua;mods/online_play/Scripts/?.lua;lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
getmetatable("").__index.ToString = function(text) return text end

local log = {}
function print(text) log[#log + 1] = text end
local loops, later, hooks, map_loaded = {}, {}, {}, {}
local minute
function LoopInGameThreadWithDelay(delay, run)
    if delay == 60000 then minute = run else loops[#loops + 1] = run end
end
local slow = {} -- what waits much longer than a map takes to load
function ExecuteInGameThreadWithDelay(delay, run)
    local list = delay >= 10000 and slow or later
    list[#list + 1] = run
end
-- Every mod can listen to the same function.
function RegisterHook(path, run)
    local before = hooks[path]
    hooks[path] = before and function(...)
        before(...)
        run(...)
    end or run
end
function RegisterInitGameStatePostHook(run) map_loaded[#map_loaded + 1] = run end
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
local visited = {}
local sent_away = 0
local controller = object({
    GetFullName = function() return "PlayerController " .. map end,
    ClientTravel = function() sent_away = sent_away + 1 end,
})
package.loaded.UEHelpers = {
    GetPlayerController = function() return controller end,
    GetGameplayStatics = function()
        return { OpenLevel = function(_, _, target) visited[#visited + 1] = target:match("[^/]+$"):lower() end }
    end,
    GetWorld = function() 
        return object({ NetDriver = driver, GameState = game, GetAddress = function() return world end,
            AuthorityGameMode = object({ GetClass = function()
                return object({ GetFName = function() return mode_class end })
            end }) })
    end,
}
local function player(name, bot)
    local owner = object({ IsA = function() return not bot end, IsLocalController = function() return name == "Me" end,
        GetFullName = function() return "Controller of " .. name end, GetAddress = function() return 7 end,
        got = {}, Pawn = object({ K2_DestroyActor = function(self) self.gone = true end }) })
    function owner:ClientTravel(url) self.left = url end
    function owner:ClientMessage(text, kind) self.got[#self.got + 1] = kind .. "|" .. text end
    return object({
        bIsABot = bot, GetFullName = function() return name end, GetPlayerName = function() return name end,
        GetOwner = function() return owner end,
    })
end
function FName(text) return text end
function FText(text) return text end

local sent = {}
package.loaded.steam = { publish = function(text, mods) sent[#sent + 1] = text .. "/" .. mods end, listen = function() end }
package.loaded.keys = { assign = function() return true end, start = function() end }
local asked, answer = 0, nil
package.loaded["BDSM.launcher"] = { send = function(request, done)
    if request.action == "block-player" or request.action == "unblock-player" then return done(true, "") end
    same(request.action, "check-update")
    asked, answer = asked + 1, done
end }
local shown
package.loaded.view = { toast = function(text)
    shown = text
    return { IsValid = function() return true end, IsInViewport = function() return true end,
        RemoveFromParent = function() shown = nil end }
end }

local session = { menu_key = "F7", updates = "off", player_id = ("ab"):rep(16), protocol = 1, host_port = 7777, build = "1", blocked = {}, mods = {
    { id = "a", version = "1.0", hash = "abcdef0123", running = true, required = true, modes = {}, options = {} },
    { id = "z", version = "1.0", hash = "fedcba9876", running = true, required = true, modes = { "zb" }, options = {} } } }
require("BDSM.core").session = function() return session end
local menu, hosting = require("menu"), require("hosting")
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
    hooks["/Script/Engine.PlayerController:ClientRestart"]({ get = function() return none end })
    for _, run in ipairs(map_loaded) do run() end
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

local join_messages = true
local both = {}
for index = 1, 2 do
    require("BDSM.players").on_players(function(event, name) both[#both + 1] = index .. event .. tostring(name) end)
end
hosting.watch(function() return join_messages end)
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
hosting.travelling("Can't connect: nobody answered.")
to_lobby()
shows("Can't connect: nobody answered.")
wait_until_gone()

-- Joins, sees others come and go, and then the host ends the game.
hosting.travelling("Can't connect: nobody answered.")
driver, world = object({ ServerConnection = object({}) }), world + 1
map = "/TDM_Airsoft."
game = object({ PlayerArray = { player("Host"), player("Me"), player("Bot 1", true) } })
shows("Connected to the game.")
wait_until_gone()
game.PlayerArray[4] = player("Ann")
game.PlayerArray[5] = player("Bot 2", true)
shows("Ann joined the game.")
same(table.concat(both, " "), "1joinedAnn 2joinedAnn")
same(shown:find("Bot", 1, true), nil)
game.PlayerArray[4] = none
shows("Ann left the game.")
to_lobby()
shows("Disconnected: the host ended the game")
same(shown:find("Can't connect", 1, true), nil)
wait_until_gone()

-- The host is gone, but Bodycam stays on the map. When the host only loads the next
-- map, that takes longer.
for _, travels in ipairs({ false, true }) do
    hosting.travelling("Can't connect.")
    driver, world = object({ ServerConnection = object({}) }), world + 1
    shows("Connected to the game.")
    arrive("/TDM_Airsoft.", driver)
    wait_until_gone()
    if travels then hooks["/Script/Engine.PlayerController:ClientTravelInternal"]() end
    driver, sent_away = none, 0
    for _ = 1, 4 do second() end
    same(sent_away, 0)
    second()
    same(sent_away, travels and 0 or 1)
    for _ = 1, travels and 85 or 0 do second() end
    same(sent_away, 1)
    to_lobby()
    shows("Disconnected: the host ended the game")
    wait_until_gone()
    for _ = 1, 100 do second() end
    same(sent_away, 1)
end

-- Goes from one game to another that doesn't answer.
hosting.travelling("Can't connect.")
driver, world = object({ ServerConnection = object({}) }), world + 1
shows("Connected to the game.")
wait_until_gone()
hosting.travelling("Can't connect: the other host did not answer.")
second()
same(shown, nil)
to_lobby()
shows("Can't connect: the other host did not answer.")
wait_until_gone()

-- Leaves on their own: nothing to report.
hosting.travelling("Can't connect.")
driver, world = object({ ServerConnection = object({}) }), world + 1
wait_until_gone()
hosting.go_to_lobby()
arrive("/Lobby/Lobby.", none)
second()
same(shown, nil)

-- Hosts.
hosting.travelling()
hosting.start("/Game/TDM_Airsoft", true)
game = object({ PlayerArray = { player("Me"), player("Bot 1", true) } })
arrive("/TDM_Airsoft.", object({ ServerConnection = none }))
shows("The game is open. Players can join now.")
same(sent[#sent]:match("^1;7777;1;1x%x+;tdm;TDM_Airsoft/a=1.0=abcdef01$") ~= nil, true)
wait_until_gone()
game.PlayerArray[3] = player("Ann")
shows("Ann joined the game.")
wait_until_gone()

join_messages = false
game.PlayerArray[4] = player("Cat")
second()
same(shown, nil)
game.PlayerArray[4] = none
second()
join_messages = true

-- The host's BDSM and the guest's: password, settings, texts, kick and block.
local CLIENT, SERVER = "/Script/Engine.PlayerController:ClientMessage", "/Script/Engine.PlayerController:ServerExecRPC"
local guests, sha256 = require("guests"), require("sha256")
local function param(value) return { get = function() return value end } end
local function answer_as(who, text)
    hooks[SERVER](param(who:GetOwner()), param(text))
    run_later()
end
local ann = game.PlayerArray[3]:GetOwner()
same(ann.got[1]:match("^BDSM.hello|1 %x+ 0$") ~= nil, true)
session.mods[1].name, session.mods[1].options = "A", {
    { key = "speed", type = "number", value = 1.5, min = 0.0, max = 2.0 },
    { key = "mine", type = "toggle", value = true, personal = true },
    { key = "wave", type = "key", value = "G" },
    { key = "on", type = "toggle", value = true },
}
session.mods[2].options = {}
local core = require("BDSM.core")
core.append(core.FOLLOWERS, "a")
wait_until_gone()
local asked_again = #ann.got
same(asked_again > 2, true)
answer_as(game.PlayerArray[3], "bdsm 1 short -")
answer_as(game.PlayerArray[3], "quit")
second()
same(guests.list()[1].ready, nil)
local asked_with = ann.got[1]:match("1 (%x+) 0$")
answer_as(game.PlayerArray[3], "bdsm 1 0f0f " .. ("c"):rep(32) .. " -") -- to an older question
same(guests.list()[1].ready, nil)
answer_as(game.PlayerArray[3], "bdsm 1 " .. asked_with .. " " .. ("c"):rep(32) .. " -")
same(guests.list()[1].ready, true)
second()
same(ann.got[#ann.got], "BDSM.options|a\nspeed=1.5\non=true")
local count = #ann.got
second()
same(#ann.got, count)
session.mods[1].options[1].value = 2.0
second()
same(ann.got[#ann.got], "BDSM.options|a\nspeed=2.0\non=true")
BDSM.message("+3\nrounds", ann)
second()
same(ann.got[#ann.got], "BDSM.message|+3 rounds")
same(shown, nil)
-- Texts between the copies of a mod. Only guests who were let in count.
local received = {}
BDSM.on_receive("a", function(text, from) received[#received + 1] = text .. (from and " from " .. from:GetFullName() or "") end)
same(BDSM.send("a", "hi\nthere"), true)
same(ann.got[#ann.got], "BDSM.mod|a\nhi\nthere")
same(BDSM.send("a", "hi", player("Eve"):GetOwner()), false)
same(pcall(BDSM.send, "a", ("x"):rep(5000)), false)
same(pcall(BDSM.send, "nope", "x"), false)
answer_as(game.PlayerArray[3], "bdsm-mod a yes")
answer_as(player("Eve"), "bdsm-mod a from outside")
answer_as(game.PlayerArray[3], "bdsm-mod z no")
same(table.concat(received, ","), "yes from Controller of Ann")
local people = BDSM.players()
same(#people .. people[1].name .. tostring(people[1].own) .. people[2].name .. tostring(people[2].own), "2MetrueAnnfalse")
same(BDSM.game().role .. BDSM.game().place .. BDSM.game().mode, "hostmatchtdm")
guests.kick(guests.list()[1])
same(ann.got[#ann.got], "BDSM.bye|kicked")
second()
same(ann.left, nil) -- the reason has to arrive first
second()
same(ann.left, "?closed")
for _ = 1, 4 do second() end
same(ann.Pawn.gone, nil)
second()
second()
same(ann.Pawn.gone, true) -- stays in spite of it
game.PlayerArray[3] = nil
second()
second()

-- With a password: the right one, a wrong one, none, and somebody who is blocked.
local function guest_answers(word, id)
    guests.host("secret")
    game.PlayerArray[3] = player("Bob")
    local bob = game.PlayerArray[3]:GetOwner()
    second()
    local number = bob.got[1]:match("^BDSM.hello|1 (%x+) 1$")
    id = id or ("d"):rep(32)
    answer_as(game.PlayerArray[3], ("bdsm 1 %s %s %s"):format(number, id, word and sha256(number .. ":" .. id .. ":" .. word) or "-"))
    local ready = guests.list()[1].ready == true
    return ready, bob.got[#bob.got], bob
end
same(guest_answers("secret"), true)
local blocked
guests.block(guests.list()[1], function(text) blocked = text end)
same(blocked, "Bob is blocked. Blocked players are listed on the PLAY page.")
same(session.blocked[1].name, "Bob")
local ready, last = guest_answers("secret")
same(ready, false)
same(last, "BDSM.bye|blocked")
guests.unblock(session.blocked[1], function() end)
same(guest_answers("secret"), true)
ready, last = guest_answers("Secret")
same(ready, false)
same(last, "BDSM.bye|password")
same(guest_answers(nil), false)
-- Somebody without BDSM never answers.
guests.host("secret")
game.PlayerArray[3] = player("Eve")
local eve = game.PlayerArray[3]:GetOwner()
for _ = 1, 25 do second() end
same(eve.left, nil)
for _ = 1, 10 do second() end
same(eve.left ~= nil, true)
-- After leaving, nobody is listed any more, and the password is gone.
same(#guests.list(), 1)
guests.left()
same(#guests.list(), 0)
same(guests.has_password(), false)
game.PlayerArray[3] = nil

-- The same from the guest's side.
hosting.travelling("Can't connect.")
guests.join("secret")
local me = object({ ServerExecRPC = function(self, text) self.said = text end })
local function from_host(kind, text)
    hooks[CLIENT](param(me), param(text), param(kind))
    run_later()
end
driver, world = object({ ServerConnection = object({}) }), world + 1
for _, run in ipairs(map_loaded) do run() end
run_later()
shows("Connected to the game.")
same(hosting.in_party(), false)
from_host("BDSM.hello", "1 0f0f 1")
same(me.said, "bdsm 1 0f0f " .. session.player_id .. " " .. sha256("0f0f:" .. session.player_id .. ":secret"))
from_host("BDSM.hello", "1 0f0f 0")
same(me.said, "bdsm 1 0f0f " .. session.player_id .. " -")
from_host("BDSM.options", "a\nspeed=2.0")
same(shared["bdsm:host:a"], "speed=2.0\n")
from_host("BDSM.options", "nope\nspeed=2.0")
same(shared["bdsm:host:nope"], nil)
from_host("BDSM.message", "hello " .. ("x"):rep(1000))
shows("hello")
same(#shown < 400, true)
received = {}
from_host("BDSM.mod", "a\nhello\nguest")
from_host("BDSM.mod", "a\n" .. ("x"):rep(5000))
same(table.concat(received, ","), "hello\nguest")
controller.ServerExecRPC = function(self, text) self.said = text end
same(BDSM.send("a", "hi"), true)
same(controller.said, "bdsm-mod a hi")
same(BDSM.game().role, "guest")
from_host("BDSM.bye", "you smell")
from_host("BDSM.bye", "password")
to_lobby()
shows("the password is missing or incorrect")
same(shared["bdsm:host:a"], "")
wait_until_gone()

hosting.travelling()
hosting.start("/Game/TDM_Airsoft", true)
arrive("/TDM_Airsoft.", none)
shows("This game is not open to others.")
wait_until_gone()

-- Hosts from inside a match: that only works after a stay in the lobby.
local hosted = 0
local function host_next() hosted = hosted + 1 end
arrive("/TDM_Airsoft.", object({ ServerConnection = none }))
same(hosting.can_host(), false)
hosting.go_to_lobby(host_next)
same(visited[#visited], "lobby")
arrive("/LobbyHost.", none) -- a detour
same(hosted, 0)
arrive("/Lobby/Lobby.", none)
same(hosted, 1)
same(hosting.can_host(), true)
to_lobby()
same(hosted, 1)
hosting.go_to_lobby(host_next)
hosting.travelling() -- the player chose something else
to_lobby()
same(hosted, 1)

-- Opens the lobby as a party, takes everyone to a match, and on to the next map.
local LOBBY = "/Game/Map/Lobby/Lobby.Lobby:PersistentLevel.Controller"
local host = object({ ServerConnection = none })
hosting.travelling()
hosting.start("/Game/Map/Lobby/Lobby", true)
same(hosting.in_party(), false)
arrive(LOBBY, host)
shows("The party is open.")
same(hosting.in_party(), true)
same(hosting.can_host(), false)
-- Any mode can follow, so all mods count.
same(sent[#sent]:find(";any;Lobby/a=1.0=abcdef01,z=1.0=fedcba98", 1, true) ~= nil, true)
wait_until_gone()
same(hosting.hosts_match(), false)
hosting.moving_on()
mode_class = "GM_Zombie_C"
arrive("/Game/GM_Maps/Zombie/ZB_Asylum.ZB_Asylum:PersistentLevel.Controller", host)
same(hosting.in_party(), false)
same(sent[#sent]:find(";zb;ZB_Asylum/", 1, true) ~= nil, true)
second()
same(shown, nil)
-- After a map vote, the map has a name without the mode.
arrive("/Game/Asylum/Maps/Asylum.Asylum:PersistentLevel.Controller", host)
same(sent[#sent]:find(";zb;Asylum/a=1.0=abcdef01,z=", 1, true) ~= nil, true)
-- Everyone goes back to the lobby, and on again.
same(hosting.hosts_match(), true)
hosting.moving_on(true)
arrive(LOBBY, host)
shows("All players returned to the lobby.")
same(hosting.in_party(), true)
wait_until_gone()
mode_class = "GM_New_C"
arrive("/Game/Asylum/Maps/New.New:PersistentLevel.Controller", host)
same(sent[#sent]:find(";any;New/a=1.0=abcdef01,z=", 1, true) ~= nil, true)
arrive(LOBBY, none) -- the game's own way back
same(sent[#sent], "/")
same(hosting.in_party(), false)

-- By address, Steam friends are not told. The match doesn't start.
hosting.travelling()
hosting.start("/Game/Map/Lobby/Lobby", false)
local before = #sent
arrive(LOBBY, host)
same(hosting.in_party(), true)
wait_until_gone()
hosting.moving_on()
for _, run in ipairs(slow) do run() end -- also the one from the match that did start
shows("The match did not start.")
same(hosting.in_party(), true)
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
hosting.travelling()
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

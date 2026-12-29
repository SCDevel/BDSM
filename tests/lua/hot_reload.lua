-- The development mod dev/hot-reload-poc, with BDSM's real API and stand-ins for UE4SS and
-- the game. Run from the repository: lua tests/lua/hot_reload.lua
--
-- This checks the mod's own logic. How UE4SS schedules its work, and whether it can read the
-- file under Proton or Windows, is only known from trying it in the game.
package.path = "dev/hot-reload-poc/Scripts/?.lua;lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function has(text, part)
    if not text:find(part, 1, true) then error(text .. "\nwanted: " .. part, 2) end
end

local real_print, printed = print, {}
function print(text) printed[#printed + 1] = text end

-- UE4SS ------------------------------------------------------------------------

local shared, loops, later, binds = {}, {}, {}, {}
local queued = {} -- work for the game thread, which runs when `deliver` is called
local registered = 0 -- everything that UE4SS would keep until the game is closed
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
Key, ModifierKey = { F9 = 9 }, { SHIFT = 16, CONTROL = 17, ALT = 18 }
function RegisterKeyBind(code, held, run)
    registered = registered + 1
    if run then return end
    assert(not binds[code], "bound twice")
    binds[code] = held
end
function LoopInGameThreadWithDelay(_, run)
    registered = registered + 1
    loops[#loops + 1] = run
end
function ExecuteInGameThreadWithDelay(_, run)
    registered = registered + 1
    later[#later + 1] = run
end
function ExecuteInGameThread(run) queued[#queued + 1] = run end
local function deliver()
    local waiting = queued
    queued = {}
    for _, work in ipairs(waiting) do work() end
end
for _, name in ipairs({ "LoopAsync", "RegisterHook", "RegisterInitGameStatePostHook", "RegisterConsoleCommandHandler" }) do
    _G[name] = function() registered = registered + 1 end
end
function FName(text) return text end

-- The game ---------------------------------------------------------------------

local LOBBY = "PC /Game/Map/Lobby/Lobby.Lobby:x"
local function object(fields)
    fields.IsValid = function() return true end
    return fields
end
local none = { IsValid = function() return false end }
local place, world
local function in_lobby() place, world = LOBBY, object({}) end
in_lobby()
package.loaded.UEHelpers = {
    GetWorld = function() return world end,
    GetPlayerController = function()
        return place and object({ GetFullName = function() return place end, ClientMessage = function() end }) or none
    end,
}

-- BDSM -------------------------------------------------------------------------

local online = { id = "online_play", name = "Online Play", status = "off", options = {} }
local own = { id = "hot-reload-poc", name = "Test", status = "on",
    options = { { key = "ping_key", type = "key", value = "F9" } } }
local session = { mods = { own, online } }
local core = require("BDSM.core")
core.session = function() return session end

-- The payload is only looked for in one place, inside of the mod's folder.
local PATH = "C:\\BDSM\\data\\run\\..\\..\\mods\\hot-reload-poc\\Scripts\\payload.lua"
local source -- nil if the file is missing
local opened = 0 -- how often it was opened
local real_open, real_getenv = io.open, os.getenv
function os.getenv(name) return name == "BDSM_RUN_DIR" and "C:\\BDSM\\data\\run" or real_getenv(name) end
function io.open(path, how)
    opened = opened + 1
    same(path, PATH)
    same(how, "rb")
    if not source then return nil, path .. ": No such file or directory", 2 end
    return { close = function() end, read = function(_, count) return source ~= "" and source:sub(1, count) or nil end }
end

-- Types `bdsm <name>`, and returns the one line that the mod answers.
local function run(name)
    printed = {}
    core.set(core.call_variable(name), " ")
    for _, step in ipairs(loops) do step() end
    same(#printed, 1)
    return (printed[1]:gsub("\n$", ""))
end
-- Delivers the key presses that wait, and returns the messages that show up.
local function arrive()
    shared[core.MESSAGES] = ""
    deliver()
    local list = {}
    for line in shared[core.MESSAGES]:gmatch("([^\n]*)\n") do
        list[#list + 1] = assert(line:match("^3\t(.*)$"), "not a message for 3 seconds")
    end
    return list
end
-- Presses the key, and returns the one message that shows up.
local function press()
    binds[Key.F9]()
    local list = arrive()
    same(#list, 1)
    return list[1]
end

-- Counts whenever any part of such a payload runs. Payloads get copies of the libraries,
-- with everything that is in them.
local executed = 0
function math.executed() executed = executed + 1 end
local function payload(version)
    return ([[
        math.executed()
        return {
            version = "%s",
            ping = function(count) math.executed() return "ping %s/" .. count end,
            key = function(count) math.executed() return "key %s/" .. count end,
        }]]):format(version, version, version)
end
local IN_MATCH = "PC /Game/GM_Maps/TeamDeathmatch/TDM_Airsoft.TDM_Airsoft:x"
local ALONE, OFFLINE = "only available alone in the main lobby.", "Online Play must be installed, but not running."

-- The start: a payload that works is there, but isn't even read before the command. -------

source = payload("0")
dofile("dev/hot-reload-poc/Scripts/main.lua")
has(printed[#printed], "No payload is loaded. Use: bdsm hotreload")
binds[Key.F9]() -- UE4SS may report an old key press now
same(#arrive(), 0)
for _, step in ipairs(later) do step() end
for _, step in ipairs(loops) do step() end
has(run("hotping"), "No payload is loaded.")
has(press(), "No payload is loaded.")
place = IN_MATCH
has(run("hotping"), "Payload not called: " .. ALONE)
has(press(), "Payload not called: " .. ALONE)
has(run("hotreload"), "Reload refused: " .. ALONE)
in_lobby()
same(opened, 0)
same(executed, 0)
local at_start = registered
same(#loops, 2) -- one for commands, one for options
same(registered, 8 + 2 + 1) -- the key with every combination of held keys, and its first wait
local _, commands = shared[core.COMMANDS]:gsub("\n", "")
same(commands, 2)

-- A broken first payload can be repaired.
source = "return {"
has(run("hotreload"), "Reload failed, still using no payload: payload.lua:1:")
same(opened, 1)
has(run("hotping"), "No payload is loaded.")
has(press(), "No payload is loaded.")

-- The payload in the repository works.
local file = assert(real_open("dev/hot-reload-poc/Scripts/payload.lua", "rb"))
source = file:read("a")
file:close()
same(run("hotreload"), "[BDSM] Reloaded: payload 1, generation 1.")
same(run("hotping"), "[BDSM] [payload 1, generation 1] pong 1")
same(press(), "[payload 1, generation 1] key press 1")

-- Reloads: the same key and commands, one answer each, from the newest payload. ----

for number = 2, 20 do
    source = payload("1." .. number)
    -- Nothing changes until the command is used.
    has(run("hotping"), ("generation %d]"):format(number - 1))
    same(run("hotreload"), ("[BDSM] Reloaded: payload 1.%d, generation %d."):format(number, number))
    has(run("hotping"), ("[payload 1.%d, generation %d] ping 1.%d/"):format(number, number, number))
    same(press(), ("[payload 1.%d, generation %d] key 1.%d/%d"):format(number, number, number, number))
end

-- Failed reloads keep the old payload. ---------------------------------------------

local pings, presses = 39, 20 -- so far
local function still_old()
    pings, presses = pings + 1, presses + 1
    same(run("hotping"), ("[BDSM] [payload 1.20, generation 20] ping 1.20/%d"):format(pings))
    same(press(), ("[payload 1.20, generation 20] key 1.20/%d"):format(presses))
end
still_old()

local function fails(text, problem)
    source = text
    local answer = run("hotreload")
    has(answer, "Reload failed, still using payload 1.20, generation 20: ")
    has(answer, problem)
    still_old()
end
local GOOD = [[ping = function() return "x" end, key = function() return "x" end]]

fails(nil, "can't open " .. PATH .. ": No such file or directory (error 2)")
fails("", "empty")
fails(("-"):rep(64 * 1024 + 1), "larger than 64 KB")
fails("return { version = ", "payload.lua:1:")
fails(string.dump(function() return {} end), "binary chunk")
fails("error('broken')", "payload.lua:1: broken")
fails("error({})", "table:")
fails("return nil", "must return a table")
fails("return 'text'", "must return a table")
fails("return { " .. GOOD .. " }", "'version' must be a string")
fails("return { version = 2, " .. GOOD .. " }", "'version' must be a string")
fails("return { version = 'a b', " .. GOOD .. " }", "'version' may only")
fails("return { version = '', " .. GOOD .. " }", "'version' may only")
fails("return { version = ('1'):rep(33), " .. GOOD .. " }", "'version' may only")
fails("return { version = '2', ping = function() return 'x' end }", "'key' must be a function")
fails("return { version = '2', ping = 'x', key = function() return 'x' end }", "'ping' must be a function")
fails("return { version = '2', start = 1, " .. GOOD .. " }", "unknown field 'start'")
fails("return { version = '2', 'x', " .. GOOD .. " }", "unknown field '1'")
-- One good callback doesn't help.
fails("return { version = '2', ping = function() return 'x' end, key = function() return nil + 1 end }", "'key' failed:")
fails("return { version = '2', ping = function() end, key = function() return 'x' end }", "'ping' failed: it must return")
fails("return { version = '2', ping = function() return 5 end, key = function() return 'x' end }", "'ping' failed: it must return")
fails("return { version = '2', ping = function() return ('x'):rep(201) end, key = function() return 'x' end }",
    "'ping' failed: it must return")
-- Nothing with effects outside of the payload is there.
for _, name in ipairs({ "BDSM", "ModRef", "RegisterKeyBind", "RegisterHook", "LoopAsync", "LoopInGameThreadWithDelay",
    "ExecuteInGameThread", "FName", "StaticFindObject", "require", "package", "load", "dofile", "io", "os", "debug", "print",
    "coroutine", "setmetatable", "getmetatable", "rawset", "_G" }) do
    fails(("assert(%s, 'not there: %s')"):format(name, name), "not there: " .. name)
end
fails("leaked = 1", "the global 'leaked' can't be set")
same(rawget(_G, "leaked"), nil)

-- Outside of the lobby, the payload is neither read nor called. ------------------------

local function refused(reason)
    source = payload("9")
    local opened_before, executed_before = opened, executed
    has(run("hotreload"), "Reload refused: " .. reason)
    has(run("hotping"), "Payload not called: " .. reason)
    has(press(), "Payload not called: " .. reason)
    same(opened, opened_before)
    same(executed, executed_before)
end
-- The same, and then goes back to the lobby. Refused calls don't count.
local function refused_there(reason)
    refused(reason)
    in_lobby()
    still_old()
end

world = object({ NetDriver = object({}) }) -- hosts a party
refused_there(ALONE)
world = object({ NetDriver = object({ ServerConnection = object({}) }) }) -- in somebody's party
refused_there(ALONE)
place = "PC /Game/Map/LobbyHost.LobbyHost:x" -- the start of the game
refused_there(ALONE)
place = IN_MATCH -- alone
refused_there(ALONE)
place = nil -- a map is being loaded
refused_there(ALONE)
world = none
refused_there(ALONE)
world = nil
refused_there(ALONE)
world = setmetatable(object({}), { __index = function() error("gone") end })
refused_there("the state of the game is unknown:")

-- With Online Play, "alone" is not enough: this player may be joining somebody.
online.status = "on"
refused(OFFLINE)
online.status = "off"
still_old()
session.mods = { own } -- not installed, so nothing is known about it
refused(OFFLINE)
session.mods = { own, online }
still_old()

-- The same once BDSM's menu tells how things are. Turning Online Play on or off counts
-- from the next start.
local installed = require("BDSM.installed")
online.running, online.status = true, "off"
installed.tell(session)
refused(OFFLINE)
online.running = nil
installed.tell(session)
refused(OFFLINE)
online.running, online.status = false, "on"
installed.tell(session)
still_old()
source = payload("2")
same(run("hotreload"), "[BDSM] Reloaded: payload 2, generation 21.")

-- An error that the check didn't meet: it is shown, and the next call works. ----------

source = [[return {
    version = "3",
    ping = function(count) return count % 2 == 0 and "even" or count == 1 and "first" or nil + 1 end,
    key = function(count) return "key " .. count end,
}]]
run("hotreload")
local odd, even = run("hotping"), run("hotping")
if pings % 2 == 1 then odd, even = even, odd end
has(odd, "[payload 3, generation 22] 'ping' failed: payload.lua:3:")
same(even, "[BDSM] [payload 3, generation 22] even")
presses = presses + 1
same(press(), ("[payload 3, generation 22] key %d"):format(presses))

-- A payload only changes its own copies of the libraries.
local format, insert = string.format, table.insert
source = "string.format, table.insert = nil, nil\n" .. payload("4")
same(run("hotreload"), "[BDSM] Reloaded: payload 4, generation 23.")
same(string.format, format)
same(table.insert, insert)

-- Key presses that arrive after something else happened. ---------------------------------

local tap = binds[Key.F9] -- presses the key, without delivering that
-- Delivers `count` presses. All of them must call this payload, and nothing else runs.
local function arrive_at(count, version, number)
    local before = executed
    local list = arrive()
    same(#list, count)
    for _, text in ipairs(list) do
        presses = presses + 1
        same(text, ("[payload %s, generation %d] key %s/%d"):format(version, number, version, presses))
    end
    same(executed, before + count)
end
local function reload_to(version, number)
    source = payload(version)
    local before = executed
    same(run("hotreload"), ("[BDSM] Reloaded: payload %s, generation %d."):format(version, number))
    same(executed, before + 3) -- the file and both callbacks, once each; no waiting key press
end
local function broken(text, problem)
    source = text
    has(run("hotreload"), problem)
end

-- After a reload, they use the new payload.
tap()
tap()
reload_to("5", 24)
arrive_at(2, "5", 24)
-- After failed ones, the old payload: whether the file, or only a callback is broken.
tap()
broken("return {", "Reload failed, still using payload 5, generation 24: payload.lua:1:")
tap()
broken("return { version = '6', ping = function() return 'x' end, key = function() end }",
    "Reload failed, still using payload 5, generation 24: 'key' failed:")
broken(nil, "Reload failed, still using payload 5, generation 24: can't open")
arrive_at(2, "5", 24)
-- Both in a row, with presses in between.
tap()
reload_to("6", 25)
tap()
broken("error('broken')", "Reload failed, still using payload 6, generation 25: payload.lua:1: broken")
tap()
arrive_at(3, "6", 25)

-- What counts is where the player is when they arrive, not when the key was pressed.
for _, leave in ipairs({
    function() place = IN_MATCH end,
    function() place = nil end,
    function() world = object({ NetDriver = object({}) }) end,
    function() world = object({ NetDriver = object({ ServerConnection = object({}) }) }) end,
    function() world = nil end,
}) do
    tap()
    leave()
    tap()
    local opened_before, executed_before = opened, executed
    source = payload("9")
    has(run("hotreload"), "Reload refused: " .. ALONE)
    local list = arrive()
    same(#list, 2)
    for _, text in ipairs(list) do same(text, "Payload not called: " .. ALONE) end
    same(opened, opened_before)
    same(executed, executed_before)
    in_lobby()
    same(#arrive(), 0) -- refused presses are gone, not kept for later
    tap()
    arrive_at(1, "6", 25)
end

-- All of that registered nothing.
same(registered, at_start)
same(#loops, 2)
same(#queued, 0)
_, commands = shared[core.COMMANDS]:gsub("\n", "")
same(commands, 2)

-- Reading real files, only on the system that runs this test. ------------------------------

io.open = real_open
local candidate = require("candidate")
same(assert(candidate.read("dev/hot-reload-poc/Scripts/payload.lua")).version, "1")

local temporary = os.tmpname()
local function write(text)
    local written = assert(real_open(temporary, "wb"))
    assert(written:write(text))
    assert(written:close())
end
local ok, problem = pcall(function()
    write(payload("real-1"))
    same(assert(candidate.read(temporary)).version, "real-1")
    -- The same path again, with the line ends of Windows.
    write((payload("real-2"):gsub("\n", "\r\n")))
    local checked = assert(candidate.read(temporary))
    same(checked.version, "real-2")
    same(checked.ping(7), "ping real-2/7")
    write("")
    local nothing, why = candidate.read(temporary)
    same(nothing, nil)
    has(why, "empty")
    write(("-"):rep(64 * 1024 + 1))
    nothing, why = candidate.read(temporary)
    same(nothing, nil)
    has(why, "larger than 64 KB")
    -- A missing file: the path once, and what the system says about it.
    assert(os.remove(temporary))
    local _, reason, code = real_open(temporary, "rb")
    nothing, why = candidate.read(temporary)
    same(nothing, nil)
    same(why, ("can't open %s (error %d)"):format(reason, code))
    has(why, temporary .. ": ")
end)
os.remove(temporary)
if not ok then error(problem, 0) end

real_print("hot_reload: ok")

-- Plays through turning mods on while the game runs, with stand-ins for the game, UE4SS and
-- BDSM.exe: the menu and the mods, each with modules of its own, as in UE4SS.
-- Run from the repository: lua tests/lua/live_start.lua

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
local function has(text, part)
    if not tostring(text):find(part, 1, true) then error(("%s is not in: %s"):format(part, tostring(text)), 2) end
end

local ZOMBIES, TITLE = "zombies_extended", "Zombies: Extended Edition"
local SHARED = "lua/shared/?.lua;lua/shared/?/?.lua;"
local MENU_PATH, MOD_PATH = "lua/BDSM/Scripts/?.lua;" .. SHARED, "mods/zombies_extended/Scripts/?.lua;" .. SHARED

-- The game ------------------------------------------------------------------------

local function object(members)
    members.IsValid = function() return true end
    return members
end
local LOBBY, MATCH = "PlayerController /Game/Map/Lobby/Lobby.Lobby:Level", "PlayerController /Game/Maps/ZB.ZB:Level"
local map, driver
package.loaded.UEHelpers = {
    GetPlayerController = function() return object({ GetFullName = function() return map end }) end,
    GetWorld = function() return object({ NetDriver = driver }) end,
}
function StaticFindObject() return nil end
function FindFirstOf() return nil end
function FindAllOf() return nil end

-- States --------------------------------------------------------------------------

local COMMON, PATH = {}, package.path
for name in pairs(package.loaded) do COMMON[name] = true end
local current

local function switch(to)
    local loaded = {}
    for name, value in pairs(package.loaded) do
        if not COMMON[name] then loaded[name], package.loaded[name] = value, nil end
    end
    if current then current.loaded = loaded end
    for name, value in pairs(to and to.loaded or {}) do package.loaded[name] = value end
    current, package.path = to, to and to.path or PATH
end

-- Calls `run` with the modules of this state.
local function inside(state, run, ...)
    local before = current
    if before ~= state then switch(state) end
    local result = table.pack(pcall(run, ...))
    if before ~= state then switch(before) end
    if not result[1] then error(result[2], 0) end
    return table.unpack(result, 2, result.n)
end

-- UE4SS -----------------------------------------------------------------------------

local now, later, registered, restarts, starts, shared, log
local states = {} -- by mod
local mains = {}  -- main.lua of made-up mods
local stuck = false -- whether UE4SS doesn't get to starting mods
local off_thread = false -- while main.lua runs beside the game
local misuse = {}

function print(text) log[#log + 1] = text end

local function on_game_thread(what)
    if off_thread then misuse[#misuse + 1] = what .. " beside the game's thread" end
end
local function register(kind, name, run)
    on_game_thread(kind)
    registered[#registered + 1] = { what = kind .. " " .. name, state = current, run = run }
end
function RegisterHook(path, run) register("hook", path, run) end
function RegisterConsoleCommandHandler(name, run) register("console", name, run) end
function LoopInGameThreadWithDelay(delay, run) register("loop", delay, run) end
function ExecuteInGameThreadWithDelay(delay, run) later[#later + 1] = { at = now + delay, state = current, run = run } end
local STAND_INS = { RegisterHook, RegisterConsoleCommandHandler, LoopInGameThreadWithDelay, ExecuteInGameThreadWithDelay }

ModRef = {
    GetSharedVariable = function(_, name)
        on_game_thread("reading " .. name)
        return shared[name]
    end,
    SetSharedVariable = function(_, name, value)
        on_game_thread("writing " .. name)
        shared[name] = value
    end,
}

local function run_main(id)
    states[id] = { path = MOD_PATH, loaded = {} }
    inside(states[id], mains[id] or function() dofile("mods/zombies_extended/Scripts/main.lua") end)
end

-- What RestartMod leads to, on UE4SS's own thread. It only logs problems.
local function restart(id)
    starts[#starts + 1] = id
    off_thread = true
    local ok, problem = pcall(run_main, id)
    off_thread = false
    if not ok then print(problem) end
end

local function advance(duration)
    local stop = now + duration
    while now < stop do
        now = now + 50
        if not stuck then
            local queued = restarts
            restarts = {}
            for _, id in ipairs(queued) do restart(id) end
        end
        local waiting = later
        later = {}
        for _, one in ipairs(waiting) do
            if one.at <= now then inside(one.state, one.run) else later[#later + 1] = one end
        end
    end
end

-- All that a mod registered, sorted.
local function registrations(id)
    local list = {}
    for _, one in ipairs(registered) do
        if one.state == states[id] then list[#list + 1] = one.what end
    end
    table.sort(list)
    return list
end

local function run_loops(id)
    for _, one in ipairs(registered) do
        if one.state == states[id] and one.what:find("^loop") then inside(one.state, one.run) end
    end
end

-- BDSM.exe ----------------------------------------------------------------------------

local description -- what is in session.lua
local requests, saved, save_fails, check_answer, check_delay

local function copy(value)
    if type(value) ~= "table" then return value end
    local new = {}
    for key, part in pairs(value) do new[key] = copy(part) end
    return new
end

local real_dofile, real_getenv = dofile, os.getenv
function os.getenv(name) return name == "BDSM_RUN_DIR" and "run" or real_getenv(name) end
function dofile(path)
    if path == "run\\session.lua" then return copy(description) end
    return real_dofile(path)
end

local function send(request, done)
    requests[#requests + 1] = request.action
    if request.action == "check-live-start" then
        return ExecuteInGameThreadWithDelay(check_delay, function() done(table.unpack(check_answer)) end)
    end
    same(request.action, "enable-mod")
    ExecuteInGameThreadWithDelay(100, function()
        if save_fails then return done(false, "not saved") end
        saved[request.id] = request.enabled
        local name
        for _, mod in ipairs(description.mods) do name = mod.id == request.id and mod.name or name end
        done(true, ("%s is %s from the next start"):format(name, request.enabled and "on" or "off"))
    end)
end

-- The options as in mod.toml.
local function zombies_options()
    local list, option = {}, nil
    for line in io.lines("mods/zombies_extended/mod.toml") do
        if line:find("^%[") then
            local key = line:match("^%[options%.([%w_]+)%]$")
            option = key and { key = key, name = key, choices = {} }
            list[#list + 1] = option
        end
        local field, value = line:match("^(%l+) = (.+)$")
        if option and field and field ~= "choices" then
            local text = value:match('^"(.*)"$')
            if text then value = text
            elseif value == "true" or value == "false" then value = value == "true"
            else value = tonumber(value) + 0.0 end
            option[field == "default" and "value" or field] = value
        end
    end
    return list
end

local function describe(id, name, fields)
    local mod = { id = id, name = name, version = "0.10.0", hash = ("ab12"):rep(16), status = "off", required = true, modes = {},
        needs = {}, unmet = {}, assets_ready = true, built_in = false, live_start = true, options = {}, presets = {} }
    for key, value in pairs(fields or {}) do mod[key] = value end
    return mod
end

-- The menu ------------------------------------------------------------------------------

local menu, session, message

-- Starts the game with these mods installed.
local function begin(...)
    now, later, registered, restarts, starts, shared, log = 0, {}, {}, {}, {}, {}, {}
    requests, saved, save_fails, check_answer, check_delay = {}, {}, false, { true, "" }, 100
    states, mains, stuck, map, driver, message = {}, {}, false, LOBBY, nil, nil
    description = { mods = { ... }, broken = {}, backups = {}, version = "1", build = "1" }
    function RestartMod(id) restarts[#restarts + 1] = id end
    menu = { path = MENU_PATH, loaded = { ["BDSM.launcher"] = { send = send } } }
end

local function zombies(fields)
    local mod = describe(ZOMBIES, TITLE, { modes = { "zb" }, settings_page = true, options = zombies_options() })
    for key, value in pairs(fields or {}) do mod[key] = value end
    return mod
end

-- What the menu does when the game starts; see BDSM/Scripts/main.lua.
local function open_menu()
    inside(menu, function()
        local installed = require("BDSM.installed")
        session = require("BDSM.core").session()
        for _, mod in ipairs(session.mods) do mod.running = installed.starts(session, mod) end
        installed.tell(session)
    end)
end

local function row(name)
    for _, page in ipairs(require("pages").list(session)) do
        if page.title == "MODS" then
            for _, one in ipairs(page.rows(session, {})) do
                if (one.label or ""):find(name, 1, true) == 1 then return one end
            end
        end
    end
    error("no row " .. name)
end
local function box(name)
    local one = inside(menu, row, name)
    return (one.ticked and "ticked" or "empty") .. (one.active and " green" or " grey")
end
local function value(name) return inside(menu, row, name).value end
-- The text right below the mod: whether it runs, and why not.
local function status(name)
    return inside(menu, function()
        for _, page in ipairs(require("pages").list(session)) do
            local rows = page.title == "MODS" and page.rows(session, {}) or {}
            for index, one in ipairs(rows) do
                if one.title and one.label:find(name, 1, true) == 1 then
                    local below = rows[index + 1]
                    return below and below.child and below.text or nil
                end
            end
        end
        error("no mod " .. name)
    end)
end
local function press(name)
    inside(menu, function() row(name).press(function(text) message = text end) end)
end
local function start_variable(id) return shared["bdsm:start:" .. id] end

local ON = TITLE .. " is on from the next start"
local WAITS = "Turned on, but not running. "
local STARTING = "Starting. Not confirmed as running yet."
local STARTED = "Running now. Started without a restart."

-- Zombies Extended ------------------------------------------------------------------------

begin(zombies())
open_menu()
same(box(TITLE), "empty grey")
-- An option that was changed since the start of the game.
inside(menu, function() require("menu_side").tell_option(ZOMBIES, "limit_ammo", false) end)
states.watcher = { path = MOD_PATH, loaded = {} }
local function mods_text() return inside(states.watcher, function() return require("BDSM").mods_text("zb") end) end
same(mods_text(), "")

stuck = true
press(TITLE)
advance(1000)
same(table.concat(requests, ","), "enable-mod,check-live-start")
same(saved[ZOMBIES], true)
same(#restarts, 1)
-- Asked, but UE4SS has not done it yet.
same(message, "Starting " .. TITLE .. "...")
same(box(TITLE), "ticked grey")
same(status(TITLE), STARTING)
same(mods_text(), "")
press(TITLE) -- off, and on again: still one start
advance(200)
same(status(TITLE), nil)
press(TITLE)
advance(200)
same(#restarts, 1)

stuck = false
local told = shared["bdsm:mods"]
for _ = 1, 20 do
    if start_variable(ZOMBIES) == "running" then break end
    advance(50)
end
-- Other players' mods are compared with it from the moment it runs.
if shared["bdsm:mods"] == told then has(mods_text(), "zombies_extended=0.10.0=ab12ab12") end
advance(500)
same(message, TITLE .. " is on and running.")
same(box(TITLE), "ticked green")
same(status(TITLE), STARTED)
has(mods_text(), "zombies_extended=0.10.0=ab12ab12")
same(table.concat(starts, ","), ZOMBIES)

-- Everything is there once.
local live_registrations = table.concat(registrations(ZOMBIES), "\n")
local hooks = {}
for _, what in ipairs(registrations(ZOMBIES)) do
    if what:find("^hook") then
        same(hooks[what], nil)
        hooks[what] = true
    end
end
same(hooks["hook /Script/Bodycam.MagazineManagerComponent:RemoveMag"], true)
local _, commands = shared["bdsm:commands"]:gsub("ammo\t", "")
same(commands, 1)
same(shared["bdsm:followers"], ZOMBIES .. "\n")
-- It works in the lobby, and its page shows the changed option.
inside(menu, function() require("menu_side").ask_page(ZOMBIES, { number = 1, tab = "Ammo" }) end)
run_loops(ZOMBIES)
local answer = inside(menu, function() return require("menu_side").page_answer(ZOMBIES, 1) end)
has(answer.text, "Ammo is endless")

-- Off counts from the next start, and turning it on again starts nothing.
press(TITLE)
advance(500)
same(saved[ZOMBIES], false)
same(box(TITLE), "empty green")
same(status(TITLE), "Running until Bodycam closes. Off from the next start.")
press(TITLE)
advance(500)
same(message, ON)
same(box(TITLE), "ticked green")
same(status(TITLE), STARTED)
same(#starts, 1)
same(table.concat(registrations(ZOMBIES), "\n"), live_registrations)
for _, line in ipairs(log) do assert(not line:find("lua:%d+:"), line) end

-- With the game, it starts at once and registers the same.
begin(zombies({ status = "on" }))
run_main(ZOMBIES)
open_menu()
same(table.concat(registrations(ZOMBIES), "\n"), live_registrations)
same(start_variable(ZOMBIES), nil)
same(box(TITLE), "ticked green")
same(status(TITLE), nil) -- only a start from the menu is confirmed
press(TITLE)
advance(500)
press(TITLE)
advance(500)
same(#starts, 0)

-- Only from the next start ------------------------------------------------------------------

-- Ticks the box and expects that the choice is saved, but nothing starts.
local function only_saved(part)
    open_menu()
    press(TITLE)
    advance(2000)
    same(saved[ZOMBIES], true)
    same(#starts + #restarts, 0)
    same(box(TITLE), "ticked grey")
    has(message, ON)
    if part then has(message, part) else same(message, ON) end
end

begin(zombies({ live_start = false }))
only_saved()
same(status(TITLE), WAITS .. "It can't be started while the game runs. Restart required.")
begin(zombies({ assets_ready = false }))
only_saved()
same(status(TITLE), nil) -- the row with DOWNLOAD says it
has(inside(menu, row, "Can't run. Required files").label, "missing")
begin(zombies())
description.safe = true
only_saved()
same(status(TITLE), WAITS .. "Mods are disabled for this session. Restart required.")
begin(zombies())
RestartMod = nil
only_saved()
same(status(TITLE), WAITS .. "UE4SS can't start mods while the game runs. Restart required.")

-- Another copy waits for the next start.
begin(zombies())
open_menu()
session.mods[1].installed = { version = "0.11.0", hash = "cd" }
same(status(TITLE), "Version 0.11.0 is loaded at the next start if the mod is turned on.")
press(TITLE)
advance(1000)
same(saved[ZOMBIES], true)
same(message, ON)
same(#starts, 0)
same(status(TITLE), WAITS .. "Version 0.11.0 is loaded at the next start. Restart required.")
same(value(TITLE), "RESTART")
session.mods[1].running = true
same(status(TITLE), "Running now. Version 0.11.0 is loaded at the next start. Restart required.")

-- Another copy arrives while BDSM.exe looks at the files: the page doesn't go on waiting.
begin(zombies())
open_menu()
check_delay = 500
press(TITLE)
advance(300)
same(status(TITLE), STARTING)
session.mods[1].installed = { version = "0.11.0", hash = "cd" }
advance(1000)
same(message, ON)
same(#starts, 0)
same(status(TITLE), WAITS .. "Version 0.11.0 is loaded at the next start. Restart required.")

-- Mods that it needs have to run already.
begin(zombies({ needs = { "lib" } }), describe("lib", "Library"))
only_saved("Library is not running yet. Restart required.")
same(saved.lib, true)
same(status(TITLE), WAITS .. "Library is not running yet. Restart required.")
press("Library")
advance(500)
same(status(TITLE), "Can't run. Requires Library (turned off).")
begin(zombies({ needs = { "lib" } }))
only_saved("Can't run. Requires lib (not installed)")
same(status(TITLE), "Can't run. Requires lib (not installed).")
begin(zombies({ needs = { "lib" } }), describe("lib", "Library", { status = "on" }))
open_menu()
press(TITLE)
advance(1000)
same(box(TITLE), "ticked green")
same(table.concat(starts, ","), ZOMBIES)

-- Only alone in the main lobby.
local function connection(guest)
    return object({ ServerConnection = guest and object({}) or nil })
end
for _, go in ipairs({
    function() map = MATCH end,
    function() map = "PlayerController /Game/Map/LobbyHost.LobbyHost:Level" end,
    function() map = nil end,
    function() driver = connection(false) end,
    function() driver = connection(true) end,
    function() shared["bdsm:travel"] = true end,
}) do
    begin(zombies())
    go()
    only_saved("in the main lobby")
    same(table.concat(requests, ","), "enable-mod")
    has(status(TITLE), WAITS .. "To start it without a restart")
end
-- It can be tried again there.
map, driver, shared["bdsm:travel"] = LOBBY, nil, false
same(status(TITLE), WAITS .. "Turn it off and on again to start it now, or restart Bodycam.")
press(TITLE)
advance(300)
press(TITLE)
advance(1000)
same(box(TITLE), "ticked green")

-- The player leaves while BDSM.exe looks at the files.
begin(zombies())
open_menu()
check_delay = 500
press(TITLE)
advance(300)
map = MATCH
advance(1000)
has(message, "in the main lobby")
same(#starts, 0)

-- BDSM.exe says no. Nothing was started, so it can be tried again.
begin(zombies())
check_answer = { false, "its files were changed since the game started" }
only_saved("It can't start now: its files were changed since the game started.")
same(status(TITLE), WAITS .. "Its files were changed since the game started. Restart required.")
same(value(TITLE), nil)
check_answer = { true, "" }
press(TITLE)
advance(300)
same(status(TITLE), nil)
press(TITLE)
advance(1000)
same(box(TITLE), "ticked green")
same(status(TITLE), STARTED)

-- Turned off while BDSM.exe looks at the files.
begin(zombies())
open_menu()
check_delay = 500
press(TITLE)
advance(200)
press(TITLE)
advance(1000)
same(saved[ZOMBIES], false)
same(message, TITLE .. " is off from the next start")
same(#starts, 0)

-- Turned off when UE4SS was asked already, but the mod has not started yet.
local OFF = TITLE .. " is off from the next start"
local function ask_stuck()
    begin(zombies())
    open_menu()
    stuck = true
    press(TITLE)
    advance(400)
    same(#restarts, 1)
end
local function turn_off_queued()
    ask_stuck()
    press(TITLE)
    advance(100)
    same(saved[ZOMBIES], false)
end
turn_off_queued()
stuck = false
advance(1000)
same(#starts, 1)
same(#registrations(ZOMBIES), 0)
same(message, OFF)
same(box(TITLE), "empty grey")
-- Nothing of it is there, so it can still be turned on.
press(TITLE)
advance(1000)
same(#starts, 2)
same(message, TITLE .. " is on and running.")
same(box(TITLE), "ticked green")
same(table.concat(registrations(ZOMBIES), "\n"), live_registrations)

-- On again before the mod starts: the same start counts.
turn_off_queued()
press(TITLE)
advance(100)
stuck = false
advance(1000)
same(#starts, 1)
same(box(TITLE), "ticked green")
same(table.concat(registrations(ZOMBIES), "\n"), live_registrations)

-- On again after the mod saw that it is off, but before the menu knows that.
turn_off_queued()
stuck = false
advance(50)
press(TITLE)
advance(100)
same(start_variable(ZOMBIES), "cancelled")
same(saved[ZOMBIES], true)
advance(1000)
same(#starts, 2)
same(box(TITLE), "ticked green")
same(table.concat(registrations(ZOMBIES), "\n"), live_registrations)

-- A choice that can't be saved doesn't count.
ask_stuck()
save_fails = true
press(TITLE)
advance(100)
same(message, "not saved")
stuck = false
advance(1000)
same(box(TITLE), "ticked green")

-- UE4SS takes too long, and the mod is off by then.
turn_off_queued()
advance(11000)
same(message, OFF)
stuck = false
advance(1000)
same(#registrations(ZOMBIES), 0)
same(box(TITLE), "empty grey")

-- Turned off right after the mod started: it runs until the next start.
ask_stuck()
stuck = false
advance(50)
press(TITLE)
advance(1000)
same(message, TITLE .. " is running, but off from the next start.")
same(box(TITLE), "empty green")

-- Failures ------------------------------------------------------------------------------------

-- Turns the mod off and on again: it is not started twice in one session.
-- The page shows the reason whenever the mod is on, and `shown` next to its name.
local function not_again(reason, shown)
    local before = #starts + #restarts
    local wanted = WAITS .. reason .. ". Restart required."
    same(status(TITLE), wanted)
    same(value(TITLE), shown)
    press(TITLE)
    advance(500)
    same(status(TITLE), nil)
    same(value(TITLE), nil)
    press(TITLE)
    advance(500)
    same(#starts + #restarts, before)
    same(box(TITLE), "ticked grey")
    has(message, "It could not be started before. Restart required.")
    same(status(TITLE), wanted)
    same(value(TITLE), shown)
end
local TIMED_OUT = "It did not confirm its start within 10 seconds. Check data/ue4ss/UE4SS.log"

-- UE4SS refuses.
begin(zombies())
open_menu()
function RestartMod() error("no such mod") end
press(TITLE)
advance(1000)
has(message, "It could not be started now. Restart required.")
same(box(TITLE), "ticked grey")
same(start_variable(ZOMBIES), "")
not_again("UE4SS could not start it. Details are in data/ue4ss/UE4SS.log", "ERROR")

-- UE4SS takes too long. When it starts the mod after all, that does nothing.
begin(zombies())
open_menu()
stuck = true
press(TITLE)
advance(11000)
same(message, TITLE .. " could not be started now. Restart required.")
stuck = false
advance(1000)
same(#starts, 1)
same(#registrations(ZOMBIES), 0)
same(box(TITLE), "ticked grey")
not_again(TIMED_OUT, "ERROR")

-- The player went to a match before UE4SS started the mod.
begin(zombies())
open_menu()
stuck = true
press(TITLE)
advance(1000)
map, stuck = MATCH, false
advance(1000)
same(start_variable(ZOMBIES), "refused")
same(#registrations(ZOMBIES), 0)
same(message, TITLE .. " could not be started now. Restart required.")
map = LOBBY
not_again("The main lobby was left, or a game or party was opened, before it could start") -- not the mod's fault

-- main.lua has a mistake.
begin(zombies())
open_menu()
mains[ZOMBIES] = function() error("a mistake") end
press(TITLE)
advance(11000)
same(message, TITLE .. " could not be started now. Restart required.")
not_again(TIMED_OUT, "ERROR")

-- The mod fails halfway: what it registered stays with UE4SS, but does nothing, and the menu
-- shows nothing of it.
local calls = 0
local function half_a_mod(problem)
    return function()
        local BDSM = require("BDSM")
        BDSM.start(ZOMBIES, function()
            local function count(result)
                return function()
                    calls = calls + 1
                    return result
                end
            end
            BDSM.host_options(ZOMBIES)
            BDSM.command("half", "bdsm half", count())
            BDSM.menu_page(ZOMBIES, "Half", count())
            RegisterHook("/Script/Engine.Half:Hook", count(5))
            RegisterConsoleCommandHandler("half", count(true))
            LoopInGameThreadWithDelay(123, count(false))
            ExecuteInGameThreadWithDelay(100, count())
            if problem then error(problem) end
        end)
    end
end
local function result_of(what)
    for _, one in ipairs(registered) do
        if one.what == what then return inside(one.state, one.run) end
    end
    error("not registered: " .. what)
end
local function functions_are_back()
    for index, real in ipairs({ RegisterHook, RegisterConsoleCommandHandler, LoopInGameThreadWithDelay, ExecuteInGameThreadWithDelay }) do
        same(real, STAND_INS[index])
    end
end

begin(zombies())
open_menu()
shared["bdsm:commands"], shared["bdsm:pages"], shared["bdsm:followers"] = "other\tbdsm other\n", "", "other\n"
mains[ZOMBIES] = half_a_mod("broken")
press(TITLE)
advance(1000)
same(start_variable(ZOMBIES), "failed")
same(message, TITLE .. " could not be started now. Restart required.")
same(shared["bdsm:commands"], "other\tbdsm other\n")
same(shared["bdsm:pages"], "")
same(shared["bdsm:followers"], "other\n")
same(result_of("hook /Script/Engine.Half:Hook"), nil)
same(result_of("console half"), false) -- UE4SS wants true or false
same(result_of("loop 123"), true)      -- ends the loop
run_loops(ZOMBIES)
same(calls, 0)
functions_are_back()
has(table.concat(log), "broken")
not_again("It failed to start. Details are in data/ue4ss/UE4SS.log", "ERROR")

-- The same without a mistake: callbacks get through, with their results.
begin(zombies())
open_menu()
mains[ZOMBIES] = half_a_mod()
press(TITLE)
advance(1000)
same(box(TITLE), "ticked green")
same(calls, 1) -- the delayed one
same(result_of("hook /Script/Engine.Half:Hook"), 5)
same(result_of("console half"), true)
same(result_of("loop 123"), false)
same(calls, 4)
functions_are_back()

same(table.concat(misuse, "\n"), "")
io.write("live start: ok\n")

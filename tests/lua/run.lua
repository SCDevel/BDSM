-- Tests the parts of the in-game mod that don't need the game.
-- Run from the repository root: lua tests/lua/run.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?/?.lua;mods/zombies/Scripts/?.lua;" .. package.path
local address, maps = require("address"), require("maps")

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

same(address.parse("192.168.1.20"), "192.168.1.20:7777")
same(address.parse("10.0.0.1:9000"), "10.0.0.1:9000")
for _, bad in ipairs({ "", "example.com", "1.2.3", "1.2.3.256", "1.2.3.4:0", "1.2.3.4:65536",
    "1.2.3.4?listen", "1.2.3.4:7777?x=1", " 1.2.3.4", "/Game/Map" }) do
    local value, problem = address.parse(bad)
    same(value, nil)
    same(type(problem), "string")
end

same(maps.find("tdm", "airsoft"), "/Game/GM_Maps/TeamDeathmatch/TDM_Airsoft")
same(maps.find("ZB", "Trenches"), "/Game/GM_Maps/Zombie/ZB_Main_Trenches_Level_Design")
same(maps.find("bb", "cqb"), nil)
same(maps.find("nope", "airsoft"), nil)
same(maps.find("tdm", "nope"), nil)
same(#maps.list(), 13)

-- The zombies mod: whole magazines, and no round gets lost when packing.
local rounds = require("rounds")
local counts = { starting_magazines = 6.0, min_magazines = 4.0, max_magazines = 33.0 }
same(rounds.magazines(counts, true), 6)
for _ = 1, 1000 do
    local count = rounds.magazines(counts, false)
    assert(count >= 4 and count <= 33 and math.type(count) == "integer")
end
same(rounds.magazines({ min_magazines = 5.0, max_magazines = 5.0 }, false), 5)
assert(rounds.magazines({ min_magazines = 6.0, max_magazines = 5.0 }, false) >= 5)
same(table.concat(rounds.pack(85, 17), ","), "17,17,17,17,17")
same(table.concat(rounds.pack(40, 17), ","), "17,17,6")
same(#rounds.pack(0, 17), 0)
same(#rounds.pack(10, 0), 0)
same(rounds.spare(6, 17, 1), 85)
same(rounds.spare(6, 17, 1.1), 95) -- 112 in all
same(rounds.spare(1, 17, 1), 0)

local boxes = require("boxes")
local function refills(name)
    local list = {}
    for round = 1, 11 do if boxes.refill(boxes.styles[name], round) then list[#list + 1] = round end end
    return table.concat(list, ",")
end
same(refills("every round"), "2,3,4,5,6,7,8,9,10,11")
same(refills("every 3 rounds"), "4,7,10")
same(refills("every 5 rounds"), "6,11")
same(refills("only once"), "")
same(refills("game default"), "")
local red = {}
for round = 1, 14 do if boxes.red_refill(5, 3, round) then red[#red + 1] = round end end
same(table.concat(red, ","), "5,8,11,14")
same(boxes.red_refill(1, 1, 1), true)

-- Only kinds that are switched on are chosen, and mod.toml has a switch for each.
local kinds = require("kinds")
local switches = {}
for id in io.open("mods/zombies/mod.toml"):read("a"):gmatch("%[options%.ammo_(%w+)%]") do switches[id] = true end
for place, kind in ipairs(kinds.list) do
    assert(switches[kind.id], kind.id)
    same(kinds.choose({ ["ammo_" .. kind.id] = true }), place)
    switches[kind.id] = nil
end
same(next(switches), nil)
same(kinds.choose({}), nil)

-- The host's settings survive the way to other players; anything odd is dropped.
local sync = require("sync")
local settings = { limit_ammo = false, red_ammo = 1.1, box_refill = "every round + timer" }
local arrived = sync.unpack(sync.pack(settings), { limit_ammo = true, red_ammo = 1.0, box_refill = "" })
for key, value in pairs(settings) do same(arrived[key], value) end
same(next(sync.unpack("a=1\nlimit_ammo=1\nred_ammo=nan\nred_ammo=-1\nred_ammo=inf\nred_ammo=x\nred_ammo=1e9",
    { limit_ammo = true, red_ammo = 1.0 })), nil)

-- Every choice in mod.toml has a style or mode, and the other way round.
local loot = require("loot")
for word, styles in pairs({ ["every round"] = boxes.styles, ["fill the magazine"] = loot.modes }) do
    local known = 0
    for line in io.lines("mods/zombies/mod.toml") do
        if line:find("^choices") and line:find(word, 1, true) then
            for name in line:gmatch('"([^"]+)"') do
                known = known + 1
                assert(styles[name], name)
            end
        end
    end
    for _ in pairs(styles) do known = known - 1 end
    same(known, 0)
end

-- Ammo from zombies never overfills the gun.
for name, mode in pairs(loot.modes) do
    for _ = 1, 2000 do
        local loaded = math.random(0, 17)
        local fits, spare = mode(loaded, 17)
        assert(math.type(fits) == "integer" and math.type(spare) == "integer", name)
        assert(fits >= 0 and loaded + fits <= 17 and spare >= 0 and fits + spare <= 17, name)
        if name == "up to a full magazine" then assert(spare == 0 and (fits > 0) == (loaded < 17)) end
    end
end

-- Stand-ins for UE4SS: timers run when the test says so.
local shared, timers, saved = {}, {}, {}
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
Key = { F7 = 1, F8 = 2, F10 = 3, G = 4, XBUTTON_ONE = 5, LEFT_MOUSE_BUTTON = 6, ESCAPE = 7 }
ModifierKey = { SHIFT = 16, CONTROL = 17, ALT = 18 }
-- Like UE4SS, this only finds a key when exactly the registered keys are held.
local binds, held_binds = {}, {}
function RegisterKeyBind(code, held, run)
    if not run then
        if binds[code] then error("bound twice") end
        binds[code] = held
    else
        held_binds[code .. "|" .. table.concat(held, "+")] = run
    end
end
function ExecuteInGameThread(run) run() end
local limits = {}
function ExecuteInGameThreadWithDelay(_, run) limits[#limits + 1] = run end
function LoopInGameThreadWithDelay(_, run) timers[#timers + 1] = run end
local BDSM, launcher, mods = require("BDSM"), require("launcher"), require("mods")

same(launcher.encode({ action = "x", id = 'a"b\\\n', on = true, value = 1.5 }),
    'action = "x"\nid = "a\\u0022b\\u005C\\u000A"\non = true\nvalue = 1.5\n')

local size = { key = "size", type = "number", value = 1.0, min = 0.0, max = 2.0, step = 0.1 }
local colour = { key = "colour", type = "choice", value = "red", choices = { "red", "green", "blue" } }
local hud = { id = "hud", status = "new", options = { size, colour } }
BDSM.session = function()
    return { mods = { { id = "hud", options = { { key = "size", value = 1.0 }, { key = "colour", value = "red" } } } } }
end
launcher.send = function(request, done)
    saved[#saved + 1] = request
    done(true, "saved")
end

local changes = {}
local options = BDSM.options("hud", function(key, value) changes[#changes + 1] = key .. "=" .. tostring(value) end)
same(options.size, 1.0)
timers[1]()
same(#changes, 0)
mods.set(hud, size, 1.5, function(ok) same(ok, true) end)
timers[1]()
timers[1]()
same(options.size, 1.5)
same(table.concat(changes, ","), "size=1.5")
same(saved[1].value, 1.5)
same(pcall(BDSM.options, "nope"), false)

mods.enable(hud, true, function() end)
same(hud.status, "on")

-- A mod's console command: BDSM's console hands it over, the mod runs it once.
local calls = {}
local function greet(...) calls[#calls + 1] = table.concat({ ... }, "+") end
same(#BDSM.commands(), 0)
same(BDSM.call("greet", {}), false)
BDSM.command("greet", "bdsm greet <name>\tsay\nhello", greet)
BDSM.command("greet", "again, after the mod was reloaded", greet)
table.remove(timers) -- the reloaded mod's; only one runs
same(#BDSM.commands(), 1)
same(BDSM.commands()[1].usage, "bdsm greet <name> say hello")
same(BDSM.call("greet", { "a", "b" }), true)
timers[#timers]()
timers[#timers]()
same(BDSM.call("greet", {}), true)
timers[#timers]()
same(table.concat(calls, ","), "a+b,")
same(BDSM.call("gree", {}), false)
table.remove(timers)

size.value = 0.3
same(mods.step(size, 1), 0.4)
size.value = 1.1
same(tostring(mods.step(size, 1)), "1.2")
size.value = 2.0
same(mods.step(size, 1), 2.0)
size.value = 0.05
same(mods.step(size, -1), 0.0)
same(mods.step(colour, -1), "blue")
colour.value = "blue"
same(mods.step(colour, 1), "red")
same(mods.step({ type = "toggle", value = false }, 1), true)

-- Every page can be drawn, and its buttons do what they say.
local pages = require("pages")
local session = {
    version = "9.4.0", game = "0.9.4", build = "1", menu_key = "F7", console_key = "F10", host_port = 1024, running_port = 7777,
    updates = "off",
    local_address = "10.0.0.2", allowed_hosts = { "example.com" }, mods = {}, broken = {},
}
local function page(title, state)
    for _, item in ipairs(pages.list) do
        if item.title == title then return item.rows(session, state or {}) end
    end
end
local function row(rows, label)
    for _, item in ipairs(rows) do
        if (item.label or ""):find(label, 1, true) then return item end
    end
    error("no row " .. label)
end
pages.actions.steam_available = function() return false end
for _, item in ipairs(pages.list) do
    for _, line in ipairs(item.rows(session, {})) do
        same(type(line.text or line.label or line.heading), "string")
    end
end
hud.name, hud.version, hud.status, size.name, colour.name = "HUD", "1", "new", "Size", "Colour"
session.mods, session.broken = { hud }, { { folder = "x", problem = "bad" } }
local function box(rows, label)
    local item = row(rows, label)
    return tostring(item.value) .. (item.ticked and " ticked" or " empty") .. (item.active and " green" or " grey")
end
local function press_hud() row(page("MODS"), "HUD").press(function() end) end
hud.running = false
same(box(page("MODS"), "HUD"), "NEW empty grey")
press_hud()
same(box(page("MODS"), "HUD"), "nil ticked grey")
-- After a restart it runs, and stays green when it is turned off.
hud.running = true
same(box(page("MODS"), "HUD"), "nil ticked green")
press_hud()
same(box(page("MODS"), "HUD"), "nil empty green")
press_hud()
local radar = { key = "radar", name = "Radar", type = "toggle", value = false }
hud.options[3] = radar
same(box(page("MODS", { unfolded = { hud = true } }), "Radar"), "nil empty grey")
row(page("MODS", { unfolded = { hud = true } }), "Radar").press(function() end)
same(box(page("MODS", { unfolded = { hud = true } }), "Radar"), "nil ticked green")
size.value = 1.0
local folded = {}
same(pcall(row, page("MODS", folded), "Size"), false)
row(page("MODS", folded), "HUD").unfold(function() end)
row(page("MODS", folded), "Size").more(function() end)
same(row(page("MODS", folded), "Size").value, "1.1")
row(page("MODS", folded), "HUD").unfold(function() end)
same(pcall(row, page("MODS", folded), "Size"), false)

-- Sections come after the settings without one, and start closed.
size.section, radar.section = "Looks", "Looks"
local function shown(state)
    local list = {}
    for _, item in ipairs(page("MODS", state)) do
        if item.child and not item.dim then list[#list + 1] = item.section or item.label end
    end
    return table.concat(list, ",")
end
local sectioned = { unfolded = { hud = true } }
same(shown(sectioned), "Colour,Looks")
local function press_section()
    for _, item in ipairs(page("MODS", sectioned)) do if item.section then return item.press(function() end) end end
end
press_section()
same(shown(sectioned), "Colour,Looks,Size,Radar")
same(row(page("MODS", sectioned), "Radar").nested, true)
same(row(page("MODS", sectioned), "Colour").nested, nil)
press_section()
same(shown(sectioned), "Colour,Looks")
size.section, radar.section = nil, nil

row(page("HOSTING"), "UDP").less(function() end)
same(session.host_port, 1024)
row(page("HOSTING"), "UDP").more(function() end)
same(session.host_port, 1025)
same(saved[#saved].action, "set-host-port")

row(page("ABOUT"), "Updates").more(function() end)
same(session.updates, "stable")
same(saved[#saved].action .. saved[#saved].channel, "set-updatesstable")
row(page("ABOUT"), "Updates").more(function() end)
same(session.updates, "beta")
row(page("ABOUT"), "Updates").more(function() end)
same(row(page("ABOUT"), "Updates").value, "OFF")

row(page("ABOUT"), "logs").press(function() end)
same(saved[#saved].action, "collect-logs")
for index, folder in ipairs({ "game", "bdsm" }) do
    for _, item in ipairs(page("ABOUT")) do
        if item.button == "OPEN" and item.label == (index == 1 and "Bodycam" or "BDSM") then item.press(function() end) end
    end
    same(saved[#saved].folder, folder)
end

-- Any key or mouse button can be chosen.
local keys = require("keys")
local now = 0
os.clock = function() return now end
keys.start()
local opened, console = 0, nil
local function open() opened = opened + 1 end
pages.actions.use_menu_key = function(name, old) return keys.assign(old or session.menu_key, name, open) end
pages.actions.use_console_key = function(name)
    console = keys.engine_name(name)
    return console ~= nil
end
same(keys.assign("F7", "F7", open), true)
same(keys.assign("F7", "NOPE", open), false)
binds[Key.F7]()
same(opened, 1)
local choosing, message = {}, nil
local function choose(label, name)
    row(page("CONTROLS", choosing), label).press(function(text) message = text end)
    same(row(page("CONTROLS", choosing), label).value, "PRESS A KEY...")
    same(keys.is_choosing(), true)
    now = now + 1
    binds[Key[name]]()
end
choose("menu", "XBUTTON_ONE")
same(session.menu_key, "XBUTTON_ONE")
same(row(page("CONTROLS", choosing), "menu").value, "MOUSE 4")
same(opened, 1)
binds[Key.F7]()
same(opened, 1)
binds[Key.XBUTTON_ONE]()
same(opened, 2)
same(keys.is_choosing(), false)
choose("menu", "ESCAPE")
same(session.menu_key, "XBUTTON_ONE")
choose("menu", "F10")
same(message, "F10 is already used.")
choose("menu", "LEFT_MOUSE_BUTTON")
limits[#limits]()
same(message, "The left mouse button is needed for the menu.")
same(session.menu_key, "XBUTTON_ONE")
choose("console", "G")
same(session.console_key .. console, "GG")

-- Together with Ctrl, Shift or Alt. Those alone count only when no other key follows.
local SHIFT = BDSM.MODIFIERS.LEFT_SHIFT
local function choose_held(label, code)
    row(page("CONTROLS", choosing), label).press(function(text) message = text end)
    held_binds[SHIFT .. "|16"]()
    same(choosing.waiting_for_key ~= nil, true)
    if code then held_binds[code .. "|16"]() end
    limits[#limits]()
end
choose_held("menu", Key.F8)
same(session.menu_key, "SHIFT+F8")
same(row(page("CONTROLS", choosing), "menu").value, "SHIFT + F8")
opened = 0
binds[Key.F8]()
same(opened, 0)
held_binds[Key.F8 .. "|16"]()
same(opened, 1)
choose_held("console", Key.F8)
same(session.console_key, "G")
choose_held("menu")
same(session.menu_key, "LEFT_SHIFT")
held_binds[SHIFT .. "|16"]()
same(opened, 2)
choose("menu", "XBUTTON_ONE")
-- A plain key also counts while Shift is held.
held_binds[Key.XBUTTON_ONE .. "|16"]()
same(opened, 3)

-- When saving fails, the old key stays in use.
local send = launcher.send
launcher.send = function(_, done) done(false, "no answer") end
choose("menu", "F8")
launcher.send = send
same(message .. session.menu_key, "no answerXBUTTON_ONE")
opened = 0
binds[Key.F8]()
same(opened, 0)
binds[Key.XBUTTON_ONE]()
same(opened, 1)

-- The console keeps the game's own keys.
local console_keys = {}
for index, name in ipairs({ "Tilde", "F10" }) do
    console_keys[index] = { KeyName = { ToString = function() return name end } }
end
function FName(name) return { ToString = function() return name end } end
function StaticFindObject() return { IsValid = function() return true end, ConsoleKeys = console_keys } end
local function console_list() return console_keys[1].KeyName:ToString() .. " " .. console_keys[2].KeyName:ToString() end
same(keys.set_console_key("Tilde"), true)
same(console_list(), "Tilde Tilde")
keys.set_console_key("F9")
same(console_list() .. #console_keys, "Tilde F92")

-- The button that cancels wins over choosing the left mouse button.
choose("menu", "LEFT_MOUSE_BUTTON")
row(page("CONTROLS", choosing), "menu").press()
same(message, "")
limits[#limits]()
same(session.menu_key, "XBUTTON_ONE")
-- With Shift held, the click is meant as a key. The click on SET never counts.
row(page("CONTROLS", choosing), "menu").press(function(text) message = text end)
local waiting = #limits
binds[Key.LEFT_MOUSE_BUTTON]()
same(#limits, waiting)
now = now + 1
held_binds[Key.LEFT_MOUSE_BUTTON .. "|16"]()
row(page("CONTROLS", choosing), "menu").press()
limits[#limits]()
same(session.menu_key, "SHIFT+LEFT_MOUSE_BUTTON")
row(page("CONTROLS", choosing), "menu").press(function() end)
limits[#limits]()
same(choosing.waiting_for_key, nil)
same(keys.engine_name("NUM_ONE") .. keys.engine_name("OEM_THREE"), "NumPadOneTilde")
same(keys.engine_name("BROWSER_BACK"), nil)

-- A mod's key follows the menu.
binds = {}
local waved = 0
session.mods = {}
BDSM.session = function()
    return { mods = { { id = "wave", options = { { key = "key", type = "key", value = "G" } } } } }
end
BDSM.on_key("wave", "key", function() waved = waved + 1 end)
binds[Key.G]() -- too early
same(waved, 0)
limits[#limits]()
binds[Key.G]()
shared[BDSM.variable("wave", "key")] = "F8"
timers[#timers]()
limits[#limits]()
binds[Key.G]()
binds[Key.F8]()
same(waved, 2)
shared[BDSM.variable("wave", "key")] = "CONTROL+G"
timers[#timers]()
limits[#limits]()
binds[Key.G]()
same(waved, 2)
held_binds[Key.G .. "|17"]()
same(waved, 3)

-- Hosting and joining from the menu.
local went
pages.actions.host = function(map, with_steam) went = map .. (with_steam and " steam" or "") end
pages.actions.join = function(target) went = target end
local play = { in_lobby = true, mode = "wm", map = "Asylum" }
local function play_row(label, place)
    return row(pages.list[1].rows(session, play, place or "screen"), label)
end
same(play_row("Map").value, "Airsoft")
play_row("Mode").more(function() end)
same(play_row("Mode").value .. play_row("Map").value, "ZombieAsylum")
play_row("Anyone").press(function() end)
same(went, "/Game/GM_Maps/Zombie/ZB_Asylum")
play_row("Connection").more(function() end)
same(play_row("Connection").value, "STEAM")
play_row("Steam friends").press(function() end)
same(went, "/Game/GM_Maps/Zombie/ZB_Asylum steam")
play.join_address = " 10.0.0.1 "
play_row("Address").press(function() end)
same(went, "10.0.0.1:7777")
play.join_address = "nope"
play_row("Address").press(function(text) message = text end)
same(message:find("not an address", 1, true) ~= nil, true)
same(pcall(play_row, "Address", "tablet"), false)
same(play_row("Join by address", "tablet").button, "TYPE ADDRESS")
same(pcall(play_row, "main lobby"), false)
pages.actions.party = function(with_steam) went = "party" .. (with_steam and " steam" or "") end
session.with_steam = true
play_row("Meet in this lobby").press(function() end)
same(went, "party steam")
play.party = true
same(play_row("Others can join you").button, "CLOSE")
same(play_row("Everyone in the party").button, "START")
for _, one in ipairs(pages.list[1].rows(session, play, "screen")) do same(one.label ~= "Connection", true) end
play.party = nil
play.in_lobby = false
same(play_row("main lobby").button, "LEAVE")

-- What a host tells others, and who can join.
local presence = require("presence")
local function player(change)
    local result = { protocol = 1, build = "276", running_port = 7778, mods = {
        { id = "b", name = "Bees", version = "1.0", hash = "b2222222222", required = true, running = true, status = "on" },
        { id = "a", name = "Ants", version = "2.1", hash = "a1111111111", required = true, running = true, status = "on" },
        { id = "c", name = "Cats", version = "1.0", hash = "c3", required = false, running = true, status = "on" },
    } }
    if change then change(result) end
    return result
end
local published = presence.encode(player(), "/Game/GM_Maps/TeamDeathmatch/TDM_Airsoft")
same(#published < 256, true)
local described = presence.decode(published)
same(described.port, 7778)
same(described.map, "TDM_Airsoft")
same(presence.problem(player(), described), nil)
local function problem_with(change) return presence.problem(player(change), described) or "" end
same(problem_with(function(p) p.mods[1], p.mods[2] = p.mods[2], p.mods[1] end), "")
same(problem_with(function(p) p.mods[3].running = false end), "")
same(problem_with(function(p) p.running_port = 1 end), "")
same(problem_with(function(p) p.mods[1].hash = "x" end):find("mods", 1, true) ~= nil, true)
same(problem_with(function(p) p.mods[2].running = false end):find("mods", 1, true) ~= nil, true)
same(problem_with(function(p) p.build = "277" end):find("Bodycam", 1, true) ~= nil, true)
same(problem_with(function(p) p.protocol = 2 end):find("BDSM", 1, true) ~= nil, true)
same(presence.decode(""), nil)
same(presence.decode("hello"), nil)
for _, bad in ipairs({ "1;x", "1;0;276;0;Map", "1;65536;276;0;Map", "1;7777;276;0;Map?listen", "2;later;format" }) do
    same(type(presence.problem(player(), presence.decode(bad))), "string")
end

-- The host's list of mods tells what to do about each difference.
local listed = presence.encode_mods(player())
same(listed, "b=1.0=b2222222,a=2.1=a1111111")
local wanted = presence.decode_mods(listed)
same(wanted.a.version, "2.1")
for _, bad in ipairs({ "", "a", "a=1", "a=1=xyz", "a=1.0=ab;b", "a=1.0=ab,b", ("x"):rep(65) .. "=1=ab" }) do
    same(presence.decode_mods(bad), nil)
end
local function advice(change) return presence.problem(player(change), described, wanted) or "" end
local function says(change, part)
    local text = advice(change)
    if not text:find(part, 1, true) then error(("'%s' doesn't say '%s'"):format(text, part), 2) end
end
same(advice(), "")
says(function(p) p.mods[2].running, p.mods[2].status = false, "new" end, "Ants: turn it on under MODS.")
says(function(p) p.mods[2].running = false end, "Ants: it is on, but only runs after a restart.")
says(function(p) p.mods[2].version, p.mods[2].hash = "2.0", "ff" end, "Ants: the host has version 2.1, you have 2.0.")
says(function(p) p.mods[2].hash = "ff" end, "Ants: your files are not the same")
says(function(p) table.remove(p.mods, 2) end, "a: you don't have this mod. The host uses version 2.1.")
local extra = { id = "d", name = "Dogs", version = "1", hash = "d4", required = true, running = true, status = "on" }
says(function(p) p.mods[4] = extra end, "Dogs: the host doesn't use it. Turn it off under MODS.")
same(advice(function(p) p.mods[4] = extra end):find("Bees", 1, true), nil)
-- An older BDSM sends no list, but a host without mods can still be told.
same(problem_with(function(p) p.mods[2].running = false end):find("Ants", 1, true), nil)
local without = presence.decode(presence.encode(player(function(p) p.mods = {} end), "/Game/Map"))
same(presence.problem(player(), without):find("Ants: the host doesn't use it", 1, true) ~= nil, true)
same(presence.encode_mods(player(function(p)
    for index = 1, 30 do p.mods[index] = { id = "mod" .. index, version = "1.0", hash = "12345678", required = true, running = true } end
end)), "")

-- Who joins and leaves.
local players = require("players")
local function changes(game, ...)
    local list = {}
    for index, name in ipairs({ ... }) do list[index] = { id = index, name = name } end
    local texts = {}
    for index, change in ipairs(players.changes(game, list)) do
        texts[index] = change.text
        same(change.logged:find("^A player ") ~= nil, true)
    end
    return table.concat(texts, "|")
end
same(changes(1, "Me"), "")
same(changes(1, "Me", "Early"), "") -- was there first, but was listed later
for _ = 1, 5 do same(changes(1, "Me", "Early"), "") end
same(changes(1, "Me", "Early", "Ann"), "Ann joined the game.")
same(changes(1, "Me", "Early", "Ann"), "")
same(changes(1, "Me", "Early"), "Ann left the game.")
for _ = 1, 4 do same(changes(1, "Me", "Early", "PC-0123456789ABCDEF0123456789ABCDEF"), "") end
same(changes(1, "Me", "Early", ""), "A player joined the game.")
same(changes(2, "Me"), "") -- another map: nobody left
players.forget()
same(changes(2, "Me", "Ann"), "")

-- The friends page.
local called = {}
pages.actions.steam_available = function() return true end
pages.actions.friends = function()
    return { { id = "1", name = "Ann", game = described }, { id = "2", name = "Bo" } }
end
pages.actions.join_friend = function(id) called[#called + 1] = "join " .. id end
pages.actions.invite = function(id)
    called[#called + 1] = "invite " .. id
    return true
end
local social = {}
same(row(page("FRIENDS", social), "Ann").button, "JOIN")
same(row(page("FRIENDS", social), "Bo").button, nil)
row(page("FRIENDS", social), "Ann").press(function() end)
social.published = published
row(page("FRIENDS", social), "Bo").press(function(text) message = text end)
same(message, "Invited Bo.")
same(table.concat(called, ","), "join 1,invite 2")
pages.actions.friends = function() error("no answer") end
row(page("FRIENDS", social), "Friends online").press(function() end)
same(page("FRIENDS", social)[1].text:find("did not send", 1, true) ~= nil, true)

-- Steam IDs only exist inside hooks, like in UE4SS.
local steam_hooks = {}
function RegisterHook(path, pre, post) steam_hooks[path:match(":(.+)$")] = post or pre end
local function ref(value) return { get = function() return value end } end
local function text(value) return { ToString = function() return value end } end
local people = {
    { id = "71", name = "zed", state = 1, rich = "", mods = "" },
    { id = "72", name = "off", state = 0, rich = "", mods = "" },
    { id = "73", name = "Yan", state = 1, rich = published, mods = listed },
}
local sent, invites = {}, {}
local steam_friends = {
    IsValid = function() return true end,
    GetAddress = function() return 9 end,
    GetFriendCount = function() return #people end,
    GetFriendByIndex = function(_, index) steam_hooks.GetFriendByIndex(nil, ref(people[index + 1])) end,
    GetFriendPersonaState = function(_, id) return id.state end,
    GetFriendPersonaName = function(_, id) return text(id.name) end,
    GetFriendRichPresence = function(_, id, key) return text(key == "bdsm" and id.rich or id.mods) end,
    RequestFriendRichPresence = function() end,
    InviteUserToGame = function(_, id, connect)
        sent[#sent + 1] = id.id .. connect
        return true
    end,
    SetRichPresence = function(_, key, value)
        sent[#sent + 1] = key .. "=" .. value
        return true
    end,
    GameRichPresenceJoinRequested = { Add = function(_, _, name) invites[#invites + 1] = name:ToString() end },
}
local steam_helpers = {
    MakeSteamID = function(_, id)
        for _, person in ipairs(people) do
            if person.id == id then steam_hooks.MakeSteamID(nil, ref(person)) end
        end
    end,
    BreakSteamID = function(_, id) return text(id.id) end,
}
function StaticFindObject(path)
    if path:find("SteamUtilities", 1, true) then return steam_helpers end
    return {
        GetSteamFriends = function() return steam_friends end,
        GetSteamUser = function() return { IsValid = function() return true end } end,
    }
end
local steam = require("steam")
local invited
steam.start(function(id) invited = id end)
steam.listen()
steam.listen()
same(table.concat(invites, ","), "EndAuthSession")
steam_hooks.EndAuthSession(nil, ref(people[1]))
same(invited, "71")
local found = steam.friends()
same(#found, 2)
same(found[1].name .. found[1].game.port .. found[2].name, "Yan7778zed")
same(steam.game_of("73").game.map, "TDM_Airsoft")
same(steam.game_of("73").mods.b.version, "1.0")
same(steam.game_of("71").game, nil)
same(steam.game_of("71").mods, nil)
same(pcall(steam.game_of, "99"), false)
same(steam.invite("71"), true)
steam.publish("", "")
same(table.concat(sent, ","), "71-bdsm,bdsm_mods=,bdsm=")

-- The music player hears about the end of a song one frame later.
local world_name = "World /Game/Map/Lobby/Lobby.Lobby"
package.loaded.UEHelpers = { GetWorld = function()
    return { IsValid = function() return true end, GetFullName = function() return world_name end }
end }
local next_songs = 0
local player_actor = {
    IsValid = function(self) return not self.gone end,
    IsA = function() return true end,
    GetAddress = function() return 5 end,
    GetClass = function() return { GetFName = function() return text("BP_MusicPlayer_C") end } end,
    PlayNext = function() next_songs = next_songs + 1 end,
}
local function component()
    local bindings = { { Object = player_actor, FunctionName = text("PlayNext") } }
    local delegate = {
        GetBindings = function() return bindings end,
        Remove = function(_, _, name)
            same(name:ToString(), bindings[1].FunctionName:ToString())
            table.remove(bindings, 1)
        end,
        Add = function(_, object, name) bindings[#bindings + 1] = { Object = object, FunctionName = name } end,
    }
    return { IsValid = function() return true end, OnAudioFinished = delegate, bindings = bindings }
end
local songs = { component(), component() }
function FindAllOf() return songs end
local music = require("music")
world_name = "World /Game/GM_Maps/TeamDeathmatch/TDM_Airsoft.TDM_Airsoft"
music.update()
same(songs[1].bindings[1].FunctionName:ToString(), "PlayNext")
world_name = "World /Game/Map/Lobby/Lobby.Lobby"
music.update()
music.update()
for _, song in ipairs(songs) do
    same(#song.bindings, 1)
    same(song.bindings[1].FunctionName:ToString(), "OnRep_Instigator")
end
steam_hooks.OnRep_Instigator(ref(player_actor))
same(next_songs, 0)
limits[#limits]()
same(next_songs, 1)
steam_hooks.OnRep_Instigator(ref(player_actor))
player_actor.gone = true
limits[#limits]()
same(next_songs, 1)

local state = {}
row(page("HOSTING", state), "check").press(function() end)
same(state.checking, false)
same(state.result, "saved")

print("lua tests ok")

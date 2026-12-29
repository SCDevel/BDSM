-- Tests the parts of the in-game mod that don't need the game.
-- Run from the repository root: lua tests/lua/run.lua
package.path = "lua/BDSM/Scripts/?.lua;mods/online_play/Scripts/?.lua;lua/shared/?.lua;lua/shared/?/?.lua;"
    .. "mods/bug_fixes/Scripts/?.lua;mods/zombies_extended/Scripts/?.lua;" .. package.path
-- The game: nothing is there.
local nothing = { IsValid = function() return false end }
package.loaded.UEHelpers = { GetWorld = function() return nothing end, GetPlayerController = function() return nothing end }
ModRef = { GetSharedVariable = function() end } -- nothing is shared yet
local address, maps = require("address"), require("BDSM.maps")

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
for id in io.open("mods/zombies_extended/mod.toml"):read("a"):gmatch("%[options%.ammo_(%w+)%]") do switches[id] = true end
for place, kind in ipairs(kinds.list) do
    assert(switches[kind.id], kind.id)
    same(kinds.choose({ ["ammo_" .. kind.id] = true }), place)
    switches[kind.id] = nil
end
same(next(switches), nil)
same(kinds.choose({}), nil)

-- Every choice in mod.toml has a style or mode, and the other way round.
local loot = require("loot")
for word, styles in pairs({ ["every round"] = boxes.styles, ["fill the magazine"] = loot.modes }) do
    local known = 0
    for list in io.open("mods/zombies_extended/mod.toml"):read("a"):gmatch("\nchoices = (%b[])") do
        if list:find(word, 1, true) then
            for name in list:gmatch('"([^"]+)"') do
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
local BDSM, launcher, mods = require("BDSM"), require("BDSM.launcher"), require("mods")
local core, menu_side, host_options = require("BDSM.core"), require("menu_side"), require("BDSM.options")

same(launcher.encode({ list = { "b", "a" } }), 'list = ["b", "a"]\n')
same(launcher.encode({ action = "x", id = 'a"b\\\n', on = true, value = 1.5 }),
    'action = "x"\nid = "a\\u0022b\\u005C\\u000A"\non = true\nvalue = 1.5\n')

local size = { key = "size", type = "number", value = 1.0, min = 0.0, max = 2.0, step = 0.1 }
local colour = { key = "colour", type = "choice", value = "red", choices = { "red", "green", "blue" } }
local hud = { id = "hud", status = "new", options = { size, colour } }
core.session = function()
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

mods.enable({ mods = { hud } }, hud, true, function() end)
same(hud.status, "on")

-- As a guest, the host's values count, except for personal options and keys. They come
-- from another computer, so anything odd is dropped.
do
    local found = core.session
    core.session = function()
        return { mods = { { id = "rules", options = {
            { key = "speed", type = "number", value = 1.0, min = 0.0, max = 2.0 },
            { key = "loud", type = "toggle", value = false },
            { key = "tone", type = "choice", value = "low", choices = { "low", "every round + timer" } },
            { key = "mine", type = "toggle", value = false, personal = true },
            { key = "wave", type = "key", value = "G" },
        } } } }
    end
    local seen = {}
    local rules, arrived = BDSM.host_options("rules", function(key, value) seen[#seen + 1] = key .. "=" .. tostring(value) end)
    local step = table.remove(timers)
    same(host_options.follows_host("rules"), true)
    same(host_options.follows_host("rule"), false)
    step()
    same(arrived(), false)
    same(rules.speed, 1.0)
    host_options.tell_host_values("rules", "speed=2.0\nloud=true\ntone=every round + timer\nmine=true\nwave=F\n")
    step()
    same(arrived(), true)
    same(table.concat(seen, ","), "speed=2.0,loud=true,tone=every round + timer")
    same(rules.mine, false)
    same(rules.wave, "G")
    host_options.tell_host_values("rules", "speed=3\nspeed=nan\nspeed=x\nspeed=inf\nloud=1\ntone=x\nnope=1\n")
    step()
    same(rules.speed, 1.0)
    same(rules.loud, false)
    same(rules.tone, "low")
    same(rules.nope, nil)
    menu_side.tell_option("rules", "speed", 0.5) -- the own value, changed meanwhile
    host_options.tell_host_values("rules", "speed=2\n")
    step()
    same(rules.speed, 2.0)
    host_options.tell_host_values("rules", "")
    step()
    same(arrived(), false)
    same(rules.speed, 0.5)
    core.session = found
end

-- Presets, and mods that need others.
do
    local lib = { id = "lib", name = "Lib", status = "off", options = {} }
    local base = { id = "base", name = "Base", status = "new", options = {} }
    lib.needs = { "base" }
    local top = { id = "top", name = "Top", status = "off", needs = { "lib" }, options = {
        { key = "a", type = "number", value = 1.0 }, { key = "b", type = "toggle", value = false },
        { key = "k", type = "key", value = "G" } } }
    local all = { mods = { top, lib, base } }
    same(mods.unmet(all, top), "Lib (turned off)")
    local said
    mods.enable(all, top, true, function(_, text) said = text end)
    same(top.status .. lib.status .. base.status, "ononon")
    same(saved[#saved - 2].id .. saved[#saved - 1].id .. saved[#saved].id, "baselibtop")
    same(said, "saved. Required mods also turned on: Base, Lib")
    same(mods.unmet(all, top), nil)
    mods.enable(all, base, false, function(_, text) said = text end)
    same(said, "saved. Dependent mods that won't run: Lib")
    same(mods.unmet(all, top), "Lib (can't run)")
    top.needs = { "gone" }
    mods.enable(all, top, true, function(_, text) said = text end)
    same(said, "saved. Can't run. Requires gone (not installed)")
    -- Two that need each other.
    lib.needs, base.needs, base.status = { "base" }, { "lib" }, "on"
    same(mods.unmet(all, lib), nil)
    lib.needs = { "base", "gone" }
    same(mods.unmet(all, base), "Lib (can't run)")
    lib.needs = { "base" }
    -- Another copy with other needs.
    same(mods.replaced(all, "lib", "Lib 2\tbase more", "2.0", "ff"), "Lib 2")
    same(table.concat(lib.needs, ","), "base,more")
    mods.settle(all, "lib", "Ready.", function(_, text) said = text end)
    same(said, "Ready. Can't run. Requires more (not installed).")
    lib.needs = { "base" }

    local hard = { name = "Hard", values = { a = 2.0, b = true, k = "F", old = 1 } }
    top.presets = { hard }
    local before = #saved
    mods.use_preset(top, hard, function(_, text) said = text end)
    same(said, "Preset applied: Hard")
    same(#saved, before + 1) -- one request for all
    same(launcher.encode(saved[#saved]), 'action = "set-options"\nid = "top"\nvalues = { "a" = 2.0, "b" = true }\n')
    same(shared["bdsm:top:a"], 2.0)
    same(top.options[3].value, "G")
    hard.values.k, hard.values.old = nil, nil
    same(mods.uses(top, hard), true)
    top.options[1].value = 1.5
    same(mods.uses(top, hard), false)
    mods.save_preset(top, " ", function(_, text) said = text end)
    same(said, "Saved as Preset 1.")
    same(top.presets[2].values.a .. tostring(top.presets[2].values.k), "1.5nil")
    local mine = top.presets[2]
    mods.rename_preset(top, mine, " Hard ", function(ok) same(ok, false) end)
    mods.rename_preset(top, mine, " Soft ", function(_, text) said = text end)
    same(said .. mine.name, "Renamed to Soft.Soft")
    same(saved[#saved].action, "rename-preset")
    mods.delete_preset(top, top.presets[2], function() end)
    same(#top.presets, 1)
end

-- A mod's console command: BDSM's console hands it over, the mod runs it once.
local calls = {}
same(core.pack({ b = { 1, 2.5, "x\n\"y" }, a = true }), core.pack({ a = true, b = { 1, 2.5, "x\n\"y" } }))
same(core.unpack(core.pack({ b = { 1, 2.5, "x\n\"y" } })).b[3], "x\n\"y")
same(core.unpack(""), nil)
same(pcall(core.pack, print), false)
local first_number = core.next_number()
same(core.next_number(), first_number + 1)
local function greet(...) calls[#calls + 1] = table.concat({ ... }, "+") end
same(#menu_side.commands(), 0)
same(menu_side.call("greet", {}), false)
BDSM.command("greet", "bdsm greet <name>\tsay\nhello", greet)
BDSM.command("greet", "again, after the mod was reloaded", greet)
same(#menu_side.commands(), 1)
same(menu_side.commands()[1].usage, "bdsm greet <name> say hello")
same(menu_side.call("greet", { "a", "b" }), true)
timers[#timers]()
timers[#timers]()
same(menu_side.call("greet", {}), true)
timers[#timers]()
same(table.concat(calls, ","), "a+b,")
same(menu_side.call("gree", {}), false)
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
local function page(title, state, place)
    for _, item in ipairs(pages.list(session)) do
        if item.title == title then return item.rows(session, state or {}, place) end
    end
end
local function row(rows, label)
    for _, item in ipairs(rows) do
        if (item.label or ""):find(label, 1, true) then return item end
    end
    error("no row " .. label)
end
pages.actions.is_guest = function() return false end
for _, item in ipairs(pages.list(session)) do
    for _, line in ipairs(item.rows(session, {})) do
        same(type(line.text or line.label or line.heading), "string")
    end
end
hud.name, hud.version, hud.status, size.name, colour.name = "HUD", "1", "new", "Size", "Colour"
session.backups = { { id = "hud", number = 2, name = "HUD", version = "0.9", hash = "x" } }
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
same(shown(sectioned), "Presets,Colour,Looks")
local function press_section()
    for _, item in ipairs(page("MODS", sectioned)) do if item.section == "Looks" then return item.press(function() end) end end
end
press_section()
same(shown(sectioned), "Presets,Colour,Looks,Size,Radar")
same(row(page("MODS", sectioned), "Radar").nested, true)
same(row(page("MODS", sectioned), "Colour").nested, nil)
press_section()
same(shown(sectioned), "Presets,Colour,Looks")
size.section, radar.section = nil, nil

-- Presets have all their buttons on one line; deleting takes a second press.
do
    local own = { name = "Mine", file = "hud.mine.toml", values = {} }
    hud.presets = { { name = "Given", values = {} }, own }
    local look = { unfolded = { hud = true, ["hud/ presets"] = true } }
    local function press(label, text)
        for _, button in ipairs(row(page("MODS", look, "screen"), label).buttons) do
            if button.text == text then return button.press(function() end) end
        end
        error("no button " .. text)
    end
    same(row(page("MODS", look, "screen"), "Given").buttons, nil)
    press("Mine", "RENAME")
    same(look.new_name, "Mine")
    look.new_name = "Other"
    press("Rename Mine", "SAVE")
    same(own.name, "Other")
    press("Other", "RENAME")
    press("Rename Other", "CANCEL")
    press("Other", "DELETE")
    same(#hud.presets, 2)
    press("Other", "CONFIRM DELETE")
    same(#hud.presets, 1)
    -- A mod without presets only shows its settings, even if the section was open.
    hud.presets_enabled = false
    same(shown(look), "Size,Colour,Radar")
    for _, item in ipairs(page("MODS", look)) do same((item.text or ""):find("Presets", 1, true), nil) end
    hud.presets_enabled = true
    same(shown(look):find("Presets,Given,Save the current settings,", 1, true), 1)
    hud.presets, hud.presets_enabled = nil, nil
end

-- Searching and filtering, and what is shown about each mod.
do
    local ants = { id = "ants", name = "Ants", version = "1.0", status = "on", running = true, options = {} }
    session.mods = { hud, ants }
    local look = {}
    local function listed()
        local list = {}
        for _, item in ipairs(page("MODS", look, "screen")) do if item.title then list[#list + 1] = item.label end end
        return table.concat(list, ",")
    end
    local function show(filter)
        while look.mod_filter ~= filter do row(page("MODS", look), "Show").more(function() end) end
        return listed()
    end
    same(listed(), "HUD  1,Ants  1.0,x")
    look.mod_search = " ANT"
    same(listed(), "Ants  1.0,x")
    same(row(page("MODS", look, "tablet"), "Search").label, "Search:  ANT")
    row(page("MODS", look, "screen"), "Search").buttons[2].press(function() end)
    same(look.mod_search, nil)
    hud.status = "off"
    same(show("ON"), "Ants  1.0,x")
    same(show("OFF"), "HUD  1,x")
    same(show("NEW"), "x")
    same(show("PROBLEMS"), "x")
    same(show("UPDATES"), "x")
    ants.problem = { text = "main.lua:3: oh no", count = 2 }
    same(show("PROBLEMS"), "Ants  1.0,x")
    same(row(page("MODS", look), "Ants").value, "ERROR")
    ants.problem, ants.assets_ready = nil, false
    same(row(page("MODS", look), "Required files are missing").button, "DOWNLOAD...")
    ants.assets_ready = nil
    session.mods = { hud }
end

-- Modpacks come first, with their mods below them.
do
    local function describe(name, status)
        return { id = name:lower(), name = name, version = "1", status = status, running = status == "on", options = {} }
    end
    local ants, bees, cats = describe("Ants", "on"), describe("Bees", "off"), describe("Cats", "on")
    local kept = session.broken
    session.mods, session.broken = { ants, bees, cats }, {}
    local night = { id = "night", name = "Night", version = "2", needs = { "bees", "cats" }, status = "on", website = "example.com",
        resume = {}, misfits = {}, settings = {} }
    session.packs = { night, { id = "day", name = "Day", version = "1", needs = { "cats", "gone" }, status = "off", resume = {} } }
    local look = {}
    local function listed()
        local list = {}
        for _, item in ipairs(page("MODS", look, "screen")) do
            if item.title then list[#list + 1] = (item.member and "+" or "") .. item.label:match("%a+") end
        end
        return table.concat(list, ",")
    end
    -- Cats is in both packs, and listed once.
    same(listed(), "Night,+Bees,+Cats,Day,Ants")
    same(box(page("MODS", look), "Night"), "1 OF 2 ON ticked green")
    same(row(page("MODS", look), "Not installed: gone").button, nil)
    row(page("MODS", look), "Night").unfold(function() end)
    same(listed(), "Night,Day,Ants")
    look.mod_search = "bee" -- also in a folded pack
    same(listed(), "Night,+Bees")
    look.mod_search = "night"
    same(listed(), "Night,+Bees,+Cats")
    look.mod_search, look.mod_filter = nil, "OFF"
    same(listed(), "Night,+Bees,Day")
    look.mod_filter = "NEW"
    same(listed(), "")
    look = {}
    cats.problem = { text = "main.lua:3: oh no", count = 1 }
    same(row(page("MODS", look), "Night").value, "ERROR   1 OF 2 ON")
    cats.problem, night.update = nil, { version = "3" }
    same(row(page("MODS", look), "Night").value, "UPDATE   1 OF 2 ON")
    same(row(page("MODS", look), "Version 3 is available").button, "UPDATE...")
    night.installed = { version = "3" }
    same(row(page("MODS", look), "Night").value, "RESTART   1 OF 2 ON")
    -- The first pack that is on brings the settings.
    night.settings = { bees = { loud = true } }
    bees.options = { { key = "loud", name = "Loud", type = "toggle", value = false } }
    same(row(page("MODS", look), "Your settings differ").button, "USE PACK SETTINGS")
    -- Typing an address to add mods is gone.
    for _, item in ipairs(page("MODS", look, "screen")) do
        same(item.input == nil or item.input == "mod_search", true)
        same((item.heading or ""):find("Add mods"), nil)
    end
    session.mods, session.broken, session.packs = { hud }, kept, nil
end

-- Errors of mods in the log.
do
    local errors = require("errors")
    local log = os.tmpname()
    local watched = { mods = { { id = "hud" }, { id = "my-mod" } } }
    local function write(text)
        local file = io.open(log, "ab")
        file:write(text)
        file:close()
        errors.step(watched)
    end
    errors.start(log)
    write("[2026-12-28 19:12:08.4] Starting Lua mod 'hud'\n[2026-12-28 19:12:08.5] Error: ...x\\mods\\hud\\Scripts\\main.lua:12: attempt to")
    same(watched.mods[1].problem, nil) -- the line isn't complete
    write(" call a nil value (global 'x')\r\nstack traceback:\n\tZ:\\y\\mods\\my-mod\\Scripts\\a.lua:5: in function 'b'\n")
    same(watched.mods[1].problem.text, "main.lua:12: attempt to call a nil value (global 'x')")
    same(watched.mods[2].problem, nil)
    write("[Lua] [hud] page: Z:\\y\\mods\\hud\\Scripts\\sub\\page.lua:7: bad\n")
    same(watched.mods[1].problem.count .. watched.mods[1].problem.text, "2sub\\page.lua:7: bad")
    same(errors.parse("data\\ue4ss\\Mods\\BDSM\\Scripts\\menu.lua:7: bad"), "BDSM") -- not a mod of the player
    errors.start(log .. ".none")
    errors.step(watched)
    os.remove(log)
end

-- bdsm port, bdsm port check and bdsm port set.
local port_command = require("port")
local function port_says(...)
    local lines = {}
    port_command.run(session, { ... }, function(text) lines[#lines + 1] = text end)
    return table.concat(lines, "\n")
end
same(port_says():find("UDP port: 7777", 1, true) ~= nil, true)
same(port_says():find("bdsm join 10.0.0.2:7777", 1, true) ~= nil, true)
local sent = #saved
for _, bad in ipairs({ "1023", "65536", "x", "-1", "7777.5", "0x1000", "99999999999999999999" }) do
    same(port_says("set", bad), "The port must be a number from 1024 to 65535.")
end
for _, bad in ipairs({ { "set" }, { "set", "1", "2" }, { "check", "1" }, { "open" } }) do
    same(port_says(table.unpack(bad)):find("usage", 1, true), 1)
end
same(#saved, sent)
port_says("SET", "1025")
same(session.host_port, 1025)
same(saved[#saved].action .. saved[#saved].port, "set-host-port1025")
same(port_says():find("From the next start: 1025", 1, true) ~= nil, true)
same(port_says("check"):find("saved", 1, true) ~= nil, true)
same(saved[#saved].action, "check-port")
same(port_says():find("Last check: saved", 1, true) ~= nil, true)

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
same(message, "F10 is already in use.")
choose("menu", "LEFT_MOUSE_BUTTON")
limits[#limits]()
same(message, "The left mouse button is reserved for the menu.")
same(session.menu_key, "XBUTTON_ONE")
choose("console", "G")
same(session.console_key .. console, "GG")

-- Together with Ctrl, Shift or Alt. Those alone count only when no other key follows.
local SHIFT = require("BDSM.keys").MODIFIERS.LEFT_SHIFT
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
core.session = function()
    return { mods = { { id = "wave", options = { { key = "key", type = "key", value = "G" } } } } }
end
BDSM.on_key("wave", "key", function() waved = waved + 1 end)
binds[Key.G]() -- too early
same(waved, 0)
limits[#limits]()
binds[Key.G]()
shared[core.option_variable("wave", "key")] = "F8"
timers[#timers]()
limits[#limits]()
binds[Key.G]()
binds[Key.F8]()
same(waved, 2)
shared[core.option_variable("wave", "key")] = "CONTROL+G"
timers[#timers]()
limits[#limits]()
binds[Key.G]()
same(waved, 2)
held_binds[Key.G .. "|17"]()
same(waved, 3)

-- The pages of Online Play. `draw` returns the rows as the menu gets them, and what they do.
core.session = function() return session end
session.protocol, session.newest_protocol = 1, 2
local hosting, guests = require("hosting"), require("guests")
local mine = require("session")
local typed = {}
local function drawn(module, actions, redraw)
    local rows, runs = {}, {}
    local answer
    package.loaded["BDSM.page"], timers = nil, {}
    require("BDSM.page").serve("test", { id = "online_play", options = {} }, function(page)
        module.draw(page, actions, function(run) return function(value)
            local text
            run(function(message) text = message end, value)
            return text
        end end, redraw)
    end)
    local function ask(question)
        question.number, question.inputs = core.next_number(), typed
        shared[core.page_variable("test", "ask")] = core.pack(question)
        timers[1]()
        answer = core.unpack(shared[core.page_variable("test", "answer")])
        return answer.message
    end
    ask({})
    local list = {}
    for index, one in ipairs(answer.rows) do
        list[index] = setmetatable({}, { __index = function(_, name)
            if name == "press" or name == "less" or name == "more" or name:find("^button%d") then
                return function() return ask({ drawing = answer.drawing, row = index, action = name }) end
            end
            return one[name]
        end })
    end
    return list
end
local went, given, actions
actions = {
    host = function(map, with_steam, _, password)
        went, given = map .. (with_steam and " steam" or ""), password
    end,
    party = function(with_steam) went = "party" .. (with_steam and " steam" or "") end,
    leave = function() went = "leave" end, lobby_for_all = function() went = "all" end,
}
local play = hosting.state
play.in_lobby = true
local play_page = require("play_page")
local function play_rows() return drawn(play_page, actions) end
local function play_row(label) return row(play_rows(), label) end
mine.with_steam, mine.blocked = false, {}
while play_row("Mode").value ~= "Wingman" do play_row("Mode").more() end
same(play_row("Map").value, "Airsoft")
play_row("Mode").more()
same(play_row("Mode").value .. play_row("Map").value, "ZombieAsylum")
play_row("Anyone").press()
same(went, "/Game/GM_Maps/Zombie/ZB_Asylum")
play_row("Connection").more()
same(play_row("Connection").value, "STEAM")
play_row("Steam friends").press()
same(went, "/Game/GM_Maps/Zombie/ZB_Asylum steam")
session.share_mods = true
same(play_row("Mod sync").ticked, true)
play_row("Mod sync").press()
same(mine.share_mods, false)
same(saved[#saved].action, "set-share-mods")
mine.with_steam = false
same(pcall(play_row, "Mod sync"), false) -- only works through Steam
mine.with_steam = true
same(pcall(play_row, "main lobby"), false)
play_row("Gather players").press()
same(went, "party steam")
play.party = true
same(play_row("The party is open").button, "CLOSE")
same(play_row("Moves the whole party").button, "START")
for _, one in ipairs(play_rows()) do same(one.label ~= "Connection", true) end
play.party = nil
play.in_lobby = false
same(play_row("main lobby").button, "LEAVE")

-- A password, only by address; and the way back to the lobby for the host.
mine.with_steam = false
typed = { password = " secret " }
same(play_row("Password").input, "password")
same(play_row("Password").secret, true)
play_row("Anyone").press()
same(given, "secret")
typed = { password = "two words" }
given = nil
same(play_row("Anyone").press():find("spaces", 1, true) ~= nil, true)
same(given, nil)
-- Typed after the page was drawn, and at once HOST: the new text counts.
do
    typed, given = {}, "nothing yet"
    local host = play_row("Anyone")
    typed = { password = "later" }
    host.press()
    same(given, "later")
end
-- The field is hidden with Steam, so what is left in it doesn't matter.
mine.with_steam, given = true, "nothing yet"
same(play_row("Steam friends").press(), nil)
same(given, nil)
typed = {}
same(pcall(play_row, "with all players"), false)
play.hosts = true
same(play_row("with all players").button, "LOBBY FOR ALL")
-- A guest in the lobby of somebody else's party can leave.
play.in_lobby, play.guest, play.hosts = true, true, nil
same(play_row("Return to the main lobby").button, "LEAVE")
play.in_lobby, play.guest = false, nil
play.hosts = nil
mine.blocked = { { id = "x", name = "Eve" } }
same(play_row("Eve").button, "UNBLOCK")
local all_guests = { { name = "Ann", ready = true }, { name = "Bo", leaving = 1 } }
local real_list = guests.list
guests.list = function() return all_guests end
same(table.concat(play_row("Ann").buttons, ","), "KICK,BLOCK")
same(play_row("Bo").value, "REMOVED")
guests.kick = function(guest) guest.leaving = 2 end
same(play_row("Ann").button1(), "Ann was removed. This player can join again unless blocked.")
same(play_row("Ann").value, "REMOVED")
guests.list = real_list

-- What a host tells others, and who can join.
local presence, matching = require("presence"), require("BDSM.matching")
local function player(change)
    local result = { protocol = 1, newest_protocol = 2, build = "276", running_port = 7778, mods = {
        { id = "b", name = "Bees", version = "1.0", hash = "b2222222222", required = true, running = true, status = "on", modes = {} },
        { id = "a", name = "Ants", version = "2.1", hash = "a1111111111", required = true, running = true, status = "on", modes = {} },
        { id = "c", name = "Cats", version = "1.0", hash = "c3", required = false, running = true, status = "on", modes = {} },
    } }
    if change then change(result) end
    return result
end
local published = presence.encode(player(), "/Game/GM_Maps/TeamDeathmatch/TDM_Airsoft", "tdm")
same(#published < 256, true)
local described = presence.decode(published)
same(described.port, 7778)
same(described.map, "TDM_Airsoft")
same(described.mode, "tdm")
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
for _, bad in ipairs({ "1;x", "1;0;276;0;tdm;Map", "1;65536;276;0;tdm;Map", "1;7777;276;0;tdm;Map?listen",
    "1;7777;276;0;Map", "2;later;format" }) do
    same(type(presence.problem(player(), presence.decode(bad))), "string")
end

-- The host's list of mods tells what to do about each difference.
local listed = matching.encode(player())
same(listed, "b=1.0=b2222222,a=2.1=a1111111")
local wanted = matching.decode(listed)
same(wanted.a.version, "2.1")
for _, bad in ipairs({ "", "a", "a=1", "a=1=xyz", "a=1.0=ab;b", "a=1.0=ab,b", ("x"):rep(65) .. "=1=ab" }) do
    same(matching.decode(bad), nil)
end
local function advice(change) return presence.problem(player(change), described, wanted) or "" end
local function says(change, part)
    local text = advice(change)
    if not text:find(part, 1, true) then error(("'%s' doesn't say '%s'"):format(text, part), 2) end
end
same(advice(), "")
says(function(p) p.mods[2].running, p.mods[2].status = false, "new" end, "Ants: turned off. Turn it on under MODS.")
says(function(p) p.mods[2].running = false end, "Ants: turned on. Restart required.")
says(function(p) p.mods[2].version, p.mods[2].hash = "2.0", "ff" end, "Ants: the host has version 2.1, you have 2.0.")
says(function(p) p.mods[2].hash = "ff" end, "Ants: your files differ")
says(function(p) table.remove(p.mods, 2) end, "a: not installed. The host uses version 2.1.")
local extra = { id = "d", name = "Dogs", version = "1", hash = "d4", required = true, running = true, status = "on", modes = {} }
says(function(p) p.mods[4] = extra end, "Dogs: not used by the host. Turn it off under MODS.")
same(advice(function(p) p.mods[4] = extra end):find("Bees", 1, true), nil)
-- An older BDSM sends no list, but a host without mods can still be told.
same(problem_with(function(p) p.mods[2].running = false end):find("Ants", 1, true), nil)
local without = presence.decode(presence.encode(player(function(p) p.mods = {} end), "/Game/Map"))
same(presence.problem(player(), without):find("Ants: not used by the host", 1, true) ~= nil, true)
same(matching.encode(player(function(p)
    for index = 1, 30 do p.mods[index] = { id = "mod" .. index, version = "1.0", hash = "12345678", required = true, running = true, modes = {} } end
end)), "")

-- A mod for some modes doesn't matter in others, whoever has it.
local function with_zombies(change)
    return player(function(p)
        p.mods[4] = { id = "z", name = "Zombies", version = "1.0", hash = "f123456789", required = true, running = true,
            status = "on", modes = { "zb" } }
        if change then change(p.mods[4]) end
    end)
end
local function join(host, guest, mode)
    local game = presence.decode(presence.encode(host, "/Game/Asylum", mode))
    return presence.problem(guest, game, matching.decode(matching.encode(host, mode))) or ""
end
local function older(mod) mod.version, mod.hash = "0.9", "0" end
for _, pair in ipairs({ { with_zombies(), player() }, { player(), with_zombies() }, { with_zombies(), with_zombies(older) } }) do
    same(join(pair[1], pair[2], "tdm"), "")
    same(join(pair[1], pair[2], "zb") ~= "", true)
    same(join(pair[1], pair[2], nil) ~= "", true) -- a party
end
same(join(with_zombies(), with_zombies(), "zb"), "")
same(join(with_zombies(), with_zombies(older), "zb"):find("Zombies: the host has version 1.0, you have 0.9.", 1, true) ~= nil, true)
same(join(player(function(p) p.mods[1].hash = "x" end), player(), "tdm") ~= "", true) -- a mod for all modes

-- A mod that older versions of BDSM can't read: they only accept their own protocol, so they
-- are told before a download. Nobody else is kept out.
do
    local function newer(mod) mod.protocol = 2 end
    local host = with_zombies(newer)
    local function announced(player_, mode) return presence.decode(presence.encode(player_, "/Game/Asylum", mode)).protocol end
    same(announced(host, "tdm"), 1) -- not needed here
    same(announced(host, "zb"), 2)
    same(announced(host, nil), 2)
    same(announced(with_zombies(function(mod) mod.protocol = 1 end), "zb"), 1)
    same(announced(with_zombies(function(mod) mod.protocol, mod.required = 2, false end), "zb"), 1)
    same(announced(with_zombies(function(mod) mod.protocol, mod.running = 2, false end), "zb"), 1)
    same(join(host, host, "zb"), "")
    same(join(host, player(), "tdm"), "")

    local game, list = presence.decode(presence.encode(host, "/Game/Asylum", "zb")), matching.decode(matching.encode(host, "zb"))
    local _, different = presence.problem(player(), game, list)
    same(different[1].kind, "missing") -- this version can download it
    local problem
    problem, different = presence.problem(player(function(p) p.newest_protocol = 1 end), game, list)
    same(problem:find("Update BDSM", 1, true) ~= nil, true)
    same(different, nil) -- so there is no page with downloads
    problem, different = presence.problem(player(function(p) p.protocol, p.newest_protocol = 3, 4 end), game, list)
    same(problem:find("The host has to update BDSM", 1, true) ~= nil, true)
    same(different, nil)
end
same(presence.decode("1;7777;276;0;later;Map").mode, nil)
for _, mode in ipairs(maps.modes()) do same(maps.is_mode(mode.id), true) end
same(maps.mode_of_class("GM_TeamDeathMatch_C"), "tdm")
same(maps.mode_of_class("GM_Deathmatch_C"), "dm")
same(maps.mode_of_class("GM_Lobby_C"), nil)

-- Who joins and leaves.
local players = require("BDSM.players")
local function changes(game, ...)
    local list = {}
    for index, name in ipairs({ ... }) do list[index] = { id = index, name = players.shown_name(name) } end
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
local steam_stub = {
    available = function() return true end,
    friends = function() return { { id = "1", name = "Ann", game = described }, { id = "2", name = "Zoe" } } end,
    invite = function(id)
        called[#called + 1] = "invite " .. id
        return true
    end,
}
for name, run in pairs(steam_stub) do require("steam")[name] = run end
local friends_page = require("friends_page")
actions.join_friend = function(id) called[#called + 1] = "join " .. id end
local function social(label)
    local list = drawn(friends_page, actions, function() end)
    return label and row(list, label) or list
end
play.published = nil
same(social("Ann").button, "JOIN")
same(social("Ann").value, "HOSTING TDM_Airsoft")
same(social("Zoe").button, nil)
social("Ann").press()
play.published = { map = "x" }
same(social("Zoe").press(), "Invited Zoe.")
same(table.concat(called, ","), "join 1,invite 2")
require("steam").friends = function() error("no answer") end
social("Friends online").press()
same(social()[1].label:find("unavailable", 1, true) ~= nil, true)
require("steam").available = function() return false end
same(social()[1].label:find("not signed in", 1, true) ~= nil, true)
play.published = nil

-- What mods learn about the installed ones.
do
    shared[core.MODS] = nil
    session.mods = { { id = "one", name = "One", version = "1.0", hash = "ab12cd34ef", status = "on", required = true, modes = {}, options = {} },
        { id = "two", name = "Two", version = "1.0", hash = "ff", status = "on", unmet = { "x" }, required = true, modes = {}, options = {} } }
    same(BDSM.mod("one").running, true)
    same(BDSM.mod("two").running, false)
    same(BDSM.mod("three"), nil)
    same(BDSM.mods_text(), "one=1.0=ab12cd34")
    same(#BDSM.compare_mods("one=1.0=ab12cd34"), 0)
    same(BDSM.compare_mods("one=2.0=ab12cd34")[1].kind, "version")
    same(BDSM.compare_mods("")[1].kind, "extra")
    same(BDSM.compare_mods("nonsense"), nil)
    do -- longer than Steam takes
        local many, names = {}, session.mods
        for index = 1, 20 do many[index] = { id = "mod" .. index, name = "M", version = "1.0", hash = "ab12cd34ef",
            status = "on", required = true, modes = {}, options = {} } end
        session.mods = many
        same(#BDSM.compare_mods(BDSM.mods_text()), 0)
        same(matching.encode(session), "")
        session.mods = names
    end
    session.safe = true -- only BDSM's own parts run
    same(BDSM.mod("one").running, false)
    session.mods[1].built_in = true
    same(BDSM.mod("one").running, true)
    session.safe = nil
    session.mods[1].running, session.mods[1].status = true, "off"
    require("BDSM.installed").tell(session)
    same(BDSM.mod("one").status .. tostring(BDSM.mod("one").running), "offtrue")
end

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
local sent, invites, contacts = {}, {}, {}
-- A list as the game has it: its memory is only valid until it is emptied.
local emptied = 0
local function bytes_of(content)
    return setmetatable({ content:byte(1, -1) }, { __index = { Empty = function(self)
        emptied = emptied + 1
        for index = #self, 1, -1 do self[index] = nil end
    end } })
end
local function as_text(list)
    local copy = {}
    for index = 1, #list do copy[index] = string.char(list[index]) end
    return table.concat(copy)
end
local packets, disk = {}, {}
local steam_full = false
local steam_network = {
    IsValid = function() return true end,
    GetAddress = function() return 10 end,
    OnP2PSessionRequestDelegate = { Add = function(_, _, name) contacts[#contacts + 1] = name:ToString() end },
    SendP2PPacket = function(_, id, data, how, channel)
        same(how, 2)
        if not steam_full then packets[#packets + 1] = { id = id, data = as_text(data), channel = channel } end
        steam_hooks.SendP2PPacket(nil, ref(true), ref(id), ref(bytes_of(as_text(data))), ref(how), ref(channel))
        return not steam_full
    end,
    IsP2PPacketAvailable = function(_, size, channel)
        for _, packet in ipairs(packets) do
            if packet.channel == channel then
                size.MessageSize = #packet.data
                return true
            end
        end
        return false
    end,
    ReadP2PPacket = function(_, _, _, size, channel)
        for index, packet in ipairs(packets) do
            if packet.channel == channel then
                table.remove(packets, index)
                same(size, #packet.data)
                steam_hooks.ReadP2PPacket(nil, ref(true), ref(bytes_of(packet.data)), ref(packet.id), ref(size), ref(channel))
                return true
            end
        end
    end,
    AcceptP2PSessionWithUser = function(_, id) sent[#sent + 1] = "accept " .. id.id return true end,
    CloseP2PChannelWithUser = function() return true end,
}
local steam_friends = {
    IsValid = function() return true end,
    GetAddress = function() return 9 end,
    GetFriendCount = function() return #people end,
    GetFriendByIndex = function(_, index) steam_hooks.GetFriendByIndex(nil, ref(people[index + 1])) end,
    GetFriendPersonaState = function(_, id) return id.state end,
    GetFriendPersonaName = function(_, id) return text(id.name) end,
    GetFriendRichPresence = function(_, id, key) return text(key == "bdsm" and id.rich or id.mods) end,
    RequestFriendRichPresence = function(_, id) steam_hooks.RequestFriendRichPresence(nil, ref(id)) end,
    HasFriend = function(_, id) return id.id ~= "72" end,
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
    ReadFileToBytes = function(_, path)
        steam_hooks.ReadFileToBytes(nil, ref(bytes_of(disk[path] or "")), ref(path))
    end,
    WriteBytesToFile = function(_, overwrite, path, data)
        same(overwrite, true)
        disk[path] = as_text(data)
        steam_hooks.WriteBytesToFile(nil, ref(true), ref(overwrite), ref(path), ref(bytes_of(as_text(data))))
        return true
    end,
}
function StaticFindObject(path)
    if path:find("SteamUtilities", 1, true) then return steam_helpers end
    return {
        GetSteamFriends = function() return steam_friends end,
        GetSteamNetworking = function() return steam_network end,
        GetSteamUser = function() return { IsValid = function() return true end } end,
    }
end
package.loaded.steam = nil
local steam = require("steam")
local invited
local contacted
steam.start(function(id) invited = id end, function(id) contacted = id end)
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
same(contacted, nil) -- its own questions about friends don't count
steam_hooks.RequestFriendRichPresence(nil, ref(people[3]))
same(contacted, "73")
same(table.concat(contacts, ","), "RequestFriendRichPresence")
same(steam.is_friend("71"), true)
same(steam.is_friend("72"), false)
same(steam.name("71"), "zed")
local every_byte = {}
for index = 0, 599 do every_byte[index + 1] = string.char(index % 256) end
every_byte = table.concat(every_byte)
same(steam.receive(), nil)
same(steam.send("73", every_byte), true)
local from, packet = steam.receive()
same(from, "73")
same(packet, every_byte)
same(steam.receive(), nil)
same(emptied, 2)
-- Files go on a channel of their own, as they are.
disk.a = every_byte
same(steam.send_file("73", "a", 600), true)
same(steam.receive(), nil)
same(steam.receive_file("73", "b", 600), true)
same(disk.b, every_byte)
same(emptied, 6) -- read, sent, received and written
same(steam.receive_file("73", "b", 600), nil)
same(pcall(steam.send_file, "73", "a", 599), false)
same(pcall(steam.send_file, "73", "missing", 600), false)
steam.send_file("73", "a", 600)
same(steam.receive_file("71", "c", 600), nil) -- from somebody else
steam.send_file("73", "a", 600)
same(steam.receive_file("73", "c", 599), false)
same(disk.c, nil)
steam.send_file("73", "a", 600)
steam.send_file("73", "a", 600)
steam.drop_files()
same(steam.receive_file("73", "c", 600), nil)
steam_full = true
same(steam.send_file("73", "a", 600), false)
steam_full = false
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

print("lua tests ok")

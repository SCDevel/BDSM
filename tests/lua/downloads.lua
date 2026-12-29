-- Files that mods need, and updates of mods, with a stand-in for BDSM.exe. Run from the
-- repository: lua tests/lua/downloads.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
local later, asked, answers, waiting = {}, {}, {}, {}
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
package.loaded.menu_side = { tell_option = function() end }
package.loaded["BDSM.launcher"] = { send = function(request, done)
    asked[#asked + 1] = request.action
    local answer = answers[request.action]
    if answer == nil then
        waiting[request.action] = done
    else
        done(answer.ok ~= false, answer.text or answer)
    end
end }
local downloads, mods = require("downloads"), require("mods")
local function later_steps()
    local list = later
    later = {}
    for _, run in ipairs(list) do run() end
end

local horn = { id = "horn", name = "Horn", version = "1.0.0", status = "off", options = {}, assets = { "a.wav" }, updatable = true }
local session = { mods = { horn } }
local state, drawn = {}, 0
state.redraw = function() drawn = drawn + 1 end
mods.prepare = function(mod, done) downloads.ensure(state, mod, done) end
local function press(text)
    for _, row in ipairs(downloads.rows(session, state)) do
        if row.button == text then return row.press(function() end) end
    end
    error("no button " .. text, 2)
end
local function find(text)
    for _, row in ipairs(downloads.rows(session, state)) do
        if (row.label or row.text or row.heading or ""):find(text, 1, true) then return row end
    end
end
local function count(action)
    local total = 0
    for _, one in ipairs(asked) do if one == action then total = total + 1 end end
    return total
end

-- Turning a mod on asks first, and nothing is downloaded or saved before that.
local result
local function enable() mods.enable(session, horn, true, function(ok, message) result = tostring(ok) .. " " .. tostring(message) end) end
answers["enable-mod"], answers["download-progress"] = "Horn is on", "0"
answers["check-assets"] = "2097152\t0\texample.com\tsounds/a.wav\n1024\t1\tother.example\tb.png"
enable()
assert(find("requires 2 files"))
same(find("sounds/a.wav").value, "2.0 MB FROM example.com")
same(find("b.png").value, "REPLACE  1 KB FROM other.example")
same(count("download-assets") + count("enable-mod"), 0)
press("CANCEL")
same(result, "false Horn can't run without these files.")
same(state.download, nil)
same(horn.status, "off")

-- Agreed: the bar moves, and the mod is turned on when all files are there.
enable()
press("DOWNLOAD")
same(count("download-assets"), 1)
answers["download-progress"] = "1048576"
later_steps()
local part, text = find("Horn").progress()
same(math.floor(part * 100) .. text, "4949% of 2.0 MB")
same(horn.status, "off")
waiting["download-assets"](true, "Horn")
same(result, "true Horn is on")
same(horn.status .. tostring(horn.assets_ready), "ontrue")
same(state.download, nil)

-- Cancelled or failed.
horn.status = "off"
enable()
press("DOWNLOAD")
press("CANCEL")
same(asked[#asked], "cancel-download")
waiting["download-assets"](false, "Download cancelled.")
same(result, "false Download cancelled.")
same(horn.status, "off")
-- BDSM.exe is gone: the page doesn't wait forever.
enable()
answers["download-progress"] = { ok = false, text = "BDSM.exe did not respond." }
press("DOWNLOAD")
same(result, "false BDSM.exe did not respond.")
same(state.download, nil)
waiting["download-assets"](true, "Horn")
same(horn.status, "off")
answers["download-progress"] = "0"

-- Nothing is missing.
answers["check-assets"] = ""
enable()
same(horn.status, "on")

-- Updates.
local message, found
local function check() downloads.check_updates(session, function(...) message, found = ... end) end
answers["check-mod-updates"] = ""
check()
same(message .. #found, "No updates found.0")
local HASH = ("ab"):rep(32)
answers["check-mod-updates"] = "horn\t1.1.0\t" .. HASH .. "\t5000\t1\texample.com\tLouder"
    .. "\n!\tlost\tcould not reach example.org"
check()
same(message, "Updates available: Horn. Could not check: lost (could not reach example.org).")
local told
local function offer() downloads.offer_update(session, state, horn, function(text) told = text end) end
offer()
assert(find("WARNING") and find("Louder") and find("CONTAINS WINDOWS PROGRAMS") and find("5 KB from example.com"))
same(find("Horn").value, "REPLACES 1.0.0")
press("CANCEL")
same(told, "Nothing was installed.")
offer()
press("DOWNLOAD")
waiting["install-mods"](false, "the file does not match")
same(told, "Nothing was installed: the file does not match")
offer()
press("DOWNLOAD")
-- The new version needs another file, which is asked separately.
answers["check-assets"] = "1024\t0\texample.com\tnew.wav"
waiting["install-mods"](true, "horn\t1.1.0\t" .. HASH .. "\tHorn\t")
same(horn.installed.version .. horn.installed.hash, "1.1.0" .. HASH)
same(horn.update, nil)
assert(find("new.wav"))
press("CANCEL")
assert(told:find("Ready for the next start: Horn 1.1.0.", 1, true) and told:find("can't run without", 1, true), told)

-- Modpacks -----------------------------------------------------------------------------

local packs = require("packs")
horn.installed, horn.status, horn.options = nil, "off", {}
answers["check-assets"], answers["enable-modpack"] = "", "Night is changed"
answers["set-options"] = "saved"
local function describe(id, fields)
    local mod = { id = id, name = id:upper(), version = "1.0", status = "off", options = {}, needs = {} }
    for name, value in pairs(fields or {}) do mod[name] = value end
    return mod
end
local size = { key = "size", type = "number", value = 1.0 }
local loud = { key = "loud", type = "toggle", value = false, chosen = true }
local night = { id = "night", name = "Night", version = "1.0", needs = { "horn", "hud", "lost" }, website = "example.com",
    status = "new", resume = {}, misfits = {}, settings = { hud = { size = 3.0, loud = true } } }
local day = { id = "day", name = "Day", version = "1.0", needs = { "hud" }, status = "off", resume = {}, misfits = {}, settings = {} }
session.mods = { horn, describe("hud", { options = { size, loud }, original = "x" }), describe("own") }
session.packs = { night, day }
local hud = session.mods[2]
local function statuses() return horn.status .. " " .. hud.status .. " " .. session.mods[3].status end
local started
local function switch(pack, on)
    packs.enable(session, pack, on, function(_, text, list) told, started = text, #list end)
end

-- The first time, all mods are turned on. The player's own settings stay.
same(packs.of(session, hud), night)
same(packs.of(session, session.mods[3]), nil)
switch(night, true)
same(statuses(), "on on off")
same(night.status .. started, "on2")
assert(told:find("Not installed: lost", 1, true), told)
same(size.value .. tostring(size.chosen), "3.0nil")
same(loud.value, false)
same(packs.has_other_settings(session, night), true)
packs.use_settings(session, night, function(text) told = text end)
same(told .. tostring(loud.value), "Settings of Night applied.true")
same(packs.has_other_settings(session, night), false)

-- Off and on: only those that were on before come back.
hud.status = "off"
switch(night, false)
same(statuses() .. " " .. table.concat(night.resume, ","), "off off off horn")
switch(night, true)
same(statuses(), "on off off")
same(#night.resume, 0)
-- A mod that another pack uses stays on, and mods that need one of them are named.
hud.status, day.status, session.mods[3].status, session.mods[3].needs = "on", "on", "on", { "horn" }
switch(night, false)
same(statuses(), "off on on")
assert(told:find("Mods that can't run then: OWN", 1, true), told)
same(table.concat(night.resume, ","), "horn,hud")
session.mods[3].needs = {}

-- Only what is missing is downloaded, if the pack has no newer version.
local function get(turning_on)
    downloads.offer_pack(session, state, night, turning_on, function(text) told = text end,
        function(ok, text) told = tostring(ok) .. " " .. text end)
end
answers["look-for-modpack"] = { ok = false, text = "could not reach example.com" }
get()
same(told, "false Can't download: could not reach example.com")
local listing = HASH .. "\t2097152\t0\texample.com\t\nhorn\t2.0\t1.0.0\nlost\t1.0\t\nnight\t%s\t1.0"
answers["look-for-modpack"] = listing:format("1.0")
get()
same(find("Horn"), nil)
same(find("lost  1.0").value, "NEW")
assert(find("New mods stay off until you turn on the modpack"))
press("CANCEL")
same(told, "false Nothing was installed.")
get()
press("DOWNLOAD")
assert(find("Mods from example.com").progress)
waiting["install-mods"](true, "lost\t1.0\t" .. HASH .. "\tLost\t")
-- The pack is off: the new mod comes with it later.
same(mods.find(session, "lost").status .. night.status, "newoff")
same(table.concat(night.resume, ","), "horn,hud,lost")
switch(night, true)
same(mods.find(session, "lost").status .. horn.status, "onon")
get()
same(told, "false example.com has nothing new for this modpack.")
same(state.download, nil)

-- A newer version: replaced, new, and gone. Those that come with BDSM aren't mentioned.
answers["check-mod-updates"] = "night\t2.0\t" .. HASH .. "\t5000\t0\texample.com\tMore"
check()
same(message .. night.update.version, "Updates available: Night.2.0")
answers["look-for-modpack"] = HASH .. "\t2097152\t0\texample.com\tMore\nhorn\t2.0\t1.0.0\nnew\t1.0\t\nnight\t2.0\t1.0"
get()
same(find("Horn").value, "REPLACES 1.0.0")
same(find("Night").value, "REPLACES 1.0")
same(find("No longer in the modpack").text, "No longer in the modpack, but still installed: Lost.")
assert(find("New mods are turned on."))
press("DOWNLOAD")
waiting["install-mods"](true, "horn\t2.0\t" .. HASH .. "\tHorn\t\nnew\t1.0\t" .. HASH .. "\tBrand new\t\nnight\t2.0\t\tNight\thorn hud new")
assert(told:find("Horn 2.0, Brand new 1.0, Night 2.0.", 1, true), told)
same(mods.find(session, "new").status, "on")
same(night.installed.version .. #night.needs .. tostring(night.update), "2.03nil")
same(mods.find(session, "night"), nil)
-- The answer is checked: a file about something else.
answers["look-for-modpack"] = HASH .. "\t1\t0\texample.com\t\nhorn\t2.0\t"
get()
assert(told:find("not valid"), told)

assert(drawn > 0)

print("downloads: ok")

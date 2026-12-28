-- Files that mods need, and updates of mods, with a stand-in for BDSM.exe. Run from the
-- repository: lua tests/lua/downloads.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
local later, asked, answers, waiting = {}, {}, {}, {}
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
package.loaded.menu_side = { tell_option = function() end }
package.loaded.launcher = { send = function(request, done)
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
answers["check-mod-updates"] = "horn\t1.1.0\t5000\t1\texample.com\tLouder"
    .. "\n!\tlost\tcould not reach example.org"
check()
same(message, "Updates available: Horn. Could not check: lost (could not reach example.org).")
local told
downloads.offer_update(state, horn, function(text) told = text end)
assert(find("WARNING") and find("Louder") and find("CONTAINS WINDOWS PROGRAMS"))
same(find("Horn").value, "5 KB FROM example.com")
press("CANCEL")
same(told, "Not updated.")
downloads.offer_update(state, horn, function(text) told = text end)
press("DOWNLOAD")
waiting["update-mod"](false, "the file does not match")
same(told, "Not updated. the file does not match")
downloads.offer_update(state, horn, function(text) told = text end)
press("DOWNLOAD")
-- The new version needs another file, which is asked separately.
answers["check-assets"] = "1024\t0\texample.com\tnew.wav"
waiting["update-mod"](true, ("ab"):rep(32) .. " Horn")
same(horn.installed.version .. horn.installed.hash, "1.1.0" .. ("ab"):rep(32))
same(horn.update, nil)
assert(find("new.wav"))
press("CANCEL")
assert(told:find("Horn 1.1.0 is ready for the next start", 1, true) and told:find("can't run without", 1, true), told)
assert(drawn > 0)

print("downloads: ok")

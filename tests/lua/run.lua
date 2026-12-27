-- Tests the parts of the in-game mod that don't need the game.
-- Run from the repository root: lua tests/lua/run.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?/?.lua;" .. package.path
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

-- Stand-ins for UE4SS: timers run when the test says so.
local shared, timers, saved = {}, {}, {}
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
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

print("lua tests ok")

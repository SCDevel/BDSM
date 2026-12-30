-- Moving things of exported maps, for the host and for guests who come at any time. Run from the
-- repository: lua tests/lua/map_moves.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

package.loaded.UEHelpers = {}
package.loaded["BDSM.map_loader"] = { place = function(place) return { X = place.X + 1000, Y = place.Y, Z = place.Z } end }
function FName(name) return name end
local clock = 0
local calls = {}
local function log(kind, at, turn, seconds)
    calls[#calls + 1] = ("%s %g,%g,%g %g%s"):format(kind, at.X, at.Y, at.Z, turn.Yaw, seconds and (" in %g"):format(seconds) or "")
end
function StaticFindObject(path)
    if path:find("GameplayStatics") then return { GetTimeSeconds = function() return clock end } end
    return { MoveComponentTo = function(_, _, at, turn, out, ease, seconds, _, action)
        same(out, ease)
        if action == 0 then log(ease and "smooth" or "steady", at, turn, seconds) end
    end }
end
local function new_map()
    local function key(time, z, yaw) return { time = time, X = 0, Y = 0, Z = z, Pitch = 0, Yaw = yaw, Roll = 0 } end
    return { sequences = { show = { name = "show", seconds = 4, tracks = { { gate = "lift", keys = { key(0, 0, 0), key(1, 100, 0), key(3, 100, 90), key(4, 0, 0) } } } } },
        pivots = { lift = { place = { X = 10, Y = 0, Z = 0 }, actor = { IsValid = function() return true end,
        StaticMeshComponent = { K2_SetWorldLocationAndRotation = function(_, at, turn) log("put", at, turn) end } } } } }
end
local function last() return calls[#calls] end
local function to(z, yaw) return { X = 0, Y = 0, Z = z, Pitch = 0, Yaw = yaw or 0, Roll = 0 } end

local map_moves = require("BDSM.map_moves")
local sent = {}
local loops = {}
local match = { every = function(_, _, run) loops[#loops + 1] = run end }
local function picture() for index = #loops, 1, -1 do if loops[index]() then table.remove(loops, index) end end end
local host = map_moves.start({}, new_map(), match, function(text) sent[#sent + 1] = text end)
local guest = map_moves.start({}, new_map(), match)
same(#host:state(), 0)
same(host:move("wall", to(100), 1, true), false)
same(host:stop("wall"), false)
same(host:stop("lift"), true) -- it stands still already
same(#sent, 0)

same(host:move("lift", to(200, 90), 4, true), true)
same(last(), "smooth 1010,0,200 90 in 4")
same(host:is_moving("lift"), true)
guest:apply(sent[1])
same(last(), "smooth 1010,0,200 90 in 4")

-- Halfway, somebody comes, and then the host sends it back.
clock = 2
local late = map_moves.start({}, new_map(), match)
calls = {}
late:apply(host:state()[1])
same(table.concat(calls, " | "), "put 1010,0,100 45 | steady 1010,0,200 90 in 2")
clock = 1
late:apply(host:state()[1])
same(calls[3], "put 1010,0,25 11.25") -- slow at first
clock = 2
host:move("lift", to(0), 2, false)
same(last(), "steady 1010,0,0 0 in 2")
clock = 3
same(host:stop("lift"), true)
same(last(), "put 1010,0,50 22.5")
same(host:is_moving("lift"), false)
guest:apply(sent[#sent])
same(last(), "put 1010,0,50 22.5")

-- The shorter way: from 170 to -170 degrees.
host:move("lift", to(0, 170), 0, true)
host:move("lift", to(0, -170), 2, false)
clock = 4
host:stop("lift")
same(last(), "put 1010,0,0 180")

-- Somebody who comes afterwards.
clock = 50
late:apply(host:state()[1])
same(last(), "put 1010,0,0 180")

local count = #calls
for _, text in ipairs({ "", "nonsense", "wall;0,0,0,0,0,0,0,0,0,0,0,0;1;0;1", "lift;0,0,0;1;0;1", "lift;0,0,0,0,0,0,0,0,0,0,0,-;1;0;1" }) do
    guest:apply(text)
end
same(#calls, count)
-- An animation, on the host and on a late guest.
calls, sent, clock = {}, {}, 100
same(host:play("nope", false), false)
same(host:play("show", false), true)
same(sent[1], "lift;=show;0.00;0")
clock = 102
picture()
same(last(), "put 1010,0,100 45")
same(#loops, 1)
late:apply(host:state()[1])
clock = 103.5
picture()
same(calls[#calls - 1], last())
same(last(), "put 1010,0,50 45")
same(host:is_moving("lift"), true)
clock = 110
picture()
same(last(), "put 1010,0,0 0")
picture()
same(#loops, 0)
same(host:is_moving("lift"), false)
-- Again and again, and something else ends it.
host:play("show", true)
clock = 131
picture()
same(last(), "put 1010,0,100 0")
same(host:stop_playing("show"), true)
picture()
same(#loops, 0)
host:play("show", true)
host:move("lift", to(10), 1, true)
same(host:stop_playing("show"), true)
same(last(), "smooth 1010,0,10 0 in 1")
guest:apply("lift;=nope;1;0")
print("map moves: ok")

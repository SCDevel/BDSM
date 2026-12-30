-- A match on an exported map: what triggers, buttons and a mod's script do for the host, another player and a
-- guest who comes later. Run from the repository: lua tests/lua/map_match.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function fails(part, run, ...)
    local ok, problem = pcall(run, ...)
    if ok or not tostring(problem):find(part, 1, true) then error("wanted a failure: " .. part .. ", got " .. tostring(problem), 2) end
end

local real_print, printed = print, {}
function print(text) printed[#printed + 1] = text end

-- The game ------------------------------------------------------------------------

local shared, loops = {}, {}
ModRef = { GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end }
function ExecuteInGameThreadWithDelay() end
function LoopInGameThreadWithDelay(_, run) loops[#loops + 1] = run return #loops end
function CancelDelayedAction(loop) loops[loop] = false end
local function look() for _, run in ipairs(loops) do if run then run() end end end
local function object(fields)
    fields.IsValid = fields.IsValid or function() return true end
    return fields
end
function LoadAsset() end
function StaticFindObject(path) return object({ path = path }) end
local function new_actor()
    return object({ SetActorHiddenInGame = function(self, hidden) self.hidden = hidden end, SetActorEnableCollision = function() end })
end
local world = object({ GetAddress = function() return 7 end, SpawnActor = new_actor })
local function new_player(name, own, x)
    local pawn = object({ at = { X = x, Y = 0, Z = 0 }, IsA = function() return true end,
        CapsuleComponent = { GetScaledCapsuleHalfHeight = function() return 90 end } })
    function pawn:K2_GetActorLocation() return self.at end
    function pawn:K2_SetActorLocation(place) self.at = place end
    local controller = object({ Pawn = pawn, GetFullName = function() return "Controller " .. name end })
    function controller:ClientSetRotation(rotation) self.yaw = rotation.Yaw end
    return { name = name, controller = controller, own = own }
end
local host, friend = new_player("Host", true, 100), new_player("Friend", false, 100)
local everyone = { host, friend }
package.loaded["BDSM.players"] = { players = function()
    local list = {} -- new tables each time, as in the game
    for index, one in ipairs(everyone) do list[index] = { name = one.name, controller = one.controller, own = one.own } end
    return list
end }
package.loaded.UEHelpers = { GetWorld = function() return world end, GetPlayerController = function() return host.controller end }
local topics, sent, arrived, now = {}, {}, nil, {}
package.loaded["BDSM.channel"] = { listen = function(topic, run) topics[topic] = run end,
    tell = function(topic, text) sent[#sent + 1] = topic .. " " .. text return true end }
package.loaded["BDSM.game"] = { now = function() return now end, on_arrive = function(run) arrived = run end }
package.loaded["BDSM.assets"] = { file = function(_, name) return name end }
local uses = {}
package.loaded["BDSM.prompts"] = { prompt = function(_, options)
    uses[#uses + 1] = options.on_use
    return { close = function() end, open = function() end, set_text = function() end }
end }
local running, wave = {}, 0
package.loaded["BDSM.zones"] = { check_zone = function() end, check_box = function() end, walkable = function() return {} end,
    is_walkable = function() return true end, wave = function() return wave end, add = function(_, options)
        running[options.place.X] = true
        return { remove = function() running[options.place.X] = nil end }
    end }
local lift = object({ SetCollisionEnabled = function(self, kind) self.kind = kind end })
local function at(x) return { X = x, Y = 0, Z = 0 } end
local BIG = { X = 100, Y = 100, Z = 100 }
package.loaded["BDSM.map_loader"] = { place = function(place) return { X = place.X, Y = place.Y, Z = place.Z } end, hide_base = function() end,
    build = function()
        return { low = at(-5000), high = at(5000), walkable = {}, starts = { { place = at(0), yaw = 0 } }, doors = {}, boxes = {},
            zones = { { name = "set", place = at(1), size = BIG, spawns = { at(1) } }, { name = "list", place = at(2), size = BIG, spawns = { at(2) } } },
            markers = { roof = { place = at(3000), yaw = 45 } }, gates = { exit = { new_actor() }, Lamp = { new_actor() }, lift = { { ground = lift } } }, pivots = { lift = {} },
            triggers = { { event = "crossed", place = at(1000), size = BIG, once = false, left = "left" }, { event = "first", left = "gone", place = at(2000), size = BIG, once = true } },
            texts = { { name = "sign", text = "WAVE 0", place = at(0), rotation = { Pitch = 0, Yaw = 0, Roll = 0 }, size = 30, colour = { R = 1, G = 1, B = 1 } } },
            buttons = { { event = "pressed", text = "A", place = at(0), once = false } } }
    end }

local moved = {}
package.loaded["BDSM.map_moves"] = { start = function(_, _, _, changed)
    return { state = function() return { "first", "second" } end, is_moving = function() return true end, stop = function() return true end,
        stop_playing = function() return true end, play = function(_, name, loop) changed(name .. " " .. tostring(loop)) return true end,
        apply = function(_, text) moved[#moved + 1] = text end,
        move = function(_, name, to, seconds, smooth)
            changed(("%s %g %g %g %s"):format(name, to.Z, to.Yaw, seconds, smooth))
            return name == "lift"
        end }
end }

package.loaded["BDSM.map_characters"] = { start = function(_, _, changed)
    return { state = function() return { "third" } end, apply = function(_, text) moved[#moved + 1] = text end,
        animate = function(_, name, path, loop) changed(("%s %s %s"):format(name, path, loop)) return true end }
end }

local core = require("BDSM.core")
function core.session() return { mods = { { id = "my-mod", name = "My Mod", status = "on", required = true } } } end
local maps, custom = require("BDSM.maps"), require("BDSM.custom")
local match
local map = custom.add_map("my-mod", { id = "yard", name = "Yard", base = "Asylum", folder = "map", on_start = function(new) match = new end })
same(map.mod, "my-mod")
local heard = {}
map:on_event("bdsm.wave", function(event) heard[#heard + 1] = "wave " .. event.value end)
for _, name in ipairs({ "crossed", "left", "first", "gone", "pressed", "told" }) do
    map:on_event(name, function(event) heard[#heard + 1] = name .. " " .. (event.player and event.player.name or "nobody") end)
end
local function begin(role)
    loops, sent, heard, match, uses = {}, {}, {}, nil, {}
    now = { place = "match", role = role, map = "ZB_Asylum", mode = "zb" }
    maps.opening(maps.find("zb", "yard"))
    arrived(now)
    if role == "guest" then topics["my-mod/match"]("yard;") end
end

-- The host ------------------------------------------------------------------------

begin("host")
same(match.role, "host")
look()
same(#heard, 0)
friend.controller.Pawn.at = at(1000)
look()
look()
same(table.concat(heard, ","), "crossed Friend") -- once for each time that somebody enters
uses[1]()
topics["my-mod/press"]("1", friend.controller) -- too far away
friend.controller.Pawn.at = at(10)
topics["my-mod/press"]("1", friend.controller)
match:fire("told")
same(table.concat(heard, ","), "crossed Friend,pressed Host,pressed Friend,told nobody")
heard = {}
for _, x in ipairs({ 10, 2000, 2000, 10, 2000, 10, 1000 }) do
    friend.controller.Pawn.at = at(x)
    look()
end
same(table.concat(heard, ","), "left Friend,first Friend,gone Friend,crossed Friend")
friend.controller.Pawn.at = at(10)

-- Each wave is told once, to guests too.
look()
heard = {}
same(match:wave(), 0)
for _, number in ipairs({ 0, 1, 1, 2 }) do
    wave = number
    look()
end
same(table.concat(heard, ","), "wave 1,wave 2")
same(sent[#sent], "my-mod/event bdsm.wave\n2")
same(match:wave(), 2)

same(match:lock_button("pressed"), true)
same(sent[#sent], "my-mod/things ;\n1;1;")
same(match:set_button_text("pressed", "WAIT"), true)
same(sent[#sent], "my-mod/things ;\n1;1;WAIT")
same(match:unlock_button("pressed"), true)
same(match:lock_button("nope"), false)
same(match:set_button_text("pressed", "A"), true)
same(sent[#sent], "my-mod/things ;")
fails("1 to 40 characters", match.set_button_text, match, "pressed", ("x"):rep(41))
fails("1 to 40 characters", match.set_button_text, match, "pressed", "a\nb")

same(match:set_text("sign", "WAVE 2"), true)
same(sent[#sent], "my-mod/things ;\nt1;WAVE 2")
same(match:set_text("nope", "WAVE 2"), false)
same(match:set_text("sign", "WAVE 0"), true)
same(sent[#sent], "my-mod/things ;")
fails("1 to 40 characters", match.set_text, match, "sign", " ")

same(match:is_gate_open("exit"), false)
same(match:open_gate("exit"), true)
same(match:is_gate_open("exit"), true)
same(match:is_gate_open("nope"), false)
same(match:hide("Lamp"), true)
same(match.built.gates.Lamp[1].hidden, true)
same(match:show("Lamp"), true)
same(match.built.gates.Lamp[1].hidden, false)
same(match:hide("nope"), false)
match:hide("Lamp")

match:hide("lift")
same(lift.kind, 0)
match:show("lift")
same(lift.kind, 3)
sent = {}
same(match:move("lift", { by = { Z = 300 }, seconds = 2 }), true)
same(match:move("lift", { turn = { Yaw = 90 }, smooth = false }), true)
same(match:move("nope", {}), false)
same(table.concat(sent, ","), "my-mod/moves lift 300 0 2 true,my-mod/moves lift 0 90 1 false,my-mod/moves nope 0 0 1 true")
same(match:is_moving("lift"), true)
same(match:stop("lift"), true)
match:play("show")
match:play("show", { loop = true })
same(sent[#sent - 1] .. "," .. sent[#sent], "my-mod/moves show false,my-mod/moves show true")
same(match:stop_playing("show"), true)
match:animate("Joe", "/Game/Z/Wave", { loop = false })
same(sent[#sent], "my-mod/characters Joe /Game/Z/Wave.Wave false")
fails("needs a path", match.animate, match, "Joe", "Wave")
fails("needs a table", match.move, match, "lift")
fails("by.Z must be a number", match.move, match, "lift", { by = { Z = "up" } })
fails("`seconds` must be", match.move, match, "lift", { seconds = -1 })

local player = package.loaded["BDSM.players"].players()[2]
same(match:teleport(player, "roof"), true)
same(friend.controller.Pawn.at.X, 3000)
same(friend.controller.Pawn.at.Z, 95) -- the feet are on the marker
same(friend.controller.yaw, 45)
same(match:teleport(player, "nope"), false)
fails("needs a player", match.teleport, match, "Friend", "roof")
same(match:teleport({ name = "Gone" }, "roof"), false)

same(running[1], true)
same(match:zone("set", false), true)
same(running[1], nil)
same(running[2], true)
same(match:zone("set", false), true)
same(match:zone("set", true), true)
same(running[1], true)
same(match:zone("nope", true), false)
fails("a zone has a name", match.zone, match, nil, true)

-- A guest who comes later gets everything as it is.
sent = {}
topics["my-mod/ready"]("built", friend.controller)
same(table.concat(sent, ","), "my-mod/things Lamp,exit;,my-mod/moves first,my-mod/moves second,my-mod/characters third")

local old = match
world.GetAddress = function() return 8 end
same(old:is_gate_open("exit"), false)
same(old:teleport(player, "roof"), false)
same(old:zone("set", false), false)

-- The guest -----------------------------------------------------------------------

begin("guest")
same(match.role, "guest")
topics["my-mod/things"]("Lamp,exit;")
same(match:is_gate_open("exit"), true)
same(match.built.gates.Lamp[1].hidden, true)
same(match:show("Lamp"), false)
same(match:move("lift", {}), false)
same(match:stop("lift"), false)
topics["my-mod/moves"]("there")
topics["my-mod/characters"]("waves")
same(moved[2], "waves")
same(match:animate("Joe", "/Game/Z/Wave"), false)
same(moved[1], "there")
same(match:teleport(player, "roof"), false)
same(match:zone("set", false), false)
topics["my-mod/event"]("crossed")
same(heard[1], "crossed nobody") -- only the host knows who it was
topics["my-mod/things"](";")
same(match.built.gates.Lamp[1].hidden, false)

for _, text in ipairs(printed) do if tostring(text):find("rror") then error(text) end end
real_print("map match: ok")

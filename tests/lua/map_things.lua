-- Gates, buttons, doors and weapon boxes of exported maps, with a small game. Run from the
-- repository: lua tests/lua/map_things.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

local real_print = print
function print() end
package.loaded.UEHelpers = {}
package.loaded["BDSM.map_loader"] = { place = function(place) return place end,
    ride = function(_, gate, anchor) anchor.gate = gate end,
    join_gate = function(map, gate, sign) table.insert(map.gates[gate], sign) end }
function FText(text) return text end
local prompts = {}
package.loaded["BDSM.prompts"] = { prompt = function(_, options)
    local prompt = { options = options, close = function(self) self.closed = true end,
        open = function(self) self.closed = nil end, set_text = function(self, text) self.text = text end }
    prompts[#prompts + 1] = prompt
    return prompt
end }
function LoadAsset() end
function StaticFindObject(path) return { path = path, IsValid = function() return true end } end
local spawned, last = {}, nil
local world = { SpawnActor = function(_, class, _, rotation)
    spawned[#spawned + 1] = class.path:match("[^.]+$") .. " " .. rotation.Yaw
    last = { IsValid = function() return true end, K2_GetActorLocation = function(self) return self.at end }
    if class.path:find("TextRenderActor") then
        local function nothing() end
        last.K2_SetActorRotation = function(self, turn) self.turn = turn end
        last.TextRender = { IsValid = function() return true end, SetMobility = nothing, SetHorizontalAlignment = nothing,
            SetVerticalAlignment = nothing, SetWorldSize = function(self, size) self.size = size end,
            SetTextRenderColor = function(self, colour) self.colour = colour end, K2_SetText = function(self, text) self.text = text end }
    end
    return last
end }
local function actor()
    return { IsValid = function() return true end, SetActorHiddenInGame = function(self, hidden) self.hidden = hidden end,
        SetActorEnableCollision = function(self, on) self.solid = on end }
end
local function pawn(x)
    return { IsValid = function() return true end, K2_GetActorLocation = function() return { X = x, Y = 0, Z = 0 } end }
end

local map_things = require("BDSM.map_things")
local HERE = { X = 0, Y = 0, Z = 0 }
local function new_map()
    return { texts = {}, gates = { exit = { actor(), actor() }, cage = { actor() } }, doors = { { place = HERE, yaw = 90 } },
        boxes = { { place = HERE, yaw = 0, loadout = false }, { place = HERE, yaw = 5, loadout = true } },
        buttons = { { event = "a", text = "A", place = HERE, once = true }, { event = "b", text = "B", place = HERE, once = false } } }
end

-- The host.
local fired, changes, pressed = {}, 0, {}
local map = new_map()
local host = map_things.start(world, map, true, {
    fire = function(button) fired[#fired + 1] = button.event end,
    changed = function() changes = changes + 1 end,
    pressed = function(index) pressed[#pressed + 1] = index end,
})
same(table.concat(spawned, ","), "BP_Door_C 90,BP_WeaponsBox_C 0,BP_WeaponsBoxLoadout_C 5,StaticMeshActor 0,StaticMeshActor 0")
same(prompts[2].options.text, "B")
prompts[2].options.on_use()
same(pressed[1], 2)
same(host:state(), ";")
same(host:set_gate("exit", true), true)
same(map.gates.exit[2].hidden, true)
same(map.gates.exit[2].solid, false)
same(map.gates.cage[1].hidden, nil)
same(host:set_gate("exit", true), true)
same(changes, 1) -- nothing new
same(host:set_gate("nope", true), false)
host:press(1, pawn(501)) -- too far away
host:press(3, pawn(0))
host:press(1, nil)
same(#fired, 0)
host:press(1, pawn(200))
host:press(1, pawn(200))
host:press(2, pawn(200))
host:press(2, pawn(200))
same(table.concat(fired, ","), "a,b,b")
same(prompts[1].closed, true)
same(prompts[2].closed, nil)
same(host:state(), "exit;1")

-- A guest who comes later.
spawned, prompts = {}, {}
local copy = new_map()
local guest = map_things.start(world, copy, false, { pressed = function() end })
same(table.concat(spawned, ","), "StaticMeshActor 0,StaticMeshActor 0")
guest:apply(host:state())
same(copy.gates.exit[1].hidden, true)
same(copy.gates.cage[1].hidden, nil)
same(prompts[1].closed, true)
guest:apply("nonsense")
guest:apply("nope;99")
same(copy.gates.exit[1].hidden, false)
host:set_gate("exit", false)
same(host:state(), ";1")

-- Buttons that a mod locks and gives other texts.
spawned, prompts, changes, fired = {}, {}, 0, {}
map = new_map()
host = map_things.start(world, map, true, { fire = function(button) fired[#fired + 1] = button.event end,
    changed = function() changes = changes + 1 end, pressed = function() end })
same(host:lock_button("b", true), true)
same(host:lock_button("b", true), true)
same(host:lock_button("nope", true), false)
same(changes, 1)
same(prompts[2].closed, true)
host:press(2, pawn(0))
same(#fired, 0)
same(host:set_button_text("b", "START; 2"), true)
same(prompts[2].text, "START; 2")
host:press(1, pawn(0))
same(host:state(), ";1\n2;1;START; 2")
prompts = {}
guest = map_things.start(world, new_map(), false, { pressed = function() end })
guest:apply(host:state())
same(prompts[1].closed, true)
same(prompts[2].closed, true)
same(prompts[2].text, "START; 2")
-- One that works once works again.
host:lock_button("a", false)
host:lock_button("b", false)
host:set_button_text("b", "B")
same(host:state(), ";")
guest:apply(host:state())
same(prompts[1].closed, nil)
same(prompts[2].closed, nil)
same(prompts[2].text, "B")
host:press(1, pawn(0))
same(table.concat(fired, ","), "a,a")

-- A button that moves: it counts where it is now.
fired = {}
map = new_map()
map.buttons = { { event = "go", text = "GO", place = HERE, once = false, gate = "cage" } }
host = map_things.start(world, map, true, { fire = function(button) fired[#fired + 1] = button.event end,
    changed = function() end, pressed = function() end })
same(last.gate, "cage")
last.at = { X = 4000, Y = 0, Z = 0 }
host:press(1, pawn(0))
same(#fired, 0)
host:press(1, pawn(4100))
same(#fired, 1)
real_print("map things: ok")

-- Texts, for all players and for those who come later.
local function sign_map()
    map = new_map()
    map.texts = { { name = "wave", text = "GET READY", place = HERE, rotation = { Yaw = 90 }, size = 20, gate = "cage",
        colour = { R = 1.0, G = 0.5, B = 0.0 } } }
    return map
end
changes = 0
host = map_things.start(world, sign_map(), true, { fire = function() end, changed = function() changes = changes + 1 end,
    pressed = function() end })
local sign = last.TextRender
same(sign.text, "GET READY")
same(sign.size, 20)
same(sign.colour.G, 128)
same(last.turn.Yaw, 90)
same(map.gates.cage[2], last)
same(host:set_text("wave", "WAVE 3; 1"), true)
same(host:set_text("wave", "WAVE 3; 1"), true)
same(host:set_text("nope", "WAVE 3"), false)
same(changes, 1)
same(sign.text, "WAVE 3; 1")
host:lock_button("b", true)
same(host:state(), ";\n2;1;\nt1;WAVE 3; 1")
guest = map_things.start(world, sign_map(), false, { pressed = function() end })
sign = last.TextRender
guest:apply(host:state())
same(sign.text, "WAVE 3; 1")
guest:apply(";")
same(sign.text, "GET READY")

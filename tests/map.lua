-- Looks at the exported map of the test level Nodes, with BDSM's own reader: unreal/check.sh makes it.
-- Run from the repository: lua tests/map.lua <folder of BDSM's branch main> <folder of the map>
package.path = arg[1] .. "/lua/shared/?.lua;" .. package.path
local map = require("BDSM.map_file").read(assert(io.open(arg[2] .. "/map.json")):read("a"))
local wrong = 0
local function check(what, value, wanted)
    if value == wanted then return end
    wrong = wrong + 1
    print(("%s\n  Wanted: %s\n  Found:  %s"):format(what, wanted, value))
end
local function place(at) return at and ("%g %g %g"):format(at.X, at.Y, at.Z) end

check("the platform's pivot", place(map.pivots.Platform and map.pivots.Platform.place), "-1575 1000 100")
check("the gate's pivot", place(map.pivots.east and map.pivots.east.place), "850 0 150")
check("the trigger", map.triggers[1].left, "crossed.left")
check("the panel only hides", map.pivots.Panel, nil)
check("the platform", map.gate_of.platform, "Platform")
check("the lamp on the platform", map.gate_of.nocol_lamp, "Platform")
check("the ramp, which a sequence moves", map.gate_of.ramp, "Ramp")
check("the floor", map.gate_of.floor, nil)
for _, light in ipairs(map.lights) do check("the light " .. light.type, light.gate, light.type == "point" and "Platform" or light.type == "directional" and "Sun" or nil) end
-- The ramp goes up 2 m in two seconds, then turns by 90 degrees in two more.
local bridge = map.sequences.Bridge
check("the sequence", bridge and ("%g seconds, %d track, %s"):format(bridge.seconds, #bridge.tracks, bridge.tracks[1].gate), "4 seconds, 1 track, Ramp")
if bridge then
    local function spot(key) return ("%g: %.0f %.0f %.0f, %.0f %.0f %.0f"):format(key.time, key.X, key.Y, key.Z, key.Pitch, key.Yaw, key.Roll):gsub("%-0", "0") end
    local keys = bridge.tracks[1].keys
    check("the number of its keys", #keys, 3)
    check("its start", spot(keys[1]), "0: 0 0 0, 0 0 0")
    check("its middle", spot(keys[2]), "2: 0 0 200, 0 0 0")
    check("its end", spot(keys[#keys]), "4: 0 0 200, 0 90 0")
end
local buttons = {}
for _, button in ipairs(map.buttons) do buttons[button.event] = button end
check("the button on the platform", buttons.cabin and buttons.cabin.gate, "Platform")
check("a button that stays", buttons.move and buttons.move.gate, nil)
local sign = map.texts[1]
check("the text", sign and ("%s %s %g %.1f %.1f %.1f %g %s"):format(sign.name, sign.text, sign.size, sign.colour.R, sign.colour.G, sign.colour.B, sign.rotation.Yaw, sign.gate),
    "sign WAVE 0 20 1.0 0.6 0.2 90 Platform")
local row = {}
for _, one in ipairs(map.assets) do row[#row + 1] = one.asset:match("%.(.*)") .. " " .. place(one.place):gsub("%-0", "0") end
check("the meshes of Repeat", table.concat(row, ", "), "SM_Tile 0 5000 0, SM_Tile 0 5200 0, SM_Tile 0 5400 0, SM_Tile -50 5000 0, SM_Tile -50 5200 0, SM_Tile -50 5400 0")
local guard = map.characters.Guard
check("the character", guard and ("%s %s %s %s"):format(guard.mesh, guard.animation, guard.gate, place(guard.place)),
    "/Game/C/SK_Guard.SK_Guard /Game/C/A_Idle.A_Idle Platform -1575 1000 200")
print(wrong == 0 and "The map of Nodes is right" or wrong .. " mistakes in the map of Nodes")
os.exit(wrong == 0)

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
check("the ramp", map.gate_of.ramp, nil)
for _, light in ipairs(map.lights) do check("the light " .. light.type, light.gate, light.type == "point" and "Platform" or light.type == "directional" and "Sun" or nil) end
print(wrong == 0 and "The map of Nodes is right" or wrong .. " mistakes in the map of Nodes")
os.exit(wrong == 0)

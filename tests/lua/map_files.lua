-- The files of exported maps, also broken ones. Run from the repository:
-- lua tests/lua/map_files.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path
local glb, map_file = require("BDSM.glb"), require("BDSM.map_file")

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function fails(part, run, ...)
    local ok, problem = pcall(run, ...)
    if ok then error("wanted a failure: " .. part, 2) end
    if not tostring(problem):find(part, 1, true) then error(tostring(problem) .. "\nwanted: " .. part, 2) end
end

-- map.json ---------------------------------------------------------------------

local START = '"starts":[{"place":[0,0,0]}]'
local function read(more) return map_file.read('{"format":1,' .. START .. (more and "," .. more or "") .. "}") end
local map = read([=["hide_base":false,
    "zones":[{"name":"main","place":[10,0,0],"size":[100,100,100],"spawns":[[60,0,0],[-40,50,-50]]}],
    "walkable":[{"place":[0,0,0],"size":[5,5,5]}],
    "lights":[{"type":"spot","place":[1,2,3],"rotation":[-90,0,0],"colour":[1,0.5,0],"intensity":10,"radius":500,"outer":30,"gate":"lamp"},
        {"type":"sky","intensity":1}],
    "markers":[{"name":"desk","place":[1,2,3],"yaw":90}],
    "assets":[{"asset":"/Game/Some-Folder/SM_Chair","place":[1,2,3],"rotation":[10,20,30],"scale":[1,-1,2],"solid":false,"gate":"cage"},
        {"asset":"/Game/SM_Desk","place":[0,0,0]}],
    "materials":[{"name":"M_Wall","asset":"/Game/M/MI_Brick"}],
    "gates":[{"name":"exit","pieces":["Gate_1","COL_Gate"],"pivot":[1,2,3]}],
    "buttons":[{"event":"power","text":"TURN ON","place":[0,0,0],"opens":"exit"}],
    "texts":[{"name":"sign","text":"WAVE 1","place":[1,2,3],"rotation":[0,90,0],"size":20,"colour":[1,0,0.5],"gate":"cage"},{"name":"b","text":"B","place":[0,0,0]}],
    "doors":[{"place":[1,2,3],"yaw":90}],
    "boxes":[{"place":[1,2,3]},{"place":[1,2,3],"loadout":true}],
    "triggers":[{"event":"power.on","place":[0,0,0],"size":[1,1,1],"once":false,"left":"power.off"}],
    "characters":[{"name":"Joe","mesh":"/Game/Z/Joe","animation":"/Game/Z/Idle","place":[1,2,3],"rotation":[0,90,0],"gate":"cage"}],
    "sequences":[{"name":"swing","seconds":2,"tracks":[{"gate":"exit","keys":[[0,0,0,0,0,0,0],[2,0,0,0,0,90,0]]}]}]]=])
same(map.sequences.swing.tracks[1].keys[2].Yaw, 90.0)
same(#map.gates.lamp, 0)
same(map.triggers[1].left, "power.off")
same(map.characters.Joe.mesh, "/Game/Z/Joe.Joe")
same(map.characters.Joe.loop, true)
same(map.assets[1].asset, "/Game/Some-Folder/SM_Chair.SM_Chair")
same(map.assets[1].rotation.Roll, 30.0)
same(map.assets[1].scale.Y, -1.0)
same(map.assets[1].solid, false)
same(map.assets[2].solid, true)
same(map.assets[2].scale.Z, 1.0)
same(map.gate_of.col_gate, "exit")
same(map.number_of.col_gate, 2)
same(map.pivots.exit.place.Z, 3.0)
same(map.pivots.cage, nil)
same(#map.gates.exit, 0)
same(#map.gates.cage, 0)
same(map.buttons[1].opens, "exit")
same(map.buttons[1].once, true)
same(map.texts[1].rotation.Yaw, 90.0)
same(map.texts[1].colour.B, 0.5)
same(map.texts[1].gate, "cage")
same(map.texts[2].size, 30.0)
same(map.doors[1].yaw, 90.0)
same(map.boxes[1].loadout, false)
same(map.boxes[2].loadout, true)
same(map.materials.m_wall, "/Game/M/MI_Brick.MI_Brick")
same(map.hide_base, false)
same(map.zones[1].spawns[1].X, 60.0)
same(map.lights[1].rotation.Pitch, -90.0)
same(map.lights[1].colour.G, 0.5)
same(map.lights[1].outer, 30.0)
same(map.lights[2].shadows, true)
same(map.markers.desk.yaw, 90.0)
same(map.triggers[1].once, false)
same(map.starts[1].yaw, 0.0)
same(read().hide_base, true)

fails("not valid JSON", map_file.read, "{")
fails("must have an object", map_file.read, "1")
fails("format must be 1", map_file.read, "{" .. START .. "}")
fails("a newer version of BDSM", map_file.read, '{"format":2,' .. START .. "}")
fails("at least one place for players", map_file.read, '{"format":1}')
fails("starts must be a list", map_file.read, '{"format":1,"starts":{"a":1}}')
fails("starts[1].place must be a list of three", map_file.read, '{"format":1,"starts":[{"place":[1,2]}]}')
fails("starts[1].place must be a number", map_file.read, '{"format":1,"starts":[{"place":[1,2,1e9]}]}')
fails("starts[1].place must be a number", map_file.read, '{"format":1,"starts":[{"place":[1,2,"x"]}]}')
for part, text in pairs({
    ["hide_base must be true or false"] = '"hide_base":1',
    ["zones[1].spawns[1] is outside"] = '"zones":[{"name":"a","place":[0,0,0],"size":[10,10,10],"spawns":[[6,0,0]]}]',
    ["zones[1].spawns must be a list"] = '"zones":[{"name":"a","place":[0,0,0],"size":[10,10,10]}]',
    ["zones[1].size must be a number"] = '"zones":[{"name":"a","place":[0,0,0],"size":[10,0,10],"spawns":[[0,0,0]]}]',
    ["zones[1].name can have"] = '"zones":[{"name":"a b","place":[0,0,0],"size":[1,1,1],"spawns":[[0,0,0]]}]',
    ["two entries with the name 'a'"] = '"markers":[{"name":"a","place":[0,0,0]},{"name":"a","place":[0,0,0]}]',
    ["lights[1].type must be"] = '"lights":[{"type":"laser","intensity":1}]',
    ["lights[1].radius must be"] = '"lights":[{"type":"point","intensity":1}]',
    ["only one sky"] = '"lights":[{"type":"sky","intensity":1},{"type":"sky","intensity":1}]',
    ["assets[1].asset must be a path"] = '"assets":[{"asset":"/Engine/BasicShapes/Cube","place":[0,0,0]}]',
    ["assets[2].asset must be a path"] = '"assets":[{"asset":"/Game/A","place":[0,0,0]},{"asset":"/Game/../A","place":[0,0,0]}]',
    ["assets[1].scale can't be 0"] = '"assets":[{"asset":"/Game/A","place":[0,0,0],"scale":[1,0,1]}]',
    ["assets[1].scale must be a number"] = '"assets":[{"asset":"/Game/A","place":[0,0,0],"scale":[1,1,101]}]',
    ["materials[1].name must be"] = '"materials":[{"asset":"/Game/A"}]',
    ["materials[1].asset must be a path"] = '"materials":[{"name":"a","asset":"/Game/A.A"}]',
    ["there is no gate 'a'"] = '"buttons":[{"event":"x","text":"x","place":[0,0,0],"opens":"a"}]',
    ["triggers[1].opens: there is no gate"] = '"triggers":[{"event":"x","place":[0,0,0],"size":[1,1,1],"opens":"a"}]',
    ["buttons[1].text must have"] = '"buttons":[{"event":"x","text":" ","place":[0,0,0]}]',
    ["texts[1].text must have"] = '"texts":[{"name":"x","text":"a\\nb","place":[0,0,0]}]',
    ["texts[1].size must be a number"] = '"texts":[{"name":"x","text":"a","place":[0,0,0],"size":0}]',
    ["texts has two entries"] = '"texts":[{"name":"x","text":"a","place":[0,0,0]},{"name":"x","text":"b","place":[0,0,0]}]',
    ["gates[1].pieces must be a list"] = '"gates":[{"name":"a","pieces":5}]',
    ["gates[1].pivot must be a list"] = '"gates":[{"name":"a","pivot":5}]',
    ["characters[1].mesh must be a path"] = '"characters":[{"name":"a","mesh":"Joe","place":[0,0,0]}]',
    ["characters has two entries"] = '"characters":[{"name":"a","mesh":"/Game/A","place":[0,0,0]},{"name":"a","mesh":"/Game/A","place":[0,0,0]}]',
    ["which is no gate with a pivot"] = '"gates":[{"name":"a"}],"sequences":[{"name":"s","seconds":1,"tracks":[{"gate":"a","keys":[[0,0,0,0,0,0,0]]}]}]',
    ["keys[2][1] must be a number from 1"] = '"sequences":[{"name":"s","seconds":1,"tracks":[{"gate":"a","keys":[[1,0,0,0,0,0,0],[0,0,0,0,0,0,0]]}]}]',
    ["must be a list of seven numbers"] = '"sequences":[{"name":"s","seconds":1,"tracks":[{"gate":"a","keys":[[1,0,0]]}]}]',
    ["sequences[1].tracks must be a list"] = '"sequences":[{"name":"s","seconds":1}]',
    ["buttons[1].gate: 'a' is no gate with a pivot"] = '"gates":[{"name":"a"}],"buttons":[{"event":"x","text":"x","place":[0,0,0],"gate":"a"}]',
    ["gates[1].pieces must have names"] = '"gates":[{"name":"a","pieces":[5]}]',
    ["gates has two entries"] = '"gates":[{"name":"a"},{"name":"a"}]',
    ["triggers[1] must be an object"] = '"triggers":[5]',
    ["triggers[1].event can have"] = '"triggers":[{"event":"a\\nb","place":[0,0,0],"size":[1,1,1]}]',
}) do fails(part, read, text) end
for _, path in ipairs({ "/Game/", "/Game//A", "/Game/A/", "/Game/A B", "Game/A" }) do
    fails("must be a path", read, ('"assets":[{"asset":"%s","place":[0,0,0]}]'):format(path))
end
do
    local many = {}
    for index = 1, 51 do many[index] = ('{"name":"g%d"}'):format(index) end
    fails("more than 50 gates", read, '"gates":[' .. table.concat(many, ",") .. "]")
end
fails("more than 100 entries", read, '"doors":[' .. ("1,"):rep(100) .. "1]")
fails("more than 5000 entries", read, '"assets":[' .. ("1,"):rep(5000) .. "1]")
fails("more than 1000 entries", read, '"markers":[' .. ("1,"):rep(1000) .. "1]")

same(read('"gates":[{"name":"a","pivot":[0,0,0]}],"buttons":[{"event":"x","text":"x","place":[0,0,0],"gate":"a"}]').buttons[1].gate, "a")

-- map.glb ------------------------------------------------------------------------

-- An open file with these contents.
local function opened(bytes)
    local at = 0
    return {
        seek = function(_, where) at = where == "end" and #bytes or 0 return at end,
        read = function(_, count) local part = bytes:sub(at + 1, at + count) at = at + #part return part end,
    }
end
local function model(text)
    text = text .. (" "):rep(-#text % 4)
    return "glTF" .. string.pack("<I4I4I4I4", 2, 20 + #text, #text, 0x4E4F534A) .. text
end
local function described(nodes, more)
    return model([[{"scenes":[{"nodes":[0]}],"nodes":]] .. nodes .. [[,"accessors":[{"count":36},{"count":3000000}],
        "meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":0},{"attributes":{"POSITION":0}}]},
        {"primitives":[{"indices":1}]}] ]] .. (more or "") .. "}")
end
local function check(bytes) return map_file.check_model(opened(bytes)) end
local found = check(described('[{"name":"a","mesh":0,"children":[1,2]},{"name":"b","mesh":0},{"name":"empty"}]'))
same(found.pieces, 2)
same(found.triangles, 48)
fails("not a .glb file", check, "nonsense that is long enough")
fails("not a .glb file", check, "")
fails("incomplete", check, model("{}"):sub(1, -2))
fails("the name 'A'", check, described('[{"name":"a","mesh":0,"children":[1]},{"name":"A","mesh":0}]'))
fails("a piece has no name", check, described('[{"mesh":0}]'))
fails("nested in a wrong way", check, described('[{"name":"a","children":[0]}]'))
fails("no valid part", check, described('[{"name":"a","children":[7]}]'))
fails("no valid mesh", check, described('[{"name":"a","mesh":9}]'))
fails("the file has no geometry", check, described('[{"name":"a"}]'))
fails("more than 2000000 triangles", check, described('[{"name":"a","mesh":1,"children":[1,2]},{"name":"b","mesh":1},{"name":"c","mesh":1}]'))
fails("KHR_draco", check, described('[{"name":"a","mesh":0}]', ',"extensionsRequired":["KHR_draco_mesh_compression"]'))
map_file.MAX_BYTES = 10
fails("larger than", check, described('[{"name":"a","mesh":0}]'))
same(type(glb.read), "function")

print("map files: ok")

-- Models, sounds and notices for mods, with stand-ins for UE4SS and the game. Run from the
-- repository: lua tests/lua/media.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function near(actual, expected)
    if math.abs(actual - expected) > 1e-4 then error(("expected %s, got %s"):format(expected, actual), 2) end
end
local function fails(part, run, ...)
    local ok, problem = pcall(run, ...)
    if ok then error("wanted a failure: " .. part, 2) end
    if not tostring(problem):find(part, 1, true) then error(tostring(problem) .. "\nwanted: " .. part, 2) end
end

-- JSON -------------------------------------------------------------------------

local json = require("BDSM.json")
local value = json.read(' { "a" : [1, -2.5e1, true, false], "b\\n\\"\\u00e9\\ud83d\\ude00": {}, "c": null, "d": "" } ')
same(value.a[1], 1)
same(value.a[2], -25.0)
same(value.a[3], true)
same(value.a[4], false)
same(type(value['b\n"é😀']), "table")
same(value.c, nil)
same(value.d, "")
for _, bad in ipairs({ "", "{", "[1,]", "[1 2]", '{"a"}', '{"a":}', "{a:1}", '"x', "tru", "1 2", "[1]]", "--1", '"\\x"', ("["):rep(200) }) do
    fails("not valid JSON", json.read, bad)
end

-- .glb files -------------------------------------------------------------------

local glb = require("BDSM.glb")
local function pack_glb(description, data)
    description = description .. (" "):rep(-#description % 4)
    data = data .. ("\0"):rep(-#data % 4)
    local body = string.pack("<I4I4", #description, 0x4E4F534A) .. description .. string.pack("<I4I4", #data, 0x004E4942) .. data
    return "glTF" .. string.pack("<I4I4", 2, 12 + #body) .. body
end
-- One triangle in the ground plane that looks up: counter-clockwise as seen from above.
local points = string.pack("<fffffffff", 0, 0, 0, 0, 0, 1, 1, 0, 0)
local upright = string.pack("<fffffffff", 0, 1, 0, 0, 1, 0, 0, 1, 0)
local flat = string.pack("<BBBBBB", 0, 0, 255, 0, 0, 255) .. "\0\0"
local corners = string.pack("<I2I2I2", 0, 1, 2)
local data = points .. upright .. flat .. corners
local NODE = '{"mesh":0}'
local function triangle(change)
    local text = [[{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[NODE],
"meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2},"indices":3,"material":0}]}],
"materials":[{"name":"paint","pbrMetallicRoughness":{"baseColorFactor":[0.5,0.25,0,1],"roughnessFactor":0.3}}],
"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5126,"count":3,"type":"VEC3"},
{"bufferView":2,"componentType":5121,"normalized":true,"count":3,"type":"VEC2"},{"bufferView":3,"componentType":5123,"count":3,"type":"SCALAR"}],
"bufferViews":[{"buffer":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":36},{"buffer":0,"byteOffset":72,"byteLength":6},
{"buffer":0,"byteOffset":80,"byteLength":6}],"buffers":[{"byteLength":86}]}]]
    text = change and change(text) or text
    return pack_glb((text:gsub("NODE", NODE)), data)
end
local function plain(from, to)
    return function(text)
        local first, last = text:find(from, 1, true)
        assert(first, from)
        return text:sub(1, first - 1) .. to .. text:sub(last + 1)
    end
end
local function read(bytes) return glb.read(bytes, function() end) end
-- The engine wants triangles whose direction is opposite to the normal.
local function direction(model, index)
    local t = model.triangles[index]
    local a, b, c = model.vertices[t[1] + 1], model.vertices[t[2] + 1], model.vertices[t[3] + 1]
    local ux, uy, uz, vx, vy, vz = b.X - a.X, b.Y - a.Y, b.Z - a.Z, c.X - a.X, c.Y - a.Y, c.Z - a.Z
    local n = t.normal or model.normals[t[1] + 1]
    return (uy * vz - uz * vy) * n.X + (uz * vx - ux * vz) * n.Y + (ux * vy - uy * vx) * n.Z
end

local model = read(triangle())
same(#model.vertices, 3)
near(model.vertices[2].Y, 100) -- metres along Z
near(model.vertices[3].X, 100)
near(model.normals[1].Z, 1) -- up
near(model.uvs[2].X, 1)
near(model.uvs[3].Y, 1)
same(model.triangles[1][2], 1)
same(model.slots[1].name, "paint")
near(model.slots[1].colour.G, 0.25)
near(model.slots[1].roughness, 0.3)
near(model.high.X, 100)
near(model.low.Z, 0)
assert(direction(model, 1) < 0)

-- Moved, turned, scaled, mirrored and nested parts.
NODE = '{"mesh":0,"translation":[1,2,3],"scale":[2,2,2]}'
model = read(triangle())
near(model.vertices[1].X, 100)
near(model.vertices[1].Y, 300)
near(model.vertices[1].Z, 200)
near(model.vertices[3].X, 300)
NODE = '{"mesh":0,"scale":[-1,1,1]}'
model = read(triangle())
near(model.vertices[3].X, -100)
near(model.normals[1].Z, 1)
assert(direction(model, 1) < 0)
local quarter = math.sqrt(0.5)
NODE = ('{"children":[1],"translation":[0,1,0]},{"mesh":0,"rotation":[%.9f,0,0,%.9f]}'):format(quarter, quarter)
model = read(triangle()) -- a quarter turn around X: up becomes Z, which is the game's Y
near(model.normals[1].Y, 1)
near(model.vertices[2].Z, 0) -- 1 m up, and then 1 m down
assert(direction(model, 1) < 0)
NODE = '{"mesh":0,"matrix":[1,0,0,0, 0,1,0,0, 0,0,1,0, 5,0,0,1]}'
near(read(triangle()).vertices[1].X, 500)
NODE = '{"mesh":0}'

-- Without normals, texture places, indices or a material.
model = read(triangle(function(text)
    text = plain(',"NORMAL":1,"TEXCOORD_0":2', "")(text)
    return plain(',"indices":3,"material":0', "")(text)
end))
near(model.triangles[1].normal.Z, 1)
same(model.uvs[1].X, 0)
same(model.slots[1].name, "slot0")
assert(direction(model, 1) < 0)

-- What it can't read has a clear text, whatever is wrong with the file.
fails("not a .glb", read, "")
fails("not a .glb", read, ("x"):rep(100))
fails("incomplete", read, triangle():sub(1, -9))
fails("only glTF 2.0", read, "glTF" .. string.pack("<I4I4", 1, 20) .. ("\0"):rep(8))
fails("not valid JSON", read, pack_glb("{", data))
for from, to in pairs({
    ['"scenes":[{"nodes":[0]}]'] = '"scenes":[]', ['"nodes":[0]'] = '"nodes":[7]', ['"POSITION":0'] = '"POSITION":9',
    ['"count":3,"type":"SCALAR"'] = '"count":999,"type":"SCALAR"', ['"byteOffset":80'] = '"byteOffset":8000',
    ['"componentType":5123'] = '"componentType":5122', ['"asset"'] = '"extensionsRequired":["KHR_draco_mesh_compression"],"asset"',
    ['"count":3,"type":"VEC3"},{"bufferView":1'] = '"count":2,"type":"VEC3"},{"bufferView":1',
    ['"indices":3'] = '"indices":3,"mode":1', ['{"buffer":0,"byteLength":36}'] = '{"buffer":1,"byteLength":36}',
}) do
    local ok, problem = pcall(read, triangle(plain(from, to)))
    same(ok, false)
    assert(not problem:find("%.lua:"), problem)
end
NODE = '{"mesh":0,"children":[0]}'
fails("nested too deeply", read, triangle())
NODE = '{"mesh":0,"translation":[1e30,0,0]}'
fails("too far away", read, triangle())
NODE = '{"mesh":0}'
local most = glb.MAX_VERTICES
glb.MAX_VERTICES = 2
fails("more than 2 points", read, triangle())
glb.MAX_VERTICES = most
data = data:sub(1, 80) .. string.pack("<I2I2I2", 0, 1, 3)
fails("a point that doesn't exist", read, triangle())
data = data:sub(1, 80) .. corners

-- UE4SS and the game -------------------------------------------------------------

local real_print, printed = print, {}
function print(text) printed[#printed + 1] = text end
local shared, loops, later, handles = {}, {}, {}, 0
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, content) shared[name] = content end,
}
function LoopInGameThreadWithDelay(_, run)
    handles = handles + 1
    loops[#loops + 1] = { run = run, handle = handles }
    return handles
end
function CancelDelayedAction(handle)
    for index, loop in ipairs(loops) do if loop.handle == handle then table.remove(loops, index) end end
end
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
function FName(text) return text end
function FText(text) return text end
local function tick(times)
    for _ = 1, times or 1 do
        for index = #loops, 1, -1 do loops[index].run() end
        local waiting = later
        later = {}
        for _, run in ipairs(waiting) do run() end
    end
end
local time = 0
os.clock = function() return time end

-- Notes every call, and answers with what `answers` has for it.
local calls = {}
local function object(answers)
    local own = { gone = false, Font = {} }
    own.IsValid = function() return not own.gone end
    own.GetAddress = function() return own end
    for name, answer in pairs(answers or {}) do own[name] = answer end
    return setmetatable(own, { __index = function(_, name)
        if not name:find("^%u") then return nil end
        return function(_, ...)
            calls[#calls + 1] = { name, ... }
            own["last" .. name] = (...)
        end
    end })
end
local function count(name)
    local number = 0
    for _, call in ipairs(calls) do if call[1] == name then number = number + 1 end end
    return number
end
local materials = object({ CreateDynamicMaterialInstance = function() return object() end })
local triangles
function StaticFindObject(path)
    if path:find("KismetMaterialLibrary", 1, true) then return materials end
    if path:find("WidgetBlueprintLibrary", 1, true) then return object({ Create = function() return object({ WidgetTree = object() }) end }) end
    return object({ path = path })
end
function CreateInvalidObject() return object({ gone = true }) end
function FindFirstOf() return object() end
local controller
package.loaded.UEHelpers = { GetPlayerController = function() return controller or object({ gone = true }) end }

-- Models -----------------------------------------------------------------------

local folder = os.tmpname()
local function save(bytes)
    local file = assert(io.open(folder, "wb"))
    file:write(bytes)
    file:close()
end
save(triangle())
-- The engine makes a mesh part of the component that got it last.
local sticks = false
local function takes_over(self, mesh)
    self.mesh = mesh
    if not sticks then mesh.outer = self end
end
function StaticConstructObject(class, outer, _, _, internal)
    return object({ class = class.path, outer = outer, internal = internal,
        GetTriangleCount = function() return triangles or count("AddTriangleToMesh") end,
        GetOuter = function(self) return self.outer end, SetDynamicMesh = takes_over })
end
local models = require("BDSM.models")
local got, problem, answers = nil, nil, 0
local function done(result, text) got, problem, answers = result, text, answers + 1 end
models.model(folder, done)
models.model(folder, done)
same(answers, 0)
tick(3)
same(answers, 2) -- read once for both
same(#loops, 0) -- nothing goes on
same(count("AddVertexToMesh"), 3)
same(count("AddTriangleToMesh"), 1)
same(calls[#calls][1], "SetMeshTriangleNormals")
same(calls[#calls][6], false) -- the engine hears of the last one
same(got:slot("paint"), 0)
same(got:slot("nothing"), nil)
models.model(folder, done)
tick()
same(answers, 3)
same(count("AddVertexToMesh"), 3)
same(got.holder.class, "/Script/GeometryFramework.DynamicMeshComponent")
same(got.holder.internal, 0x40000000) -- stays when the map changes
same(got.mesh.internal, 0x40000000)
same(got.mesh.outer, got.holder) -- before its first use, too

local parts = {}
local actor = object({ AddComponentByClass = function(_, class, _, place)
    local part = object({ class = class.path, at = place, SetDynamicMesh = takes_over })
    parts[#parts + 1] = part
    return part
end })
local component, box = got:add(actor, { place = { X = 10 }, turned = 90, scale = 2, solid = true })
same(component, parts[1])
same(component.at.Translation.X, 10)
same(component.at.Scale3D.X, 2)
near(component.at.Rotation.Z, quarter)
same(component.mesh, got.mesh)
same(got.mesh.outer, got.holder) -- not a part of the map
same(box.class, "/Script/Engine.BoxComponent")
near(box.at.Translation.X, 10 - 100) -- the middle of the triangle, turned by a quarter
near(box.at.Translation.Y, 100)
near(box.lastSetBoxExtent.X, 100)
same(select(2, got:add(actor)), nil)
same(parts[#parts].mesh, got.mesh)
same(got.mesh.outer, got.holder) -- after each use
fails("needs an actor", got.add, got, object({ gone = true }))
sticks, got.mesh.outer = true, object()
fails("could not share the model", got.add, got, actor)
sticks = false

-- The work stops when the frame's time is over.
os.remove(folder)
local slow = folder .. "-slow"
folder = slow
save(triangle())
local step = 0
os.clock = function()
    step = step + 1
    return step
end
models.model(folder, done)
tick(2)
same(answers, 3)
tick(10)
same(answers, 4)
os.clock = function() return time end

-- A broken or missing file is reported, and can be tried again.
os.remove(folder)
folder = slow .. "-bad"
models.model(folder, done)
tick()
same(got, nil)
same(problem, "the file can't be opened")
save("nonsense, but long enough")
models.model(folder, done)
tick(3)
same(problem, "this is not a .glb file")
save(triangle())
triangles, sticks = 1, true
models.model(folder, done) -- fails before a map can get the mesh
tick(3)
same(got, nil)
same(problem, "the game could not share the model")
triangles, sticks = 0, false
models.model(folder, done)
tick(3)
same(problem, "the game refused some of its triangles")
os.remove(folder)
fails("needs the path", models.model, nil, done)
fails("needs a function", models.model, "x")

-- Sounds -----------------------------------------------------------------------

loops = {}
local media, opened = {}, true
function StaticConstructObject(class)
    if not class.path:find("MediaPlayer", 1, true) then return object({ path = class.path }) end
    local player
    player = object({ ready = false, IsReady = function() return player.ready end, HasError = function() return player.broken == true end,
        GetDuration = function() return { Ticks = 2e7 } end, OpenFile = function() return opened end,
        Play = function() player.plays = (player.plays or 0) + 1 end, Close = function() player.closed = true end })
    media[#media + 1] = player
    return player
end
save("RIFF")
local sounds = require("BDSM.sounds")
local horn = sounds.sound(folder, { group = "interface", volume = 0.5 })
horn:play() -- nobody is there yet
tick(2)
same(#media, 0)
controller = object({ AddComponentByClass = function() return object() end })
tick(2)
same(#media, 1)
same(media[1].plays, nil)
media[1].ready = true
tick()
same(media[1].plays, 1)
tick()
same(#media, 2) -- the next one is prepared
horn:play()
same(media[2].plays, nil)
media[2].ready = true
tick()
same(media[2].plays, 1)
time = time + 1
tick()
same(media[1].closed, nil)
time = time + 2 -- it lasts 2 seconds
tick()
same(media[1].closed, true)
same(media[2].closed, true)
same(media[3].closed, nil)
same(horn:is_ready(), false)
media[3].ready = true
same(horn:is_ready(), true)
horn:play()
horn:set_volume(9)
same(horn.volume, 4)
same(media[3].plays, 1) -- at once
time = time + 0.1
horn:stop()
same(media[3].closed, true)
-- After the map changed, a new one is prepared.
media[4].gone = true
tick(2)
same(#media, 5)
horn:remove()
same(media[5].closed, true)
tick(3)
same(#media, 5)

local ping = sounds.sound(folder, { once = true })
tick()
media[6].ready = true
ping:play()
tick(3)
same(media[6].plays, 1)
same(#media, 6)
ping:play() -- a second time after all
tick()
same(#media, 7)
media[7].broken = true
tick()
same(media[7].closed, true)
assert(printed[#printed]:find("can't be played", 1, true))
tick(3)
same(#media, 7) -- not tried again
opened = false
sounds.sound(folder)
tick(3)
same(#media, 8)
assert(printed[#printed]:find("can't be opened", 1, true))
os.remove(folder)
fails("there is no sound", sounds.sound, folder)
fails("the group of a sound", sounds.sound, folder, { group = "loud" })

-- One of the game's own, with and without a place.
local OWN = "/Game/A/Horn"
local before, played, spawned = StaticFindObject, {}, {}
function StaticFindObject(path)
    if path == OWN .. ".Horn" then return object({ IsA = function(_, class) return class == "/Script/Engine.SoundBase" end }) end
    if path:find("GameplayStatics", 1, true) then
        return object({ CreateSound2D = function(_, _, _, volume, _, _, _, persist, destroy)
            same(persist, false)
            same(destroy, true)
            local component = object({
                AttenuationOverrides = {},
                K2_SetWorldLocation = function(self, place) self.place = place end,
                Play = function(self)
                    same(self.bAllowSpatialization, self.place ~= nil)
                    same(self.bStopWhenOwnerDestroyed, true)
                    same(self.bOverrideAttenuation, true)
                    played[#played + 1] = volume
                end,
                Stop = function(self) self.stopped = true end,
            })
            spawned[#spawned + 1] = component
            return component
        end })
    end
    return before(path)
end
LoadAsset = function() return CreateInvalidObject() end
local own = sounds.sound(OWN, { volume = 0.5 })
own:play()
same(played[1], 0.5)
same(spawned[1].AttenuationOverrides.bSpatialize, false)
own:play({ at = { X = 1, Y = 2, Z = 3 }, distance = 500 })
same(#played, 2)
same(spawned[2].place.Z, 3)
same(spawned[2].AttenuationOverrides.bAttenuate, true)
same(spawned[2].AttenuationOverrides.FalloffDistance, 500)
same(spawned[1].stopped, nil) -- both at the same time
own:stop()
same(spawned[1].stopped and spawned[2].stopped, true)
own:remove()
own:play()
same(#spawned, 2)
fails("the distance must be", sounds.sound(OWN).play, sounds.sound(OWN), { at = { X = 0, Y = 0, Z = 0 }, distance = 0 })
fails("the game has no sound /Game/A/Gone", sounds.sound, "/Game/A/Gone")
fails("the game has no sound", sounds.sound, "/Game/A/../Gone")
fails("only the game's own sounds", horn.play, horn, { at = {} })
StaticFindObject = before

-- Notices ----------------------------------------------------------------------

local notices = require("BDSM.notices")
same(notices.strength(0, 4, 0.5), 0)
same(notices.strength(0.25, 4, 0.5), 0.5)
same(notices.strength(2, 4, 0.5), 1)
same(notices.strength(3.75, 4, 0.5), 0.5)
same(notices.strength(4, 4, 0.5), nil)
same(notices.strength(0, 4, 0), 1)
later = {}
local notice = notices.notice("ONE\nTWO", { colour = "#FF0000", place = "top", seconds = 2 })
local label = notice.label
same(label.lastSetText, "ONE TWO")
near(label.lastSetColorAndOpacity.SpecifiedColor.R, 1)
same(label.lastSetColorAndOpacity.SpecifiedColor.G, 0)
notice:set_text("THREE")
same(label.lastSetText, "THREE")
local widget = notice.widget
time = time + 1
tick()
same(widget.lastSetRenderOpacity, 1)
local bottom = notices.notice("ELSEWHERE")
local other = notices.notice("NEXT", { place = "top" })
same(notice.widget, nil) -- replaced
notice:set_text("nobody sees this")
notice:remove()
assert(other.widget and bottom.widget)
time = time + 10
tick(2)
same(other.widget, nil)
same(bottom.widget, nil)
same(#later, 0)
fails("needs a text", notices.notice)
fails("the place of a notice", notices.notice, "x", { place = "left" })
fails("'#RRGGBB'", notices.notice, "x", { colour = "red" })
fails("'seconds' of a notice", notices.notice, "x", { seconds = 0 })
fails("'size' of a notice", notices.notice, "x", { size = 0 / 0 })
controller = nil
fails("no player yet", notices.notice, "x")

real_print("media: ok")

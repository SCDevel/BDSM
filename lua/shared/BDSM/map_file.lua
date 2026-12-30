-- Reads and checks the files of an exported map: map.json and map.glb. Not for mods: this can
-- change in any version. The files can come from another player's mod, so nothing in them is
-- trusted. Everything wrong raises an error with a text for the author. See
-- docs/modding/map-files.md.

local glb = require("BDSM.glb")
local json = require("BDSM.json")

local map_file = {}

map_file.FORMAT = 1
map_file.MAX_BYTES = 512 * 1024 * 1024
map_file.MAX_TRIANGLES = 2000000
map_file.MAX_PIECES = 5000
local MAX_JSON = 4 * 1024 * 1024
local FARTHEST = 200000 -- centimetres from the centre of the map
local LONGEST_LIST = 1000
local MOST_ASSETS = 5000
local MOST_THINGS, MOST_GATES, MOST_GATE_PIECES = 100, 50, 100
local MOST_SEQUENCES, MOST_KEYS, LONGEST_SEQUENCE = 50, 5000, 3600
local LONGEST_TEXT = 40
local LARGEST_SCALE = 100
local LIGHTS = { directional = true, point = true, spot = true, sky = true }

local function fail(...) error(("map.json: " .. ...), 0) end

local function number(value, what, low, high)
    if type(value) ~= "number" or not (value >= low and value <= high) then
        fail(("%s must be a number from %g to %g"):format(what, low, high))
    end
    return value + 0.0
end

local function triple(value, what, low, high)
    if type(value) ~= "table" or #value ~= 3 then fail(what .. " must be a list of three numbers") end
    return { X = number(value[1], what, low, high), Y = number(value[2], what, low, high),
        Z = number(value[3], what, low, high) }
end

local function place(value, what) return triple(value, what .. ".place", -FARTHEST, FARTHEST) end
local function size(value, what) return triple(value, what .. ".size", 1, 2 * FARTHEST) end
local function yaw(value, what) return number(value or 0, what .. ".yaw", -360, 360) end

local function name(value, what)
    if type(value) ~= "string" or #value > 64 or not value:find("^[%w_.-]+$") then
        fail(what .. " can have up to 64 letters, digits, dots, - and _")
    end
    return value
end

---A path to something that the game has. Returns it as the engine wants it, folder/name.name, or nil.
function map_file.asset_path(value)
    local own = type(value) == "string" and #value <= 256 and value:match("^/Game/[%w_/-]*[%w_-]$")
    if not own or value:find("//", 1, true) then return nil end
    return own .. "." .. own:match("[^/]+$")
end

local function asset(value, what)
    return map_file.asset_path(value) or fail(what .. " must be a path that starts with /Game/, without a file ending")
end

local function flag(value, what, default)
    if value == nil then return default end
    if type(value) ~= "boolean" then fail(what .. " must be true or false") end
    return value
end

-- Reads each entry of a list that can be left out. `what` is for the texts, such as "zones[2]".
local function each(data, key, read, longest)
    longest = longest or LONGEST_LIST
    local list, result = data[key], {}
    if list == nil then return result end
    if type(list) ~= "table" or next(list) and #list == 0 then fail(key .. " must be a list") end
    if #list > longest then fail(key .. " has more than " .. longest .. " entries") end
    for index, one in ipairs(list) do
        local what = ("%s[%d]"):format(key, index)
        if type(one) ~= "table" then fail(what .. " must be an object") end
        result[index] = read(one, what)
    end
    return result
end

local function read_zone(one, what)
    local zone = { name = name(one.name, what .. ".name"), place = place(one.place, what), size = size(one.size, what) }
    if type(one.spawns) ~= "table" or #one.spawns == 0 or #one.spawns > LONGEST_LIST then
        fail(what .. ".spawns must be a list with at least one place")
    end
    zone.spawns = {}
    for index, spawn in ipairs(one.spawns) do
        local here = ("%s.spawns[%d]"):format(what, index)
        spawn = triple(spawn, here, -FARTHEST, FARTHEST)
        for _, axis in ipairs({ "X", "Y", "Z" }) do
            if math.abs(spawn[axis] - zone.place[axis]) > zone.size[axis] / 2 then fail(here .. " is outside of the zone") end
        end
        zone.spawns[index] = spawn
    end
    return zone
end

local function rotation(value, what)
    local angles = triple(value or { 0, 0, 0 }, what .. ".rotation", -360, 360)
    return { Pitch = angles.X, Yaw = angles.Y, Roll = angles.Z }
end

local function read_asset(one, what)
    local scale = triple(one.scale or { 1, 1, 1 }, what .. ".scale", -LARGEST_SCALE, LARGEST_SCALE)
    if scale.X == 0 or scale.Y == 0 or scale.Z == 0 then fail(what .. ".scale can't be 0") end
    return { asset = asset(one.asset, what .. ".asset"), place = place(one.place, what), scale = scale,
        rotation = rotation(one.rotation, what), solid = flag(one.solid, what .. ".solid", true),
        gate = one.gate and name(one.gate, what .. ".gate") }
end

local function read_character(one, what)
    local scale = triple(one.scale or { 1, 1, 1 }, what .. ".scale", 0.01, LARGEST_SCALE)
    return { name = name(one.name, what .. ".name"), mesh = asset(one.mesh, what .. ".mesh"),
        animation = one.animation and asset(one.animation, what .. ".animation"), loop = flag(one.loop, what .. ".loop", true),
        place = place(one.place, what), rotation = rotation(one.rotation, what), scale = scale,
        gate = one.gate and name(one.gate, what .. ".gate") }
end

local function read_gate(one, what)
    local gate = { name = name(one.name, what .. ".name"), pieces = one.pieces or {},
        pivot = one.pivot and triple(one.pivot, what .. ".pivot", -FARTHEST, FARTHEST) }
    if type(gate.pieces) ~= "table" or #gate.pieces > MOST_GATE_PIECES then
        fail(("%s.pieces must be a list with up to %d names"):format(what, MOST_GATE_PIECES))
    end
    for _, piece in ipairs(gate.pieces) do
        if type(piece) ~= "string" then fail(what .. ".pieces must have names of pieces in map.glb") end
    end
    return gate
end

---Whether a button or a sign can have this text.
function map_file.is_button_text(text)
    return type(text) == "string" and text:find("%S") ~= nil and #text <= LONGEST_TEXT and not text:find("%c")
end

local function read_button(one, what)
    if not map_file.is_button_text(one.text) then
        fail(("%s.text must have 1 to %d characters"):format(what, LONGEST_TEXT))
    end
    return { event = name(one.event, what .. ".event"), text = one.text, place = place(one.place, what),
        gate = one.gate and name(one.gate, what .. ".gate"),
        once = flag(one.once, what .. ".once", true), opens = one.opens and name(one.opens, what .. ".opens") }
end

local function colour(value, what)
    local rgb = triple(value or { 1, 1, 1 }, what .. ".colour", 0, 1)
    return { R = rgb.X, G = rgb.Y, B = rgb.Z, A = 1.0 }
end

local function read_text(one, what)
    if not map_file.is_button_text(one.text) then
        fail(("%s.text must have 1 to %d characters"):format(what, LONGEST_TEXT))
    end
    return { name = name(one.name, what .. ".name"), text = one.text, place = place(one.place, what),
        rotation = rotation(one.rotation, what), size = number(one.size or 30, what .. ".size", 1, 1000),
        colour = colour(one.colour, what), gate = one.gate and name(one.gate, what .. ".gate") }
end

local function read_light(one, what)
    if not LIGHTS[one.type] then fail(what .. ".type must be directional, point, spot or sky") end
    local light = { type = one.type, intensity = number(one.intensity, what .. ".intensity", 0, 1e7),
        place = place(one.place or { 0, 0, 0 }, what), shadows = flag(one.shadows, what .. ".shadows", true),
        rotation = rotation(one.rotation, what), gate = one.gate and name(one.gate, what .. ".gate"),
        colour = colour(one.colour, what) }
    if one.type == "point" or one.type == "spot" then light.radius = number(one.radius, what .. ".radius", 1, 100000) end
    if one.type == "spot" then
        light.outer = number(one.outer or 44, what .. ".outer", 1, 80)
        light.inner = number(one.inner or 0, what .. ".inner", 0, 80)
    end
    return light
end

-- A track moves one gate. Each key has the time, then how far from its place it is, and how far it is turned.
local function read_track(one, what)
    local keys = one.keys
    if type(keys) ~= "table" or #keys == 0 or #keys > MOST_KEYS then
        fail(("%s.keys must be a list with 1 to %d entries"):format(what, MOST_KEYS))
    end
    local track, before = { gate = name(one.gate, what .. ".gate"), keys = {} }, 0
    for index, key in ipairs(keys) do
        local here = ("%s.keys[%d]"):format(what, index)
        if type(key) ~= "table" or #key ~= 7 then fail(here .. " must be a list of seven numbers") end
        before = number(key[1], here .. "[1]", before, LONGEST_SEQUENCE)
        local spot = { time = before }
        for step, axis in ipairs({ "X", "Y", "Z", "Pitch", "Yaw", "Roll" }) do
            spot[axis] = number(key[step + 1], ("%s[%d]"):format(here, step + 1), -2 * FARTHEST, 2 * FARTHEST)
        end
        track.keys[index] = spot
    end
    return track
end

local function read_sequence(one, what)
    local sequence = { name = name(one.name, what .. ".name"), seconds = number(one.seconds, what .. ".seconds", 0.01, LONGEST_SEQUENCE), tracks = {} }
    local list = one.tracks
    if type(list) ~= "table" or #list == 0 or #list > MOST_GATES then fail(what .. ".tracks must be a list with at least one entry") end
    for index, track in ipairs(list) do
        local here = ("%s.tracks[%d]"):format(what, index)
        if type(track) ~= "table" then fail(here .. " must be an object") end
        sequence.tracks[index] = read_track(track, here)
    end
    return sequence
end

local function unique(list, key)
    local known = {}
    for _, one in ipairs(list) do
        if known[one.name] then fail(("%s has two entries with the name '%s'"):format(key, one.name)) end
        known[one.name] = one
    end
    return known
end

---Checks what map.json says. Places are { X, Y, Z } in the result, in centimetres.
---@param text string
---@return table map
function map_file.read(text)
    if #text > MAX_JSON then fail("the file is too large") end
    local ok, data = pcall(json.read, text)
    if not ok then fail(data) end
    if type(data) ~= "table" then fail("the file must have an object") end
    if data.format ~= map_file.FORMAT then
        if type(data.format) == "number" and data.format > map_file.FORMAT then
            fail("this map needs a newer version of BDSM")
        end
        fail("format must be " .. map_file.FORMAT)
    end
    local map = { hide_base = flag(data.hide_base, "hide_base", true) }
    map.starts = each(data, "starts", function(one, what)
        return { place = place(one.place, what), yaw = yaw(one.yaw, what) }
    end)
    if #map.starts == 0 then fail("starts needs at least one place for players") end
    map.walkable = each(data, "walkable", function(one, what)
        return { place = place(one.place, what), size = size(one.size, what) }
    end)
    map.zones = each(data, "zones", read_zone)
    unique(map.zones, "zones")
    map.lights = each(data, "lights", read_light)
    local skies = 0
    for _, light in ipairs(map.lights) do skies = skies + (light.type == "sky" and 1 or 0) end
    if skies > 1 then fail("lights can have only one sky") end
    map.markers = unique(each(data, "markers", function(one, what)
        return { name = name(one.name, what .. ".name"), place = place(one.place, what), yaw = yaw(one.yaw, what),
            size = one.size and size(one.size, what) or nil }
    end), "markers")
    map.assets = each(data, "assets", read_asset, MOST_ASSETS)
    map.materials = {}
    each(data, "materials", function(one, what)
        if type(one.name) ~= "string" then fail(what .. ".name must be the name of a material in map.glb") end
        map.materials[one.name:lower()] = asset(one.asset, what .. ".asset")
    end)
    map.triggers = each(data, "triggers", function(one, what)
        return { event = name(one.event, what .. ".event"), place = place(one.place, what), size = size(one.size, what),
            once = flag(one.once, what .. ".once", true), opens = one.opens and name(one.opens, what .. ".opens"),
            left = one.left and name(one.left, what .. ".left") }
    end)
    map.buttons = each(data, "buttons", read_button, MOST_THINGS)
    map.texts = each(data, "texts", read_text, MOST_THINGS)
    unique(map.texts, "texts")
    map.doors = each(data, "doors", function(one, what)
        return { place = place(one.place, what), yaw = yaw(one.yaw, what) }
    end, MOST_THINGS)
    map.boxes = each(data, "boxes", function(one, what)
        return { place = place(one.place, what), yaw = yaw(one.yaw, what), loadout = flag(one.loadout, what .. ".loadout", false) }
    end, MOST_THINGS)
    -- `gates` are the things of each gate, once the map is built. `gate_of` says to which one a piece belongs,
    -- `pivots` where those are that can move, and
    -- `number_of` gives each piece of a gate a number.
    map.gates, map.gate_of, map.pivots, map.number_of = {}, {}, {}, {}
    local numbers = 0
    local count = 0
    local function add_gate(gate)
        if map.gates[gate] then return end
        map.gates[gate], count = {}, count + 1
        if count > MOST_GATES then fail("the map has more than " .. MOST_GATES .. " gates") end
    end
    local gates = each(data, "gates", read_gate)
    unique(gates, "gates")
    for _, gate in ipairs(gates) do
        add_gate(gate.name)
        if gate.pivot then map.pivots[gate.name] = { place = gate.pivot } end
        for _, piece in ipairs(gate.pieces) do
            numbers = numbers + 1
            map.gate_of[piece:lower()], map.number_of[piece:lower()] = gate.name, numbers
        end
    end
    local characters = each(data, "characters", read_character, MOST_THINGS)
    map.characters = unique(characters, "characters")
    for _, list in ipairs({ map.assets, map.lights, map.texts, characters }) do
        for _, one in ipairs(list) do
            if one.gate then add_gate(one.gate) end
        end
    end
    map.sequences = unique(each(data, "sequences", read_sequence, MOST_SEQUENCES), "sequences")
    for title, sequence in pairs(map.sequences) do
        for _, track in ipairs(sequence.tracks) do
            if not map.pivots[track.gate] then fail(("the sequence '%s' moves '%s', which is no gate with a pivot"):format(title, track.gate)) end
        end
    end
    for index, button in ipairs(map.buttons) do
        if button.gate and not map.pivots[button.gate] then
            fail(("buttons[%d].gate: '%s' is no gate with a pivot"):format(index, button.gate))
        end
    end
    for _, key in ipairs({ "triggers", "buttons" }) do
        for index, one in ipairs(map[key]) do
            if one.opens and not map.gates[one.opens] then
                fail(("%s[%d].opens: there is no gate '%s'"):format(key, index, one.opens))
            end
        end
    end
    return map
end

---Checks a .glb file before the game reads it.
---@param file any an open file
---@return { pieces: integer, triangles: integer } found
function map_file.check_model(file)
    local bytes = file:seek("end")
    file:seek("set")
    if bytes > map_file.MAX_BYTES then
        error(("map.glb: the file is larger than %d MB"):format(map_file.MAX_BYTES // 1048576), 0)
    end
    local ok, data = pcall(glb.describe, file, bytes)
    if not ok then error("map.glb: " .. data, 0) end
    local found = { pieces = 0, triangles = 0 }
    local ok2, problem = pcall(glb.each_piece, data, function(piece, triangles)
        found.pieces, found.triangles = found.pieces + 1, found.triangles + triangles
        if found.pieces > map_file.MAX_PIECES then
            error("the map has more than " .. map_file.MAX_PIECES .. " pieces", 0)
        end
        if found.triangles > map_file.MAX_TRIANGLES then
            error("the map has more than " .. map_file.MAX_TRIANGLES .. " triangles", 0)
        end
        -- The game makes one object for each name.
        found[#found + 1] = piece
    end)
    if not ok2 then error("map.glb: " .. problem, 0) end
    if found.pieces == 0 then error("map.glb: the file has no geometry", 0) end
    local known = {}
    for index, piece in ipairs(found) do
        local key = piece:lower()
        if known[key] then error(("map.glb: two pieces have the name '%s'"):format(piece), 0) end
        known[key], found[index] = true, nil
    end
    return found
end

return map_file

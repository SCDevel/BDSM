-- Reads the triangles of a .glb file (glTF 2.0 in one file). Not for mods: see models.lua.
--
-- glTF measures in metres with Y up, the game in centimetres with Z up. Swapping Y and Z also
-- turns the triangles the way the engine wants them.

local json = require("BDSM.json")

local glb = {}

glb.MAX_BYTES = 64 * 1024 * 1024
glb.MAX_VERTICES = 300000
glb.MAX_TRIANGLES = 200000

local JSON, BIN = 0x4E4F534A, 0x004E4942
local TRIANGLES = 4
local DEEPEST = 50
-- Component types: how string.unpack reads them, their size, and the highest value.
local TYPES = {
    [5121] = { "B", 1, 255 }, [5123] = { "I2", 2, 65535 }, [5125] = { "I4", 4 }, [5126] = { "f", 4 },
}
local COUNTS = { SCALAR = 1, VEC2 = 2, VEC3 = 3 }

local function check(right, problem) if not right then error(problem, 0) end end

-- Splits the file into its description and its data.
local function chunks(bytes)
    check(#bytes >= 20 and bytes:sub(1, 4) == "glTF", "this is not a .glb file")
    local version, length = string.unpack("<I4I4", bytes, 5)
    check(version == 2, "only glTF 2.0 is supported")
    check(length <= #bytes, "the file is incomplete")
    local description, data
    local at = 13
    while at + 8 <= length + 1 do
        local size, kind = string.unpack("<I4I4", bytes, at)
        check(at + 7 + size <= length, "the file is incomplete")
        if kind == JSON and not description then description = bytes:sub(at + 8, at + 7 + size) end
        if kind == BIN and not data then data = bytes:sub(at + 8, at + 7 + size) end
        at = at + 8 + size
    end
    check(description and data, "the file has no geometry")
    return json.read(description), data
end

-- Entries of glTF's lists are counted from 0.
local function entry(list, index, what)
    local found = type(list) == "table" and math.type(index) == "integer" and list[index + 1]
    check(type(found) == "table", "the file has no valid " .. what)
    return found
end

-- Returns a function that reads the nth entry, counted from 0, and how many there are.
local function accessor(file, data, index, wanted)
    local info = entry(file.accessors, index, "accessor")
    check(not info.sparse and info.bufferView, "sparse geometry is not supported")
    local view = entry(file.bufferViews, info.bufferView, "buffer view")
    check((view.buffer or 0) == 0, "geometry outside the file is not supported")
    local kind, count = TYPES[info.componentType], COUNTS[info.type]
    check(kind and count == wanted, "the geometry has an unsupported format")
    local size = kind[2] * count
    local step = view.byteStride or size
    local first = (view.byteOffset or 0) + (info.byteOffset or 0) + 1
    local total = info.count
    check(math.type(total) == "integer" and total >= 0 and first >= 1 and step >= size
        and (total == 0 or first + (total - 1) * step + size - 1 <= #data), "the geometry is incomplete")
    local format = "<" .. kind[1]:rep(count)
    local whole = kind[3]
    return function(at) return string.unpack(format, data, first + at * step) end, total, whole
end

-- Places in glTF's space: three columns for the directions, and one for the position.
local IDENTITY = { 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0 }

local function place_of(node)
    local m = node.matrix
    if m then
        check(#m == 16, "a part has an invalid place")
        return { m[1], m[2], m[3], m[5], m[6], m[7], m[9], m[10], m[11], m[13], m[14], m[15] }
    end
    local t, r, s = node.translation or { 0, 0, 0 }, node.rotation or { 0, 0, 0, 1 }, node.scale or { 1, 1, 1 }
    check(#t == 3 and #r == 4 and #s == 3, "a part has an invalid place")
    local x, y, z, w = r[1], r[2], r[3], r[4]
    return {
        (1 - 2 * (y * y + z * z)) * s[1], 2 * (x * y + z * w) * s[1], 2 * (x * z - y * w) * s[1],
        2 * (x * y - z * w) * s[2], (1 - 2 * (x * x + z * z)) * s[2], 2 * (y * z + x * w) * s[2],
        2 * (x * z + y * w) * s[3], 2 * (y * z - x * w) * s[3], (1 - 2 * (x * x + y * y)) * s[3],
        t[1], t[2], t[3],
    }
end

local function turn(m, x, y, z)
    return m[1] * x + m[4] * y + m[7] * z, m[2] * x + m[5] * y + m[8] * z, m[3] * x + m[6] * y + m[9] * z
end

local function combine(a, b)
    local result = {}
    for column = 0, 3 do
        local x, y, z = turn(a, b[column * 3 + 1], b[column * 3 + 2], b[column * 3 + 3])
        if column == 3 then x, y, z = x + a[10], y + a[11], z + a[12] end
        result[column * 3 + 1], result[column * 3 + 2], result[column * 3 + 3] = x, y, z
    end
    return result
end

-- How directions turn that stand upright on a surface, and whether the place mirrors.
local function for_normals(m)
    local result = {
        m[5] * m[9] - m[6] * m[8], m[6] * m[7] - m[4] * m[9], m[4] * m[8] - m[5] * m[7],
        m[8] * m[3] - m[9] * m[2], m[9] * m[1] - m[7] * m[3], m[7] * m[2] - m[8] * m[1],
        m[2] * m[6] - m[3] * m[5], m[3] * m[4] - m[1] * m[6], m[1] * m[5] - m[2] * m[4],
    }
    local mirrored = m[1] * result[1] + m[2] * result[2] + m[3] * result[3] < 0
    if mirrored then for index = 1, 9 do result[index] = -result[index] end end
    return result, mirrored
end

local function unit(x, y, z)
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 1e-12 or length ~= length then return { X = 0, Y = 0, Z = 1 } end
    return { X = x / length, Y = y / length, Z = z / length }
end

-- Returns the slot of a material. Each material of the file gets one.
local function slot_of(result, known, file, index)
    local key = index or -1
    if known[key] then return known[key] end
    local material = index and entry(file.materials, index, "material") or {}
    local look = material.pbrMetallicRoughness or {}
    local colour = look.baseColorFactor or { 1, 1, 1, 1 }
    local slot = #result.slots
    result.slots[slot + 1] = {
        name = type(material.name) == "string" and material.name or "slot" .. slot,
        colour = { R = colour[1] or 1, G = colour[2] or 1, B = colour[3] or 1, A = 1 },
        roughness = look.roughnessFactor or 1,
    }
    known[key] = slot
    return slot
end

local function add_primitive(result, file, data, primitive, place, slot, pause)
    if (primitive.mode or TRIANGLES) ~= TRIANGLES then return end -- lines and points
    local attributes = primitive.attributes or {}
    local position, count = accessor(file, data, attributes.POSITION, 3)
    local normal, normals = nil, count
    if attributes.NORMAL then normal, normals = accessor(file, data, attributes.NORMAL, 3) end
    local uv, uvs, whole = nil, count, nil
    if attributes.TEXCOORD_0 then uv, uvs, whole = accessor(file, data, attributes.TEXCOORD_0, 2) end
    check(normals == count and uvs == count, "the geometry is incomplete")
    local first = #result.vertices
    check(first + count <= glb.MAX_VERTICES, "the model has more than " .. glb.MAX_VERTICES .. " points")
    local upright, mirrored = for_normals(place)
    local low, high = result.low, result.high
    for at = 0, count - 1 do
        local x, y, z = turn(place, position(at))
        x, y, z = (x + place[10]) * 100, (y + place[11]) * 100, (z + place[12]) * 100
        -- Also refuses what is not a number.
        check(x > -1e6 and x < 1e6 and y > -1e6 and y < 1e6 and z > -1e6 and z < 1e6, "a point is too far away")
        result.vertices[first + at + 1] = { X = x, Y = z, Z = y }
        low.X, low.Y, low.Z = math.min(low.X, x), math.min(low.Y, z), math.min(low.Z, y)
        high.X, high.Y, high.Z = math.max(high.X, x), math.max(high.Y, z), math.max(high.Z, y)
        if normal then
            x, y, z = turn(upright, normal(at))
            result.normals[first + at + 1] = unit(x, z, y)
        end
        local u, v = 0, 0
        if uv then
            u, v = uv(at)
            if whole then u, v = u / whole, v / whole end
        end
        result.uvs[first + at + 1] = { X = u, Y = v }
        if at % 200 == 0 then pause() end
    end

    local index, corners
    if primitive.indices then index, corners = accessor(file, data, primitive.indices, 1) else corners = count end
    check(corners % 3 == 0, "the geometry is incomplete")
    check(#result.triangles + corners // 3 <= glb.MAX_TRIANGLES, "the model has more than " .. glb.MAX_TRIANGLES .. " triangles")
    for at = 0, corners - 3, 3 do
        local a, b, c = at, at + 1, at + 2
        if index then a, b, c = index(a), index(b), index(c) end
        check(math.type(a) == "integer" and a < count and b < count and c < count, "a triangle has a point that doesn't exist")
        if mirrored then b, c = c, b end
        -- The engine refuses triangles without three different points.
        if a ~= b and b ~= c and a ~= c then
            local triangle = { a + first, b + first, c + first, slot = slot }
            if not normal then
                local p, q, r = result.vertices[triangle[1] + 1], result.vertices[triangle[2] + 1], result.vertices[triangle[3] + 1]
                local ux, uy, uz = q.X - p.X, q.Y - p.Y, q.Z - p.Z
                local vx, vy, vz = r.X - p.X, r.Y - p.Y, r.Z - p.Z
                triangle.normal = unit(uz * vy - uy * vz, ux * vz - uz * vx, uy * vx - ux * vy)
            end
            result.triangles[#result.triangles + 1] = triangle
        end
        if at % 600 == 0 then pause() end
    end
end

---Reads a model. Raises an error with a text for the author if it can't.
---@param bytes string the whole file
---@param pause fun() called now and then, so that the work can be spread
---@return table model `vertices`, `normals`, `uvs`, `triangles` with points counted from 0 and
---their `slot`, the `slots`, and the corners `low` and `high`
function glb.read(bytes, pause)
    check(#bytes <= glb.MAX_BYTES, "the file is larger than " .. glb.MAX_BYTES // 1048576 .. " MB")
    local file, data = chunks(bytes)
    check(type(file) == "table", "the file has no geometry")
    local needed = file.extensionsRequired
    check(not needed or #needed == 0, "it needs " .. tostring(needed and needed[1]) .. ", which is not supported")
    local result = { vertices = {}, normals = {}, uvs = {}, triangles = {}, slots = {},
        low = { X = math.huge, Y = math.huge, Z = math.huge }, high = { X = -math.huge, Y = -math.huge, Z = -math.huge } }
    local known = {}
    local function add(index, place, depth)
        check(depth < DEEPEST, "the parts are nested too deeply")
        local node = entry(file.nodes, index, "part")
        place = combine(place, place_of(node))
        if node.mesh then
            for _, primitive in ipairs(entry(file.meshes, node.mesh, "mesh").primitives or {}) do
                add_primitive(result, file, data, primitive, place, slot_of(result, known, file, primitive.material), pause)
            end
        end
        for _, child in ipairs(node.children or {}) do add(child, place, depth + 1) end
    end
    for _, index in ipairs(entry(file.scenes, file.scene or 0, "scene").nodes or {}) do add(index, IDENTITY, 0) end
    check(#result.triangles > 0, "the file has no triangles")
    return result
end

---Reads only the description of a file that the game itself imports.
---@param file any an open file, at its start
---@param length integer its size
---@return table description
function glb.describe(file, length)
    local head = file:read(20) or ""
    check(#head == 20 and head:sub(1, 4) == "glTF", "this is not a .glb file")
    local version, whole, size, kind = string.unpack("<I4I4I4I4", head, 5)
    check(version == 2, "only glTF 2.0 is supported")
    check(whole <= length and kind == JSON and 20 + size <= whole, "the file is incomplete")
    check(size <= glb.MAX_BYTES, "its description is too large")
    local text = file:read(size) or ""
    check(#text == size, "the file is incomplete")
    local data = json.read(text)
    check(type(data) == "table", "the file has no geometry")
    local needed = data.extensionsRequired
    check(not needed or #needed == 0, "it needs " .. tostring(needed and needed[1]) .. ", which is not supported")
    return data
end

---Calls `run(name, triangles)` for each part of a described file that has a mesh.
function glb.each_piece(file, run)
    local sizes, seen = {}, {}
    local function triangles_of(index)
        if sizes[index] then return sizes[index] end
        local total = 0
        for _, primitive in ipairs(entry(file.meshes, index, "mesh").primitives or {}) do
            local corners = primitive.indices or (primitive.attributes or {}).POSITION
            local count = entry(file.accessors, corners, "accessor").count
            check(math.type(count) == "integer" and count >= 0, "the geometry is incomplete")
            total = total + count // 3
        end
        sizes[index] = total
        return total
    end
    local function visit(index, depth)
        check(depth < DEEPEST and not seen[index], "the parts are nested in a wrong way")
        local node = entry(file.nodes, index, "part")
        seen[index] = true
        if node.mesh then
            check(type(node.name) == "string" and node.name ~= "", "a piece has no name")
            run(node.name, triangles_of(node.mesh))
        end
        for _, child in ipairs(node.children or {}) do visit(child, depth + 1) end
    end
    for _, index in ipairs(entry(file.scenes, file.scene or 0, "scene").nodes or {}) do visit(index, 0) end
end

return glb

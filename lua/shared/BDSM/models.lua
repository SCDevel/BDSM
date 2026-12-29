-- Models from a mod's own files. See docs/api/models.md.
--
-- A model is given to the engine once, a little in each frame. All places where it stands share it.

local core = require("BDSM.core")
local glb = require("BDSM.glb")

local models = {}

local BUDGET = 0.004 -- seconds of work in each frame
local ROOT_SET = 0x40000000 -- keeps an object when the game changes the map
local COMPONENT = "/Script/GeometryFramework.DynamicMeshComponent"
local MOVABLE = 2
local LIBRARY = "/Script/GeometryScriptingCore.Default__GeometryScriptLibrary_"
-- A plain material of the engine, with a colour and a roughness.
local MATERIAL = "/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial"

local known = {} -- models of this mod by path

local function object(path)
    local found = StaticFindObject(path)
    if not core.valid(found) then error("the game has no " .. path, 0) end
    return found
end

local function at(place, turned, scale)
    turned = turned or 0
    return {
        Rotation = { X = 0, Y = 0, Z = math.sin(math.rad(turned) / 2), W = math.cos(math.rad(turned) / 2) },
        Translation = { X = place.X or 0, Y = place.Y or 0, Z = place.Z or 0 },
        Scale3D = { X = scale or 1, Y = scale or 1, Z = scale or 1 },
    }
end

-- Makes something that belongs to no map.
local function lasting(class, name)
    local made = StaticConstructObject(object(class), FindFirstOf("GameInstance"),
        FName("BDSM_" .. name .. "_" .. core.next_number()), 0, ROOT_SET)
    if not core.valid(made) then error("the game could not make the model", 0) end
    return made
end

-- The engine makes a mesh part of the component that got it last. If that one is in a map, the
-- map can't be closed any more, and the game crashes at the next one. So after each use, a
-- component that is in no map gets the mesh: the model's `holder`.
local function hold(holder, mesh)
    holder:SetDynamicMesh(mesh)
    return mesh:GetOuter():GetAddress() == holder:GetAddress()
end

local Model = {}
Model.__index = Model

local function material_for(actor, slot)
    local base = StaticFindObject(MATERIAL)
    if not core.valid(base) then base = LoadAsset(MATERIAL) end
    if not core.valid(base) then error("the game has no " .. MATERIAL, 0) end
    local material = object("/Script/Engine.Default__KismetMaterialLibrary")
        :CreateDynamicMaterialInstance(actor, base, FName("None"), 0)
    material:SetVectorParameterValue(FName("Color"), slot.colour)
    material:SetScalarParameterValue(FName("Roughness"), slot.roughness)
    return material
end

-- An invisible box around the model that nobody can walk or shoot through.
local function add_box(actor, model, options)
    local place, scale, turned = options.place or {}, options.scale or 1, math.rad(options.turned or 0)
    local low, high = model.low, model.high
    local x, y = (low.X + high.X) / 2 * scale, (low.Y + high.Y) / 2 * scale
    local box = actor:AddComponentByClass(object("/Script/Engine.BoxComponent"), false, at({
        X = (place.X or 0) + x * math.cos(turned) - y * math.sin(turned),
        Y = (place.Y or 0) + x * math.sin(turned) + y * math.cos(turned),
        Z = (place.Z or 0) + (low.Z + high.Z) / 2 * scale,
    }, options.turned), false)
    box:SetBoxExtent({ X = (high.X - low.X) / 2 * scale, Y = (high.Y - low.Y) / 2 * scale,
        Z = (high.Z - low.Z) / 2 * scale }, false)
    box:SetGenerateOverlapEvents(false)
    box:SetCollisionProfileName(FName("BlockAll"), true)
    return box
end

---Adds the model to an actor. Call it on the game thread.
---@param actor any
---@param options? { place: table?, turned: number?, scale: number?, solid: boolean? } `place` in
---centimetres as seen from the actor, `turned` in degrees around the vertical axis, `scale`
---1 if left out, `solid` for an invisible box around it that stops players and bullets
---@return any component a DynamicMeshComponent, for example for `SetMaterial`
---@return any box with `solid`, the BoxComponent
function Model:add(actor, options)
    if not core.valid(actor) then error("a model needs an actor", 2) end
    if not self.mesh then error("the model is not ready yet", 2) end
    options = options or {}
    local component = actor:AddComponentByClass(object(COMPONENT), false,
        at(options.place or {}, options.turned, options.scale), false)
    if not core.valid(component) then error("the game could not add the model", 0) end
    component:SetMobility(MOVABLE)
    component:SetCollisionEnabled(0)
    component:SetDynamicMesh(self.mesh)
    if not hold(self.holder, self.mesh) then
        component:K2_DestroyComponent(component)
        error("the game could not share the model", 0)
    end
    for index, slot in ipairs(self.materials) do component:SetMaterial(index - 1, material_for(actor, slot)) end
    return component, options.solid and add_box(actor, self, options) or nil
end

---The number of a material, for the component's `SetMaterial` and `GetMaterial`.
---@param name string as in the program that made the file
---@return integer? slot nil if the model has no such material
function Model:slot(name)
    for index, slot in ipairs(self.materials) do
        if slot.name == name then return index - 1 end
    end
end

-- What the engine gets, one after the other: how much there is of it, and how to pass on the nth.
-- UE4SS keeps a table that was once used for a result, so each call gets its own.
local function steps_for(mesh, data)
    local edit, uvs = object(LIBRARY .. "MeshBasicEditFunctions"), object(LIBRARY .. "MeshUVFunctions")
    local normals, materials = object(LIBRARY .. "MeshNormalsFunctions"), object(LIBRARY .. "MeshMaterialFunctions")
    local none = CreateInvalidObject()
    materials:EnableMaterialIDs(mesh, none)
    return {
        { #data.vertices, function(index) edit:AddVertexToMesh(mesh, data.vertices[index], {}, true) end },
        { #data.triangles, function(index)
            local triangle = data.triangles[index]
            edit:AddTriangleToMesh(mesh, { X = triangle[1], Y = triangle[2], Z = triangle[3] }, {}, 0, true, none)
        end },
        { #data.triangles, function(index)
            local triangle = data.triangles[index]
            local a, b, c = triangle[1] + 1, triangle[2] + 1, triangle[3] + 1
            local own, all = triangle.normal, data.normals
            uvs:SetMeshTriangleUVs(mesh, 0, index - 1, { UV0 = data.uvs[a], UV1 = data.uvs[b], UV2 = data.uvs[c] }, {}, true)
            if triangle.slot > 0 then materials:SetTriangleMaterialID(mesh, index - 1, triangle.slot, {}, true) end
            -- With the last one, the engine hears that all of it is there.
            normals:SetMeshTriangleNormals(mesh, index - 1,
                { Vector0 = own or all[a], Vector1 = own or all[b], Vector2 = own or all[c] }, {}, index < #data.triangles)
        end },
    }
end

local function finish(model, problem)
    local waiting = model.waiting
    model.waiting = nil
    if problem then
        known[model.path] = nil -- it can be tried again
        print(("[BDSM] model %s: %s\n"):format(model.path, problem))
    end
    for _, done in ipairs(waiting) do
        core.try("model " .. model.path, done, not problem and model or nil, problem)
    end
end

-- Returns a function that does the work for one frame, and returns whether that was the last.
local function worker(model, bytes)
    local stop
    local function late() return os.clock() >= stop end
    -- Only reads: UE4SS's functions are not called in here.
    local reader = coroutine.create(function()
        return glb.read(bytes, function() if late() then coroutine.yield() end end)
    end)
    local data, mesh, steps, step, index
    return function()
        stop = os.clock() + BUDGET
        if not data then
            local ok, result = coroutine.resume(reader)
            if not ok then error(result, 0) end
            if coroutine.status(reader) ~= "dead" then return false end
            data, bytes = result, nil
            mesh = lasting("/Script/GeometryFramework.DynamicMesh", "model")
            steps, step, index = steps_for(mesh, data), 1, 1
            return false
        end
        while step <= #steps do
            local count, run = steps[step][1], steps[step][2]
            while index <= count do
                run(index)
                index = index + 1
                if index % 20 == 0 and late() then return false end
            end
            step, index = step + 1, 1
        end
        if mesh:GetTriangleCount() ~= #data.triangles then error("the game refused some of its triangles", 0) end
        model.holder = lasting(COMPONENT, "holder")
        -- Tried before any map is involved: a mesh that stays in a map can't be taken out again.
        if not hold(model.holder, mesh) then error("the game could not share the model", 0) end
        model.mesh, model.materials = mesh, data.slots
        model.low, model.high = data.low, data.high
        return true
    end
end

---Reads a model from a .glb file. This is spread over several frames, so do it before you need
---the model. Call it on the game thread.
---@param path string from `BDSM.file` or `BDSM.asset`
---@param done fun(model: table?, problem: string?) called later on the game thread
function models.model(path, done)
    if type(path) ~= "string" then error("a model needs the path of its file", 2) end
    if type(done) ~= "function" then error("a model needs a function that gets it", 2) end
    local model = known[path]
    if model and model.waiting then
        model.waiting[#model.waiting + 1] = done
        return
    elseif model then
        ExecuteInGameThreadWithDelay(1, function() core.try("model " .. path, done, model) end)
        return
    end
    model = setmetatable({ path = path, waiting = { done } }, Model)
    known[path] = model
    local work, loop
    loop = LoopInGameThreadWithDelay(1, function()
        local ok, over = pcall(function()
            if not work then
                local file = io.open(path, "rb") or error("the file can't be opened", 0)
                local bytes = file:read("a")
                file:close()
                work = worker(model, bytes)
            end
            return work()
        end)
        if ok and not over then return end
        CancelDelayedAction(loop)
        finish(model, not ok and tostring(over) or nil)
    end)
end

return models

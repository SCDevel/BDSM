-- Builds an exported map in the running match. Not for mods: this can change in any version. See
-- docs/modding/map-files.md.
--
-- The game's own importer makes one mesh for each piece, already in its place. Those have no
-- collision: the engine only makes that while playing for things that belong to a map. So an
-- invisible copy of the triangles, which does, is what players walk on.

local core = require("BDSM.core")
local map_file = require("BDSM.map_file")
local UEHelpers = require("UEHelpers")

local map_loader = {}

-- Where the centre of a map is in the game's world: far away from the game's own maps.
local ORIGIN = { X = 60000.0, Y = 60000.0, Z = 20000.0 }
local MOVABLE, STATIC = 2, 0
-- The engine makes no collision for a mesh with more than 250,000 triangles.
local MOST_SOLID = 240000
local LIBRARY = "/Script/GeometryScriptingCore.Default__GeometryScriptLibrary_"
local STRAIGHT = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
-- Names of pieces that start with these are different.
local NOT_SOLID, NOT_VISIBLE = "NOCOL_", "COL_"

local function object(path)
    local found = StaticFindObject(path)
    if not core.valid(found) then error("the game has no " .. path, 0) end
    return found
end

function map_loader.place(place) return { X = place.X + ORIGIN.X, Y = place.Y + ORIGIN.Y, Z = place.Z + ORIGIN.Z } end

local function spawn(world, class, place)
    local actor = world:SpawnActor(object(class), place or ORIGIN, STRAIGHT)
    if not core.valid(actor) then error("the game could not place a " .. class:match("[^.]+$"), 0) end
    return actor
end

-- Returns the meshes of the pieces. They are only kept as long as something uses them.
local function import(path)
    local manager = object("/Script/InterchangeEngine.Default__InterchangeManager"):GetInterchangeManagerScripted()
    local folder = "/Game/BDSM_Map_" .. core.next_number()
    local fine = manager:ImportAsset(folder, manager:CreateSourceData(path),
        { bIsAutomated = true, OverridePipelines = {}, DestinationName = "", bReplaceExisting = true }, {})
    local meshes = {}
    for _, mesh in ipairs(FindAllOf("StaticMesh") or {}) do
        if core.valid(mesh) and mesh:GetFullName():find(folder .. "/", 1, true) then meshes[#meshes + 1] = mesh end
    end
    if not fine or #meshes == 0 then error("map.glb: the game could not read the file", 0) end
    return meshes
end

local function show(world, mesh)
    local actor = spawn(world, "/Script/Engine.StaticMeshActor")
    local component = actor.StaticMeshComponent
    component:SetMobility(MOVABLE) -- the mesh can't be set otherwise
    component:SetStaticMesh(mesh)
    component:SetCollisionEnabled(0)
    component:SetMobility(STATIC)
end

local SAME_PLACE = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 },
    Scale3D = { X = 1, Y = 1, Z = 1 } }

local function loose_mesh(world) return StaticConstructObject(object("/Script/GeometryFramework.DynamicMesh"), world) end

-- Adds the triangles of a mesh to another one. With `tell`, the component that has it hears of it.
local function append(target, mesh, tell)
    object(LIBRARY .. "MeshBasicEditFunctions"):AppendMesh(target, mesh, SAME_PLACE, not tell,
        { CombineMode = 0 }, CreateInvalidObject())
end

-- Makes something invisible to walk on.
local function add_ground(world, mesh)
    local actor = spawn(world, "/Script/Engine.Actor")
    local component = actor:AddComponentByClass(object("/Script/GeometryFramework.DynamicMeshComponent"), false,
        { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = ORIGIN, Scale3D = { X = 1, Y = 1, Z = 1 } }, false)
    if not core.valid(component) then error("the game could not make the ground", 0) end
    component:SetVisibility(false, false)
    -- In one go: the walking paths only see what the component was told about.
    append(component:GetDynamicMesh(), mesh, true)
    component:SetCollisionProfileName(FName("BlockAll"), true)
    component:EnableComplexAsSimpleCollision()
    component:UpdateCollision(false)
    component:SetMobility(STATIC)
end

local function build_pieces(world, meshes)
    local copy = object(LIBRARY .. "StaticMeshFunctions")
    local none = CreateInvalidObject()
    local grounds, total, part = {}, 0, nil
    for _, mesh in ipairs(meshes) do
        local name = mesh:GetFName():ToString():upper()
        if name:sub(1, #NOT_VISIBLE) ~= NOT_VISIBLE then show(world, mesh) end
        if name:sub(1, #NOT_SOLID) ~= NOT_SOLID then
            part = part or loose_mesh(world)
            copy:CopyMeshFromStaticMeshV2(mesh, part, { bApplyBuildSettings = false, bRequestTangents = false,
                bIgnoreRemoveDegenerates = true, bUseBuildScale = true }, { LODType = 3, LODIndex = 0 }, {}, true, none)
            local count = part:GetTriangleCount()
            if count == 0 or count > MOST_SOLID then
                print(("[BDSM] map: the piece %s is not solid, because it has %d triangles (1 to %d work)\n"):format(
                    name, count, MOST_SOLID))
            else
                local ground = grounds[#grounds]
                if not ground or ground.triangles + count > MOST_SOLID then
                    ground = { mesh = loose_mesh(world), triangles = 0 }
                    grounds[#grounds + 1] = ground
                end
                append(ground.mesh, part, false)
                ground.triangles, total = ground.triangles + count, total + count
            end
        end
    end
    for _, ground in ipairs(grounds) do add_ground(world, ground.mesh) end
    return total
end

local CLASSES = { directional = "DirectionalLight", point = "PointLight", spot = "SpotLight", sky = "SkyLight" }

local function add_light(world, light)
    local actor = spawn(world, "/Script/Engine." .. CLASSES[light.type], map_loader.place(light.place))
    local component = actor.LightComponent
    component:SetMobility(MOVABLE)
    actor:K2_SetActorRotation(light.rotation, false) -- some of these are turned by themselves
    if light.type == "sky" then
        -- Its light is that of the sky above it.
        spawn(world, "/Script/Engine.SkyAtmosphere")
        component:SetRealTimeCapture(true)
        component:SetLightColor(light.colour)
    else
        component:SetLightColor(light.colour, true)
        component:SetCastShadows(light.shadows)
        if light.type == "directional" then component:SetAtmosphereSunLight(true) end
    end
    component:SetIntensity(light.intensity)
    if light.radius then component:SetAttenuationRadius(light.radius) end
    if light.outer then
        component:SetOuterConeAngle(light.outer)
        component:SetInnerConeAngle(math.min(light.inner, light.outer))
    end
end

-- The box around all pieces, in the map's own places.
local function bounds_of(meshes)
    local low, high = { X = math.huge, Y = math.huge, Z = math.huge }, { X = -math.huge, Y = -math.huge, Z = -math.huge }
    for _, mesh in ipairs(meshes) do
        local bounds = mesh:GetBounds()
        for axis in pairs(low) do
            low[axis] = math.min(low[axis], bounds.Origin[axis] - bounds.BoxExtent[axis])
            high[axis] = math.max(high[axis], bounds.Origin[axis] + bounds.BoxExtent[axis])
        end
    end
    return low, high
end

local function read_file(path)
    local file = io.open(path, "rb") or error("the file " .. path:match("[^\\/]+$") .. " can't be opened", 0)
    local text = file:read("a")
    file:close()
    return text
end

---Builds the map. Call it on the game thread, for the host and for guests.
---@param world any
---@param folder string the full path of the folder with map.json and map.glb
---@return table map what map.json says, with the corners `low` and `high`
function map_loader.build(world, folder)
    local started = os.clock()
    local map = map_file.read(read_file(folder .. "\\map.json"))
    local path = folder .. "\\map.glb"
    local file = io.open(path, "rb") or error("the file map.glb can't be opened", 0)
    local ok, found = pcall(map_file.check_model, file)
    file:close()
    if not ok then error(found, 0) end
    local meshes = import(path)
    map.low, map.high = bounds_of(meshes)
    local solid = build_pieces(world, meshes)
    for _, light in ipairs(map.lights) do add_light(world, light) end
    print(("[BDSM] map: %d of %d pieces, %d triangles, %d of them solid, %d lights, %.1f s\n"):format(#meshes,
        found.pieces, found.triangles, solid, #map.lights, os.clock() - started))
    return map
end

---Switches off the game's own map, for this player. Its lights and its ground go with it.
function map_loader.hide_base()
    local world = UEHelpers.GetWorld()
    for index = 1, #world.StreamingLevels do
        local level = world.StreamingLevels[index]
        -- That one has the look of the camera.
        if core.valid(level) and not level:GetWorldAssetPackageFName():ToString():find("PostProcess", 1, true) then
            level:SetShouldBeVisible(false)
        end
    end
end

return map_loader

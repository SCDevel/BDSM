-- The game's own assets for mods. See docs/api/game-assets.md. Maps use the same functions.

local core = require("BDSM.core")
local map_file = require("BDSM.map_file")
local UEHelpers = require("UEHelpers")

local game_assets = {}

local MESH, ACTOR = "/Script/Engine.StaticMesh", "/Script/Engine.StaticMeshActor"
local MOVABLE, STATIC = 2, 0
local MOST = 100 -- times larger

---Finds or loads something. Returns nil if the game has no such thing.
---@param path string a full path
---@param class? string what it has to be, as a full path
function game_assets.find(path, class)
    local found = StaticFindObject(path)
    if not core.valid(found) then found = LoadAsset(path) end
    if core.valid(found) and (not class or found:IsA(class)) then return found end
end

---Puts a mesh into the world. It comes with its own collision.
---@param one table with `place`, `rotation`, `scale` for each axis, `solid`, and `movable`
function game_assets.spawn(world, mesh, one)
    local actor = world:SpawnActor(StaticFindObject(ACTOR), one.place, { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 })
    if not core.valid(actor) then error("the game could not place a mesh", 0) end
    local component = actor.StaticMeshComponent
    component:SetMobility(MOVABLE) -- the mesh can't be set otherwise
    component:SetStaticMesh(mesh)
    actor:SetActorScale3D(one.scale)
    actor:K2_SetActorRotation(one.rotation, false) -- SpawnActor mixes up pitch and roll
    if not one.movable then component:SetMobility(STATIC) end
    -- After that: it goes back to the mesh's own setting.
    component:SetCollisionProfileName(FName(one.solid and "BlockAll" or "NoCollision"), true)
    return actor
end

-- The engine deletes what only Lua knows, about once a minute. The world keeps these until the
-- map changes.
local function keep(world, asset)
    local kept = world.ExtraReferencedObjects
    for index = 1, #kept do
        local one = kept[index]
        if core.valid(one) and one:GetAddress() == asset:GetAddress() then return end
    end
    kept[#kept + 1] = asset
end

local function full_path(path)
    return map_file.asset_path(path) or error("an asset needs a path that starts with /Game/, without a file ending", 3)
end

local reported = {}
local function missing(what, path)
    local problem = ("the game has no %s %s"):format(what, path)
    if not reported[problem] then print("[BDSM] " .. problem .. "\n") end
    reported[problem] = true
    return nil, problem
end

---Loads one of the game's own assets and keeps it until the map changes. Call it on the game thread.
---@param path string as DEVKIT shows it, for example "/Game/Asylum/Materials/Building/MI_BrickWall01_1"
---@return any asset the class if it is a Blueprint; nil if the game has no such asset
---@return string? problem
function game_assets.game_asset(path)
    local full = full_path(path)
    local found = game_assets.find(full)
    if not found then
        -- Of a Blueprint, the game only has the class, once it was loaded.
        found = StaticFindObject(full .. "_C")
        if not core.valid(found) then return missing("asset", path) end
    end
    keep(UEHelpers.GetWorld(), found)
    return found
end

local function numbers(value, names, default, what)
    if value == nil then value = {} end
    if type(value) ~= "table" then error(what .. " must be a table", 3) end
    local read = {}
    for _, name in ipairs(names) do
        local number = value[name] == nil and default or value[name]
        if type(number) ~= "number" or number ~= number or math.abs(number) > 1e7 then
            error(("%s.%s must be a number"):format(what, name), 3)
        end
        read[name] = number + 0.0
    end
    return read
end

local AXES, TURNS = { "X", "Y", "Z" }, { "Pitch", "Yaw", "Roll" }

---Places one of the game's own meshes in the world, for this player. Call it on the game thread.
---@param path string
---@param options { place: table, rotation: table?, scale: (number|table)?, solid: boolean?, movable: boolean? }
---@return any actor nil if the game has no such mesh
---@return string? problem
function game_assets.place_asset(path, options)
    local full = full_path(path)
    if type(options) ~= "table" or type(options.place) ~= "table" then error("a mesh needs a place", 2) end
    local size = options.scale
    if type(size) == "number" then size = { X = size, Y = size, Z = size } end
    local scale = numbers(size, AXES, 1, "scale")
    for _, axis in ipairs(AXES) do
        if scale[axis] == 0 or math.abs(scale[axis]) > MOST then error(("scale.%s must be up to %d, and not 0"):format(axis, MOST), 2) end
    end
    local one = { place = numbers(options.place, AXES, 0, "place"), rotation = numbers(options.rotation, TURNS, 0, "rotation"),
        scale = scale, solid = options.solid ~= false, movable = options.movable == true }
    local mesh = game_assets.find(full, MESH)
    if not mesh then return missing("mesh", path) end
    return game_assets.spawn(UEHelpers.GetWorld(), mesh, one)
end

return game_assets

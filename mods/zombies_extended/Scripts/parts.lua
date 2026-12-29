-- Parts that are added to somebody only to be seen, on this computer.
local tools = require("tools")
local valid = tools.valid

local parts = {}

-- The game's own glowing material, which works on bodies and on simple shapes.
local GLOW = "/Game/Megascans/Surfaces/Glow/M_Bullet_Glow.M_Bullet_Glow"
parts.BODY = "/Script/Engine.SkeletalMeshComponent"
parts.SHAPE = "/Script/Engine.StaticMeshComponent"

local AT_ROOT = {
    Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
    Translation = { X = 0, Y = 0, Z = 0 },
    Scale3D = { X = 1, Y = 1, Z = 1 },
}

function parts.statics() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end

-- Not for use inside a hook, because this can load the asset: see zombies.lua.
function parts.asset_at(path)
    local asset = StaticFindObject(path)
    if not valid(asset) then asset = LoadAsset(path) end
    if not valid(asset) then error("the game has no " .. path) end
    return asset
end

function parts.plain(vector) return { X = vector.X, Y = vector.Y, Z = vector.Z } end

function parts.plus(a, b, factor)
    return { X = a.X + b.X * factor, Y = a.Y + b.Y * factor, Z = a.Z + b.Z * factor }
end

-- The direction from one point to another, and how far that is.
function parts.towards(from, to)
    local way = parts.plus(to, from, -1)
    local distance = math.max(math.sqrt(way.X * way.X + way.Y * way.Y + way.Z * way.Z), 1)
    return { X = way.X / distance, Y = way.Y / distance, Z = way.Z / distance }, distance
end

-- Adds a part to an actor. `dress` gives it its shape. The game sets the part's
-- size back to 1, so that has to be set afterwards.
function parts.add(actor, class, dress)
    local part = actor:AddComponentByClass(StaticFindObject(class), false, AT_ROOT, true)
    part:SetCollisionEnabled(0)
    part:SetGenerateOverlapEvents(false)
    part:SetCastShadow(false)
    dress(part)
    actor:FinishAddComponent(part, false, AT_ROOT)
    return part
end

function parts.remove(list, owner)
    for _, part in ipairs(list) do
        if valid(part) then part:K2_DestroyComponent(owner) end
    end
end

function parts.paint(part, colour, brightness)
    local material = part:CreateDynamicMaterialInstance(0, parts.asset_at(GLOW), FName("None"))
    material:SetVectorParameterValue(FName("Emissive Color"), colour)
    material:SetScalarParameterValue(FName("Emissive Intensity"), brightness)
    return material
end

function parts.camera_for(object)
    return parts.plain(parts.statics():GetPlayerCameraManager(object, 0):GetCameraLocation())
end

function parts.time(object) return parts.statics():GetTimeSeconds(object) end

return parts

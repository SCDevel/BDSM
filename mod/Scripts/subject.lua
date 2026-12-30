-- Puts a mesh or a material of the game on a stage.

local assets = require("assets")
local stage = require("stage")

local subject = {}

local BALL = "/Engine/BasicShapes/Sphere.Sphere"
local BALL_RADIUS = 50

---Shows an asset in the middle, at the size of the stage.
---@param actor UObject a mesh of the stage
---@return table? info what it measures, with the `scale`; nil if the game can't load it
function subject.show(on, actor, asset)
    local loaded = assets.load(asset.path)
    if not loaded then return nil end
    local component = actor.StaticMeshComponent
    if not asset.mesh then
        component:SetStaticMesh((LoadAsset(BALL)))
        component:SetMaterial(0, loaded)
        -- A material has no size; a ball is smaller in its sphere than most meshes.
        local scale = stage.RADIUS / BALL_RADIUS * 0.9
        actor:SetActorScale3D({ X = scale, Y = scale, Z = scale })
        on:put(actor, on.place)
        return { material = loaded, scale = scale }
    end
    component:SetStaticMesh(loaded)
    component:SetMaterial(0, loaded:GetMaterial(0)) -- in place of the last material
    local info = assets.measure(loaded)
    local scale = stage.RADIUS / math.max(info.radius, 0.1)
    actor:SetActorScale3D({ X = scale, Y = scale, Z = scale })
    on:put(actor, on:at(-info.middle.X * scale, -info.middle.Y * scale, -info.middle.Z * scale))
    info.scale, info.loaded = scale, loaded
    return info
end

return subject

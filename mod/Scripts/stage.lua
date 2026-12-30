-- Small studios far away from everything, where the game takes pictures of its own objects.
-- One has a camera that sees only what stands in it, a grey background and four lamps.

local core = require("BDSM.core")

local stage = {}

-- Of the engine: what a camera sees, how pictures are put on top of each other, and others.
local LIT, DEPTH, COLOUR = 2, 5, 7
local ADD, MULTIPLY = 3, 4
local ONLY_LISTED, MANUAL, ORTHOGRAPHIC, MOVABLE = 2, 2, 1, 2
local EIGHT_BITS, FLOATS = 2, 6
local NO_COLLISION = 0
local EXPOSURE = 1.3
local HIDDEN = { "Atmosphere", "Fog", "Cloud", "VolumetricFog", "MotionBlur", "TemporalAA", "AntiAliasing" }
-- Where the lamps are and how bright, as seen from a camera that looks at LAMPS_YAW. They
-- turn with it.
local LAMPS_YAW = 38.2
local LAMPS = { { -700, -480, 420, 50000 }, { -500, 700, 300, 20000 }, { 500, 0, 600, 15000 }, { 0, -300, -700, 8000 } }
local ANGLE = 30 -- how wide the camera sees
-- The picture is the lit object, and its plain colours to see dark sides too.
local LIGHT_PART, COLOUR_PART = 0.65, 0.6

stage.RADIUS = 100 -- objects are shown at this size
local DISTANCE = stage.RADIUS / math.sin(math.rad(ANGLE / 2))

local function engine(name) return StaticFindObject("/Script/Engine.Default__" .. name) end
local function rendering() return engine("KismetRenderingLibrary") end

local Stage = {}
Stage.__index = Stage

---@param number integer each has its own place
function stage.new(world, number)
    local self = setmetatable({ world = world, actors = {}, targets = {},
        place = { X = 40000.0 + number * 20000, Y = 40000.0, Z = 30000.0 } }, Stage)
    self.camera = self:add_camera()
    self.lamps = {}
    for index, lamp in ipairs(LAMPS) do
        self.lamps[index] = self:spawn("PointLight", self:at(lamp[1], lamp[2], lamp[3]))
        local light = self.lamps[index].PointLightComponent
        light:SetMobility(MOVABLE)
        light:SetAttenuationRadius(3000.0)
        light:SetIntensity(lamp[4])
        light:SetCastShadows(false)
    end
    self.background = self:add_mesh("/Engine/BasicShapes/Plane.Plane")
    self.background:SetActorScale3D({ X = 12.0, Y = 12.0, Z = 12.0 })
    self:show(self.camera, self.background)
    -- No camera sees this one.
    local component = self:add_mesh("/Engine/BasicShapes/Plane.Plane").StaticMeshComponent
    self.keeper = component:CreateDynamicMaterialInstance(0, component:GetMaterial(0), FName("None"))
    if not core.valid(self.keeper) then error("could not make a material") end
    return self
end

function Stage:at(x, y, z) return { X = self.place.X + x, Y = self.place.Y + y, Z = self.place.Z + z } end

function Stage:spawn(class, place)
    local actor = self.world:SpawnActor(StaticFindObject("/Script/Engine." .. class), place, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not core.valid(actor) then error("could not make a " .. class) end
    self.actors[#self.actors + 1] = actor
    return actor
end

function Stage:add_mesh(path)
    local actor = self:spawn("StaticMeshActor", self.place)
    actor.StaticMeshComponent:SetMobility(MOVABLE)
    -- Making the collision of some meshes again for another size takes minutes.
    actor.StaticMeshComponent:SetCollisionEnabled(NO_COLLISION)
    actor.StaticMeshComponent.bForceMipStreaming = true -- or its textures stay blurred
    actor.StaticMeshComponent:SetForcedLodModel(1) -- the finest
    if path then actor.StaticMeshComponent:SetStaticMesh((LoadAsset(path))) end
    return actor
end

---@param width? number how many centimetres it sees without perspective
function Stage:add_camera(width)
    local actor = self:spawn("SceneCapture2D", self.place)
    local camera = actor.CaptureComponent2D
    camera.bCaptureEveryFrame, camera.bCaptureOnMovement = false, false
    camera.PrimitiveRenderMode = ONLY_LISTED
    camera.FOVAngle = ANGLE
    if width then camera.ProjectionType, camera.OrthoWidth = ORTHOGRAPHIC, width end
    local look = camera.PostProcessSettings
    look.bOverride_AutoExposureMethod, look.AutoExposureMethod = true, MANUAL
    look.bOverride_AutoExposureBias, look.AutoExposureBias = true, EXPOSURE
    look.bOverride_AutoExposureApplyPhysicalCameraExposure, look.AutoExposureApplyPhysicalCameraExposure = true, false
    for _, name in ipairs({ "VignetteIntensity", "FilmGrainIntensity", "BloomIntensity", "SceneFringeIntensity" }) do
        look["bOverride_" .. name], look[name] = true, 0.0
    end
    local flags = {}
    for index, name in ipairs(HIDDEN) do flags[index] = { ShowFlagName = name, Enabled = false } end
    camera:SetShowFlagSettings(flags)
    return actor
end

function Stage:show(camera, actor) camera.CaptureComponent2D:ShowOnlyActorComponents(actor, false) end

function Stage:target(width, height, format)
    local new = rendering():CreateRenderTarget2D(self.world, width, height, format or EIGHT_BITS, { R = 0, G = 0, B = 0, A = 1 }, false, false)
    if not core.valid(new) then error("could not make a picture") end
    self.targets[#self.targets + 1] = new
    -- The engine deletes what only Lua knows, about once a minute, and then hangs when it is
    -- used. This material doesn't show them, but keeps them.
    self.keeper:SetTextureParameterValue(FName("Kept" .. #self.targets), new)
    return new
end

-- For the depth, and for colours that need fine steps.
function Stage:fine_target(width, height) return self:target(width, height, FLOATS) end

---Turns and moves an actor.
function Stage:put(actor, place, pitch, yaw)
    actor:K2_SetActorLocationAndRotation(place, { Pitch = pitch or 0.0, Yaw = yaw or 0.0, Roll = 0.0 }, false, {}, true)
end

---Looks at the middle from a side.
---@param pitch number of the camera, negative from above
---@param zoom number 1 shows the whole object
function Stage:look(pitch, yaw, zoom)
    local up, across = math.rad(pitch), math.rad(yaw)
    local X, Y, Z = math.cos(up) * math.cos(across), math.cos(up) * math.sin(across), math.sin(up)
    local away = DISTANCE / zoom
    self:put(self.camera, self:at(-X * away, -Y * away, -Z * away), pitch, yaw)
    -- Behind the object, facing the camera: a plane looks up.
    self:put(self.background, self:at(X * 160, Y * 160, Z * 160), -(90 + pitch), yaw + 180)
    local turned = math.rad(yaw - LAMPS_YAW)
    local cos, sin = math.cos(turned), math.sin(turned)
    for index, lamp in ipairs(LAMPS) do
        self:put(self.lamps[index], self:at(lamp[1] * cos - lamp[2] * sin, lamp[1] * sin + lamp[2] * cos, lamp[3]))
    end
end

function Stage:capture(camera, source, target)
    local component = camera.CaptureComponent2D
    component.CaptureSource, component.TextureTarget = source, target
    component:CaptureScene()
end

function Stage:capture_lit(camera, target) self:capture(camera, LIT, target) end
function Stage:capture_colour(camera, target) self:capture(camera, COLOUR, target) end
function Stage:capture_depth(camera, target) self:capture(camera, DEPTH, target) end

---Makes a picture ready for the menu, which takes the stored colours for linear ones. Times
---itself is close to that.
function Stage:for_menu(picture, target, width, height)
    self:compose(target, function(add)
        add(picture, 0, 0, width, height, 1)
        add(picture, 0, 0, width, height, 1, nil, MULTIPLY)
    end)
end

---Whether a picture of the depth shows something. Slow, because it waits for the graphics card.
function Stage:has_depth(target, size)
    for _, at in ipairs({ { 0.5, 0.5 }, { 0.3, 0.3 }, { 0.7, 0.3 }, { 0.3, 0.7 }, { 0.7, 0.7 } }) do
        local seen = rendering():ReadRenderTargetRawPixel(self.world, target, math.floor(at[1] * size), math.floor(at[2] * size), false)
        if seen.R ~= 0 or seen.G ~= 0 or seen.B ~= 0 then return true end
    end
    return false
end

---Puts pictures into one: `draw(add)` gets a function that adds a picture at a place, with
---its brightness. `flip` is "x" or "y" to mirror it. Everything else is black.
function Stage:compose(target, draw)
    rendering():ClearRenderTarget2D(self.world, target, { R = 0, G = 0, B = 0, A = 1 })
    local canvas, size, context = {}, {}, {}
    rendering():BeginDrawCanvasToRenderTarget(self.world, target, canvas, size, context)
    local on = canvas.Canvas or canvas
    draw(function(picture, x, y, width, height, brightness, flip, how)
        local colour = { R = brightness, G = brightness, B = brightness, A = 1 }
        local from, part = { X = flip == "x" and 1 or 0, Y = flip == "y" and 1 or 0 }, { X = flip == "x" and -1 or 1, Y = flip == "y" and -1 or 1 }
        on:K2_DrawTexture(picture, { X = x, Y = y }, { X = width, Y = height }, from, part, colour, how or ADD, 0, { X = 0.5, Y = 0.5 })
    end)
    rendering():EndDrawCanvasToRenderTarget(self.world, context)
end

---Takes the picture of the object with its light and its colours.
function Stage:shoot(lit, colour, target, width, height, others)
    self:capture_lit(self.camera, lit)
    self:capture_colour(self.camera, colour)
    self:compose(target, function(add)
        add(lit, 0, 0, width, height, LIGHT_PART)
        add(colour, 0, 0, width, height, COLOUR_PART)
        if others then others(add) end
    end)
end

function Stage:export(target, folder, name) rendering():ExportRenderTarget(self.world, target, folder, name) end

function Stage:is_valid() return core.valid(self.world) and core.valid(self.actors[1]) end

function Stage:remove()
    for _, actor in ipairs(self.actors) do
        if core.valid(actor) then actor:K2_DestroyActor() end
    end
    -- The engine forgets the pictures when the menu doesn't show them anymore.
    self.actors, self.targets = {}, {}
end

return stage

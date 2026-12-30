-- Shows one asset on the page as a live picture that can be turned.

local stage = require("stage")
local subject = require("subject")

local viewer = {}

viewer.WIDTH, viewer.HEIGHT = 880, 500
local SETTLE = 60 -- drawings after a change, because textures get sharp step by step
local IDLE = 3000 -- milliseconds without a drawing until the stage is removed
local TURN, DRAG = 0.6, 0.4 -- degrees per drawing, and per pixel of the mouse
-- Centimetres: how tall and wide the figure is, and how far beside the mesh.
local PERSON, FIGURE_WIDTH, SPACE = 180, 42, 50
-- A simple figure of shapes, for PERSON: shape, size and place in centimetres.
local FIGURE = {
    { "Sphere", 24, 24, 26, 167 }, { "Cylinder", 26, 42, 64, 122 }, { "Cylinder", 24, 32, 90, 45 },
}

local set = { zoom = 1.0, turning = true, person = false } -- by the player
local current -- the stage with what is on it

local function remove()
    if current then current.on:remove() end
    current = nil
end

local function add_figure(now)
    now.figure = {}
    for index, part in ipairs(FIGURE) do
        local actor = now.on:add_mesh(("/Engine/BasicShapes/%s.%s"):format(part[1], part[1]))
        now.on:show(now.on.camera, actor)
        now.figure[index] = actor
    end
end

-- Puts the mesh in the middle, or the mesh and the figure beside it on the same ground, as
-- large as they fit.
local function arrange(now)
    local size = now.info and now.info.size -- materials have none
    local shown = set.person and size ~= nil
    if shown and not now.figure then add_figure(now) end
    for _, actor in ipairs(now.figure or {}) do actor:SetActorHiddenInGame(not shown) end
    if not size then return end
    local on, middle = now.on, now.info.middle
    local beside, ground = size.Y / 2 + SPACE, -size.Z / 2
    local radius, across, up = now.info.radius, 0, 0 -- of everything, and where its middle is
    if shown then
        local width, height = size.Y + SPACE + FIGURE_WIDTH / 2, math.max(size.Z, PERSON)
        radius = math.sqrt(size.X ^ 2 + width ^ 2 + height ^ 2) / 2
        across, up = width / 2 - size.Y / 2, height / 2 + ground
    end
    local scale = stage.RADIUS / math.max(radius, 0.1)
    now.object:SetActorScale3D({ X = scale, Y = scale, Z = scale })
    on:put(now.object, on:at(-middle.X * scale, -(middle.Y + across) * scale, -(middle.Z + up) * scale))
    if not shown then return end
    for index, actor in ipairs(now.figure) do
        local part = FIGURE[index]
        actor:SetActorScale3D({ X = part[2] / 100 * scale, Y = part[3] / 100 * scale, Z = part[4] / 100 * scale })
        on:put(actor, on:at(0, (beside - across) * scale, (ground + part[5] - up) * scale))
    end
end

---Shows an asset. Returns the texture for the page, and what the asset measures or nil if
---the game can't load it.
function viewer.show(world, asset)
    if current and not current.on:is_valid() then current = nil end
    if not current then
        local on = stage.new(world, 0)
        current = { on = on, object = on:add_mesh(), pitch = -20.0, yaw = 35.0,
            target = on:fine_target(viewer.WIDTH, viewer.HEIGHT) }
        for _, name in ipairs({ "lit", "colour", "both" }) do current[name] = on:target(viewer.WIDTH, viewer.HEIGHT) end
        on:show(on.camera, current.object)
        local now = current
        local handle
        now.drawn = os.clock()
        handle = LoopInGameThreadWithDelay(1000, function()
            if now == current and os.clock() - now.drawn < IDLE / 1000 then return end
            CancelDelayedAction(handle)
            if now == current then remove() end
        end)
    end
    if current.asset ~= asset then
        current.asset, current.info = asset, subject.show(current.on, current.object, asset)
        set.zoom = 1.0
        current.object:SetActorHiddenInGame(current.info == nil)
        arrange(current)
    end
    current.settle, current.drawn = SETTLE, os.clock()
    return current.target, current.info
end

---Draws the picture again. `x` and `y` are how far the player dragged it.
function viewer.update(x, y)
    local now = current
    if not now or not now.on:is_valid() then return end
    now.drawn = os.clock()
    if x ~= 0 or y ~= 0 then
        set.turning, now.settle = false, SETTLE
        now.yaw = (now.yaw + x * DRAG) % 360
        now.pitch = math.max(-85, math.min(60, now.pitch - y * DRAG))
    elseif set.turning then
        now.yaw = (now.yaw + TURN) % 360
    elseif now.settle <= 0 then
        return
    end
    now.settle = now.settle - 1
    -- The camera sees less above and below than on the sides.
    now.on:look(now.pitch, now.yaw, set.zoom * viewer.HEIGHT / viewer.WIDTH)
    now.on:shoot(now.lit, now.colour, now.both, viewer.WIDTH, viewer.HEIGHT)
    now.on:for_menu(now.both, now.target, viewer.WIDTH, viewer.HEIGHT)
end

---What the player can set: `zoom`, `turning` and `person`.
function viewer.get(name) return set[name] end
function viewer.set(name, value)
    set[name] = value
    if not current then return end
    current.settle = SETTLE
    if name == "person" then arrange(current) end
end

viewer.close = remove

return viewer

-- What special ammo looks like: borders around bodies and fire on them. Each
-- player's computer draws these for itself. `visuals.step` keeps them going in every
-- frame.
local tools, parts = require("tools"), require("parts")
local valid, plain, plus, towards = tools.valid, parts.plain, parts.plus, parts.towards
local add_part, remove = parts.add, parts.remove

local visuals = {}

-- What can be adjusted.
local look = {
    border_colour = { R = 0.03, G = 0.25, B = 1, A = 1 }, border_glow = 0.25,
    border_width = 0.002, -- of the distance, so that it looks as wide from everywhere
    border_behind = 45,   -- centimetres, more than a body is deep
    fire_pause = 0.18,        -- seconds between bursts of fire; half of it is twice as bright
    fire_size = { 0.2, 0.42 }, -- of the game's explosion
    fire_out = 6,             -- centimetres from the middle of a limb, to each side
    fire_sparks = 6,          -- only every sixth burst has some
}

-- The game's own explosion. Only its fireballs and sparks are used.
local FIRE = "/Game/BallisticsVFX/Particles/Particles/P_Explosion.P_Explosion"
local UNWANTED, SPARKS = { "Shockwave", "fire_light", "Smoke" }, "Sparks"

-- Borders --------------------------------------------------------------------

-- The game has nothing that draws a border. So four glowing copies of the body
-- stand behind it, each a little to one side: only their edges can be seen.
local SIDES = { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }
local MOST_PARTS = 3 -- a body and its clothes
local borders = {} -- by the target's name

-- The parts of a body that others can see.
local function visible_parts(target)
    local found, class = {}, StaticFindObject(parts.BODY)
    local function search(part)
        if #found < MOST_PARTS and part:IsA(class) and part:IsVisible() and not part.bOnlyOwnerSee
            and valid(part:GetSkeletalMeshAsset()) then
            found[#found + 1] = part
        end
        for index = 0, part:GetNumChildrenComponents() - 1 do
            local child = part:GetChildComponent(index)
            if valid(child) and child:GetOwner():GetAddress() == target:GetAddress() then search(child) end
        end
    end
    search(target.Mesh)
    return found
end

local function add_border(name, target)
    local border = { target = target, copies = {}, sides = {} }
    borders[name] = border
    for _, original in ipairs(visible_parts(target)) do
        for _, side in ipairs(SIDES) do
            local copy = add_part(target, parts.BODY, function(part)
                part:SetSkeletalMeshAsset(original:GetSkeletalMeshAsset())
                local material = parts.paint(part, look.border_colour, look.border_glow)
                for index = 1, part:GetNumMaterials() - 1 do part:SetMaterial(index, material) end
            end)
            border.copies[#border.copies + 1] = copy
            copy:K2_AttachToComponent(original, FName("None"), 2, 2, 2, false) -- moves along with it
            copy:SetLeaderPoseComponent(target.Mesh, true, false)
            border.sides[#border.copies] = { x = side[1], y = side[2], original = original }
        end
    end
    if #border.copies == 0 then error("this body has nothing to see") end
end

-- Seen from the camera, a copy that is further away and larger by the same
-- factor covers exactly the same place.
local function place_border(border, camera)
    for index, copy in ipairs(border.copies) do
        local side = border.sides[index]
        if valid(copy) and valid(side.original) then
            local place = plain(side.original:K2_GetComponentLocation())
            local way, distance = towards(camera, place)
            local flat = math.max(math.sqrt(way.X * way.X + way.Y * way.Y), 0.001)
            local right = { X = -way.Y / flat, Y = way.X / flat, Z = 0 }
            local up = { X = -way.Z * right.Y, Y = way.Z * right.X, Z = way.X * right.Y - way.Y * right.X }
            local factor = 1 + look.border_behind / distance
            local width = distance * look.border_width * factor
            place = plus(camera, way, distance * factor)
            place = plus(plus(place, right, side.x * width), up, side.y * width)
            copy:K2_SetWorldLocation(place, false, {}, false)
            copy:SetRelativeScale3D({ X = factor, Y = factor, Z = factor })
        end
    end
end

-- Fire -----------------------------------------------------------------------

local PLACES = { "Pelvis", "spine_03", "neck_01", "UpperArm_L", "UpperArm_R", "Hand_L", "Hand_R", "Thigh_L", "Thigh_R",
    "calf_l", "calf_r" }
local fires = {} -- by the target's name

local function between(range) return range[1] + math.random() * (range[2] - range[1]) end

local function add_fire(name, target)
    local fire = { target = target, bones = {}, bursts = 0 }
    fires[name] = fire
    for _, bone in ipairs(PLACES) do
        if target.Mesh:DoesSocketExist(FName(bone)) then fire.bones[#fire.bones + 1] = bone end
    end
    if #fire.bones == 0 then error("this body has no places for fire") end
    parts.asset_at(FIRE)
end

-- Small bursts of fire, one limb after the other. They end by themselves.
local function feed_fire(fire)
    local now = parts.time(fire.target)
    if fire.next and now < fire.next then return end
    fire.next = now + look.fire_pause
    fire.bursts = fire.bursts + 1
    local size, out = between(look.fire_size), { -look.fire_out, look.fire_out }
    local burst = parts.statics():SpawnEmitterAttached(parts.asset_at(FIRE), fire.target.Mesh,
        FName(fire.bones[fire.bursts % #fire.bones + 1]), { X = between(out), Y = between(out), Z = between(out) },
        { Pitch = 0, Yaw = 0, Roll = 0 }, { X = size, Y = size, Z = size }, 0, true, 0, true)
    if not valid(burst) then return end
    for _, part in ipairs(UNWANTED) do burst:SetEmitterEnable(FName(part), false) end
    if fire.bursts % look.fire_sparks ~= 0 then burst:SetEmitterEnable(FName(SPARKS), false) end
end

-- For special.lua --------------------------------------------------------------

local wanted = { [borders] = {}, [fires] = {} } -- who should have them, by name

local function hide(all, name)
    local shown = all[name]
    all[name], wanted[all][name] = nil, nil
    if shown and valid(shown.target) then remove(shown.copies or {}, shown.target) end
end

local function show(target, on, all, what, add)
    local name = target:GetFullName()
    if not on then return hide(all, name) end
    if wanted[all][name] then return end
    -- It would be in the way of one's own view. For the host, the game also calls
    -- zombies locally controlled.
    if tools.is_a(target, tools.PLAYER) and target:IsLocallyControlled() then return end
    wanted[all][name] = true
    ExecuteInGameThreadWithDelay(1, function()
        -- Over already.
        if not wanted[all][name] or all[name] or not valid(target) then return end
        if not tools.try(what, add, name, target) then
            hide(all, name)
            wanted[all][name] = true -- it would fail again and again
        end
    end)
end

-- A border around a body, or none. Fine inside a hook, like `burn`.
function visuals.border(target, on) show(target, on, borders, "a border", add_border) end

function visuals.burn(target, on) show(target, on, fires, "fire", add_fire) end

local function place_all(all, place)
    for name, shown in pairs(all) do
        if not valid(shown.target) then
            all[name], wanted[all][name] = nil, nil
        elseif not tools.try("keeping effects in place", place, shown, parts.camera_for(shown.target)) then
            hide(all, name)
        end
    end
end

-- In every frame.
function visuals.step()
    if next(borders) then place_all(borders, place_border) end
    if next(fires) then place_all(fires, feed_fire) end
end

function visuals.left_match()
    -- Emptied, not replaced: what was started just before still looks here.
    for _, all in ipairs({ borders, fires, wanted[borders], wanted[fires] }) do
        for key in pairs(all) do all[key] = nil end
    end
end

return visuals

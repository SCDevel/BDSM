-- What special ammo does to zombies and, in other modes, to enemy players. The
-- host decides about damage. Lights, flames and slowing are set on every player's
-- computer, from the hits that the game sends to everyone with each shot.
local tools, kinds = require("tools"), require("kinds")
local valid = tools.valid

local special = {}

local LIGHTS = {
    tracer = { intensity = 30, radius = 700, colour = { R = 1, G = 0.85, B = 0.6, A = 1 } },
    incendiary = { intensity = 15, radius = 400, colour = { R = 1, G = 0.35, B = 0.05, A = 1 } },
    cryogenic = { intensity = 10, radius = 300, colour = { R = 0.3, G = 0.7, B = 1, A = 1 } },
}

local ZOMBIE = "/Game/BodycamZombies/ZombieAI/Zombie.Zombie_C"
local FIRE = "/Game/BodycamCore/AbilitySystem/Abilities/Weapons/Fire/GA_Fire_Base.GA_Fire_Base_C"
local SHOT = "/Game/BodycamWeapons/Core/Blueprint/WEP.WEP_C:Multicast - ProcessCosmeticData"
-- Where the hits are in what the game sends with a shot.
local HITS, HIT = "ImpactHits_13_24D7265B42A438FA8A9668AF915D9E67", "ImpactHit_8_C2C935CC492071E7D8DA739EACFC6FEB"
local KILL = "/Game/BodycamCore/AbilitySystem/GameplayEffects/GE_InstantKill.GE_InstantKill_C"
local BULLETS =
"/Game/BallisticsVFX/FXSpawnerBlueprints/FXSpawners/FXMaterialDataTable_GenericBullets.FXMaterialDataTable_GenericBullets"
-- The part of its damage that a bullet keeps behind a material.
local KEEPS = "Absorbance_119_E906A72E4D061790AAA8D59C0A9C5580"

-- A gun's kind has to reach the other players. The game sends them each gun's
-- list of tags, so that list holds this harmless tag as often as the kind's place.
local MARK = "SetByCaller.DamageMultiplier"
-- Places of these values among those that the game sends to other players.
local ITEM_TAGS, HEALTH = 10, 0

function special.mark(gun, place)
    local tags = gun.ItemTags.GameplayTags
    for _ = 1, place do tags[#tags + 1].TagName = FName(MARK) end
    tools.changed(gun, ITEM_TAGS, "ItemTags")
end

-- Changes the kind of a gun that may have one already; nil is normal ammo.
function special.change(gun, place)
    local tags, others = gun.ItemTags.GameplayTags, {}
    for index = 1, #tags do
        local name = tags[index].TagName:ToString()
        if name ~= MARK then others[#others + 1] = name end
    end
    tags:Empty()
    for index, name in ipairs(others) do tags[index].TagName = FName(name) end
    special.mark(gun, place or 0)
    gun:FlushNetDormancy()
end

-- The kind of ammo in this gun, or nil.
function special.of(gun)
    local tags, count = gun.ItemTags.GameplayTags, 0
    for index = 1, #tags do
        if tags[index].TagName:ToString() == MARK then count = count + 1 end
    end
    return kinds.list[count]
end

-- Time is counted in steps of half a second.
local function steps_of(seconds) return math.max(1, math.floor(seconds * 2 + 0.5)) end

-- Who burns, is slowed or lit, by name.
local affected = {}

local function state_of(target)
    local name = target:GetFullName()
    affected[name] = affected[name] or { target = target }
    return affected[name]
end

local function put_out(state)
    for _, flame in ipairs(state.flames or {}) do
        if valid(flame) then flame:K2_DestroyComponent(state.target) end
    end
    state.flames = nil
    if state.light and valid(state.light) then state.light:K2_DestroyComponent(state.target) end
    state.light, state.look = nil, nil
end

local function light_up(state, id, seconds)
    local look = LIGHTS[id]
    state.light_steps = steps_of(seconds)
    if state.look == look and valid(state.light) then return end
    put_out(state)
    -- In front of the head: from inside the body it would not light the zombie.
    local place = {
        Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
        Translation = { X = 70, Y = 0, Z = 90 },
        Scale3D = { X = 1, Y = 1, Z = 1 },
    }
    local light = state.target:AddComponentByClass(StaticFindObject("/Script/Engine.PointLightComponent"), false, place, true)
    light:SetMobility(2) -- movable
    light:SetCastShadows(false)
    light:SetIntensity(look.intensity)
    light:SetAttenuationRadius(look.radius)
    light:SetLightColor(look.colour, true)
    state.target:FinishAddComponent(light, false, place)
    state.light, state.look = light, look
end

-- The game's own bursts of ice and of glowing drops, where a bullet hits. Ice
-- also comes from the body again and again while it is slowed.
local IMPACTS = "/Game/BallisticsVFX/Particles/Impacts/DynamicImpacts/"
local ICE = IMPACTS .. "Ice/Ice_impact_2_Dyn.Ice_impact_2_Dyn"
local GLOW = IMPACTS .. "Lava/Lava_impact_Dyn.Lava_impact_Dyn"
local CHEST = 40 -- above the hips, in centimetres
-- A candle's flame, much larger. Heights are from the middle of the body.
local FLAME = "/Game/Cemetery/Effects/Fire_01/ps_Fire_01_02_Candle_noLight.ps_Fire_01_02_Candle_noLight"
local FLAMES = { { X = 15, Y = 10, Z = -20 }, { X = 10, Y = -12, Z = 20 }, { X = 5, Y = 0, Z = 55 } }
local FLAME_SIZE = 10
local NO_TURN = { Pitch = 0, Yaw = 0, Roll = 0 }
local function same_size(size) return { X = size, Y = size, Z = size } end

-- Not for use inside a hook, because this can load the effect: see main.lua.
local function effect_at(path)
    local effect = StaticFindObject(path)
    if not valid(effect) then effect = LoadAsset(path) end
    if not valid(effect) or not effect:IsA(StaticFindObject("/Script/Engine.ParticleSystem")) then
        error("the game has no effect " .. path)
    end
    return effect
end

local function statics() return StaticFindObject("/Script/Engine.Default__GameplayStatics") end

local function show_burst(target, path, place, size)
    statics():SpawnEmitterAtLocation(target, effect_at(path), place, NO_TURN, same_size(size), true, 0, true)
end

-- Flames that stay on the body until `put_out`.
local function set_alight(state)
    if state.flames or state.target:IsLocallyControlled() then return end -- it would block one's own view
    state.flames = {}
    ExecuteInGameThreadWithDelay(1, function()
        tools.try("flames", function()
            -- Put out already, or by other ammo.
            if not state.flames or state.look ~= LIGHTS.incendiary or not valid(state.target) then return end
            local effect = effect_at(FLAME)
            for _, place in ipairs(FLAMES) do
                state.flames[#state.flames + 1] = statics():SpawnEmitterAttached(effect, state.target.CapsuleComponent,
                    FName("None"), place, NO_TURN, same_size(FLAME_SIZE), 0, true, 0, true)
            end
        end)
    end)
end

local function burst(state, hit, path, size)
    if state.bursting then return end -- one per shot, also for shotguns
    local point = hit.ImpactPoint
    local place = { X = point.X, Y = point.Y, Z = point.Z }
    state.bursting = true
    ExecuteInGameThreadWithDelay(1, function()
        state.bursting = nil
        tools.try("an effect where a bullet hits", function()
            if valid(state.target) then show_burst(state.target, path, place, size) end
        end)
    end)
end

local function breathe_frost(state)
    local hips = state.target.Mesh:GetSocketLocation(FName("Pelvis"))
    show_burst(state.target, ICE, { X = hips.X, Y = hips.Y, Z = hips.Z + CHEST }, 1)
end

local function end_cold(state)
    state.cold_steps = nil
    state.target.CustomTimeDilation = 1.0
end

local function is_dead(target) return target.WW_SurvivorStatus:IsDeadOrDying() end

-- Whether special ammo of `shooter` affects this player. Set by main.lua.
function special.is_enemy() return false end

-- The living zombie or enemy that was hit, or nil.
local function target_of(hit, shooter)
    local part = hit.Component:Get()
    local target = valid(part) and part:GetOwner()
    if not valid(target) then return end
    if not tools.is_a(target, ZOMBIE) and not (tools.is_a(target, tools.PLAYER) and special.is_enemy(shooter, target)) then
        return
    end
    if not is_dead(target) then return target end
end

-- What everyone sees. A hit that is reported twice only starts the time again.
local shown = {
    incendiary = function(state, options, hit)
        burst(state, hit, GLOW, 0.6)
        light_up(state, "incendiary", options.burn_time)
        set_alight(state)
    end,
    tracer = function(state, options)
        light_up(state, "tracer", options.tracer_time)
        state.marked_steps = state.light_steps
    end,
    cryogenic = function(state, options, hit)
        burst(state, hit, ICE, 1.5)
        light_up(state, "cryogenic", options.cold_time)
        state.cold_steps = state.light_steps
        -- Also slowed for guests, or the zombie would jump back and forth there.
        state.target.CustomTimeDilation = options.cold_speed / 100
    end,
}

-- Once per match and kind in the log, to see that hits arrive here.
local seen = {}
local function show(id, target, options, hit)
    if not seen[id] then
        seen[id] = true
        tools.say("first hit with %s ammo", id)
    end
    shown[id](state_of(target), options, hit)
end

-- After a shot, on every player's computer.
local function shot(gun, data, options)
    local kind = special.of(gun)
    if not kind or not shown[kind.id] then return end
    local hits = data[HITS]
    for index = 1, #hits do
        local hit = hits[index][HIT]
        local target = target_of(hit, gun.CharacterOwner)
        if target then show(kind.id, target, options, hit) end
    end
end

-- After the game has handled a bullet that hit something. This runs for the host
-- and for the player who shoots.
local repeating = false
local function struck(ability, hit, damage, options)
    if repeating or not valid(ability.WEP) then return end
    local kind = special.of(ability.WEP)
    if not kind and not next(affected) then return end
    local target = target_of(hit, ability:GetAvatarActorFromActorInfo())
    if not target then return end
    local id = kind and kind.id
    local known = affected[target:GetFullName()]

    if target:HasAuthority() then
        local extra = id == "hollow" and options.hollow_damage or 0
        if known and known.marked_steps then extra = extra + options.tracer_damage end
        if extra > 0 then
            -- The game works out the same hit again, for the extra part.
            repeating = true
            local ok, problem = pcall(function() ability:ProcessHitEvent(hit, damage * extra / 100) end)
            repeating = false
            if not ok then error(problem) end
            if is_dead(target) then return end
        end
        if id == "incendiary" then
            local state = state_of(target)
            state.burn_steps = steps_of(options.burn_time)
            state.burn_share = options.burn_damage / 100 / state.burn_steps
            state.shooter = ability:GetAbilitySystemComponentFromActorInfo()
        end
    end
    if shown[id] then show(id, target, options, hit) end
end

local function burn(state)
    state.burn_steps = state.burn_steps > 1 and state.burn_steps - 1 or nil
    local target = state.target
    if tools.is_immune(target) then return end
    local health, loss = target.CharacterSet.Health, target.WW_SurvivorStatus:GetMaxHealth() * state.burn_share
    local left = health.CurrentValue - loss
    if left > 0 then
        health.BaseValue, health.CurrentValue = left, left
        tools.changed(target.CharacterSet, HEALTH, "Health")
    else
        -- Through the game, so that the shooter gets the kill, if still there.
        local killer = valid(state.shooter) and state.shooter or target.AbilitySystemComponent
        killer:BP_ApplyGameplayEffectToTarget(StaticFindObject(KILL), target.AbilitySystemComponent, 1.0, {})
    end
end

local function is_over(state) return not (state.burn_steps or state.cold_steps or state.marked_steps or state.light) end

local function step_target(state)
    if is_dead(state.target) then
        put_out(state)
        end_cold(state)
        state.burn_steps, state.marked_steps = nil, nil
        return
    end
    if state.burn_steps then burn(state) end
    if state.cold_steps then
        state.cold_steps = state.cold_steps - 1
        if state.cold_steps <= 0 then
            end_cold(state)
        elseif state.cold_steps % 2 == 0 then
            tools.try("frost on a body", breathe_frost, state)
        end
    end
    if state.marked_steps then
        state.marked_steps = state.marked_steps > 1 and state.marked_steps - 1 or nil
    end
    if state.light then
        state.light_steps = state.light_steps - 1
        if state.light_steps <= 0 then put_out(state) end
    end
end

-- Armor piercing changes what bullets keep behind each material, on the machine
-- of the player who shoots and only while they hold such a gun. In the normal
-- game a bullet keeps 90 % behind a body and about 30 % behind a wall.
local kept, walls = {}, nil -- the game's own values, by row; what is set for walls
local function set_piercing(wanted)
    if wanted == walls then return end
    local rows = StaticFindObject(BULLETS)
    if not valid(rows) then return end
    for name, value in pairs(kept) do rows:FindRow(name)[KEEPS] = value end
    kept, walls = {}, wanted
    if not wanted then return end
    local soft = { SurfaceType8 = true, SurfaceType61 = true, ZombieHead = true, ZombieBody = true } -- flesh, helmets
    local names = { "Default", "ZombieHead", "ZombieBody" }
    for surface = 1, 62 do names[#names + 1] = "SurfaceType" .. surface end
    for _, name in ipairs(names) do
        local row = rows:FindRow(name)
        -- Nothing gets through a material with 0, for example the ground.
        if row and row[KEEPS] > 0 then
            kept[name] = row[KEEPS]
            row[KEEPS] = soft[name] and 1.0 or math.max(row[KEEPS], wanted)
        end
    end
end

-- Every half second. `gun`: what the player at this computer has in hand, if any.
function special.step(gun, options)
    local kind = gun and special.of(gun)
    set_piercing(kind and kind.id == "piercing" and options.piercing_walls / 100 or nil)

    for name, state in pairs(affected) do
        if not valid(state.target) then
            affected[name] = nil
        elseif not tools.try("a target", step_target, state) or is_over(state) then
            affected[name] = nil
        end
    end
end

function special.left_match()
    affected, seen = {}, {}
    set_piercing(nil)
end

-- Blueprint functions to follow, see main.lua.
function special.hooks(options)
    return {
        [FIRE .. ":ProcessHitEvent"] = function(self, hit, damage)
            struck(self:get(), hit:get(), damage:get(), options)
        end,
        [SHOT] = function(self, data) shot(self:get(), data:get(), options) end,
    }
end

return special

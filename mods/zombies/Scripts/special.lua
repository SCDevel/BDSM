-- What special ammo does. The host decides about damage and speed. The lights
-- are only seen by the host and by the player who shoots.
local tools, kinds = require("tools"), require("kinds")
local valid = tools.valid

local special = {}

-- Durations are in steps of half a second.
local HOLLOW_EXTRA = 0.6                       -- 60 % more damage
local BURN = { steps = 10, share = 0.05 }      -- of the zombie's full health, per step
local COLD = { steps = 8, pace = 0.4 }
local FAR_RUSH = 0.25                          -- how much of the usual rush is left
local WALL_KEEPS = 0.6                         -- damage left behind a wall, at least
local LIGHTS = {
    tracer = { steps = 16, intensity = 30, radius = 700, colour = { R = 1, G = 0.85, B = 0.6, A = 1 } },
    incendiary = { steps = BURN.steps, intensity = 15, radius = 400, colour = { R = 1, G = 0.35, B = 0.05, A = 1 } },
    cryogenic = { steps = COLD.steps, intensity = 10, radius = 300, colour = { R = 0.3, G = 0.7, B = 1, A = 1 } },
}

local ZOMBIE = "/Game/BodycamZombies/ZombieAI/Zombie.Zombie_C"
local NORMAL_ZOMBIE = "/Game/BodycamZombies/ZombieAI/BP_NormalZombie.BP_NormalZombie_C"
local FIRE = "/Game/BodycamCore/AbilitySystem/Abilities/Weapons/Fire/GA_Fire_Base.GA_Fire_Base_C"
local KILL = "/Game/BodycamCore/AbilitySystem/GameplayEffects/GE_InstantKill.GE_InstantKill_C"
local BULLETS =
"/Game/BallisticsVFX/FXSpawnerBlueprints/FXSpawners/FXMaterialDataTable_GenericBullets.FXMaterialDataTable_GenericBullets"
-- The part of its damage that a bullet keeps behind a material.
local KEEPS = "Absorbance_119_E906A72E4D061790AAA8D59C0A9C5580"

-- A gun's kind has to reach the other players. The game sends them each gun's
-- list of tags, so that list holds this harmless tag as often as the kind's place.
local MARK = "SetByCaller.DamageMultiplier"

function special.mark(gun, place)
    local tags = gun.ItemTags.GameplayTags
    for _ = 1, place do tags[#tags + 1].TagName = FName(MARK) end
end

-- The kind of ammo in this gun, or nil.
function special.of(gun)
    local tags, count = gun.ItemTags.GameplayTags, 0
    for index = 1, #tags do
        if tags[index].TagName:ToString() == MARK then count = count + 1 end
    end
    return kinds.list[count]
end

-- Zombies that burn, are slowed or lit, by name.
local affected = {}

local function state_of(zombie)
    local name = zombie:GetFullName()
    affected[name] = affected[name] or { zombie = zombie }
    return affected[name]
end

local function put_out(state)
    if state.light and valid(state.light) then state.light:K2_DestroyComponent(state.zombie) end
    state.light, state.look = nil, nil
end

local function light_up(state, id)
    local look = LIGHTS[id]
    state.light_steps = look.steps
    if state.look == look and valid(state.light) then return end
    put_out(state)
    -- In front of the head: from inside the body it would not light the zombie.
    local place = {
        Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
        Translation = { X = 70, Y = 0, Z = 90 },
        Scale3D = { X = 1, Y = 1, Z = 1 },
    }
    local light = state.zombie:AddComponentByClass(StaticFindObject("/Script/Engine.PointLightComponent"), false, place, true)
    light:SetMobility(2) -- movable
    light:SetCastShadows(false)
    light:SetIntensity(look.intensity)
    light:SetAttenuationRadius(look.radius)
    light:SetLightColor(look.colour, true)
    state.zombie:FinishAddComponent(light, false, place)
    state.light, state.look = light, look
end

local function end_cold(state)
    state.cold_steps = nil
    state.zombie.CustomTimeDilation = 1.0
end

local repeating = false
local effects = {
    -- The game works out the same hit again, for the extra part of the damage.
    hollow = function(state, ability, hit, damage)
        if not state.zombie:HasAuthority() then return end
        repeating = true
        local ok, problem = pcall(function() ability:ProcessHitEvent(hit, damage * HOLLOW_EXTRA) end)
        repeating = false
        if not ok then error(problem) end
    end,
    incendiary = function(state, ability)
        if state.zombie:HasAuthority() then
            state.burn_steps, state.shooter = BURN.steps, ability:GetAbilitySystemComponentFromActorInfo()
        end
        light_up(state, "incendiary")
    end,
    cryogenic = function(state)
        if state.zombie:HasAuthority() then
            state.cold_steps = COLD.steps
            state.zombie.CustomTimeDilation = COLD.pace
        end
        light_up(state, "cryogenic")
    end,
    tracer = function(state) light_up(state, "tracer") end,
}

local function is_dead(zombie) return zombie.WW_SurvivorStatus:IsDeadOrDying() end

-- After the game has handled a bullet that hit something.
local function struck(ability, hit, damage)
    if repeating or not valid(ability.WEP) then return end
    local kind = special.of(ability.WEP)
    local effect = kind and effects[kind.id]
    local part = effect and hit.Component:Get()
    if not valid(part) then return end
    local zombie = part:GetOwner()
    if not valid(zombie) or not zombie:IsA(StaticFindObject(ZOMBIE)) or is_dead(zombie) then return end
    effect(state_of(zombie), ability, hit, damage)
end

local function burn(state)
    state.burn_steps = state.burn_steps > 1 and state.burn_steps - 1 or nil
    local zombie = state.zombie
    local health, loss = zombie.CharacterSet.Health, zombie.WW_SurvivorStatus:GetMaxHealth() * BURN.share
    local left = health.CurrentValue - loss
    if left > 0 then
        health.BaseValue, health.CurrentValue = left, left
    elseif valid(state.shooter) then
        -- Through the game, so that the shooter gets the kill.
        state.shooter:BP_ApplyGameplayEffectToTarget(StaticFindObject(KILL), zombie.AbilitySystemComponent, 1.0, {})
    end
end

local function step_zombie(state)
    if state.burn_steps then burn(state) end
    if state.cold_steps then
        state.cold_steps = state.cold_steps - 1
        if state.cold_steps <= 0 then end_cold(state) end
    end
    if state.light then
        state.light_steps = state.light_steps - 1
        if state.light_steps <= 0 then put_out(state) end
    end
end

-- Zombies that are far away run to the player and walk once they are near. This
-- slows that run for those who go for a player with a subsonic gun.
local quiet = {} -- players with such a gun in hand, by name
local function speed_set(zombie)
    if not next(quiet) or not valid(zombie.TargetToGo) or not quiet[zombie.TargetToGo:GetFullName()] then return end
    local movement, pace = zombie.CharacterMovement, zombie.Speed
    if movement.MaxWalkSpeed > pace then movement.MaxWalkSpeed = pace + (movement.MaxWalkSpeed - pace) * FAR_RUSH end
end

-- Armor piercing changes what bullets keep behind each material, on the machine
-- of the player who shoots and only while they hold such a gun. In the normal
-- game a bullet keeps 90 % behind a body and about 30 % behind a wall.
local kept = {} -- the game's own values, by row
local function set_piercing(on)
    if on == (next(kept) ~= nil) then return end
    local rows = StaticFindObject(BULLETS)
    if not valid(rows) then return end
    if not on then
        for name, value in pairs(kept) do rows:FindRow(name)[KEEPS] = value end
        kept = {}
        return
    end
    local soft = { SurfaceType8 = true, SurfaceType61 = true, ZombieHead = true, ZombieBody = true } -- flesh, helmets
    local names = { "Default", "ZombieHead", "ZombieBody" }
    for surface = 1, 62 do names[#names + 1] = "SurfaceType" .. surface end
    for _, name in ipairs(names) do
        local row = rows:FindRow(name)
        -- Nothing gets through a material with 0, for example the ground.
        if row and row[KEEPS] > 0 then
            kept[name] = row[KEEPS]
            row[KEEPS] = soft[name] and 1.0 or math.max(row[KEEPS], WALL_KEEPS)
        end
    end
end

-- Every half second. `held` lists the players' pawns with the gun in their hand.
function special.step(held)
    quiet = {}
    local piercing = false
    for _, player in ipairs(held) do
        local kind = special.of(player.gun)
        if kind and kind.id == "subsonic" then quiet[player.pawn:GetFullName()] = true end
        if kind and kind.id == "piercing" and player.pawn:IsLocallyControlled() then piercing = true end
    end
    set_piercing(piercing)

    for name, state in pairs(affected) do
        if not valid(state.zombie) then
            affected[name] = nil
        elseif is_dead(state.zombie) then
            put_out(state)
            end_cold(state)
            affected[name] = nil
        else
            step_zombie(state)
            if not (state.burn_steps or state.cold_steps or state.light) then affected[name] = nil end
        end
    end
end

function special.left_match()
    affected, quiet = {}, {}
    set_piercing(false)
end

-- Blueprint functions to follow, see main.lua.
special.hooks = {
    [FIRE .. ":ProcessHitEvent"] = function(self, hit, damage) struck(self:get(), hit:get(), damage:get()) end,
    [NORMAL_ZOMBIE .. ":AdaptSpeed"] = function(self) speed_set(self:get()) end,
}

return special

-- Plays through the zombies mod with stand-ins for the game and UE4SS.
-- Run from the repository: lua tests/lua/zombies.lua
package.path = "mods/zombies_extended/Scripts/?.lua;" .. package.path

local options = {
    limit_ammo = true, starting_magazines = 3.0, min_magazines = 5.0, max_magazines = 5.0, box_refill = "every round",
    red_boxes = true, red_ammo = 1.5, red_first = 3.0, red_every = 2.0, red_guns = "one",
    hollow_damage = 60.0, piercing_walls = 60.0, burn_damage = 50.0, burn_time = 5.0, tracer_damage = 0.0, tracer_time = 8.0,
    cold_speed = 40.0, cold_time = 4.0,
}
local changed
local notes, command, arrived, told = {}, nil, false, nil
local draw_page
package.loaded.BDSM = {
    start = function(_, run) run() end,
    host_options = function(_, run) changed = run return options, function() return arrived end end,
    settings_page = function(_, draw) draw_page = draw end,
    message = function(text, player) notes[#notes + 1], told = text, player end,
    command = function(name, _, run) command = name == "ammo" and run end,
}

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end

-- UE4SS ---------------------------------------------------------------------

local log, hosting = {}, true
function print(text) log[#log + 1] = text end
local hooks, later, step, search = {}, {}, nil, nil
function RegisterHook(path, before, after) hooks[path] = { before, after } end
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
local frame
function LoopInGameThreadWithDelay(delay, run)
    if delay == 100 then search = run elseif delay == 16 then frame = run else step = run end
end
local function run_later()
    local list = later
    later = {}
    for _, run in ipairs(list) do run() end
end
-- Names and texts are plain strings here, so give strings what names have.
function FName(text) return text end
function FText(text) return text end
getmetatable("").__index.ToString = function(text) return text end

local function param(value) return { get = function() return value end } end

local count = 0
local function object(class, members)
    count = count + 1
    local address, name = count, class .. "_" .. count
    local me = members or {}
    me.alive = true
    function me:IsValid() return self.alive end
    function me:GetFullName() return class .. " Map:PersistentLevel." .. name end
    function me:GetAddress() return address end
    function me:HasAuthority() return hosting end
    -- Only objects with a `kind` care about the class.
    function me:IsA(wanted) return not me.kind or wanted:GetFullName():find(me.kind, 1, true) ~= nil end
    function me:GetClass() return { GetFName = function() return class end } end
    function me:FlushNetDormancy() end
    function me:K2_DestroyActor() self.alive = false end
    return me
end
-- Reading past the end of the game's lists adds an element.
local function list(items, new)
    return setmetatable(items or {}, { __index = function(self, key)
        if key == "Empty" then return function() for index = #self, 1, -1 do self[index] = nil end end end
        if new and key == #self + 1 then rawset(self, key, new()) return rawget(self, key) end
    end })
end

-- The game --------------------------------------------------------------------

local MAGAZINES = "/Script/Bodycam.MagazineManagerComponent:"
local RELOAD = "/Game/BodycamCore/AbilitySystem/Abilities/Weapons/Reload/GA_Reload_Base.GA_Reload_Base_C:"
local OPEN = "/Game/BodycamZombies/Environnment/WeaponsBox/BP_RandomItemBoxMaster.BP_RandomItemBoxMaster_C:SpawnItem"
local HIT = "/Game/BodycamCore/AbilitySystem/Abilities/Weapons/Fire/GA_Fire_Base.GA_Fire_Base_C:ProcessHitEvent"
local CHECK = "/Game/BodycamWeapons/Core/Blueprint/WEP.WEP_C:SetMagCheckHudVisibility"
local SHOT = "/Game/BodycamWeapons/Core/Blueprint/WEP.WEP_C:Multicast - ProcessCosmeticData"
local BULLETS = "FXMaterialDataTable_GenericBullets$"
local KEEPS = "Absorbance_119_E906A72E4D061790AAA8D59C0A9C5580"

local tags, immune, ice, bursts, elsewhere = 1, 0, {}, {}, nil
local time = 0.0
local statics = object("Statics", {
    SpawnEmitterAtLocation = function(_, _, _, place) ice[#ice + 1] = place end,
    SpawnEmitterAttached = function(_, _, _, bone)
        local burst = object("Burst", { bone = bone })
        function burst:SetEmitterEnable(name) self.off = (self.off and self.off .. " " or "") .. name end
        bursts[#bursts + 1] = burst
        return burst
    end,
    GetTimeSeconds = function() return time end,
    GetPlayerCameraManager = function()
        return { GetCameraLocation = function() return { X = 0.0, Y = 0.0, Z = 90.0 } end }
    end,
    GetGameState = function() return elsewhere end,
})
-- Parts that are added to somebody, by what they show.
local copies, cubes = {}, {}
local function add_part(actor, class)
    local part = object("Part", { visible = true, GetOwner = function() return actor end })
    part.K2_DestroyComponent = function() part.alive = false end
    if class:GetFullName():find("PointLight", 1, true) then
        actor.light = part
        for _, name in ipairs({ "SetMobility", "SetCastShadows", "SetIntensity", "SetAttenuationRadius", "SetLightColor" }) do
            part[name] = function() end
        end
        return part
    end
    for _, name in ipairs({ "SetGenerateOverlapEvents", "SetCastShadow", "SetMaterial",
        "K2_AttachToComponent", "K2_SetRelativeLocation" }) do
        part[name] = function() end
    end
    function part:SetCollisionEnabled(kind) self.solid = kind ~= 0 end
    function part:SetStaticMesh()
        cubes[#cubes + 1] = self
    end
    function part:SetSkeletalMeshAsset() copies[#copies + 1] = self end
    function part:SetLeaderPoseComponent(leader) self.leader = leader end
    function part:GetNumMaterials() return 2 end
    function part:CreateDynamicMaterialInstance()
        self.material = object("Material", { SetScalarParameterValue = function() end })
        function self.material:SetVectorParameterValue(_, colour) self.colour = colour end
        return self.material
    end
    function part:K2_SetWorldLocation(place) self.place = place end
    function part:K2_SetWorldLocationAndRotation(place) self.place = place end
    function part:SetRelativeScale3D(scale) self.scale = scale end
    return part
end
local same_team = false
function LoadAsset() error("the effect is there already") end
local ammo = object("WeaponAttributeSet", { CurrentAmmo = { CurrentValue = 17.0 }, AmmoCapacity = { CurrentValue = 17.0 } })
local abilities = object("Abilities", { SpawnedAttributes = { ammo }, GetGameplayTagCount = function(_, tag)
    return tag.TagName == "Gameplay.DamageImmunity" and immune or tags
end })
local pawn = object("Pawn", { kind = "Bodycam_Player_C", IsLocallyControlled = function() return true end })
function pawn:GetWep(found) found.WEP = self.gun end
function pawn:K2_GetActorLocation() return { X = 0.0, Y = 0.0, Z = 90.0 } end
local own_player = object("Controller", { IsLocalController = function() return true end })
local own_state = object("State", { PawnPrivate = pawn, GetOwner = function() return own_player end })
local library = object("Library", {
    GetAbilitySystemComponent = function() return abilities end,
    RemoveLooseGameplayTags = function(_, _, list)
        if list.GameplayTags[1].TagName == "Gameplay.DamageImmunity" then immune = immune - 1 else tags = 0 end
    end,
    AddLooseGameplayTags = function(_, _, list)
        if list.GameplayTags[1].TagName == "Gameplay.DamageImmunity" then immune = immune + 1 else tags = tags + 1 end
    end,
})
local waves = object("Waves", { CurrentWave = 1 })
local state = object("GT_zombie_C", { PlayerArray = { own_state }, WaveManagerComponent = waves })

local rows = { SurfaceType2 = { [KEEPS] = 0.3 }, SurfaceType8 = { [KEEPS] = 0.9 }, SurfaceType1 = { [KEEPS] = 0.0 } }
local bullets = object("DataTable", { FindRow = function(_, name) return rows[name] end })
local sent = 0
local push = object("Push", { MarkPropertyDirtyFromRepIndex = function() sent = sent + 1 end })

local boxes = {}
function StaticFindObject(path)
    if path:find("BlueprintLibrary") then return library end
    if path:find("NetPushModelHelpers") then return push end
    if path:find(BULLETS) then return bullets end
    if path:find("Default__GameplayStatics", 1, true) then return statics end
    if path:find("GameModeLibrary", 1, true) then
        return object(path, { AreOnSameTeam = function() return same_team end })
    end
    return object(path)
end
function StaticConstructObject()
    return object("Holder", { InheritableOwnedTagsContainer = { CombinedTags = { GameplayTags = { {} } } } })
end
local in_match = true
function FindFirstOf(class)
    if class == "GT_zombie_C" then return in_match and state or nil end
    return object(class)
end
local dead = {}
function FindAllOf(class) return class == "Zombie_C" and dead or boxes end

local function new_gun(magazines, owner)
    local gun = object("Gun_C", { CharacterOwner = owner, ItemTags = { GameplayTags = list({}, function() return {} end) } })
    local manager = object("Magazines", { Magazines = magazines })
    gun.MagazineManager, gun.OnRep_bIsVisible = manager, function() end
    function manager:GetOwner() return gun end
    function manager:AddMagazine(amount) table.insert(self.Magazines, amount) end
    function manager:RemoveMag(index)
        local hook = hooks[MAGAZINES .. "RemoveMag"]
        hook[1](param(self), param(index))
        table.remove(self.Magazines, index + 1)
        hook[2](param(self))
    end
    return gun
end
local function equip(gun)
    gun.CharacterOwner, pawn.gun = pawn, gun
    gun.MagazineManager:RemoveMag(0)
    hooks[MAGAZINES .. "TryInitialize"][1](param(gun.MagazineManager), param(abilities))
    run_later()
end
local function holds(gun, wanted) same(table.concat(gun.MagazineManager.Magazines, ","), wanted) end

local none = object("None")
none.alive = false
local in_hook = false
local function new_box(class, places)
    local box = object(class, { RespawnTime = 120.0, SpawnedItems = list({}, function() return none end), bIsOpen = false, WepSpawn = {} })
    box.BodycamInteractable = {
        LockInteraction = function() box.locked = true end,
        UnlockInteraction = function() box.locked = false end,
    }
    function box:UpdateDoor() end
    function box:GetDistanceTo() return 10 end
    -- Called by the mod inside a hook, this can freeze the real game.
    function box:SpawnItemForSlot()
        assert(not in_hook, "a gun is made inside a hook")
        return new_gun({ 17, 17, 17, 17 })
    end
    function box:OnRep_bIsOpen()
        self.locked = self.bIsOpen
        if not self.bIsOpen then return end
        for place = 1, places do self.SpawnedItems[place] = new_gun({ 17, 17, 17, 17 }) end
        hooks[OPEN][1](param(self))
    end
    function box:open()
        if self.locked or self.bIsOpen then return end
        self.bIsOpen = true
        in_hook = true
        self:OnRep_bIsOpen()
        in_hook = false
        run_later()
    end
    boxes[#boxes + 1] = box
    return box
end

local function round(number)
    waves.CurrentWave = number
    step()
end

-- Limited ammo ----------------------------------------------------------------

local normal, red = new_box("BP_WeaponsBox_C", 1), new_box("BP_WeaponsBoxLoadout_C", 2)
dofile("mods/zombies_extended/Scripts/main.lua")
step()
same(tags, 0)
local gun = new_gun({ 17, 17, 17, 17 })
equip(gun)
holds(gun, "17,17")

local reload_class = "GA_Reload_Base_C"
local ability = {
    GetClass = function() return { GetFName = function() return reload_class end } end,
    GetAvatarActorFromActorInfo = function() return pawn end,
    GetAbilitySystemComponentFromActorInfo = function() return abilities end,
}
local function reload(loaded, run)
    ammo.CurrentAmmo.CurrentValue = loaded
    hooks[RELOAD .. "K2_ActivateAbility"][1](param(ability))
    run(gun.MagazineManager)
    hooks[RELOAD .. "K2_OnEndAbility"][1](param(ability), param(false))
    run_later()
end
local function full() ammo.CurrentAmmo.CurrentValue = 17.0 end
reload(7.0, function(manager) manager:AddMagazine(7) manager:RemoveMag(0) full() end)
holds(gun, "17,7")
reload(4.0, function(manager) manager:AddMagazine(4) manager:RemoveMag(0) full() end)
holds(gun, "11")
reload(0.0, function(manager) manager:RemoveMag(0) end) -- the game lost this one
holds(gun, "")
same(ammo.CurrentAmmo.BaseValue, 11)
-- The game swaps 10 rounds for the 4 in the only spare magazine.
gun.MagazineManager.Magazines = { 4 }
reload(10.0, function(manager) manager:AddMagazine(10) manager:RemoveMag(0) ammo.CurrentAmmo.CurrentValue = 4.0 end)
holds(gun, "")
same(ammo.CurrentAmmo.CurrentValue, 14)
-- The host drops a guest's reload.
gun.MagazineManager.Magazines = { 10 }
reload(0.0, function() end)
holds(gun, "")
same(ammo.CurrentAmmo.CurrentValue, 10)
gun.MagazineManager.Magazines = { 17, 17 }
reload(2.0, function() end)
holds(gun, "17,2")
same(ammo.CurrentAmmo.CurrentValue, 17)
-- Single rounds: the player stopped after one.
reload_class = "GA_Reload_Bolt_C"
gun.MagazineManager.Magazines = { 5 }
reload(2.0, function(manager) manager.Magazines[1] = 4 ammo.CurrentAmmo.CurrentValue = 3.0 end)
holds(gun, "4")
same(ammo.CurrentAmmo.CurrentValue, 3.0)
reload_class = "GA_Reload_Base_C"

-- Normal boxes ------------------------------------------------------------------

normal:open()
local left = normal.SpawnedItems[1]
round(2)
same(normal.bIsOpen, false)
same(left.alive, false)
same(#normal.SpawnedItems >= 0 and normal.RespawnTime, 1000000)
assert(sent > 0)
options.box_refill = "every 3 rounds"
changed("box_refill")
normal:open()

-- Red boxes -----------------------------------------------------------------------

same(red.bIsOpen and red.locked, true) -- not before round 3
same(#red.SpawnedItems, 0)
options.ammo_tracer = true
round(3)
same(normal.bIsOpen, true) -- opened in round 2, refills in round 4
same(red.bIsOpen or red.locked, false)
red:open()
local special = red.SpawnedItems[1]
same(red.SpawnedItems[2].alive, false) -- one gun, not the two of the loadout
same(#special.ItemTags.GameplayTags, 4)
round(4)
same(special.alive and red.bIsOpen, true)
round(5) -- nobody took it
same(special.alive or red.bIsOpen, false)
same(normal.bIsOpen, false)

red:open()
special = red.SpawnedItems[1]
equip(special)
holds(special, "17,17,17,17,17,17,9") -- 5 magazines of 17, times 1.5, less the loaded one
step()
same(red.bIsOpen, true) -- one gun per refill
round(7)
same(special.alive, true) -- a taken gun stays

options.red_guns = "one per player"
state.PlayerArray[2] = own_state
red:open()
red.SpawnedItems[1].CharacterOwner = pawn
step()
same(red.bIsOpen, false)
red:open()
red.SpawnedItems[1].CharacterOwner = pawn
step()
same(red.bIsOpen, true)
state.PlayerArray[3] = own_state -- somebody joins later
step()
same(red.bIsOpen, false)
state.PlayerArray[2], state.PlayerArray[3] = nil, nil
red:open()
step()
red.bIsOpen, red.locked = false, false -- the game's timer ran out
step()
same(red.bIsOpen and red.locked, true)

options.red_boxes = false
changed("red_boxes")
same(red.bIsOpen, false)
red:open()
same(#red.SpawnedItems, 2)
changed("red_first")
step()
same(red.bIsOpen, true)
round(8)
same(red.bIsOpen, true) -- like a normal box now: rounds 4, 7, 10
round(10)
same(red.bIsOpen, false)
options.red_boxes = true
options.red_first = 20.0
changed("red_boxes")
same(red.locked, true)
red.bIsOpen, red.locked = false, false -- as if the map had only loaded it now
red:open()
same(red.SpawnedItems[1].alive or red.SpawnedItems[2].alive, false)
same(red.bIsOpen, true)

-- Special ammo ----------------------------------------------------------------------

local function new_zombie()
    local zombie = object("Zombie", {
        kind = "Zombie.Zombie_C", IsLocallyControlled = function() return hosting end, -- as in the game
        CharacterSet = object("Set", { Health = { CurrentValue = 100.0, BaseValue = 100.0 } }), CustomTimeDilation = 1.0,
        AbilitySystemComponent = {}, K2_GetActorLocation = function() return { X = 300.0, Y = 0.0, Z = 90.0 } end,
        CapsuleComponent = { GetScaledCapsuleHalfHeight = function() return 90.0 end },
    })
    zombie.Mesh = object("Body", {
        GetSocketLocation = function() return { X = 1.0, Y = 2.0, Z = 90.0 } end,
        K2_GetComponentLocation = function() return { X = 300.0, Y = 0.0, Z = 0.0 } end,
        DoesSocketExist = function(_, name) return name == "Pelvis" or name == "neck_01" end,
        IsVisible = function() return true end, GetSkeletalMeshAsset = function() return object("Asset") end,
        GetNumChildrenComponents = function() return 0 end,
    })
    zombie.WW_SurvivorStatus = object("Status", {
        IsDeadOrDying = function() return zombie.CharacterSet.Health.CurrentValue <= 0 end,
        GetMaxHealth = function() return 100.0 end,
    })
    function zombie:FinishAddComponent(part) part.scale = nil end
    zombie.AddComponentByClass = add_part
    return zombie
end
function abilities:BP_ApplyGameplayEffectToTarget() self.kills = (self.kills or 0) + 1 end

local kinds = { "hollow", "piercing", "incendiary", "tracer", "cryogenic" }
local function gun_with(id)
    local new = new_gun({ 17, 17 }, pawn)
    for place, name in ipairs(kinds) do
        if name == id then for index = 1, place do new.ItemTags.GameplayTags[index].TagName = "SetByCaller.DamageMultiplier" end end
    end
    return new
end
-- What the game sends to everyone with a shot.
local function hit_of(zombie)
    return { ImpactPoint = { X = 5.0, Y = 6.0, Z = 7.0 }, Component = { Get = function() return object("Mesh", { GetOwner = function() return zombie end }) end } }
end
local function see(gun, zombie)
    local data = { ImpactHits_13_24D7265B42A438FA8A9668AF915D9E67 = { { ImpactHit_8_C2C935CC492071E7D8DA739EACFC6FEB = hit_of(zombie) } } }
    hooks[SHOT][1](param(gun), param(data))
end
-- Hits a zombie; returns all damage of the hit, counted by the game's function.
local function shoot(id, zombie)
    local damage = 0
    local fire = { WEP = gun_with(id), IsValid = function() return true end }
    function fire:GetAvatarActorFromActorInfo() return pawn end
    fire.GetAbilitySystemComponentFromActorInfo = ability.GetAbilitySystemComponentFromActorInfo
    function fire:ProcessHitEvent(again, amount)
        damage = damage + amount
        hooks[HIT][1](param(self), param(again), param(amount))
    end
    fire:ProcessHitEvent(hit_of(zombie), 1.0)
    return damage
end
local function steps(number) for _ = 1, number do step() end end

same(shoot("hollow", new_zombie()), 1.6)
same(shoot("none", new_zombie()), 1.0)

local zombie = new_zombie()
same(shoot("incendiary", zombie), 1.0)
steps(4)
same(zombie.CharacterSet.Health.CurrentValue, 80.0)
same(zombie.light.alive, true)
frame()
same(#bursts, 0) -- not inside the hook
run_later()
frame()
same(#bursts, 1)
same(bursts[1].off, "Shockwave fire_light Smoke Sparks")
frame() -- too soon for the next one
same(#bursts, 1)
for _ = 1, 50 do -- 0.8 seconds
    time = time + 0.016
    frame()
end
same(#bursts >= 4 and #bursts <= 6, true)
same(bursts[1].bone ~= bursts[2].bone, true)
while #bursts < 6 do
    time = time + 0.2
    frame()
end
same(bursts[6].off, "Shockwave fire_light Smoke") -- sparks
shoot("incendiary", zombie)
run_later()
steps(20)
same(zombie.CharacterSet.Health.CurrentValue, 30.0)
same(zombie.light.alive, false)
local before = #bursts
time = time + 1
frame() -- the fire is out
same(#bursts, before)
shoot("incendiary", new_zombie())
steps(20)
run_later() -- the fire is out before it could start
frame()
same(#bursts, before)
same(abilities.kills, nil)
zombie.CharacterSet.Health.CurrentValue = 5.0
shoot("incendiary", zombie)
step()
same(abilities.kills, 1)
zombie.CharacterSet.Health.CurrentValue = 0.0
step()
same(zombie.light.alive, false)
zombie = new_zombie()
zombie.CharacterSet.Health.CurrentValue = 5.0
function zombie.AbilitySystemComponent:BP_ApplyGameplayEffectToTarget() self.killed = true end
shoot("incendiary", zombie)
abilities.alive = false -- the shooter leaves
step()
same(zombie.AbilitySystemComponent.killed, true)
abilities.alive = true

zombie = new_zombie()
ice = {}
shoot("cryogenic", zombie)
see(gun_with("cryogenic"), zombie) -- the same shot, as it is sent to everyone
same(zombie.CustomTimeDilation, 0.4)
same(#ice, 0) -- not inside the hook
run_later()
same(#ice, 1)
same(ice[1].X, 5.0)
steps(8)
same(zombie.CustomTimeDilation, 1.0)
same(#ice, 4) -- and from the body, every second
same(ice[4].Z, 130.0)

zombie = new_zombie()
shoot("tracer", zombie)
options.tracer_damage = 25.0
same(shoot("none", zombie), 1.25)
same(shoot("hollow", zombie), 1.85)
same(zombie.light, nil)
run_later()
same(#copies, 4)
same(copies[1].leader, zombie.Mesh)
same(copies[1].solid, false)
frame()
same(copies[1].place.X > 340.0, true) -- behind the body
local function burns()
    local before = #bursts
    time = time + 1
    frame()
    return #bursts > before
end
shoot("incendiary", zombie) -- both at the same time
run_later()
steps(9)
same(burns(), true) -- as long as it should
step()
same(burns(), false)
steps(5)
same(copies[1].alive, true)
step()
for _, copy in ipairs(copies) do same(copy.alive, false) end
same(shoot("none", zombie), 1.0)

-- Changed strengths count from the next hit on.
options.burn_time, options.burn_damage = 2.0, 80.0
zombie = new_zombie()
shoot("incendiary", zombie)
steps(1)
same(zombie.CharacterSet.Health.CurrentValue, 80.0)
steps(9)
same(math.floor(zombie.CharacterSet.Health.CurrentValue + 0.5), 20)

equip(gun_with("piercing"))
step()
same(rows.SurfaceType8[KEEPS], 1.0)
same(rows.SurfaceType2[KEEPS], 0.6)
same(rows.SurfaceType1[KEEPS], 0.0)
options.piercing_walls = 80.0
step()
same(rows.SurfaceType2[KEEPS], 0.8)
equip(gun_with("none"))
step()
same(rows.SurfaceType8[KEEPS], 0.9)
same(rows.SurfaceType2[KEEPS], 0.3)

-- The magazine check ------------------------------------------------------------------

local function check(shown)
    local text
    shown.HudMagazine = { AmmoText = { SetText = function(_, new) text = new end } }
    hooks[CHECK][1](param(shown), param(true), param(11), param(17))
    return text
end
same(check(new_gun({ 17, 5 })), "11/17 (33)")
same(check(gun_with("tracer")), "11/17 (45)\nTracer")

-- The player's own health, only in their own gun and only if they want to see it.
pawn.CharacterSet = { Health = { CurrentValue = 79.5 } }
function pawn:GetController() return nil end
function pawn:GetSurvivorStatuts(found)
    found.SurvivorComponant = object("Status", { GetMaxHealth = function() return 100.0 end })
end
options.mag_check_health = true
same(check(new_gun({ 17, 5 }, pawn)), "11/17 (33)\nHealth 80%")
same(check(gun_with("tracer")), "11/17 (45)\nTracer\nHealth 80%")
same(check(new_gun({ 17, 5 }, object("Other", { IsLocallyControlled = function() return false end }))), "11/17 (33)")
options.limit_ammo = false
same(check(new_gun({ 17, 5 }, pawn)), "11/17\nHealth 80%")
options.limit_ammo, options.mag_check_health = true, false

-- Health of zombies ---------------------------------------------------------------------

cubes = {}
zombie = new_zombie()
dead = { zombie }
steps(1)
frame()
same(#cubes, 0) -- off
options.zombie_health, options.zombie_health_style = true, "bar above the head"
steps(1)
frame()
same(#cubes, 2)
same(cubes[1].place.Z, 202.0)
same(cubes[2].scale.Y, 0.96)
zombie.CharacterSet.Health.CurrentValue = 25.0
frame()
same(cubes[2].scale.Y, 0.24)
frame()
steps(1)
same(#cubes, 2)
zombie.CharacterSet.Health.CurrentValue = 0.0
steps(1)
same(cubes[1].alive or cubes[2].alive, false)
zombie.CharacterSet.Health.CurrentValue = 55.2

-- The percentage, only while the gun points at the zombie and nothing is in between.
options.zombie_health_style = "percentage when aiming"
local texts, sight, way = {}, true, { X = 1.0, Y = 0.0, Z = 0.0 }
function library:Create()
    local widget = object("Widget", { WidgetTree = object("Tree") })
    for _, name in ipairs({ "AddToViewport", "SetAlignmentInViewport" }) do widget[name] = function() end end
    function widget:SetVisibility(kind) self.shown = kind == 3 end
    function widget:SetRenderOpacity(opacity) self.opacity = opacity end
    function widget:SetPositionInViewport(at) self.at = at end
    function widget:RemoveFromParent() self.alive = false end
    texts[#texts + 1] = widget
    return widget
end
local construct = StaticConstructObject
function StaticConstructObject(class, ...)
    if not class:GetFullName():find("TextBlock", 1, true) then return construct(class, ...) end
    return object("Text", {
        SetText = function(self, text) self.text = text end, SetFont = function(self, font) self.font, self.Font = font, {} end,
        SetColorAndOpacity = function() end,
    })
end
pawn.Controller = object("Controller", {
    LineOfSightTo = function() return sight end,
    ProjectWorldLocationToScreen = function(_, _, out) out.ScreenLocation = { X = 800.0, Y = 300.0 } return true end,
})
gun = new_gun({ 17, 17 }, pawn)
gun.HudMagazine = object("Hud", { AmmoText = { Font = "the game's" } })
function gun:GetBulletSpawnOrigin(found)
    found.BulletSpawnOriginComponent = object("Muzzle", {
        K2_GetComponentLocation = function() return { X = 0.0, Y = 0.0, Z = 90.0 } end,
    })
end
function gun:GetInitialFireDirection(_, found) found.FireDirection = way end
pawn.gun = gun
steps(1)
local function frames(number) for _ = 1, number do frame() end end
frames(6)
same(#texts, 1)
same(texts[1].shown, true)
same(texts[1].WidgetTree.RootWidget.text, "56%")
same(texts[1].WidgetTree.RootWidget.font, "the game's")
same(texts[1].WidgetTree.RootWidget.Font.Size, 24)
same(texts[1].at.X, 800.0)
same(cubes[1].alive or #cubes > 2, false)
way = { X = 0.0, Y = 1.0, Z = 0.0 }
frames(30) -- fades out
same(texts[1].shown, false)
way, sight = { X = 1.0, Y = 0.0, Z = 0.0 }, false -- behind a wall
frames(12)
same(texts[1].shown, false)
sight = true
frames(6)
same(texts[1].shown, true)
-- For guests: a zombie whose health has not arrived yet.
local full = zombie.WW_SurvivorStatus.GetMaxHealth
function zombie.WW_SurvivorStatus:GetMaxHealth() return 0.0 end
zombie.CharacterSet.Health.CurrentValue = 0.0
function zombie.WW_SurvivorStatus:IsDeadOrDying() return false end
frame()
same(texts[1].WidgetTree.RootWidget.text, "100%")
zombie.WW_SurvivorStatus.GetMaxHealth = full
zombie.CharacterSet.Health.CurrentValue = 55.2
dead[2] = new_zombie()
dead[2].WW_SurvivorStatus = none
texts[1].alive = false -- the game took it away
gun.alive = false
frame()
gun.alive = true
steps(1)
frames(6)
same(#texts, 2)
same(texts[2].WidgetTree.RootWidget.text, "56%")
options.zombie_health = false
steps(1)
frame()
same(texts[2].alive, false)
dead, StaticConstructObject = {}, construct

-- Switching the limit off gives the endless magazines back, unless the player has
-- another gun by now, which brings its own.
tags = 1
step()
same(tags, 0)
options.limit_ammo = false
changed("limit_ammo")
same(tags, 1)
step()
same(tags, 1)
same(check(new_gun({ 17, 5 })), nil)
same(check(gun_with("tracer")), "11/17\nTracer")
gun = new_gun({ 30, 30, 30, 30 })
equip(gun)
holds(gun, "30,30,30")
ammo.CurrentAmmo.CurrentValue = 12.0
options.limit_ammo = true
changed("limit_ammo")
same(tags, 0)
holds(gun, "30,30,30,30")

-- Ammo from dead zombies ------------------------------------------------------------------

local function body(x)
    local new = new_zombie()
    new.CharacterSet.Health.CurrentValue = 0.0
    new.Mesh = { GetSocketLocation = function() return { X = x, Y = 0.0, Z = 10.0 } end }
    dead[#dead + 1] = new
end
local function loaded(amount) ammo.CurrentAmmo.CurrentValue = amount end
options.loot_ammo, options.loot_chance, options.loot_mode = true, 100.0, "fill the magazine"
gun = new_gun({ 17, 17, 17, 17, 17 })
equip(gun)
local before = table.concat(gun.MagazineManager.Magazines, ",")
body(300.0) -- too far away
loaded(5.0)
step()
search()
same(ammo.CurrentAmmo.CurrentValue, 5.0)
body(50.0)
loaded(17.0) -- no use for it yet, so the body stays
step()
search()
same(#notes, 0)
loaded(5.0)
search()
same(ammo.CurrentAmmo.CurrentValue, 17)
same(notes[1], "+12 rounds")
loaded(5.0)
step()
search() -- only once per body
same(ammo.CurrentAmmo.CurrentValue, 5.0)
holds(gun, before)
options.loot_mode = "one spare magazine"
body(50.0)
step()
search()
same(ammo.CurrentAmmo.CurrentValue, 5.0)
holds(gun, before .. ",17")
-- Not during a reload.
options.loot_mode = "fill the magazine"
body(50.0)
step()
hooks[RELOAD .. "K2_ActivateAbility"][1](param(ability))
search()
same(ammo.CurrentAmmo.CurrentValue, 5.0)
hooks[RELOAD .. "K2_OnEndAbility"][1](param(ability), param(true))
search()
same(ammo.CurrentAmmo.CurrentValue, 17)
-- Spare rounds found just before the magazines are packed again.
options.loot_mode = "one spare magazine"
gun.MagazineManager.Magazines = { 17, 10 }
body(50.0)
step()
loaded(2.0)
hooks[RELOAD .. "K2_ActivateAbility"][1](param(ability))
gun.MagazineManager:RemoveMag(0)
gun.MagazineManager:AddMagazine(2)
loaded(17.0)
hooks[RELOAD .. "K2_OnEndAbility"][1](param(ability), param(false))
search()
run_later()
holds(gun, "17,12")
options.loot_mode = "fill the magazine"
-- Whoever found it is told, wherever they are.
local far = object("Controller")
pawn.GetController = function() return far end
body(50.0)
loaded(16.0)
step()
search()
same(notes[#notes], "+1 round")
same(told, far)
options.loot_ammo = false
body(50.0)
loaded(5.0)
step()
search()
same(ammo.CurrentAmmo.CurrentValue, 5.0)
dead = {}

-- For testing -----------------------------------------------------------------------------

local function kind_of(gun)
    local special = package.loaded.special.of(gun)
    return special and special.id
end
pawn.CharacterSet = { Health = { CurrentValue = 30.0, BaseValue = 30.0 } }
function pawn:GetSurvivorStatuts(found) found.SurvivorComponant = { GetMaxHealth = function() return 100.0 end } end
step()
same(immune, 0)
same(pawn.CharacterSet.Health.CurrentValue, 30.0)
options.infinite_health = true
steps(2)
same(immune, 1)
same(pawn.CharacterSet.Health.CurrentValue, 100.0)
pawn.CharacterSet.Health.CurrentValue = 0.0 -- nobody comes back from the dead
step()
same(pawn.CharacterSet.Health.CurrentValue, 0.0)
zombie = new_zombie()
local reactions = { [2] = 1, [3] = 2 }
zombie.GrabBox = object("Box", {
    GetCollisionResponseToChannel = function(_, channel) return reactions[channel] or 0 end,
    SetCollisionResponseToChannel = function(_, channel, reaction) reactions[channel] = reaction end,
    SetCollisionResponseToAllChannels = function(_, reaction)
        for channel = 0, 31 do reactions[channel] = reaction end
    end,
})
dead = { zombie } -- all zombies in the level
steps(2)
same(reactions[2] + reactions[3], 0) -- can't grab
options.infinite_health = false
steps(2)
same(immune, 0)
same(reactions[2], 1)
same(reactions[3], 2)
dead = {}

gun = new_gun({ 17, 17 })
gun.ItemTags.GameplayTags[1].TagName = "Item.PrimaryWeapon"
equip(gun)
step()
same(kind_of(gun), nil)
options.special_guns = true -- only tracer is on
step()
same(kind_of(gun), "tracer")
same(gun.ItemTags.GameplayTags[1].TagName, "Item.PrimaryWeapon")
options.special_guns = false
step()
same(kind_of(gun), nil)
command("cryo")
same(kind_of(gun), "cryogenic")
same(notes[#notes], "Ammo set to: Cryogenic.")
command("Hollow")
same(kind_of(gun), "hollow")
same(#gun.ItemTags.GameplayTags, 2)
options.special_guns = true
step()
same(kind_of(gun), "hollow")
command("none")
step()
same(kind_of(gun), nil) -- chosen, so it stays normal
options.special_guns = false
step()
command()
same(notes[#notes]:find("Choose an ammo type", 1, true), 1)
command("fire")
same(notes[#notes]:find("Choose an ammo type", 1, true), 1)
pawn.gun = nil
command("tracer")
same(notes[#notes], "Take a gun in your hand first.")
pawn.gun = gun

-- Several players -------------------------------------------------------------------------

local other = object("Controller", { IsLocalController = function() return false end })
options.cold_speed, options.limit_ammo = 20.0, false
steps(3)
round(11)
step()

-- Leaves the match for a moment, then plays another one.
local function next_match(host)
    state.alive, in_match = false, false
    step()
    hosting, state.alive, in_match = host, true, true
end

-- The same mod as a guest. BDSM puts the host's settings in place of the own ones.
next_match(false)
options.limit_ammo = true
tags = 1
step()
same(tags, 1) -- not known yet what the host wants
arrived = true
step()
same(tags, 0)
options.limit_ammo = false
changed("limit_ammo")
step()
same(tags, 1) -- endless, as the host wants it
zombie = new_zombie()
see(gun_with("cryogenic"), zombie) -- somebody else's shot
same(zombie.CustomTimeDilation, 0.2)
same(zombie.light.alive, true)
steps(8)
same(zombie.CustomTimeDilation, 1.0)
same(zombie.light.alive, false)
zombie = new_zombie()
same(shoot("hollow", zombie), 1.0) -- only the host adds damage
shoot("incendiary", zombie)
steps(3)
same(zombie.CharacterSet.Health.CurrentValue, 100.0)
same(zombie.light.alive, true)

-- Hosting again, with the own settings.
options.cold_speed, options.limit_ammo, options.red_first, arrived = 90.0, true, 1.0, false
next_match(true)
zombie = new_zombie()
step()
see(gun_with("cryogenic"), zombie)
same(zombie.CustomTimeDilation, 0.9)
step()
same(tags, 0)

-- A map vote: the next match is there before the mod looks again.
round(9)
normal.RespawnTime = 120.0 -- a new box in the same place, with its own time
state.alive = false
waves = object("Waves", { CurrentWave = 0 })
state = object("GT_zombie_C", { PlayerArray = { own_state }, WaveManagerComponent = waves })
gun = new_gun({ 17, 17, 17, 17 })
equip(gun)
holds(gun, "17,17") -- a starting gun again
step()
same(normal.RespawnTime, 1000000)
holds(gun, "17,17")

-- Leaving a match while holding such a gun must not keep the changed numbers.
equip(gun_with("piercing"))
step()
same(rows.SurfaceType8[KEEPS], 1.0)
state.alive, in_match = false, false
step()
same(rows.SurfaceType8[KEEPS], 0.9)

-- Other modes: nothing but special ammo that the host gave with the command.
local function new_player()
    local player = new_zombie()
    player.kind = "Bodycam_Player_C"
    player.IsLocallyControlled = function() return false end
    return player
end
gun = new_gun({ 17, 17 })
gun.ItemTags.GameplayTags[1].TagName = "Item.PrimaryWeapon"
pawn.gun, tags = gun, 1
command("cryo")
same(notes[#notes], "Ammo can only be changed during a match.")
elsewhere = object("GameState", {
    kind = "BodycamGameState", PlayerArray = { own_state }, IsMatchTeamBased = function() return true end,
})
elsewhere.PlayerArray[2] = object("State", { PawnPrivate = none, GetOwner = function() return other end })
options.special_guns, options.infinite_health = true, true
steps(3)
same(kind_of(gun), nil)
same(tags, 1)
same(immune, 0)
command("cryo")
same(kind_of(gun), "cryogenic")
steps(2)
same(check(gun), "11/17\nCryogenic")
local player = new_player()
shoot("cryogenic", player)
same(player.CustomTimeDilation, 0.9)
steps(20)
same(player.CustomTimeDilation, 1.0)
shoot("incendiary", player)
step()
same(player.CharacterSet.Health.CurrentValue < 100.0, true)
player, immune = new_player(), 1 -- in the lobby, or just back in the game
shoot("incendiary", player)
step()
same(player.CharacterSet.Health.CurrentValue, 100.0)
player, immune, same_team = new_player(), 0, true
shoot("incendiary", player)
see(gun_with("cryogenic"), player)
step()
same(player.CharacterSet.Health.CurrentValue, 100.0)
same(player.CustomTimeDilation, 1.0)
function elsewhere:IsMatchTeamBased() return false end
shoot("cryogenic", player)
same(player.CustomTimeDilation, 0.9)
shoot("cryogenic", pawn) -- nobody hits themselves

-- As a guest there, with the host's settings.
elsewhere.alive, hosting = false, false
step()
elsewhere = object("GameState", { kind = "GT_Bodycam_C", PlayerArray = { own_state } })
options.cold_speed = 30.0
step()
player = new_player()
see(gun_with("cryogenic"), player)
same(player.CustomTimeDilation, 0.3)
command("fire")
same(notes[#notes], "Only the host can change ammo.")
elsewhere.alive, hosting = false, true
step()

-- The settings page shows each option of mod.toml in one tab, and only what matters.
local listed, sections, section = {}, {}, nil
for line in io.lines("mods/zombies_extended/mod.toml") do
    local key = line:match("^%[options%.([%w_]+)%]$")
    if key then listed[#listed + 1] = key end
    section = line:match('^section = "(.*)"$')
    if section then sections[listed[#listed]] = section end
end
local function options_on_page()
    local found, seen = {}, 0
    local function add(key)
        assert(not found[key], key)
        found[key], seen = true, seen + 1
    end
    local page = { tab = function() return true end, heading = function() end, text = function() end,
        presets = function() end, option = function(_, key)
            assert(sections[key], key)
            add(key)
        end, options = function(_, name)
            local before = seen
            for key, one in pairs(sections) do if one == name then add(key) end end
            assert(seen > before, name)
        end }
    draw_page(page)
    return found, seen
end
options.loot_ammo, options.zombie_health, options.red_boxes, options.limit_ammo = true, true, true, true
local found, seen = options_on_page()
for _, key in ipairs(listed) do assert(found[key], key) end
same(seen, #listed)
options.limit_ammo = false
found = options_on_page()
same(found.loot_chance or found.starting_magazines, nil)

-- Anything that failed inside the mod ends up in its log.
for _, line in ipairs(log) do assert(not line:find("lua:%d+:"), line) end
io.write("zombies mod: ok\n")

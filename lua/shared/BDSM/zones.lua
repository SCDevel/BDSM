-- Ground and zombies on maps of mods. Not for mods: this can change in any version. See
-- docs/api/maps-and-modes.md. All of it only works for the host, on the game thread.
--
-- The game's own parts are used: a zone (BP_ZoneDelimiter) finds the spawners in it, and takes
-- part in the waves while a player is in it.

local core = require("BDSM.core")

local zones = {}

local MOVABLE = 2
local FOLDER = "/Game/GM/Zombie/Gamemode/SpawnSystem/"
local SPAWNER, ZONE = "BP_ZombieSpawner", "BP_ZoneDelimiter"
local ZOMBIE = "/Game/GM/Zombie/Gamemode/PDA/AsylumClassicZombie.AsylumClassicZombie"
local LOOK, LOOKS = 250, 20 -- how long a zone may take to find its spawners
local STRAIGHT = { Pitch = 0, Yaw = 0, Roll = 0 }

local function is_number(value) return type(value) == "number" and value == value and math.abs(value) < 1e7 end
local function is_place(value)
    return type(value) == "table" and is_number(value.X) and is_number(value.Y) and is_number(value.Z)
end

-- Raises errors that point at the mod's own code.
function zones.check_box(options, level)
    level = (level or 2) + 1
    if type(options) ~= "table" or not is_place(options.place) then error("`place` needs X, Y and Z", level) end
    local size = options.size
    if not is_place(size) or size.X <= 0 or size.Y <= 0 or size.Z <= 0 then
        error("`size` needs X, Y and Z above 0", level)
    end
end

function zones.check_zone(options)
    zones.check_box(options, 3)
    if type(options.spawns) ~= "table" or #options.spawns == 0 then error("`spawns` needs at least one place", 3) end
    for index, spawn in ipairs(options.spawns) do
        if not is_place(spawn) then error(("spawn %d needs X, Y and Z"):format(index), 3) end
        for axis, size in pairs({ X = options.size.X, Y = options.size.Y, Z = options.size.Z }) do
            if math.abs(spawn[axis] - options.place[axis]) > size / 2 then
                error(("spawn %d is outside of the zone"):format(index), 3)
            end
        end
    end
end

local function object(path)
    local found = StaticFindObject(path)
    if not core.valid(found) then found = LoadAsset(path) end
    if not core.valid(found) then error("the game has no " .. path, 0) end
    return found
end

-- A Blueprint's class is only there once its asset was loaded.
local function blueprint(name)
    local path = FOLDER .. name .. "." .. name .. "_C"
    local found = StaticFindObject(path)
    if core.valid(found) then return found end
    LoadAsset(FOLDER .. name .. "." .. name)
    return object(path)
end

local function spawn(world, class, place)
    local actor = world:SpawnActor(class, { X = place.X, Y = place.Y, Z = place.Z }, STRAIGHT)
    if not core.valid(actor) then error("the game could not place a " .. class:GetFName():ToString(), 0) end
    return actor
end

local function destroy(actor)
    if core.valid(actor) and not actor.bActorIsBeingDestroyed then actor:K2_DestroyActor() end
end

-- The first actor of a class for which `fits` is true, if given. Maps are made of several levels.
-- An actor's `GetWorld` is that of its level's file, so the level tells the real one.
local function find_actor(class, world, fits)
    for _, one in ipairs(FindAllOf(class) or {}) do
        local level = core.valid(one) and one:GetLevel()
        local owner = core.valid(level) and level.OwningWorld
        if core.valid(owner) and owner:GetAddress() == world:GetAddress() and (not fits or fits(one)) then return one end
    end
end

local Ground = {}
Ground.__index = Ground

local function bounds(actor)
    local centre, half = {}, {}
    actor:GetActorBounds(false, centre, half, false)
    return centre, half
end

local function tell_navigation(world, volume)
    local system = world.NavigationSystem
    if not core.valid(system) then error("this map has no navigation", 0) end
    system:OnNavigationBoundsUpdated(volume)
end

function zones.walkable(world, options)
    -- Its shape can't be made while playing, so it is that of the map's own volume.
    local other = find_actor("NavMeshBoundsVolume", world)
    if not other then error("this map has no ground for zombies to start from", 0) end
    local volume = spawn(world, object("/Script/NavigationSystem.NavMeshBoundsVolume"), options.place)
    local ok, problem = pcall(function()
        local brush = volume.BrushComponent
        brush:SetMobility(MOVABLE)
        brush.Brush = other.Brush
        brush.BrushBodySetup = other.BrushComponent.BrushBodySetup
        -- The new shape is only looked at when the scale changes.
        volume:SetActorScale3D({ X = 1.01, Y = 1.01, Z = 1.01 })
        local _, half = bounds(volume)
        if half.X <= 0 or half.Y <= 0 or half.Z <= 0 then error("the game gave the ground no shape", 0) end
        local size = options.size
        volume:SetActorScale3D({ X = size.X / 2 / half.X * 1.01, Y = size.Y / 2 / half.Y * 1.01,
            Z = size.Z / 2 / half.Z * 1.01 })
        local centre, place = bounds(volume), options.place
        volume:K2_AddActorWorldOffset({ X = place.X - centre.X, Y = place.Y - centre.Y, Z = place.Z - centre.Z },
            false, {}, true)
        tell_navigation(world, volume)
    end)
    if not ok then
        destroy(volume)
        error(problem, 0)
    end
    return setmetatable({ volume = volume, world = world }, Ground)
end

---Zombies can't walk there any more.
function Ground:remove()
    local volume = self.volume
    self.volume = nil
    if not core.valid(volume) or volume.bActorIsBeingDestroyed then return end
    -- Without a size, the navigation forgets it.
    core.try("removing walkable ground", function()
        volume:SetActorScale3D({ X = 0.0001, Y = 0.0001, Z = 0.0001 })
        tell_navigation(self.world, volume)
    end)
    destroy(volume)
end

-- Whether zombies can walk at a place already. The game needs a few seconds for that.
function zones.is_walkable(world, place)
    local system = world.NavigationSystem
    local ground = core.valid(system) and system.MainNavData
    return core.valid(ground) and system:K2_ProjectPointToNavigation(world, place, {}, ground, nil,
        { X = 100.0, Y = 100.0, Z = 150.0 })
end

local Zone = {}
Zone.__index = Zone

-- The kind of zombie that the map itself has.
local function zombies_of(world)
    local zone = find_actor(ZONE .. "_C", world, function(one) return #one.PDAZombies > 0 end)
    return zone and zone.PDAZombies[1] or object(ZOMBIE)
end

local function component(world, name)
    local mode = world.AuthorityGameMode
    local found = core.valid(mode) and mode:GetComponentByClass(blueprint(name)) or nil
    if not core.valid(found) then error("zombie zones need a mode with zombies", 0) end
    return found
end

---Which wave it is: 0 before the first one.
function zones.wave(world) return component(world, "BP_WaveManagerComponent").CurrentWave end

function zones.add(world, options)
    local manager = component(world, "BP_ZoneManagerComponent")
    local waves = component(world, "BP_WaveManagerComponent")
    local kind = zombies_of(world)
    local zone = setmetatable({ spawners = {}, manager = manager,
        name = FName("BDSM.Zone." .. core.next_number()) }, Zone)
    local ok, problem = pcall(function()
        for index, place in ipairs(options.spawns) do
            zone.spawners[index] = spawn(world, blueprint(SPAWNER), place)
        end
        local actor = spawn(world, blueprint(ZONE), options.place)
        zone.actor = actor
        -- With a name that the map uses too, the zone would end when players leave the other one.
        actor.ZoneTag.TagName = zone.name
        actor.PDAZombies = { kind }
        actor.ZoneManager, actor.WaveManager = manager, waves
        local half = { X = options.size.X / 2, Y = options.size.Y / 2, Z = options.size.Z / 2 }
        actor.SpawnersZone:SetBoxExtent(half, true)
        actor.OuterZone:SetBoxExtent(half, true)
    end)
    if not ok then
        zone:remove()
        error(problem, 0)
    end
    zone:wait(LOOKS)
    return zone
end

-- The zone finds its spawners a moment later. Only then can the waves know it.
function Zone:wait(left)
    ExecuteInGameThreadWithDelay(LOOK, function()
        local actor = self.actor
        if not core.valid(actor) or actor.bActorIsBeingDestroyed or not core.valid(self.manager) then return end
        if #actor.Spawners < #self.spawners and left > 0 then return self:wait(left - 1) end
        if #actor.Spawners < #self.spawners then
            print(("[BDSM] a zombie zone found %d of its %d spawns\n"):format(#actor.Spawners, #self.spawners))
        end
        core.try("starting a zombie zone", function()
            self.manager:InitializeZone(actor)
            -- Somebody may have been in it before it was known.
            if actor.CurrentPlayersInZone > 0 then self.manager:RegisterNewZone({ TagName = self.name }) end
        end)
        self.ready = true
    end)
end

---No more zombies appear there. Those that are already there stay.
function Zone:remove()
    if core.valid(self.manager) and self.ready then
        core.try("removing a zombie zone", function() self.manager:UnregisterZone({ TagName = self.name }) end)
    end
    destroy(self.actor)
    for _, spawner in ipairs(self.spawners) do destroy(spawner) end
    self.actor, self.spawners, self.ready = nil, {}, false
end

return zones

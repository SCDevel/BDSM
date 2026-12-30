-- What the host does on an exported map: ground and zombies, players' places, and triggers. Not
-- for mods: this can change in any version.

local core = require("BDSM.core")
local map_loader = require("BDSM.map_loader")
local players = require("BDSM.players")
local UEHelpers = require("UEHelpers")
local zones = require("BDSM.zones")

local map_host = {}

local EVERY = 250 -- milliseconds
local PATIENCE = 120 -- looks until a player is taken to the map without having built it: 30 seconds
-- With zombies, the game's own map stays until its zone for the start is over, 10 seconds after
-- players left it, and until zombies can walk on the new one. After a minute it goes anyway.
local LEAVING, LONGEST = 48, 240 -- looks
-- How far players can be outside of the map's pieces before they are brought back.
local AROUND, BELOW = 3000, 500

local function inside(at, place, size)
    return math.abs(at.X - place.X) <= size.X / 2 and math.abs(at.Y - place.Y) <= size.Y / 2
        and math.abs(at.Z - place.Z) <= size.Z / 2
end
map_host.inside = inside

-- Whether a place in the world is on the map.
local function on_map(at, low, high)
    return at.X > low.X - AROUND and at.X < high.X + AROUND and at.Y > low.Y - AROUND and at.Y < high.Y + AROUND
        and at.Z > low.Z - BELOW and at.Z < high.Z + AROUND
end

local function add_ground(match, map)
    local areas = map.walkable
    if #areas == 0 then
        local low, high = map.low, map.high
        areas = { { place = { X = (low.X + high.X) / 2, Y = (low.Y + high.Y) / 2, Z = (low.Z + high.Z) / 2 },
            size = { X = high.X - low.X + 200, Y = high.Y - low.Y + 200, Z = high.Z - low.Z + 400 } } }
    end
    for _, area in ipairs(areas) do match:walkable({ place = map_loader.place(area.place), size = area.size }) end
end

-- The zombie zones of the map, by name: what they are made from, and `running` while they are on.
local Zones = {}
Zones.__index = Zones

-- Returns whether there is such a zone.
function Zones:set(name, on)
    local zone = self.list[name]
    if not zone then return false end
    if on and not zone.running then
        zone.running = self.match:zombie_zone(zone.options)
    elseif not on and zone.running then
        local running = zone.running
        zone.running = nil
        running:remove()
    end
    return true
end

local function add_zones(match, map)
    match.zones = setmetatable({ match = match, list = {} }, Zones)
    for _, zone in ipairs(map.zones) do
        local spawns = {}
        for index, spawn in ipairs(zone.spawns) do spawns[index] = map_loader.place(spawn) end
        match.zones.list[zone.name] = { options = { place = map_loader.place(zone.place), size = zone.size, spawns = spawns } }
        match.zones:set(zone.name, true)
    end
end

-- Takes a character to a place, which is where the feet will be.
function map_host.move(pawn, controller, place, yaw)
    pawn:K2_SetActorLocation({ X = place.X, Y = place.Y, Z = place.Z + pawn.CapsuleComponent:GetScaledCapsuleHalfHeight() + 5 },
        false, {}, true)
    controller:ClientSetRotation({ Pitch = 0, Yaw = yaw, Roll = 0 }, true)
end

-- The characters of the players who live, each with the player's `controller`.
local function characters()
    local list = {}
    for _, player in ipairs(players.players()) do
        local pawn = core.valid(player.controller) and player.controller.Pawn
        if core.valid(pawn) and pawn:IsA("/Script/Engine.Character") then
            list[#list + 1] = { pawn = pawn, controller = player.controller, own = player.own, player = player }
        end
    end
    return list
end

---@param match table
---@param map table from map_loader.build
---@param is_ready fun(controller: any): boolean whether a guest's computer has built the map
---@param act fun(trigger: table, player: table) does what a trigger does, for the player who entered
---@param left fun(trigger: table, player: table) the last player left it
function map_host.start(match, map, is_ready, act, left)
    if match:is_zombies() then
        core.try("the ground of the map", add_ground, match, map)
        core.try("the zombie zones of the map", add_zones, match, map)
    end
    local low, high = map_loader.place(map.low), map_loader.place(map.high)
    local next_start, away, hidden = 0, 0, false -- `away`: looks since nobody is on the game's own map
    local waited = {} -- by the name of the controller
    local last, done = {}, {} -- who is in a trigger, and which don't start any more
    match:every(EVERY, function()
        local list, waiting = characters(), false
        for _, one in ipairs(list) do
            local at = one.pawn:K2_GetActorLocation()
            if on_map(at, low, high) then goto continue end
            local name = one.controller:GetFullName()
            waited[name] = (waited[name] or 0) + 1
            -- Without the base there is nothing to stand on while waiting.
            if one.own or hidden or is_ready(one.controller) or waited[name] > PATIENCE then
                local start = map.starts[next_start % #map.starts + 1]
                next_start = next_start + 1
                map_host.move(one.pawn, one.controller, map_loader.place(start.place), start.yaw)
            else
                waiting = true
            end
            ::continue::
        end
        if #list > 0 then away = waiting and 0 or away + 1 end
        if map.hide_base and not hidden and away > 0 and (not match:is_zombies() or away > LONGEST or away > LEAVING
            and zones.is_walkable(UEHelpers.GetWorld(), map_loader.place(map.starts[1].place))) then
            hidden = true
            core.try("hiding the game's own map", map_loader.hide_base)
        end
        for index, trigger in ipairs(map.triggers) do
            if not done[index] then
                local place, entered = map_loader.place(trigger.place), nil
                for _, one in ipairs(list) do
                    if not entered and core.valid(one.pawn) and inside(one.pawn:K2_GetActorLocation(), place, trigger.size) then entered = one.player end
                end
                if entered and not last[index] then
                    act(trigger, entered)
                elseif last[index] and not entered then
                    left(trigger, last[index])
                    done[index] = trigger.once
                end
                last[index] = entered
            end
        end
    end)
end

return map_host

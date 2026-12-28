-- Ammo from dead zombies: a player who walks over a body may find rounds for the
-- gun in their hands. Only for the host, who decides for everyone.
local tools = require("tools")

local loot = {}

-- How close the player has to be to the body, in centimetres. A player's place
-- is the middle of their body, so they are always somewhat above it.
local REACH, HEIGHT = 100, 160

-- How many rounds go into the gun and to the spare ones, for a gun with `loaded`
-- of `size` rounds.
loot.modes = {
    ["up to a full magazine"] = function(loaded, size)
        return loaded < size and math.random(size - loaded) or 0, 0
    end,
    ["fill the magazine"] = function(loaded, size) return size - loaded, 0 end,
    ["random, rest as spare"] = function(loaded, size)
        local found = math.random(size)
        local fits = math.min(found, size - loaded)
        return fits, found - fits
    end,
    ["one spare magazine"] = function(_, size) return 0, size end,
}

local bodies = {}   -- places of the bodies that nobody has searched yet
local searched = {} -- names of the others

function loot.left_match() bodies, searched = {}, {} end

-- Finds the bodies. They can still move, and the game removes them after a while.
function loot.look()
    bodies = {}
    for _, zombie in ipairs(FindAllOf("Zombie_C") or {}) do
        if tools.valid(zombie) and tools.in_level(zombie) and zombie.WW_SurvivorStatus:IsDeadOrDying() then
            local name = zombie:GetFullName()
            if not searched[name] then
                local place = zombie.Mesh:GetSocketLocation(FName("Pelvis"))
                bodies[#bodies + 1] = { name = name, x = place.X, y = place.Y, z = place.Z }
            end
        end
    end
end

function loot.any() return #bodies > 0 end

-- The body at this place, or nil.
function loot.at(place)
    for _, body in ipairs(bodies) do
        local x, y = place.X - body.x, place.Y - body.y
        if x * x + y * y < REACH * REACH and math.abs(place.Z - body.z) < HEIGHT then return body end
    end
end

-- Each body can be searched once. Returns whether there is ammo.
function loot.search(body, chance)
    searched[body.name] = true
    for index, other in ipairs(bodies) do
        if other == body then table.remove(bodies, index) break end
    end
    return math.random() * 100 < chance
end

return loot

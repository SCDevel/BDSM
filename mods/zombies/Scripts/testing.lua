-- For trying things out: players that can't be hurt, and special ammo in every
-- gun or in the one in hand. Only for the host.
local tools, kinds, special = require("tools"), require("kinds"), require("special")
local valid, say = tools.valid, tools.say

local testing = {}

-- The tag that the game's own effect for invincible players gives.
local IMMUNE = "Gameplay.DamageImmunity"
-- The place of this value among those that the game sends to other players.
local HEALTH = 0

testing.USAGE = "bdsm ammo <type>          zombies, host only: change the ammo of the gun in your hand: "
    .. "hollow, piercing, incendiary, tracer, cryogenic or none"

local protected = {} -- players who got the tag from here, by ability component
local given = {}     -- guns that only have special ammo because of the setting, by name
local chosen = {}    -- guns whose ammo was set with the command, by name

function testing.left_match() protected, given, chosen = {}, {}, {} end

-- In case something hurts players in spite of the tag.
local function heal(pawn)
    local found = {}
    pawn:GetSurvivorStatuts(found)
    local health, full = pawn.CharacterSet.Health, found.SurvivorComponant:GetMaxHealth()
    if health.CurrentValue <= 0 or health.CurrentValue >= full then return end
    health.BaseValue, health.CurrentValue = full, full
    tools.changed(pawn.CharacterSet, HEALTH, "Health")
end

local function protect(pawn, on)
    local library = tools.ability_library()
    local abilities = library:GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    local name = abilities:GetFullName()
    if on then
        -- The game itself protects players for a moment, for example at the start.
        if abilities:GetGameplayTagCount({ TagName = FName(IMMUNE) }) == 0 then
            library:AddLooseGameplayTags(pawn, tools.tag_list(IMMUNE), false)
            if not protected[name] then say("testing: a player can't be hurt now") end
            protected[name] = true
        end
        tools.try("healing", heal, pawn)
    elseif protected[name] then
        protected[name] = nil
        library:RemoveLooseGameplayTags(pawn, tools.tag_list(IMMUNE), false)
        say("testing: a player can be hurt again")
    end
end

local function arm(gun, options)
    local name = gun:GetFullName()
    if options.special_guns then
        if chosen[name] or special.of(gun) then return end
        local place = kinds.choose(options)
        if not place then return end
        special.change(gun, place)
        given[name] = true
        say("testing: %s in a gun", kinds.list[place].name)
    elseif given[name] then
        given[name] = nil
        special.change(gun, nil)
    end
end

-- Every half second, for each living player. `gun`: what they have in hand, or nil.
function testing.step(pawn, gun, options)
    tools.try("infinite health", protect, pawn, options.infinite_health)
    if gun then tools.try("special ammo in every gun", arm, gun, options) end
end

-- Returns what to tell the player.
function testing.set_ammo(gun, name)
    local place = kinds.find(name)
    if not place and name:lower() ~= "none" then
        return "Choose an ammo type: hollow, piercing, incendiary, tracer, cryogenic or none."
    end
    if not gun then return "Take a gun in your hand first." end
    special.change(gun, place)
    chosen[gun:GetFullName()], given[gun:GetFullName()] = true, nil
    local text = place and kinds.list[place].name or "Normal ammo"
    say("testing: %s, set by command", text)
    return "This gun now has: " .. text .. "."
end

return testing

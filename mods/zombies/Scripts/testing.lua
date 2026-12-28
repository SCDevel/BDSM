-- For trying things out: players that can't be hurt, and special ammo in every
-- gun or in the one in hand. Only for the host.
local tools, kinds, special = require("tools"), require("kinds"), require("special")
local valid, say = tools.valid, tools.say

local testing = {}

-- The place of this value among those that the game sends to other players.
local HEALTH = 0

testing.USAGE = "bdsm ammo <type>          host only, in every mode: change the ammo of the gun in your hand: "
    .. "hollow, piercing, incendiary, tracer, cryogenic or none"

local protected = {} -- players who got the tag from here, by ability component
local given = {}     -- guns that only have special ammo because of the setting, by name
local chosen = {}    -- guns whose ammo was set with the command, by name
local harmless = {}  -- zombies that can't grab: what their grab box reacted to, by name

function testing.left_match() protected, given, chosen, harmless = {}, {}, {}, {} end

-- Whether a gun's ammo was set with the command.
function testing.any_chosen() return next(chosen) ~= nil end

-- Fast zombies kill at once when a player touches their "grab box", and the tag
-- doesn't help against that. So the box ignores everything meanwhile. The game
-- switches the box on and off itself, but leaves this alone.
local CHANNELS = 32
function testing.stop_grabs(on)
    if not on and not next(harmless) then return end
    for _, zombie in ipairs(FindAllOf("Zombie_C") or {}) do
        local box = valid(zombie) and tools.in_level(zombie) and zombie.GrabBox
        if box and valid(box) then
            local name = zombie:GetFullName()
            if on and not harmless[name] then
                local reactions = {}
                for channel = 0, CHANNELS - 1 do reactions[channel] = box:GetCollisionResponseToChannel(channel) end
                harmless[name] = reactions
                box:SetCollisionResponseToAllChannels(0)
            elseif not on and harmless[name] then
                for channel, reaction in pairs(harmless[name]) do box:SetCollisionResponseToChannel(channel, reaction) end
            end
        end
    end
    if not on then harmless = {} end
end

-- In case something hurts players in spite of the tag.
local function heal(pawn)
    local found = {}
    pawn:GetSurvivorStatuts(found)
    local health, full = pawn.CharacterSet.Health, found.SurvivorComponant:GetMaxHealth()
    if health.CurrentValue <= 0 or health.CurrentValue >= full then return end
    say("testing: a player lost %d health in spite of infinite health", math.floor(full - health.CurrentValue + 0.5))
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
        if abilities:GetGameplayTagCount({ TagName = FName(tools.IMMUNE) }) == 0 then
            library:AddLooseGameplayTags(pawn, tools.tag_list(tools.IMMUNE), false)
            if not protected[name] then say("testing: a player can't be hurt now") end
            protected[name] = true
        end
        tools.try("healing", heal, pawn)
    elseif protected[name] then
        protected[name] = nil
        library:RemoveLooseGameplayTags(pawn, tools.tag_list(tools.IMMUNE), false)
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

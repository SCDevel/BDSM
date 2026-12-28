-- Small helpers that all parts of this mod use.
local tools = {}

function tools.say(text, ...) print(("[zombies] " .. text .. "\n"):format(...)) end

-- Runs `run`; a failure is written to the log once, not at every attempt.
local reported = {}
function tools.try(what, run, ...)
    local ok, problem = pcall(run, ...)
    if not ok and not reported[what] then
        reported[what] = true
        tools.say("%s: %s", what, tostring(problem))
    end
    return ok
end

local function valid(object) return object and object:IsValid() or false end
tools.valid = valid

function tools.in_level(object) return object:GetFullName():find("PersistentLevel", 1, true) ~= nil end

tools.PLAYER = "/BodycamAnimationFramework/Blueprints/Bodycam_Player.Bodycam_Player_C"

-- Whether the object is of this class, which the game may not have loaded.
function tools.is_a(object, path)
    local class = StaticFindObject(path)
    return valid(class) and object:IsA(class)
end

-- Tells the game that a value it sends to the other players has changed; without
-- this it may not notice. `place`: the value's place among those the game sends.
function tools.changed(object, place, name)
    StaticFindObject("/Script/Engine.Default__NetPushModelHelpers"):MarkPropertyDirtyFromRepIndex(object, place, FName(name))
end

function tools.ability_library()
    return StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
end

-- UE4SS can't turn a Lua table into a list of tags, so each list is kept in a
-- spare object.
local holders = {}
function tools.tag_list(name)
    if not valid(holders[name]) then
        local holder = StaticConstructObject(StaticFindObject("/Script/GameplayAbilities.GameplayEffect"),
            FindFirstOf("GameInstance"))
        holder.InheritableOwnedTagsContainer.CombinedTags.GameplayTags[1].TagName = FName(name)
        holders[name] = holder
    end
    return holders[name].InheritableOwnedTagsContainer.CombinedTags
end

-- The tag that makes the game ignore damage. Effects that kill at once ignore it.
tools.IMMUNE = "Gameplay.DamageImmunity"
function tools.is_immune(character)
    local abilities = tools.ability_library():GetAbilitySystemComponent(character)
    return valid(abilities) and abilities:GetGameplayTagCount({ TagName = FName(tools.IMMUNE) }) > 0
end

return tools

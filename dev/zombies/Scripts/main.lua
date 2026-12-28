-- Changes the zombies mode:
--   * guns have a limited number of rounds instead of endless magazines;
--   * mystery boxes can be used again in every round;
--   * checking the magazine (hold R) also shows all rounds that are left.
-- The host decides about rounds and boxes. Other modes are not changed.

local options = require("BDSM").options("zombies")
local rounds = require("rounds")

local INTERVAL = 500
-- Lets the game finish equipping a gun before its magazines are replaced.
local EQUIP_DELAY = 50
-- A box's gun that nobody took is still this close to it, in centimetres.
local BOX_REACH = 200

local ENDLESS = "Gameplay.Weapons.InfiniteMag"
local MAGAZINES = "/Script/Bodycam.MagazineManagerComponent"
local RELOAD = "/Game/BodycamCore/AbilitySystem/Abilities/Weapons/Reload/GA_Reload_Base.GA_Reload_Base_C"
local GUN = "/Game/BodycamWeapons/Core/Blueprint/WEP.WEP_C"

local function say(text, ...) print(("[zombies] " .. text .. "\n"):format(...)) end

-- Runs `run`; a failure is written to the log once, not at every attempt.
local reported = {}
local function try(what, run, ...)
    local ok, problem = pcall(run, ...)
    if not ok and not reported[what] then
        reported[what] = true
        say("%s: %s", what, tostring(problem))
    end
    return ok
end

local function valid(object) return object ~= nil and object:IsValid() end
local function in_level(object) return object:GetFullName():find("PersistentLevel", 1, true) ~= nil end

-- The state of the running zombies match, or nil in the lobby and other modes.
local game
local function match()
    if not valid(game) then
        game = FindFirstOf("GT_zombie_C")
        if not valid(game) or not in_level(game) then game = nil end
    end
    return game
end

-- 1. Limited rounds ---------------------------------------------------------

-- Every gun's stats give its holder a tag for endless magazines. UE4SS can't
-- turn a Lua table into a list of tags, so the list is kept in a spare object.
local holder
local function endless_tags()
    if not valid(holder) then
        holder = StaticConstructObject(StaticFindObject("/Script/GameplayAbilities.GameplayEffect"),
            FindFirstOf("GameInstance"))
        holder.InheritableOwnedTagsContainer.CombinedTags.GameplayTags[1].TagName = FName(ENDLESS)
    end
    return holder.InheritableOwnedTagsContainer.CombinedTags
end

local function make_finite(pawn)
    local library = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
    local abilities = library:GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    if abilities:GetGameplayTagCount({ TagName = FName(ENDLESS) }) > 0 then
        library:RemoveLooseGameplayTags(pawn, endless_tags(), false)
    end
end

local function is_from_box(gun)
    local address = gun:GetAddress()
    for _, box in ipairs(FindAllOf("BP_RandomItemBoxMaster_C") or {}) do
        if valid(box) and in_level(box) then
            for index = 1, #box.SpawnedItems do
                local item = box.SpawnedItems[index]
                if valid(item) and item:GetAddress() == address then return true end
            end
        end
    end
    return false
end

local supplied = {} -- guns that have their rounds, by name
local armed = {}    -- players who have their starting gun, by name

local function supply(gun, loaded)
    local manager, owner = gun.MagazineManager, gun.CharacterOwner
    local size = loaded
    for index = 1, #manager.Magazines do size = math.max(size, manager.Magazines[index]) end

    local starting = not is_from_box(gun)
    if starting and valid(owner) then
        local name = owner:GetFullName()
        starting = not armed[name]
        armed[name] = true
    end

    local total = rounds.total(options, starting)
    while #manager.Magazines > 0 do
        local before = #manager.Magazines
        manager:RemoveMag(0)
        if #manager.Magazines >= before then error("the old magazines can't be removed") end
    end
    for _, amount in ipairs(rounds.magazines(total, loaded, size)) do manager:AddMagazine(amount) end
    say("%s gun: %d rounds, %d per magazine; the game counts %d besides the loaded %d",
        starting and "starting" or "new", total, size, manager:GetTotalAmmoAmount(), loaded)
end

-- Equipping a gun takes one magazine out of its list. The first time is when it
-- gets its rounds.
local taken = 0
RegisterHook(MAGAZINES .. ":RemoveMag", function(self, index)
    try("reading a magazine", function()
        taken = 0
        local magazines, position = self:get().Magazines, index:get() + 1
        if position >= 1 and position <= #magazines then taken = magazines[position] end
    end)
end, function(self)
    try("supplying a gun", function()
        if not match() then return end
        local gun, loaded = self:get():GetOwner(), taken
        if not valid(gun) or not gun:HasAuthority() then return end
        local name = gun:GetFullName()
        if supplied[name] then return end
        supplied[name] = true
        ExecuteInGameThreadWithDelay(EQUIP_DELAY, function()
            try("supplying a gun", function() if valid(gun) then supply(gun, loaded) end end)
        end)
    end)
end)

-- 2. Boxes ------------------------------------------------------------------

local function reset_boxes()
    local count = 0
    for _, box in ipairs(FindAllOf("BP_RandomItemBoxMaster_C") or {}) do
        if valid(box) and in_level(box) and box.bIsOpen then
            for index = 1, #box.SpawnedItems do
                local item = box.SpawnedItems[index]
                if valid(item) and not valid(item.CharacterOwner) and not supplied[item:GetFullName()]
                    and box:GetDistanceTo(item) < BOX_REACH then
                    item:K2_DestroyActor()
                end
            end
            box.bIsOpen = false
            box:OnRep_bIsOpen()
            box.BodycamInteractable:UnlockInteraction(true)
            count = count + 1
        end
    end
    return count
end

-- 3. Magazine check ---------------------------------------------------------

local function show_total(gun, loaded, size)
    local spare = 0
    local magazines = gun.MagazineManager.Magazines
    for index = 1, #magazines do spare = spare + magazines[index] end
    local text = gun.HudMagazine.AmmoText
    if not reported.text then
        reported.text = true
        say("the game's own text for the magazine is '%s'", text:GetText():ToString())
    end
    text:SetText(FText(("%d/%d (%d)"):format(loaded, size, loaded + spare)))
end

-- Blueprint functions can only be hooked once the game has loaded them. These
-- run after the function itself.
local waiting = {
    [RELOAD .. ":K2_ActivateAbility"] = function(self)
        if match() then make_finite(self:get():GetAvatarActorFromActorInfo()) end
    end,
    [GUN .. ":SetMagCheckHudVisibility"] = function(self, visible, loaded, size)
        if visible:get() and match() then show_total(self:get(), loaded:get(), size:get()) end
    end,
}
local function hook_loaded()
    for path, run in pairs(waiting) do
        if valid(StaticFindObject(path)) then
            waiting[path] = nil
            RegisterHook(path, function(...) try(path, run, ...) end)
        end
    end
end

local wave
LoopInGameThreadWithDelay(INTERVAL, function()
    if not match() then
        wave, supplied, armed = nil, {}, {}
        return
    end
    try("hooks", hook_loaded)
    try("players", function()
        for index = 1, #game.PlayerArray do
            local pawn = game.PlayerArray[index].PawnPrivate
            if valid(pawn) then make_finite(pawn) end
        end
    end)
    try("rounds", function()
        if not game:HasAuthority() or not valid(game.WaveManagerComponent) then return end
        local now = game.WaveManagerComponent.CurrentWave
        if wave and wave > 0 and now > wave then say("round %d: %d boxes can be used again", now, reset_boxes()) end
        wave = now
    end)
end)

say("ready")

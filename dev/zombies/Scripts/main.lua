-- Changes the zombies mode:
--   * guns have a limited number of magazines instead of endless ones, unless
--     that is switched off;
--   * mystery boxes can be used again in every round, or as chosen;
--   * with limited ammo, checking the magazine (hold R) also shows all rounds
--     that are left.
-- The host decides about magazines and boxes. Other modes are not changed.

local rounds, boxes = require("rounds"), require("boxes")
local apply_style, apply_limit -- set below
local options = require("BDSM").options("zombies", function(key)
    if key == "box_refill" then apply_style() end
    if key == "limit_ammo" then apply_limit() end
end)

local INTERVAL = 500
-- Lets the game finish equipping a gun before its magazines are replaced.
local EQUIP_DELAY = 50
-- A box's gun that nobody took is still this close to it, in centimetres.
local BOX_REACH = 200

-- Stands for "never" as the time after which the game refills a box, in seconds.
local NEVER = 1000000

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

local function valid(object) return object and object:IsValid() or false end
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

local in_hand = {} -- magazines of the gun each player holds, by ability component
local taken_from = {} -- the gun whose tag was removed, likewise

local function make_finite(pawn)
    if not options.limit_ammo then return end
    local library = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
    local abilities = library:GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    if abilities:GetGameplayTagCount({ TagName = FName(ENDLESS) }) > 0 then
        library:RemoveLooseGameplayTags(pawn, endless_tags(), false)
        local name = abilities:GetFullName()
        taken_from[name] = valid(in_hand[name]) and in_hand[name]:GetFullName() or nil
    end
end

-- Gives the tag back if the player still holds the gun it came from. Any other
-- gun brings its own.
local function make_endless(pawn)
    local library = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
    local abilities = library:GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    local name = abilities:GetFullName()
    if taken_from[name] and valid(in_hand[name]) and in_hand[name]:GetFullName() == taken_from[name] then
        library:AddLooseGameplayTags(pawn, endless_tags(), false)
    end
    taken_from[name] = nil
end

local function each_player(run)
    for index = 1, #game.PlayerArray do
        local pawn = game.PlayerArray[index].PawnPrivate
        if valid(pawn) then run(pawn) end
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

local function spare_rounds(manager)
    local spare = 0
    for index = 1, #manager.Magazines do spare = spare + manager.Magazines[index] end
    return spare
end

local function set_magazines(manager, list)
    while #manager.Magazines > 0 do
        local before = #manager.Magazines
        manager:RemoveMag(0)
        if #manager.Magazines >= before then error("the old magazines can't be removed") end
    end
    for _, amount in ipairs(list) do manager:AddMagazine(amount) end
end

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

    local count = rounds.magazines(options, starting)
    set_magazines(manager, rounds.pack((count - 1) * size, size))
    say("%s gun: %d magazines of %d, %d rounds besides the loaded %d",
        starting and "starting" or "new", count, size, spare_rounds(manager), loaded)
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
        if not match() or not options.limit_ammo then return end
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

-- Reloading. The game puts the old magazine back, takes the fullest one and
-- loads it. Rounds that get lost on the way are put into the gun, and the rest
-- is packed into full magazines again, so that a reload fills the gun as long
-- as there are enough rounds.
local reloading = {} -- rounds a player had when the reload began, by ability component

RegisterHook(MAGAZINES .. ":TryInitialize", function(self, abilities)
    try("equipping a gun", function()
        if match() and valid(abilities:get()) then in_hand[abilities:get():GetFullName()] = self:get() end
    end)
end)

local function ammo_of(abilities)
    for index = 1, #abilities.SpawnedAttributes do
        local set = abilities.SpawnedAttributes[index]
        if valid(set) and set:GetClass():GetFName():ToString() == "WeaponAttributeSet" then return set end
    end
    error("the player has no ammo attributes")
end

-- After the switch in the menu. Guns that were picked up while ammo was endless
-- get their magazines when limiting starts: the held one now, others when they
-- are taken in hand.
function apply_limit()
    try("limiting ammo", function()
        if not match() then return end
        say("ammo is %s", options.limit_ammo and "limited" or "endless")
        reloading = {}
        each_player(options.limit_ammo and make_finite or make_endless)
        if not options.limit_ammo then return end
        each_player(function(pawn)
            local library = StaticFindObject("/Script/GameplayAbilities.Default__AbilitySystemBlueprintLibrary")
            local abilities = library:GetAbilitySystemComponent(pawn)
            local manager = valid(abilities) and in_hand[abilities:GetFullName()]
            local gun = valid(manager) and manager:GetOwner()
            if not valid(gun) or not gun:HasAuthority() or supplied[gun:GetFullName()] then return end
            supplied[gun:GetFullName()] = true
            supply(gun, math.floor(ammo_of(abilities).CurrentAmmo.CurrentValue))
        end)
    end)
end

local function reload_state(ability)
    if not options.limit_ammo then return end
    local abilities = ability:GetAbilitySystemComponentFromActorInfo()
    if not valid(abilities) then return end
    local name = abilities:GetFullName()
    local manager = in_hand[name]
    if not valid(manager) or not manager:GetOwner():HasAuthority() then return end
    return name, manager, ammo_of(abilities)
end

local function reload_started(ability)
    local name, manager, ammo = reload_state(ability)
    if name then reloading[name] = { loaded = ammo.CurrentAmmo.CurrentValue, spare = spare_rounds(manager) } end
end

local function reload_ended(ability, cancelled)
    local name, manager, ammo = reload_state(ability)
    local before = name and reloading[name]
    if not before then return end
    reloading[name] = nil
    if cancelled then return end

    local loaded, size = ammo.CurrentAmmo.CurrentValue, math.floor(ammo.AmmoCapacity.CurrentValue)
    local spare = spare_rounds(manager)
    local lost = before.loaded + before.spare - loaded - spare
    say("reload: %g loaded + %d spare became %g + %d", before.loaded, before.spare, loaded, spare)
    if lost > 0 then
        local filled = math.min(size, loaded + lost)
        ammo.CurrentAmmo.BaseValue = filled
        ammo.CurrentAmmo.CurrentValue = filled
        spare = math.floor(spare + lost - (filled - loaded))
        say("reload: put %g rounds back, now %g + %d", lost, filled, spare)
    end
    local packed = rounds.pack(spare, size)
    local current = {}
    for index = 1, #manager.Magazines do current[index] = manager.Magazines[index] end
    table.sort(current, function(a, b) return a > b end)
    if table.concat(current, ",") == table.concat(packed, ",") then return end
    ExecuteInGameThreadWithDelay(EQUIP_DELAY, function()
        try("packing magazines", function()
            if valid(manager) and in_hand[name] == manager then set_magazines(manager, packed) end
        end)
    end)
end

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
            -- The box only fills a place whose last item is gone, so it has to
            -- forget the ones that were taken. Reading past the end of an empty
            -- list adds an empty place.
            local places = #box.SpawnedItems
            box.SpawnedItems:Empty()
            for index = 1, places do local _ = box.SpawnedItems[index] end
            box.bIsOpen = false
            box:OnRep_bIsOpen()
            box.BodycamInteractable:UnlockInteraction(true)
            count = count + 1
        end
    end
    return count
end

-- Boxes' own times, by name. The game reads a box's time when it is opened.
local times = {}

local function set_timers(on)
    for _, box in ipairs(FindAllOf("BP_RandomItemBoxMaster_C") or {}) do
        if valid(box) and in_level(box) then
            local name = box:GetFullName()
            if on then
                if times[name] then box.RespawnTime = times[name] end
                times[name] = nil
            elseif not times[name] then
                times[name] = box.RespawnTime
                box.RespawnTime = NEVER
            end
        end
    end
end

local function box_style() return boxes.styles[options.box_refill] or boxes.styles["game default"] end

-- After a change in the menu. Boxes that were opened while the timer was off
-- would stay empty, so they are refilled when it is switched on.
function apply_style()
    try("box style", function()
        if not match() or not game:HasAuthority() then return end
        local style = box_style()
        local was_off = next(times) ~= nil
        set_timers(style.timer == true)
        if style.timer and was_off then reset_boxes() end
        say("mystery boxes refill: %s", tostring(options.box_refill))
    end)
end

-- 3. Magazine check ---------------------------------------------------------

local function show_total(gun, loaded, size)
    local spare = spare_rounds(gun.MagazineManager)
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
        if not match() then return end
        make_finite(self:get():GetAvatarActorFromActorInfo())
        reload_started(self:get())
    end,
    [RELOAD .. ":K2_OnEndAbility"] = function(self, cancelled)
        if match() then reload_ended(self:get(), cancelled:get()) end
    end,
    [GUN .. ":SetMagCheckHudVisibility"] = function(self, visible, loaded, size)
        if visible:get() and options.limit_ammo and match() then show_total(self:get(), loaded:get(), size:get()) end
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
        in_hand, taken_from, reloading, times = {}, {}, {}, {}
        return
    end
    try("hooks", hook_loaded)
    if options.limit_ammo then try("players", each_player, make_finite) end
    try("rounds", function()
        if not game:HasAuthority() or not valid(game.WaveManagerComponent) then return end
        local now = game.WaveManagerComponent.CurrentWave
        if now == wave then return end
        if not wave then say("mystery boxes refill: %s", tostring(options.box_refill)) end
        -- Again in every round, for boxes in parts of the map that load later.
        local style = box_style()
        set_timers(style.timer == true)
        if wave and boxes.refill(style, now) then say("round %d: refilled %d boxes", now, reset_boxes()) end
        wave = now
    end)
end)

say("ready")

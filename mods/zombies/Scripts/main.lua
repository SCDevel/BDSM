-- Changes the zombies mode:
--   * guns have a limited number of magazines instead of endless ones, unless
--     that is switched off;
--   * mystery boxes can be used again in every round, or as chosen;
--   * red boxes give random guns with special ammo, see red.lua, special.lua and
--     visuals.lua;
--   * walking over a dead zombie can give ammo, see loot.lua;
--   * for testing, players can't be hurt and every gun has special ammo, see
--     testing.lua;
--   * checking the magazine (hold R) also shows all rounds that are left, if
--     ammo is limited, the kind of special ammo, and the player's health if chosen;
--   * the health of zombies can be shown, see health.lua.
-- The host decides, also about the settings except those for health, but everyone
-- needs the mod. Other modes are not changed.

local tools, rounds, boxes, crates = require("tools"), require("rounds"), require("boxes"), require("crates")
local red, special, sync, loot = require("red"), require("special"), require("sync"), require("loot")
local testing, visuals, health = require("testing"), require("visuals"), require("health")
local BDSM = require("BDSM")
local say, try, valid, in_level = tools.say, tools.try, tools.valid, tools.in_level

local apply_style, apply_limit, apply_red -- set below
local guest, hosts = false, {} -- whether someone else hosts, and their settings
local own = BDSM.options("zombies", function(key)
    if key == "box_refill" then apply_style() end
    if key == "limit_ammo" then apply_limit() end
    if key == "red_boxes" or key == "red_first" or key == "red_every" then apply_red(key) end
end)
-- The settings that count: the host's, if they have arrived.
local options = setmetatable({}, { __index = function(_, key)
    if guest and hosts[key] ~= nil then return hosts[key] end
    return own[key]
end })

local INTERVAL = 500
-- Often enough that a running player doesn't get past a body in between.
local SEARCH_INTERVAL = 100
local FRAME = 16
-- Lets the game finish equipping a gun before its magazines are replaced.
local EQUIP_DELAY = 50

-- Its place among the values that the game sends to other players.
local CURRENT_AMMO = 24

local ENDLESS = "Gameplay.Weapons.InfiniteMag"
local MAGAZINES = "/Script/Bodycam.MagazineManagerComponent"
local RELOAD = "/Game/BodycamCore/AbilitySystem/Abilities/Weapons/Reload/GA_Reload_Base.GA_Reload_Base_C"
local MATCH = "/Game/GM/Zombie/Gamemode/GT_zombie.GT_zombie_C"
local PLAYER = tools.PLAYER
local GUN = "/Game/BodycamWeapons/Core/Blueprint/WEP.WEP_C"
local BOX = "/Game/BodycamZombies/Environnment/WeaponsBox/BP_RandomItemBoxMaster.BP_RandomItemBoxMaster_C"

-- The state of the running zombies match, or nil in the lobby and other modes.
local game
local forget_match -- set below
local function match()
    if not valid(game) then
        game = nil
        -- Quick, unlike looking through all objects.
        if not valid(StaticFindObject(MATCH)) then return end
        game = FindFirstOf("GT_zombie_C")
        if not valid(game) or not in_level(game) then game = nil end
        -- After a map vote, one match follows the other without a pause. Guests
        -- keep the host's settings, because the host stays the same.
        if game then
            forget_match()
            guest = not game:HasAuthority()
            if not guest then hosts = {} end
        end
    end
    return game
end

-- The state of the running game in any mode, also in the lobby, or nil. Outside
-- of zombies matches, this mod only does what `bdsm ammo` needs.
local other
local function any_game()
    if match() then return game end
    if not valid(other) then
        if other then other, guest, hosts = nil, false, {} end
        local instance = FindFirstOf("GameInstance")
        if not valid(instance) then return end
        local state = StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetGameState(instance)
        if not valid(state) or not in_level(state) or tools.is_a(state, MATCH) then return end
        other = state
        forget_match()
        guest = not other:HasAuthority()
        if not guest then hosts = {} end
    end
    return other
end

-- In zombies matches, players don't hurt each other.
function special.is_enemy(shooter, target)
    if match() or not any_game() then return false end
    if not valid(shooter) or shooter:GetAddress() == target:GetAddress() then return false end
    if not tools.is_a(other, "/Script/Bodycam.BodycamGameState") or not other:IsMatchTeamBased() then return true end
    return not StaticFindObject("/Script/Bodycam.Default__BodycamGameModeLibrary"):AreOnSameTeam(shooter, target)
end

-- 1. Limited rounds ---------------------------------------------------------

-- Every gun's stats give its holder a tag for endless magazines.
local function endless_tags() return tools.tag_list(ENDLESS) end

local in_hand = {} -- magazines of the gun each player holds, by ability component
local taken_from = {} -- the gun whose tag was removed, likewise

local ability_library = tools.ability_library

-- What a player holds; the mod may not have seen yet how they took it in hand.
local function gun_name(player) return valid(in_hand[player]) and in_hand[player]:GetFullName() or "unknown" end

local function make_finite(pawn)
    -- A guest waits until the host has told whether ammo is limited.
    if not options.limit_ammo or guest and not next(hosts) then return end
    local abilities = ability_library():GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    if abilities:GetGameplayTagCount({ TagName = FName(ENDLESS) }) > 0 then
        ability_library():RemoveLooseGameplayTags(pawn, endless_tags(), false)
        local name = abilities:GetFullName()
        taken_from[name] = gun_name(name)
    end
end

-- Gives the tag back if the player still holds the gun it came from. Any other
-- gun brings its own.
local function make_endless(pawn)
    local abilities = ability_library():GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    local name = abilities:GetFullName()
    if taken_from[name] == gun_name(name) then
        ability_library():AddLooseGameplayTags(pawn, endless_tags(), false)
    end
    taken_from[name] = nil
end

local function each_player(run)
    local players = any_game().PlayerArray
    for index = 1, #players do
        local pawn = players[index].PawnPrivate
        if valid(pawn) then run(pawn) end
    end
end

local function is_from_box(gun)
    local address = gun:GetAddress()
    for _, box in ipairs(crates.all()) do
        for index = 1, #box.SpawnedItems do
            local item = box.SpawnedItems[index]
            if valid(item) and item:GetAddress() == address then return true end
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

    local starting = not red.has_given(gun) and not is_from_box(gun)
    if starting and valid(owner) then
        local name = owner:GetFullName()
        starting = not armed[name]
        armed[name] = true
    end

    local count = rounds.magazines(options, starting)
    local more = red.has_given(gun) and options.red_ammo or 1
    set_magazines(manager, rounds.pack(rounds.spare(count, size, more), size))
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

-- Reloading. The game loads the fullest spare magazine and keeps the old one,
-- even if that one held more. Sometimes it loses rounds. And if a guest's
-- computer finishes a moment before the host's, the host drops the reload: the
-- gun stays empty, and the guest can't reload it again. So after each reload the
-- host fills the gun as far as there are rounds, and packs the rest into full
-- magazines.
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

local function set_loaded(ammo, amount)
    ammo.CurrentAmmo.BaseValue = amount
    ammo.CurrentAmmo.CurrentValue = amount
    tools.changed(ammo, CURRENT_AMMO, "CurrentAmmo")
end

-- The gun this player has in hand, or nil. While dead, a player has another kind
-- of pawn, without a gun.
local function gun_of(pawn)
    if not pawn:IsA(StaticFindObject(PLAYER)) then return end
    local found = {}
    pawn:GetWep(found)
    return valid(found.WEP) and found.WEP or nil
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
            local abilities = ability_library():GetAbilitySystemComponent(pawn)
            local manager = valid(abilities) and in_hand[abilities:GetFullName()]
            local gun = valid(manager) and manager:GetOwner()
            if not valid(gun) or not gun:HasAuthority() or supplied[gun:GetFullName()] then return end
            supplied[gun:GetFullName()] = true
            supply(gun, math.floor(ammo_of(abilities).CurrentAmmo.CurrentValue))
        end)
    end)
end

-- These load single rounds, and the player may stop early.
local function is_bolt_reload(ability) return ability:GetClass():GetFName():ToString() == "GA_Reload_Bolt_C" end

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
    local counted = spare
    local lost = math.max(0, before.loaded + before.spare - loaded - spare)
    say("reload: %g loaded + %d spare became %g + %d", before.loaded, before.spare, loaded, spare)
    local available = loaded + lost + (is_bolt_reload(ability) and 0 or spare)
    local filled = math.max(loaded, math.min(size, available))
    if filled > loaded or lost > 0 then
        set_loaded(ammo, filled)
        spare = math.floor(spare + lost - (filled - loaded))
        say("reload: corrected to %g + %d", filled, spare)
    end
    local packed = rounds.pack(spare, size)
    local current = {}
    for index = 1, #manager.Magazines do current[index] = manager.Magazines[index] end
    table.sort(current, function(a, b) return a > b end)
    if table.concat(current, ",") == table.concat(packed, ",") then return end
    ExecuteInGameThreadWithDelay(EQUIP_DELAY, function()
        try("packing magazines", function()
            if not valid(manager) or in_hand[name] ~= manager then return end
            -- Rounds found on a zombie in the meantime come on top.
            local found = spare_rounds(manager) - counted
            set_magazines(manager, found > 0 and rounds.pack(spare + found, size) or packed)
        end)
    end)
end

-- Ammo from a dead zombie, if this player walks over one and has use for it.
local function search_body(pawn)
    local body = loot.at(pawn:K2_GetActorLocation())
    local gun = body and gun_of(pawn)
    if not gun then return end
    local abilities = ability_library():GetAbilitySystemComponent(pawn)
    if not valid(abilities) then return end
    local name, manager = abilities:GetFullName(), gun.MagazineManager
    -- During a reload the game would lose the rounds.
    if reloading[name] or not valid(in_hand[name]) or in_hand[name]:GetAddress() ~= manager:GetAddress() then return end

    local ammo = ammo_of(abilities)
    local loaded, size = math.floor(ammo.CurrentAmmo.CurrentValue), math.floor(ammo.AmmoCapacity.CurrentValue)
    if size < 1 then return end
    local mode = loot.modes[options.loot_mode] or loot.modes["up to a full magazine"]
    local fits, spare = mode(math.min(loaded, size), size)
    if fits + spare == 0 or not loot.search(body, options.loot_chance) then return end
    if fits > 0 then set_loaded(ammo, loaded + fits) end
    if spare > 0 then set_magazines(manager, rounds.pack(spare_rounds(manager) + spare, size)) end
    say("found ammo: %d loaded, %d spare", fits, spare)
    if pawn:IsLocallyControlled() then
        BDSM.message(sync.found_text(fits + spare))
    else
        sync.send_found(pawn:GetController(), fits + spare)
    end
end

-- 2. Boxes ------------------------------------------------------------------

-- Whether an item near a box belongs to a player.
local function in_use(item) return valid(item.CharacterOwner) or supplied[item:GetFullName()] == true end

-- Red boxes have their own rules, unless those are switched off.
local function is_upgraded(box) return options.red_boxes and crates.is_red(box) end

local function reset_boxes()
    local count = 0
    for _, box in ipairs(crates.all()) do
        if not is_upgraded(box) and crates.refill(box, in_use) then count = count + 1 end
    end
    return count
end

local function box_style() return boxes.styles[options.box_refill] or boxes.styles["game default"] end

local function set_timers()
    local timer = box_style().timer == true
    for _, box in ipairs(crates.all()) do crates.set_timer(box, timer and not is_upgraded(box)) end
end

local function hosting() return match() and game:HasAuthority() and valid(game.WaveManagerComponent) end

-- After a change in the menu. Boxes that were opened while the timer was off
-- would stay empty, so they are refilled when it is switched on.
local had_timer
function apply_style()
    try("box style", function()
        if not hosting() then return end
        set_timers()
        local timer = box_style().timer == true
        if timer and had_timer == false then reset_boxes() end
        had_timer = timer
        say("mystery boxes refill: %s", tostring(options.box_refill))
    end)
end

-- After a change in the menu, and when a match begins (without `key`).
function apply_red(key)
    try("red boxes", function()
        if not hosting() then return end
        set_timers()
        if options.red_boxes then
            red.update(options, game.WaveManagerComponent.CurrentWave, false, in_use)
        elseif key == "red_boxes" then
            red.switched_off(in_use)
        end
        say("red boxes: %s, from round %d, every %d rounds", options.red_boxes and "on" or "off",
            math.floor(options.red_first), math.floor(options.red_every))
    end)
end

-- 3. Magazine check ---------------------------------------------------------

-- All rounds that are left, if ammo is limited, the kind of special ammo, and the
-- health of the player at this computer, if they want to see it.
local function show_ammo(gun, loaded, size)
    local text, kind = ("%d/%d"):format(loaded, size), special.of(gun)
    local limited = match() and options.limit_ammo
    if limited then text = ("%s (%d)"):format(text, loaded + spare_rounds(gun.MagazineManager)) end
    if kind then text = text .. "\n" .. kind.name end
    local left
    if match() and own.mag_check_health and valid(gun.CharacterOwner) and gun.CharacterOwner:IsLocallyControlled() then
        try("the player's health", function() left = health.of_player(gun.CharacterOwner) end)
    end
    if left then text = text .. "\nHealth " .. left end
    if kind or limited or left then gun.HudMagazine.AmmoText:SetText(FText(text)) end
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
        if visible:get() and any_game() then show_ammo(self:get(), loaded:get(), size:get()) end
    end,
    [BOX .. ":SpawnItem"] = function(self)
        if not hosting() or not is_upgraded(self:get()) then return end
        local box = self:get()
        -- Not in here: UE4SS holds a lock while a hook runs. If the new gun still
        -- has to be loaded, the game waits for its loading thread and that one for
        -- the lock, so the game freezes.
        ExecuteInGameThreadWithDelay(1, function()
            try("filling a red box", function()
                if not hosting() or not valid(box) or not box.bIsOpen or not is_upgraded(box) then return end
                red.opened(box, options, game.WaveManagerComponent.CurrentWave)
            end)
        end)
    end,
}
for path, run in pairs(special.hooks(options)) do
    waiting[path] = function(...) if any_game() then run(...) end end
end
local function hook_loaded()
    for path, run in pairs(waiting) do
        if valid(StaticFindObject(path)) then
            waiting[path] = nil
            RegisterHook(path, function(...) try(path, run, ...) end)
        end
    end
end

sync.listen(own, function(settings)
    local limited = options.limit_ammo
    hosts = settings
    if options.limit_ammo ~= limited then apply_limit() end
end, BDSM.message)

-- The gun that the player at this computer has in hand, or nil.
local function own_gun()
    local gun
    each_player(function(pawn)
        if pawn:IsLocallyControlled() then gun = gun_of(pawn) end
    end)
    return gun
end

local wave
function forget_match()
    wave, supplied, armed, had_timer = nil, {}, {}, nil
    in_hand, taken_from, reloading = {}, {}, {}
    crates.left_match()
    red.left_match()
    loot.left_match()
    testing.left_match()
    health.left_match()
    sync.again()
    try("special ammo", special.left_match)
end

-- Only for `bdsm ammo`, which works in every mode.
local function step_elsewhere()
    if not any_game() then return end
    try("hooks", hook_loaded)
    local gun
    try("own gun", function() gun = own_gun() end)
    try("special ammo", special.step, gun, options)
    try("settings", function()
        if not guest and testing.any_chosen() then sync.send(own, other.PlayerArray) end
    end)
end

local playing = false
LoopInGameThreadWithDelay(INTERVAL, function()
    if not match() then
        -- Only once, as the next host's settings can arrive while the map still loads.
        if playing then
            playing, guest, hosts = false, false, {}
            forget_match()
        end
        return step_elsewhere()
    end
    playing, other = true, nil
    try("hooks", hook_loaded)
    if options.limit_ammo then try("players", each_player, make_finite) end
    local gun
    try("own gun", function() gun = own_gun() end)
    try("special ammo", special.step, gun, options)
    try("health", health.look, own, gun)
    try("dead zombies", function()
        if hosting() and options.loot_ammo and options.limit_ammo then loot.look() else loot.left_match() end
    end)
    try("testing", function()
        if not hosting() then return end
        testing.stop_grabs(options.infinite_health)
        each_player(function(pawn)
            if pawn:IsA(StaticFindObject(PLAYER)) then testing.step(pawn, gun_of(pawn), options) end
        end)
    end)
    try("rounds", function()
        if not hosting() then return end
        sync.send(own, game.PlayerArray)
        red.step(options, #game.PlayerArray, in_use)
        local now = game.WaveManagerComponent.CurrentWave
        if now == wave then return end
        if not wave then
            apply_style()
            apply_red()
        else
            sync.again()
            -- Again in every round, for boxes in parts of the map that load later.
            set_timers()
            if boxes.refill(box_style(), now) then say("round %d: refilled %d boxes", now, reset_boxes()) end
            if options.red_boxes then red.update(options, now, true, in_use) end
        end
        wave = now
    end)
end)

LoopInGameThreadWithDelay(SEARCH_INTERVAL, function()
    if not loot.any() then return end
    try("ammo from zombies", function()
        if hosting() then each_player(search_body) end
    end)
end)

LoopInGameThreadWithDelay(FRAME, function()
    try("effects", visuals.step)
    try("health", health.step)
end)

BDSM.command("ammo", testing.USAGE, function(name)
    if not any_game() then return BDSM.message("The ammo can only be changed in a game.") end
    if guest then return BDSM.message("Only the host can change the ammo.") end
    BDSM.message(testing.set_ammo(own_gun(), name or ""))
end)

say("ready")

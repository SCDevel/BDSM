-- Opening, closing and refilling the game's mystery boxes. Only for the host.
local tools = require("tools")
local valid, in_level = tools.valid, tools.in_level

local crates = {}

-- A box's gun that nobody took is still this close to it, in centimetres.
local REACH = 200
-- Stands for "never" as the time after which the game refills a box, in seconds.
local NEVER = 1000000
-- Places of these values in the game's lists of what it sends to other players.
local IS_OPEN, IS_VISIBLE = 10, 15

function crates.all()
    local list = {}
    for _, box in ipairs(FindAllOf("BP_RandomItemBoxMaster_C") or {}) do
        if valid(box) and in_level(box) then list[#list + 1] = box end
    end
    return list
end

local function class_name(box) return box:GetClass():GetFName():ToString() end

-- Red boxes give the guns of the player's loadout in the normal game.
function crates.is_red(box) return class_name(box) == "BP_WeaponsBoxLoadout_C" end
function crates.is_normal(box) return class_name(box) == "BP_WeaponsBox_C" end

-- Without this the game may not send a changed value to the other players.
local function send(actor, place, name)
    StaticFindObject("/Script/Engine.Default__NetPushModelHelpers"):MarkPropertyDirtyFromRepIndex(actor, place, FName(name))
    actor:FlushNetDormancy()
end

-- The box only fills a place whose last item is gone, so it has to forget the
-- ones that were taken. Reading past the end of an empty list adds an empty place.
local function forget_items(box)
    local places = #box.SpawnedItems
    box.SpawnedItems:Empty()
    for index = 1, places do local _ = box.SpawnedItems[index] end
end

-- Closes an open box, so that it can be used again. An item that nobody took is
-- lost. `in_use` tells whether an item near the box belongs to a player.
function crates.refill(box, in_use)
    if not box.bIsOpen then return false end
    for index = 1, #box.SpawnedItems do
        local item = box.SpawnedItems[index]
        if valid(item) and not in_use(item) and box:GetDistanceTo(item) < REACH then item:K2_DestroyActor() end
    end
    forget_items(box)
    box.bIsOpen = false
    send(box, IS_OPEN, "bIsOpen")
    box:OnRep_bIsOpen()
    box.BodycamInteractable:UnlockInteraction(true)
    return true
end

-- Leaves the box open and empty, as if it had been used.
function crates.shut(box)
    box.bIsOpen = true
    send(box, IS_OPEN, "bIsOpen")
    box:UpdateDoor()
    box.BodycamInteractable:LockInteraction(true)
end

-- Removes everything from the box, except for `keep` if that is given.
function crates.empty(box, keep)
    for index = 1, #box.SpawnedItems do
        local item = box.SpawnedItems[index]
        if valid(item) and not (keep and item:GetAddress() == keep:GetAddress()) then item:K2_DestroyActor() end
    end
    forget_items(box)
end

-- Puts `gun` in the first place of the box, instead of what it holds.
function crates.replace_items(box, gun)
    crates.empty(box, gun)
    box.SpawnedItems[1] = gun
    gun.bIsVisible = true
    send(gun, IS_VISIBLE, "bIsVisible")
    gun:OnRep_bIsVisible()
end

-- Boxes' own times, by name. The game reads a box's time when it is opened.
local times = {}

-- Lets the game refill this box by its own timer, or not.
function crates.set_timer(box, on)
    local name = box:GetFullName()
    if on then
        if times[name] then box.RespawnTime = times[name] end
        times[name] = nil
    elseif not times[name] then
        times[name] = box.RespawnTime
        box.RespawnTime = NEVER
    end
end

function crates.left_match() times = {} end

return crates

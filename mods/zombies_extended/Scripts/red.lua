-- Red boxes: a random gun like in the normal ones, but always with special ammo,
-- and only in some rounds. Only for the host.
local tools, boxes, crates = require("tools"), require("boxes"), require("crates")
local kinds, special = require("kinds"), require("special")
local valid, say = tools.valid, tools.say

local red = {}

local waiting = {} -- boxes that are not available yet, by name
local given = {}   -- guns that were taken since the last refill, by box name
local offered = {} -- the gun that is in the box now, by box name
local used = {}    -- boxes that stay open until the next refill, by name
local guns = {}    -- all guns that came from red boxes, by name

function red.left_match() waiting, given, offered, used, guns = {}, {}, {}, {}, {} end

function red.has_given(gun) return guns[gun:GetFullName()] == true end

-- The game has just opened this box and put the player's loadout into it. Not
-- for use inside a hook, because this can load a gun.
function red.opened(box, options, now)
    used[box:GetFullName()] = box
    crates.set_timer(box, false)
    if now < options.red_first then
        -- This part of the map was loaded after the round began.
        crates.empty(box)
        waiting[box:GetFullName()] = true
        return
    end
    local gun
    for _, other in ipairs(crates.all()) do
        if crates.is_normal(other) then
            gun = other:SpawnItemForSlot(box.WepSpawn, 0)
            break
        end
    end
    if not valid(gun) then
        say("red box: no random gun, so it keeps the one from the loadout")
        gun = box.SpawnedItems[1]
    end
    if not valid(gun) then error("the box is empty") end

    local place = kinds.choose(options)
    if place then special.mark(gun, place) end
    crates.replace_items(box, gun)
    guns[gun:GetFullName()] = true
    offered[box:GetFullName()] = gun
    say("red box: %s, %s", gun:GetClass():GetFName():ToString(), place and kinds.list[place].name or "normal ammo")
end

local function refill(name, box, in_use)
    waiting[name], offered[name], used[name] = nil, nil, nil
    return crates.refill(box, in_use)
end

-- Makes red boxes available or not. `new` tells that round `now` has just begun.
function red.update(options, now, new, in_use)
    local first, every = math.floor(options.red_first), math.floor(options.red_every)
    local refilled = 0
    for _, box in ipairs(crates.all()) do
        if crates.is_red(box) then
            local name = box:GetFullName()
            if now < first then
                if not box.bIsOpen then
                    crates.shut(box)
                    waiting[name] = true
                end
            elseif waiting[name] or new and boxes.red_refill(first, every, now) then
                given[name] = nil
                if refill(name, box, in_use) then refilled = refilled + 1 end
            end
            if box.bIsOpen then used[name] = box end
        end
    end
    if refilled > 0 then say("round %d: refilled %d red boxes", now, refilled) end
end

-- From now on red boxes are like in the normal game, so none may stay shut.
function red.switched_off(in_use)
    for _, box in ipairs(crates.all()) do
        if crates.is_red(box) then refill(box:GetFullName(), box, in_use) end
    end
    given = {}
end

-- With one gun per player, a box can be used again as soon as its gun was taken,
-- until it has given as many guns as there are players.
function red.step(options, players, in_use)
    if not options.red_boxes then return end
    for name, box in pairs(used) do
        local gun = offered[name]
        if gun and (not valid(gun) or valid(gun.CharacterOwner)) then
            offered[name], gun = nil, nil
            given[name] = (given[name] or 0) + 1
        end
        if not valid(box) then
            used[name] = nil
        elseif options.red_guns == "one per player" and not gun and given[name] and given[name] < players then
            refill(name, box, in_use)
        elseif not box.bIsOpen then
            -- The game's own timer, which had begun before it was switched off.
            offered[name] = nil
            crates.shut(box)
        end
    end
end

return red

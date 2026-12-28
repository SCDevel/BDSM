-- Red boxes: a random gun like in the normal ones, but always with special ammo,
-- and only in some rounds. Only for the host.
local tools, boxes, crates = require("tools"), require("boxes"), require("crates")
local kinds, special = require("kinds"), require("special")
local valid, say = tools.valid, tools.say

local red = {}

local waiting = {} -- boxes that are not available yet, by name
local given = {}   -- guns that were taken since the last refill, by box name
local offered = {} -- the box and the gun in it, by box name
local guns = {}    -- all guns that came from red boxes, by name

function red.left_match() waiting, given, offered, guns = {}, {}, {}, {} end

function red.has_given(gun) return guns[gun:GetFullName()] == true end

-- The game has just opened this box and put the player's loadout into it.
function red.opened(box, options, now)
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
    offered[box:GetFullName()] = { box = box, gun = gun }
    say("red box: %s, %s", gun:GetClass():GetFName():ToString(), place and kinds.list[place].name or "normal ammo")
end

-- Makes red boxes available or not. `new` tells that round `now` has just begun.
function red.update(options, now, new, in_use)
    local first, every = math.floor(options.red_first), math.floor(options.red_every)
    local refilled, off = 0, not options.red_boxes
    for _, box in ipairs(crates.all()) do
        if crates.is_red(box) then
            local name = box:GetFullName()
            if not off and now < first then
                if not box.bIsOpen then
                    crates.shut(box)
                    waiting[name] = true
                end
            elseif off or waiting[name] or new and boxes.red_refill(first, every, now) then
                waiting[name], given[name], offered[name] = nil, nil, nil
                if crates.refill(box, in_use) then refilled = refilled + 1 end
            end
        end
    end
    if refilled > 0 then say("round %d: refilled %d red boxes", now, refilled) end
end

-- With one gun per player, a box can be used again as soon as its gun was taken,
-- until it has given as many guns as there are players.
function red.step(options, players, in_use)
    for name, offer in pairs(offered) do
        if not valid(offer.box) then
            offered[name] = nil
        elseif not valid(offer.gun) or valid(offer.gun.CharacterOwner) then
            offered[name] = nil
            given[name] = (given[name] or 0) + 1
            if options.red_guns == "one per player" and given[name] < players then crates.refill(offer.box, in_use) end
        end
    end
end

return red

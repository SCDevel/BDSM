-- Health of zombies, as a bar above the head or as a percentage while the gun
-- points at one, and of the player. Each player chooses this for themselves.
local tools, parts = require("tools"), require("parts")
local valid, plain, plus = tools.valid, parts.plain, parts.plus

local health = {}

-- What can be adjusted. Lengths are in centimetres.
local look = {
    range = 3000,
    above = 22, -- the body
    wide = 46, high = 4.5,
    bar_glow = 0.6,
    full = { R = 0.05, G = 0.8, B = 0.1, A = 1 },
    empty = { R = 0.9, G = 0.03, B = 0.02, A = 1 },
    aim_wide = 45, aim_high = 105, -- how far from a body's middle the gun may point
    text_size = 24, opacity = 0.45,
    fade = 0.06, -- per frame, once the gun points elsewhere
}

local CUBE = "/Engine/BasicShapes/Cube.Cube" -- 1 metre wide
local BLACK = { R = 0, G = 0, B = 0, A = 1 }
local COLLAPSED, PASS_THROUGH = 1, 3 -- of texts on the screen; the second gets no clicks
local AIM_FRAMES = 6 -- a new look at where the gun points after so many frames

local zombies = {} -- the living ones, by name
local gun          -- in this player's hands
local wants_bars, wants_text = false, false
local label, label_failed -- the percentage
local frames = 0

-- For guests, a new zombie can be there before the host has sent all of it.
local function is_alive(zombie)
    return valid(zombie) and valid(zombie.WW_SurvivorStatus) and valid(zombie.CharacterSet)
        and not zombie.WW_SurvivorStatus:IsDeadOrDying()
end

local function share_of(zombie)
    local full = zombie.WW_SurvivorStatus:GetMaxHealth()
    if full <= 0 then return 1 end -- not known yet
    return math.max(0, math.min(1, zombie.CharacterSet.Health.CurrentValue / full))
end

-- Never 0 for somebody who is alive.
local function percent(share) return ("%d%%"):format(math.ceil(share * 100 - 0.001)) end

-- This player's health, or nil if the game doesn't tell.
function health.of_player(pawn)
    local found = {}
    pawn:GetSurvivorStatuts(found)
    if not valid(found.SurvivorComponant) then return end
    local full = found.SurvivorComponant:GetMaxHealth()
    return full > 0 and percent(math.max(0, math.min(1, pawn.CharacterSet.Health.CurrentValue / full))) or nil
end

-- Bars -------------------------------------------------------------------------

local function remove_bar(shown)
    if shown.back and valid(shown.zombie) then parts.remove({ shown.fill, shown.back }, shown.zombie) end
    shown.back, shown.fill, shown.share = nil, nil, nil
end

local function add_bar(shown)
    local function cube(colour, glow)
        return parts.add(shown.zombie, parts.SHAPE, function(part)
            part:SetStaticMesh(parts.asset_at(CUBE))
            shown.paint = parts.paint(part, colour, glow)
        end)
    end
    shown.back = cube(BLACK, 0)
    shown.fill = cube(look.full, look.bar_glow)
    shown.fill:K2_AttachToComponent(shown.back, FName("None"), 2, 2, 2, false)
    shown.back:SetRelativeScale3D({ X = 0.01, Y = look.wide / 100, Z = look.high / 100 })
    shown.height = shown.zombie.CapsuleComponent:GetScaledCapsuleHalfHeight() + look.above
end

-- The coloured part gets shorter from the right. Its sizes are shares of the
-- black one, which it sticks out of.
local function fill_bar(shown)
    local share = share_of(shown.zombie)
    if share == shown.share then return end
    shown.share = share
    local colour = { A = 1 }
    for _, part in ipairs({ "R", "G", "B" }) do
        colour[part] = look.empty[part] + (look.full[part] - look.empty[part]) * share
    end
    shown.paint:SetVectorParameterValue(FName("Emissive Color"), colour)
    shown.fill:SetRelativeScale3D({ X = 1.5, Y = math.max(share, 0.01) * 0.96, Z = 0.7 })
    shown.fill:K2_SetRelativeLocation({ X = 0, Y = (1 - share) * 48, Z = 0 }, false, {}, false)
end

local function place_bar(shown, camera)
    local place = plain(shown.zombie:K2_GetActorLocation())
    local way, distance = parts.towards(place, camera)
    if distance > look.range then return remove_bar(shown) end
    if not shown.back then add_bar(shown) end
    if not valid(shown.back) or not valid(shown.fill) then return end
    fill_bar(shown)
    place.Z = place.Z + shown.height
    way = parts.towards(place, camera)
    shown.back:K2_SetWorldLocationAndRotation(place, {
        Pitch = math.deg(math.asin(way.Z)), Yaw = math.deg(math.atan(way.Y, way.X)), Roll = 0,
    }, false, {}, false)
end

-- Percentage -------------------------------------------------------------------

local function create(class, owner)
    local widget = StaticConstructObject(StaticFindObject("/Script/UMG." .. class), owner)
    if not valid(widget) then error("could not create a " .. class) end
    return widget
end

local function set_font(text, source)
    text:SetFont(source.Font)
    text.Font.Size = look.text_size
end

local function add_label(player)
    local widget = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        :Create(player, StaticFindObject("/Script/UMG.UserWidget"), player)
    if not valid(widget) then error("could not create a widget") end
    if not valid(widget.WidgetTree) then widget.WidgetTree = create("WidgetTree", widget) end
    local text = create("TextBlock", widget.WidgetTree)
    local other = FindFirstOf("CommonTextBlock")
    if valid(other) then set_font(text, other) end
    text:SetColorAndOpacity({ SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 }, ColorUseRule = 0 })
    widget.WidgetTree.RootWidget = text
    widget:SetVisibility(COLLAPSED)
    widget:AddToViewport(10)
    widget:SetAlignmentInViewport({ X = 0.5, Y = 1 })
    label = { widget = widget, text = text, strength = 0 }
end

local function show_label(strength)
    if strength == label.strength then return end
    if (strength > 0) ~= (label.strength > 0) then
        label.widget:SetVisibility(strength > 0 and PASS_THROUGH or COLLAPSED)
    end
    label.strength = strength
    label.widget:SetRenderOpacity(strength * look.opacity)
end

local function remove_label()
    if label and valid(label.widget) then label.widget:RemoveFromParent() end
    label = nil
end

-- Where the gun would shoot from, and in which direction.
local function aim()
    local origin, found = {}, {}
    gun:GetBulletSpawnOrigin(origin)
    if not valid(origin.BulletSpawnOriginComponent) then return end
    gun:GetInitialFireDirection(true, found)
    return plain(origin.BulletSpawnOriginComponent:K2_GetComponentLocation()), plain(found.FireDirection or found)
end

-- The nearest zombie that the gun points at, if nothing is in between.
local function aimed_at(player)
    local from, way = aim()
    if not from then return end
    local best, nearest
    for _, shown in pairs(zombies) do
        if valid(shown.zombie) then
            local middle = plain(shown.zombie:K2_GetActorLocation())
            local to = plus(middle, from, -1)
            local along = to.X * way.X + to.Y * way.Y + to.Z * way.Z
            local off = plus(to, way, -along)
            if along > 0 and along < (nearest or math.huge) and math.abs(off.Z) < look.aim_high
                and off.X * off.X + off.Y * off.Y < look.aim_wide * look.aim_wide then
                best, nearest = shown, along
            end
        end
    end
    if best and player:LineOfSightTo(best.zombie, { X = 0, Y = 0, Z = 0 }, false) then return best end
end

local function step_label()
    if label and not valid(label.widget) then label = nil end
    if not valid(gun) or not valid(gun.CharacterOwner) then return label and show_label(0) end
    local player = gun.CharacterOwner.Controller
    if not valid(player) then return end
    if not label then add_label(player) end
    -- The text of the magazine check only exists once that was used.
    if not label.font and valid(gun.HudMagazine) then
        set_font(label.text, gun.HudMagazine.AmmoText)
        label.font = true
    end
    if frames % AIM_FRAMES == 0 then
        local target = aimed_at(player)
        label.aimed = target ~= nil
        label.shown = target or label.shown
    end
    local shown = label.shown
    if not shown then return end
    -- Also over once it is dead.
    local over = not is_alive(shown.zombie)
    local strength = not over and label.aimed and 1 or math.max(0, label.strength - look.fade)
    if over then label.aimed = false end
    if valid(shown.zombie) and strength > 0 then
        local place, screen = plain(shown.zombie:K2_GetActorLocation()), {}
        place.Z = place.Z + shown.zombie.CapsuleComponent:GetScaledCapsuleHalfHeight() + look.above
        if player:ProjectWorldLocationToScreen(place, screen, true) then
            local at = screen.ScreenLocation or screen
            label.widget:SetPositionInViewport({ X = at.X, Y = at.Y }, true)
        end
        if not over then
            local text = percent(share_of(shown.zombie))
            if text ~= label.content then
                label.text:SetText(FText(text))
                label.content = text
            end
        end
    else
        strength, label.shown = 0, nil
    end
    show_label(strength)
end

-- For main.lua -------------------------------------------------------------------

function health.left_match()
    for _, shown in pairs(zombies) do tools.try("removing health bars", remove_bar, shown) end
    tools.try("removing the percentage", remove_label)
    zombies, gun, label_failed = {}, nil, nil
    wants_bars, wants_text = false, false
end

-- Twice in a second: who is alive, and what this player wants to see.
function health.look(own, own_gun)
    local on = own.zombie_health == true
    wants_bars = on and own.zombie_health_style == "bar above the head"
    wants_text = on and not wants_bars
    gun = own_gun
    if not wants_text then remove_label() end
    local alive = {}
    if on then
        for _, zombie in ipairs(FindAllOf("Zombie_C") or {}) do
            if is_alive(zombie) and tools.in_level(zombie) then
                local name = zombie:GetFullName()
                alive[name] = zombies[name] or { zombie = zombie }
            end
        end
    end
    for name, shown in pairs(zombies) do
        if not wants_bars or not alive[name] then remove_bar(shown) end
    end
    zombies = alive
end

-- In every frame.
function health.step()
    frames = frames + 1
    if wants_text and not label_failed and not tools.try("the percentage", step_label) then
        label_failed = true -- it would fail in every frame
        tools.try("removing the percentage", remove_label)
    end
    if not wants_bars or not next(zombies) then return end
    local camera
    for _, shown in pairs(zombies) do
        if not shown.failed and is_alive(shown.zombie) then
            camera = camera or parts.camera_for(shown.zombie)
            if not tools.try("a health bar", place_bar, shown, camera) then
                shown.failed = true
                tools.try("removing health bars", remove_bar, shown)
            end
        end
    end
end

return health

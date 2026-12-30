-- What players can use on an exported map: doors and weapon boxes of the game, gates and buttons. Also its texts.
-- Not for mods: this can change in any version. See docs/modding/map-files.md.
--
-- The game shares doors and weapon boxes with all players. Gates, buttons and texts are only known to
-- BDSM: each computer has its own, and the host tells everyone how they are.

local core = require("BDSM.core")
local map_loader = require("BDSM.map_loader")
local prompts = require("BDSM.prompts")

local map_things = {}

local ZOMBIES = "/Game/BodycamZombies/Environnment/"
local CLASSES = { door = ZOMBIES .. "Door/BP_Door", box = ZOMBIES .. "WeaponsBox/BP_WeaponsBox",
    loadout = ZOMBIES .. "WeaponsBox/BP_WeaponsBoxLoadout" }
-- The game offers a button from about 2 metres. The player can have moved on since then.
local REACH = 500 -- centimetres
local QUERY_AND_PHYSICS = 3 -- ECollisionEnabled
local MOVABLE = 2 -- EComponentMobility
local CENTER = 1 -- EHorizTextAligment and EVerticalTextAligment

local Things = {}
Things.__index = Things

-- How gates and buttons are: names of open gates, and numbers of buttons that can't be used again.
-- Then a line for each button that a mod locked or gave another text: its number, 1 if it is locked, its text.
-- And one for each text that a mod changed: t and its number, what it says.
function Things:state()
    local open, used = {}, {}
    for name in pairs(self.open) do open[#open + 1] = name end
    for index in pairs(self.used) do used[#used + 1] = index end
    table.sort(open)
    table.sort(used)
    local lines = { table.concat(open, ",") .. ";" .. table.concat(used, ",") }
    for index in ipairs(self.map.buttons) do
        if self.locked[index] or self.texts[index] then
            lines[#lines + 1] = ("%d;%d;%s"):format(index, self.locked[index] and 1 or 0, self.texts[index] or "")
        end
    end
    for index in ipairs(self.map.texts) do
        if self.words[index] then lines[#lines + 1] = ("t%d;%s"):format(index, self.words[index]) end
    end
    return table.concat(lines, "\n")
end

-- Shows a text as it is now.
local function show_text(self, index)
    local component = self.signs[index]
    if core.valid(component) then component:K2_SetText(FText(core.plain(self.words[index] or self.map.texts[index].text))) end
end

-- Shows a button as it is now.
local function show_button(self, index)
    local prompt = self.prompts[index]
    if not prompt then return end
    prompt:set_text(self.texts[index] or self.map.buttons[index].text)
    if self.used[index] or self.locked[index] then prompt:close() else prompt:open() end
end

-- Shows or hides a thing of a gate, with its collision: an actor, or a table with the `ground` of
-- something that moves.
local function show(thing, visible)
    local ground = type(thing) == "table" and thing.ground
    if ground then
        if core.valid(ground) then ground:SetCollisionEnabled(visible and QUERY_AND_PHYSICS or 0) end
    elseif core.valid(thing) then
        thing:SetActorHiddenInGame(not visible)
        thing:SetActorEnableCollision(visible)
    end
end

local function show_gate(self, name)
    local open = self.open[name] == true
    for _, thing in ipairs(self.map.gates[name]) do show(thing, not open) end
end

-- For guests: makes everything as the host says.
function Things:apply(text)
    local open, used, more = text:match("^([%w_.,-]*);([%d,]*)(.*)$")
    if not open or more ~= "" and more:sub(1, 1) ~= "\n" then return end
    local now = {}
    for name in open:gmatch("[^,]+") do now[name] = true end
    for name in pairs(self.map.gates) do
        if self.open[name] ~= now[name] then
            self.open[name] = now[name]
            show_gate(self, name)
        end
    end
    local buttons = {} -- how each is now
    for number in used:gmatch("%d+") do buttons[math.tointeger(tonumber(number))] = { used = true } end
    for number, locked, own in more:gmatch("\n(%d+);([01]);([^\n]*)") do
        local index = math.tointeger(tonumber(number))
        buttons[index] = buttons[index] or {}
        buttons[index].locked, buttons[index].text = locked == "1" or nil, own ~= "" and own or nil
    end
    for index in ipairs(self.map.buttons) do
        local one = buttons[index] or {}
        if self.used[index] ~= one.used or self.locked[index] ~= one.locked or self.texts[index] ~= one.text then
            self.used[index], self.locked[index], self.texts[index] = one.used, one.locked, one.text
            show_button(self, index)
        end
    end
    local words = {}
    for number, own in more:gmatch("\nt(%d+);([^\n]+)") do words[math.tointeger(tonumber(number))] = own end
    for index in ipairs(self.map.texts) do
        if self.words[index] ~= words[index] then
            self.words[index] = words[index]
            show_text(self, index)
        end
    end
end

-- Only for the host. Changes all buttons with this event, and returns whether there is one.
-- `change` returns whether something is new.
local function set_buttons(self, event, change)
    local found, new = false, false
    for index, button in ipairs(self.map.buttons) do
        if button.event == event then
            found = true
            if change(index, button) then
                new = true
                show_button(self, index)
            end
        end
    end
    if new then self.changed() end
    return found
end

---Only for the host. Unlocking also lets a button that works once be used again.
function Things:lock_button(event, locked)
    return set_buttons(self, event, function(index)
        if (self.locked[index] == true) == locked and (locked or not self.used[index]) then return false end
        self.locked[index] = locked or nil
        if not locked then self.used[index] = nil end
        return true
    end)
end

---Only for the host.
function Things:set_button_text(event, text)
    return set_buttons(self, event, function(index, button)
        local own = text ~= button.text and text or nil
        if self.texts[index] == own then return false end
        self.texts[index] = own
        return true
    end)
end

---Only for the host. Returns whether there is such a text.
function Things:set_text(name, text)
    for index, one in ipairs(self.map.texts) do
        if one.name == name then
            local own = text ~= one.text and text or nil
            if self.words[index] ~= own then
                self.words[index] = own
                show_text(self, index)
                self.changed()
            end
            return true
        end
    end
    return false
end

-- Where a button is now: it can belong to something that moves.
local function place_of(self, index)
    local anchor = self.anchors[index]
    if self.map.buttons[index].gate and core.valid(anchor) then return anchor:K2_GetActorLocation() end
    return map_loader.place(self.map.buttons[index].place)
end

-- Only for the host. Returns whether there is such a gate.
function Things:set_gate(name, open)
    if not self.map.gates[name] then return false end
    if (self.open[name] == true) ~= open then
        self.open[name] = open or nil
        show_gate(self, name)
        self.changed()
    end
    return true
end

-- Only for the host: a player pressed a button.
function Things:press(index, pawn, player)
    local button = self.map.buttons[index]
    if not button or self.used[index] or self.locked[index] or not core.valid(pawn) then return end
    local place, at = place_of(self, index), pawn:K2_GetActorLocation()
    if (at.X - place.X) ^ 2 + (at.Y - place.Y) ^ 2 + (at.Z - place.Z) ^ 2 > REACH ^ 2 then return end
    if button.once then
        self.used[index] = true
        show_button(self, index)
        self.changed()
    end
    self.fire(button, player)
end

local function spawn(world, kind, one)
    local path = CLASSES[kind]
    local name = path:match("[^/]+$")
    -- A Blueprint's class is only there once its asset was loaded.
    LoadAsset(path .. "." .. name)
    local class = StaticFindObject(path .. "." .. name .. "_C")
    if not core.valid(class) then error("the game has no " .. name, 0) end
    local actor = world:SpawnActor(class, map_loader.place(one.place), { Pitch = 0, Yaw = one.yaw, Roll = 0 })
    if not core.valid(actor) then error("the game could not place a " .. name, 0) end
end

-- Puts a text into the world, and returns its component. It is readable from the side that its X points to.
local function write(world, map, one)
    local actor = world:SpawnActor(StaticFindObject("/Script/Engine.TextRenderActor"), map_loader.place(one.place),
        { Pitch = 0, Yaw = 0, Roll = 0 })
    if not core.valid(actor) then error("the game could not place a text", 0) end
    local component = actor.TextRender
    component:SetMobility(MOVABLE)
    actor:K2_SetActorRotation(one.rotation, false) -- SpawnActor mixes up pitch and roll
    component:SetHorizontalAlignment(CENTER)
    component:SetVerticalAlignment(CENTER)
    component:SetWorldSize(one.size)
    local bytes = { A = 255 }
    for _, part in ipairs({ "R", "G", "B" }) do bytes[part] = math.floor(one.colour[part] * 255 + 0.5) end
    component:SetTextRenderColor(bytes)
    if one.gate then map_loader.join_gate(map, one.gate, actor, component) end
    return component
end

---Call it once the map is built.
---@param world any
---@param map table from map_loader.build
---@param host boolean whether this player is in charge
---@param hooks { pressed: fun(index: integer), fire: fun(button: table, player: table?), changed: fun() } `pressed`: this player
---used a button. The others are only for the host: do what a button does, and tell the guests.
---@return table things
function map_things.start(world, map, host, hooks)
    local things = setmetatable({ map = map, open = {}, used = {}, locked = {}, texts = {}, words = {}, signs = {}, prompts = {}, anchors = {}, fire = hooks.fire, changed = hooks.changed },
        Things)
    if host then
        for _, door in ipairs(map.doors) do core.try("a door of the map", spawn, world, "door", door) end
        for _, box in ipairs(map.boxes) do core.try("a weapon box of the map", spawn, world, box.loadout and "loadout" or "box", box) end
    end
    for index, button in ipairs(map.buttons) do
        core.try("a button of the map", function()
            local anchor = world:SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), map_loader.place(button.place),
                { Pitch = 0, Yaw = 0, Roll = 0 })
            if button.gate then map_loader.ride(map, button.gate, anchor) end
            things.anchors[index] = anchor
            things.prompts[index] = prompts.prompt(anchor, { text = button.text, on_use = function() hooks.pressed(index) end })
        end)
    end
    for index, one in ipairs(map.texts) do
        core.try("a text of the map", function()
            things.signs[index] = write(world, map, one)
            show_text(things, index)
        end)
    end
    return things
end

return map_things

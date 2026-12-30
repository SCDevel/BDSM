-- What players can use on an exported map: doors and weapon boxes of the game, gates and buttons.
-- Not for mods: this can change in any version. See docs/modding/map-files.md.
--
-- The game shares doors and weapon boxes with all players. Gates and buttons are only known to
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

local Things = {}
Things.__index = Things

-- How gates and buttons are: names of open gates, and numbers of buttons that can't be used again.
function Things:state()
    local open, used = {}, {}
    for name in pairs(self.open) do open[#open + 1] = name end
    for index in pairs(self.used) do used[#used + 1] = index end
    table.sort(open)
    table.sort(used)
    return table.concat(open, ",") .. ";" .. table.concat(used, ",")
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
    local open, used = text:match("^([%w_.,-]*);([%d,]*)$")
    if not open then return end
    local now = {}
    for name in open:gmatch("[^,]+") do now[name] = true end
    for name in pairs(self.map.gates) do
        if self.open[name] ~= now[name] then
            self.open[name] = now[name]
            show_gate(self, name)
        end
    end
    for number in used:gmatch("%d+") do
        local index = math.tointeger(tonumber(number))
        self.used[index] = true
        if self.prompts[index] then self.prompts[index]:close() end
    end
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
    if not button or self.used[index] or not core.valid(pawn) then return end
    local place, at = map_loader.place(button.place), pawn:K2_GetActorLocation()
    if (at.X - place.X) ^ 2 + (at.Y - place.Y) ^ 2 + (at.Z - place.Z) ^ 2 > REACH ^ 2 then return end
    if button.once then
        self.used[index] = true
        if self.prompts[index] then self.prompts[index]:close() end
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

---Call it once the map is built.
---@param world any
---@param map table from map_loader.build
---@param host boolean whether this player is in charge
---@param hooks { pressed: fun(index: integer), fire: fun(button: table, player: table?), changed: fun() } `pressed`: this player
---used a button. The others are only for the host: do what a button does, and tell the guests.
---@return table things
function map_things.start(world, map, host, hooks)
    local things = setmetatable({ map = map, open = {}, used = {}, prompts = {}, fire = hooks.fire, changed = hooks.changed },
        Things)
    if host then
        for _, door in ipairs(map.doors) do core.try("a door of the map", spawn, world, "door", door) end
        for _, box in ipairs(map.boxes) do core.try("a weapon box of the map", spawn, world, box.loadout and "loadout" or "box", box) end
    end
    for index, button in ipairs(map.buttons) do
        core.try("a button of the map", function()
            local anchor = world:SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), map_loader.place(button.place),
                { Pitch = 0, Yaw = 0, Roll = 0 })
            things.prompts[index] = prompts.prompt(anchor, { text = button.text, on_use = function() hooks.pressed(index) end })
        end)
    end
    return things
end

return map_things

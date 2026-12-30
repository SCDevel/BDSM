-- Maps and game modes of mods, and the matches on them. See docs/api/maps-and-modes.md.
--
-- The host knows from `core.OPENING` that a match is on one of this mod's maps or in one of its
-- modes. A guest asks the host's copy of the mod.

local assets = require("BDSM.assets")
local channel = require("BDSM.channel")
local core = require("BDSM.core")
local game = require("BDSM.game")
local map_characters = require("BDSM.map_characters")
local map_file = require("BDSM.map_file")
local map_host = require("BDSM.map_host")
local map_loader = require("BDSM.map_loader")
local map_moves = require("BDSM.map_moves")
local map_things = require("BDSM.map_things")
local maps = require("BDSM.maps")
local messages = require("BDSM.messages")
local players = require("BDSM.players")
local UEHelpers = require("UEHelpers")
local zones = require("BDSM.zones")

local custom = {}

local ASK_EVERY, ASK_TIMES = 1000, 120 -- milliseconds; a guest is let in after the password
local WAVE_EVERY = 250

local own = { map = {}, mode = {} } -- of this mod, by ID
local owner -- the mod's ID
local match -- the one that runs now
local arrived_in -- the address of the world for which this is known
local seen -- the number of the last opening that was looked at
local ready = {} -- guests whose computers have built the map, by their controllers' names

-- Matches ---------------------------------------------------------------------

local Match = {}
Match.__index = Match

-- The world of the match, or nil when it is over.
local function world_of(self)
    if self ~= match then return nil end
    local world = UEHelpers.GetWorld()
    return core.valid(world) and world:GetAddress() == arrived_in and world or nil
end

-- The same, if this player is in charge of the rules.
local function rules(self) return self.role ~= "guest" and world_of(self) or nil end

---Whether this match still goes on. What belongs to its map is gone when it is over.
---@return boolean
function Match:is_running() return world_of(self) ~= nil end

---Calls `run` again and again, on the game thread, until the match is over or `run` returns true.
---@param milliseconds number
---@param run fun(): boolean?
function Match:every(milliseconds, run)
    if type(milliseconds) ~= "number" or milliseconds < 1 then error("the time must be at least 1 millisecond", 2) end
    if type(run) ~= "function" then error("`every` needs a function", 2) end
    local loop
    local work = core.repeated("a loop of a match", function()
        if not self:is_running() or run() == true then CancelDelayedAction(loop) end
    end)
    loop = LoopInGameThreadWithDelay(math.floor(milliseconds), work)
end

local function check_event(name)
    if type(name) ~= "string" or #name > 64 or not name:find("^[%w_.-]+$") then
        error("the name of an event can have up to 64 letters, digits, dots, - and _", 3)
    end
end

-- `player`: who started it, as in BDSM.players(), if a player did and this is the host.
local function tell(self, name, value, player)
    for _, part in ipairs(self.parts) do
        for _, run in ipairs(part.events[name] or {}) do
            core.try("event " .. name, run, { name = name, value = value, match = self, player = player })
        end
    end
end

local function fire(self, name, value, player)
    if not rules(self) then return false end
    channel.tell(owner .. "/event", name .. (value and "\n" .. value or ""))
    tell(self, name, value, player)
    return true
end

---Starts an event, for this player and all guests. Only the host can do this.
---@param name string
---@param value? string a text for the functions that are called
---@return boolean fired false for guests, and when the match is over
function Match:fire(name, value)
    check_event(name)
    if value ~= nil and type(value) ~= "string" then error("the value of an event must be a text", 2) end
    return fire(self, name, value)
end

---Lets zombies find their way in a box, also on what a mod placed there.
---@param options { place: table, size: table } the centre and the size of the box, in centimetres
---@return table? ground with `remove()`; nil for guests, and when the match is over
function Match:walkable(options)
    zones.check_box(options)
    local world = rules(self)
    return world and zones.walkable(world, options) or nil
end

---Makes a zone in which zombies appear, as part of the game's waves, while a player is in it.
---@param options { place: table, size: table, spawns: table[] } the centre and the size of the
---zone, and the places in it where zombies appear, in centimetres
---@return table? zone with `remove()`; nil for guests, and when the match is over
function Match:zombie_zone(options)
    zones.check_zone(options)
    local world = rules(self)
    return world and zones.add(world, options) or nil
end

---Whether this mode has the game's zombies.
---@return boolean
function Match:is_zombies() return game.now().mode == "zb" end

---Which of the game's waves it is.
---@return integer? wave 0 before the first one; nil for guests, in modes without zombies, and when the match is over
function Match:wave()
    local world = rules(self)
    return world and self:is_zombies() and zones.wave(world) or nil
end

---Where a place of the exported map is in the game's world.
---@param place { X: number, Y: number, Z: number } as in Unreal, in centimetres
---@return { X: number, Y: number, Z: number }
function Match:place(place) return map_loader.place(place) end

---A marker of the exported map.
---@param name string
---@return { name: string, place: table, yaw: number, size: table? }? marker with its place in
---the game's world, or nil if there is none
function Match:marker(name)
    local marker = self.built and self.built.markers[name]
    if not marker then return nil end
    return { name = name, place = map_loader.place(marker.place), yaw = marker.yaw, size = marker.size }
end

local function set_gate(self, name, open)
    if type(name) ~= "string" then error("a gate has a name", 3) end
    return rules(self) ~= nil and self.things ~= nil and self.things:set_gate(name, open)
end

---Opens a gate of the exported map for all players: it can't be seen, and everyone can walk through.
---@param name string
---@return boolean found false for guests, and if there is no such gate
function Match:open_gate(name) return set_gate(self, name, true) end

---Closes a gate again.
---@param name string
---@return boolean found
function Match:close_gate(name) return set_gate(self, name, false) end

---Whether a gate of the exported map is open now. Guests can ask too.
---@param name string
---@return boolean open false if there is no such gate
function Match:is_gate_open(name) return world_of(self) ~= nil and self.things ~= nil and self.things.open[name] == true end

---Locks the buttons of the exported map that start an event: nobody sees or can use them.
---@param event string
---@return boolean found false for guests, and if there is no such button
function Match:lock_button(event)
    if type(event) ~= "string" then error("a button has the name of its event", 2) end
    return rules(self) ~= nil and self.things ~= nil and self.things:lock_button(event, true)
end

---Unlocks them again, also those that work only once and were used.
---@param event string
---@return boolean found
function Match:unlock_button(event)
    if type(event) ~= "string" then error("a button has the name of its event", 2) end
    return rules(self) ~= nil and self.things ~= nil and self.things:lock_button(event, false)
end

---Changes what the buttons that start an event say.
---@param event string
---@param text string up to 40 characters
---@return boolean found
function Match:set_button_text(event, text)
    if type(event) ~= "string" then error("a button has the name of its event", 2) end
    if not map_file.is_button_text(text) then error("a button needs a text with 1 to 40 characters, in one line", 2) end
    return rules(self) ~= nil and self.things ~= nil and self.things:set_button_text(event, text)
end

---Changes what a text of the exported map says, for all players.
---@param name string
---@param text string up to 40 characters
---@return boolean found false for guests, and if there is no such text
function Match:set_text(name, text)
    if type(name) ~= "string" then error("a text of the map has a name", 2) end
    if not map_file.is_button_text(text) then error("a text of the map needs 1 to 40 characters, in one line", 2) end
    return rules(self) ~= nil and self.things ~= nil and self.things:set_text(name, text)
end

---Hides an object of the exported map for all players, who can then walk through its place. An object
---is written in map.json as a gate.
---@param name string
---@return boolean found false for guests, and if there is no such object
function Match:hide(name) return set_gate(self, name, true) end

---Shows it again.
---@param name string
---@return boolean found
function Match:show(name) return set_gate(self, name, false) end

local function spot(options)
    local read = {}
    for key, axes in pairs({ by = { "X", "Y", "Z" }, turn = { "Pitch", "Yaw", "Roll" } }) do
        local value = options[key] or {}
        if type(value) ~= "table" then error("`" .. key .. "` must be a table", 3) end
        for _, axis in ipairs(axes) do
            local number = value[axis] or 0
            if type(number) ~= "number" or not (math.abs(number) <= 200000) then
                error(("%s.%s must be a number up to 200000"):format(key, axis), 3)
            end
            read[axis] = number + 0.0
        end
    end
    return read
end

---Moves an object of the exported map for all players, who can stand on it. In map.json, such an
---object is a gate with a `pivot`. `by` and `turn` count from its place in the map, not from where it is
---now: without them it goes back.
---@param name string
---@param options { by: { X: number?, Y: number?, Z: number? }?, turn: { Pitch: number?, Yaw: number?, Roll: number? }?, seconds: number?, smooth: boolean? }
---`by` in centimetres, `turn` in degrees around the pivot, always the shorter way. `seconds` is 1 if left
---out, 0 is at once. With `smooth = false` it moves at the same speed all the way.
---@return boolean found false for guests, and if there is no such object or it can't move
function Match:move(name, options)
    if type(name) ~= "string" then error("an object has a name", 2) end
    if type(options) ~= "table" then error("`move` needs a table that says where to", 2) end
    local seconds = options.seconds or 1
    if type(seconds) ~= "number" or not (seconds >= 0 and seconds <= 3600) then error("`seconds` must be from 0 to 3600", 2) end
    local to = spot(options)
    return rules(self) ~= nil and self.moves ~= nil and self.moves:move(name, to, seconds + 0.0, options.smooth ~= false)
end

---Stops an object that moves, where it is now.
---@param name string
---@return boolean found
function Match:stop(name)
    if type(name) ~= "string" then error("an object has a name", 2) end
    return rules(self) ~= nil and self.moves ~= nil and self.moves:stop(name)
end

---Plays an animation of the exported map for all players: how objects move and turn over time. Afterwards
---they stay where it ends.
---@param name string
---@param options { loop: boolean? }? `loop`: again and again, until something else moves them
---@return boolean found false for guests, and if there is no such animation
function Match:play(name, options)
    if type(name) ~= "string" then error("an animation has a name", 2) end
    if options ~= nil and type(options) ~= "table" then error("the options must be a table", 2) end
    return rules(self) ~= nil and self.moves ~= nil and self.moves:play(name, options ~= nil and options.loop == true)
end

---Stops all objects of an animation where they are now.
---@param name string
---@return boolean found
function Match:stop_playing(name)
    if type(name) ~= "string" then error("an animation has a name", 2) end
    return rules(self) ~= nil and self.moves ~= nil and self.moves:stop_playing(name)
end

---Lets a character of the exported map do something else, for all players.
---@param name string
---@param animation string the path of one of the game's animations, for the same skeleton
---@param options { loop: boolean? }? `loop = false`: only once; it stays as it is at the end
---@return boolean found false for guests, and if there is no such character or animation, or if they don't fit
function Match:animate(name, animation, options)
    if type(name) ~= "string" then error("a character has a name", 2) end
    local path = map_file.asset_path(animation) or error("an animation needs a path that starts with /Game/, without a file ending", 2)
    if options ~= nil and type(options) ~= "table" then error("the options must be a table", 2) end
    return rules(self) ~= nil and self.characters ~= nil and self.characters:animate(name, path, not options or options.loop ~= false)
end

---Whether an object of the exported map moves now. Guests can ask too.
---@param name string
---@return boolean
function Match:is_moving(name) return world_of(self) ~= nil and self.moves ~= nil and self.moves:is_moving(name) end

---Switches a zombie zone of the exported map on or off. Zombies that are already there stay.
---@param name string
---@param on boolean
---@return boolean found false for guests, in modes without zombies, and if there is no such zone
function Match:zone(name, on)
    if type(name) ~= "string" then error("a zone has a name", 2) end
    return rules(self) ~= nil and self.zones ~= nil and self.zones:set(name, on == true)
end

---Takes a player to a marker of the exported map.
---@param player table from BDSM.players() or an event
---@param marker string the name of the marker, whose place is where the feet will be
---@return boolean done false for guests, for players without a living character, and if there is no such marker
function Match:teleport(player, marker)
    if type(player) ~= "table" then error("`teleport` needs a player from BDSM.players()", 2) end
    local to = self:marker(marker)
    if not to or not rules(self) then return false end
    if not core.valid(player.controller) then return false end
    local pawn = player.controller.Pawn
    if not core.valid(pawn) or not pawn:IsA("/Script/Engine.Character") then return false end
    map_host.move(pawn, player.controller, to.place, to.yaw)
    return true
end

-- What a trigger or a button does, and for whom. Only for the host.
local function act(what, player)
    if what.opens then match:open_gate(what.opens) end
    fire(match, what.event, nil, player)
end

local function player_of(controller)
    for _, player in ipairs(players.players()) do
        if core.valid(player.controller) and player.controller:GetFullName() == controller:GetFullName() then return player end
    end
end

-- Builds the exported map, and returns whether the match can go on.
local function build(map)
    if not map or not map.folder then return true end
    local world = world_of(match)
    if not world then return false end
    local ok, built = core.try("building " .. map.name, map_loader.build, world, map.folder)
    if not ok then
        messages.message(("The map %s could not be loaded. See the log for details."):format(map.name))
        return false
    end
    match.built = built
    local host = match.role ~= "guest"
    match.moves = map_moves.start(world, built, match, function(text) channel.tell(owner .. "/moves", text) end)
    match.characters = map_characters.start(world, built, function(text) channel.tell(owner .. "/characters", text) end)
    match.things = map_things.start(world, built, host, {
        fire = act,
        changed = function() channel.tell(owner .. "/things", match.things:state()) end,
        pressed = function(index)
            if not host then return channel.tell(owner .. "/press", tostring(index)) end
            local controller = UEHelpers.GetPlayerController()
            match.things:press(index, controller.Pawn, player_of(controller))
        end,
    })
    if host then
        map_host.start(match, built, function(controller) return ready[controller:GetFullName()] == true end, act,
            function(trigger, player)
                if trigger.left then fire(match, trigger.left, nil, player) end
            end)
        return true
    end
    channel.tell(owner .. "/ready", "built")
    -- Once the host has brought this player to the map, its own copy of the game's map can go too.
    if built.hide_base then
        match:every(500, function()
            local controller = UEHelpers.GetPlayerController()
            local pawn = core.valid(controller) and controller.Pawn
            if not core.valid(pawn) then return false end
            local centre, size = {}, {}
            for axis, low in pairs(built.low) do
                centre[axis], size[axis] = (low + built.high[axis]) / 2, built.high[axis] - low + 2000
            end
            if not map_host.inside(pawn:K2_GetActorLocation(), map_loader.place(centre), size) then return false end
            map_loader.hide_base()
            return true
        end)
    end
    return true
end

-- Tells everyone when a wave of the game starts.
local function watch_waves()
    local last = 0
    match:every(WAVE_EVERY, function()
        local wave = match:wave()
        if not wave or wave == last then return end
        last = wave
        if wave > 0 then fire(match, "bdsm.wave", tostring(wave)) end
    end)
end

local function begin(map, mode, role)
    local parts = {}
    if map then parts[1] = map end
    if mode then parts[#parts + 1] = mode end
    if #parts == 0 then return end
    match = setmetatable({ map = map and map.id, mode = mode and mode.id, role = role, parts = parts }, Match)
    if not build(map) then return end
    for _, part in ipairs(parts) do
        if part.on_start then core.try("starting " .. part.name, part.on_start, match) end
    end
    if role ~= "guest" and match:is_zombies() then watch_waves() end
end

-- Which map and mode -----------------------------------------------------------

local function ask(world, left)
    local now = UEHelpers.GetWorld()
    if left == 0 or match or arrived_in ~= world or not core.valid(now) or now:GetAddress() ~= world then return end
    channel.tell(owner .. "/match", "which")
    ExecuteInGameThreadWithDelay(ASK_EVERY, function() ask(world, left - 1) end)
end

local function answer(controller)
    -- Not yet known on a new map: the guest asks again.
    local world = UEHelpers.GetWorld()
    if not core.valid(world) or world:GetAddress() ~= arrived_in then return end
    channel.tell(owner .. "/match", match and (match.map or "") .. ";" .. (match.mode or "") or ";", controller)
end

local function told(text)
    if match or not arrived_in or game.now().role ~= "guest" then return end
    local map, mode = text:match("^([%w_-]*);([%w_-]*)$")
    if not map then return end
    if map == "" and mode == "" then
        arrived_in = nil -- stops asking
        return
    end
    begin(own.map[map], own.mode[mode], "guest")
end

local function arrive(now)
    match, ready = nil, {}
    arrived_in = UEHelpers.GetWorld():GetAddress()
    local opened = core.unpack(core.get(core.OPENING)) or {}
    local new = opened.number ~= seen
    seen = opened.number
    if now.place ~= "match" then return end
    if now.role == "guest" then return ask(arrived_in, ASK_TIMES) end
    maps.set_ground(false) -- for the map that a vote may choose
    -- After a map vote, the game goes on without BDSM: that is one of its own maps again.
    if not new or not opened.path or opened.path:match("[^/]+$") ~= now.map then return end
    begin(own.map[opened.map], own.mode[opened.mode], now.role)
end

local function watch(id)
    if owner then return end
    owner = id
    seen = (core.unpack(core.get(core.OPENING)) or {}).number
    channel.listen(id .. "/match", function(text, controller)
        if controller then answer(controller) else told(text) end
    end)
    channel.listen(id .. "/ready", function(_, controller)
        if not controller then return end
        ready[controller:GetFullName()] = true
        if match and match.things then channel.tell(id .. "/things", match.things:state(), controller) end
        if match and match.moves then
            for _, text in ipairs(match.moves:state()) do channel.tell(id .. "/moves", text, controller) end
            for _, text in ipairs(match.characters:state()) do channel.tell(id .. "/characters", text, controller) end
        end
    end)
    channel.listen(id .. "/characters", function(text, controller)
        if not controller and match and match.characters and match.role == "guest" then match.characters:apply(text) end
    end)
    channel.listen(id .. "/moves", function(text, controller)
        if not controller and match and match.moves and match.role == "guest" then match.moves:apply(text) end
    end)
    channel.listen(id .. "/things", function(text, controller)
        if not controller and match and match.things and match.role == "guest" then match.things:apply(text) end
    end)
    channel.listen(id .. "/press", function(text, controller)
        local index = math.tointeger(tonumber(text))
        if controller and index and match and match.things and rules(match) then
            match.things:press(index, controller.Pawn, player_of(controller))
        end
    end)
    channel.listen(id .. "/event", function(text, controller)
        if controller or not match or match.role ~= "guest" then return end
        local name, value = text:match("^([%w_.-]+)\n(.*)$")
        tell(match, name or text, value)
    end)
    game.on_arrive(arrive)
end

-- Adding ------------------------------------------------------------------------

local Entry = {}
Entry.__index = Entry

---Calls `run` for an event, on the computers of all players who have the mod.
---@param name string
---@param run fun(event: { name: string, value: string?, match: table }) on the game thread
function Entry:on_event(name, run)
    check_event(name)
    if type(run) ~= "function" then error("the event '" .. name .. "' needs a function", 2) end
    self.events[name] = self.events[name] or {}
    table.insert(self.events[name], run)
end

local function check(kind, options)
    if type(options) ~= "table" then error("a " .. kind .. " needs a table with its details", 3) end
    if type(options.id) ~= "string" or #options.id > 40 or not options.id:find("^[a-z0-9][a-z0-9_-]*$") then
        error("the id of a " .. kind .. " can have up to 40 small letters, digits, - and _", 3)
    end
    if type(options.name) ~= "string" or not options.name:find("%S") or #options.name > 40 then
        error("a " .. kind .. " needs a name of up to 40 characters", 3)
    end
    if options.on_start ~= nil and type(options.on_start) ~= "function" then error("`on_start` must be a function", 3) end
end

local function add(kind, mod, options, shared)
    shared.kind, shared.mod, shared.id, shared.name = kind, mod, options.id, core.plain(options.name)
    local problem = maps.add(shared)
    if problem then error(problem, 3) end
    watch(mod)
    local entry = setmetatable({ mod = mod, id = options.id, name = shared.name, on_start = options.on_start, events = {} }, Entry)
    own[kind][options.id] = entry
    return entry
end

---Adds a map. It is built on one of the game's own maps.
---@param mod string the id of your mod. The mod needs `side = "required"`.
---@param options { id: string, name: string, base: string, modes: string[]?, folder: string?, on_start: fun(match: table)? }
---`folder` is a folder in the mod's own one, with the files of an exported map.
---`base` is a map of the game, `modes` are as in `bdsm host` and only `zb` if left out.
---`on_start` is called in each match on this map, for the host and for guests.
---@return table map with `on_event`
function custom.add_map(mod, options)
    local item = core.find_mod(mod)
    check("map", options)
    if not item.required then error('a mod with a map needs side = "required" in mod.toml', 2) end
    local base = maps.game_map(options.base)
    if not base then error("`base` must be a map of the game", 2) end
    local modes = options.modes or { "zb" }
    if type(modes) ~= "table" or #modes == 0 then error("`modes` must be a list with at least one mode", 2) end
    for _, mode in ipairs(modes) do
        if not maps.is_mode(mode) then error("unknown mode '" .. tostring(mode) .. "'", 2) end
    end
    local folder = options.folder and assets.file(mod, options.folder)
    local entry = add("map", mod, options, { base = base, modes = modes })
    entry.folder = folder
    return entry
end

---Adds a game mode: one of the game's modes, with the rules of your mod on top.
---@param mod string the id of your mod
---@param options { id: string, name: string, base: string, maps: string[]?, on_start: fun(match: table)? }
---`base` is a mode as in `bdsm host`. `maps` are names of the game's maps and IDs of maps from
---mods; if left out, all maps that have `base`.
---@return table mode with `on_event`
function custom.add_mode(mod, options)
    core.find_mod(mod)
    check("mode", options)
    if not maps.is_mode(options.base) then error("`base` must be a mode of the game, for example tdm", 2) end
    local list
    if options.maps ~= nil then
        if type(options.maps) ~= "table" or #options.maps == 0 then error("`maps` must be a list with at least one map", 2) end
        list = {}
        for index, name in ipairs(options.maps) do list[index] = maps.game_map(name) or tostring(name) end
    end
    return add("mode", mod, options, { base = options.base, maps = list })
end

return custom

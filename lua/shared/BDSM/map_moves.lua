-- Moves things of an exported map: gates with a `pivot`. Not for mods: this can change in any
-- version. See docs/modding/map-files.md.
--
-- Each computer moves its own things with the engine's own function, which runs in every frame.
-- The host tells everyone where to, and a guest who comes later also how much of it is over. Animations
-- of the map have many small steps, so these are set for each picture.

local core = require("BDSM.core")
local map_loader = require("BDSM.map_loader")

local map_moves = {}

local AXES, TURNS = { "X", "Y", "Z" }, { "Pitch", "Yaw", "Roll" }
local MOVE, STOP = 0, 1 -- EMoveComponentAction
local EACH_PICTURE = 1 -- milliseconds; the engine calls it once in each

local Moves = {}
Moves.__index = Moves

local function library(name) return StaticFindObject("/Script/Engine.Default__" .. name) end
local function now(self) return library("GameplayStatics"):GetTimeSeconds(self.world) end

-- How much of a way is done after a part of its time, both from 0 to 1. As the engine does it.
local function eased(part)
    if part < 0.5 then return 2 * part ^ 2 end
    return 1 - 2 * (1 - part) ^ 2
end

-- The shorter way from one angle to another, from -180 to 180.
local function turn(from, to) return (to - from + 180) % 360 - 180 end

-- Where something is `part` of its way, from 0 to 1.
local function between(from, to, part)
    local spot = {}
    for _, axis in ipairs(AXES) do spot[axis] = from[axis] + (to[axis] - from[axis]) * part end
    for _, axis in ipairs(TURNS) do spot[axis] = from[axis] + turn(from[axis], to[axis]) * part end
    return spot
end

local function act(self, name, spot, seconds, smooth, action)
    local pivot = self.map.pivots[name]
    if not core.valid(pivot.actor) then return end
    local at = map_loader.place(pivot.place)
    library("KismetSystemLibrary"):MoveComponentTo(pivot.actor.StaticMeshComponent,
        { X = at.X + spot.X, Y = at.Y + spot.Y, Z = at.Z + spot.Z }, { Pitch = spot.Pitch, Yaw = spot.Yaw, Roll = spot.Roll },
        smooth, smooth, seconds, true, action,
        { Linkage = -1, UUID = 1, ExecutionFunction = FName("None"), CallbackTarget = pivot.actor })
end

local function put(self, name, spot)
    act(self, name, spot, 0, false, STOP)
    local pivot = self.map.pivots[name]
    if not core.valid(pivot.actor) then return end
    local at = map_loader.place(pivot.place)
    pivot.actor.StaticMeshComponent:K2_SetWorldLocationAndRotation({ X = at.X + spot.X, Y = at.Y + spot.Y, Z = at.Z + spot.Z },
        { Pitch = spot.Pitch, Yaw = spot.Yaw, Roll = spot.Roll }, false, {}, true)
end

local HOME = { X = 0, Y = 0, Z = 0, Pitch = 0, Yaw = 0, Roll = 0 }

-- Where a track of an animation is after a time.
local function spot_at(keys, time)
    local low, high = 1, #keys
    if time <= keys[1].time then return keys[1] end
    if time >= keys[high].time then return keys[high] end
    while high - low > 1 do
        local middle = (low + high) // 2
        if keys[middle].time <= time then low = middle else high = middle end
    end
    return between(keys[low], keys[high], (time - keys[low].time) / (keys[high].time - keys[low].time))
end

-- Where something is now, seen from its place in the map.
local function spot_of(self, name)
    local one = self.list[name]
    if not one then return HOME end
    if one.keys then
        local time = now(self) - one.started
        return spot_at(one.keys, one.loop and time % one.seconds or time)
    end
    local part = one.seconds > 0 and math.min((now(self) - one.started) / one.seconds, 1) or 1
    return between(one.from, one.to, one.smooth and eased(part) or part)
end

local function text_of(self, name)
    local one = self.list[name]
    if one.keys then return ("%s;=%s;%.2f;%d"):format(name, one.sequence, now(self) - one.started, one.loop and 1 or 0) end
    local numbers = {}
    for _, spot in ipairs({ one.from, one.to }) do
        for _, axis in ipairs(AXES) do numbers[#numbers + 1] = ("%.1f"):format(spot[axis]) end
        for _, axis in ipairs(TURNS) do numbers[#numbers + 1] = ("%.1f"):format(spot[axis]) end
    end
    return ("%s;%s;%.2f;%.2f;%d"):format(name, table.concat(numbers, ","), one.seconds,
        math.min(now(self) - one.started, one.seconds), one.smooth and 1 or 0)
end

-- Moves what belongs to an animation. The loop ends with the last one.
local function follow(self)
    if self.following then return end
    self.following = true
    self.match:every(EACH_PICTURE, function()
        local any = false
        for name, one in pairs(self.list) do
            if one.keys and not one.done then
                any = true
                one.done = not one.loop and now(self) - one.started >= one.seconds
                put(self, name, spot_of(self, name))
            end
        end
        self.following = any
        return not any
    end)
end

local function track(self, name, sequence, over, loop)
    for _, one in ipairs(sequence.tracks) do
        if one.gate == name then
            act(self, name, HOME, 0, false, STOP)
            self.list[name] = { keys = one.keys, sequence = sequence.name, seconds = sequence.seconds, started = now(self) - over, loop = loop }
            follow(self)
            return
        end
    end
end

---Only for the host. Returns whether there is such an animation.
function Moves:play(title, loop)
    local sequence = self.map.sequences[title]
    if not sequence then return false end
    for _, one in ipairs(sequence.tracks) do
        track(self, one.gate, sequence, 0, loop)
        self.changed(text_of(self, one.gate))
    end
    return true
end

---Only for the host. What something else moves by now goes on.
function Moves:stop_playing(title)
    local sequence = self.map.sequences[title]
    if not sequence then return false end
    for _, one in ipairs(sequence.tracks) do
        local own = self.list[one.gate]
        if own and own.sequence == title then self:stop(one.gate) end
    end
    return true
end

---Only for the host. Moves something to `to`, seen from its place in the map.
---@param name string
---@param to table X, Y, Z in centimetres, and Pitch, Yaw, Roll in degrees
---@param seconds number
---@param smooth boolean whether it starts and ends slowly
---@return boolean found false if there is no such thing, or if it can't move
function Moves:move(name, to, seconds, smooth)
    if not self.map.pivots[name] then return false end
    self.list[name] = { from = spot_of(self, name), to = to, seconds = seconds, started = now(self), smooth = smooth }
    if seconds > 0 then act(self, name, to, seconds, smooth, MOVE) else put(self, name, to) end
    self.changed(text_of(self, name))
    return true
end

---Only for the host. Something stays where it is now.
function Moves:stop(name)
    if not self.map.pivots[name] then return false end
    if self:is_moving(name) then return self:move(name, spot_of(self, name), 0, false) end
    return true
end

function Moves:is_moving(name)
    local one = self.list[name]
    return one ~= nil and (one.loop == true or now(self) - one.started < one.seconds)
end

---For a guest who comes later: a text for each thing that isn't in its first place.
function Moves:state()
    local texts = {}
    for name in pairs(self.list) do texts[#texts + 1] = text_of(self, name) end
    table.sort(texts)
    return texts
end

---For guests: does what the host's text says.
function Moves:apply(text)
    local own, title, over_already, loop = text:match("^([%w_.-]+);=([%w_.-]+);([%d.]+);([01])$")
    if own then
        local sequence, time = self.map.sequences[title], tonumber(over_already)
        if sequence and time then track(self, own, sequence, time, loop == "1") end
        return
    end
    local name, numbers, seconds, over, smooth = text:match("^([%w_.-]+);([%d.,-]+);([%d.]+);([%d.]+);([01])$")
    seconds, over = tonumber(seconds), tonumber(over)
    if not name or not self.map.pivots[name] or not seconds or not over then return end
    local read = {}
    for number in numbers:gmatch("[^,]+") do read[#read + 1] = tonumber(number) end
    if #read ~= 12 then return end
    local spots = { {}, {} }
    for index, spot in ipairs(spots) do
        for step = 1, 3 do
            spot[AXES[step]], spot[TURNS[step]] = read[(index - 1) * 6 + step], read[(index - 1) * 6 + step + 3]
        end
    end
    local from, to = spots[1], spots[2]
    smooth = smooth == "1"
    self.list[name] = { from = from, to = to, seconds = seconds, started = now(self) - over, smooth = smooth }
    if over >= seconds then return put(self, name, to) end
    -- Moving since it was sent. From where it is here, so that nobody sees a jump.
    if over > 0 then put(self, name, spot_of(self, name)) end
    act(self, name, to, seconds - over, smooth and over == 0, MOVE)
end

---Call it once the map is built.
---@param world any
---@param map table from map_loader.build
---@param match table has `every`
---@param changed? fun(text: string) tells the guests; only for the host
---@return table moves
function map_moves.start(world, map, match, changed)
    return setmetatable({ world = world, map = map, match = match, changed = changed, list = {} }, Moves)
end

return map_moves

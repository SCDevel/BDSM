-- Made by BDSM DevKit from the Level Blueprint. Each export writes this file again: change the Blueprint instead.
local BDSM = require("BDSM")

local LIMIT = 1000000 -- nodes in one go, as in Unreal
local match -- the one that runs now
local V = {} -- the Blueprint's variables by name, and what nodes gave back by number
local L -- the same for the function that runs now
local N = {} -- the nodes
local B = {} -- what the nodes need
local waiting = {} -- the Delay nodes that are running
local moves = {} -- the last movement of each object, so that only that one completes
local timers = {} -- those of Set Timer, by what they run
local people = {} -- the players by the names of their controllers, so that each stays the same
local steps, running = 0, false

function B.log(text) print(("[Blueprint] %s\n"):format(text)) end

-- Nodes -----------------------------------------------------------------------

function B.step()
    steps = steps + 1
    if steps > LIMIT then error("the Level Blueprint has an endless loop", 0) end
end

function B.run(node)
    if running then return node() end
    steps, running = 0, true
    local ok, problem = pcall(node)
    running = false
    if not ok then B.log("ERROR: " .. tostring(problem)) end
end

-- Runs something once, if this match still goes on then.
local function after(seconds, run)
    local own = match
    match:every(math.max(1, math.floor(seconds * 1000)), function()
        if own == match then run() end
        return true
    end)
end

-- `again`: starting it while it waits starts the time again.
function B.delay(id, seconds, node, again)
    if waiting[id] and not again then return end
    local token = {}
    waiting[id] = token
    after(seconds, function()
        if waiting[id] ~= token then return end
        waiting[id] = nil
        B.run(node)
    end)
end

-- Timers. A handle is false, or the timer itself: a table.
function B.timer_of(name) return timers[name] or false end
function B.has_timer(timer) return timer and timers[timer.name] == timer or false end
function B.is_timer(timer) return timer and not timer.forgotten or false end

local function wait_for(timer, seconds)
    local token = {}
    timer.token, timer.due, timer.left = token, os.clock() + seconds, nil
    after(math.max(0, seconds), function()
        if not B.has_timer(timer) or timer.token ~= token then return end
        -- The next time counts from when this one should have been, so that it doesn't get later and later.
        if timer.again then wait_for(timer, math.max(0, timer.due + timer.seconds - os.clock())) else timers[timer.name] = nil end
        B.run(timer.node)
    end)
end

function B.set_timer(name, node, seconds, again, first)
    if seconds <= 0 then return B.clear_timer(timers[name]) end
    local timer = timers[name] or { name = name }
    timers[name] = timer
    timer.node, timer.seconds, timer.again = node, seconds, again
    wait_for(timer, seconds + first)
    return timer
end

function B.forget_timer(timer)
    if timer then timer.forgotten = true end
    return false
end

-- Always gives back that there is no timer.
function B.clear_timer(timer, forget)
    if B.has_timer(timer) then timers[timer.name] = nil end
    return forget and B.forget_timer(timer) or false
end

function B.pause_timer(timer)
    if B.has_timer(timer) and not timer.left then timer.left, timer.token = timer.due - os.clock(), nil end
end

function B.resume_timer(timer)
    if B.has_timer(timer) and timer.left then wait_for(timer, timer.left) end
end

-- How much of the time is over, or is left; -1 without a timer.
function B.timer_time(timer, over)
    if not B.has_timer(timer) then return -1.0 end
    local left = timer.left or timer.due - os.clock()
    return over and timer.seconds - left or left
end

-- Which of `count` ways a Multi Gate takes now, or nil. `where` keeps those that were taken.
function B.multi_gate(where, id, count, random, again, start)
    local gate = where[id]
    if not gate then
        gate = { taken = {} }
        where[id] = gate
        if start > -1 then
            gate.taken[start] = true
            return start
        end
    end
    local free = {}
    for _ = 1, 2 do
        for index = 0, count - 1 do
            if not gate.taken[index] then free[#free + 1] = index end
        end
        if #free > 0 then break end
        if not again then return nil end
        gate.taken = {}
    end
    -- The start counts each time, if it is still free.
    local index = start >= 0 and start < count and start or 0
    if random and (index ~= start or gate.taken[index]) then
        index = free[math.random(#free)]
    else
        while gate.taken[index] do index = (index + 1) % count end
    end
    gate.taken[index] = true
    return index
end

function B.reset_gate(where, id)
    if where[id] then where[id].taken = {} end
end

-- Runs a function of the Blueprint. `frame` has its inputs, and gets its outputs.
function B.call(node, frame)
    local old = L
    L = frame
    node()
    L = old
    return frame
end

-- Before a node has run, its outputs have the default of their type.
function B.known(value, default)
    if value == nil then return default end
    return value
end

function B.out(values, name, default)
    if values == nil or values[name] == nil then return default end
    return values[name]
end

-- Only the host runs the Blueprint. Each match starts with new variables. `values` gives the event's own.
function B.start(now, node, id, values)
    if now.role == "guest" then return end
    if now ~= match then match, V, waiting, moves, timers, people = now, B.variables(), {}, {}, {}, {} end
    if id then V[id] = values() end
    if node then B.run(node) end
end

-- A player entered a trigger, or used a button.
function B.used(event, node, id)
    B.start(event.match, node, id, function() return { Player = B.person(event.player) } end)
end

-- A wave of the game started.
function B.wave(event, node, id)
    B.start(event.match, node, id, function() return { Wave = math.tointeger(tonumber(event.value)) or 0 } end)
end

-- Somebody joined or left. `which` is what this is about.
function B.on_players(which, node, id)
    BDSM.on_players(function(what, name, change)
        if what ~= which or not match or not match:is_running() then return end
        B.start(match, node, id, function() return { Player = B.person(change.player), Name = name or "A player" } end)
    end)
end

function B.attach(map, begin)
    local own = map.on_start
    map.on_start = function(now)
        if own then own(now) end
        B.start(now, begin)
    end
end

-- BDSM's nodes -----------------------------------------------------------------

-- What the Blueprint has as a player: always the same table for the same one, or false for nobody.
function B.person(player)
    if not player or not player.controller or not player.controller:IsValid() then return false end
    local id = player.controller:GetFullName()
    local person = people[id] or {}
    people[id] = person
    person.controller, person.name = player.controller, player.name or person.name
    return person
end

function B.players()
    local list = {}
    for _, player in ipairs(BDSM.players()) do list[#list + 1] = B.person(player) or nil end
    return list
end

function B.is_here(person)
    for _, one in ipairs(person and B.players() or {}) do
        if one == person then return true end
    end
    return false
end

-- The player's character, or nil if they are not alive.
function B.pawn(person)
    local pawn = B.is_here(person) and person.controller.Pawn
    return pawn and pawn:IsValid() and pawn:IsA("/Script/Engine.Character") and pawn or nil
end

function B.location(person)
    local pawn = B.pawn(person)
    if not pawn then return B.vector(0.0, 0.0, 0.0) end
    local at = pawn:K2_GetActorLocation()
    return B.vector(at.X, at.Y, at.Z)
end

function B.name_of(person) return person and person.name or "" end

function B.message(text)
    for _, person in ipairs(B.players()) do BDSM.message(text, person.controller) end
end

function B.message_to(person, text)
    if B.is_here(person) then BDSM.message(text, person.controller) end
end

function B.teleport(person, marker)
    if B.is_here(person) then match:teleport(person, marker) end
end

function B.place(name)
    local marker = match:marker(name)
    return marker and B.vector(marker.place.X, marker.place.Y, marker.place.Z) or B.vector(0.0, 0.0, 0.0)
end

-- Moves an object, and runs `node` when it has arrived.
function B.move(name, by, turn, seconds, smooth, node)
    seconds = B.clamp(seconds, 0, 3600)
    local token = {}
    moves[name] = token
    match:move(name, { by = by, turn = turn, seconds = seconds, smooth = smooth })
    if not node then return end
    after(seconds, function()
        if moves[name] == token then B.run(node) end
    end)
end

function B.stop(name)
    moves[name] = nil
    match:stop(name)
end

-- Plays a Level Sequence, and runs `node` when it is over.
function B.play(name, seconds, loop, node)
    local token, key = {}, "sequence " .. name -- names of objects have no space
    moves[key] = token
    match:play(name, { loop = loop })
    if loop or not node then return end
    after(seconds, function()
        if moves[key] == token then B.run(node) end
    end)
end

function B.stop_playing(name)
    moves["sequence " .. name] = nil
    match:stop_playing(name)
end

-- The sound comes last: a path of the game has "/" in it.
function B.sound_at(sound, marker, distance)
    match:fire("blueprint.sound", ("%s/%d/%s"):format(marker, math.floor(B.clamp(distance, 1, 1e6)), sound))
end

-- How loud something at a marker is for this player, from 0 to 1.
local function loudness(now, name, distance)
    local marker = now:marker(name)
    if not marker then return 0 end
    for _, player in ipairs(BDSM.players()) do
        local camera = player.own and player.controller.PlayerCameraManager
        if camera and camera:IsValid() then return math.max(0, 1 - B.distance(camera:GetCameraLocation(), marker.place) / distance) end
    end
    return 0
end

-- Whether it is one of the game's sounds.
local function is_own(sound) return sound:find("^/Game/") ~= nil end

-- All players have the files and the game's own sounds, and prepare them when the first match on the map starts.
function B.sounds(map, names)
    local own, ready = map.on_start, nil
    map.on_start = function(now)
        if not ready then
            ready = {}
            for _, name in ipairs(names) do
                local ok, sound = pcall(function() return BDSM.sound(is_own(name) and name or BDSM.file(map.mod, "map/sounds/" .. name)) end)
                if ok then ready[name] = sound else B.log("ERROR: " .. name .. ": " .. tostring(sound)) end
            end
        end
        if own then own(now) end
    end
    map:on_event("blueprint.sound", function(event)
        local marker, distance, name = event.value:match("^([^/]+)/(%d+)/(.+)$")
        name = name or event.value
        local sound = ready and ready[name]
        if not sound then return end
        if is_own(name) then
            local place = marker and event.match:marker(marker)
            if marker and not place then return end
            return sound:play(place and { at = place.place, distance = tonumber(distance) })
        end
        local volume = marker and loudness(event.match, marker, tonumber(distance)) or 1
        if volume == 0 then return end
        sound:set_volume(volume)
        sound:play()
    end)
    map:on_event("blueprint.quiet", function(event)
        if ready and ready[event.value] then ready[event.value]:stop() end
    end)
end

-- Numbers ---------------------------------------------------------------------

function B.int(value) return ((value + 0x80000000) & 0xFFFFFFFF) - 0x80000000 end

function B.byte(value) return value & 0xFF end

function B.idiv(a, b)
    if b == 0 then return 0 end
    local result = a // b
    if result < 0 and result * b ~= a then result = result + 1 end
    return result
end

function B.imod(a, b) return b == 0 and 0 or math.fmod(a, b) end
function B.fdiv(a, b) return b == 0 and 0.0 or a / b end
function B.fmod(a, b) return b == 0 and 0.0 or math.fmod(a, b) end

function B.floor(value) return math.tointeger(math.floor(value)) or 0 end
function B.ceil(value) return math.tointeger(math.ceil(value)) or 0 end
function B.trunc(value) return value < 0 and B.ceil(value) or B.floor(value) end
function B.round(value) return B.floor(value + 0.5) end
function B.sign(value) return value > 0 and 1 or value < 0 and -1 or 0 end
function B.clamp(value, low, high) return value < low and low or value < high and value or high end

function B.pow(base, power)
    local result = base ^ power
    return result == result and result or 0.0
end

function B.wrap(value, low, high)
    local size = high - low
    if size == 0 then return high end
    local rest = math.fmod(value < low and low - value or value - high, size)
    if value < low then return rest == 0 and low or high - rest end
    if value > high then return rest == 0 and high or low + rest end
    return value
end

function B.in_range(value, low, high, with_low, with_high)
    return (with_low and value >= low or value > low) and (with_high and value <= high or value < high)
end

function B.map_range(value, a, b, c, d, clamped)
    local part = B.fdiv(value - a, b - a)
    if a == b then part = value >= b and 1.0 or 0.0 end
    if clamped then part = B.clamp(part, 0.0, 1.0) end
    return c + part * (d - c)
end

function B.normal_range(value, low, high)
    if low == high then return value < low and 0.0 or 1.0 end
    if low > high then low, high = high, low end
    return (value - low) / (high - low)
end

function B.snap(value, grid) return grid == 0 and value or math.floor((value + grid / 2) / grid) * grid + 0.0 end

-- What fits how often, and what is left.
function B.divide(value, by)
    if by == 0 then return { ReturnValue = 0, Remainder = 0.0 } end
    local result = B.trunc(value / by)
    return { ReturnValue = result, Remainder = value - by * result }
end

function B.random(low, high) return high <= low and low or math.random(low, high) end
function B.random_float(low, high) return low + (high - low) * math.random() end

-- The highest or lowest number in a list, and its place.
function B.best(list, better, place, value, none)
    local result = { [place] = -1, [value] = none }
    for index, one in ipairs(list) do
        if index == 1 or better(one, result[value]) then result[place], result[value] = index - 1, one end
    end
    return result
end

function B.more(a, b) return a > b end
function B.less(a, b) return a < b end

function B.pick(first, a, b)
    if first then return a end
    return b
end

-- Vectors ---------------------------------------------------------------------

function B.vector(x, y, z) return { X = x, Y = y, Z = z } end

-- `run` for each axis. A number counts for all three.
local function axes(run, a, b)
    if type(a) == "number" then a = B.vector(a, a, a) end
    if type(b) == "number" then b = B.vector(b, b, b) end
    return B.vector(run(a.X, b.X) + 0.0, run(a.Y, b.Y) + 0.0, run(a.Z, b.Z) + 0.0)
end

function B.vadd(a, b) return axes(function(x, y) return x + y end, a, b) end
function B.vsub(a, b) return axes(function(x, y) return x - y end, a, b) end
function B.vmul(a, b) return axes(function(x, y) return x * y end, a, b) end
function B.vdiv(a, b)
    if b == 0 or type(b) == "table" and (b.X == 0 or b.Y == 0 or b.Z == 0) then return B.vector(0.0, 0.0, 0.0) end
    return axes(B.fdiv, a, b)
end

function B.dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
function B.cross(a, b) return B.vector(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X) end
function B.length(a) return math.sqrt(B.dot(a, a)) end
function B.flat(a) return B.vector(a.X, a.Y, 0.0) end
function B.distance(a, b) return B.length(B.vsub(a, b)) end

function B.normal(a, tolerance)
    local square = B.dot(a, a)
    if square <= tolerance then return B.vector(0.0, 0.0, 0.0) end
    return B.vmul(a, 1 / math.sqrt(square))
end

function B.vlerp(a, b, part) return B.vadd(a, B.vmul(B.vsub(b, a), part)) end

function B.vnear(a, b, tolerance)
    return math.abs(a.X - b.X) <= tolerance and math.abs(a.Y - b.Y) <= tolerance and math.abs(a.Z - b.Z) <= tolerance
end

-- Rotators --------------------------------------------------------------------

function B.rotator(pitch, yaw, roll) return { Pitch = pitch, Yaw = yaw, Roll = roll } end
function B.rmul(a, by) return B.rotator(a.Pitch * by, a.Yaw * by, a.Roll * by) end

-- From -180 to 180, without -180 itself.
local function angle(value)
    value = math.fmod(value, 360)
    if value < 0 then value = value + 360 end
    return value > 180 and value - 360 or value
end

function B.rdelta(a, b) return B.rotator(angle(a.Pitch - b.Pitch), angle(a.Yaw - b.Yaw), angle(a.Roll - b.Roll)) end

function B.rnear(a, b, tolerance)
    local delta = B.rdelta(a, b)
    return math.abs(delta.Pitch) <= tolerance and math.abs(delta.Yaw) <= tolerance and math.abs(delta.Roll) <= tolerance
end

-- Where a vector points once it is turned.
function B.turned(a, by)
    local pitch, yaw, roll = math.rad(by.Pitch), math.rad(by.Yaw), math.rad(by.Roll)
    local sp, cp, sy, cy, sr, cr = math.sin(pitch), math.cos(pitch), math.sin(yaw), math.cos(yaw), math.sin(roll), math.cos(roll)
    return B.vector(
        a.X * cp * cy + a.Y * (sr * sp * cy - cr * sy) - a.Z * (cr * sp * cy + sr * sy),
        a.X * cp * sy + a.Y * (sr * sp * sy + cr * cy) + a.Z * (cy * sr - cr * sp * sy),
        a.X * sp - a.Y * sr * cp + a.Z * cr * cp)
end

function B.forward(a) return B.turned(B.vector(1.0, 0.0, 0.0), a) end

function B.towards(a)
    return B.rotator(math.deg(math.atan(a.Z, math.sqrt(a.X * a.X + a.Y * a.Y))), math.deg(math.atan(a.Y, a.X)), 0.0)
end

-- Texts -----------------------------------------------------------------------

function B.float_text(value)
    return (("%f"):format(value):gsub("0+$", ""):gsub("%.$", ".0"))
end

function B.vector_text(a) return ("X=%.3f Y=%.3f Z=%.3f"):format(a.X, a.Y, a.Z) end

function B.rotator_text(a) return ("P=%.6f Y=%.6f R=%.6f"):format(a.Pitch, a.Yaw, a.Roll) end

-- A number as English texts have it: 1,234.5
function B.number(value, sign, group, least, places)
    local text
    if math.type(value) == "integer" then
        text = ("%d"):format(value)
    else
        text = ("%." .. places .. "f"):format(value)
        if places > 0 then text = text:gsub("0+$", ""):gsub("%.$", "") end
    end
    local minus, whole, rest = text:match("^(%-?)(%d+)(.*)$")
    if not whole then return text end
    if whole == "0" then whole = "" end
    local digits, backwards, left = #whole, {}, 3
    -- The zeros in front have one more digit in each group, as in Unreal.
    for index = 1, math.max(digits, math.min(least, 20)) do
        if group and left == 0 then
            backwards[#backwards + 1] = ","
            left = index > digits and 4 or 3
        end
        left = left - 1
        backwards[#backwards + 1] = index > digits and "0" or whole:sub(-index, -index)
    end
    whole = table.concat(backwards):reverse()
    if minus == "" and sign then minus = "+" end
    return minus .. whole .. rest
end

local function display(value)
    if type(value) == "number" then return B.number(value, false, true, 1, 3) end
    if type(value) == "table" and value.Yaw then
        return ("P=%s Y=%s R=%s"):format(display(value.Pitch), display(value.Yaw), display(value.Roll))
    end
    if type(value) == "table" then
        return ("X=%s Y=%s Z=%s"):format(display(value.X), display(value.Y), display(value.Z))
    end
    return tostring(value)
end

-- Puts values into a text at {Name}. A ` in front makes a { plain.
function B.format(pattern, values)
    local plain = pattern:gsub("`([`{}])", function(letter) return ("\1%d\2"):format(letter:byte()) end)
    plain = plain:gsub("{([^{}]*)}", function(name)
        local value = values[name]
        if value == nil then return nil end
        return display(value)
    end)
    return (plain:gsub("\1(%d+)\2", function(letter) return string.char(tonumber(letter)) end))
end

function B.name(text) return text == "" and "None" or text end
function B.to_int(text) return B.int(math.tointeger(tonumber(text:match("^%s*([+-]?%d+)"))) or 0) end

function B.to_float(text)
    local number = text:match("^%s*([+-]?%d+%.?%d*[eE][+-]?%d+)") or text:match("^%s*([+-]?%d+%.?%d*)")
        or text:match("^%s*([+-]?%.%d+)")
    return (tonumber(number) or 0) + 0.0
end

function B.same_text(a, b) return a:lower() == b:lower() end
function B.len(text) return utf8.len(text) or #text end

function B.letters(text)
    local list = {}
    for index = 0, B.len(text) - 1 do list[index + 1] = B.mid(text, index, 1) end
    return list
end

-- `count` letters from `start`, which is 0 for the first one.
function B.mid(text, start, count)
    local all = B.len(text)
    if start < 0 then start, count = 0, count + start end
    count = math.min(count, all - start)
    if count <= 0 then return "" end
    if all == #text then return text:sub(start + 1, start + count) end
    return text:sub(utf8.offset(text, start + 1), utf8.offset(text, start + count + 1) - 1)
end

function B.left(text, count) return B.mid(text, 0, count) end
function B.right(text, count) return B.mid(text, math.max(0, B.len(text) - count), count) end
function B.left_chop(text, count) return B.left(text, B.len(text) - math.max(0, count)) end
function B.right_chop(text, count) return B.right(text, B.len(text) - math.max(0, count)) end

-- Nothing if the start is outside of the text.
function B.substring(text, start, count) return start >= 0 and start < B.len(text) and B.mid(text, start, count) or "" end

-- Where a text is in another, or -1.
function B.find(text, part, with_case, from_end, start)
    if not with_case then text, part = text:lower(), part:lower() end
    local all, found = B.len(text), -1
    -- Unreal finds an empty text everywhere.
    if part == "" then
        if from_end then return (start < 0 or start > all) and all - 1 or start - 1 end
        return math.max(0, math.min(start, all - 1))
    end
    local first = 1
    if not from_end and start > 0 and all > 0 then first = utf8.offset(text, math.min(start, all - 1) + 1) end
    while true do
        local at = text:find(part, first, true)
        if not at then return found end
        local place = utf8.len(text, 1, at) - 1
        if not from_end then return place end
        if start >= 0 and place + B.len(part) > start then return found end
        found, first = place, at + 1
    end
end

function B.starts(text, part, with_case)
    if not with_case then text, part = text:lower(), part:lower() end
    return part ~= "" and text:sub(1, #part) == part
end

function B.ends(text, part, with_case)
    if not with_case then text, part = text:lower(), part:lower() end
    return part ~= "" and #part <= #text and text:sub(-#part) == part
end

function B.replace(text, from, to, with_case)
    if from == "" then return text end
    local search, done, first = with_case and text or text:lower(), {}, 1
    if not with_case then from = from:lower() end
    while true do
        local at = search:find(from, first, true)
        if not at then return table.concat(done) .. text:sub(first) end
        done[#done + 1], first = text:sub(first, at - 1) .. to, at + #from
    end
end

function B.split(text, by, with_case, from_end)
    local at = B.find(text, by, with_case, from_end, -1)
    if at < 0 then return { ReturnValue = false, LeftS = "", RightS = "" } end
    return { ReturnValue = true, LeftS = B.left(text, at), RightS = B.right_chop(text, at + B.len(by)) }
end

function B.parts(text, by, cull)
    local list, first = {}, 1
    if by == "" then return list end
    local small = text:lower()
    by = by:lower()
    while true do
        local at = small:find(by, first, true)
        if not at then break end
        if at > first or not cull then list[#list + 1] = text:sub(first, at - 1) end
        first = at + #by
    end
    if first <= #text or not cull then list[#list + 1] = text:sub(first) end
    return list
end

function B.is_numeric(text) return text:find("^[+-]?%d+%.?%d*$") ~= nil or text:find("^[+-]?%.%d+$") ~= nil end

-- Lists: tables that count from 1, while Unreal counts from 0. ------------------

function B.copy(list) return table.move(list, 1, #list, 1, {}) end

function B.same(a, b)
    if type(a) == "table" and type(b) == "table" then
        return a == b or a.X ~= nil and a.X == b.X and a.Y == b.Y and a.Z == b.Z
            or a.Yaw ~= nil and a.Pitch == b.Pitch and a.Yaw == b.Yaw and a.Roll == b.Roll
    end
    if type(a) == "string" and type(b) == "string" then return B.same_text(a, b) end
    return a == b
end

function B.at(list, index, default) return B.known(list[index + 1], default) end

function B.add(list, item)
    list[#list + 1] = item
    return #list - 1
end

function B.find_item(list, item)
    for index, one in ipairs(list) do
        if B.same(one, item) then return index - 1 end
    end
    return -1
end

function B.add_unique(list, item)
    return B.find_item(list, item) >= 0 and -1 or B.add(list, item)
end

function B.append(list, other)
    for _, item in ipairs(B.copy(other)) do list[#list + 1] = item end
end

function B.insert(list, item, index)
    if index >= 0 and index <= #list then table.insert(list, index + 1, item) end
end

function B.remove(list, index)
    if index >= 0 and index < #list then table.remove(list, index + 1) end
end

function B.remove_item(list, item)
    local found = false
    for index = #list, 1, -1 do
        if B.same(list[index], item) then
            table.remove(list, index)
            found = true
        end
    end
    return found
end

function B.resize(list, size, default)
    if size < 0 then return end
    for index = #list, size + 1, -1 do list[index] = nil end
    for index = #list + 1, size do list[index] = default end
end

function B.set_item(list, index, item, fit, default)
    if index < 0 then return end
    if fit and index >= #list then B.resize(list, index + 1, default) end
    if index < #list then list[index + 1] = item end
end

function B.swap(list, a, b)
    if a < 0 or b < 0 or a >= #list or b >= #list then return end
    list[a + 1], list[b + 1] = list[b + 1], list[a + 1]
end

function B.reverse(list)
    for index = 1, #list // 2 do list[index], list[#list + 1 - index] = list[#list + 1 - index], list[index] end
end

function B.reversed(list)
    B.reverse(list)
    return list
end

function B.shuffle(list)
    for index = #list, 2, -1 do
        local other = math.random(index)
        list[index], list[other] = list[other], list[index]
    end
end

function B.random_item(list, default)
    if #list == 0 then return { OutItem = default, OutIndex = -1 } end
    local index = math.random(#list)
    return { OutItem = list[index], OutIndex = index - 1 }
end

function B.sort(list, down)
    table.sort(list, function(a, b)
        if type(a) == "string" then a, b = a:lower(), b:lower() end
        if down then return a > b end
        return a < b
    end)
end

function B.same_list(a, b)
    if #a ~= #b then return false end
    for index = 1, #a do
        if not B.same(a[index], b[index]) then return false end
    end
    return true
end

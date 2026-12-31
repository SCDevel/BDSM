-- Compares the scripts of the test Blueprints with what Unreal did: unreal/check.sh makes both.
-- Run from the repository: lua tests/blueprint.lua unreal/Saved/Blueprints
local folder = arg[1]
package.preload.BDSM = function() return { players = function() return {} end } end

local function show(value)
    if type(value) ~= "table" then return type(value) == "string" and ("%q"):format(value) or tostring(value) end
    if value.Yaw then return ("(pitch %s, yaw %s, roll %s)"):format(value.Pitch, value.Yaw, value.Roll) end
    if value.X then return ("(%s, %s, %s)"):format(value.X, value.Y, value.Z) end
    local parts = {}
    for index, one in ipairs(value) do parts[index] = show(one) end
    return "{ " .. table.concat(parts, ", ") .. " }"
end

-- Unreal keeps some numbers in 32 bits, so the last digits can differ. Where it has "not a number", a script has 0.
local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) == "number" then
        if a ~= a then return b == 0 end
        return a == b and math.type(a) == math.type(b) or math.type(a) == "float" and math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a))
    end
    if type(a) ~= "table" then return a == b end
    if #a ~= #b then return false end
    for key, one in pairs(a) do
        if b[key] == nil or not same(one, b[key]) then return false end
    end
    return true
end

local wrong, count = 0, 0
for _, name in ipairs(arg[2] and (arg[2] == "Nodes" and {} or { arg[2] }) or { "Functions", "Flow" }) do
    local log = print
    print = function(text) error("the script says: " .. text, 0) end
    local B = { vector = function(x, y, z) return { X = x, Y = y, Z = z } end,
        rotator = function(pitch, yaw, roll) return { Pitch = pitch, Yaw = yaw, Roll = roll } end }
    local wanted = assert(io.open(folder .. "/" .. name .. ".wanted.lua")):read("a"):gsub("^local B = nil", "local B = ...")
    wanted = assert(load(wanted))(B)
    local map = { on_event = function() end }
    local script = assert(loadfile(folder .. "/" .. name .. ".lua"))()
    script(map)
    map.on_start({ role = "host", every = function() end })
    print = log
    -- The variables are only known inside of the script.
    local values
    for _, inside in ipairs({ script }) do
        for index = 1, 60 do
            local key, value = debug.getupvalue(inside, index)
            if key == "B" then
                for deep = 1, 60 do
                    local inner, found = debug.getupvalue(value.start, deep)
                    if inner == "V" then values = found end
                end
            end
        end
    end
    for key, one in pairs(wanted) do
        count = count + 1
        if not same(one, values[key]) then
            wrong = wrong + 1
            print(("%s: %s\n  Unreal: %s\n  Lua:    %s"):format(name, key, show(one), show(values[key])))
        end
    end
end
-- What Unreal can't show here: time, a second match, a guest, and an endless loop.
if not arg[2] then
    local runtime = assert(io.open("mod/plugins/BDSMDevKit/Resources/Blueprint.lua")):read("a")
    local said, clock, timers = {}, 0, {}
    local log = print
    print = function(text) said[#said + 1] = clock .. " " .. text:gsub("%s+$", "") end
    local begin, endless = assert(load(runtime .. [[
        function B.variables() return { Runs = 0 } end
        N[1] = function()
            V.Runs = V.Runs + 1
            B.log("begin " .. V.Runs)
            B.delay(2, 1.5, N[3])
            B.delay(2, 0.5, N[3])
            B.delay(4, 1, N[5], true)
            B.delay(4, 2, N[5], true)
        end
        N[3] = function() B.log("once") end
        N[5] = function() B.log("again") end
        N[6] = function() B.step() return N[6]() end
        return function(now) B.start(now, N[1]) end, function(now) B.start(now, N[6]) end]]))()
    local function new(role)
        timers = {} -- they end with the match
        return { role = role, every = function(_, ms, run) timers[#timers + 1] = { at = clock + ms, run = run } end }
    end
    local function pass(ms)
        for _ = 1, ms // 100 do
            clock = clock + 100
            for _, timer in ipairs(timers) do
                if not timer.done and timer.at <= clock then timer.done = timer.run() end
            end
        end
    end
    local first = new("host")
    begin(first)
    begin(first)
    pass(3000)
    begin(new("host"))
    pass(1000)
    begin(new("host"))
    pass(3000)
    begin(new("guest"))
    endless(new("host"))
    print = log
    local wanted = {
        "0 begin 1", "0 begin 2", "1500 once", "2000 again", "3000 begin 1", "4000 begin 1", "5500 once", "6000 again",
        "7000 ERROR: the Level Blueprint has an endless loop",
    }
    for index = 1, math.max(#wanted, #said) do
        count = count + 1
        local line = (said[index] or "nothing"):gsub("%[Blueprint%] ", "")
        if line ~= wanted[index] then
            wrong = wrong + 1
            print(("time %d\n  Wanted: %s\n  Lua:    %s"):format(index, wanted[index], line))
        end
    end
end
-- A match with the Blueprint that has each node of BDSM.
if not arg[2] or arg[2] == "Nodes" then
    local done = {}
    local function note(...) done[#done + 1] = table.concat({ ... }, " ") end
    local function yes() return true end
    local function person(name)
        local controller = { IsValid = yes, GetFullName = function() return "PC_" .. name end }
        controller.Pawn = { IsValid = yes, IsA = yes, K2_GetActorLocation = function() return { X = 5, Y = 6, Z = 7 } end }
        controller.PlayerCameraManager = { IsValid = yes, GetCameraLocation = function() return { X = 1, Y = 2, Z = 253 } end }
        return function() return { name = name, controller = controller, own = name == "Ann" } end
    end
    local ann, bob = person("Ann"), person("Bob")
    local here = { ann, bob }
    local on_players
    local game = {
        players = function() local list = {} for index, one in ipairs(here) do list[index] = one() end return list end,
        on_players = function(run) local before = on_players on_players = function(...) if before then before(...) end run(...) end end,
        message = function(text, controller) note("message", controller:GetFullName(), text) end,
        file = function(mod, name) return mod .. "/" .. name end,
        sound = function(path)
            return { stop = function() note("quiet", path) end, play = function(_, options)
                note("sound", path, options and ("%.0f %s"):format(options.at.Z, options.distance))
            end, set_volume = function(_, volume) if volume ~= 1 then note("volume", volume) end end }
        end,
    }
    package.loaded.BDSM = game
    local log = print
    print = function(text) note((text:gsub("%s+$", ""):gsub("^%[Blueprint%] ", "print "))) end
    local events, open = {}, {}
    local map = { mod = "my-map", on_event = function(_, name, run) events[name] = run end }
    local clock, timers = 0, {}
    local real = os.clock
    os.clock = function() return clock / 1000 end
    local match = { role = "host", is_running = function() return true end }
    function match:every(ms, run) timers[#timers + 1] = { at = clock + ms, run = run } end
    local function pass(ms)
        for _ = 1, ms // 100 do
            clock = clock + 100
            for _, timer in ipairs(timers) do
                if not timer.done and timer.at <= clock then timer.done = timer.run() end
            end
        end
    end
    function match:move(name, to)
        local by, turn = to.by or { X = "-" }, to.turn or { Yaw = "-" }
        note("move", name, by.X, by.Z or "-", turn.Yaw, to.seconds, tostring(to.smooth))
    end
    function match:animate(name, path, options) note("animate", name, path, tostring(options.loop)) end
    function match:play(name, options) note("play", name, tostring(options.loop)) end
    function match:stop_playing(name) note("stop playing", name) end
    function match:stop(name) note("stop", name) end
    function match:is_moving(name) return name == "Platform" end
    function match:fire(name, value) note("fire", name, value) if events[name] then events[name]({ match = self, name = name, value = value }) end end
    function match:open_gate(name) open[name] = true note("open", name) end
    function match:close_gate(name) open[name] = nil note("close", name) end
    function match:is_gate_open(name) return open[name] == true end
    function match:hide(name) open[name] = true note("hide", name) end
    function match:show(name) open[name] = nil note("show", name) end
    function match:lock_button(name) note("lock", name) end
    function match:unlock_button(name) note("unlock", name) end
    function match:set_button_text(name, text) note("text", name, text) end
    function match:set_text(name, text) note("sign", name, text) end
    function match:wave() return 3 end
    function match:zone(name, on) note("zone", name, tostring(on)) end
    function match:teleport(player, marker) note("teleport", player.name, marker) end
    function match:marker(name) return { name = name, place = { X = 1, Y = 2, Z = 3 }, yaw = 0 } end
    assert(loadfile(folder .. "/Nodes.lua"))()(map)
    map.on_start(match)
    events.crossed({ match = match, player = bob() })
    events.open_east({ match = match, player = ann() })
    local cat = person("Cat")
    here[3] = cat
    on_players("joined", "Cat", { player = cat() })
    table.remove(here, 2)
    on_players("left", "Bob", {})
    events.move({ match = match, player = ann() })
    pass(1000)
    events.move({ match = match, player = ann() }) -- the first one doesn't arrive any more
    pass(1900)
    note("still moving")
    pass(5000)
    events["crossed.left"]({ match = match, player = ann() })
    events.watch({ match = match, player = ann() })
    pass(5000)
    events.lever({ match = match, player = ann() })
    pass(3900)
    note("still playing")
    pass(1000)
    events.call({ match = match, player = ann() })
    events["bdsm.wave"]({ match = match, value = "2" })
    os.clock = real
    local guest = { role = "guest", is_running = function() return true end }
    map.on_start(guest)
    events.crossed({ match = guest })
    events["blueprint.sound"]({ match = guest, value = "bell.wav" })
    print = log
    local wanted = {
        "zone yard false", "hide Panel", "fire blueprint.sound bell.wav", "sound my-map/map/sounds/bell.wav",
        "message PC_Bob Bob", "teleport Bob platform", "print X=1.000 Y=2.000 Z=3.000",
        "print Bob", "open east", "show Panel", "zone yard true", "fire extra yes", "message PC_Ann Welcome.", "message PC_Bob Welcome.", "close east",
        "print Cat", "print 3", "print true", "print Bob", "print false",
        "move Platform 0.0 300.0 90.0 2.0 true", "move Platform 0.0 300.0 90.0 2.0 true", "still moving", "print arrived",
        "move east 0.0 0.0 -45.0 1.0 false", "stop east", "print true", "move Platform - - - 1.0 true",
        "print X=5.000 Y=6.000 Z=7.000", "print true", "hide Sun", "print false", "show Sun", "fire blueprint.sound platform/1000/bell.wav", "volume 0.75",
        "sound my-map/map/sounds/bell.wav",
        "fire blueprint.sound platform/3000//Game/S/Horn", "sound /Game/S/Horn 3 3000", "fire blueprint.sound /Game/S/Horn", "sound /Game/S/Horn",
        "fire blueprint.quiet /Game/S/Horn", "quiet /Game/S/Horn",
        "print tick", "print later", "print tick", "print tick", "print true", "print true", "print tick", "print false",
        "play Bridge false", "still playing", "print over", "stop playing Bridge",
        "animate Guard /Game/C/A_Idle false",
        "print 2", "lock cabin", "text cabin GO UP", "sign sign NEW WAVE", "unlock cabin", "print 3",
        "sound my-map/map/sounds/bell.wav",
    }
    for index = 1, math.max(#wanted, #done) do
        count = count + 1
        if done[index] ~= wanted[index] then
            wrong = wrong + 1
            print(("node %d\n  Wanted: %s\n  Lua:    %s"):format(index, wanted[index], done[index]))
        end
    end
end
print(("%d values compared, %d differ"):format(count, wrong))
os.exit(wrong == 0)

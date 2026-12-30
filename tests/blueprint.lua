-- Compares the scripts of the test Blueprints with what Unreal did: unreal/check.sh makes both.
-- Run from the repository: lua tests/blueprint.lua unreal/Saved/Blueprints
local folder = arg[1]
package.preload.BDSM = function() return { players = function() return {} end } end

local function show(value)
    if type(value) ~= "table" then return type(value) == "string" and ("%q"):format(value) or tostring(value) end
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
for _, name in ipairs(arg[2] and { arg[2] } or { "Functions", "Flow" }) do
    local log = print
    print = function(text) error("the script says: " .. text, 0) end
    local B = { vector = function(x, y, z) return { X = x, Y = y, Z = z } end }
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
print(("%d values compared, %d differ"):format(count, wrong))
os.exit(wrong == 0)

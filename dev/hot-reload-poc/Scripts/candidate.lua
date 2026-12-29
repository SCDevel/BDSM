-- Reads a payload and checks it completely before anything uses it.
--
-- The payload only sees the few functions below. That catches mistakes, such as
-- registering something from code that gets replaced. It is not a security sandbox: a
-- payload can still use up all memory, or never return and freeze the game.

local candidate = {}

local LARGEST = 64 * 1024 -- bytes
local LONGEST = 200 -- bytes in a text that a callback returns

local CALLBACKS = { "ping", "key" }
local FIELDS = { version = "string", ping = "function", key = "function" }

local FUNCTIONS = { "assert", "error", "ipairs", "next", "pairs", "select", "tonumber", "tostring", "type" }
local LIBRARIES = { "math", "string", "table", "utf8" }
-- These change or depend on something outside of the payload.
local LEFT_OUT = { math = { random = true, randomseed = true }, string = { dump = true } }

-- Every payload gets its own copies, so it can't change the libraries of the shell.
local function environment()
    local known = {}
    for _, name in ipairs(FUNCTIONS) do known[name] = _G[name] end
    for _, name in ipairs(LIBRARIES) do
        known[name] = {}
        for key, value in pairs(_G[name]) do
            if not (LEFT_OUT[name] and LEFT_OUT[name][key]) then known[name][key] = value end
        end
    end
    return setmetatable({}, {
        __index = known,
        __newindex = function(_, name) error("the global '" .. tostring(name) .. "' can't be set", 2) end,
    })
end

-- Calls a callback. Returns its text, or nil and the problem.
function candidate.call(run, count)
    local ok, text = pcall(run, count)
    if not ok then return nil, tostring(text) end
    if type(text) ~= "string" or text == "" or #text > LONGEST then
        return nil, ("it must return a text of 1 to %d bytes"):format(LONGEST)
    end
    return text
end

local function check(returned)
    if type(returned) ~= "table" then return nil, "payload.lua must return a table" end
    for name in pairs(returned) do
        if not FIELDS[name] then return nil, "unknown field '" .. tostring(name) .. "'" end
    end
    -- A copy, so that the payload can't change it later.
    local checked = {}
    for name, kind in pairs(FIELDS) do
        if type(returned[name]) ~= kind then return nil, ("'%s' must be a %s"):format(name, kind) end
        checked[name] = returned[name]
    end
    if #checked.version > 32 or not checked.version:find("^[%w.+-]+$") then
        return nil, "'version' may only have up to 32 letters, digits, '.', '-' and '+'"
    end
    for _, name in ipairs(CALLBACKS) do
        local text, problem = candidate.call(checked[name], 1)
        if not text then return nil, ("'%s' failed: %s"):format(name, problem) end
    end
    return checked
end

-- Names the path and what the system said. Lua usually puts the path before that itself.
local function open_problem(path, problem, code)
    local reason, start = tostring(problem), path .. ": "
    if reason:sub(1, #start) == start then reason = reason:sub(#start + 1) end
    return ("can't open %s: %s%s"):format(path, reason, code and (" (error %s)"):format(code) or "")
end

-- Returns the checked payload, or nil and the problem.
function candidate.read(path)
    local file, reason, code = io.open(path, "rb")
    if not file then return nil, open_problem(path, reason, code) end
    local source = file:read(LARGEST + 1)
    file:close()
    if not source then return nil, "payload.lua is empty or can't be read" end
    if #source > LARGEST then return nil, "payload.lua is larger than 64 KB" end
    -- Only text: Lua doesn't check bytecode, and a broken one can crash the game.
    local chunk, problem = load(source, "=payload.lua", "t", environment())
    if not chunk then return nil, problem end
    local ok, returned = pcall(chunk)
    if not ok then return nil, tostring(returned) end
    return check(returned)
end

return candidate

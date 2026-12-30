-- Sends requests to BDSM.exe, which keeps running next to the game and saves
-- the settings. Not for mods: this can change in any version.

local core = require("BDSM.core")

local launcher = {}

local INTERVAL = 100 -- milliseconds
local ATTEMPTS = 50

local function quote(text)
    return '"' .. text:gsub('[%c"\\\127]', function(char) return ("\\u%04X"):format(char:byte()) end) .. '"'
end

local LIST = {}

-- An empty table is written as one with keys, unless it went through this.
function launcher.list(items) return setmetatable(items, LIST) end

local function encode_value(value)
    if type(value) == "string" then return quote(value) end
    if type(value) ~= "table" then return tostring(value) end
    local parts = {}
    if #value > 0 or getmetatable(value) == LIST then
        for index, part in ipairs(value) do parts[index] = encode_value(part) end
        return "[" .. table.concat(parts, ", ") .. "]"
    end
    for key, part in pairs(value) do parts[#parts + 1] = quote(key) .. " = " .. encode_value(part) end
    table.sort(parts)
    return "{ " .. table.concat(parts, ", ") .. " }"
end

-- Writes a table as TOML, with sorted keys.
function launcher.encode(request)
    local lines = {}
    for key, value in pairs(request) do lines[#lines + 1] = key .. " = " .. encode_value(value) end
    table.sort(lines)
    return table.concat(lines, "\n") .. "\n"
end

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("a")
    file:close()
    os.remove(path)
    return text
end

-- Sends a request. `done(ok, message)` is called on the game thread. `limit` is
-- how often to look for the reply before giving up.
function launcher.send(request, done, limit)
    local path = os.getenv("BDSM_RUN_DIR") .. "\\requests\\" .. core.next_number()
    local file, problem = io.open(path .. ".part", "wb")
    if not file then return done(false, problem) end
    file:write(launcher.encode(request))
    file:close()
    -- Renamed when complete, so BDSM never reads half a request.
    local renamed, reason = os.rename(path .. ".part", path .. ".request")
    if not renamed then return done(false, reason) end

    local attempts = 0
    local function check()
        local reply = read(path .. ".reply")
        attempts = attempts + 1
        if reply then
            local result, message = reply:match("^(%a+)\n(.*)$")
            done(result == "ok", message or reply)
        elseif attempts == (limit or ATTEMPTS) then
            done(false, "BDSM.exe did not respond. Check that it is still running.")
        else
            ExecuteInGameThreadWithDelay(INTERVAL, check)
        end
    end
    ExecuteInGameThreadWithDelay(INTERVAL, check)
end

return launcher

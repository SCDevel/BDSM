-- Sends requests to BDSM.exe, which keeps running next to the game and saves
-- the settings.

local launcher = {}

local INTERVAL = 100 -- milliseconds
local ATTEMPTS = 50

local count = 0

local function quote(text)
    return '"' .. text:gsub('[%c"\\\127]', function(char) return ("\\u%04X"):format(char:byte()) end) .. '"'
end

-- Writes a flat table as TOML, with sorted keys.
function launcher.encode(request)
    local lines = {}
    for key, value in pairs(request) do
        lines[#lines + 1] = key .. " = " .. (type(value) == "string" and quote(value) or tostring(value))
    end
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
    count = count + 1
    local path = os.getenv("BDSM_RUN_DIR") .. "\\requests\\" .. count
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
            done(false, "BDSM.exe did not answer; is it still running?")
        else
            ExecuteInGameThreadWithDelay(INTERVAL, check)
        end
    end
    ExecuteInGameThreadWithDelay(INTERVAL, check)
end

return launcher

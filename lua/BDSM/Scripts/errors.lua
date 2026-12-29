-- Finds errors of mods in UE4SS's log, so that the menu can show them. Lua names the
-- file and line in each error, and the file tells whose it is.

local installed = require("BDSM.installed")

local errors = {}

local AT_ONCE = 256 * 1024 -- bytes
local LONGEST = 300

local path
local position, rest = 0, ""

local function read()
    local file = io.open(path, "rb")
    if not file then return "" end
    -- Smaller if the log was started anew.
    if file:seek("end") < position then position, rest = 0, "" end
    file:seek("set", position)
    local text = file:read(AT_ONCE) or ""
    file:close()
    position = position + #text
    return text
end

-- Returns the ID of the mod and the error, if the line has one.
function errors.parse(line)
    local id, place, text = line:match("[Mm]ods[\\/]([%w_-]+)[\\/]([^:\t]-%.lua:%d+): (.+)$")
    -- What led to the error, not the error.
    if not id or text:find("^in ") then return nil end
    text = text:gsub("%c", " ")
    return id, place:gsub("^Scripts[\\/]", "") .. ": " .. (#text > LONGEST and text:sub(1, LONGEST) .. "..." or text)
end

-- Call regularly. Remembers the last error of each mod, and how many there were.
function errors.step(session)
    rest = rest .. read()
    local from = 1
    while true do
        local stop = rest:find("\n", from, true)
        if not stop then break end
        local id, text = errors.parse((rest:sub(from, stop - 1):gsub("\r$", "")))
        local mod = id and installed.find(session, id)
        if mod then mod.problem = { text = text, count = (mod.problem and mod.problem.count or 0) + 1 } end
        from = stop + 1
    end
    rest = rest:sub(from)
end

function errors.start(log) path, position, rest = log, 0, "" end

return errors

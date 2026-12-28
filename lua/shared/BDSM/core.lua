-- What the parts of the API share. Not for mods: this can change in any version.
--
-- Mods, BDSM and its menu run apart from each other. They exchange texts, numbers and
-- true or false through UE4SS's shared variables; the names of those are made here.

local core = {}

-- How often mods look for changes, in milliseconds.
core.INTERVAL = 250

-- Describes this run: BDSM's version, installed mods and their options.
function core.session()
    local folder = os.getenv("BDSM_RUN_DIR")
    if not folder then error("BDSM_RUN_DIR is not set; start the game with BDSM.exe") end
    return dofile(folder .. "\\session.lua")
end

-- Returns what is known about a mod. The error points at the mod's own code.
function core.find_mod(id)
    for _, item in ipairs(core.session().mods) do
        if item.id == id then return item end
    end
    error("BDSM knows no mod with the id '" .. tostring(id) .. "'", 3)
end

-- Texts that are passed on in lines must not have line breaks or tabs.
function core.plain(text) return (tostring(text):gsub("%c", " ")) end

function core.get(name) return ModRef:GetSharedVariable(name) end
function core.set(name, value) ModRef:SetSharedVariable(name, value) end

-- Takes what waits in a variable, or returns "".
function core.take(name)
    local waiting = core.get(name) or ""
    if waiting ~= "" then core.set(name, "") end
    return waiting
end

function core.append(name, line) core.set(name, (core.get(name) or "") .. line .. "\n") end

-- Calls `run` and writes a problem to the log. Returns whether it worked, and the
-- result.
function core.try(what, run, ...)
    local ok, result = pcall(run, ...)
    if not ok then print(("[BDSM] %s: %s\n"):format(what, tostring(result))) end
    return ok, result
end

-- Names of variables.
core.MESSAGES = "bdsm:messages"         -- texts to show, one per line
core.PLAYER_MESSAGES = "bdsm:messages:players" -- the same for other players: name of the controller, tab, text
core.COMMANDS = "bdsm:commands"         -- commands of mods, one per line: name, tab, usage
core.CHANGES = "bdsm:changes"           -- options that mods changed, one per line: mod, tab, key
core.FOLLOWERS = "bdsm:followers"       -- mods whose options follow the host, one per line
core.ROLE = "bdsm:role"                 -- "guest" in somebody else's game
function core.option_variable(id, key) return "bdsm:" .. id .. ":" .. key end
function core.host_variable(id) return "bdsm:host:" .. id end -- the host's values, "key=value" per line
function core.call_variable(name) return "bdsm:command:" .. name end
function core.page_variable(id, name) return "bdsm:page:" .. id .. ":" .. name end

return core

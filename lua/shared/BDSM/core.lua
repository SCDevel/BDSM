-- What the parts of the API share. Not for mods: this can change in any version.
--
-- Mods, BDSM and its menu run apart from each other. They exchange texts, numbers and
-- true or false through UE4SS's shared variables; the names of those are made here.

local core = {}

-- How often mods look for changes, in milliseconds.
core.INTERVAL = 250

-- Describes this run: BDSM's version, installed mods and their options, as they were at
-- the start.
local session
function core.session()
    if session then return session end
    local folder = os.getenv("BDSM_RUN_DIR")
    if not folder then error("BDSM_RUN_DIR is not set; start the game with BDSM.exe") end
    session = dofile(folder .. "\\session.lua")
    return session
end

function core.valid(object) return object ~= nil and object:IsValid() end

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

-- A number that no other mod gets.
function core.next_number()
    local number = (core.get(core.NUMBERS) or 0) + 1
    core.set(core.NUMBERS, number)
    return math.tointeger(number)
end

-- Texts, numbers, true, false and tables of these, as one text. Equal ones give the
-- same text.
function core.pack(value)
    local kind = type(value)
    if kind == "string" or kind == "number" then return ("%q"):format(value) end
    if kind == "boolean" then return tostring(value) end
    if kind ~= "table" then error("can't pass on a " .. kind) end
    local parts = {}
    for key, part in pairs(value) do parts[#parts + 1] = "[" .. core.pack(key) .. "]=" .. core.pack(part) end
    table.sort(parts)
    return "{" .. table.concat(parts, ",") .. "}"
end

-- The other way round. Returns nil for "" and nil. Only for texts from `core.pack`.
function core.unpack(text)
    if not text or text == "" then return nil end
    return assert(load("return " .. text, "=shared", "t", {}))()
end

-- Calls `run` and writes a problem to the log. Returns whether it worked, and the
-- result.
function core.try(what, run, ...)
    local ok, result = pcall(run, ...)
    if not ok then print(("[BDSM] %s: %s\n"):format(what, tostring(result))) end
    return ok, result
end

-- For what runs again and again: writes the same problem to the log only once.
function core.repeated(what, run)
    local reported = {}
    return function()
        local ok, problem = pcall(run)
        local text = ("[BDSM] %s: %s\n"):format(what, tostring(problem))
        if ok or reported[text] then return end
        reported[text] = true
        print(text)
    end
end

-- Names of variables.
core.NUMBERS = "bdsm:numbers"           -- the last number that was given out
core.MESSAGES = "bdsm:messages"         -- texts to show, one per line: seconds, tab, text
core.COMMANDS = "bdsm:commands"         -- commands of mods, one per line: name, tab, usage
core.CHANGES = "bdsm:changes"           -- options that mods changed, one per line: mod, tab, key
core.FOLLOWERS = "bdsm:followers"       -- mods whose options follow the host, one per line
core.PAGES = "bdsm:pages"               -- pages of mods in the menu, one per line: mod, order, title
core.OPEN = "bdsm:open"                 -- title of the page that the menu should open with
core.TRAVEL = "bdsm:travel"             -- true while the player goes to another map
core.MODS = "bdsm:mods"                 -- the installed mods as they are now
core.GUESTS = "bdsm:guests"             -- names of the controllers of guests who were let in, one per line
core.ASKS = "bdsm:asks"                 -- numbers of what mods asked BDSM's menu to do, one per line
core.CUSTOM = "bdsm:custom"             -- maps and modes of mods, one per line, see maps.lua
core.OPENING = "bdsm:opening"           -- which of these the host opened last, with a number of its own
function core.ask_variable(number) return "bdsm:ask:" .. number end
function core.answer_variable(number) return "bdsm:answer:" .. number end
function core.option_variable(id, key) return "bdsm:" .. id .. ":" .. key end
function core.host_variable(id) return "bdsm:host:" .. id end -- the host's values, "key=value" per line
function core.call_variable(name) return "bdsm:command:" .. name end
-- What mods offer each other, see calls.lua: whether there is such an offer, the numbers of
-- the questions about it, and each question and its result.
function core.offer_variable(id, name) return "bdsm:offer:" .. id .. ":" .. name end
function core.queue_variable(id, name) return "bdsm:queue:" .. id .. ":" .. name end
function core.question_variable(number) return "bdsm:question:" .. number end
function core.result_variable(number) return "bdsm:result:" .. number end
function core.page_variable(key, name) return "bdsm:page:" .. key .. ":" .. name end
function core.start_variable(id) return "bdsm:start:" .. id end -- how a start during the game goes, one of these:
core.ASKED, core.RUNNING, core.FAILED, core.REFUSED = "asked", "running", "failed", "refused"
-- Turned off after it was asked to start, and what the mod answers if it is still off then.
core.PAUSED, core.CANCELLED = "paused", "cancelled"

return core

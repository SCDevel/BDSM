-- The installed mods and what is in their mod.toml, as BDSM.exe read it. See
-- docs/api/mods.md.

local core = require("BDSM.core")

local installed = {}

-- Whether a mod runs in this session. Without mods, BDSM's own parts still do.
function installed.starts(session, mod)
    return mod.status == "on" and (not session.safe or mod.built_in == true) and #(mod.unmet or {}) == 0
        and mod.assets_ready ~= false and not mod.newer_bdsm
end

local known, list
---Lists the installed mods. Each has `id`, `name`, `version`, `status` ("on", "off" or
---"new") for the next start, `running`, `required` (whether everyone in a game needs it),
---`modes`, `needs` and `hash`. After a mod was replaced, `installed` has the `version` and
---`hash` that run from the next start.
---@return table[] mods
function installed.list()
    local text = core.get(core.MODS)
    if text and text ~= known then known, list = text, core.unpack(text) end
    if list then
        -- A mod that was just started runs before the menu has told everyone.
        for _, mod in ipairs(list) do
            if not mod.running and core.get(core.start_variable(mod.id)) == core.RUNNING then mod.running = true end
        end
        return list
    end
    -- The menu hasn't started yet.
    local session, mods = core.session(), {}
    for index, mod in ipairs(session.mods) do
        mods[index] = setmetatable({ running = installed.starts(session, mod) }, { __index = mod })
    end
    return mods
end

---Returns one of these mods, or nil if it isn't installed.
---@param id string
---@return table? mod
function installed.mod(id) return installed.find({ mods = installed.list() }, id) end

-- For BDSM and its own mods -----------------------------------------------------

local SHARED = { "id", "name", "version", "hash", "original", "original_version", "required", "modes", "running", "status",
    "installed", "needs", "assets_ready", "protocol", "newer_bdsm", "other_build" }

-- Tells all mods how things are now.
function installed.tell(session)
    local mods = {}
    for index, mod in ipairs(session.mods) do
        mods[index] = {}
        for _, name in ipairs(SHARED) do mods[index][name] = mod[name] end
    end
    local text = core.pack(mods)
    if core.get(core.MODS) ~= text then core.set(core.MODS, text) end
end

function installed.find(session, id)
    for _, mod in ipairs(session.mods) do
        if mod.id == id then return mod end
    end
end

-- Returns what keeps a mod from running although it is turned on: "Lib isn't
-- installed", or nil. `path` has the mods that led here, because mods can need each other.
function installed.unmet(session, mod, path)
    path = path or {}
    path[mod.id] = true
    local problems = { mod.newer_bdsm and "BDSM " .. mod.newer_bdsm .. " or newer" }
    for _, id in ipairs(mod.needs or {}) do
        local other = installed.find(session, id)
        if not other then
            problems[#problems + 1] = id .. " (not installed)"
        elseif other.status ~= "on" then
            problems[#problems + 1] = other.name .. " (turned off)"
        elseif other.assets_ready == false then
            problems[#problems + 1] = other.name .. " (files missing)"
        elseif not path[id] and installed.unmet(session, other, path) then
            problems[#problems + 1] = other.name .. " (can't run)"
        end
    end
    path[mod.id] = nil
    return #problems > 0 and table.concat(problems, ", and ") or nil
end

return installed

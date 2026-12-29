-- The warning before mods from another player are installed, and installing them. This is
-- part of BDSM itself and not of the mod that gets the files, so that nothing is installed
-- that the player didn't see and agree to.

local downloads = require("downloads")
local launcher = require("BDSM.launcher")
local mods = require("mods")

local trust = {}

local INSTALL_ATTEMPTS = 6000
local PROGRAMS = downloads.PROGRAMS .. " Ask %s for the source of the mod."
local readable = downloads.readable

local agreed = {} -- what the player agreed to, by the hash of the mod

local function names_of(session, ids)
    local names = {}
    for index, id in ipairs(ids) do
        local mod = mods.find(session, id)
        names[index] = mod and mod.name or id
    end
    return table.concat(names, ", ")
end

local function add_downloads(rows, session, wanted)
    local from, size, unpacked, programs = wanted.from, 0, 0, {}
    rows[1] = { heading = "WARNING: only continue if you fully trust " .. from }
    for _, item in ipairs(wanted.get) do
        size, unpacked = size + item.size, unpacked + item.unpacked
        if item.programs then programs[#programs + 1] = item.name end
        rows[#rows + 1] = { title = true, label = item.name .. "  " .. item.version,
            value = readable(item.size) .. " FROM " .. from }
    end
    rows[#rows + 1] = { text = ("Total download: %s. Size on disk: %s."):format(readable(size), readable(unpacked)) }
    rows[#rows + 1] = { text = downloads.WARNING }
    if #programs > 0 then
        rows[#rows + 1] = { text = "In " .. table.concat(programs, ", ") .. ": " .. PROGRAMS:format(from) }
    end
    rows[#rows + 1] = { text = "BDSM verifies that the files match the host's. It does not check what they do." }
    local kept, deleted, on = {}, {}, {}
    for _, item in ipairs(wanted.get) do
        local own = mods.find(session, item.id)
        if own then
            local list = item.keep and kept or deleted
            list[#list + 1] = own.name
        end
        if own and own.status == "on" then on[#on + 1] = own.name end
    end
    if #kept > 0 then
        rows[#rows + 1] = { text = "Your copies are moved to the mods-backup folder and can be restored on the MODS page: "
            .. table.concat(kept, ", ") .. "." }
    end
    if #deleted > 0 then
        rows[#rows + 1] = { text = "Your copies are deleted permanently: " .. table.concat(deleted, ", ") .. "." }
    end
    if wanted.join then
        rows[#rows + 1] = { text = "The downloaded mods are turned on and run after the restart." }
    elseif #on > 0 then
        rows[#rows + 1] = { text = "The downloaded copy runs from the next start." }
    else
        rows[#rows + 1] = { text = "The mod stays off until you turn it on." }
    end
end

-- The page with everything that would change.
local function rows_for(session, wanted, answer)
    local rows = {}
    if #wanted.get > 0 then add_downloads(rows, session, wanted) else rows[1] = { heading = "Changes" } end
    if #wanted.restore > 0 then
        rows[#rows + 1] = { text = "Restored to the version included with BDSM, with your copy moved to mods-backup: "
            .. names_of(session, wanted.restore) .. "." }
    end
    if #wanted.on > 0 then rows[#rows + 1] = { text = "Turned on: " .. names_of(session, wanted.on) .. "." } end
    if #wanted.off > 0 then rows[#rows + 1] = { text = "Turned off: " .. names_of(session, wanted.off) .. "." } end
    if wanted.join then
        rows[#rows + 1] = { text = "Then the game restarts and joins " .. wanted.from .. ". The changes remain after the game." }
    end
    local download = #wanted.get > 0
    rows[#rows + 1] = {
        label = download and "Trust " .. wanted.from .. " and " .. (wanted.join and "apply all changes" or "download this mod")
            or "Apply all changes",
        button = (download and "DOWNLOAD" or "RESTART") .. (wanted.join and " AND JOIN" or ""),
        press = function() answer(true) end,
    }
    rows[#rows + 1] = { label = "Change nothing", button = "BACK", press = function() answer(false) end }
    return rows
end

-- Shows what would change, and asks. `wanted` has the name of the other player as `from`;
-- `get`, a list of mods with `id`, `name`, `version`, `hash`, `size`, `unpacked`,
-- `programs` and `keep` (whether to keep the player's own copy); the IDs of mods to
-- `restore`, turn `on` and turn `off`; and `join` if the game restarts afterwards.
-- `done(ok, message)`.
function trust.ask(session, state, wanted, done)
    if state.download then return done(false, "Another download is in progress.") end
    state.download = { rows = function()
        return rows_for(session, wanted, function(yes)
            state.download = nil
            for _, item in ipairs(yes and wanted.get or {}) do agreed[item.hash] = item end
            done(yes, yes and "" or "Nothing was changed.")
        end)
    end }
    if state.redraw then state.redraw("") end
end

-- Has a mod installed that was downloaded after the player agreed. `done(ok, message)`.
function trust.install(session, hash, done)
    local item = agreed[hash]
    if not item then return done(false, "Not installed. The download was not confirmed.") end
    agreed[hash] = nil
    launcher.send({
        action = "install-mod", id = item.id, version = item.version, hash = item.hash, keep = item.keep,
        size = item.size, unpacked = item.unpacked, programs = item.programs,
    }, function(ok, message)
        if not ok then return done(false, "Not installed. " .. message) end
        local name = mods.replaced(session, item.id, message, item.version, item.hash)
        mods.settle(session, item.id, name .. " " .. item.version .. " is ready for the next start.", done)
    end, INSTALL_ATTEMPTS)
end

return trust

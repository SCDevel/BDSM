-- Downloads from websites: files that a mod needs, and newer versions of mods. Nothing
-- is downloaded before the player saw what it is, and agreed. BDSM.exe carries it out.
--
-- `state.download` is what the menu shows in place of the MODS and FRIENDS pages.

local launcher = require("launcher")
local mods = require("mods")

local downloads = {}

local POLL = 250 -- milliseconds
local ANY_TIME = math.huge -- large files take long to check and to download
local MOST_LISTED = 8

downloads.WARNING = "Mods are programs. They can read, change and delete any of your files, and start other programs."
    .. " BDSM can't detect harmful mods, and its network block doesn't protect your files."
downloads.PROGRAMS = "CONTAINS WINDOWS PROGRAMS (such as DLL files). Their function can't easily be inspected, and they can"
    .. " bypass BDSM's network block."

function downloads.readable(bytes)
    if bytes < 1024 * 1024 then return ("%d KB"):format(math.ceil(bytes / 1024)) end
    if bytes < 1024 ^ 3 then return ("%.1f MB"):format(bytes / 1024 ^ 2) end
    return ("%.2f GB"):format(bytes / 1024 ^ 3)
end
local readable = downloads.readable

-- A row with a bar. `read()` returns how many bytes have arrived, and of how many.
function downloads.bar(label, read)
    return { label = label, progress = function()
        local received, size = read()
        local part = size > 0 and math.min(1.0, received / size) or 0.0
        return part, ("%d%% of %s"):format(math.floor(part * 100), readable(size))
    end }
end

local function show(state, message)
    if state.redraw then state.redraw(message or "") end
end

-- Has BDSM.exe download something, and follows how far it is.
local function start(state, job, request, done)
    local over = false
    local function finish(ok, message)
        if over then return end
        over = true
        if state.download == job then state.download = nil end
        done(ok, message)
    end
    job.running, job.received = true, 0
    launcher.send(request, finish, ANY_TIME)
    local function poll()
        if over then return end
        launcher.send({ action = "download-progress" }, function(ok, received)
            if not ok then return finish(false, received) end
            job.received = tonumber(received) or job.received
            ExecuteInGameThreadWithDelay(POLL, poll)
        end)
    end
    poll()
    if not over then show(state) end
end

-- Makes sure that the files a mod needs are there and right, and otherwise asks the
-- player. Calls `done(ok, message)`.
function downloads.ensure(state, mod, done)
    if mod.assets and #mod.assets > 0 then show(state, "Checking the files of " .. mod.name .. "...") end
    launcher.send({ action = "check-assets", id = mod.id }, function(ok, text)
        if not ok then return done(false, text) end
        if text == "" then
            mod.assets_ready = true
            return done(true)
        end
        mod.assets_ready = false
        if state.download then return done(false, "Another download is in progress.") end
        local job = { mod = mod, files = {}, size = 0, done = done }
        for size, wrong, host, name in text:gmatch("(%d+)\t([01])\t([^\t\n]*)\t([^\n]*)") do
            job.files[#job.files + 1] = { size = tonumber(size), wrong = wrong == "1", host = host, name = name }
            job.size = job.size + tonumber(size)
        end
        state.download = job
        show(state)
    end, ANY_TIME)
end

-- Looks for newer versions of the mods. Calls `done(message, found)`; `found` has the
-- names of mods with a newer version.
function downloads.check_updates(session, done)
    launcher.send({ action = "check-mod-updates" }, function(ok, text)
        if not ok then return done(text, {}) end
        local found, failed = {}, {}
        for _, mod in ipairs(session.mods) do mod.update = nil end
        for line in text:gmatch("[^\n]+") do
            local id, problem = line:match("^!\t([^\t]*)\t(.*)$")
            if id then
                local mod = mods.find(session, id)
                failed[#failed + 1] = (mod and mod.name or id) .. " (" .. problem .. ")"
            else
                local version, size, programs, host, changes
                id, version, size, programs, host, changes = line:match("^([^\t]*)\t([^\t]*)\t(%d+)\t([01])\t([^\t]*)\t(.*)$")
                local mod = id and mods.find(session, id)
                if mod then
                    mod.update = { version = version, size = tonumber(size), programs = programs == "1", host = host,
                        changes = changes }
                    found[#found + 1] = mod.name
                end
            end
        end
        local message = #found > 0 and "Updates available: " .. table.concat(found, ", ") .. "." or "No updates found."
        if #failed > 0 then message = message .. " Could not check: " .. table.concat(failed, ", ") .. "." end
        done(message, found)
    end, ANY_TIME)
end

-- Shows what an update is, and asks.
function downloads.offer_update(state, mod, done)
    if state.download then return done("Another download is in progress.") end
    state.download = { mod = mod, update = mod.update, size = mod.update.size, done = function(_, message) done(message) end }
    done("")
end

local function install_update(session, state, job)
    local mod, version = job.mod, job.update.version
    start(state, job, { action = "update-mod", id = mod.id, version = version }, function(ok, text)
        local hash, answer = text:match("^(%x+) (.*)$")
        if not ok or not hash then return job.done(false, "Not updated. " .. text) end
        mod.update = nil
        local name = mods.replaced(session, mod.id, answer, version, hash)
        local message = name .. " " .. version .. " is ready for the next start. The previous version is in mods-backup."
        mods.settle(session, mod.id, message, job.done)
    end)
end

local function get_files(state, job)
    start(state, job, { action = "download-assets", id = job.mod.id }, function(ok, message)
        if not ok then return job.done(false, message) end
        job.mod.assets_ready = true
        job.done(true)
    end)
end

local function update_rows(job)
    local rows = {
        { heading = "WARNING: only continue if you trust the author of this mod" },
        { title = true, label = job.mod.name .. "  " .. job.update.version,
            value = readable(job.size) .. " FROM " .. job.update.host },
        { text = "Installed version: " .. (job.mod.version or "unknown") },
    }
    if job.update.changes ~= "" then rows[#rows + 1] = { text = "Changes, as described by the author: " .. job.update.changes } end
    rows[#rows + 1] = { text = downloads.WARNING }
    if job.update.programs then rows[#rows + 1] = { text = downloads.PROGRAMS } end
    rows[#rows + 1] = { text = "The update is used from the next start. The current version is moved to the mods-backup folder." }
    return rows
end

local function file_rows(job)
    local count = #job.files
    local rows = {
        { heading = "Download required files" },
        { title = true, label = job.mod.name, value = readable(job.size) },
        { text = count == 1 and "This mod requires a file that is missing or doesn't match."
            or "This mod requires " .. count .. " files that are missing or don't match." },
    }
    for index, file in ipairs(job.files) do
        if index > MOST_LISTED then
            rows[#rows + 1] = { text = "And " .. (count - MOST_LISTED) .. " more.", dim = true, child = true }
            break
        end
        rows[#rows + 1] = { label = file.name, child = true,
            value = (file.wrong and "REPLACE  " or "") .. readable(file.size) .. " FROM " .. file.host }
    end
    rows[#rows + 1] = { text = "Each file is checked against the hash given by the mod. The websites see your IP address.", dim = true }
    return rows
end

-- The page for what is asked or downloaded now.
function downloads.rows(session, state)
    local job = state.download
    if job.running then
        return {
            { heading = "Download" },
            downloads.bar(job.mod.name, function() return job.received, job.size end),
            { label = "Stop the download", button = "CANCEL", press = function(done)
                launcher.send({ action = "cancel-download" }, function(ok, message)
                    if not ok then done(message) end
                end)
            end },
        }
    end
    local rows = job.update and update_rows(job) or file_rows(job)
    rows[#rows + 1] = { label = job.update and "Update this mod" or "Download these files", button = "DOWNLOAD",
        press = function()
            if job.update then install_update(session, state, job) else get_files(state, job) end
        end }
    rows[#rows + 1] = { label = "Change nothing", button = "CANCEL", press = function()
        state.download = nil
        job.done(false, job.update and "Not updated." or job.mod.name .. " can't run without these files.")
    end }
    return rows
end

return downloads

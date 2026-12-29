-- Downloads from websites: files that a mod needs, newer versions of mods, and modpacks. Nothing
-- is downloaded before the player saw what it is, and agreed. BDSM.exe carries it out.
--
-- `state.download` is what the menu shows in place of the MODS page, and of the page of a
-- mod that asked for it. `state.download_page` is the title of that page.

local launcher = require("BDSM.launcher")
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

-- What BDSM.exe tells about a package on a website.
local function read_package(line)
    local hash, size, programs, host, changes = line:match("^(%x+)\t(%d+)\t([01])\t([^\t]*)\t(.*)$")
    return hash and { hash = hash, size = tonumber(size), programs = programs == "1", host = host, changes = changes }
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
                local version, package
                id, version, package = line:match("^([^\t]*)\t([^\t]*)\t(.*)$")
                local mod = id and mods.find(session, id)
                package = read_package(package or "")
                if mod and package then
                    mod.update = package
                    mod.update.version = version
                    found[#found + 1] = mod.name
                end
            end
        end
        local message = #found > 0 and "Updates available: " .. table.concat(found, ", ") .. "." or "No updates found."
        if #failed > 0 then message = message .. " Could not check: " .. table.concat(failed, ", ") .. "." end
        done(message, found)
    end, ANY_TIME)
end

local function offer(state, package, list, new, done)
    state.download = { package = package, list = list, new = new, size = package.size,
        done = function(_, message) done(message) end }
    done("")
end

-- Shows what an update is, and asks. A modpack brings those of all its mods.
function downloads.offer_update(session, state, mod, done)
    if state.download then return done("Another download is in progress.") end
    local list = {}
    for _, other in ipairs(session.mods) do
        if other.update and other.update.hash == mod.update.hash then
            list[#list + 1] = { id = other.id, name = other.name, version = other.update.version, own = other.version }
        end
    end
    offer(state, mod.update, list, false, done)
end

-- Reads the modpack at an address, shows its mods, and asks.
function downloads.add_mods(session, state, address, done)
    address = (address or ""):match("^%s*(.-)%s*$")
    if address == "" then return done("Enter the address of a modpack.") end
    if state.download then return done("Another download is in progress.") end
    done("Reading " .. address .. "...")
    launcher.send({ action = "look-for-mods", url = address }, function(ok, text)
        if not ok then return done("Can't add mods: " .. text) end
        local package, list = read_package(text:match("^[^\n]*")), {}
        for id, version, own in text:gmatch("\n([^\t\n]*)\t([^\t\n]*)\t([^\t\n]*)") do
            local mod = mods.find(session, id)
            local waits = mod and mod.installed
            own = waits and waits.version or own
            if own ~= version then
                list[#list + 1] = { id = id, name = mod and mod.name or id, version = version, own = own ~= "" and own or nil }
            end
        end
        if not package then return done("Can't add mods. The answer of BDSM.exe is not valid.") end
        if #list == 0 then return done("All mods of this modpack are already installed.") end
        if state.download then return done("Another download is in progress.") end
        state.mod_address = nil
        offer(state, package, list, true, done)
    end, ANY_TIME)
end

local function install(session, state, job)
    local ids = {}
    for index, item in ipairs(job.list) do ids[index] = item.id end
    start(state, job, { action = "install-mods", package = job.package.hash, mods = ids }, function(ok, text)
        if not ok then return job.done(false, "Nothing was installed: " .. text) end
        local done, names, problems = {}, {}, {}
        for id, version, hash, answer in text:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%x+)\t([^\n]*)") do
            names[#names + 1] = mods.replaced(session, id, answer, version, hash) .. " " .. version
            mods.find(session, id).update = nil
            done[#done + 1] = id
        end
        -- The new versions may need other files.
        local function settle(index)
            if index <= #done then
                return mods.settle(session, done[index], "", function(_, problem)
                    if problem ~= "" then problems[#problems + 1] = problem end
                    settle(index + 1)
                end)
            end
            job.done(true, "Ready for the next start: " .. table.concat(names, ", ") .. "."
                .. (job.new and " New mods stay off until you turn them on." or "")
                .. " Replaced versions are in mods-backup." .. table.concat(problems))
        end
        settle(1)
    end)
end

local function get_files(state, job)
    start(state, job, { action = "download-assets", id = job.mod.id }, function(ok, message)
        if not ok then return job.done(false, message) end
        job.mod.assets_ready = true
        job.done(true)
    end)
end

local function package_rows(job)
    local rows = { { heading = "WARNING: only continue if you trust the author of " .. (#job.list == 1 and "this mod" or "these mods") } }
    for _, item in ipairs(job.list) do
        rows[#rows + 1] = { title = true, label = item.name .. "  " .. item.version,
            value = item.own and "REPLACES " .. item.own or "NEW" }
    end
    rows[#rows + 1] = { text = "Download: " .. readable(job.size) .. " from " .. job.package.host .. "." }
    if job.package.changes ~= "" then
        rows[#rows + 1] = { text = "Changes, as described by the author: " .. job.package.changes }
    end
    rows[#rows + 1] = { text = downloads.WARNING }
    if job.package.programs then rows[#rows + 1] = { text = downloads.PROGRAMS } end
    rows[#rows + 1] = { text = "Used from the next start. Replaced versions are moved to the mods-backup folder."
        .. (job.new and " New mods stay off until you turn them on." or "") }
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
    if job.rows then return job.rows() end
    if job.running then
        return {
            { heading = "Download" },
            downloads.bar(job.mod and job.mod.name or "Mods from " .. job.package.host, function() return job.received, job.size end),
            { label = "Stop the download", button = "CANCEL", press = function(done)
                launcher.send({ action = "cancel-download" }, function(ok, message)
                    if not ok then done(message) end
                end)
            end },
        }
    end
    local rows = job.package and package_rows(job) or file_rows(job)
    rows[#rows + 1] = { label = job.package and "Install" or "Download these files", button = "DOWNLOAD",
        press = function()
            if job.package then install(session, state, job) else get_files(state, job) end
        end }
    rows[#rows + 1] = { label = "Change nothing", button = "CANCEL", press = function()
        state.download = nil
        job.done(false, job.package and "Nothing was installed." or job.mod.name .. " can't run without these files.")
    end }
    return rows
end

return downloads

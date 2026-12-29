-- Downloads from websites: files that a mod needs, newer versions of mods, and modpacks. Nothing
-- is downloaded before the player saw what it is, and agreed. BDSM.exe carries it out.
--
-- `state.download` is what the menu shows in place of the MODS page, and of the page of a
-- mod that asked for it. `state.download_page` is the title of that page.

local launcher = require("BDSM.launcher")
local mods = require("mods")
local packs = require("packs")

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
        for _, pack in ipairs(packs.list(session)) do pack.update = nil end
        local function find(id) return packs.find(session, id) or mods.find(session, id) end
        for line in text:gmatch("[^\n]+") do
            local id, problem = line:match("^!\t([^\t]*)\t(.*)$")
            if id then
                local mod = find(id)
                failed[#failed + 1] = (mod and mod.name or id) .. " (" .. problem .. ")"
            else
                local version, package
                id, version, package = line:match("^([^\t]*)\t([^\t]*)\t(.*)$")
                local mod = id and find(id)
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

-- Shows what an update of a mod is, and asks. Several mods can come in one file.
function downloads.offer_update(session, state, mod, done)
    if state.download then return done("Another download is in progress.") end
    local list = {}
    for _, other in ipairs(session.mods) do
        if other.update and other.update.hash == mod.update.hash then
            list[#list + 1] = { id = other.id, name = other.name, version = other.update.version, own = other.version }
        end
    end
    state.download = { package = mod.update, list = list, size = mod.update.size, done = function(_, message) done(message) end }
    done("")
end

-- Reads what the website of a modpack has, shows what would change, and asks. That is a newer
-- version with all its mods, or else the mods that are missing. `turning_on` tells that the
-- pack is turned on afterwards. `say` shows a message; `done(ok, message)`.
function downloads.offer_pack(session, state, pack, turning_on, say, done)
    if state.download then return done(false, "Another download is in progress.") end
    say("Asking " .. pack.website .. " about " .. pack.name .. "...")
    launcher.send({ action = "look-for-modpack", id = pack.id }, function(ok, text)
        if not ok then return done(false, "Can't download: " .. text) end
        local package, listed, versions = read_package(text:match("^[^\n]*")), {}, {}
        for id, version, own in text:gmatch("\n([^\t\n]*)\t([^\t\n]*)\t([^\t\n]*)") do
            local one = id == pack.id and pack or mods.find(session, id)
            own = one and one.installed and one.installed.version or own
            versions[id] = version
            listed[#listed + 1] = { id = id, name = one and one.name or id, version = version, own = own ~= "" and own or nil }
        end
        if not package or not versions[pack.id] then return done(false, "Can't download. The answer of BDSM.exe is not valid.") end
        if state.download then return done(false, "Another download is in progress.") end
        local other = versions[pack.id] ~= (pack.installed or pack).version
        local job = { package = package, list = {}, left = {}, size = package.size, pack = pack, turning_on = turning_on,
            done = done }
        for _, item in ipairs(listed) do
            if not item.own or other and item.own ~= item.version then job.list[#job.list + 1] = item end
        end
        for _, id in ipairs(other and pack.needs or {}) do
            local mod = mods.find(session, id)
            -- Those of BDSM are never in a download.
            if mod and not versions[id] and not mod.original then job.left[#job.left + 1] = mod.name end
        end
        if #job.list == 0 then return done(false, package.host .. " has nothing new for this modpack.") end
        state.download = job
        show(state)
    end, ANY_TIME)
end

local function install(session, state, job)
    local ids = {}
    for index, item in ipairs(job.list) do ids[index] = item.id end
    start(state, job, { action = "install-mods", package = job.package.hash, mods = ids }, function(ok, text)
        if not ok then return job.done(false, "Nothing was installed: " .. text) end
        local done, names, problems = {}, {}, {}
        for id, version, hash, answer in text:gmatch("([^\t\n]*)\t([^\t\n]*)\t(%x*)\t([^\n]*)") do
            names[#names + 1] = mods.replaced(session, id, answer, version, hash) .. " " .. version
            local one = packs.find(session, id) or mods.find(session, id)
            one.update = nil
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
                .. " Replaced versions are in mods-backup." .. table.concat(problems))
        end
        if not job.pack then return settle(1) end
        -- New mods follow the switch of their pack.
        local new, ids = {}, {}
        for _, item in ipairs(job.list) do
            if not item.own then
                new[#new + 1] = mods.find(session, item.id)
                ids[#ids + 1] = item.id
            end
        end
        if job.pack.status ~= "on" then
            return packs.resume_later(job.pack, ids, function(fine, problem)
                if not fine then problems[1] = " " .. problem end
                settle(1)
            end)
        end
        packs.turn_on(session, new, function(list)
            for _, problem in ipairs(list) do problems[#problems + 1] = " " .. problem end
            settle(1)
        end)
    end)
end

local function get_files(state, job)
    start(state, job, { action = "download-assets", id = job.mod.id }, function(ok, message)
        if not ok then return job.done(false, message) end
        job.mod.assets_ready = true
        job.done(true)
    end)
end

-- What happens to the switches of mods that are new.
local function new_mods(job)
    if not job.pack then return "" end
    for _, item in ipairs(job.list) do
        if not item.own then
            if job.turning_on then return " Then the modpack is turned on." end
            return job.pack.status == "on" and " New mods are turned on." or " New mods stay off until you turn on the modpack."
        end
    end
    return ""
end

local function package_rows(job)
    local rows = { { heading = "WARNING: only continue if you trust the author of " .. (#job.list == 1 and "this mod" or "these mods") } }
    for _, item in ipairs(job.list) do
        rows[#rows + 1] = { title = true, label = item.name .. "  " .. item.version,
            value = item.own and "REPLACES " .. item.own or "NEW" }
    end
    if job.left and #job.left > 0 then
        rows[#rows + 1] = { text = "No longer in the modpack, but still installed: " .. table.concat(job.left, ", ") .. "." }
    end
    rows[#rows + 1] = { text = "Download: " .. readable(job.size) .. " from " .. job.package.host .. "." }
    if job.package.changes ~= "" then
        rows[#rows + 1] = { text = "Changes, as described by the author: " .. job.package.changes }
    end
    rows[#rows + 1] = { text = downloads.WARNING }
    if job.package.programs then rows[#rows + 1] = { text = downloads.PROGRAMS } end
    rows[#rows + 1] = { text = "Used from the next start. Replaced versions are moved to the mods-backup folder."
        .. new_mods(job) }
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

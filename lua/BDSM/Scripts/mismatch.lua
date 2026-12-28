-- The page that helps when the host uses other mods: what differs, what can be
-- done about it, and the warning before a download.

local downloads = require("downloads")
local launcher = require("launcher")
local mods = require("mods")
local presence = require("presence")
local share = require("share")

local mismatch = {}

local INSTALL_ATTEMPTS = 6000

local PROGRAMS = downloads.PROGRAMS .. " Ask %s for the source of the mod."
local readable = downloads.readable

-- Shows the page. `host`: the friend's ID and name, the mode, and the listed mods.
function mismatch.open(state, host)
    state.different, state.open_page = host, "FRIENDS"
end

-- Starts the bar that shows how much has arrived, and returns what moves it.
local function progress(host, name, size)
    host.progress = { name = name, size = size, received = 0 }
    return function(bytes)
        if host.progress then host.progress.received = bytes end
    end
end

-- Has the downloaded mod installed. `done(ok, message)`.
local function install(session, host, item, keep, offer, redraw, done)
    host.busy, host.installing, host.progress = "Checking the files of " .. item.name .. "...", true, nil
    redraw("")
    launcher.send({
        action = "install-mod", id = item.id, version = item.host.version, hash = offer.hash, keep = keep,
        size = offer.size, unpacked = offer.unpacked, programs = offer.programs,
    }, function(ok, message)
        host.installing = nil
        if not ok then return done(false, "Not installed. " .. message) end
        local name = mods.replaced(session, item.id, message, item.host.version, offer.hash)
        done(true, name .. " " .. item.host.version .. " is ready for the next start.")
    end, INSTALL_ATTEMPTS)
end

-- Asks the host about one mod. The player sees the answer and the warning before
-- anything is downloaded.
local function ask(session, host, item, keep, done)
    host.busy = "Asking " .. host.name .. " for the mod. Large mods can take a while..."
    done("")
    share.ask(host.friend, item.id, item.host, {
        offered = function(offer)
            host.busy, host.confirm = nil, { item = item, keep = keep, offer = offer }
            done("")
        end,
        progress = function(bytes)
            if host.progress then host.progress.received = bytes end
        end,
        done = function(ok, result)
            if not ok then
                host.busy, host.confirm, host.progress = nil, nil, nil
                return done(result)
            end
            install(session, host, item, keep, result, done, function(installed, message)
                host.busy, host.confirm = nil, nil
                if not installed then return done(message) end
                mods.settle(session, item.id, message, function(_, text) done(text) end)
            end)
        end,
    })
end

local function restore_original(session, mod, done)
    launcher.send({ action = "restore-original", id = mod.id }, function(ok, message)
        if not ok then return done(false, message) end
        local name = mods.replaced(session, mod.id, message, mod.original_version or mod.version, mod.original)
        done(true, name .. " is restored from the next start. Your copy is in mods-backup.")
    end, INSTALL_ATTEMPTS)
end

function mismatch.restore_original(session, mod, done)
    restore_original(session, mod, function(ok, message)
        if not ok then return done(message) end
        mods.settle(session, mod.id, message, function(_, text) done(text) end)
    end)
end

local function original_fits(item)
    local mod = item.mod
    return mod and mod.original and mod.original:sub(1, #item.host.hash) == item.host.hash
end

-- Everything at once ----------------------------------------------------------

local function run_in_turn(list, run, done)
    local function next_one(index)
        if index > #list then return done(true) end
        run(list[index], index, function(ok, message)
            if not ok then return done(false, message) end
            next_one(index + 1)
        end)
    end
    next_one(1)
end

-- Asks the host about each mod that has to be downloaded. The player then sees one
-- list of everything that would change, and one warning.
local function prepare(session, host, done)
    local all = { get = {}, restore = {}, on = {}, off = {}, offers = {} }
    for _, item in ipairs(presence.differences(session, host.wanted, host.mode)) do
        if item.kind == "off" or item.kind == "blocked" then
            all.on[#all.on + 1] = item
        elseif item.kind == "extra" then
            all.off[#all.off + 1] = item
        elseif item.kind ~= "restart" then
            local list = original_fits(item) and all.restore or all.get
            list[#list + 1] = item
        end
    end
    run_in_turn(all.get, function(item, index, go_on)
        host.busy = ("Asking %s about %s (%d of %d). Large mods can take a while..."):format(
            host.name, item.name, index, #all.get)
        done("")
        share.ask(host.friend, item.id, item.host, {
            more = true,
            offered = function(offer)
                all.offers[index] = offer
                share.put_back()
                go_on(true)
            end,
            done = go_on, -- only called if it failed
        })
    end, function(ok, message)
        host.busy = nil
        if not ok then return done(message) end
        host.all = all
        done("")
    end)
end

-- Does what `prepare` found, after the player agreed. Stops at the first problem.
local function carry_out(session, host, restart, done)
    local all = host.all
    -- Also those that are on already: another version may need other files and mods.
    local function turn_on(item, go_on) mods.enable(session, mods.find(session, item.id), true, go_on) end
    local steps = {}
    for index, item in ipairs(all.get) do
        steps[#steps + 1] = function(go_on)
            local offer = all.offers[index]
            local moved = progress(host, item.name, offer.size)
            host.busy, host.installing = "Downloading " .. item.name .. "...", nil
            done("")
            share.ask(host.friend, item.id, item.host, {
                more = index < #all.get,
                offered = function(new)
                    if new.hash ~= offer.hash or new.size ~= offer.size or new.unpacked ~= offer.unpacked
                        or new.programs ~= offer.programs then
                        return share.cancel("The host's copy of " .. item.name .. " has changed. Try again.")
                    end
                    share.agree()
                end,
                progress = moved,
                done = function(ok, result)
                    host.progress = nil
                    if not ok then return go_on(false, result) end
                    install(session, host, item, true, result, done, function(installed, message)
                        if not installed then return go_on(false, message) end
                        turn_on(item, go_on)
                    end)
                end,
            })
        end
    end
    for _, item in ipairs(all.restore) do
        steps[#steps + 1] = function(go_on)
            host.busy, host.installing = "Changing your mods...", true
            restore_original(session, item.mod, function(ok, message)
                if not ok then return go_on(false, message) end
                turn_on(item, go_on)
            end)
        end
    end
    for _, item in ipairs(all.on) do steps[#steps + 1] = function(go_on) turn_on(item, go_on) end end
    for _, item in ipairs(all.off) do
        steps[#steps + 1] = function(go_on) mods.enable(session, item.mod, false, go_on) end
    end
    -- Otherwise the restart would lead back here.
    steps[#steps + 1] = function(go_on)
        for id in pairs(host.wanted) do
            local mod = mods.find(session, id)
            local unmet = mod and mods.unmet(session, mod)
            if unmet then return go_on(false, mod.name .. " can't run. Requires " .. unmet .. ".") end
        end
        go_on(true)
    end
    host.busy, host.installing = "Changing your mods...", true
    run_in_turn(steps, function(step, _, go_on) step(go_on) end, function(ok, message)
        host.busy, host.all, host.installing = nil, nil, nil
        if not ok then return done("Stopped: " .. message .. " Earlier changes are kept.") end
        restart(done, host.friend)
    end)
end

local function names_of(list)
    local names = {}
    for index, item in ipairs(list) do names[index] = item.name end
    return table.concat(names, ", ")
end

local function all_rows(session, host, restart)
    local all, rows = host.all, {}
    if #all.get > 0 then
        rows[1] = { heading = "WARNING: only continue if you fully trust " .. host.name }
        local size, unpacked, programs, replaces = 0, 0, {}, false
        for index, item in ipairs(all.get) do
            local offer = all.offers[index]
            size, unpacked = size + offer.size, unpacked + offer.unpacked
            if offer.programs then programs[#programs + 1] = item.name end
            replaces = replaces or item.mod ~= nil
            rows[#rows + 1] = { title = true, label = item.name .. "  " .. item.host.version,
                value = readable(offer.size) .. " FROM " .. host.name }
        end
        rows[#rows + 1] = { text = ("Total download: %s. Size on disk: %s."):format(readable(size), readable(unpacked)) }
        rows[#rows + 1] = { text = downloads.WARNING }
        if #programs > 0 then
            rows[#rows + 1] = { text = "In " .. table.concat(programs, ", ") .. ": " .. PROGRAMS:format(host.name) }
        end
        rows[#rows + 1] = { text = "BDSM verifies that the files match the host's. It does not check what they do." }
        rows[#rows + 1] = { text = "The downloaded mods are turned on and run after the restart."
            .. (replaces and " Your copies are moved to the mods-backup folder." or "") }
    else
        rows[1] = { heading = "Changes" }
    end
    if #all.restore > 0 then
        rows[#rows + 1] = { text = "Restored to the version included with BDSM, with your copy moved to mods-backup: "
            .. names_of(all.restore) .. "." }
    end
    if #all.on > 0 then rows[#rows + 1] = { text = "Turned on: " .. names_of(all.on) .. "." } end
    if #all.off > 0 then rows[#rows + 1] = { text = "Turned off: " .. names_of(all.off) .. "." } end
    rows[#rows + 1] = { text = "Then the game restarts and joins " .. host.name .. ". The changes remain after the game." }
    rows[#rows + 1] = {
        label = #all.get > 0 and "Trust " .. host.name .. " and apply all changes" or "Apply all changes",
        button = #all.get > 0 and "DOWNLOAD AND JOIN" or "RESTART AND JOIN",
        press = function(done) carry_out(session, host, restart, done) end,
    }
    rows[#rows + 1] = { label = "Change nothing", button = "BACK", press = function(done)
        if #all.get > 0 then share.bye(host.friend) end
        host.all = nil
        done("")
    end }
    return rows
end

function mismatch.restore_backup(session, index, done)
    local backup = session.backups[index]
    launcher.send({ action = "restore-backup", id = backup.id, number = backup.number }, function(ok, message)
        if not ok then return done(message) end
        table.remove(session.backups, index)
        local name = mods.replaced(session, backup.id, message, backup.version, backup.hash)
        mods.settle(session, backup.id,
            name .. " " .. backup.version .. " is used from the next start. The other copy is in mods-backup.",
            function(_, text) done(text) end)
    end, INSTALL_ATTEMPTS)
end

local function confirm_rows(host)
    local item, keep, offer = host.confirm.item, host.confirm.keep, host.confirm.offer
    local own = item.mod
    local rows = {
        { heading = "WARNING: only continue if you fully trust " .. host.name },
        { title = true, label = item.name .. "  " .. item.host.version, value = "FROM " .. host.name },
        { text = ("Download: %s. Size on disk: %s."):format(readable(offer.size), readable(offer.unpacked)) },
        { text = downloads.WARNING },
    }
    if offer.programs then rows[#rows + 1] = { text = PROGRAMS:format(host.name) } end
    rows[#rows + 1] = { text = "BDSM verifies that the files match the host's. It does not check what they do." }
    if own then
        rows[#rows + 1] = { text = keep and "Your copy is moved to the mods-backup folder. It can be restored on the MODS page."
            or "Your copy is deleted permanently." }
    end
    rows[#rows + 1] = { text = own and own.status == "on"
        and "This mod is on. The downloaded copy runs from the next start."
        or "The mod stays off until you turn it on." }
    rows[#rows + 1] = {
        label = "Trust " .. host.name .. " and download this mod", button = "DOWNLOAD",
        press = function(done)
            host.busy = "Downloading " .. item.name .. "..."
            progress(host, item.name, offer.size)
            done("")
            share.agree()
        end,
    }
    rows[#rows + 1] = { label = "Change nothing", button = "BACK", press = function(done)
        share.cancel()
        done("")
    end }
    return rows
end

-- What can be done about one difference.
local function choices(session, host, item)
    local mod = item.mod
    local function offer(label, keep)
        return { label = label, button = "DOWNLOAD...", child = true, press = function(done)
            ask(session, host, item, keep, done)
        end }
    end
    local function switch(label, button, on)
        return { label = label, button = button, child = true, press = function(done)
            mods.enable(session, mod, on, function(_, message) done(message) end)
        end }
    end
    if item.kind == "missing" then return { offer("Download from " .. host.name, true) } end
    if item.kind == "off" then return { switch("Use from the next start", "TURN ON", true) } end
    if item.kind == "blocked" then return { switch("Turn on or download what it requires", "FIX", true) } end
    if item.kind == "extra" then return { switch("Stop using from the next start", "TURN OFF", false) } end
    if item.kind ~= "version" and item.kind ~= "files" then return {} end
    local rows = {}
    if original_fits(item) then
        rows[1] = { label = "Use the version included with BDSM and back up yours", button = "RESTORE", child = true,
            press = function(done)
                mismatch.restore_original(session, mod, done)
            end }
        rows[2] = { text = "Matches the host's copy. No download required.", dim = true, child = true }
    end
    rows[#rows + 1] = offer("Use the copy of " .. host.name .. " and back up yours", true)
    rows[#rows + 1] = offer("Use the copy of " .. host.name .. " and delete yours", false)
    return rows
end

function mismatch.rows(session, state, restart)
    local host = state.different
    if host.busy then
        local rows = { { heading = "Mods of " .. host.name }, { text = host.busy } }
        if host.progress then
            local now = host.progress
            rows[2] = downloads.bar(host.busy, function() return now.received, now.size end)
        end
        if not host.installing then
            rows[3] = { label = "Stop the download", button = "CANCEL", press = function(done)
                if host.all then return share.cancel("download cancelled.") end
                share.cancel()
                done("Cancelled. Nothing was changed.")
            end }
        end
        return rows
    end
    if host.confirm then return confirm_rows(host) end
    if host.all then return all_rows(session, host, restart) end

    local rows = { { heading = "To join " .. host.name } }
    local list = presence.differences(session, host.wanted, host.mode)
    local ready = true
    for _, item in ipairs(list) do
        if item.kind ~= "restart" then ready = false end
    end
    rows[2] = { text = ready and "Your mods match after a restart."
        or "All players need the same mods. Apply all changes at once, or select them individually:" }
    if not ready then
        rows[3] = { label = "Match the host's mods, restart, and join " .. host.name, button = "SYNC MODS...",
            press = function(done) prepare(session, host, done) end }
    end
    for _, item in ipairs(list) do
        rows[#rows + 1] = { title = true, label = item.name, value = item.kind == "restart" and "READY" or nil }
        if item.kind ~= "restart" then
            rows[#rows + 1] = { text = item.text:sub(1, 1):upper() .. item.text:sub(2), child = true }
            for _, row in ipairs(choices(session, host, item)) do rows[#rows + 1] = row end
        end
    end
    rows[#rows + 1] = { heading = "Then" }
    rows[#rows + 1] = { label = ready and "Everything is ready" or "Changes apply after a restart",
        button = ready and "RESTART AND JOIN" or "RESTART GAME",
        press = function(done) restart(done, ready and host.friend or nil) end }
    rows[#rows + 1] = { label = ready and "Return to the friends list" or "Keep current mods and cancel joining",
        button = "BACK", press = function(done)
            state.different = nil
            done("")
        end }
    return rows
end

return mismatch

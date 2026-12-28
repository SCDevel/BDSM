-- The page that helps when the host uses other mods: what differs, what can be
-- done about it, and the warning before a download.

local launcher = require("launcher")
local mods = require("mods")
local presence = require("presence")
local share = require("share")

local mismatch = {}

local INSTALL_ATTEMPTS = 6000

local WARNING = "A mod is a program, not just game content. It can read, change and delete any of your files, and start"
    .. " other programs. BDSM can't tell whether a mod is harmful, and its network block doesn't protect your files."
local PROGRAMS = "THIS MOD CONTAINS WINDOWS PROGRAMS (such as DLL files). Unlike scripts, nobody can simply read what they"
    .. " do, and they can get around BDSM's network block. Ask %s where the mod comes from."

local function readable(bytes)
    if bytes < 1024 * 1024 then return ("%d KB"):format(math.ceil(bytes / 1024)) end
    if bytes < 1024 ^ 3 then return ("%.1f MB"):format(bytes / 1024 ^ 2) end
    return ("%.2f GB"):format(bytes / 1024 ^ 3)
end

-- Shows the page. `host`: the friend's ID and name, the mode, and the listed mods.
function mismatch.open(state, host)
    state.different, state.open_page = host, "FRIENDS"
end

local function find(session, id)
    for _, mod in ipairs(session.mods) do
        if mod.id == id then return mod end
    end
end

-- Remembers that a mod's files were replaced; they run after a restart.
function mismatch.replaced(session, id, name, version, hash)
    local mod = find(session, id)
    if mod then
        mod.installed = { version = version, hash = hash }
        return
    end
    -- What else it says about itself is only known after the restart.
    session.mods[#session.mods + 1] = {
        id = id, name = name, version = version, hash = hash, installed = { version = version, hash = hash },
        required = true, modes = {}, options = {}, status = "new", running = false,
    }
end

-- Asks the host about the mod. The player sees the answer and the warning before
-- anything is downloaded.
local function ask(session, host, item, keep, done)
    host.busy = "Asking " .. host.name .. " for the mod. This can take a while if it is large..."
    done("")
    local shown = -1
    share.ask(host.friend, item.id, item.host, {
        offered = function(offer)
            host.busy, host.confirm = nil, { item = item, keep = keep, offer = offer }
            done("")
        end,
        progress = function(bytes)
            local size = host.confirm.offer.size
            local percent = math.floor(bytes / size * 100)
            if percent == shown then return end
            shown, host.busy = percent, ("Downloading... %d%% of %s"):format(percent, readable(size))
            done("")
        end,
        done = function(ok, result)
            host.busy, host.confirm = nil, nil
            if not ok then return done(result) end
            host.busy, host.installing = "Checking the files...", true
            done("")
            launcher.send({
                action = "install-mod", id = item.id, version = item.host.version, hash = result.hash, keep = keep,
                size = result.size, unpacked = result.unpacked, programs = result.programs,
            }, function(installed, message)
                host.busy, host.installing = nil, nil
                if not installed then return done("Not installed. " .. message) end
                mismatch.replaced(session, item.id, message, item.host.version, result.hash)
                done(message .. " " .. item.host.version .. " is ready for the next start.")
            end, INSTALL_ATTEMPTS)
        end,
    })
end

function mismatch.restore_original(session, mod, done)
    launcher.send({ action = "restore-original", id = mod.id }, function(ok, message)
        if not ok then return done(message) end
        mismatch.replaced(session, mod.id, message, mod.original_version or mod.version, mod.original)
        done(message .. " is as it comes with BDSM again, from the next start. Your copy is in mods-backup.")
    end, INSTALL_ATTEMPTS)
end

function mismatch.restore_backup(session, index, done)
    local backup = session.backups[index]
    launcher.send({ action = "restore-backup", id = backup.id, number = backup.number }, function(ok, message)
        if not ok then return done(message) end
        table.remove(session.backups, index)
        mismatch.replaced(session, backup.id, message, backup.version, backup.hash)
        done(message .. " " .. backup.version .. " is back from the next start. The other copy is in mods-backup now.")
    end, INSTALL_ATTEMPTS)
end

local function confirm_rows(host)
    local item, keep, offer = host.confirm.item, host.confirm.keep, host.confirm.offer
    local own = item.mod
    local rows = {
        { heading = "WARNING: only continue if you fully trust " .. host.name },
        { title = true, label = item.name .. "  " .. item.host.version, value = "FROM " .. host.name },
        { text = ("Download: %s. On your disk: %s."):format(readable(offer.size), readable(offer.unpacked)) },
        { text = WARNING },
    }
    if offer.programs then rows[#rows + 1] = { text = PROGRAMS:format(host.name) } end
    rows[#rows + 1] = { text = "BDSM checks that you get the same files the host uses. It does not check what they do." }
    if own then
        rows[#rows + 1] = { text = keep and "Your own copy is moved to the mods-backup folder. You can bring it back under MODS."
            or "YOUR OWN COPY IS DELETED. You can't get it back." }
    end
    rows[#rows + 1] = { text = own and own.status == "on"
        and "This mod is turned on, so the downloaded copy runs from the next start."
        or "The mod stays off until you turn it on." }
    rows[#rows + 1] = {
        label = "I trust " .. host.name .. " and want this mod", button = "DOWNLOAD",
        press = function(done)
            host.busy = "Downloading..."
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
            mods.enable(mod, on, function(_, message) done(message) end)
        end }
    end
    if item.kind == "missing" then return { offer("Get it from " .. host.name, true) } end
    if item.kind == "off" then return { switch("Use it from the next start", "TURN ON", true) } end
    if item.kind == "extra" then return { switch("Don't use it from the next start", "TURN OFF", false) } end
    if item.kind ~= "version" and item.kind ~= "files" then return {} end
    local rows = {}
    if mod.original and mod.original:sub(1, #item.host.hash) == item.host.hash then
        rows[1] = { label = "Use the copy that comes with BDSM, keep yours as a backup", button = "RESTORE", child = true,
            press = function(done)
                mismatch.restore_original(session, mod, done)
            end }
        rows[2] = { text = "The host uses exactly that one, so nothing has to be downloaded.", dim = true, child = true }
    end
    rows[#rows + 1] = offer("Use the copy of " .. host.name .. ", keep yours as a backup", true)
    rows[#rows + 1] = offer("Use the copy of " .. host.name .. ", delete yours", false)
    return rows
end

function mismatch.rows(session, state, restart)
    local host = state.different
    if host.busy then
        local rows = { { heading = "Mods of " .. host.name }, { text = host.busy } }
        if not host.installing then
            rows[3] = { label = "Stop the download", button = "CANCEL", press = function(done)
                share.cancel()
                done("Cancelled. Nothing was changed.")
            end }
        end
        return rows
    end
    if host.confirm then return confirm_rows(host) end

    local rows = { { heading = "To join " .. host.name } }
    local list = presence.differences(session, host.wanted, host.mode)
    local ready = true
    for _, item in ipairs(list) do
        if item.kind ~= "restart" then ready = false end
    end
    rows[2] = { text = ready and "Your mods match after a restart. Then join again on this page."
        or "Everyone needs the same mods. Choose what to do about each one:" }
    for _, item in ipairs(list) do
        rows[#rows + 1] = { title = true, label = item.name, value = item.kind == "restart" and "READY" or nil }
        if item.kind ~= "restart" then
            rows[#rows + 1] = { text = item.text:sub(1, 1):upper() .. item.text:sub(2), child = true }
            for _, row in ipairs(choices(session, host, item)) do rows[#rows + 1] = row end
        end
    end
    rows[#rows + 1] = { heading = "Then" }
    rows[#rows + 1] = { label = ready and "Everything is ready" or "Changed mods count after a restart",
        button = "RESTART GAME", press = restart }
    rows[#rows + 1] = { label = ready and "Back to the friends list" or "Keep my mods and don't join",
        button = "BACK", press = function(done)
            state.different = nil
            done("")
        end }
    return rows
end

return mismatch

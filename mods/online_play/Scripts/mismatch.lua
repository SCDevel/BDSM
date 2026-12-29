-- The page that helps when the host uses other mods: what differs, and what can be done
-- about it. BDSM's menu shows the warning before a download and installs it; see
-- lua/BDSM/Scripts/trust.lua.

local actions = require("BDSM.actions")
local game = require("BDSM.game")
local installed = require("BDSM.installed")
local matching = require("BDSM.matching")
local session = require("session")
local share = require("share")

local mismatch = {}

local PAGE = "FRIENDS"

local function readable(bytes)
    if bytes < 1024 * 1024 then return ("%d KB"):format(math.ceil(bytes / 1024)) end
    if bytes < 1024 ^ 3 then return ("%.1f MB"):format(bytes / 1024 ^ 2) end
    return ("%.2f GB"):format(bytes / 1024 ^ 3)
end

local function change(action, details, done)
    details.page = PAGE
    actions.ask(action, details, done)
end

local function enable(id, enabled, done) change("enable-mod", { id = id, enabled = enabled }, done) end

-- What BDSM shows about a download, and checks afterwards.
local function download_of(item, offer, keep)
    return { id = item.id, name = item.name, version = item.host.version, hash = offer.hash, size = offer.size,
        unpacked = offer.unpacked, programs = offer.programs, keep = keep }
end

-- One mod --------------------------------------------------------------------

-- Asks the host about one mod. The player sees the answer and the warning before
-- anything is downloaded.
local function get_one(host, item, keep, redraw)
    host.busy = "Asking " .. host.name .. " for the mod. Large mods can take a while..."
    share.ask(host.friend, item.id, item.host, {
        protocol = host.protocol,
        offered = function(offer)
            change("confirm-changes", { from = host.name, get = { download_of(item, offer, keep) }, restore = {}, on = {},
                off = {} }, function(yes, message)
                if not yes then return share.cancel(message) end
                host.busy, host.size, host.received = "Downloading " .. item.name .. "...", offer.size, 0
                share.agree()
                redraw()
            end)
        end,
        progress = function(bytes) host.received = bytes end,
        done = function(ok, result)
            host.size = nil
            if not ok then
                host.busy = nil
                return redraw(result)
            end
            host.busy, host.installing = "Checking the files of " .. item.name .. "...", true
            redraw()
            change("install-mod", { hash = result.hash }, function(_, message)
                host.busy, host.installing = nil, nil
                redraw(message)
            end)
        end,
    })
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

-- Does what the player agreed to. Stops at the first problem.
local function carry_out(host, all, redraw)
    -- Also those that are on already: another version may need other files and mods.
    local function turn_on(item, go_on) enable(item.id, true, go_on) end
    local steps = {}
    for index, item in ipairs(all.get) do
        steps[#steps + 1] = function(go_on)
            local offer = all.offers[index]
            host.busy, host.installing, host.size, host.received = "Downloading " .. item.name .. "...", nil, offer.size, 0
            redraw()
            share.ask(host.friend, item.id, item.host, {
                protocol = host.protocol,
                more = index < #all.get,
                offered = function(new)
                    if new.hash ~= offer.hash or new.size ~= offer.size or new.unpacked ~= offer.unpacked
                        or new.programs ~= offer.programs then
                        return share.cancel("The host's copy of " .. item.name .. " has changed. Try again.")
                    end
                    share.agree()
                end,
                progress = function(bytes) host.received = bytes end,
                done = function(ok, result)
                    host.size = nil
                    if not ok then return go_on(false, result) end
                    host.busy, host.installing = "Checking the files of " .. item.name .. "...", true
                    redraw()
                    change("install-mod", { hash = result.hash }, function(done, message)
                        if not done then return go_on(false, message) end
                        turn_on(item, go_on)
                    end)
                end,
            })
        end
    end
    for _, item in ipairs(all.restore) do
        steps[#steps + 1] = function(go_on)
            host.busy, host.installing = "Changing your mods...", true
            change("restore-original", { id = item.id }, function(ok, message)
                if not ok then return go_on(false, message) end
                turn_on(item, go_on)
            end)
        end
    end
    for _, item in ipairs(all.on) do steps[#steps + 1] = function(go_on) turn_on(item, go_on) end end
    for _, item in ipairs(all.off) do steps[#steps + 1] = function(go_on) enable(item.id, false, go_on) end end
    -- Otherwise the restart would lead back here.
    steps[#steps + 1] = function(go_on)
        for id in pairs(host.wanted) do
            local mod = installed.find(session, id)
            local unmet = mod and installed.unmet(session, mod)
            if unmet then return go_on(false, mod.name .. " can't run. Requires " .. unmet .. ".") end
        end
        go_on(true)
    end
    host.busy, host.installing = "Changing your mods...", true
    redraw()
    run_in_turn(steps, function(step, _, go_on) step(go_on) end, function(ok, message)
        host.busy, host.installing = nil, nil
        if not ok then return redraw("Stopped: " .. message .. " Earlier changes are kept.") end
        game.restart(redraw, host.friend)
    end)
end

local function ids_of(list)
    local ids = {}
    for index, item in ipairs(list) do ids[index] = item.id end
    return ids
end

-- Asks the host about each mod that has to be downloaded. The player then sees one
-- list of everything that would change, and one warning.
local function sync(host, redraw)
    local all = { get = {}, restore = {}, on = {}, off = {}, offers = {} }
    for _, item in ipairs(matching.differences(session, host.wanted, host.mode)) do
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
        redraw()
        share.ask(host.friend, item.id, item.host, {
            protocol = host.protocol,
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
        if not ok then return redraw(message) end
        local get = {}
        for index, item in ipairs(all.get) do get[index] = download_of(item, all.offers[index], true) end
        change("confirm-changes", { from = host.name, get = get, restore = ids_of(all.restore), on = ids_of(all.on),
            off = ids_of(all.off), join = true }, function(yes, problem)
            if yes then return carry_out(host, all, redraw) end
            if #get > 0 then share.bye(host.friend) end
            redraw(problem)
        end)
    end)
end

-- The page ---------------------------------------------------------------------

-- What can be done about one difference.
local function add_choices(page, host, item, redraw)
    local function offer(label, keep)
        page:button(label, "DOWNLOAD...", function() get_one(host, item, keep, redraw) end)
    end
    local function switch(label, button, on)
        page:button(label, button, function() enable(item.id, on, function(_, message) redraw(message) end) end)
    end
    if item.kind == "missing" then return offer("Download from " .. host.name, true) end
    if item.kind == "off" then return switch("Use from the next start", "TURN ON", true) end
    if item.kind == "blocked" then return switch("Turn on or download what it requires", "FIX", true) end
    if item.kind == "extra" then return switch("Stop using from the next start", "TURN OFF", false) end
    if item.kind ~= "version" and item.kind ~= "files" then return end
    if original_fits(item) then
        page:button("Use the version included with BDSM and back up yours", "RESTORE", function()
            change("restore-original", { id = item.id }, function(_, message) redraw(message) end)
        end)
        page:text("Matches the host's copy. No download required.", true)
    end
    offer("Use the copy of " .. host.name .. " and back up yours", true)
    offer("Use the copy of " .. host.name .. " and delete yours", false)
end

local function draw_busy(page, host)
    page:heading("Mods of " .. host.name)
    if host.size then
        page:progress(host.busy, function()
            local size = host.size or 0
            local part = size > 0 and math.min(1.0, host.received / size) or 0.0
            return part, ("%d%% of %s"):format(math.floor(part * 100), readable(size))
        end)
    else
        page:text(host.busy)
    end
    if host.installing then return end
    page:button("Stop the download", "CANCEL", function() share.cancel("Download cancelled.") end)
end

-- `state.different` is the host: the friend's ID as `friend`, the `name`, the `mode`, the
-- `protocol`, and the mods as `wanted`. `redraw(message)` draws the page again.
function mismatch.draw(page, state, redraw)
    local host = state.different
    if host.busy then return draw_busy(page, host) end
    page:heading("To join " .. host.name)
    local list = matching.differences(session, host.wanted, host.mode)
    local ready = true
    for _, item in ipairs(list) do
        if item.kind ~= "restart" then ready = false end
    end
    page:text(ready and "Your mods match after a restart."
        or "All players need the same mods. Apply all changes at once, or select them individually:")
    if not ready then
        page:button("Match the host's mods, restart, and join " .. host.name, "SYNC MODS...", function() sync(host, redraw) end)
    end
    for _, item in ipairs(list) do
        page:group(item.name, item.kind == "restart" and "READY" or nil)
        if item.kind ~= "restart" then
            page:text(item.text:sub(1, 1):upper() .. item.text:sub(2))
            add_choices(page, host, item, redraw)
        end
    end
    page:heading("Then")
    page:button(ready and "Everything is ready" or "Changes apply after a restart",
        ready and "RESTART AND JOIN" or "RESTART GAME",
        function() game.restart(redraw, ready and host.friend or nil) end)
    page:button(ready and "Return to the friends list" or "Keep current mods and cancel joining", "BACK",
        function() state.different = nil end)
end

return mismatch

-- What the menu shows: one page per sub-tab, as a list of rows.
--
-- A row has one of these texts:
--   label     in a box, with `value` and buttons on the right
--   heading   above a group of rows
--   text      a paragraph; `dim` for side notes
--   section   title of a group of settings that `press` shows or hides;
--             `open` while they are shown
-- and optionally:
--   press     what the button does; it shows `button`, or else the value
--   ticked    true or false makes the button a box with or without a tick
--   active    true if the box is green
--   less, more   the buttons around the value
--   input     name of the text field on the right; its text is in `state`
--   cancel    true if the button stops waiting for a key
--   unfold    shows or hides the settings below; `open` while they are shown
--   title     true for the first row of a mod
--   child     true for rows that belong to the mod above
--   nested    true for rows that belong to the section above
-- Actions get `done(message)`, which shows the message and redraws.

local address = require("address")
local keys = require("keys")
local launcher = require("launcher")
local maps = require("maps")
local mods = require("mods")
local mismatch = require("mismatch")

local pages = {}

-- Filled in by main.lua: the console commands, and what the buttons do.
pages.commands = {}
pages.mod_commands = function() return {} end
pages.actions = {}

local CHECK_ATTEMPTS = 200
local FRIENDS_AGE = 5 -- seconds
local CHANNELS = { "off", "stable", "beta" }

local function display(value)
    if type(value) == "boolean" then return value and "ON" or "OFF" end
    if type(value) == "number" then return ("%.6g"):format(value) end
    return tostring(value)
end

-- A row whose key is set by pressing it. `assign(name, done)` saves the key.
local function key_row(state, id, label, current, assign)
    if state.waiting_for_key == id then
        return { label = label, value = "PRESS A KEY...", button = "CANCEL", cancel = true, press = keys.cancel }
    end
    return {
        label = label,
        value = keys.display(current),
        button = "SET",
        press = function(done)
            state.waiting_for_key = id
            keys.capture(function(name)
                state.waiting_for_key = nil
                if not name then return done("") end
                assign(name, done)
            end)
            done("Press a key or mouse button, alone or with Ctrl, Shift or Alt held.")
        end,
    }
end

local function option_row(mod, option, state)
    local function change(direction)
        return function(done)
            mods.set(mod, option, mods.step(option, direction), function(ok, message)
                done(ok and "" or message)
            end)
        end
    end
    if option.type == "key" then
        local row = key_row(state, mod.id .. "." .. option.key, option.name, option.value, function(name, done)
            mods.set(mod, option, name, function(ok, message) done(ok and "" or message) end)
        end)
        row.child = true
        return row
    end
    if option.type == "toggle" then
        return {
            label = option.name,
            ticked = option.value,
            active = option.value and mod.running,
            press = change(1),
            child = true,
        }
    end
    return {
        label = option.name, value = display(option.value), less = change(-1), more = change(1), child = true,
    }
end

-- Returns the item `step` places after the current one, going around.
local function neighbour(list, current, step)
    for index, item in ipairs(list) do
        if item == current then return list[(index - 1 + step) % #list + 1] end
    end
    return list[1]
end

local function play_page(session, state, place)
    state.mode = state.mode or maps.MODES[1]
    local names = maps.with_mode(state.mode)
    state.map = neighbour(names, state.map, 0)
    local function mode(step)
        return function(done)
            state.mode = neighbour(maps.MODES, state.mode, step)
            done("")
        end
    end
    local function map(step)
        return function(done)
            state.map = neighbour(names, state.map, step)
            done("")
        end
    end
    local function connection(done)
        session.with_steam = not session.with_steam
        done("")
    end
    local rows = {}
    if state.party then
        rows = {
            { heading = "Party" },
            { label = "Others can join you in this lobby", button = "CLOSE", press = pages.actions.leave },
            { text = "Choose a match below. START takes everyone in the party along.", dim = true },
        }
    elseif state.in_lobby then
        rows = {
            { heading = "Party" },
            { label = "Meet in this lobby before a match", button = "OPEN PARTY", press = function(done)
                pages.actions.party(session.with_steam, done)
            end },
        }
    end
    local host_rows = {
        { heading = state.party and "Start a match" or "Host a game" },
        { label = "Mode", value = maps.mode_name(state.mode), less = mode(-1), more = mode(1) },
        { label = "Map", value = state.map, less = map(-1), more = map(1) },
    }
    for _, row in ipairs(host_rows) do rows[#rows + 1] = row end
    -- A party keeps its connection.
    if not state.party then
        rows[#rows + 1] = {
            label = "Connection",
            value = session.with_steam and "STEAM" or "DIRECT",
            less = connection,
            more = connection,
        }
    end
    rows[#rows + 1] = {
        label = state.party and "Everyone in the party comes along"
            or session.with_steam and "Steam friends can join" or "Anyone who can reach your address can join",
        button = state.party and "START" or "HOST",
        press = function(done)
            pages.actions.host(maps.find(state.mode, state.map), session.with_steam, done)
        end,
    }
    rows[#rows + 1] = { heading = "Join a game or party" }
    if state.notice then rows[#rows + 1] = { text = state.notice } end
    -- The tablet gets no typed text.
    if place == "screen" then
        rows[#rows + 1] = {
            label = "Address",
            input = "join_address",
            hint = "192.168.1.20:7777",
            button = "JOIN",
            press = function(done)
                local target, problem = address.parse((state.join_address or ""):match("^%s*(.-)%s*$"))
                if not target then return done(problem) end
                state.notice = nil
                pages.actions.join(target, done)
            end,
        }
    else
        rows[#rows + 1] = { label = "Join by address", button = "TYPE ADDRESS", press = pages.actions.type_address }
    end
    rows[#rows + 1] = { heading = "This game" }
    if not state.in_lobby then
        rows[#rows + 1] = { label = "Back to the main lobby", button = "LEAVE", press = pages.actions.leave }
    end
    rows[#rows + 1] = { label = "Close Bodycam and start it again", button = "RESTART", press = pages.actions.restart }
    rows[#rows + 1] = { label = "Close Bodycam", button = "QUIT", press = pages.actions.quit }
    return rows
end

local function friends_page(session, state)
    if state.different then return mismatch.rows(session, state, pages.actions.restart) end
    local asked, available = pcall(pages.actions.steam_available)
    if not asked or not available then
        return { { text = "Steam is not signed in. Restart Steam and the game to join and invite players." } }
    end
    -- Asking Steam for every friend is slow, so not on every redraw.
    if not state.friends or os.time() - state.friends_at >= FRIENDS_AGE then
        local ok, friends = pcall(pages.actions.friends)
        if not ok then
            print("[BDSM] steam: " .. tostring(friends) .. "\n")
            return { { text = "Steam did not send the friends list. Open this page again in a moment." } }
        end
        state.friends, state.friends_at = friends, os.time()
    end
    local hosting = state.published ~= nil
    local rows = {
        { label = "Friends online: " .. #state.friends, button = "REFRESH", press = function(done)
            state.friends = nil
            done("")
        end },
        { text = hosting and "Players must have Bodycam open through BDSM before they accept an invite."
            or "To invite players, first open a party or host a game on the PLAY page, with the connection STEAM.", dim = true },
    }
    if state.notice then rows[#rows + 1] = { text = state.notice } end
    for _, friend in ipairs(state.friends) do
        local map = friend.game and (friend.game.map or "")
        local row = { label = friend.name, value = map and (map == "Lobby" and "IN A PARTY" or "HOSTING " .. map) or nil }
        if friend.game then
            row.button = "JOIN"
            row.press = function(done)
                state.notice = nil
                pages.actions.join_friend(friend.id, done, done)
            end
        elseif hosting then
            row.button = "INVITE"
            row.press = function(done)
                done(pages.actions.invite(friend.id) and "Invited " .. friend.name .. "."
                    or "Steam did not send the invite to " .. friend.name .. ". Try again.")
            end
        end
        rows[#rows + 1] = row
    end
    return rows
end

-- Adds a mod's settings: first those without a section, then the sections in
-- the order in which the mod names them. Sections start closed.
local function add_options(rows, mod, state)
    local titles, sections = {}, {}
    for _, option in ipairs(mod.options) do
        local title = option.section
        if not title then
            rows[#rows + 1] = option_row(mod, option, state)
        elseif sections[title] then
            table.insert(sections[title], option)
        else
            titles[#titles + 1], sections[title] = title, { option }
        end
    end
    for _, title in ipairs(titles) do
        local id = mod.id .. "/" .. title
        local open = state.unfolded[id] == true
        rows[#rows + 1] = {
            section = title,
            open = open,
            press = function(done)
                state.unfolded[id] = not open
                done("")
            end,
            child = true,
        }
        for _, option in ipairs(open and sections[title] or {}) do
            local row = option_row(mod, option, state)
            row.nested = true
            rows[#rows + 1] = row
        end
    end
end

local function mods_page(session, state)
    local rows = {}
    if #session.mods == 0 and #session.broken == 0 then
        return { { text = "No mods yet. Put a mod's folder into the mods folder next to BDSM.exe." } }
    end
    state.unfolded = state.unfolded or {}
    for _, mod in ipairs(session.mods) do
        local open = state.unfolded[mod.id] == true
        rows[#rows + 1] = {
            title = true,
            open = open,
            unfold = #mod.options > 0 and function(done)
                state.unfolded[mod.id] = not open
                done("")
            end or nil,
            label = mod.name .. "  " .. mod.version,
            value = mod.installed and "RESTART" or mod.status == "new" and "NEW" or nil,
            ticked = mod.status == "on",
            active = mod.running,
            press = function(done)
                mods.enable(mod, mod.status ~= "on", function(_, message) done(message) end)
            end,
        }
        if open then add_options(rows, mod, state) end
        local copy = mod.installed or mod
        if mod.original and mod.original ~= copy.hash then
            rows[#rows + 1] = { label = "Not the copy that comes with BDSM", button = "RESTORE", child = true,
                press = function(done) mismatch.restore_original(session, mod, done) end }
        end
    end
    if #session.mods > 0 then
        rows[#rows + 1] = { text = "Green mods are running now. Ticked mods run from the next start.", dim = true }
        rows[#rows + 1] = { label = "Close Bodycam and start it again", button = "RESTART", press = pages.actions.restart }
    end
    if #session.backups > 0 then
        rows[#rows + 1] = { heading = "Your older copies" }
        rows[#rows + 1] = { text = "RESTORE swaps one with the copy you have now. Nothing is deleted.", dim = true }
    end
    for index, backup in ipairs(session.backups) do
        rows[#rows + 1] = { label = backup.name .. "  " .. backup.version, value = "COPY " .. backup.number,
            button = "RESTORE", press = function(done) mismatch.restore_backup(session, index, done) end }
    end
    if #session.broken > 0 then rows[#rows + 1] = { heading = "Can't be used" } end
    for _, broken in ipairs(session.broken) do
        rows[#rows + 1] = { title = true, label = broken.folder, value = "ERROR" }
        rows[#rows + 1] = { text = broken.problem, dim = true, child = true }
    end
    return rows
end

-- Saves a setting and keeps it for the menu when that worked.
local function save(session, key, value, request, done)
    launcher.send(request, function(ok, message)
        if ok then session[key] = value end
        done(message)
    end)
end

local function hosting_page(session, state)
    local function port(change)
        return function(done)
            local new = math.max(1024, math.min(65535, session.host_port + change))
            save(session, "host_port", new, { action = "set-host-port", port = new }, done)
        end
    end
    local rows = {
        { label = "UDP port", value = display(session.host_port), less = port(-1), more = port(1) },
        { text = "A new port counts from the next start.", dim = true },
        { text = "The port and addresses are only for the connection DIRECT. Steam needs neither.", dim = true },
        { heading = "Players on your network" },
        { text = session.local_address
            and ("bdsm join " .. session.local_address .. ":" .. session.running_port)
            or "This computer has no network address." },
        { heading = "Players on the internet" },
        { text = "Forward the UDP port in your router to this computer, then check it here before you host." },
        {
            label = "Port check",
            value = state.checking and "CHECKING..." or "CHECK",
            press = function(done)
                if state.checking then return end
                state.checking, state.result = true, nil
                done("")
                launcher.send({ action = "check-port" }, function(_, message)
                    state.checking, state.result = false, message
                    done("")
                end, CHECK_ATTEMPTS)
            end,
        },
    }
    if state.result then rows[#rows + 1] = { text = state.result } end
    rows[#rows + 1] = {
        text = "The check asks public STUN servers (sipgate, Nextcloud, FreeSWITCH). They see your public IP address.",
        dim = true,
    }
    rows[#rows + 1] = { heading = "Mods" }
    rows[#rows + 1] = { label = "Friends who join can download the mods they need", ticked = session.share_mods,
        active = session.share_mods, press = function(done)
            save(session, "share_mods", not session.share_mods,
                { action = "set-share-mods", enabled = not session.share_mods }, done)
        end }
    rows[#rows + 1] = {
        text = "Only Steam friends, only while you host through Steam, and only mods that the game needs.", dim = true,
    }
    return rows
end

local function controls_page(session, state)
    -- `use(name, old)` switches to the key and returns whether that worked. `old`
    -- is the key used until now, if it isn't the one in `session`.
    local function control(id, label, action, use)
        return key_row(state, id, label, session[id], function(name, done)
            if name == "LEFT_MOUSE_BUTTON" then return done("The left mouse button is needed for the menu.") end
            local other = id == "menu_key" and "console_key" or "menu_key"
            if name == session[other] then return done(keys.display(name) .. " is already used.") end
            if id == "console_key" and name:find("+", 1, true) then
                return done("The game only takes a single key for the console.")
            end
            if not use(name) then return done(keys.display(name) .. " can't be used for this.") end
            local old = session[id]
            launcher.send({ action = action, key = name }, function(ok, reply)
                if ok then
                    session[id] = name
                else
                    use(old, name)
                end
                done(reply)
            end)
        end)
    end
    return {
        control("menu_key", "Open this menu", "set-menu-key", pages.actions.use_menu_key),
        control("console_key", "Open the console", "set-console-key", pages.actions.use_console_key),
        { text = "The key left of 1 opens the console too.", dim = true },
        { text = "Mods show their own keys on the MODS page.", dim = true },
    }
end

local function network_page(session)
    local rows = {
        { label = "Official servers and Epic", value = "BLOCKED" },
        { label = "Analytics", value = "BLOCKED" },
        { label = "Steam", value = "ALLOWED" },
    }
    for _, host in ipairs(session.allowed_hosts) do
        rows[#rows + 1] = { label = host, value = "ALLOWED" }
    end
    rows[#rows + 1] = {
        text = "More hosts for mods can only be added in bdsm.toml, so that mods can't allow them here.",
        dim = true,
    }
    return rows
end

local function about_page(session)
    local function ask(request)
        return function(done)
            launcher.send(request, function(_, message) done(message) end)
        end
    end
    local function channel(step)
        return function(done)
            local new = neighbour(CHANNELS, session.updates, step)
            save(session, "updates", new, { action = "set-updates", channel = new }, done)
        end
    end
    local rows = {
        { label = "BDSM", value = session.version },
        { label = "Made for Bodycam", value = session.game },
        { label = "Your game build", value = session.build },
        { label = "Updates", value = session.updates:upper(), less = channel(-1), more = channel(1) },
        { text = "Looked for at every start and every minute in the lobby. Only installed at the start, after asking you.", dim = true },
        { heading = "Folders" },
        { label = "Bodycam", button = "OPEN", press = ask({ action = "open-folder", folder = "game" }) },
        { label = "BDSM", button = "OPEN", press = ask({ action = "open-folder", folder = "bdsm" }) },
        { heading = "Report a problem" },
        { label = "Collect the logs in one file", button = "MAKE LOGS.ZIP", press = ask({ action = "collect-logs" }) },
        { heading = "Console commands" },
    }
    for _, line in ipairs(pages.commands) do rows[#rows + 1] = { text = line } end
    for _, command in ipairs(pages.mod_commands()) do rows[#rows + 1] = { text = command.usage } end
    return rows
end

pages.list = {
    { title = "PLAY", rows = play_page },
    { title = "FRIENDS", rows = friends_page },
    { title = "MODS", rows = mods_page },
    { title = "HOSTING", rows = hosting_page },
    { title = "CONTROLS", rows = controls_page },
    { title = "NETWORK", rows = network_page },
    { title = "ABOUT", rows = about_page },
}

return pages

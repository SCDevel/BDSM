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
--   buttons   more buttons after that, each with its `text` and `press`
--   progress  draws a bar; returns how much is done, 0 to 1, and a text
--   cancel    true if the button stops waiting for a key
--   unfold    shows or hides the settings below; `open` while they are shown
--   title     true for the first row of a mod
--   child     true for rows that belong to the mod above
--   nested    true for rows that belong to the section above
-- Actions get `done(message)`, which shows the message and redraws.

local downloads = require("downloads")
local keys = require("keys")
local launcher = require("launcher")
local maps = require("maps")
local guests = require("guests")
local menu_side = require("menu_side")
local mods = require("mods")
local mismatch = require("mismatch")
local presence = require("presence")
local window = require("window")

local pages = {}

-- Filled in by main.lua: the console commands, and what the buttons do.
pages.commands = {}
pages.mod_commands = function() return {} end
pages.actions = {}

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
            done("Press a key or mouse button. Ctrl, Shift and Alt can be combined with it.")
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

-- A password can be typed in the console too, where a space would end it.
local function read_password(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" then return true, nil end
    if text:find("[%s%c]") or #text > 64 then
        return false, "Passwords can have up to 64 characters and no spaces."
    end
    return true, text
end
pages.read_password = read_password

-- The password for a new game. Only games joined by address have one, and a party keeps
-- the one it was opened with.
local function password_for(session, state)
    if session.with_steam or state.party then return true, nil end
    return read_password(state.host_password)
end

-- Saves a setting and keeps it for the menu when that worked.
local function save(session, key, value, request, done)
    launcher.send(request, function(ok, message)
        if ok then session[key] = value end
        done(message)
    end)
end

-- The other players, for the host.
local function add_guests(rows)
    local list = guests.list()
    if #list == 0 then return end
    rows[#rows + 1] = { heading = "Players in your game" }
    for _, guest in ipairs(list) do
        local name = guest.name or "A player"
        if guest.leaving then
            rows[#rows + 1] = { label = name, value = "REMOVED" }
        else
            rows[#rows + 1] = { label = name, value = guests.has_password() and not guest.ready and "WAITING FOR PASSWORD" or nil,
                button = "KICK", press = function(done)
                    guests.kick(guest)
                    done(name .. " was removed. This player can join again unless blocked.")
                end }
            rows[#rows + 1] = { label = "Remove " .. name .. " and prevent rejoining", button = "BLOCK",
                child = true, press = function(done) guests.block(guest, done) end }
        end
    end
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
            { label = "The party is open to others", button = "CLOSE", press = pages.actions.leave },
            { text = "Select a match below. START moves the whole party to it.", dim = true },
        }
    elseif state.guest then
        rows = {
            { heading = "Connected to another player's game" },
            { text = "The host selects the match. Hosting or joining another game disconnects you from this one.", dim = true },
        }
    elseif state.in_lobby then
        rows = {
            { heading = "Party" },
            { label = "Gather players in this lobby", button = "OPEN PARTY", press = function(done)
                local ok, password = password_for(session, state)
                if not ok then return done(password) end
                pages.actions.party(session.with_steam, done, password)
            end },
        }
    end
    if session.safe then
        table.insert(rows, 1, { text = "Mods are disabled for this session. RESTART enables them again." })
    end
    if state.notice then table.insert(rows, 1, { text = state.notice }) end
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
    if session.with_steam then
        rows[#rows + 1] = { label = "Mod sync: friends can download required mods", ticked = session.share_mods,
            active = session.share_mods, press = function(done)
                save(session, "share_mods", not session.share_mods,
                    { action = "set-share-mods", enabled = not session.share_mods }, done)
            end }
    elseif not state.party then
        rows[#rows + 1] = { text = "Players join with the console command bdsm join. bdsm port shows your address and port.",
            dim = true }
        if place == "screen" then
            rows[#rows + 1] = { label = "Password (optional)", input = "host_password", hint = "no password" }
        else
            rows[#rows + 1] = { label = "Password", value = (state.host_password or "") == "" and "NONE" or "SET",
                button = "TYPE PASSWORD", press = pages.actions.type_text }
        end
    end
    local function opens(run)
        return function(done)
            local ok, password = password_for(session, state)
            if not ok then return done(password) end
            run(done, password)
        end
    end
    rows[#rows + 1] = {
        label = state.party and "Moves the whole party to the match"
            or session.with_steam and "Steam friends can join" or "Anyone with your address can join",
        button = state.party and "START" or "HOST",
        press = opens(function(done, password)
            pages.actions.host(maps.find(state.mode, state.map), session.with_steam, done, password)
        end),
    }
    add_guests(rows)
    if #(session.blocked or {}) > 0 then
        rows[#rows + 1] = { heading = "Blocked players" }
        rows[#rows + 1] = { text = "Blocked players can't join your games. A new BDSM installation counts as a new player.",
            dim = true }
    end
    for _, one in ipairs(session.blocked or {}) do
        rows[#rows + 1] = { label = one.name, button = "UNBLOCK", press = function(done) guests.unblock(one, done) end }
    end
    rows[#rows + 1] = { heading = "This game" }
    if state.hosts then
        rows[#rows + 1] = { label = "Return to the main lobby with all players", button = "LOBBY FOR ALL",
            press = pages.actions.lobby_for_all }
    end
    if not state.in_lobby then
        rows[#rows + 1] = { label = state.hosts and "Return to the main lobby and end the game for all players"
            or "Return to the main lobby", button = "LEAVE", press = pages.actions.leave }
    end
    rows[#rows + 1] = { label = "Restart Bodycam", button = "RESTART", press = function(done)
        pages.actions.restart(done)
    end }
    rows[#rows + 1] = { label = "Close Bodycam", button = "QUIT", press = pages.actions.quit }
    return rows
end

-- Whether joining this friend works, in a few words.
local function mods_of(session, friend)
    local problem, different = presence.problem(session, friend.game, friend.mods)
    if not problem then return "Your mods match." end
    if not different then return problem end
    local names = {}
    for index, item in ipairs(different) do names[index] = item.name end
    return "Your mods don't match: " .. table.concat(names, ", ") .. ". Press JOIN for options."
end

local function friends_page(session, state)
    if state.download then return downloads.rows(session, state) end
    if state.different then return mismatch.rows(session, state, pages.actions.restart) end
    local asked, available = pcall(pages.actions.steam_available)
    if not asked or not available then
        return { { text = "Steam is not signed in. Restart Steam and the game to use this page." } }
    end
    -- Asking Steam for every friend is slow, so not on every redraw.
    if not state.friends or os.time() - state.friends_at >= FRIENDS_AGE then
        local ok, friends = pcall(pages.actions.friends)
        if not ok then
            print("[BDSM] steam: " .. tostring(friends) .. "\n")
            return { { text = "The Steam friends list is unavailable. Reopen this page to try again." } }
        end
        state.friends, state.friends_at = friends, os.time()
    end
    local hosting = state.published ~= nil
    local rows = {
        { label = "Friends online: " .. #state.friends, button = "REFRESH", press = function(done)
            state.friends = nil
            done("")
        end },
        { text = hosting and "Players must start Bodycam through BDSM before accepting an invite."
            or "To invite players, open a party or host a game on the PLAY page with the STEAM connection.", dim = true },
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
                    or "The invite to " .. friend.name .. " could not be sent. Try again.")
            end
        end
        rows[#rows + 1] = row
        if friend.game then rows[#rows + 1] = { text = mods_of(session, friend), dim = true, child = true } end
    end
    return rows
end

-- One line per preset. Those that the player saved can be renamed and deleted there.
local function preset_row(mod, preset, state, place)
    if state.renaming == preset and place == "screen" then
        return { label = "Rename " .. preset.name, input = "new_name", hint = "name of the preset", child = true, buttons = {
            { text = "SAVE", press = function(done)
                mods.rename_preset(mod, preset, state.new_name, function(ok, message)
                    if ok then state.renaming = nil end
                    done(message)
                end)
            end },
            { text = "CANCEL", press = function(done)
                state.renaming = nil
                done("")
            end },
        } }
    end
    local row = { label = preset.name, value = mods.uses(mod, preset) and "IN USE" or nil, button = "USE", child = true,
        press = function(done)
            state.deleting = nil
            mods.use_preset(mod, preset, function(_, message) done(message) end)
        end }
    if not preset.file then return row end
    row.buttons = {
        { text = "RENAME", press = function(done)
            state.renaming, state.deleting, state.new_name = preset, nil, preset.name
            if place == "screen" then return done("") end
            -- The tablet gets no typed text.
            if not state.window then state.open_page = "MODS" end
            pages.actions.type_text()
        end },
        { text = state.deleting == preset and "CONFIRM DELETE" or "DELETE", press = function(done)
            if state.deleting ~= preset then
                state.deleting = preset
                return done("Press again to delete " .. preset.name .. ".")
            end
            state.deleting = nil
            mods.delete_preset(mod, preset, function(_, message) done(message) end)
        end },
    }
    return row
end

-- The presets of a mod: its own and saved ones, and saving another.
local function preset_rows(mod, state, place)
    local rows = {}
    for _, preset in ipairs(mod.presets or {}) do rows[#rows + 1] = preset_row(mod, preset, state, place) end
    -- The tablet gets no typed text, so presets get a number there.
    rows[#rows + 1] = { label = "Save the current settings", input = place == "screen" and "preset_name" or nil,
        hint = "name of the preset", button = "SAVE", child = true, press = function(done)
            mods.save_preset(mod, place == "screen" and state.preset_name or "", function(ok, message)
                if ok then state.preset_name = nil end
                done(message)
            end)
        end }
    rows[#rows + 1] = { text = "Presets are saved in the presets folder next to BDSM.exe. To share one, copy its file to the same"
        .. " folder of another player. It is available after a restart.", dim = true, child = true }
    return rows
end

-- Adds a mod's settings: first those without a section, then the sections in
-- the order in which the mod names them. Sections start closed.
local function add_options(rows, mod, state, place)
    if state.guest and menu_side.follows_host(mod.id) then
        rows[#rows + 1] = { text = "The host's settings apply in this game, except personal ones such as keys.", dim = true, child = true }
    end
    local id = mod.id .. "/ presets"
    local open = state.unfolded[id] == true
    if #mod.options > 0 then
        rows[#rows + 1] = { section = "Presets", open = open, child = true, press = function(done)
            state.unfolded[id] = not open
            done("")
        end }
    end
    for _, row in ipairs(open and preset_rows(mod, state, place) or {}) do
        row.nested = true
        rows[#rows + 1] = row
    end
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

-- The settings page of a mod, while it is open.
function pages.window(state, place)
    state.unfolded = state.unfolded or {}
    local mod = state.window.mod
    return window.rows(state, function(option) return option_row(mod, option, state) end,
        function(rows) add_options(rows, mod, state, place) end,
        function() return preset_rows(mod, state, place) end)
end

local FILTERS = { "ALL", "ON", "OFF", "NEW", "PROBLEMS", "UPDATES" }

local function has_problem(session, mod)
    return mod.problem ~= nil or mod.status == "on" and (mod.assets_ready == false or mods.unmet(session, mod) ~= nil)
end

-- Whether the player wants to see this mod now.
local function is_wanted(session, state, mod)
    local search = (state.mod_search or ""):lower():match("^%s*(.-)%s*$")
    if not (mod.name .. "\n" .. mod.id):lower():find(search, 1, true) then return false end
    local filter = state.mod_filter or "ALL"
    if filter == "PROBLEMS" then return has_problem(session, mod) end
    if filter == "UPDATES" then return mod.update ~= nil end
    return filter == "ALL" or mod.status:upper() == filter
end

local function add_search(rows, state, place)
    local searched = (state.mod_search or "") ~= ""
    local clear = { text = "CLEAR", press = function(done)
        state.mod_search = nil
        done("")
    end }
    if place == "screen" then
        rows[#rows + 1] = { label = "Search", input = "mod_search", hint = "name of a mod", buttons = {
            { text = "SEARCH", press = function(done) done("") end }, searched and clear or nil } }
    elseif searched then
        rows[#rows + 1] = { label = "Search: " .. state.mod_search, buttons = { clear } }
    end
    local function filter(step)
        return function(done)
            state.mod_filter = neighbour(FILTERS, state.mod_filter or "ALL", step)
            done("")
        end
    end
    rows[#rows + 1] = { label = "Show", value = state.mod_filter or "ALL", less = filter(-1), more = filter(1) }
end

-- What is wrong with a mod, and what can be done about it.
local function add_problems(rows, session, state, mod)
    if mod.problem then
        local count = mod.problem.count > 1 and " (" .. mod.problem.count .. " errors)" or ""
        rows[#rows + 1] = { text = "Error in " .. mod.problem.text .. count, child = true }
        rows[#rows + 1] = { text = "Details are in data/ue4ss/UE4SS.log.", dim = true, child = true }
    end
    local missing = mod.status == "on" and mods.unmet(session, mod)
    if missing then rows[#rows + 1] = { text = "Can't run. Requires " .. missing .. ".", child = true } end
    if mod.status == "on" and mod.assets_ready == false then
        rows[#rows + 1] = { label = "Can't run. Required files are missing.", button = "DOWNLOAD...", child = true,
            press = function(done)
                downloads.ensure(state, mod, function(ok, message)
                    done(ok and mod.name .. " runs from the next start." or message)
                end)
            end }
    end
    if mod.update and not mod.installed then
        rows[#rows + 1] = { label = "Version " .. mod.update.version .. " is available", button = "UPDATE...", child = true,
            press = function(done) downloads.offer_update(state, mod, done) end }
    end
end

local function mods_page(session, state, place)
    if state.download then return downloads.rows(session, state) end
    local rows = {}
    if session.safe then
        rows[1] = { text = "Mods are disabled for this session. Ticked mods run from the next start." }
    end
    if #session.mods == 0 and #session.broken == 0 then
        return { { text = "No mods installed. Place mod folders in the mods folder next to BDSM.exe." } }
    end
    state.unfolded = state.unfolded or {}
    local listed = {}
    if #session.mods > 1 then add_search(rows, state, place) end
    for _, mod in ipairs(session.mods) do
        if #session.mods == 1 or is_wanted(session, state, mod) then listed[#listed + 1] = mod end
    end
    if #listed == 0 and #session.mods > 0 then rows[#rows + 1] = { text = "No mods match the search and filter." } end
    for _, mod in ipairs(listed) do
        local open = state.unfolded[mod.id] == true
        rows[#rows + 1] = {
            title = true,
            open = open and not (mod.settings_page and mod.running),
            unfold = mod.settings_page and mod.running and function(done)
                window.open(state, mod)
                done("")
            end or (#mod.options > 0 or mod.settings_page) and function(done)
                state.unfolded[mod.id] = not open
                done("")
            end or nil,
            label = mod.name .. "  " .. mod.version,
            value = has_problem(session, mod) and "ERROR" or mod.installed and "RESTART" or mod.update and "UPDATE"
                or mod.status == "new" and "NEW" or nil,
            ticked = mod.status == "on",
            active = mod.running,
            press = function(done)
                mods.enable(session, mod, mod.status ~= "on", function(_, message) done(message) end)
            end,
        }
        add_problems(rows, session, state, mod)
        if open and not (mod.settings_page and mod.running) then
            add_options(rows, mod, state, place)
            if mod.settings_page then
                rows[#rows + 1] = { text = "This mod's settings page is available while the mod is running.",
                    dim = true, child = true }
            end
        end
        local copy = mod.installed or mod
        if mod.original and mod.original ~= copy.hash then
            rows[#rows + 1] = { label = "Modified: differs from the version included with BDSM", button = "RESTORE", child = true,
                press = function(done) mismatch.restore_original(session, mod, done) end }
        end
    end
    if #session.mods > 0 then
        rows[#rows + 1] = { text = "Green: running now. Ticked: runs from the next start.", dim = true }
        local updatable = false
        for _, mod in ipairs(session.mods) do updatable = updatable or mod.updatable end
        if updatable then
            rows[#rows + 1] = { label = "Mod updates (websites see your IP address)", button = "CHECK",
                press = function(done)
                    downloads.check_updates(session, function(message) done(message) end)
                end }
        end
        rows[#rows + 1] = { label = "Restart Bodycam", button = "RESTART", press = function(done)
            pages.actions.restart(done)
        end }
    end
    if #session.backups > 0 then
        rows[#rows + 1] = { heading = "Backups" }
        rows[#rows + 1] = { text = "RESTORE swaps the backup with the installed copy. Nothing is deleted.", dim = true }
    end
    for index, backup in ipairs(session.backups) do
        rows[#rows + 1] = { label = backup.name .. "  " .. backup.version, value = "BACKUP " .. backup.number,
            button = "RESTORE", press = function(done) mismatch.restore_backup(session, index, done) end }
    end
    if #session.broken > 0 then rows[#rows + 1] = { heading = "Invalid mods" } end
    for _, broken in ipairs(session.broken) do
        rows[#rows + 1] = { title = true, label = broken.folder, value = "ERROR" }
        rows[#rows + 1] = { text = broken.problem, dim = true, child = true }
    end
    return rows
end

local function controls_page(session, state)
    -- `use(name, old)` switches to the key and returns whether that worked. `old`
    -- is the key used until now, if it isn't the one in `session`.
    local function control(id, label, action, use)
        return key_row(state, id, label, session[id], function(name, done)
            if name == "LEFT_MOUSE_BUTTON" then return done("The left mouse button is reserved for the menu.") end
            local other = id == "menu_key" and "console_key" or "menu_key"
            if name == session[other] then return done(keys.display(name) .. " is already in use.") end
            if id == "console_key" and name:find("+", 1, true) then
                return done("The console key can't be a combination.")
            end
            if not use(name) then return done(keys.display(name) .. " is not supported here.") end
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
        { text = "The key to the left of 1 also opens the console.", dim = true },
        { text = "Keys of mods are set on the MODS page.", dim = true },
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
        text = "Additional hosts can only be allowed in bdsm.toml. Mods can't change this list.",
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
        { text = "Checked at every start and every minute in the lobby. Installed only at the start, after confirmation.", dim = true },
        { heading = "Folders" },
        { label = "Bodycam", button = "OPEN", press = ask({ action = "open-folder", folder = "game" }) },
        { label = "BDSM", button = "OPEN", press = ask({ action = "open-folder", folder = "bdsm" }) },
        { heading = "Report a problem" },
        { label = "Collect all logs in one file", button = "MAKE LOGS.ZIP", press = ask({ action = "collect-logs" }) },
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
    { title = "CONTROLS", rows = controls_page },
    { title = "NETWORK", rows = network_page },
    { title = "ABOUT", rows = about_page },
}

return pages

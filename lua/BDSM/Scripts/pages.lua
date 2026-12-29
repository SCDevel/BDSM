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
--   unfold    shows or hides what is below; `open` while it is shown. The button has the
--             text `unfold_label`, or else SETTINGS
--   title     true for the first row of a mod
--   child     true for rows that belong to the mod above
--   member    true for rows of a mod in a modpack
--   nested    true for rows that belong to the section above
-- Actions get `done(message)`, which shows the message and redraws.

local downloads = require("downloads")
local keys = require("keys")
local launcher = require("BDSM.launcher")
local live = require("live")
local menu_side = require("menu_side")
local mods = require("mods")
local options = require("BDSM.options")
local packs = require("packs")
local window = require("window")

local pages = {}
mods.chosen = live.chosen

-- Filled in by main.lua: the console commands, and what the buttons do.
pages.commands = {}
pages.mod_commands = function() return {} end
pages.actions = {}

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

-- Saves a setting and keeps it for the menu when that worked.
local function save(session, key, value, request, done)
    launcher.send(request, function(ok, message)
        if ok then session[key] = value end
        done(message)
    end)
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

-- Whether the mod has presets; `presets_enabled = false` in mod.toml turns them off.
local function has_presets(mod) return mod.presets_enabled ~= false end

-- The presets of a mod: its own and saved ones, and saving another.
local function preset_rows(mod, state, place)
    local rows = {}
    if not has_presets(mod) then return rows end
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
    if options.follows_host(mod.id) and pages.actions.is_guest() then
        rows[#rows + 1] = { text = "The host's settings apply in this game, except personal ones such as keys.", dim = true, child = true }
    end
    local id = mod.id .. "/ presets"
    local open = state.unfolded[id] == true
    if #mod.options > 0 and has_presets(mod) then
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

-- A text field for a page of a mod, whose text is kept in `state` under `name`. The tablet
-- gets no typed text, so there it only shows what was typed.
local function add_input(state, place, name, fields, row)
    if place == "screen" then
        row.input, row.hint = name, fields.hint
        return
    end
    local text = state[name] or ""
    row.value = fields.secret and (text == "" and "NONE" or "SET") or text
    row.button, row.press = "TYPE", function()
        if not state.window then state.open_page = state.mod_page.title end
        pages.actions.type_text()
    end
end

-- The page of a mod: its settings page while that is open, or else the one in the menu.
function pages.of_mod(state, place)
    state.unfolded = state.unfolded or {}
    local mod = (state.window or state.mod_page).mod
    return window.rows(state, {
        option = function(option) return option_row(mod, option, state) end,
        options = function(rows) add_options(rows, mod, state, place) end,
        presets = function() return preset_rows(mod, state, place) end,
        input = function(name, fields, row) add_input(state, place, name, fields, row) end,
    })
end

local FILTERS = { "ALL", "ON", "OFF", "NEW", "PROBLEMS", "UPDATES" }

local function has_problem(session, mod)
    return mod.problem ~= nil or live.failed(mod) or mod.status == "on" and (mod.assets_ready == false or mods.unmet(session, mod) ~= nil)
end

-- Whether a mod or modpack has the name that the player searches for.
local function is_named(state, item)
    local search = (state.mod_search or ""):lower():match("^%s*(.-)%s*$")
    return (item.name .. "\n" .. item.id):lower():find(search, 1, true) ~= nil
end

-- Whether the player wants to see this mod now.
local function is_wanted(session, state, mod)
    if not is_named(state, mod) then return false end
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

-- Whether a mod runs, what is wrong with it, and what can be done about it.
local function add_problems(rows, session, state, mod)
    local status = live.status(session, mod)
    if status then rows[#rows + 1] = { text = status, dim = not live.failed(mod), child = true } end
    if mod.problem then
        local count = mod.problem.count > 1 and " (" .. mod.problem.count .. " errors)" or ""
        rows[#rows + 1] = { text = "Error in " .. mod.problem.text .. count, child = true }
        rows[#rows + 1] = { text = "Details are in data/ue4ss/UE4SS.log.", dim = true, child = true }
    end
    local missing = mod.status == "on" and mods.unmet(session, mod)
    if missing then rows[#rows + 1] = { text = "Can't run. Requires " .. missing .. ".", child = true } end
    if mod.status == "on" and mod.other_build then
        rows[#rows + 1] = { text = "Not tested with this version of Bodycam.", dim = true, child = true }
    end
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
            press = function(done) downloads.offer_update(session, state, mod, done) end }
    end
end

local function restore_original(session, mod, done)
    mods.restore_original(session, mod, function(ok, message)
        if not ok then return done(message) end
        mods.settle(session, mod.id, message, function(_, text) done(text) end)
    end)
end

local function mod_rows(rows, session, state, place, mod)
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
            local enabled = mod.status ~= "on"
            mods.enable(session, mod, enabled, function(ok, message)
                if not ok or not enabled then return done(message) end
                live.start(session, mod, message, done)
            end)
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
            press = function(done) restore_original(session, mod, done) end }
    end
end

local function pack_has_problem(session, pack)
    local members, missing = packs.members(session, pack)
    if #(pack.misfits or {}) > 0 or pack.status == "on" and #missing > 0 then return true end
    for _, mod in ipairs(members) do
        if has_problem(session, mod) then return true end
    end
    return false
end

-- Turns a pack on or off. Missing mods are offered first.
local function switch_pack(session, state, pack, done)
    local enabled = pack.status ~= "on"
    local function change()
        packs.enable(session, pack, enabled, function(_, message, started)
            done(message)
            for _, mod in ipairs(started) do
                live.start(session, mod, message, done)
            end
        end)
    end
    local _, missing = packs.members(session, pack)
    if not enabled or #missing == 0 or not pack.website then return change() end
    downloads.offer_pack(session, state, pack, true, done, function(ok, message)
        if not ok then return done(message:gsub("%.$", "") .. ". " .. pack.name .. " stays off.") end
        change()
    end)
end

-- The row of a pack, and what can be done about it. `shown` tells whether its mods follow.
local function pack_rows(rows, session, state, pack, shown)
    local members, missing = packs.members(session, pack)
    local on, running, replaced = 0, false, pack.installed ~= nil
    for _, mod in ipairs(members) do
        if mod.status == "on" then on = on + 1 end
        running, replaced = running or mod.running == true, replaced or mod.installed ~= nil
    end
    local note = pack_has_problem(session, pack) and "ERROR" or replaced and "RESTART" or pack.update and "UPDATE"
        or pack.status == "new" and "NEW" or nil
    rows[#rows + 1] = {
        title = true, open = shown, unfold_label = "MODS",
        unfold = function(done)
            state.folded[pack.id] = shown
            done("")
        end,
        label = pack.name .. "  " .. pack.version,
        value = (note and note .. "   " or "") .. on .. " OF " .. #pack.needs .. " ON",
        ticked = pack.status == "on",
        active = pack.status == "on" and running,
        press = function(done) switch_pack(session, state, pack, done) end,
    }
    local function offer(done)
        downloads.offer_pack(session, state, pack, false, done, function(_, message) done(message) end)
    end
    if #missing > 0 then
        rows[#rows + 1] = { child = true, label = "Not installed: " .. table.concat(missing, ", "),
            button = pack.website and "DOWNLOAD..." or nil, press = pack.website and offer or nil }
        if pack.website then
            rows[#rows + 1] = { text = "DOWNLOAD asks " .. pack.website .. ", which sees your IP address.", dim = true, child = true }
        end
    end
    if pack.installed then
        rows[#rows + 1] = { text = "Version " .. pack.installed.version .. " is used from the next start.", dim = true, child = true }
    elseif pack.update then
        rows[#rows + 1] = { label = "Version " .. pack.update.version .. " is available", button = "UPDATE...", child = true,
            press = offer }
    end
    if #(pack.misfits or {}) > 0 then
        rows[#rows + 1] = { text = "Settings of this modpack that its mods don't accept: " .. table.concat(pack.misfits, ", ") .. ".",
            child = true }
    end
    if pack.status == "on" and packs.has_other_settings(session, pack) then
        rows[#rows + 1] = { label = "Your settings differ from those of the modpack", button = "USE PACK SETTINGS", child = true,
            press = function(done) packs.use_settings(session, pack, done) end }
    end
    if pack.edited and not pack.installed then
        rows[#rows + 1] = { label = "Modified: differs from the version included with BDSM", button = "RESTORE", child = true,
            press = function(done) mods.restore_original(session, pack, function(_, message) done(message) end) end }
    end
end

-- Lists a pack with its mods. With a search or a filter, only if something of it is wanted.
local function add_pack(rows, session, state, place, pack)
    local wanted, all = {}, {}
    for _, mod in ipairs((packs.members(session, pack))) do
        if packs.of(session, mod) == pack then
            all[#all + 1] = mod
            if is_wanted(session, state, mod) then wanted[#wanted + 1] = mod end
        end
    end
    local filter = state.mod_filter or "ALL"
    local searched = (state.mod_search or ""):match("%S") ~= nil
    local own = is_named(state, pack) and (filter == "ALL" or filter == "PROBLEMS" and pack_has_problem(session, pack)
        or filter == "UPDATES" and pack.update ~= nil or filter == pack.status:upper())
    if not own and #wanted == 0 then return false end
    -- Found by its own name: all of its mods belong to the answer.
    if own and #wanted == 0 and filter == "ALL" then wanted = all end
    local shown = not state.folded[pack.id] or searched or filter ~= "ALL"
    pack_rows(rows, session, state, pack, shown)
    if shown then
        local first = #rows + 1
        for _, mod in ipairs(wanted) do mod_rows(rows, session, state, place, mod) end
        for index = first, #rows do rows[index].member = true end
    end
    return true
end

local function mods_page(session, state, place)
    local rows = {}
    if session.safe then
        rows[1] = { text = "Mods are disabled for this session, except BDSM's own parts. Ticked mods run from the next start." }
    end
    local list = packs.list(session)
    if #session.mods == 0 and #session.broken == 0 and #list == 0 then
        rows[#rows + 1] = { text = "No mods installed. Place mod folders and modpack files in the mods folder next to BDSM.exe." }
        return rows
    end
    state.unfolded, state.folded = state.unfolded or {}, state.folded or {}
    if #session.mods + #list > 1 then add_search(rows, state, place) end
    local any = false
    for _, pack in ipairs(list) do any = add_pack(rows, session, state, place, pack) or any end
    for _, mod in ipairs(session.mods) do
        if not packs.of(session, mod) and (#session.mods + #list == 1 or is_wanted(session, state, mod)) then
            any = true
            mod_rows(rows, session, state, place, mod)
        end
    end
    if not any and #session.mods + #list > 0 then rows[#rows + 1] = { text = "No mods match the search and filter." } end
    if #session.mods + #list > 0 then
        rows[#rows + 1] = { text = "Green: running now. Ticked: runs from the next start.", dim = true }
        local updatable = false
        for _, mod in ipairs(session.mods) do updatable = updatable or mod.updatable end
        for _, pack in ipairs(list) do updatable = updatable or pack.website ~= nil end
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
            button = "RESTORE", press = function(done) mods.restore_backup(session, index, done) end }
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

-- Mods can put theirs in between; see BDSM/menu_page.lua.
local OWN = {
    { title = "MODS", order = 50, rows = mods_page },
    { title = "CONTROLS", order = 60, rows = controls_page },
    { title = "NETWORK", order = 70, rows = network_page },
    { title = "ABOUT", order = 80, rows = about_page },
}

-- The pages of the menu, from top to bottom: BDSM's own with `rows(session, state, place)`,
-- and those of mods with a `key`.
function pages.list(session)
    local list, taken = {}, {}
    for _, page in ipairs(OWN) do list[#list + 1], taken[page.title] = page, true end
    for _, page in ipairs(menu_side.pages()) do
        page.mod = mods.find(session, page.id)
        if page.mod then
            -- Pages are told apart by their titles.
            local title, number = page.title, 1
            while taken[page.title] do
                number = number + 1
                page.title = title .. " " .. number
            end
            list[#list + 1], taken[page.title] = page, true
        end
    end
    table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.title < b.title
    end)
    return list
end

return pages

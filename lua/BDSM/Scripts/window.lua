-- Pages that mods draw: their own settings page, which takes the place of the menu while
-- it is open, and pages that they add to the menu. The mod runs apart from BDSM and
-- describes the page; see BDSM/page.lua.
--
-- `state.window` is the open settings page, `state.mod_page` the page that is shown in the
-- menu if a mod made it.

local menu_side = require("menu_side")
local keys = require("keys")
local mods = require("mods")

local window = {}

window.STEP = 50 -- milliseconds
local PATIENCE = 60 -- steps until a mod counts as not answering
local REST = 10 -- steps between two drawings that the mod asks for

local number = 0 -- of the last question; never used twice

-- What the player typed is kept in `state` under this name, until the page asks for it.
local function input_name(open, name) return open.key .. "/" .. name end

local function ask(state, open, question)
    number = number + 1
    open.quiet = nil
    question.number, question.drawing, question.tab = number, open.drawing or 0, question.tab or open.tab
    question.inputs = {}
    for _, row in ipairs(open.rows or {}) do
        if row.input then question.inputs[row.input] = state[input_name(open, row.input)] or "" end
    end
    open.waiting, open.waited, open.changes = number, 0, menu_side.page_changes(open.key)
    menu_side.ask_page(open.key, question)
end

-- Opens the settings page of a mod that is running.
function window.open(state, mod)
    state.window = { mod = mod, key = mod.id, tabs = {}, to_start = true }
    ask(state, state.window, {})
end

function window.select(state, tab)
    state.window.to_start = true
    ask(state, state.window, { tab = tab })
end

-- Shows one of the pages from `menu_side.pages`, or none. What it showed last is there at
-- once; the mod is asked for the current one.
function window.show_page(state, entry, mod)
    state.mod_pages = state.mod_pages or {}
    local page = entry and state.mod_pages[entry.key]
    if entry and not page then
        page = { mod = mod, key = entry.key, title = entry.title }
        state.mod_pages[entry.key] = page
    end
    if page == state.mod_page then return end
    state.mod_page = page
    if page then ask(state, page, {}) end
end

-- Call when the menu is shown again: things may have changed meanwhile.
function window.refresh(state)
    local open = state.window or state.mod_page
    if open then ask(state, open, {}) end
end

local function find_option(mod, key)
    for _, option in ipairs(mod.options) do
        if option.key == key then return option end
    end
end

-- Returns the rows of the menu for the open page. `made` has what draws BDSM's own rows:
-- `option(option)`, `options(rows)` and `presets()`.
function window.rows(state, made)
    local open = state.window or state.mod_page
    local rows = {}
    if open == state.window then rows[1] = { title = true, label = open.mod.name .. "  " .. open.mod.version } end
    if open.failed then
        rows[#rows + 1] = { text = open == state.window
            and "The mod's settings page is not responding. Its basic settings are shown instead. See data/ue4ss/UE4SS.log."
            or "This page is not responding. See data/ue4ss/UE4SS.log." }
        if open == state.window then made.options(rows) end
        return rows
    end
    if not open.rows then
        rows[#rows + 1] = { text = "Loading...", dim = true }
        return rows
    end
    -- Other rows may depend on what a row of BDSM's own changes.
    local function redraw_after(row)
        for _, name in ipairs({ "press", "less", "more" }) do
            local run = row[name]
            row[name] = run and function(done)
                run(function(message)
                    done(message)
                    if (state.window or state.mod_page) == open and not keys.is_choosing() then
                        open.note = message
                        ask(state, open, {})
                    end
                end)
            end
        end
    end
    for index, fields in ipairs(open.rows) do
        local function act(action)
            return function() ask(state, open, { row = index, action = action }) end
        end
        local row
        if fields.kind == "heading" then
            row = { heading = fields.label }
        elseif fields.kind == "text" then
            row = { text = fields.label, dim = fields.dim }
        elseif fields.kind == "presets" then
            for _, one in ipairs(made.presets()) do
                redraw_after(one)
                for _, button in ipairs(one.buttons or {}) do redraw_after(button) end
                if one.label then one.child = nil end
                rows[#rows + 1] = one
            end
        elseif fields.kind == "option" then
            local option = find_option(open.mod, fields.label)
            row = option and made.option(option) or { text = "unknown option " .. tostring(fields.label) }
            redraw_after(row)
        elseif fields.kind == "tiles" then
            row = { tiles = {}, size = fields.size }
            for place, tile in ipairs(fields.tiles) do
                row.tiles[place] = { label = tile.label, file = tile.file, object = tile.object, marked = tile.marked,
                    press = act("tile" .. place) }
            end
        elseif fields.kind == "picture" then
            row = { picture = fields, follow = fields.live and function(x, y) menu_side.follow_picture(open.key, x, y) end }
        elseif fields.kind == "progress" then
            row = { label = fields.label, progress = function() return menu_side.page_progress(open.key) end }
        else
            row = { label = fields.label or "", value = fields.value, button = fields.button, title = fields.title,
                copy = fields.copy }
            if fields.input then
                row.input, row.hint, row.secret = input_name(open, fields.input), fields.hint, fields.secret
                if fields.id_from then row.id_from = input_name(open, fields.id_from) end
            end
            if fields.press then row.press = act("press") end
            if fields.change then row.less, row.more = act("less"), act("more") end
            if fields.ticked ~= nil then row.ticked, row.active = fields.ticked, fields.ticked end
            for place, text in ipairs(fields.buttons or {}) do
                row.buttons = row.buttons or {}
                row.buttons[place] = { text = text, press = act("button" .. place) }
            end
        end
        if row then
            row.child = fields.child
            rows[#rows + 1] = row
        end
    end
    return rows
end

-- Saves what mods changed. Returns whether the open page shows one of these options.
local function save_changes(session, open)
    local shown = false
    menu_side.each_change(function(id, key, value)
        for _, mod in ipairs(session.mods) do
            local option = mod.id == id and find_option(mod, key)
            if option then
                shown = shown or open ~= nil and open.mod == mod
                mods.set(mod, option, value, function(ok, message)
                    if not ok then print("[BDSM] could not save " .. id .. "." .. key .. ": " .. message .. "\n") end
                end)
            end
        end
    end)
    return shown
end

-- Call every STEP. `view()` returns the menu if the player sees it.
function window.step(session, state, view)
    local open = state.window or state.mod_page
    local dirty = save_changes(session, open)
    if not open then return end
    -- Drawing again replaces the text fields, so that waits until the player has typed.
    local seen = view()
    local typing = seen and seen:is_typing()
    dirty = dirty or open.dirty
    open.dirty = dirty
    if open.waiting then
        if typing and open.quiet then return end
        local answer = menu_side.page_answer(open.key, open.waiting)
        open.waited = open.waited + 1
        if not answer and open.waited < PATIENCE then return end
        open.waiting, open.waited = nil, 0
        -- What was drawn without a press doesn't end the message of the last one.
        local message = answer and answer.message or open.note or open.quiet and open.message or ""
        open.note, open.failed = nil, not answer
        if answer then
            open.drawing, open.tab, open.tabs, open.rows = answer.drawing, answer.tab, answer.tabs, answer.rows
            -- Drawing the same again could swallow a click.
            dirty = dirty or answer.text ~= open.text or message ~= (open.message or "")
            open.text, open.message = answer.text, message
        end
        open.dirty, open.quiet = nil, nil
        if seen and (dirty or not answer) then seen:show(message) end
        return
    end
    open.waited = open.waited + 1
    if open.waited < REST or open.failed or typing or keys.is_choosing() then return end
    if not dirty and menu_side.page_changes(open.key) == open.changes then return end
    open.waited = 0
    if not seen then return end
    ask(state, open, {})
    open.quiet = true -- not because of something the player pressed
end

return window

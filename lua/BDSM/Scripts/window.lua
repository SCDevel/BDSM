-- A mod's own settings page, which takes the place of the menu while it is open. The
-- mod runs apart from BDSM and describes the page; see BDSM/settings_page.lua.

local menu_side = require("menu_side")
local keys = require("keys")
local mods = require("mods")

local window = {}

window.STEP = 50 -- milliseconds
local PATIENCE = 60 -- steps until a mod counts as not answering
local REST = 10 -- steps between two drawings that the mod asks for

local number = 0 -- of the last question; never used twice

local function ask(open, question)
    number = number + 1
    open.quiet = nil
    question.number, question.drawing, question.tab = number, open.drawing, question.tab or open.tab
    open.waiting, open.waited, open.changes = number, 0, menu_side.page_changes(open.mod.id)
    menu_side.ask_page(open.mod.id, question)
end

-- Opens the page of a mod that is running.
function window.open(state, mod)
    state.window = { mod = mod, tabs = {}, to_start = true }
    ask(state.window, {})
end

function window.select(state, tab)
    state.window.to_start = true
    ask(state.window, { tab = tab })
end

-- Call when the menu is shown again: things may have changed meanwhile.
function window.refresh(state)
    if state.window then ask(state.window, {}) end
end

local function find_option(mod, key)
    for _, option in ipairs(mod.options) do
        if option.key == key then return option end
    end
end

-- Returns the rows of the menu for the open page. `option_row(option)` makes those of
-- options, `all_options(rows)` adds every option, `preset_rows()` makes those of presets.
function window.rows(state, option_row, all_options, preset_rows)
    local open = state.window
    local rows = { { title = true, label = open.mod.name .. "  " .. open.mod.version } }
    if open.failed then
        rows[2] = { text = "The mod's settings page is not responding. Its basic settings are shown instead. See data/ue4ss/UE4SS.log." }
        all_options(rows)
        return rows
    end
    if not open.rows then
        rows[2] = { text = "Loading...", dim = true }
        return rows
    end
    -- Other rows may depend on what a row of BDSM's own changes.
    local function redraw_after(row)
        for _, name in ipairs({ "press", "less", "more" }) do
            local run = row[name]
            row[name] = run and function(done)
                run(function(message)
                    done(message)
                    if state.window == open and not keys.is_choosing() then
                        open.note = message
                        ask(open, {})
                    end
                end)
            end
        end
    end
    for index, fields in ipairs(open.rows) do
        local function act(action)
            return function() ask(open, { row = index, action = action }) end
        end
        local row
        if fields.kind == "heading" then
            row = { heading = fields.label }
        elseif fields.kind == "text" then
            row = { text = fields.label, dim = fields.dim == "true" }
        elseif fields.kind == "presets" then
            for _, one in ipairs(preset_rows()) do
                redraw_after(one)
                for _, button in ipairs(one.buttons or {}) do redraw_after(button) end
                if one.label then one.child = nil end
                rows[#rows + 1] = one
            end
        elseif fields.kind == "option" then
            local option = find_option(open.mod, fields.label)
            row = option and option_row(option) or { text = "unknown option " .. tostring(fields.label) }
            redraw_after(row)
        else
            row = { label = fields.label or "", value = fields.value, button = fields.button }
            if fields.press then row.press = act("press") end
            if fields.change then row.less, row.more = act("less"), act("more") end
            if fields.ticked then row.ticked, row.active = fields.ticked == "true", fields.ticked == "true" end
        end
        if row then
            row.child = nil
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
    local open = state.window
    local dirty = save_changes(session, open)
    if not open then return end
    -- Drawing again replaces the text fields, so that waits until the player has typed.
    local seen = view()
    local typing = seen and seen:is_typing()
    dirty = dirty or open.dirty
    open.dirty = dirty
    if open.waiting then
        if typing and open.quiet then return end
        local answer = menu_side.page_answer(open.mod.id, open.waiting)
        open.waited = open.waited + 1
        if not answer and open.waited < PATIENCE then return end
        open.waiting, open.waited = nil, 0
        local message = answer and answer.message ~= "" and answer.message or open.note or ""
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
    if not dirty and menu_side.page_changes(open.mod.id) == open.changes then return end
    open.waited = 0
    if not seen then return end
    ask(open, {})
    open.quiet = true -- not because of something the player pressed
end

return window

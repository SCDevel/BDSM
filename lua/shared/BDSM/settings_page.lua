-- A mod's own window in the menu. See docs/api/settings-page.md.

local core = require("BDSM.core")
local options = require("BDSM.options")

local settings_page = {}

-- The menu asks for a page, the mod answers with its rows as text.
-- An answer has a line with the number of the question, the number of the drawing,
-- the shown tab and a message; then the tabs and the rows, each on a line with
-- fields such as "label=Speed".
local INTERVAL = 50 -- milliseconds

---What a mod's page can show. `draw` gets one and adds rows to it, from top to bottom.
---Texts that a `run` function returns are shown at the bottom of the menu.
---@class BDSM.Page
local Page = {}
Page.__index = Page

local function add(page, fields, actions)
    page.rows[#page.rows + 1], page.actions[#page.rows + 1] = fields, actions or {}
end

---Adds a tab on the left:
---    if page:tab("Weapons") then ... end
---@param name string
---@return boolean shown whether it is the one that is shown
function Page:tab(name)
    name = core.plain(name)
    self.tabs[#self.tabs + 1] = name
    local shown = name == self.wanted or self.wanted == "" and #self.tabs == 1
    if shown then self.shown = name end
    return shown
end

---A title above a group of rows.
---@param text string
function Page:heading(text) add(self, { kind = "heading", label = text }) end

---A paragraph.
---@param text string
---@param dim? boolean true for side notes
function Page:text(text, dim) add(self, { kind = "text", label = text, dim = dim }) end

---A line with a value on the right that can't be changed here.
---@param label string
---@param value string|number
function Page:value(label, value) add(self, { kind = "row", label = label, value = value }) end

---A line with a button.
---@param label string
---@param button string the text on it
---@param run fun(): string? called on the game thread when it is pressed
function Page:button(label, button, run)
    add(self, { kind = "row", label = label, button = button, press = true }, { press = run })
end

---A box to tick. For this, `number` and `choice`, your mod keeps the value itself; to have
---it saved, use an option.
---@param label string
---@param value boolean
---@param run fun(value: boolean): string? gets the new value
function Page:toggle(label, value, run)
    value = value == true
    add(self, { kind = "row", label = label, ticked = value, press = true }, { press = function() return run(not value) end })
end

---A number with - and +.
---@param label string
---@param value number
---@param limits { min?: number, max?: number, step?: number } `step` is 1 if left out
---@param run fun(value: number): string? gets the new value
function Page:number(label, value, limits, run)
    local function to(direction)
        return function()
            local new = value + direction * (limits.step or 1)
            new = math.max(limits.min or -math.huge, math.min(limits.max or math.huge, new))
            -- Rounded, so 1.2 doesn't become 1.2000000000000002.
            return run(tonumber(("%.9g"):format(new)) + 0.0)
        end
    end
    add(self, { kind = "row", label = label, value = ("%.6g"):format(value), change = true }, { less = to(-1), more = to(1) })
end

---One of several texts, with - and +.
---@param label string
---@param value string
---@param choices string[]
---@param run fun(value: string): string? gets the new value
function Page:choice(label, value, choices, run)
    local function to(direction)
        return function()
            local place = direction == 1 and 0 or 1
            for index, choice in ipairs(choices) do
                if choice == value then place = index end
            end
            return run(choices[(place - 1 + direction) % #choices + 1])
        end
    end
    add(self, { kind = "row", label = label, value = value, change = true }, { less = to(-1), more = to(1) })
end

---An option from mod.toml. BDSM shows and saves it.
---@param key string
function Page:option(key)
    for _, option in ipairs(self.options_of) do
        if option.key == key then return add(self, { kind = "option", label = key }) end
    end
    error("the mod has no option '" .. tostring(key) .. "'", 2)
end

---All options of a section in mod.toml.
---@param section? string without it, those that have no section
function Page:options(section)
    for _, option in ipairs(self.options_of) do
        if option.section == section then self:option(option.key) end
    end
end

---The presets of your mod, those that the player saved, and saving another one.
function Page:presets() add(self, { kind = "presets" }) end

local function to_line(fields)
    local list = {}
    for name, value in pairs(fields) do
        if value ~= nil then list[#list + 1] = name .. "=" .. core.plain(value) end
    end
    table.sort(list)
    return table.concat(list, "\t")
end

---Gives your mod its own window in the menu, behind the SETTINGS button. mod.toml needs
---`settings_page = true`.
---@param id string the id of your mod
---@param draw fun(page: BDSM.Page) adds what is shown. Called when the window opens and
---after each action, on the game thread.
---@return fun() refresh has it drawn again, for when something else changed
function settings_page.settings_page(id, draw)
    local mod = core.find_mod(id)
    if not mod.settings_page then error("mod.toml of '" .. id .. "' needs settings_page = true", 2) end
    local current, drawings, last = nil, 0, nil

    local function draw_page(wanted)
        local page = setmetatable({ tabs = {}, rows = {}, actions = {}, wanted = wanted, options_of = mod.options }, Page)
        draw(page)
        -- The tab may be gone.
        if #page.tabs > 0 and not page.shown and wanted ~= "" then return draw_page("") end
        return page
    end
    local function safely(what, run, ...)
        local ok, result = pcall(run, ...)
        if ok then return result end
        print(("[%s] %s: %s\n"):format(id, what, tostring(result)))
        return nil, true
    end

    LoopInGameThreadWithDelay(INTERVAL, function()
        local question = core.get(core.page_variable(id, "ask")) or ""
        if question == "" or question == last then return end
        last = question
        local number, drawing, row, action, tab = question:match("^(%d+)\t(%d+)\t(%d+)\t(%a*)\t(.*)$")
        if not number then return end
        local message, failed
        options.update()
        -- A press on an older drawing could mean another row by now.
        local actions = current and tonumber(drawing) == drawings and current.actions[tonumber(row)]
        if actions and actions[action] then
            message, failed = safely("settings page, " .. action, actions[action])
            options.update()
        end
        drawings = drawings + 1
        local page, broken = safely("settings page", draw_page, tab)
        if broken then
            page = { tabs = {}, rows = { { kind = "text", label = "This page could not be shown. See data/ue4ss/UE4SS.log." } }, actions = {} }
        end
        current = page
        if failed then message = "Action failed. See data/ue4ss/UE4SS.log." end
        local lines = { table.concat({ number, drawings, page.shown or "", type(message) == "string" and core.plain(message) or "" }, "\t") }
        for _, name in ipairs(page.tabs) do lines[#lines + 1] = to_line({ kind = "tab", label = name }) end
        for _, fields in ipairs(page.rows) do lines[#lines + 1] = to_line(fields) end
        core.set(core.page_variable(id, "answer"), table.concat(lines, "\n") .. "\n")
    end)

    local changes = 0
    return function()
        changes = changes + 1
        core.set(core.page_variable(id, "changed"), changes)
    end
end

return settings_page

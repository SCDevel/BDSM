-- What pages of mods in the menu are made of. See docs/api/settings-page.md and
-- docs/api/menu-page.md.
--
-- The menu runs apart from the mods: it asks for a page, and the mod answers with its
-- rows. Both are tables, passed on as texts:
--   question: `number`, and for a press the `drawing`, the `row` and the `action`; the
--             `tab` to show, and `inputs`, the texts that the player typed, by name
--   answer:   `number` of the question, `drawing`, the shown `tab`, a `message`, the
--             `tabs` and the `rows`

local core = require("BDSM.core")
local options = require("BDSM.options")
local mod_id = require("BDSM.mod_id")

local page = {}

local INTERVAL, PICTURE_INTERVAL = 50, 20 -- milliseconds

---What a mod's page can show. `draw` gets one and adds rows to it, from top to bottom.
---Texts that a `run` function returns are shown at the bottom of the menu.
---@class BDSM.Page
local Page = {}
Page.__index = Page

local function add(page, fields, actions)
    fields.child = page.in_group and fields.kind ~= "heading" and not fields.title or nil
    page.rows[#page.rows + 1], page.actions[#page.rows + 1] = fields, actions or {}
end

local function plain(text) return text ~= nil and core.plain(text) or nil end

-- The same, but keeps line breaks.
local function paragraph(text)
    return (tostring(text):gsub("%c", function(char) return char == "\n" and char or " " end))
end

---Adds a tab on the left:
---    if page:tab("Weapons") then ... end
---Only settings pages have tabs.
---@param name string
---@return boolean shown whether it is the one that is shown
function Page:tab(name)
    if not self.has_tabs then error("only settings pages have tabs", 2) end
    name = core.plain(name)
    self.tabs[#self.tabs + 1] = name
    local shown = name == self.wanted or self.wanted == "" and #self.tabs == 1
    if shown then self.shown = name end
    return shown
end

---A title above a group of rows.
---@param text string
function Page:heading(text)
    self.in_group = false
    add(self, { kind = "heading", label = plain(text) })
end

---The first line of a group that belongs together, marked in red. The rows below it are
---indented, up to the next group or heading.
---@param label string
---@param value? string|number
function Page:group(label, value)
    self.in_group = true
    add(self, { kind = "row", label = plain(label), value = plain(value), title = true })
end

---A paragraph.
---@param text string
---@param dim? boolean true for side notes
function Page:text(text, dim) add(self, { kind = "text", label = paragraph(text), dim = dim == true or nil }) end

---A line with a value on the right that can't be changed here.
---@param label string
---@param value? string|number
function Page:value(label, value) add(self, { kind = "row", label = plain(label), value = plain(value) }) end

---A line with a button.
---@param label string
---@param button string the text on it
---@param run fun(): string? called on the game thread when it is pressed
---@param value? string|number shown before the button
function Page:button(label, button, run, value)
    add(self, { kind = "row", label = plain(label), button = plain(button), value = plain(value), press = true }, { press = run })
end

---A text field. The page is drawn with what the player typed at the next press on any
---button, before that button does its work.
---@param name string tells the fields of a page apart
---@param label string
---@param hint? string shown while the field is empty
---@param secret? boolean true for passwords
---@return string text what the player typed so far
function Page:input(name, label, hint, secret)
    local text = self.inputs[name] or ""
    add(self, { kind = "row", label = plain(label), input = name, hint = plain(hint or ""), secret = secret == true or nil })
    return text
end

---An editable mod ID. While empty, it displays and returns an ID generated from another input.
---@param name string
---@param label string
---@param source string the name of the input containing the mod name
---@return string
function Page:id_input(name, label, source)
    local text = self:input(name, label, "Generated from name")
    self.rows[#self.rows].id_from = source
    return text ~= "" and text or mod_id.suggest(self.inputs[source] or "")
end

---A text that the player can select and copy with Ctrl+C.
---@param label string
---@param text string
function Page:copy(label, text) add(self, { kind = "row", label = plain(label), copy = plain(text) }) end

-- A PNG file, or a texture that is in the game, such as a render target.
local function source(fields, picture)
    if type(picture) == "string" then
        fields.file = picture
    elseif core.valid(picture) then
        fields.object = picture:GetFullName():match("%S+$")
    end
    return fields
end

---A grid of pictures with a name below each. Pressing one calls `run`. Pictures are squares:
---of a wider one, the left part is shown.
---@param items { label: string, picture?: string, marked?: boolean }[] `picture` is the
---path of a PNG file; `marked` ones stand out
---@param run fun(index: integer): string? gets the place in `items`
---@param size? number how wide a picture is; 160 if left out
function Page:tiles(items, run, size)
    local tiles, runs = {}, {}
    for index, item in ipairs(items) do
        tiles[index] = source({ label = plain(item.label), marked = item.marked == true or nil }, item.picture)
        runs["tile" .. index] = function() return run(index) end
    end
    add(self, { kind = "tiles", tiles = tiles, size = size or 160 }, runs)
end

---A large picture: the path of a PNG file, or a texture of the game.
---@param picture string|UObject
---@param width number
---@param height number
---@param update? fun(x: number, y: number) called many times a second while the player sees
---the picture, with how far the mouse was dragged across it. One per page.
function Page:picture(picture, width, height, update)
    self.update = update or self.update
    add(self, source({ kind = "picture", width = width, height = height, live = update ~= nil or nil }, picture))
end

---A bar that shows how much is done. It moves without drawing the page again. One per page.
---@param label string
---@param read fun(): number, string returns the part that is done, from 0 to 1, and a text
function Page:progress(label, read)
    self.moving = read
    add(self, { kind = "progress", label = plain(label) })
end

---A box to tick. For this, `number` and `choice`, your mod keeps the value itself; to have
---it saved, use an option.
---@param label string
---@param value boolean
---@param run fun(value: boolean): string? gets the new value
function Page:toggle(label, value, run)
    value = value == true
    add(self, { kind = "row", label = plain(label), ticked = value, press = true }, { press = function() return run(not value) end })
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
    add(self, { kind = "row", label = plain(label), value = ("%.6g"):format(value), change = true }, { less = to(-1), more = to(1) })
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
    add(self, { kind = "row", label = plain(label), value = plain(value), change = true }, { less = to(-1), more = to(1) })
end

---Several buttons on one line.
---@param label string
---@param buttons { text: string, run: fun(): string? }[]
---@param value? string|number
function Page:buttons(label, buttons, value)
    local texts, runs = {}, {}
    for index, button in ipairs(buttons) do texts[index], runs["button" .. index] = plain(button.text), button.run end
    add(self, { kind = "row", label = plain(label), value = plain(value), buttons = texts }, runs)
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

-- Answers the menu's questions about the page `key` of a mod. `draw(page)` adds the rows.
-- Returns a function that has the page drawn again, with a message if one is given.
function page.serve(key, mod, draw, has_tabs)
    local ASK, ANSWER, CHANGED, MOVED = core.page_variable(key, "ask"), core.page_variable(key, "answer"),
        core.page_variable(key, "changed"), core.page_variable(key, "progress")
    local PICTURE = core.page_variable(key, "picture")
    local following = false
    local current, drawings, last, inputs, note = nil, 0, nil, {}, nil

    local function draw_page(wanted)
        local new = setmetatable({ tabs = {}, rows = {}, actions = {}, wanted = wanted, options_of = mod.options,
            inputs = inputs, has_tabs = has_tabs }, Page)
        draw(new)
        -- The tab may be gone.
        if #new.tabs > 0 and not new.shown and wanted ~= "" then return draw_page("") end
        return new
    end
    local function safely(what, run, ...)
        local ok, result = pcall(run, ...)
        if ok then return result end
        print(("[%s] %s: %s\n"):format(mod.id, what, tostring(result)))
        return nil, true
    end

    -- Lets the page update its picture while the player sees it.
    local function follow()
        if following then return end
        following = true
        local last, last_x, last_y = nil, 0, 0
        LoopInGameThreadWithDelay(PICTURE_INTERVAL, function()
            local seen = core.unpack(core.get(PICTURE))
            if not seen or seen.count == last then return end
            local x, y = seen.x - last_x, seen.y - last_y
            local first = not last
            last, last_x, last_y = seen.count, seen.x, seen.y
            if first or not current or not current.update then return end
            local _, broken = safely("page, picture", current.update, x, y)
            if broken then current.update = nil end
        end)
    end

    -- Only the fields that the player sees are in a question. The others keep their texts,
    -- such as the search while one of its results is shown.
    local function remember(typed)
        for name, text in pairs(typed) do inputs[name] = text end
    end

    -- Returns what a press does, or nil, and a message if the player has to press again.
    local function pressed(question, typed)
        -- A press on an older drawing could mean another row by now.
        if not current or question.drawing ~= drawings then return end
        local row = current.rows[question.row]
        local same = true
        for name, text in pairs(typed) do same = same and (inputs[name] or "") == text end
        remember(typed)
        if not same then
            -- What the button does can depend on the new text.
            local new, broken = safely("page", draw_page, current.shown or "")
            if broken then return end
            current = new
            local now = new.rows[question.row]
            if not row or not now or now.label ~= row.label or now.button ~= row.button then
                return nil, "The page has changed. Press again."
            end
        end
        return (current.actions[question.row] or {})[question.action]
    end

    LoopInGameThreadWithDelay(INTERVAL, function()
        if current and current.moving then
            local moved, broken = safely("page, progress", function() return table.pack(current.moving()) end)
            if broken then
                current.moving = nil
            else
                core.set(MOVED, core.pack({ part = moved[1], text = core.plain(moved[2]) }))
            end
        end
        local waiting = core.get(ASK) or ""
        if waiting == "" or waiting == last then return end
        last = waiting
        local question = core.unpack(waiting)
        local message, failed
        options.update()
        local typed = question.inputs or {}
        local action, refused = pressed(question, typed)
        remember(typed)
        if action then
            message, failed = safely("page, " .. question.action, action)
            options.update()
        end
        message = message or refused
        drawings = drawings + 1
        local new, broken = safely("page", draw_page, question.tab or "")
        if broken then
            new = { tabs = {}, rows = { { kind = "text", label = "This page could not be shown. See data/ue4ss/UE4SS.log." } }, actions = {} }
        end
        current = new
        if new.update then follow() end
        if failed then message = "Action failed. See data/ue4ss/UE4SS.log." end
        if type(message) ~= "string" then message = note end
        note = nil
        core.set(ANSWER, core.pack({ number = question.number, drawing = drawings, tab = new.shown,
            message = message and paragraph(message), tabs = new.tabs, rows = new.rows }))
    end)

    local changes = 0
    return function(message)
        note = message or note
        changes = changes + 1
        core.set(CHANGED, changes)
    end
end

return page

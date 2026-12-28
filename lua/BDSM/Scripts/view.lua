-- Draws the menu's pages with the engine's own widgets. The same view is used
-- inside the tablet and on the screen.

local UEHelpers = require("UEHelpers")
local keys = require("keys")
local pages = require("pages")

local view = {}

-- A little darker than the top of the game's LOADOUT page (0.033).
local BACKGROUND = { R = 0.022, G = 0.022, B = 0.022, A = 1.0 }
local ROW = { R = 0.065, G = 0.065, B = 0.068, A = 1.0 }
local TITLE_ROW = { R = 0.115, G = 0.115, B = 0.12, A = 1.0 }
local SECTION_ROW = { R = 0.09, G = 0.09, B = 0.095, A = 1.0 }
local BUTTON = { R = 0.14, G = 0.14, B = 0.15, A = 1.0 }
local ACCENT = { R = 0.55, G = 0.02, B = 0.02, A = 1.0 }
local GREEN = { R = 0.03, G = 0.36, B = 0.06, A = 1.0 }
local GREY = { R = 0.09, G = 0.09, B = 0.095, A = 1.0 }
local WHITE = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }
local DIM = { R = 0.42, G = 0.42, B = 0.45, A = 1.0 }

local FILL = { SizeRule = 1, Value = 1.0 }
local FILL_SLOT, TOP, CENTER = 0, 1, 2
local PASS_THROUGH = 3 -- visible, but gets no clicks, and neither does what it holds
local TEXT_SIZE, TITLE_SIZE, CHILD_SIZE = 22, 26, 20
local INDENT, NESTED_INDENT = 56, 84

-- Buttons can only call engine functions, so each one calls this harmless
-- function on itself, and the hook below finds out which button it was.
local CLICKED = "InvalidateLayoutAndVolatility"
local handlers = {}
local cancel_button -- the only button that works while a key is being chosen

RegisterHook("/Script/UMG.Widget:" .. CLICKED, function(self)
    local address = self:get():GetAddress()
    local run = handlers[address]
    -- Later, because the action may remove the button that is being pressed.
    if run and (address == cancel_button or not keys.is_choosing()) then ExecuteInGameThreadWithDelay(1, run) end
end)

local created = 0
local function create(class, tree)
    created = created + 1
    local widget = StaticConstructObject(
        StaticFindObject("/Script/UMG." .. class), tree, FName("BDSM_" .. class .. "_" .. created))
    if not widget:IsValid() then error("could not create a " .. class) end
    return widget
end

local function margin(horizontal, vertical)
    return { Left = horizontal, Top = vertical, Right = horizontal, Bottom = vertical }
end

-- Keeps a mod and its settings together, and mods apart.
local function row_margin(row, first)
    return {
        Left = row.nested and NESTED_INDENT or row.child and INDENT or 0,
        Top = first and 4 or row.title and 30 or row.section and 8 or row.child and 2 or 4,
        Right = 0,
        Bottom = row.child and 2 or 4,
    }
end

local View = {}
View.__index = View

function View:text(content, size, color)
    local text = create("TextBlock", self.tree)
    text:SetText(FText(content))
    if self.font_source:IsValid() then text:SetFont(self.font_source.Font) end
    text.Font.Size = size or TEXT_SIZE
    text:SetColorAndOpacity({ SpecifiedColor = color or WHITE, ColorUseRule = 0 })
    return text
end

-- A button around a text or, with `fill`, around a widget as wide as the button.
function View:button(content, color, run, size, fill)
    local button = create("Button", self.tree)
    local slot = button:AddChild(type(content) == "string" and self:text(content, size) or content)
    if fill then slot:SetHorizontalAlignment(FILL_SLOT) end
    button:SetBackgroundColor(color)
    button.OnClicked:Add(button, FName(CLICKED))
    handlers[button:GetAddress()] = run
    return button
end

function View:bar(width, height, color)
    local bar = create("SizeBox", self.tree)
    bar:SetWidthOverride(width)
    if height then bar:SetHeightOverride(height) end
    local fill = create("Border", self.tree)
    fill:SetBrushColor(color)
    bar:SetContent(fill)
    return bar
end

-- Puts a bar into an overlay. Ticks and arrows are drawn from bars, because it
-- isn't known whether the game's font has them.
local function draw(overlay, bar, x, y, angle)
    local slot = overlay:AddChildToOverlay(bar)
    slot:SetHorizontalAlignment(CENTER)
    slot:SetVerticalAlignment(CENTER)
    bar:SetRenderTranslation({ X = x, Y = y })
    bar:SetRenderTransformAngle(angle)
end

-- A box to press, with or without a tick.
function View:check_box(ticked, active, run)
    local box = create("Overlay", self.tree)
    draw(box, self:bar(30.0, 30.0, active and GREEN or GREY), 0.0, 0.0, 0.0)
    if ticked then
        draw(box, self:bar(12.0, 4.0, WHITE), -6.0, 4.0, 45.0)
        draw(box, self:bar(22.0, 4.0, WHITE), 3.0, 0.0, -49.4)
    end
    return self:button(box, DIM, run)
end

-- An arrow that points down when open, and to the right when closed.
function View:arrow(open)
    local box = create("SizeBox", self.tree)
    box:SetWidthOverride(22.0)
    box:SetHeightOverride(22.0)
    local arrow = create("Overlay", self.tree)
    box:SetContent(arrow)
    local x, y = open and 3.5 or 0.0, open and 0.0 or 3.5
    draw(arrow, self:bar(12.0, 3.0, WHITE), -x, -y, 45.0)
    draw(arrow, self:bar(12.0, 3.0, WHITE), x, y, -45.0)
    return box
end

-- An arrow and a text next to each other. The text takes the free space.
function View:arrow_label(content, size, open)
    local line = create("HorizontalBox", self.tree)
    local slot = line:AddChildToHorizontalBox(self:arrow(open))
    slot:SetVerticalAlignment(CENTER)
    slot:SetPadding(margin(8, 4))
    slot = line:AddChildToHorizontalBox(self:text(content, size))
    slot:SetVerticalAlignment(CENTER)
    slot:SetPadding({ Left = 0, Top = 0, Right = 8, Bottom = 0 })
    slot:SetSize(FILL)
    return line
end

-- Runs a row's action when its button is pressed.
function View:action(run)
    return function()
        if not self:is_valid() then return end
        self:read_inputs()
        local ok, problem = pcall(run, function(message)
            if self:is_valid() then self:show(message) end
        end)
        if not ok then
            print("[BDSM] menu: " .. tostring(problem) .. "\n")
            self:show("That failed; see data/ue4ss/UE4SS.log")
        end
    end
end

function View:input(row)
    local box = create("SizeBox", self.tree)
    box:SetWidthOverride(420.0)
    local input = create("EditableTextBox", self.tree)
    input:SetText(FText(self.state[row.input] or ""))
    input:SetHintText(FText(row.hint or ""))
    box:SetContent(input)
    self.inputs[row.input] = input
    return box
end

-- Remembers what was typed, because redrawing replaces the text fields.
function View:read_inputs()
    for name, input in pairs(self.inputs) do
        if input:IsValid() then self.state[name] = input:GetText():ToString() end
    end
end

function View:is_typing()
    for _, input in pairs(self.inputs) do
        if input:IsValid() and (input:HasKeyboardFocus() or input:HasFocusedDescendants()) then return true end
    end
    return false
end

function View:row(row, first)
    if row.heading then return self:text((first and "" or "\n") .. row.heading, TEXT_SIZE, ACCENT) end
    if row.text then
        local text = self:text(row.text, row.child and CHILD_SIZE or TEXT_SIZE, row.dim and DIM or WHITE)
        text:SetAutoWrapText(true)
        return text
    end
    if row.section then
        local button = self:button(
            self:arrow_label(row.section, TEXT_SIZE, row.open), SECTION_ROW, self:action(row.press), nil, true)
        self.row_buttons[#self.row_buttons + 1] = button:GetAddress()
        return button
    end
    local size = row.title and TITLE_SIZE or row.child and CHILD_SIZE or TEXT_SIZE
    local border = create("Border", self.tree)
    border:SetBrushColor(row.title and TITLE_ROW or ROW)
    border:SetPadding(margin(16, row.child and 4 or 8))
    local line = create("HorizontalBox", self.tree)
    border:SetContent(line)
    local function add(widget)
        local slot = line:AddChildToHorizontalBox(widget)
        slot:SetVerticalAlignment(CENTER)
        slot:SetPadding(margin(6, 0))
        return slot
    end
    local function add_pressable(button)
        self.row_buttons[#self.row_buttons + 1] = button:GetAddress()
        add(button)
        return button
    end
    local function add_button(content, run)
        return add_pressable(self:button("  " .. content .. "  ", BUTTON, self:action(run), size))
    end
    add(self:text(row.label, size)):SetSize(FILL)
    if row.unfold then
        add_pressable(self:button(
            self:arrow_label("SETTINGS", CHILD_SIZE, row.open), BUTTON, self:action(row.unfold), nil, true))
    end
    if row.input then add(self:input(row)) end
    if row.less then add_button("-", row.less) end
    if row.value and (row.button or row.ticked ~= nil or not row.press) then add(self:text(row.value, size)) end
    if row.ticked ~= nil then
        add_pressable(self:check_box(row.ticked, row.active, self:action(row.press)))
    elseif row.press then
        local button = add_button(row.button or row.value, row.press)
        if row.cancel then cancel_button = button:GetAddress() end
    end
    if row.more then add_button("+", row.more) end
    if not row.title then return border end

    -- A red bar on the left marks the start of a mod.
    local marked = create("HorizontalBox", self.tree)
    marked:AddChildToHorizontalBox(self:bar(8.0, nil, ACCENT))
    marked:AddChildToHorizontalBox(border):SetSize(FILL)
    return marked
end

-- Redraws the current page, with a message below it.
function View:show(message)
    for _, address in ipairs(self.row_buttons) do handlers[address] = nil end
    self.row_buttons = {}
    self:read_inputs()
    -- Set when something elsewhere needs the player on a certain page.
    for index, page in ipairs(pages.list) do
        if page.title == self.state.open_page then self.page, self.state.open_page = index, nil end
    end
    self.inputs = {}
    for index, button in ipairs(self.tabs) do
        button:SetBackgroundColor(index == self.page and ACCENT or BUTTON)
    end
    local offset = self.content:GetScrollOffset()
    cancel_button = nil
    self.content:ClearChildren()
    for index, row in ipairs(pages.list[self.page].rows(self.session, self.state, self.place)) do
        self.content:AddChild(self:row(row, index == 1)):SetPadding(row_margin(row, index == 1))
    end
    self.content:SetScrollOffset(offset)
    self.message:SetText(FText(message or ""))
end

function View:select(page)
    self.page = page
    self:show()
    self.content:ScrollToStart()
end

function View:is_valid()
    return self.widget:IsValid() and self.content:IsValid()
end

-- Forgets the buttons of a view that is no longer used.
function View:drop()
    for _, address in ipairs(self.row_buttons) do handlers[address] = nil end
    for _, address in ipairs(self.tab_buttons) do handlers[address] = nil end
end

local function new_widget()
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local widget = library:Create(
        UEHelpers.GetWorld(), StaticFindObject("/Script/UMG.UserWidget"), UEHelpers.GetPlayerController())
    if not widget:IsValid() then error("could not create a widget") end
    if not widget.WidgetTree:IsValid() then widget.WidgetTree = create("WidgetTree", widget) end
    return widget
end

-- Shows a text at the top of the screen. Clicks and keys pass through it.
function view.toast(text, font_source)
    local widget = new_widget()
    local self = setmetatable({ tree = widget.WidgetTree, font_source = font_source }, View)
    local whole = create("Overlay", self.tree)
    self.tree.RootWidget = whole
    local box = create("Border", self.tree)
    box:SetBrushColor(BACKGROUND)
    box:SetPadding(margin(28, 14))
    local width = create("SizeBox", self.tree)
    width:SetMaxDesiredWidth(1200.0)
    box:SetContent(width)
    local content = self:text(text)
    content:SetAutoWrapText(true)
    width:SetContent(content)
    local slot = whole:AddChildToOverlay(box)
    slot:SetHorizontalAlignment(CENTER)
    slot:SetVerticalAlignment(TOP)
    slot:SetPadding(margin(0, 60))
    widget:SetVisibility(PASS_THROUGH)
    widget:AddToViewport(900)
    return widget
end

-- Builds the view. `place` is "tablet" or "screen", `font_source` is a text of
-- the game whose font is used, and `close`, if given, adds a button for that.
function view.create(session, state, place, font_source, close)
    local widget = new_widget()
    local self = setmetatable({
        widget = widget,
        tree = widget.WidgetTree,
        session = session,
        state = state,
        place = place,
        inputs = {},
        font_source = font_source,
        page = 1,
        tabs = {},
        tab_buttons = {},
        row_buttons = {},
    }, View)

    local background = create("Border", self.tree)
    background:SetBrushColor(BACKGROUND)
    -- In the tablet, this lines up with the game's LOADOUT page.
    background:SetPadding(place == "tablet" and { Left = 50, Top = 10, Right = 50, Bottom = 30 } or margin(40, 30))
    self.tree.RootWidget = background
    local columns = create("HorizontalBox", self.tree)
    background:SetContent(columns)

    local left = create("SizeBox", self.tree)
    left:SetWidthOverride(300.0)
    columns:AddChildToHorizontalBox(left)
    local navigation = create("VerticalBox", self.tree)
    left:SetContent(navigation)
    local function add_tab(title, run)
        local button = self:button(title, BUTTON, run)
        self.tab_buttons[#self.tab_buttons + 1] = button:GetAddress()
        navigation:AddChildToVerticalBox(button):SetPadding(margin(0, 4))
        return button
    end
    for index, page in ipairs(pages.list) do
        self.tabs[index] = add_tab(page.title, function()
            if self:is_valid() then self:select(index) end
        end)
    end
    if close then add_tab("CLOSE", close) end

    local right = create("VerticalBox", self.tree)
    local slot = columns:AddChildToHorizontalBox(right)
    slot:SetSize(FILL)
    slot:SetPadding({ Left = 40, Top = 0, Right = 0, Bottom = 0 })
    self.content = create("ScrollBox", self.tree)
    right:AddChildToVerticalBox(self.content):SetSize(FILL)
    self.message = self:text("", TEXT_SIZE, WHITE)
    self.message:SetAutoWrapText(true)
    right:AddChildToVerticalBox(self.message)

    self:show()
    return self
end

return view

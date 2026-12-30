-- Draws the menu's pages with the engine's own widgets. The same view is used
-- inside the tablet and on the screen.

local UEHelpers = require("UEHelpers")
local downloads = require("downloads")
local keys = require("keys")
local mod_id = require("BDSM.mod_id")
local pages = require("pages")
local window = require("window")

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
local FIELD = {
    Normal = { R = 0.02, G = 0.02, B = 0.02, A = 1.0 },
    Hovered = { R = 0.035, G = 0.035, B = 0.035, A = 1.0 },
    Focused = { R = 0.005, G = 0.005, B = 0.005, A = 1.0 },
    ReadOnly = { R = 0.03, G = 0.03, B = 0.03, A = 1.0 },
}
local DIVIDER = { R = 0.16, G = 0.16, B = 0.17, A = 1.0 }
local DIM = { R = 0.42, G = 0.42, B = 0.45, A = 1.0 }

local FILL = { SizeRule = 1, Value = 1.0 }
local FILL_SLOT, TOP, LEFT, CENTER = 0, 1, 1, 2
local PASS_THROUGH = 3 -- visible, but gets no clicks, and neither does what it holds
local TEXT_SIZE, TITLE_SIZE, CHILD_SIZE = 22, 26, 20
local INDENT, NESTED_INDENT = 56, 84
local PROGRESS_WIDTH = 800.0
local CLIP = 1 -- to its own edges
local ANYWHERE = 1 -- lines may break inside of words
local TILE_TEXT, TILE_LINES = 13, 46.0 -- two lines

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
        Left = (row.nested and NESTED_INDENT or row.child and INDENT or 0) + (row.member and INDENT or 0),
        Top = first and 4 or row.title and (row.member and 12 or 24) or row.heading and 16 or row.section and 12 or row.child and 2 or 4,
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
        if self.stop_typing then self.stop_typing() end
        self:read_inputs()
        local ok, problem = pcall(run, function(message)
            if self:is_valid() then
                self:show(message)
            elseif self.state.redraw then
                -- The menu was closed meanwhile, and may be open again.
                self.state.redraw(message)
            end
        end)
        if not ok then
            print("[BDSM] menu: " .. tostring(problem) .. "\n")
            self:show("Action failed. See data/ue4ss/UE4SS.log.")
        end
    end
end

function View:text_field(text, hint, width, secret)
    local box = create("SizeBox", self.tree)
    box:SetWidthOverride(width)
    local input = create("EditableTextBox", self.tree)
    input:SetText(FText(text))
    input:SetHintText(FText(hint))
    input.IsPassword = secret == true
    -- The game's style writes in light grey on white. A style only counts before the
    -- field is shown. The hint gets a dimmed form of the same colour.
    local style = input.WidgetStyle
    if style then
        for _, name in ipairs({ "ForegroundColor", "FocusedForegroundColor", "ReadOnlyForegroundColor" }) do
            style[name].SpecifiedColor, style[name].ColorUseRule = WHITE, 0
        end
        style.TextStyle.ColorAndOpacity.SpecifiedColor, style.TextStyle.ColorAndOpacity.ColorUseRule = WHITE, 0
        for name, color in pairs(FIELD) do
            local brush = style["BackgroundImage" .. name]
            brush.TintColor.SpecifiedColor, brush.TintColor.ColorUseRule = color, 0
        end
    end
    box:SetContent(input)
    return box, input
end

function View:input(row)
    local text = self.state[row.input] or ""
    local box, input = self:text_field(text, row.hint or "", 420.0, row.secret)
    self.inputs[row.input], self.typed[row.input] = input, text
    self.text_fields[row.input] = input
    if row.id_from then
        self.suggestions[#self.suggestions + 1] = { input = input, from = row.id_from, hint = row.hint or "" }
    end
    return box
end

-- Remembers what was typed, because redrawing replaces the text fields. Only what is new
-- to the field, so that actions can change or empty it.
function View:read_inputs()
    for name, input in pairs(self.inputs) do
        local text = input:IsValid() and input:GetText():ToString()
        if text and text ~= self.typed[name] then self.state[name], self.typed[name] = text, text end
    end
end

-- Pictures from files, by path. The engine forgets those that nothing shows anymore.
local textures = {}

local function find_texture(picture)
    if picture.object then return StaticFindObject(picture.object) end
    if not picture.file then return nil end
    local known = textures[picture.file]
    if known and known:IsValid() then return known end
    local file = io.open(picture.file, "rb")
    if not file then return nil end
    file:close()
    local library = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    textures[picture.file] = library:ImportFileAsTexture2D(UEHelpers.GetWorld(), picture.file)
    return textures[picture.file]
end

-- A picture as high as its place. What is wider is cut off on the right.
function View:picture(picture, width, height)
    local place = create("SizeBox", self.tree)
    place:SetWidthOverride(width)
    place:SetHeightOverride(height)
    local canvas = create("CanvasPanel", self.tree)
    canvas:SetClipping(CLIP)
    place:SetContent(canvas)
    local texture = find_texture(picture)
    local image = create("Image", self.tree)
    local wide = width
    if texture and texture:IsValid() then
        image:SetBrushResourceObject(texture)
        if picture.file then wide = height * texture:Blueprint_GetSizeX() / texture:Blueprint_GetSizeY() end
    else
        image:SetColorAndOpacity(BACKGROUND)
    end
    canvas:AddChildToCanvas(image):SetSize({ X = wide, Y = height })
    return place
end

function View:tiles(row)
    local whole = create("WrapBox", self.tree)
    whole:SetInnerSlotPadding({ X = 8.0, Y = 8.0 })
    for _, tile in ipairs(row.tiles) do
        local lines = create("VerticalBox", self.tree)
        lines:AddChildToVerticalBox(self:picture(tile, row.size, row.size))
        local width = create("SizeBox", self.tree)
        width:SetWidthOverride(row.size - 4.0)
        width:SetClipping(CLIP)
        local text = self:text(tile.label, TILE_TEXT)
        width:SetHeightOverride(TILE_LINES)
        text:SetAutoWrapText(true)
        text.WrappingPolicy = ANYWHERE
        width:SetContent(text)
        lines:AddChildToVerticalBox(width):SetPadding(margin(2, 4))
        local button = self:button(lines, tile.marked and ACCENT or BUTTON, self:action(tile.press))
        self.row_buttons[#self.row_buttons + 1] = button:GetAddress()
        whole:AddChildToWrapBox(button)
    end
    return whole
end

-- A large picture. With `follow`, the mod draws it, and the player can drag it.
function View:large_picture(row)
    local picture = self:picture(row.picture, row.picture.width, row.picture.height)
    if not row.follow then return picture end
    local button = self:button(picture, BUTTON, function() end)
    self.row_buttons[#self.row_buttons + 1] = button:GetAddress()
    self.live, self.state.live_picture = { button = button, follow = row.follow }, true
    local line = create("HorizontalBox", self.tree) -- or the button would be as wide as the page
    line:AddChildToHorizontalBox(button)
    return line
end

-- Call many times a second while the menu is shown and `state.live_picture` is set.
function View:follow()
    local live = self.live
    if not live or not live.button:IsValid() then return end
    local x, y, at = 0, 0, nil
    if live.button:IsPressed() then
        at = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"):GetMousePositionOnViewport(UEHelpers.GetWorld())
        at = { X = at.X, Y = at.Y }
        if live.at then x, y = at.X - live.at.X, at.Y - live.at.Y end
    end
    live.at = at
    live.follow(x, y)
end

-- A text with a bar below it, which `tick` moves without drawing the page again.
function View:progress(row)
    local border = create("Border", self.tree)
    border:SetBrushColor(ROW)
    border:SetPadding(margin(16, 12))
    local lines = create("VerticalBox", self.tree)
    border:SetContent(lines)
    lines:AddChildToVerticalBox(self:text(row.label))
    local whole = create("Overlay", self.tree)
    local slot = lines:AddChildToVerticalBox(whole)
    slot:SetHorizontalAlignment(LEFT)
    slot:SetPadding(margin(0, 10))
    whole:AddChildToOverlay(self:bar(PROGRESS_WIDTH, 16.0, BUTTON)):SetHorizontalAlignment(LEFT)
    local filled = self:bar(0.0, 16.0, GREEN)
    whole:AddChildToOverlay(filled):SetHorizontalAlignment(LEFT)
    local text = self:text("", CHILD_SIZE)
    lines:AddChildToVerticalBox(text)
    self.moving = { read = row.progress, filled = filled, text = text }
    self:tick()
    return border
end

-- Call regularly while the menu is shown.
function View:update_suggestions()
    for _, suggestion in ipairs(self.suggestions) do
        local source = self.inputs[suggestion.from]
        if source and source:IsValid() and suggestion.input:IsValid() then
            local id = mod_id.suggest(source:GetText():ToString())
            local hint = id ~= "" and id or suggestion.hint
            if hint ~= suggestion.shown then
                suggestion.input:SetHintText(FText(hint))
                suggestion.shown = hint
            end
        end
    end
end

-- The tablet's pointer selects a field for another user than the one with the keyboard.
function View:clicked_input()
    for _, input in pairs(self.text_fields) do
        if input:IsValid() and not input:HasKeyboardFocus() and input:HasFocusedDescendants() then return input end
    end
end

function View:hovered_input()
    for _, input in pairs(self.text_fields) do
        if input:IsValid() and input:IsHovered() then return input end
    end
end

function View:keyboard_input()
    for _, input in pairs(self.text_fields) do
        if input:IsValid() and input:HasKeyboardFocus() then return input end
    end
end

function View:tick()
    self:update_suggestions()
    local moving = self.moving
    if not moving or not moving.filled:IsValid() then return end
    local part, text = moving.read()
    if text == moving.shown and part == moving.part then return end
    moving.shown, moving.part = text, part
    moving.filled:SetWidthOverride(PROGRESS_WIDTH * part)
    moving.text:SetText(FText(text))
end

function View:is_typing()
    if self.hold_input then return true end
    for _, input in pairs(self.text_fields) do
        if input:IsValid() and (input:HasKeyboardFocus() or input:HasFocusedDescendants()) then return true end
    end
    return false
end

function View:divider()
    local line = create("SizeBox", self.tree)
    line:SetHeightOverride(1.0)
    local fill = create("Border", self.tree)
    fill:SetBrushColor(DIVIDER)
    line:SetContent(fill)
    return line
end

function View:row(row)
    if row.heading then
        local heading = create("VerticalBox", self.tree)
        heading:AddChildToVerticalBox(self:text(row.heading, TEXT_SIZE))
        heading:AddChildToVerticalBox(self:divider()):SetPadding(margin(0, 4))
        return heading
    end
    if row.text then
        local text = self:text(row.text, row.child and CHILD_SIZE or TEXT_SIZE, row.dim and DIM or WHITE)
        text:SetAutoWrapText(true)
        return text
    end
    if row.progress then return self:progress(row) end
    if row.tiles then return self:tiles(row) end
    if row.picture then return self:large_picture(row) end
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
            self:arrow_label(row.unfold_label or "SETTINGS", CHILD_SIZE, row.open), BUTTON, self:action(row.unfold), nil, true))
    end
    if row.input then add(self:input(row)) end
    if row.copy then
        local box, field = self:text_field(row.copy, "", 900.0)
        field:SetIsReadOnly(true)
        field.SelectAllTextWhenFocused = true
        self.text_fields[field:GetAddress()] = field
        add(box)
    end
    if row.less then add_button("-", row.less) end
    if row.value and (row.button or row.ticked ~= nil or not row.press) then add(self:text(row.value, size)) end
    if row.ticked ~= nil then
        add_pressable(self:check_box(row.ticked, row.active, self:action(row.press)))
    elseif row.press then
        local button = add_button(row.button or row.value, row.press)
        if row.cancel then cancel_button = button:GetAddress() end
    end
    if row.more then add_button("+", row.more) end
    for _, button in ipairs(row.buttons or {}) do add_button(button.text, button.press) end
    if not row.title then return border end

    -- A red bar on the left marks the start of a mod.
    local marked = create("HorizontalBox", self.tree)
    marked:AddChildToHorizontalBox(self:bar(8.0, nil, ACCENT))
    marked:AddChildToHorizontalBox(border):SetSize(FILL)
    return marked
end

-- Fills the left side: the menu's pages, or the way back and the tabs of a mod's own
-- page.
function View:navigate()
    local open = self.state.window
    local titles = {}
    if open then
        titles = open.tabs
    else
        for index, page in ipairs(self.pages) do titles[index] = page.title end
    end
    local shown = (open and open.mod.id or "") .. "\n" .. table.concat(titles, "\n")
    if shown ~= self.navigated then
        self.navigated = shown
        for _, address in ipairs(self.tab_buttons) do handlers[address] = nil end
        self.tabs, self.tab_buttons = {}, {}
        self.navigation:ClearChildren()
        local function add_tab(title, run)
            local button = self:button(title, BUTTON, function()
                if self:is_valid() then
                    if self.stop_typing then self.stop_typing() end
                    run()
                end
            end)
            self.tab_buttons[#self.tab_buttons + 1] = button:GetAddress()
            self.navigation:AddChildToVerticalBox(button):SetPadding(margin(0, 4))
            return button
        end
        if open then
            add_tab("< BACK", function()
                self.state.window = nil
                self:show()
            end)
            self.navigation:AddChildToVerticalBox(self:divider()):SetPadding(margin(0, 8))
        end
        for index, title in ipairs(titles) do
            self.tabs[index] = add_tab(title, function()
                if open then window.select(self.state, title) else self:select(title) end
            end)
        end
        if self.close then
            self.navigation:AddChildToVerticalBox(self:divider()):SetPadding(margin(0, 8))
            add_tab("CLOSE", self.close)
        end
    end
    for index, button in ipairs(self.tabs) do
        local current = titles[index] == self.page
        if open then current = titles[index] == open.tab end
        button:SetBackgroundColor(current and ACCENT or BUTTON)
    end
end

-- Finds the page to show, by its title. The first one if there is none with that title.
function View:find_page()
    local state = self.state
    self.pages = pages.list(self.session)
    -- Set when something elsewhere needs the player on a certain page.
    if state.open_page then
        self.page, state.open_page, state.window = state.open_page, nil, nil
    end
    local found = self.pages[1]
    for _, page in ipairs(self.pages) do
        if page.title == self.page then found = page break end
    end
    self.page = found.title
    return found
end

-- Redraws the current page, with a message below it.
function View:show(message)
    if self.hold_input then
        self.pending_draw = true
        self.pending_message = message or self.pending_message
        return
    end
    for _, address in ipairs(self.row_buttons) do handlers[address] = nil end
    self.row_buttons = {}
    self:read_inputs()
    local state = self.state
    local page = self:find_page()
    window.show_page(state, page.key and page or nil, page.mod)
    self.inputs, self.text_fields, self.typed, self.suggestions, self.moving = {}, {}, {}, {}, nil
    self.live, state.live_picture = nil, nil
    self:navigate()
    local open = state.window
    local offset = self.content:GetScrollOffset()
    if open then
        open.page = self.page -- where BACK leads, also from another place
        if open.to_start then offset = 0.0 end
        open.to_start = open.to_start and open.waiting ~= nil
    end
    local rows
    if not open and state.download and (page.title == "MODS" or page.title == state.download_page) then
        rows = downloads.rows(self.session, state)
    elseif open or page.key then
        rows = pages.of_mod(state)
    else
        rows = page.rows(self.session, state, self.place)
    end
    cancel_button = nil
    self.content:ClearChildren()
    for index, row in ipairs(rows) do
        self.content:AddChild(self:row(row)):SetPadding(row_margin(row, index == 1))
    end
    self:update_suggestions()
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
        text_fields = {},
        typed = {},
        suggestions = {},
        font_source = font_source,
        page = state.window and state.window.page or nil,
        pages = {},
        tabs = {},
        tab_buttons = {},
        row_buttons = {},
        close = close,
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
    self.navigation = create("VerticalBox", self.tree)
    left:SetContent(self.navigation)

    local right = create("VerticalBox", self.tree)
    local slot = columns:AddChildToHorizontalBox(right)
    slot:SetSize(FILL)
    slot:SetPadding({ Left = 40, Top = 0, Right = 0, Bottom = 0 })
    right:AddChildToVerticalBox(self:divider()):SetPadding(margin(0, 5))
    self.content = create("ScrollBox", self.tree)
    right:AddChildToVerticalBox(self.content):SetSize(FILL)
    self.message = self:text("", TEXT_SIZE, WHITE)
    self.message:SetAutoWrapText(true)
    right:AddChildToVerticalBox(self.message)

    self:show()
    return self
end

return view

-- A mod's own settings page: the mod's side, the menu's side and the drawing, with
-- stand-ins for the game. Run from the repository: lua tests/lua/window.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
local real_print, log = print, {}
function print(text) log[#log + 1] = text end

local shared, loops, later, click = {}, {}, {}, nil
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
function LoopInGameThreadWithDelay(_, run) loops[#loops + 1] = run end
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
function RegisterHook(_, run) click = run end
function FName(text) return text end
function FText(text) return text end

-- Widgets that remember their text and what they hold.
local widget_methods = {}
local function widget(class)
    local self = { class = class, children = {}, valid = true, Font = {} }
    self.OnClicked = { Add = function() end }
    return setmetatable(self, { __index = function(_, name)
        return widget_methods[name] or name:find("^Set") and function() end or nil
    end })
end
function widget_methods:SetKeyboardFocus() self.focus = true end
function widget_methods:HasKeyboardFocus() return self.focus == true end
function widget_methods:HasFocusedDescendants() return self.focus == true or self.pointer_focus == true end
function widget_methods:IsHovered() return self.hovered == true end
function widget_methods:IsValid() return self.valid end
function widget_methods:GetAddress() return self end
function widget_methods:SetText(text) self.text = text end
function widget_methods:SetHintText(hint) self.hint = hint end
function widget_methods:GetText() return { ToString = function() return self.text or "" end } end
function widget_methods:ClearChildren() self.children = {} end
function widget_methods:GetScrollOffset() return self.offset or 0.0 end
function widget_methods:SetScrollOffset(offset) self.offset = offset end
function widget_methods:ScrollToStart() self.offset = 0.0 end
function widget_methods:SetBackgroundColor(color) self.color = color end
for _, name in ipairs({ "AddChild", "AddChildToHorizontalBox", "AddChildToVerticalBox", "AddChildToOverlay", "AddChildToWrapBox", "AddChildToCanvas" }) do
    widget_methods[name] = function(self, child)
        self.children[#self.children + 1] = child
        return widget("Slot")
    end
end
function widget_methods:SetContent(child) self.children = { child } end
function StaticConstructObject(class) return widget(class) end
function StaticFindObject(path)
    if path:find("WidgetBlueprintLibrary", 1, true) then
        return { Create = function()
            local new = widget("UserWidget")
            new.WidgetTree = widget("WidgetTree")
            return new
        end }
    end
    return path:match("[^.]+$")
end
package.loaded.UEHelpers = { GetWorld = function() end, GetPlayerController = function() return nil end }

local choosing = false
package.loaded.keys = {
    is_choosing = function() return choosing end, display = function(name) return name end,
    cancel = function() end, capture = function() choosing = true end,
}
local saved = {}
package.loaded["BDSM.launcher"] = { send = function(request, done)
    saved[#saved + 1] = request.id .. "." .. request.key .. "=" .. tostring(request.value)
    done(true, "saved")
end }

local function options()
    return {
        { key = "speed", name = "Speed", type = "number", min = 0.0, max = 2.0, step = 0.5, value = 1.0 },
        { key = "loud", name = "Loud", type = "toggle", value = false, section = "Sound" },
        { key = "tone", name = "Tone", type = "choice", choices = { "low", "high" }, value = "low", section = "Sound" },
        { key = "wave", name = "Wave", type = "key", value = "G" },
    }
end
local BDSM = require("BDSM")
local function described()
    return { mods = { { id = "hud", options = options(), settings_page = true }, { id = "old", options = {} } } }
end
require("BDSM.core").session = described
local window, pages, view = require("window"), require("pages"), require("view")

-- The mod.
local current = BDSM.options("hud")
local count, level, pet, broken, seen_speed = 0, 1, "cat", false, nil
local more_tabs = true
local refresh = BDSM.settings_page("hud", function(page)
    if broken then error("oh no") end
    if page:tab("Main") then
        seen_speed = current.speed
        page:heading("Things\nand\tmore")
        page:text("Speed is a=b " .. current.speed, true)
        page:option("speed")
        page:value("Pressed", count)
        page:button("Count", "PRESS", function()
            count = count + 1
            return "Pressed " .. count .. " times"
        end)
        page:toggle("Enough", count > 1, function(on) count = on and 5 or 0 end)
        page:number("Level", level, { min = 0, max = 1.2, step = 0.1 }, function(new) level = new end)
        page:choice("Pet", pet, { "cat", "dog", "owl" }, function(new) pet = new end)
        page:button("Preset", "FAST", function()
            BDSM.set_option("hud", "speed", 2)
            BDSM.set_option("hud", "tone", "high")
        end)
        page:button("Bad", "BREAK", function() error("broken button") end)
    end
    if page:tab("Presets") then page:presets() end
    if more_tabs and page:tab("Sound") then page:options("Sound") end
end)
same(pcall(BDSM.settings_page, "old", function() end), false)
same(pcall(BDSM.settings_page, "nope", function() end), false)
for _, wrong in ipairs({ { "speed", 3 }, { "speed", 0 / 0 }, { "speed", "1" }, { "loud", 1 }, { "tone", "x" }, { "wave", "F" }, { "no", 1 } }) do
    same(pcall(BDSM.set_option, "hud", wrong[1], wrong[2]), false)
end
same(shared["bdsm:changes"], nil)

-- The menu.
local mod = { id = "hud", name = "HUD", version = "1.0", hash = "a", status = "on", running = true, settings_page = true,
    options = options() }
local session = { mods = { mod }, broken = {}, backups = {}, console_key = "F10", menu_key = "F7" }
local state = { in_lobby = true }
session.allowed_hosts = {}
local closed = 0
local menu = view.create(session, state, "screen", widget("Text"), function() closed = closed + 1 end)
local visible, drawn = true, 0
local show = menu.show
function menu:show(message)
    drawn = drawn + 1
    show(self, message)
end
local mod_answers = true
local function steps(number)
    for _ = 1, number or 3 do
        if mod_answers then for _, run in ipairs(loops) do run() end end
        window.step(session, state, function() return visible and menu or nil end)
    end
end
local function texts(from, list)
    list = list or {}
    if from.text then list[#list + 1] = from.text end
    for _, child in ipairs(from.children) do texts(child, list) end
    return list
end
local function find(from, text)
    for _, one in ipairs(texts(from)) do
        if one:find(text, 1, true) then return true end
    end
    return false
end
-- Presses the button with this text, in the line with that label.
local function press(text, label)
    local function look(from, inside)
        inside = inside or not label or from.class == "HorizontalBox" and from.children[1] and from.children[1].text == label
        if inside and from.class == "Button" and find(from, text) then return from end
        for _, child in ipairs(from.children) do
            local found = look(child, inside)
            if found then return found end
        end
    end
    local button = look(menu.navigation) or look(menu.content)
    if not button then error("no button " .. text .. " " .. tostring(label), 2) end
    click({ get = function() return button end })
    local list = later
    later = {}
    for _, run in ipairs(list) do run() end
end
local function shows(text)
    if not find(menu.content, text) then
        error("not shown: " .. text .. "\n" .. table.concat(texts(menu.content), " | "), 2)
    end
end

pages.actions = { is_guest = function() return false end }
press("MODS")
shows("HUD  1.0")
press("SETTINGS")
shows("Loading...")
same(find(menu.navigation, "MODS"), false)
steps()
shows("Things and more")
shows("Speed is a=b 1.0")
same(table.concat(texts(menu.navigation), ","), "< BACK,Main,Presets,Sound,CLOSE")
same(menu.message.text, "")

-- Rows with actions.
press("PRESS")
steps()
shows("1")
same(menu.message.text, "Pressed 1 times")
press("+", "Level")
steps()
same(level, 1.1)
press("+", "Level")
steps()
press("+", "Level")
steps()
same(level, 1.2)
press("-", "Pet")
steps()
same(pet, "owl")
press("+", "Pet")
steps()
same(pet, "cat")
same(menu.message.text, "")

-- An option: saved by BDSM, and the page knows the new value at once.
press("+", "Speed")
steps()
same(saved[#saved], "hud.speed=1.5")
same(seen_speed, 1.5)
shows("Speed is a=b 1.5")

-- The mod changes options.
press("FAST")
steps()
same(table.concat(saved, ",", #saved - 1), "hud.speed=2.0,hud.tone=high")
same(mod.options[1].value, 2.0)
same(current.tone, "high")
shows("Speed is a=b 2.0")
mod.presets = { { name = "Fast", values = { speed = 2.0 } } }
press("Presets")
steps()
shows("Fast")
shows("Save the current settings")
-- `page:presets()` adds nothing for a mod without presets.
mod.presets_enabled = false
menu:show()
for _, text in ipairs({ "Fast", "Save the current settings", "Presets are saved" }) do same(find(menu.content, text), false) end
mod.presets_enabled = nil
menu:show()
shows("Fast")
press("Sound")
steps()
shows("high")
same(find(menu.content, "Things"), false)

-- Another tab when this one is gone. Nothing is drawn while nothing changes.
more_tabs = false
local before = drawn
steps(30)
same(drawn, before)
refresh()
steps(15)
shows("Things and more")
before = drawn
refresh()
steps(15)
same(drawn, before) -- it looks the same
visible, count = false, 9
refresh()
steps(15)
same(drawn, before)
visible = true
steps(15)
shows("9")

-- Mistakes in the mod.
press("BREAK")
steps()
assert(menu.message.text:find("Action failed", 1, true))
broken = true
refresh()
steps(15)
shows("This page could not be shown")
broken = false
refresh()
steps(15)
shows("Things and more")

-- Typing is not disturbed. The page is drawn again when the player is done.
press("Presets")
steps()
local _, field = next(menu.inputs)
field.focus = true
count = 10
refresh()
before = drawn
steps(30)
same(drawn, before)
field.focus = false
press("Main")
steps()
shows("10")

-- Choosing a key is not disturbed. Leaving and coming back.
choosing = true
refresh()
before = drawn
steps(15)
same(drawn, before)
choosing = false
press("CLOSE")
same(closed, 1)
press("BACK")
shows("Ticked: runs from the next start")
same(state.window, nil)

-- A mod that is not responding still has its ordinary settings.
mod_answers = false
press("SETTINGS")
steps(70)
shows("is not responding")
shows("Sound")
press("BACK")
mod.running = false -- turned on, but only from the next start
menu:show()
press("SETTINGS")
shows("available while the mod is running")
shows("Speed")

-- A page that a mod adds to the menu.
mod_answers, mod.running = true, true
local typed, done, moved, turned = nil, nil, 0.25, 0
local inside, seen, suggested = false, nil, nil
local redraw
redraw = BDSM.menu_page("hud", "Radar", function(page)
    if pcall(page.tab, page, "x") then error("no tabs here") end
    if inside then
        return page:button("One result", "RETURN", function() inside = false end)
    end
    page:button("Results", "INSIDE", function() inside = true end)
    page:group("Ann", 3)
    page:buttons("Choose", {
        { text = "ONE", run = function() done = 1 end },
        { text = "SECOND", run = function() done = 2 return "Took the second." end },
    }, "FREE")
    page:heading("More")
    typed = page:input("word", "Word", "a hint")
    seen = seen or typed
    page:input("code", "Code", nil, true)
    suggested = page:id_input("id", "ID", "word")
    page:button("Slow", "WAIT", function() end)
    page:text("first\nsecond")
    page:option("speed")
    page:progress("Loading", function() return moved, "a lot" end)
end, 10)
steps()
menu.page = nil
menu:show()
same(table.concat(texts(menu.navigation), ","), "RADAR,MODS,CONTROLS,NETWORK,ABOUT,CLOSE")
same(menu.page, "RADAR") -- the first one
shows("Loading...")
steps()
shows("first\nsecond")
shows("FREE")
shows("Speed")
press("SECOND")
steps()
same(done, 2)
same(menu.message.text, "Took the second.")
-- What is typed arrives with the next press, and stays in the field.
menu.inputs["hud/RADAR/word"].text = "hello"
press("WAIT")
steps()
same(typed, "hello")
same(menu.inputs["hud/RADAR/word"].text, "hello")
same(menu.message.text, "")
-- It is still there after another view of the page without the field, from the start.
press("INSIDE")
steps()
shows("One result")
seen = nil
press("RETURN")
steps()
same(seen, "hello")
same(menu.inputs["hud/RADAR/word"].text, "hello")
menu.inputs["hud/RADAR/word"].text = ""
press("WAIT")
steps()
same(typed, "")
redraw("Finished later.")
steps(15)
same(menu.message.text, "Finished later.")
turned = drawn
redraw()
steps(15)
same(menu.message.text, "Finished later.") -- nothing else was pressed
moved = 0.5
steps()
menu:tick()
same(menu.moving.text.text, "a lot")
same(menu.moving.part, 0.5)
same(drawn, turned)
-- Another page and back: what was there is shown at once.
press("NETWORK")
same(state.mod_page, nil)
press("RADAR")
shows("first\nsecond")
steps()
-- A page with the title of another one gets a number.
BDSM.menu_page("hud", "Network", function(page) page:text("not BDSM's") end)
do
    local titles = {}
    for index, page in ipairs(require("pages").list(session)) do titles[index] = page.title end
    same(table.concat(titles, ","):find("MODS,NETWORK 2,", 1, true) ~= nil, true)
    same(table.concat(titles, ","):find("CONTROLS,NETWORK,ABOUT", 1, true) ~= nil, true)
end
-- The tablet presents native text fields and updates linked ID suggestions.
local small = view.create(session, state, "tablet", widget("Text"))
same(find(small.content, "TYPE"), false)
same(small.inputs["hud/RADAR/code"].IsPassword, true)
local original = menu
menu = small
local source, id = small.inputs["hud/RADAR/word"], small.inputs["hud/RADAR/id"]
source.pointer_focus = true
same(small:clicked_input(), source)
same(small:keyboard_input(), nil)
source:SetKeyboardFocus()
same(small:clicked_input(), nil)
same(small:keyboard_input(), source)
same(small:hovered_input(), nil)
id.hovered = true
same(small:hovered_input(), id)
source.focus, source.pointer_focus = false, false
-- A redraw would replace the field that is being typed in.
small.hold_input = true
small:show("Later")
same(small.inputs["hud/RADAR/word"], source)
same(small.pending_message, "Later")
small.hold_input, small.pending_draw, small.pending_message = nil, nil, nil
source.text = "  New Mod!  "
small:tick()
same(id.hint, "new-mod")
same(id.text, "")
press("WAIT")
steps()
same(suggested, "new-mod")
source, id = small.inputs["hud/RADAR/word"], small.inputs["hud/RADAR/id"]
source.text, id.text = "Another Name", "custom_id"
small:tick()
same(id.hint, "another-name")
same(id.text, "custom_id")
press("WAIT")
steps()
same(suggested, "custom_id")
small.inputs["hud/RADAR/id"].text = ""
press("WAIT")
steps()
same(suggested, "another-name")
menu = original
-- A question of BDSM takes the page's place, only where it was asked, and on MODS.
state.download = { rows = function() return { { text = "Really?" } } end }
menu:show()
same(find(menu.content, "Really?"), false)
state.download_page = "RADAR"
menu:show()
shows("Really?")
state.download = nil
BDSM.open_menu("radar")
same(require("menu_side").page_to_open(), "RADAR")
same(require("menu_side").page_to_open(), "")

-- Pictures: tiles to press, and one that the mod draws while the player sees it.
do
    local file = os.tmpname()
    local imported, pressed_tile, moved_x, updates = 0, nil, 0, 0
    local find_object = StaticFindObject
    local texture = widget("Texture")
    function StaticFindObject(path)
        if path:find("KismetRenderingLibrary", 1, true) then
            return { ImportFileAsTexture2D = function(_, _, name)
                same(name, file)
                imported = imported + 1
                texture.Blueprint_GetSizeX, texture.Blueprint_GetSizeY = function() return 640 end, function() return 256 end
                return texture
            end }
        end
        if path:find("WidgetLayoutLibrary", 1, true) then
            return { GetMousePositionOnViewport = function() return { X = moved_x, Y = 0 } end }
        end
        if path == "/Engine/Transient.Target_1" then return texture end
        return find_object(path)
    end
    local target = { IsValid = function() return true end, GetFullName = function() return "TextureRenderTarget2D /Engine/Transient.Target_1" end }
    local turned_by = 0
    BDSM.menu_page("hud", "Pictures", function(page)
        page:tiles({ { label = "One", picture = file }, { label = "Two", marked = true }, { label = "Three", picture = file .. "-none" } },
            function(index) pressed_tile = index return "Tile " .. index end)
        page:copy("Path", "/Game/A")
        page:picture(target, 320, 200, function(x) updates, turned_by = updates + 1, turned_by + x end)
    end)
    steps()
    menu.page = "PICTURES"
    menu:show()
    steps()
    shows("Three")
    shows("/Game/A")
    same(imported, 1)
    press("Two")
    steps()
    same(pressed_tile, 2)
    same(menu.message.text, "Tile 2")
    same(imported, 1) -- known by now
    same(state.live_picture, true)
    local held = false
    widget_methods.IsPressed = function() return held end
    for _, at in ipairs({ 10, 25, 40 }) do
        menu:follow()
        held, moved_x = true, at
        steps(1)
    end
    menu:follow()
    steps(1)
    same(turned_by, 30)
    same(updates, 3)
    steps(5)
    same(updates, 3) -- not while the menu is closed
    menu:select("MODS")
    same(state.live_picture, nil)
    StaticFindObject = find_object
    os.remove(file)
end

local errors = 0
for _, line in ipairs(log) do
    if line:find("oh no", 1, true) or line:find("broken button", 1, true) then errors = errors + 1
    else error(line) end
end
same(errors, 2)
real_print("window: ok")

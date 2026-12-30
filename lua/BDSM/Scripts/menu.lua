-- Opens BDSM's menu: as a tab in the game's tablet, or on the screen where
-- there is no tablet. Also skips the start screen, which never gets past signing
-- in to the blocked official servers, and goes to the main lobby.

local menu_side = require("menu_side")
local UEHelpers = require("UEHelpers")
local answers = require("answers")
local core = require("BDSM.core")
local downloads = require("downloads")
local errors = require("errors")
local game = require("BDSM.game")
local installed = require("BDSM.installed")
local keys = require("keys")
local launcher = require("BDSM.launcher")
local messages = require("messages")
local mods = require("mods")
local view = require("view")
local window = require("window")

local menu = {}

local TAB = "BDSM"
-- The tablet's menus: in matches, and in the main lobby.
local TABLET_MENUS = {
    W_GameMenu_C = "/Game/UI/Game/Tablet/W_GameMenu.W_GameMenu_C",
    W_MainMenu_C = "/Game/UI/Menus/Main/W_MainMenu.W_MainMenu_C",
}
local TAB_CHANGED =
"BndEvt__W_MainMenu_MainTabBar_K2Node_ComponentBoundEvent_0_OnSelectionChanged__DelegateSignature"
local TABLET_KEY = "InpActEvt_IA_Score_K2Node_EnhancedInputActionEvent_2"

-- The game tries to sign in when it starts. Leaving during that is untested.
local FIRST_DELAY, DELAY = 3000, 200 -- milliseconds

local TAB_BAR_HEIGHT = 118 -- just below where the game's LOADOUT page starts, measured on screenshots
local COLLAPSED = 1
local SHOWN = 4 -- visible, but clicks on empty space pass through

local session
local state = {} -- of the pages, kept while the game runs
local tablet     -- the tab: menu, view, visibility of the game's own page
local screen     -- the view on the screen
local typing     -- the tablet's field that has the keyboard: view, pointer, device
local wanted = false -- open the tab as soon as the tablet is up
local late = false   -- it was not in time, so the menu is on the screen instead
local tabs_added = 0
local close_screen, stop_typing -- set below
local UPDATE_CHECK = 60000 -- milliseconds
-- BDSM.exe can wait up to 8 seconds for each part of a download.
local UPDATE_ATTEMPTS = 400

local function log(text) print("[BDSM] menu: " .. text .. "\n") end

local function guarded(name, run)
    local ok, problem = pcall(run)
    if not ok then log(name .. " failed: " .. tostring(problem)) end
    return ok
end

local is_valid, repeated = core.valid, core.repeated

-- Finds BDSM's entry in the tab bar, or else any entry of the game.
local function find_tab(bar)
    local own, other
    bar.DataMap:ForEach(function(name, data)
        if name:get():ToString() == TAB then own = data:get() else other = data:get() end
    end)
    return own, other
end

local function add_tab(bar)
    local own, other = find_tab(bar)
    if own then return own end
    if not other then error("the tablet has no tabs to copy") end
    tabs_added = tabs_added + 1
    local data = StaticConstructObject(
        other:GetClass(), other:GetOuter(), FName("BDSM_Tab_" .. tabs_added))
    data.Text = FText(TAB)
    bar.DataMap:Add(FName(TAB), data)
    bar.Bar:AddItem(data)
    return data
end

-- Shows BDSM's page or the game's own one.
local function show_page(own)
    if not tablet or not tablet.view:is_valid() then return end
    tablet.menu.LazySubmenuWidget:SetVisibility(own and COLLAPSED or tablet.visibility)
    tablet.view.widget:SetVisibility(own and SHOWN or COLLAPSED)
    if not own then
        tablet.view:read_inputs()
        return stop_typing()
    end
    tablet.view:show()
    window.refresh(state)
end

-- Puts BDSM's page where the game's own page is. The tablet's menus are built
-- differently, so this looks for the nearest container that can hold both.
local function insert(widget, page)
    local path = {}
    local child, container = page, page:GetParent()
    while is_valid(container) do
        path[#path + 1] = container:GetClass():GetFName():ToString()
        if container:IsA("/Script/UMG.VerticalBox") and child == page then
            container:AddChildToVerticalBox(widget):SetSize({ SizeRule = 1, Value = 1.0 })
            return log("page added to " .. table.concat(path, " < "))
        elseif container:IsA("/Script/UMG.Overlay") then
            local slot = container:AddChildToOverlay(widget)
            slot:SetHorizontalAlignment(0)
            slot:SetVerticalAlignment(0)
            -- This container also holds the tab bar, which has to stay free.
            slot:SetPadding({ Left = 0, Top = TAB_BAR_HEIGHT, Right = 0, Bottom = 0 })
            return log("page added to " .. table.concat(path, " < "))
        end
        child, container = container, container:GetParent()
    end
    error("no place for the page: " .. table.concat(path, " < "))
end

-- Adds the tab and its page to the tablet, unless they are still there.
local function attach(game_menu)
    local bar = game_menu.MainTabBar
    local data = add_tab(bar)
    local same = tablet and is_valid(tablet.menu) and tablet.view:is_valid()
        and tablet.menu:GetAddress() == game_menu:GetAddress()
    if not same then
        if tablet then
            stop_typing()
            tablet.view:drop()
        end
        local page = game_menu.LazySubmenuWidget
        tablet = nil
        local new = view.create(session, state, "tablet", game_menu.Breadcrumbs.BreadcrumbText)
        new.stop_typing = stop_typing
        insert(new.widget, page)
        tablet = { menu = game_menu, visibility = page:GetVisibility(), view = new }
    end
    -- It opened after all: once is enough.
    if late and screen then
        close_screen()
        wanted = true
    end
    late = false
    if wanted then
        wanted = false
        bar:SetSelectedName(FName(TAB))
        show_page(true)
    else
        show_page(bar:GetSelectedIndex() == bar.Bar:GetIndexForItem(data))
    end
end

local function open_game_menu()
    for class in pairs(TABLET_MENUS) do
        for _, widget in ipairs(FindAllOf(class) or {}) do
            if widget:IsValid() and widget:GetFullName():find("/Engine/Transient", 1, true)
                and widget:IsActivated() then
                return widget
            end
        end
    end
end

-- The game loads its menu when it is first needed, so its functions can only be
-- hooked after that, and again if it was loaded anew.
local hooked = {}
local function hook(menu_path, name, run)
    local path = menu_path .. ":" .. name
    local fn = StaticFindObject(path)
    if not is_valid(fn) or hooked[path] == fn:GetAddress() then return false end
    RegisterHook(path, run)
    hooked[path] = fn:GetAddress()
    return true
end

local function attach_soon(game_menu)
    -- The game fills its tab bar in the same moment.
    ExecuteInGameThreadAfterFrames(2, function()
        guarded("adding the tab", function()
            if is_valid(game_menu) and game_menu:IsActivated() then attach(game_menu) end
        end)
    end)
end

local function watch()
    for _, path in pairs(TABLET_MENUS) do
        guarded("watching the tablet", function()
            hook(path, TAB_CHANGED, function(_, _, _, name)
                local own = name:get():ToString() == TAB
                guarded("changing the tab", function() show_page(own) end)
            end)
            if hook(path, "BP_OnActivated", function(self) attach_soon(self:get()) end) then
                local current = open_game_menu()
                if current then attach_soon(current) end
            end
        end)
    end
end

-- Does what the tablet key does. Returns false when there is no tablet.
local function press_tablet_key()
    local found = FindFirstOf("BP_Tablet_C")
    if not is_valid(found) then return false end
    return guarded("opening the tablet", function()
        local action
        for _, candidate in ipairs(FindAllOf("InputAction") or {}) do
            if candidate:GetFName():ToString() == "IA_Score" then action = candidate end
        end
        local controller = UEHelpers.GetPlayerController()
        controller[TABLET_KEY](controller, {}, 0.0, 0.0, action)
    end)
end

local function screen_is_open()
    return screen ~= nil and screen.view:is_valid() and screen.view.widget:IsInViewport()
end

local function widgets() return StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end

-- Gives the mouse and keyboard back to the game.
local function play_input(controller)
    if not controller:IsValid() then return end
    controller.bShowMouseCursor = false
    widgets():SetInputMode_GameOnly(controller, false)
end

function close_screen()
    if not screen then return end
    local old = screen
    screen = nil
    old.view:drop()
    if old.view.widget:IsValid() then old.view.widget:RemoveFromParent() end
    if not old.controller:IsValid() then return end
    if state.at_start then
        -- The game's own start screen needs the mouse pointer.
        widgets():SetInputMode_GameAndUIEx(old.controller, nil, 0, false, false)
    else
        play_input(old.controller)
    end
end

local function font_source()
    local text = FindFirstOf("CommonTextBlock")
    return is_valid(text) and text or CreateInvalidObject()
end

local function open_screen()
    stop_typing()
    close_screen()
    window.refresh(state)
    local controller = UEHelpers.GetPlayerController()
    local shown = view.create(session, state, "screen", font_source(), function()
        guarded("closing", close_screen)
    end)
    shown.widget:AddToViewport(1000)
    screen = { view = shown, controller = controller }
    controller.bShowMouseCursor = true
    widgets():SetInputMode_UIOnlyEx(controller, shown.widget, 0, false)
    log("opened on the screen")
end

-- Returns the view that the player looks at, if the menu is open.
local function shown_view()
    if screen_is_open() then return screen.view end
    if tablet and tablet.view:is_valid() and tablet.view.widget:GetVisibility() == SHOWN and open_game_menu() then
        return tablet.view
    end
end

function stop_typing()
    local edit = typing
    if not edit then return end
    typing = nil
    local shown = edit.view
    shown.hold_input = nil
    if is_valid(edit.device) then edit.device.bForceViewportFocus = true end
    if not shown:is_valid() then return widgets():SetFocusToGameViewport() end
    -- Otherwise the field would count as clicked again.
    if is_valid(edit.pointer) then edit.pointer:SetFocus(shown.widget) end
    widgets():SetFocusToGameViewport()
    shown:read_inputs()
    local pending, message = shown.pending_draw, shown.pending_message
    shown.pending_draw, shown.pending_message = nil, nil
    if pending and shown.widget:GetVisibility() == SHOWN then shown:show(message) end
end

-- Returns the pointer that the player moves on the tablet, and the tablet.
local function tablet_pointer()
    for _, pointer in ipairs(FindAllOf("WidgetInteractionComponent") or {}) do
        if pointer:IsValid() and pointer:IsActive() then
            local hit = pointer:GetHoveredWidgetComponent()
            if is_valid(hit) and hit:GetFullName():find(".BP_Tablet_C_", 1, true) then
                return pointer, hit:GetOwner()
            end
        end
    end
end

-- A click with the tablet's pointer selects a field, but not for the keyboard: the
-- tablet returns the keyboard to the game in every frame unless bForceViewportFocus is
-- off. While a field has the keyboard, the game gets no keys, so none of its shortcuts run.
local function follow_typing(shown)
    if typing and (shown ~= typing.view or not is_valid(typing.device)) then return stop_typing() end
    if not tablet or shown ~= tablet.view then return end
    if typing then
        if shown:keyboard_input() then return end
        -- Another click on the field takes the keyboard from it, and so does Enter.
        local input = shown:clicked_input()
        if not input then return stop_typing() end
        input:SetKeyboardFocus()
        return
    end
    local input = shown:clicked_input()
    if not input then return end
    local pointer, device = tablet_pointer()
    if not is_valid(device) then return end
    typing = { view = shown, pointer = pointer, device = device }
    shown.hold_input = true
    device.bForceViewportFocus = false
    input:SetKeyboardFocus()
end

-- Tells whether a key is meant for a text field, so that BDSM's own keys do nothing.
local function typed_key(name)
    if not typing then
        local shown = screen_is_open() and screen.view
        return shown and name ~= "ESCAPE" and shown:is_typing() or false
    end
    local edit = typing
    if name == "ESCAPE" or name == "RETURN" or name == "LEFT_MOUSE_BUTTON" then
        -- Later, when the click has reached the page.
        ExecuteInGameThreadAfterFrames(2, function()
            if typing ~= edit then return end
            local input = name == "LEFT_MOUSE_BUTTON" and edit.view:is_valid() and edit.view:hovered_input()
            if not input then return stop_typing() end
            input:SetKeyboardFocus()
        end)
    end
    return true
end

function menu.open()
    if screen_is_open() then return end
    late = false
    local current = open_game_menu()
    if current then
        wanted = true
        return guarded("opening the tab", function() attach(current) end)
    end
    wanted = true
    if press_tablet_key() then
        ExecuteInGameThreadWithDelay(1000, function()
            if not wanted then return end
            wanted, late = false, true
            log("the tablet did not open")
            guarded("opening on the screen", open_screen)
        end)
    else
        wanted = false
        guarded("opening on the screen", open_screen)
    end
end

local function toggle()
    if screen_is_open() then
        return guarded("closing", close_screen)
    end
    if open_game_menu() and tablet and tablet.view:is_valid()
        and tablet.view.widget:GetVisibility() == SHOWN then
        return press_tablet_key()
    end
    menu.open()
end

local function show_messages()
    menu_side.each_message(messages.show)
    if not state.at_start and is_valid(UEHelpers.GetPlayerController()) then messages.step(font_source) end
end

local function in_lobby() return state.in_lobby and not game.is_travelling() end

-- Looks for a newer version, but never disturbs a match. Tells about each version
-- once per stay in the lobby. BDSM.exe installs it at the next start.
local function look_for_update()
    if not in_lobby() or state.looking or session.updates == "off" then return end
    state.looking = true
    launcher.send({ action = "check-update" }, function(ok, version)
        state.looking = false
        if not ok or version == "" or version == state.told_version then return end
        if not in_lobby() or session.updates == "off" then return end
        state.told_version = version
        messages.add("BDSM " .. version .. " is available. Restart BDSM to update.")
    end, UPDATE_ATTEMPTS)
end

-- Looks for newer versions of mods, once per start and only if the player wants to hear
-- about updates.
local function look_for_mod_updates()
    if state.mods_checked or not in_lobby() or session.updates == "off" then return end
    state.mods_checked = true
    local any = false
    for _, mod in ipairs(session.mods) do any = any or mod.updatable and mod.status ~= "new" end
    for _, pack in ipairs(session.packs or {}) do any = any or pack.website ~= nil and pack.status ~= "new" end
    if not any then return end
    downloads.check_updates(session, function(_, found)
        if #found == 0 then return end
        messages.add("Mod updates available: " .. table.concat(found, ", ") .. ". See the MODS page.")
    end)
end

local ready -- called once, when the first map is up
local function arrive(now)
    local first = ready ~= nil
    if ready then guarded("setting up", ready) end
    ready = nil
    state.at_start, state.in_lobby, state.told_version = now.place == "start", now.place == "lobby", nil
    if not state.at_start then return end
    -- The game also comes back here when joining fails or the host is gone.
    game.travelling(false)
    ExecuteInGameThreadWithDelay(first and FIRST_DELAY or DELAY, function()
        if game.now().place ~= "start" or game.is_travelling() then return end
        guarded("going to the lobby", function()
            game.travelling(true)
            game.open(game.LOBBY, "")
        end)
    end)
end

-- Opens the menu when a mod wants that.
local function open_for_mods()
    local title = menu_side.page_to_open()
    if title == "" then return end
    if title ~= " " then state.open_page = title end
    local shown = shown_view()
    if shown then return shown:show() end
    menu.open()
end

function menu.use_key(name, old)
    return keys.assign(old or session.menu_key, name, toggle)
end

function menu.start(current_session, on_ready)
    session, ready = current_session, on_ready
    if not menu.use_key(session.menu_key) then
        log("there is no key named " .. session.menu_key .. ", so F7 is used")
        session.menu_key = "F7"
        menu.use_key("F7")
    end
    keys.typed = typed_key
    keys.start()
    state.redraw = function(message)
        local shown = shown_view()
        if shown then shown:show(message) end
    end
    mods.prepare = function(mod, done) downloads.ensure(state, mod, done) end
    errors.start(session.run_dir and session.run_dir .. "\\..\\ue4ss\\UE4SS.log" or "")
    LoopInGameThreadWithDelay(500, watch)
    LoopInGameThreadWithDelay(200, repeated("updating the menu", function()
        local shown = shown_view()
        if shown then shown:tick() end
    end))
    LoopInGameThreadWithDelay(20, repeated("following a picture", function()
        local shown = state.live_picture and shown_view()
        if shown then shown:follow() end
    end))
    LoopInGameThreadWithDelay(2000, repeated("looking for errors of mods", function() errors.step(session) end))
    LoopInGameThreadWithDelay(100, repeated("doing what mods ask", function()
        answers.step(session, state)
        open_for_mods()
    end))
    LoopInGameThreadWithDelay(500, repeated("telling mods about the others", function() installed.tell(session) end))
    LoopInGameThreadWithDelay(500, repeated("showing messages", show_messages))
    LoopInGameThreadWithDelay(window.STEP, repeated("settings pages of mods", function()
        local shown = shown_view()
        follow_typing(shown)
        window.step(session, state, function() return shown end)
    end))
    LoopInGameThreadWithDelay(UPDATE_CHECK, repeated("looking for updates", function()
        look_for_update()
        look_for_mod_updates()
    end))
    installed.tell(session)
    game.on_arrive(arrive)
    -- The menu may still have had the mouse when the new map was loaded.
    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function(self)
        -- Players who follow the host to another map don't know it beforehand.
        local lost = screen ~= nil and not screen_is_open()
        if not game.is_travelling() and not lost then return end
        game.travelling(false)
        if lost then screen = nil end
        stop_typing()
        play_input(self:get())
    end)
end

return menu

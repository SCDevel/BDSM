-- Opens BDSM's menu: as a tab in the game's tablet, or on the screen where
-- there is no tablet. Also skips the start screen, which never gets past signing
-- in to the blocked official servers, and goes to the main lobby.

local UEHelpers = require("UEHelpers")
local keys = require("keys")
local music = require("music")
local net = require("net")
local presence = require("presence")
local steam = require("steam")
local view = require("view")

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

local START_MAP, LOBBY_MAP = "/LobbyHost.", "/Lobby/Lobby."
-- The game tries to sign in when it starts. Leaving during that is untested.
local FIRST_DELAY, DELAY = 3000, 200 -- milliseconds

local TAB_BAR_HEIGHT = 118 -- just below where the game's LOADOUT page starts, measured on screenshots
local COLLAPSED = 1
local SHOWN = 4 -- visible, but clicks on empty space pass through

local session
local state = {} -- of the pages, kept while the game runs
local tablet     -- the tab: menu, view, visibility of the game's own page
local screen     -- the view on the screen
local wanted = false -- open the tab as soon as the tablet is up
local tabs_added = 0
local REFRESH = 10000 -- milliseconds

local function log(text) print("[BDSM] menu: " .. text .. "\n") end

local function guarded(name, run)
    local ok, problem = pcall(run)
    if not ok then log(name .. " failed: " .. tostring(problem)) end
    return ok
end

local function is_valid(object) return object ~= nil and object:IsValid() end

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
    if own then tablet.view:show() end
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
        if tablet then tablet.view:drop() end
        local page = game_menu.LazySubmenuWidget
        tablet = nil
        local new = view.create(session, state, "tablet", game_menu.Breadcrumbs.BreadcrumbText)
        insert(new.widget, page)
        tablet = { menu = game_menu, visibility = page:GetVisibility(), view = new }
    end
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

local function close_screen()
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

local function open_screen()
    close_screen()
    local controller = UEHelpers.GetPlayerController()
    local font_source = FindFirstOf("CommonTextBlock")
    if not is_valid(font_source) then font_source = CreateInvalidObject() end
    local shown = view.create(session, state, "screen", font_source, function()
        guarded("closing", close_screen)
    end)
    shown.widget:AddToViewport(1000)
    screen = { view = shown, controller = controller }
    controller.bShowMouseCursor = true
    widgets():SetInputMode_UIOnlyEx(controller, shown.widget, 0, false)
    log("opened on the screen")
end

function menu.open()
    if screen_is_open() then return end
    local current = open_game_menu()
    if current then
        wanted = true
        return guarded("opening the tab", function() attach(current) end)
    end
    wanted = true
    if press_tablet_key() then
        ExecuteInGameThreadWithDelay(1000, function()
            if not wanted then return end
            wanted = false
            log("the tablet did not open")
            guarded("opening on the screen", open_screen)
        end)
    else
        wanted = false
        guarded("opening on the screen", open_screen)
    end
end

-- Typing doesn't work in the tablet, so this swaps it for the menu on the screen.
function menu.type_address()
    press_tablet_key()
    ExecuteInGameThreadWithDelay(300, function() guarded("opening on the screen", open_screen) end)
end

local function toggle()
    if screen_is_open() then
        if screen.view:is_typing() then return end
        return guarded("closing", close_screen)
    end
    if open_game_menu() and tablet and tablet.view:is_valid()
        and tablet.view.widget:GetVisibility() == SHOWN then
        return press_tablet_key()
    end
    menu.open()
end

-- Shows friends the hosted game, or that there is none any more.
local function publish(text)
    if not text and not state.published then return end
    guarded("telling Steam about the game", function() steam.publish(text or "") end)
    state.published = text
end

-- Shows something that happened outside the menu.
function menu.notify(text)
    log(text)
    state.notice = text
    menu.open()
end

-- Call before hosting, joining or leaving. `target` is the address when joining.
function menu.travelling(target)
    publish(nil)
    state.at_start, state.in_lobby = false, false
    state.joining = target
    state.travelling = true
    state.hosting = nil
end

-- Call after `travelling` when hosting, to check that others can really join.
function menu.hosting(map, with_steam) state.hosting = { map = map, steam = with_steam } end

local function check_hosting()
    local hosting = state.hosting
    if not hosting then return end
    state.hosting = nil
    local driver = UEHelpers.GetWorld().NetDriver
    if is_valid(driver) then
        if hosting.steam then publish(presence.encode(session, hosting.map)) end
        return log("others can join this game")
    end
    state.notice = "The game started, but nobody can join it. Try to host again."
    log(state.notice)
end

function menu.go_to_lobby()
    menu.travelling()
    net.lobby()
end

local function map_is(name)
    local controller = UEHelpers.GetPlayerController()
    return is_valid(controller) and controller:GetFullName():find(name, 1, true) ~= nil
end

-- Finds out where the player is after a map was loaded. The player may not exist
-- yet, so it tries again for a while.
local ready -- called once, when the first map is up
local function arrive(attempts)
    if not is_valid(UEHelpers.GetPlayerController()) then
        if attempts > 0 then
            ExecuteInGameThreadWithDelay(250, function() arrive(attempts - 1) end)
        end
        return
    end
    local first = ready ~= nil
    if ready then guarded("setting up", ready) end
    ready = nil
    state.at_start, state.in_lobby = map_is(START_MAP), map_is(LOBBY_MAP)
    guarded("listening for invites", steam.listen)
    -- The game's own buttons can end a hosted game too.
    if state.at_start or state.in_lobby then publish(nil) end
    if not state.at_start then return guarded("checking the hosted game", check_hosting) end
    state.travelling = nil
    -- The game comes back here when joining fails or the host is gone.
    if state.joining then
        state.notice = "Not connected to " .. state.joining .. ": nobody answered, or the game ended."
        log(state.notice)
    end
    ExecuteInGameThreadWithDelay(first and FIRST_DELAY or DELAY, function()
        if map_is(START_MAP) and not state.travelling then guarded("going to the lobby", menu.go_to_lobby) end
    end)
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
    keys.start()
    LoopInGameThreadWithDelay(500, watch)
    LoopInGameThreadWithDelay(1000, function() guarded("watching the music", music.update) end)
    -- The game can clear what it shows to friends.
    LoopInGameThreadWithDelay(REFRESH, function() publish(state.published) end)
    RegisterInitGameStatePostHook(function()
        ExecuteInGameThreadWithDelay(500, function() arrive(40) end)
    end)
    -- The menu may still have had the mouse when the new map was loaded.
    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function(self)
        if not state.travelling then return end
        state.travelling = nil
        play_input(self:get())
    end)
end

return menu

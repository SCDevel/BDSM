-- Opens BDSM's menu: as a tab in the game's tablet, or on the screen where
-- there is no tablet. Also skips the start screen, which never gets past signing
-- in to the blocked official servers, and goes to the main lobby. Tells what
-- happens to the connection, and who joins and leaves.

local menu_side = require("menu_side")
local UEHelpers = require("UEHelpers")
local downloads = require("downloads")
local errors = require("errors")
local guests = require("guests")
local keys = require("keys")
local launcher = require("launcher")
local maps = require("maps")
local messages = require("messages")
local mods = require("mods")
local music = require("music")
local net = require("net")
local players = require("players")
local presence = require("presence")
local share = require("share")
local steam = require("steam")
local mismatch = require("mismatch")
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
local late = false   -- it was not in time, so the menu is on the screen instead
local tabs_added = 0
local close_screen -- set below
local REFRESH = 10000 -- milliseconds
local SETTLE = 1000 -- milliseconds in the lobby before hosting the next game
-- How long the host waits for the match when starting it for a party.
local PATIENCE = 30000 -- milliseconds
local UPDATE_CHECK = 60000 -- milliseconds
-- BDSM.exe can wait up to 8 seconds for each part of a download.
local UPDATE_ATTEMPTS = 400

local function log(text) print("[BDSM] menu: " .. text .. "\n") end

local function guarded(name, run)
    local ok, problem = pcall(run)
    if not ok then log(name .. " failed: " .. tostring(problem)) end
    return ok
end

-- For what runs again and again: writes the same problem to the log only once.
local reported = {}
local function repeated(name, run)
    return function()
        local ok, problem = pcall(run)
        local text = name .. " failed: " .. tostring(problem)
        if ok or reported[text] then return end
        reported[text] = true
        log(text)
    end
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
    if not own then return end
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
        if tablet then tablet.view:drop() end
        local page = game_menu.LazySubmenuWidget
        tablet = nil
        local new = view.create(session, state, "tablet", game_menu.Breadcrumbs.BreadcrumbText)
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

-- Typing doesn't work in the tablet, so this swaps it for the menu on the screen.
function menu.type_text()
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

-- Shows Steam friends the hosted game, or that there is none any more. `game`: its
-- map, and its mode if that is known.
local function publish(game)
    if not game and not state.published then return end
    guarded("telling Steam about the game", function()
        steam.publish(game and presence.encode(session, game.map, game.mode) or "",
            game and presence.encode_mods(session, game.mode) or "")
    end)
    state.published = game
end

-- The mode that this player hosts right now, or nil in the lobby. After a map
-- vote, the name of the map doesn't tell it.
local function hosted_mode()
    if state.in_lobby then return nil end
    local mode = UEHelpers.GetWorld().AuthorityGameMode
    local class = is_valid(mode) and mode:GetClass():GetFName():ToString() or "none"
    local known = maps.mode_of_class(class)
    if not known then log("unknown game mode " .. class .. ", so all mods count for joining") end
    return known
end

-- Shows a short message on the screen, without opening the menu.
menu.tell = messages.add

-- Shows a problem that happened outside the menu, in the menu.
function menu.notify(text)
    log(text)
    state.notice = text
    menu.open()
end

-- Opens the page that helps with different mods; see mismatch.open.
function menu.fix_mods(host) mismatch.open(state, host) end

-- Keeps a problem in the menu, and shows it on the screen.
local function report(text)
    state.notice = text
    messages.add(text)
end

-- Call before hosting, joining or leaving. `problem` is what to tell if joining
-- doesn't work.
function menu.travelling(problem)
    publish(nil)
    state.at_start, state.in_lobby = false, false
    state.joining, state.connected, state.removed = problem, false, nil
    state.guest, state.hosts, state.returning = nil, nil, nil
    guests.left()
    -- Until the new game is there, the connection to the last one still exists.
    local world = UEHelpers.GetWorld()
    state.last_world = is_valid(world) and world:GetAddress() or nil
    if problem then state.notice = nil end
    state.travelling = true
    state.hosting, state.steam_host, state.party, state.starting = nil, nil, nil, nil
    state.after_lobby = nil
end

-- Whether this player hosts a party in the main lobby.
function menu.in_party() return state.party == true and state.in_lobby == true end

-- Call after `travelling` when hosting, to check that others can really join.
function menu.hosting(map, with_steam)
    state.hosting, state.notice = { map = map, steam = with_steam }, nil
end

local function has_driver() return is_valid(UEHelpers.GetWorld().NetDriver) end

-- Whether hosting works from here. Inside of a match it doesn't: the new game
-- starts, but without a connection for others.
function menu.can_host() return (state.in_lobby or state.at_start) and not has_driver() end

-- Whether this player hosts a match with a connection for others.
function menu.hosts_match() return state.hosts == true end

-- Does `run` in the main lobby, for the first time that the player is there.
function menu.when_in_lobby(run) state.after_lobby = run end

-- Call before the host takes the party to a match, or everyone back to the lobby.
function menu.starting(back)
    state.returning = back
    state.starting, state.travelling, state.notice = {}, true, nil
    local attempt = state.starting
    ExecuteInGameThreadWithDelay(PATIENCE, function()
        if state.starting ~= attempt then return end
        state.starting, state.travelling, state.returning = nil, nil, nil
        report(back and "Returning to the main lobby failed. Try again, or press LEAVE." or "The match did not start. Try again, or close the party and host the match directly.")
    end)
end

-- The hosted game went on to another map, with everyone in it: from the party to
-- a match, or after a map vote.
local function moved_on()
    if is_valid(UEHelpers.GetWorld().NetDriver.ServerConnection) then
        state.starting, state.party, state.guest = nil, nil, true
        return
    end
    state.starting, state.party = nil, state.in_lobby
    if state.returning then messages.add("All players returned to the lobby. The party is open.") end
    state.returning = nil
    if not state.steam_host then return end
    local map = UEHelpers.GetPlayerController():GetFullName():match("([%w_]+)%.[%w_]+:")
    if map then publish({ map = map, mode = hosted_mode() }) end
end

local function check_hosting()
    local hosting = state.hosting
    if not hosting then return end
    state.hosting = nil
    if has_driver() then
        state.steam_host, state.party = hosting.steam, state.in_lobby
        if hosting.steam then publish({ map = hosting.map, mode = hosted_mode() }) end
        return messages.add(state.party and "The party is open. Players can join now."
            or "The game is open. Players can join now.")
    end
    if state.in_lobby then return report("The party could not be opened. Press LEAVE and try again.") end
    report("This game is not open to others. Press LEAVE and host it again.")
end

local CONTROLLER = "/Script/Engine.PlayerController"

-- The players in the game, and for the host, those at other computers. Only the host
-- knows who controls whom; for others the game marks its bots.
local function people(game, guest)
    local list, others = {}, {}
    for index = 1, #game.PlayerArray do
        local player = game.PlayerArray[index]
        if is_valid(player) then
            local human
            local name = player:GetPlayerName():ToString()
            if guest then
                human = not player.bIsABot
            else
                local owner = player:GetOwner()
                human = is_valid(owner) and owner:IsA(CONTROLLER)
                if human and not owner:IsLocalController() then others[#others + 1] = { controller = owner, name = name } end
            end
            if human then list[#list + 1] = { id = player:GetFullName(), name = name } end
        end
    end
    return list, others
end

-- Every second: looks after those who joined, and tells when this player got connected, and who joins and leaves.
local function watch_players()
    local world = UEHelpers.GetWorld()
    local driver = is_valid(world) and world.NetDriver
    if not is_valid(driver) then
        state.guest, state.hosts = nil, nil
        return players.forget()
    end
    local guest = is_valid(driver.ServerConnection)
    state.guest, state.hosts = guest, not guest and not state.in_lobby and not state.at_start
    if guest and state.joining and not state.connected and world:GetAddress() ~= state.last_world then
        state.connected = true
        messages.add("Connected to the game.")
    end
    local game = world.GameState
    if not is_valid(game) then return end
    local list, others = people(game, guest)
    for _, change in ipairs(players.changes(game:GetAddress(), list)) do messages.add(change.text, change.logged) end
    if not guest then guests.look(world:GetAddress(), others) end
end

local function show_messages()
    menu_side.each_message(messages.add_brief)
    guests.pass_messages()
    if not state.at_start and is_valid(UEHelpers.GetPlayerController()) then messages.step(font_source) end
end

-- Looks for a newer version, but never disturbs a match. Tells about each version
-- once per stay in the lobby. BDSM.exe installs it at the next start.
local function look_for_update()
    if not state.in_lobby or state.looking or session.updates == "off" then return end
    state.looking = true
    launcher.send({ action = "check-update" }, function(ok, version)
        state.looking = false
        if not ok or version == "" or version == state.told_version then return end
        if not state.in_lobby or session.updates == "off" then return end
        state.told_version = version
        messages.add("BDSM " .. version .. " is available. Restart BDSM to update.")
    end, UPDATE_ATTEMPTS)
end

-- Looks for newer versions of mods, once per start and only if the player wants to hear
-- about updates.
local function look_for_mod_updates()
    if state.mods_checked or not state.in_lobby or session.updates == "off" then return end
    state.mods_checked = true
    local any = false
    for _, mod in ipairs(session.mods) do any = any or mod.updatable and mod.status ~= "new" end
    if not any then return end
    downloads.check_updates(session, function(_, found)
        if #found == 0 then return end
        messages.add("Mod updates available: " .. table.concat(found, ", ") .. ". See the MODS page.")
    end)
end

-- `next`: what to do once there, unless the player does something else first.
function menu.go_to_lobby(next)
    menu.travelling()
    state.after_lobby = next
    net.lobby()
end

local function continue_in_lobby()
    local next = state.after_lobby
    if not next then return end
    ExecuteInGameThreadWithDelay(SETTLE, function()
        if state.after_lobby ~= next then return end
        state.after_lobby = nil
        guarded("going on from the lobby", next)
    end)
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
    state.told_version = nil
    guarded("listening for invites", steam.listen)
    if not state.at_start then
        return guarded("checking the hosted game", function()
            if state.hosting then return check_hosting() end
            if has_driver() then return moved_on() end
            if state.in_lobby then continue_in_lobby() end
            -- The game's own buttons can end a hosted game too.
            state.steam_host, state.party, state.starting = nil, nil, nil
            guests.left()
            publish(nil)
        end)
    end
    state.steam_host, state.party, state.starting = nil, nil, nil
    publish(nil)
    guests.left()
    state.travelling, state.guest, state.hosts = nil, nil, nil
    -- The game comes back here when joining fails or the host is gone.
    if state.joining then
        report(state.removed or state.connected and "Disconnected: the host ended the game, or the connection was lost."
            or state.joining)
        state.joining, state.removed = nil, nil
    end
    ExecuteInGameThreadWithDelay(first and FIRST_DELAY or DELAY, function()
        if map_is(START_MAP) and not state.travelling then
            guarded("going to the lobby", function() menu.go_to_lobby(state.after_lobby) end)
        end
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
    -- Only Steam friends, only while hosting through Steam, and only mods that
    -- the hosted mode needs.
    share.is_open = function() return state.published ~= nil and session.share_mods end
    share.find = function(id) return presence.needed(session, id, state.published.mode) end
    share.sending = function(friend, mod)
        messages.add(steam.name(friend) .. " is downloading " .. mod.name .. ".", mod.id .. " goes to a friend")
    end
    share.start(session.run_dir, repeated)
    guests.show = messages.add_brief
    guests.removed = function(reason) state.removed = reason end
    guests.start(session)
    state.redraw = function(message)
        local shown = shown_view()
        if shown then shown:show(message) end
    end
    mods.prepare = function(mod, done) downloads.ensure(state, mod, done) end
    errors.start(session.run_dir and session.run_dir .. "\\..\\ue4ss\\UE4SS.log" or "")
    LoopInGameThreadWithDelay(500, watch)
    LoopInGameThreadWithDelay(200, repeated("showing the progress", function()
        local shown = shown_view()
        if shown then shown:tick() end
    end))
    LoopInGameThreadWithDelay(2000, repeated("looking for errors of mods", function() errors.step(session) end))
    LoopInGameThreadWithDelay(1000, function() guarded("watching the music", music.update) end)
    LoopInGameThreadWithDelay(1000, repeated("watching the players", watch_players))
    LoopInGameThreadWithDelay(500, repeated("showing messages", show_messages))
    LoopInGameThreadWithDelay(window.STEP, repeated("settings pages of mods", function()
        window.step(session, state, shown_view)
    end))
    LoopInGameThreadWithDelay(UPDATE_CHECK, repeated("looking for updates", function()
        look_for_update()
        look_for_mod_updates()
    end))
    -- The game can clear what it shows to friends.
    LoopInGameThreadWithDelay(REFRESH, function() publish(state.published) end)
    RegisterInitGameStatePostHook(function()
        ExecuteInGameThreadWithDelay(500, function() arrive(40) end)
    end)
    -- The menu may still have had the mouse when the new map was loaded.
    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function(self)
        -- Players who follow the host to another map don't know it beforehand.
        local lost = screen ~= nil and not screen_is_open()
        if not state.travelling and not lost then return end
        state.travelling = nil
        if lost then screen = nil end
        play_input(self:get())
    end)
end

return menu

-- Where the player is: the map, and whether others are connected. See docs/api/game.md.

local core = require("BDSM.core")
local launcher = require("BDSM.launcher")
local maps = require("BDSM.maps")
local UEHelpers = require("UEHelpers")

local game = {}

local START_MAP, LOBBY_MAP = "/LobbyHost.", "/Lobby/Lobby."
-- The main lobby. The game only goes there after signing in to Epic, but the map
-- itself doesn't need that. Hosting it makes a party.
game.LOBBY = "/Game/Map/Lobby/Lobby"

local SETTLE, RETRY, ATTEMPTS = 500, 250, 40 -- milliseconds

-- The controller's full name has the path of the map in it.
local function map_name()
    local controller = UEHelpers.GetPlayerController()
    return core.valid(controller) and controller:GetFullName() or nil
end

local function driver_of(world)
    local driver = core.valid(world) and world.NetDriver
    return core.valid(driver) and driver or nil
end

local function class_name(class) return core.valid(class) and class:GetFName():ToString() or nil end

-- After a map vote, the name of the map doesn't tell the mode. Only the host has the
-- game mode itself; for others, the state of the game names its class.
local function mode_class(world)
    if core.valid(world.AuthorityGameMode) then return class_name(world.AuthorityGameMode:GetClass()) end
    return core.valid(world.GameState) and class_name(world.GameState.GameModeClass) or nil
end

---Where the player is now.
---@return { place: string?, role: string, map: string?, mode: string?, class: string? } now
---`place` is "start", "lobby", "match", or nil while a map is being loaded.
---`role` is "alone", "host" or "guest".
---`map` is the name of the map's file.
---`mode` is as in `bdsm host`, or nil in the lobby and in unknown modes.
---`class` is the name of the game mode's class, if there is one.
function game.now()
    local name, world = map_name(), UEHelpers.GetWorld()
    local driver = driver_of(world)
    local now = { role = not driver and "alone" or core.valid(driver.ServerConnection) and "guest" or "host" }
    if not name then return now end
    now.place = name:find(START_MAP, 1, true) and "start" or name:find(LOBBY_MAP, 1, true) and "lobby" or "match"
    now.map = name:match("([%w_]+)%.[%w_]+:")
    if now.place ~= "match" or not core.valid(world) then return now end
    now.class = mode_class(world)
    now.mode = now.class and maps.mode_of_class(now.class)
    return now
end

local arrivals = {}
local arrived_in -- the world that was announced last

local function arrive(attempts)
    if not core.valid(UEHelpers.GetPlayerController()) then
        if attempts > 0 then
            ExecuteInGameThreadWithDelay(RETRY, function() arrive(attempts - 1) end)
        end
        return
    end
    arrived_in = UEHelpers.GetWorld():GetAddress()
    for _, run in ipairs(arrivals) do core.try("after loading a map", run, game.now()) end
end

---Calls `run` with what `game` returns, each time a map was loaded and the player is there.
---@param run fun(now: table) on the game thread
function game.on_arrive(run)
    arrivals[#arrivals + 1] = run
    if #arrivals > 1 then return end
    RegisterInitGameStatePostHook(function()
        -- The player may not exist yet.
        ExecuteInGameThreadWithDelay(SETTLE, function() arrive(ATTEMPTS) end)
    end)
    -- That is only called where the game's rules run, so not for guests. They get their
    -- character instead, which also happens after dying.
    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
        ExecuteInGameThreadWithDelay(SETTLE, function()
            local world = UEHelpers.GetWorld()
            if core.valid(world) and world:GetAddress() ~= arrived_in and game.now().role == "guest" then arrive(0) end
        end)
    end)
end

-- For BDSM and its own mods -----------------------------------------------------

-- Tells the menu that the player leaves this map, or no longer does.
function game.travelling(on) core.set(core.TRAVEL, on) end
function game.is_travelling() return core.get(core.TRAVEL) == true end

function game.open(target, options)
    UEHelpers.GetGameplayStatics():OpenLevel(UEHelpers.GetPlayerController(), FName(target), true, options)
end

-- Sends a player to the start of the game; BDSM goes on to the main lobby from there.
-- A host can do this to guests, also to those without BDSM. Bodycam ignores the engine's
-- ClientReturnToMainMenuWithTextReason, and destroying the controller has no effect.
function game.send_away(controller) controller:ClientTravel("?closed", 0, false, {}) end

function game.quit()
    UEHelpers.GetKismetSystemLibrary():QuitGame(
        UEHelpers.GetWorld(), UEHelpers.GetPlayerController(), 0, false)
end

-- BDSM.exe starts the game again when it has closed. `friend` is somebody to join then.
function game.restart(say, friend)
    launcher.send({ action = "restart", join = friend }, function(ok, message)
        if not ok then return say(message) end
        say("Restarting.")
        game.quit()
    end)
end

return game

-- Development tool: records facts about the running game in run/probe.txt.
--
-- BDSM_PROBE_COMMAND="bdsm host tdm airsoft" runs that console command once,
-- BDSM_PROBE_DELAY seconds (default 20) after the start.

local UEHelpers = require("UEHelpers")

local out = assert(io.open(os.getenv("BDSM_RUN_DIR") .. "\\probe.txt", "w"))
local started = os.time()

local function say(text)
    out:write(string.format("[%4ds] %s\n", os.time() - started, text))
    out:flush()
end

local function step(name, fn, ...)
    local ok, message = pcall(fn, ...)
    if not ok then say(name .. " failed: " .. tostring(message)) end
end

local function short_name(object)
    if object and object:IsValid() then return (object:GetFullName():gsub("^(%S+) .*[%.:/]", "%1 ")) end
    return "none"
end

-- Writes a line only when it differs from the last one with the same label.
local last = {}
local function note(label, text)
    if last[label] ~= text then
        last[label] = text
        say(label .. ": " .. text)
    end
end

local function note_world()
    local controller = UEHelpers.GetPlayerController()
    if not controller:IsValid() then return note("world", "no player controller") end
    local world = controller:GetWorld()
    local system = UEHelpers.GetKismetSystemLibrary()
    note("world", short_name(world) .. " | mode " .. short_name(world.AuthorityGameMode))
    note("role", system:IsStandalone(world) and "standalone" or system:IsServer(world) and "server" or "client")
    note("pawn", short_name(controller.Pawn))

    local driver = world.NetDriver
    if driver:IsValid() then
        note("net driver", driver:GetClass():GetFullName())
        note("connections", string.format("%d client(s), server %s", #driver.ClientConnections,
            short_name(driver.ServerConnection)))
    else
        note("net driver", "none")
    end

    local state = world.GameState
    if state:IsValid() then
        local players = state.PlayerArray
        local pawns = 0
        for i = 1, #players do
            if players[i].PawnPrivate:IsValid() then pawns = pawns + 1 end
        end
        note("players", string.format("%d, with a pawn %d", #players, pawns))
    end
end

-- Positions of every player, to compare what each copy sees.
local function note_positions()
    local state = UEHelpers.GetWorld().GameState
    if not state:IsValid() then return end
    local texts = {}
    for i = 1, #state.PlayerArray do
        local pawn = state.PlayerArray[i].PawnPrivate
        if pawn:IsValid() then
            local at = pawn:K2_GetActorLocation()
            texts[#texts + 1] = string.format("(%.0f %.0f %.0f)%s", at.X, at.Y, at.Z,
                pawn:IsLocallyControlled() and " own" or "")
        end
    end
    table.sort(texts)
    note("positions", table.concat(texts, ", "))
end

-- Calls harmless read-only Steam functions. Account details are never written.
local function describe_steam()
    local function default(class) return StaticFindObject("/Script/SteamCorePro.Default__" .. class) end
    local available = default("SteamUtilities"):IsSteamAvailable()
    say("steam available: " .. tostring(available))
    if not available then return end
    say("steam app id: " .. tostring(default("SteamProUtils"):GetAppID()))
    say("steam signed in: " .. tostring(default("SteamProUser"):BLoggedOn()))
    say("steam overlay: " .. tostring(default("SteamProUtils"):IsOverlayEnabled()))
end

local function describe_net_drivers(when)
    local list = UEHelpers.GetEngine().NetDriverDefinitions
    for i = 1, #list do
        say(string.format("%s: %s = %s, fallback %s", when, list[i].DefName:ToString(),
            list[i].DriverClassName:ToString(), list[i].DriverClassNameFallback:ToString()))
    end
    for _, class in ipairs({ "IpNetDriver", "NetDriverEOSBase" }) do
        for _, object in ipairs(FindAllOf(class) or {}) do say(when .. " object: " .. object:GetFullName()) end
    end
end

-- Failure numbers are Unreal's ENetworkFailure and ETravelFailure.
for path, label in pairs({
    ["/Script/Engine.GameInstance:HandleNetworkError"] = "network error",
    ["/Script/Engine.GameInstance:HandleTravelError"] = "travel error",
    ["/Script/Bodycam.BodycamGameInstance:ReturnToLobby"] = "ReturnToLobby called",
}) do
    step("hook " .. label, RegisterHook, path, function(_, code)
        say(label .. " " .. tostring(code and code:get()))
    end)
end

local command = os.getenv("BDSM_PROBE_COMMAND")
local delay = tonumber(os.getenv("BDSM_PROBE_DELAY") or "20")
local function run_command()
    say("running: " .. command)
    UEHelpers.GetKismetSystemLibrary():ExecuteConsoleCommand(UEHelpers.GetWorld(), command,
        UEHelpers.GetPlayerController())
    describe_net_drivers("after command")
end

local described, ran = false, false
LoopAsync(1000, function()
    ExecuteInGameThread(function()
        step("world", note_world)
        step("positions", note_positions)
        if not described and os.time() - started > 10 then
            described = true
            step("steam", describe_steam)
        end
        if command and not ran and os.time() - started >= delay then
            ran = true
            step("command", run_command)
        end
    end)
    return false
end)
say("probe started")

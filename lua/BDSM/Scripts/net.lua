-- Hosts and joins games directly between players.

local UEHelpers = require("UEHelpers")

local net = {}

-- Makes the game's network driver use plain UDP instead of Epic's relay. The
-- driver's own option: without it, hosting fails because there is no Epic login.
local IP_ONLY = "?bUseIPSockets"

local function open(target, options)
    UEHelpers.GetGameplayStatics():OpenLevel(UEHelpers.GetPlayerController(), FName(target), true, options)
end

function net.host(map)
    open(map, "listen" .. IP_ONLY)
end

function net.join(address)
    open(address, "")
end

-- Opens the main lobby. The game only goes there after signing in to Epic, but
-- the map itself doesn't need that.
function net.lobby()
    open("/Game/Map/Lobby/Lobby", "")
end

-- Tells the game's analytics library to store and send nothing. BDSM blocks its
-- server, so its events pile up, and the game can crash while closing when the
-- library is still busy with them.
function net.stop_analytics()
    local analytics = FindFirstOf("GameAnalytics")
    if not analytics:IsValid() then error("not found") end
    analytics:SetEnabledEventSubmission(false)
end

function net.quit()
    UEHelpers.GetKismetSystemLibrary():QuitGame(
        UEHelpers.GetWorld(), UEHelpers.GetPlayerController(), 0, false)
end

return net

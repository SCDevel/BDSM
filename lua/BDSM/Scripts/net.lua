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

function net.leave()
    open("/Game/Map/LobbyHost/LobbyHost", "")
end

return net

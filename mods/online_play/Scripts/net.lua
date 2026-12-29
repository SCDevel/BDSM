-- Hosts and joins games directly between players.

local game = require("BDSM.game")
local UEHelpers = require("UEHelpers")

local net = {}

-- Makes the game's network driver use plain UDP instead of Epic's relay. The
-- driver's own option: without it, hosting fails because there is no Epic login.
local IP_ONLY = "?bUseIPSockets"

-- Goes through Steam's own servers, so no port has to be forwarded.
local STEAM_DRIVER = "/Script/SteamCoreSockets.SteamCoreSocketsNetDriver"
local game_driver -- the game's own choice

local function use_driver(steam)
    local list = UEHelpers.GetEngine().NetDriverDefinitions
    for index = 1, #list do
        local entry = list[index]
        if entry.DefName:ToString() == "GameNetDriver" then
            game_driver = game_driver or {
                class = entry.DriverClassName:ToString(), fallback = entry.DriverClassNameFallback:ToString(),
            }
            entry.DriverClassName = FName(steam and STEAM_DRIVER or game_driver.class)
            entry.DriverClassNameFallback = FName(steam and STEAM_DRIVER or game_driver.fallback)
            return
        end
    end
    error("the game has no network driver")
end

-- `steam` hosts for friends through Steam instead of by address.
function net.host(map, steam)
    use_driver(steam)
    game.open(map, steam and "listen" or "listen" .. IP_ONLY)
end

-- Takes everyone who is connected along to another map. Only for the host.
function net.travel(map)
    UEHelpers.GetKismetSystemLibrary():ExecuteConsoleCommand(
        UEHelpers.GetWorld(), "servertravel " .. map .. "?listen", UEHelpers.GetPlayerController())
end

function net.join(address)
    use_driver(false)
    game.open(address, "")
end

function net.join_friend(id, port)
    use_driver(true)
    game.open("steam." .. id .. ":" .. port, "")
end

return net

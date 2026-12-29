-- What a host tells others about the game, through Steam: a short text such as
-- "2;7777;27627648;0;tdm;TDM_Airsoft" with the protocol, port, game build, a code
-- for the mods that everyone needs, mode and map. A second text lists those mods, see
-- BDSM/matching.lua. Both come from another computer, so they are checked.
--
-- The protocol is higher than usual if one of those mods can't be read by older versions of
-- BDSM. They refuse any protocol but their own, so they don't download such a mod.

local maps = require("BDSM.maps")
local matching = require("BDSM.matching")

local presence = {}

local ANY = "any" -- in place of the mode in a party, where any mode can follow

-- `mode` is nil if it isn't known, or can still change.
function presence.encode(session, map, mode)
    return table.concat({
        matching.protocol(session, mode), session.running_port, session.build, matching.code(session, mode),
        mode or ANY, map:match("([%w_]+)%f[?\0]"),
    }, ";")
end

-- Returns the described game, or nil if the text doesn't describe one.
function presence.decode(text)
    local protocol, rest = text:match("^(%d%d?%d?);(.+)$")
    if not protocol then return nil end
    local port, build, mods, mode, map = rest:match("^(%d+);(%w+);(%w+);(%w+);([%w_]+)$")
    port = math.tointeger(tonumber(port))
    if not port or port < 1 or port > 65535 then port = nil end
    return {
        protocol = tonumber(protocol), port = port, build = build, mods = mods, map = map,
        mode = mode and maps.is_mode(mode) and mode or nil,
    }
end

-- Returns why this player can't join the game, or nil. `wanted`: the mods that
-- the host lists, if known. If something can be done about mods that differ, also
-- returns the list of those.
function presence.problem(session, game, wanted)
    if game.protocol > session.newest_protocol then
        return "Can't join: the host or its mods require a newer version of BDSM. Update BDSM, then join again."
    end
    if game.protocol < session.protocol then
        return "Can't join: the host uses an older version of BDSM. The host has to update BDSM."
    end
    if not game.port then
        return "Can't join: the host uses a different version of BDSM. All players need the same version."
    end
    if game.build ~= session.build then
        return ("Can't join: the host has a different version of Bodycam (build %s, yours is %s). Update the game in Steam."):format(
            game.build, session.build)
    end
    if game.mods == matching.code(session, game.mode) then return nil end
    -- Without mods the code alone says enough.
    local list = matching.differences(session, game.mods == "0" and {} or wanted or {}, game.mode)
    if #list == 0 or not wanted and game.mods ~= "0" then
        return "Can't join: the host uses different mods. All players need the same mods and versions, turned on."
    end
    local lines = {}
    for index, item in ipairs(list) do lines[index] = item.name .. ": " .. item.text end
    return "Can't join. These mods don't match:\n" .. table.concat(lines, "\n") .. "\nThen restart the game through BDSM.",
        list
end

return presence

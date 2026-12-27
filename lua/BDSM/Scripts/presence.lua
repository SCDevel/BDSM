-- What a host tells friends about the game, through Steam: a short text such as
-- "1;7777;27627648;0;TDM_Airsoft" with the protocol, port, game build, mods that
-- everyone needs, and map. It comes from another computer, so it is checked.

local presence = {}

-- Returns the same text for the same mods, or "0" without any.
local function mods_text(session)
    local list = {}
    for _, mod in ipairs(session.mods) do
        if mod.running and mod.required then list[#list + 1] = mod.id .. ":" .. tostring(mod.hash) end
    end
    if #list == 0 then return "0" end
    table.sort(list)
    local sum = 5381
    for _, byte in ipairs({ table.concat(list, ","):byte(1, -1) }) do sum = (sum * 33 + byte) & 0xFFFFFFFF end
    return ("%dx%08x"):format(#list, sum)
end

function presence.encode(session, map)
    return table.concat({
        session.protocol, session.running_port, session.build, mods_text(session), map:match("([%w_]+)$"),
    }, ";")
end

-- Returns the described game, or nil if the text doesn't describe one.
function presence.decode(text)
    local protocol, rest = text:match("^(%d%d?%d?);(.+)$")
    if not protocol then return nil end
    local port, build, mods, map = rest:match("^(%d+);(%w+);(%w+);([%w_]+)$")
    port = math.tointeger(tonumber(port))
    if not port or port < 1 or port > 65535 then port = nil end
    return { protocol = tonumber(protocol), port = port, build = build, mods = mods, map = map }
end

-- Returns why this player can't join the game, or nil.
function presence.problem(session, game)
    if game.protocol ~= session.protocol or not game.port then
        return "Your friend uses a different version of BDSM. Both of you need the same."
    end
    if game.build ~= session.build then
        return "Your friend has a different version of Bodycam. Both of you need the same."
    end
    if game.mods ~= mods_text(session) then
        return "Your friend's game uses different mods. Both of you need the same ones, turned on."
    end
end

return presence

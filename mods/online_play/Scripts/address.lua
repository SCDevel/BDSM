-- Reads the address a player types to join a game.

local address = {}

address.DEFAULT_PORT = 7777

-- Returns "ip:port", or nil and what is wrong. Only plain IPv4 is accepted: the
-- text becomes part of a game URL, and names would need a DNS lookup.
function address.parse(text)
    local ip, port = text:match("^(%d+%.%d+%.%d+%.%d+):(%d+)$")
    if not ip then ip, port = text:match("^(%d+%.%d+%.%d+%.%d+)$"), address.DEFAULT_PORT end
    if not ip then return nil, "'" .. text .. "' is not an address like 192.168.1.20 or 192.168.1.20:7777" end
    for part in ip:gmatch("%d+") do
        if #part > 3 or tonumber(part) > 255 then return nil, "'" .. ip .. "' is not a valid IP address" end
    end
    port = math.tointeger(tonumber(port))
    if not port or port < 1 or port > 65535 then return nil, "the port must be between 1 and 65535" end
    return ip .. ":" .. port
end

return address

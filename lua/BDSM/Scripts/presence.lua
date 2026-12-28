-- What a host tells others about the game, through Steam: a short text such as
-- "1;7777;27627648;0;TDM_Airsoft" with the protocol, port, game build, a code for
-- the mods that everyone needs, and map. A second text lists those mods, such as
-- "zombies=0.7.0=b25e57aa". Both come from another computer, so they are checked.

local presence = {}

local LONGEST = 255 -- what Steam accepts for one text
local HASH = 8 -- how much of a mod's hash is enough to tell versions apart

local function counts(mod) return mod.running and mod.required end

-- Returns the same text for the same mods, or "0" without any.
local function mods_text(session)
    local list = {}
    for _, mod in ipairs(session.mods) do
        if counts(mod) then list[#list + 1] = mod.id .. ":" .. tostring(mod.hash) end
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

-- Lists the mods that everyone needs. Empty if there are none, or too many.
function presence.encode_mods(session)
    local list = {}
    for _, mod in ipairs(session.mods) do
        if counts(mod) then list[#list + 1] = ("%s=%s=%s"):format(mod.id, mod.version, mod.hash:sub(1, HASH)) end
    end
    local text = table.concat(list, ",")
    return #text <= LONGEST and text or ""
end

-- Returns the listed mods by ID, or nil if the text is not such a list.
function presence.decode_mods(text)
    local list = {}
    for item in text:gmatch("[^,]+") do
        local id, version, hash = item:match("^([%w_-]+)=([%w.+-]+)=(%x+)$")
        if not id or #id > 64 or #version > 32 then return nil end
        list[id] = { version = version, hash = hash }
    end
    return next(list) and list or nil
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

-- What to do about each mod that differs from the host's.
local function differences(session, wanted)
    local lines, seen = {}, {}
    local function add(name, text) lines[#lines + 1] = name .. ": " .. text end
    for _, mod in ipairs(session.mods) do
        local host = wanted[mod.id]
        seen[mod.id] = true
        if host and host.version ~= mod.version then
            add(mod.name, ("the host has version %s, you have %s."):format(host.version, mod.version))
        elseif host and host.hash ~= mod.hash:sub(1, HASH) then
            add(mod.name, "your files are not the same as the host's. Install the mod again.")
        elseif host and not mod.running then
            add(mod.name, mod.status == "on" and "it is on, but only runs after a restart." or "turn it on under MODS.")
        elseif not host and counts(mod) then
            add(mod.name, mod.status == "on" and "the host doesn't use it. Turn it off under MODS."
                or "it is off, but still runs until a restart.")
        end
    end
    local missing = {}
    for id in pairs(wanted) do
        if not seen[id] then missing[#missing + 1] = id end
    end
    table.sort(missing)
    for _, id in ipairs(missing) do add(id, ("you don't have this mod. The host uses version %s."):format(wanted[id].version)) end
    return lines
end

-- Returns why this player can't join the game, or nil. `wanted`: the mods that
-- the host lists, if known.
function presence.problem(session, game, wanted)
    if game.protocol ~= session.protocol or not game.port then
        return "Can't join: the host uses a different version of BDSM. Everyone in a game needs the same version."
    end
    if game.build ~= session.build then
        return ("Can't join: the host has a different version of Bodycam (build %s, yours is %s). Update the game in Steam."):format(
            game.build, session.build)
    end
    if game.mods == mods_text(session) then return nil end
    -- Without mods the code alone says enough.
    local lines = differences(session, game.mods == "0" and {} or wanted or {})
    if #lines == 0 or not wanted and game.mods ~= "0" then
        return "Can't join: the host uses different mods. Everyone in a game needs the same ones, in the same version and turned on."
    end
    return "Can't join, because of these mods:\n" .. table.concat(lines, "\n") .. "\nThen restart the game through BDSM."
end

return presence

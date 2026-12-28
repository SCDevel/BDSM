-- What a host tells others about the game, through Steam: a short text such as
-- "2;7777;27627648;0;tdm;TDM_Airsoft" with the protocol, port, game build, a code
-- for the mods that everyone needs, mode and map. A second text lists those mods,
-- such as "zombies_extended=0.7.0=b25e57aa". Both come from another computer, so they are
-- checked.

local maps = require("maps")
local mods = require("mods")

local presence = {}

local ANY = "any" -- in place of the mode in a party, where any mode can follow

local LONGEST = 255 -- what Steam accepts for one text
local HASH = 8 -- how much of a mod's hash is enough to tell versions apart

-- Whether everyone needs the mod in this mode. Without a known mode, all count.
local function counts(mod, mode)
    if not mod.running or not mod.required then return false end
    if not mode or #mod.modes == 0 then return true end
    for _, one in ipairs(mod.modes) do
        if one == mode then return true end
    end
    return false
end

-- Returns the same text for the same mods, or "0" without any.
local function mods_text(session, mode)
    local list = {}
    for _, mod in ipairs(session.mods) do
        if counts(mod, mode) then list[#list + 1] = mod.id .. ":" .. tostring(mod.hash) end
    end
    if #list == 0 then return "0" end
    table.sort(list)
    local sum = 5381
    for _, byte in ipairs({ table.concat(list, ","):byte(1, -1) }) do sum = (sum * 33 + byte) & 0xFFFFFFFF end
    return ("%dx%08x"):format(#list, sum)
end

-- `mode` is nil if it isn't known, or can still change.
function presence.encode(session, map, mode)
    return table.concat({
        session.protocol, session.running_port, session.build, mods_text(session, mode), mode or ANY,
        map:match("([%w_]+)$"),
    }, ";")
end

-- Lists the mods that everyone needs. Empty if there are none, or too many.
function presence.encode_mods(session, mode)
    local list = {}
    for _, mod in ipairs(session.mods) do
        if counts(mod, mode) then list[#list + 1] = ("%s=%s=%s"):format(mod.id, mod.version, mod.hash:sub(1, HASH)) end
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
    local port, build, mods, mode, map = rest:match("^(%d+);(%w+);(%w+);(%w+);([%w_]+)$")
    port = math.tointeger(tonumber(port))
    if not port or port < 1 or port > 65535 then port = nil end
    return {
        protocol = tonumber(protocol), port = port, build = build, mods = mods, map = map,
        mode = mode and maps.is_mode(mode) and mode or nil,
    }
end

-- Returns the mod with this ID if everyone in the mode needs it, or nil.
function presence.needed(session, id, mode)
    for _, mod in ipairs(session.mods) do
        if mod.id == id and counts(mod, mode) then return mod end
    end
end

-- Lists each mod that differs from the host's: its `id` and `name`, the host's
-- version and hash as `host`, this player's `mod`, a `text` about it, and a `kind`:
--   missing          this player doesn't have it
--   version, files   the host has another copy
--   off, extra       only the host uses it, or only this player
--   blocked          turned on, but something it needs is missing
--   restart          fine from the next start on
function presence.differences(session, wanted, mode)
    local list, seen = {}, {}
    for _, mod in ipairs(session.mods) do
        local host = wanted[mod.id]
        local copy = mod.installed or mod -- on the disk
        local kind, text
        seen[mod.id] = true
        if host and host.version ~= copy.version then
            kind, text = "version", ("the host has version %s, you have %s."):format(host.version, copy.version)
        elseif host and host.hash ~= copy.hash:sub(1, HASH) then
            kind, text = "files", "your files differ from the host's."
        elseif host and mod.status ~= "on" then
            kind, text = "off", "turned off. Turn it on under MODS."
        elseif host and (mod.assets_ready == false or mods.unmet(session, mod)) then
            local unmet = mods.unmet(session, mod)
            kind = "blocked"
            text = "turned on, but can't run. Requires " .. (unmet or "files that are missing") .. "."
        elseif host and (mod.installed or not mod.running) then
            kind, text = "restart", "turned on. Restart required."
        elseif not host and counts(mod, mode) then
            if mod.status == "on" then
                kind, text = "extra", "not used by the host. Turn it off under MODS."
            else
                kind, text = "restart", "turned off. Restart required."
            end
        end
        if kind then
            list[#list + 1] = { id = mod.id, name = mod.name, kind = kind, text = text, host = host, mod = mod }
        end
    end
    local missing = {}
    for id in pairs(wanted) do
        if not seen[id] then missing[#missing + 1] = id end
    end
    table.sort(missing)
    for _, id in ipairs(missing) do
        list[#list + 1] = { id = id, name = id, kind = "missing", host = wanted[id],
            text = ("not installed. The host uses version %s."):format(wanted[id].version) }
    end
    return list
end

-- Returns why this player can't join the game, or nil. `wanted`: the mods that
-- the host lists, if known. If something can be done about mods that differ, also
-- returns the list of those.
function presence.problem(session, game, wanted)
    if game.protocol ~= session.protocol or not game.port then
        return "Can't join: the host uses a different version of BDSM. All players need the same version."
    end
    if game.build ~= session.build then
        return ("Can't join: the host has a different version of Bodycam (build %s, yours is %s). Update the game in Steam."):format(
            game.build, session.build)
    end
    if game.mods == mods_text(session, game.mode) then return nil end
    -- Without mods the code alone says enough.
    local list = presence.differences(session, game.mods == "0" and {} or wanted or {}, game.mode)
    if #list == 0 or not wanted and game.mods ~= "0" then
        return "Can't join: the host uses different mods. All players need the same mods and versions, turned on."
    end
    local lines = {}
    for index, item in ipairs(list) do lines[index] = item.name .. ": " .. item.text end
    return "Can't join. These mods don't match:\n" .. table.concat(lines, "\n") .. "\nThen restart the game through BDSM.",
        list
end

return presence

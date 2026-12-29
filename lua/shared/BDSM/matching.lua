-- Compares the mods of two players. Everyone in a game needs the same ones. See
-- docs/api/mods.md. The texts come from other computers, so they are checked.

local installed = require("BDSM.installed")

local matching = {}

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
function matching.code(session, mode)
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

-- Returns the lowest protocol of a BDSM that can use all of these mods.
function matching.protocol(session, mode)
    local protocol = session.protocol
    for _, mod in ipairs(session.mods) do
        if counts(mod, mode) then protocol = math.max(protocol, mod.protocol or 0) end
    end
    return protocol
end

-- Lists the mods that everyone needs, such as "zombies_extended=0.7.0=b25e57aa". Empty
-- if there are none.
local function describe(session, mode)
    local list = {}
    for _, mod in ipairs(session.mods) do
        if counts(mod, mode) then list[#list + 1] = ("%s=%s=%s"):format(mod.id, mod.version, mod.hash:sub(1, HASH)) end
    end
    return table.concat(list, ",")
end

-- The same for Steam, which only takes short texts. Also empty if there are too many.
function matching.encode(session, mode)
    local text = describe(session, mode)
    return #text <= LONGEST and text or ""
end

-- Returns the listed mods by ID, or nil if the text is not such a list.
function matching.decode(text)
    local list = {}
    for item in text:gmatch("[^,]+") do
        local id, version, hash = item:match("^([%w_-]+)=([%w.+-]+)=(%x+)$")
        if not id or #id > 64 or #version > 32 then return nil end
        list[id] = { version = version, hash = hash }
    end
    return next(list) and list or nil
end

-- Returns the mod with this ID if everyone in the mode needs it, or nil.
function matching.needed(session, id, mode)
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
function matching.differences(session, wanted, mode)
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
        elseif host and (mod.assets_ready == false or installed.unmet(session, mod)) then
            local unmet = installed.unmet(session, mod)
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

---The mods that everyone in a game with this player needs, as a text for another player.
---@param mode? string a game mode, as in `bdsm host`; nil for all modes
---@return string text empty if there are none
function matching.mods_text(mode) return describe({ mods = installed.list() }, mode) end

---Compares this player's mods with another player's `mods_text`.
---@param text string
---@param mode? string
---@return table[]? differences each has `id`, `name`, `kind` and `text`; empty if all
---match, nil if the text is not valid
function matching.compare_mods(text, mode)
    local wanted = text == "" and {} or matching.decode(text)
    return wanted and matching.differences({ mods = installed.list() }, wanted, mode)
end

return matching

-- Names of the game modes and maps that ship with Bodycam (build 27627648), and those
-- that mods add. Not for mods: this can change in any version. Mods use BDSM.add_map
-- and BDSM.add_mode, see custom.lua.

local core = require("BDSM.core")

local maps = {}

-- In the order of the menu. src/mods.rs has the same list.
local OWN_MODES = { "tdm", "dm", "gg", "hp", "vs", "bb", "wm", "zb" }

local MODES = {
    tdm = { folder = "TeamDeathmatch", prefix = "TDM" },
    dm = { folder = "DeathMatch", prefix = "DM" },
    gg = { folder = "GunGame", prefix = "GG" },
    hp = { folder = "Hardpoint", prefix = "HP" },
    vs = { folder = "Versus", prefix = "VS" },
    bb = { folder = "BodyBomb", prefix = "BB" },
    wm = { folder = "Wingman", prefix = "WM" },
    zb = { folder = "Zombie", prefix = "ZB" },
}

-- The host's game knows its mode by one of these, on any map.
local CLASSES = {
    gm_teamdeathmatch_c = "tdm", gm_deathmatch_c = "dm", gm_gungame_c = "gg", gm_hardpoint_c = "hp",
    gm_versus_c = "vs", gm_bodybomb_c = "bb", gm_wingman_c = "wm", gm_zombie_c = "zb",
}

-- The other way round, for a mode on a map that doesn't have it.
local PATHS = {
    tdm = "GM_TeamDeathMatch", dm = "GM_Deathmatch", gg = "GM_GunGame", hp = "GM_Hardpoint",
    vs = "GM_Versus", bb = "GM_BodyBomb", wm = "GM_Wingman",
}
local function class_path(mode)
    if mode == "zb" then return "/Game/GM/Zombie/Gamemode/GM_Zombie.GM_Zombie_C" end
    return ("/Game/GM/Gamemode/%s.%s_C"):format(PATHS[mode], PATHS[mode])
end

local LOBBY_CLASS = "/Game/GM/Gamemode/GM_Lobby.GM_Lobby_C"

local TRENCHES = "Main_Trenches_Level_Design"

-- Map name -> modes that have it.
local MAPS = {
    Airsoft = "tdm dm gg hp vs bb wm",
    Asylum = "zb",
    BombHouse = "tdm dm gg hp vs bb",
    CQB = "tdm dm gg hp vs",
    Hospital = "tdm dm gg hp vs bb",
    Paintball = "tdm dm gg hp vs bb wm",
    PublicPool = "tdm dm gg hp vs bb wm",
    Rome = "tdm dm gg vs bb wm",
    RussianBuilding = "tdm dm gg hp vs bb wm",
    TheBackrooms = "tdm dm gg vs",
    Trenches = "tdm dm hp vs zb",
    Village = "zb",
    WornHouse = "tdm dm gg hp vs wm",
}

local function has(modes, mode) return (" " .. modes .. " "):find(" " .. mode .. " ", 1, true) ~= nil end

local function path_of(name, mode)
    local file = name == "Trenches" and TRENCHES or name
    return "/Game/GM_Maps/" .. MODES[mode].folder .. "/" .. MODES[mode].prefix .. "_" .. file
end

-- The game's own spelling of a map's name, or nil.
function maps.game_map(name)
    for known in pairs(MAPS) do
        if known:lower() == tostring(name):lower() then return known end
    end
end

-- What mods added, in the order of their first time. A mod that starts again replaces its own.
local function added(kind)
    local list, places = {}, {}
    for line in (core.get(core.CUSTOM) or ""):gmatch("[^\n]+") do
        local one = core.unpack(line)
        if one.kind == kind then
            local place = places[one.id] or #list + 1
            places[one.id], list[place] = place, one
        end
    end
    return list
end

local function find_added(kind, name)
    for _, one in ipairs(added(kind)) do
        if one.id == name:lower() or one.name:lower() == name:lower() then return one end
    end
end

-- Adds a map or mode of a mod: `kind` "map" or "mode", `mod`, `id`, `name`. A map has a `base`,
-- which is a map of the game, and `modes`. A mode has a `base`, which is a mode of the game, and
-- `maps`, or nil for all maps with that mode. Returns what is wrong, or nil.
function maps.add(entry)
    local kind = entry.kind
    for _, name in ipairs({ entry.id, entry.name }) do
        local taken = find_added(kind, name)
        if taken and (taken.mod ~= entry.mod or taken.id ~= entry.id) then
            return ("the mod '%s' already has a %s '%s'"):format(taken.mod, kind, name)
        end
        local own = kind == "map" and maps.game_map(name)
        if kind == "mode" then
            for _, mode in ipairs(OWN_MODES) do
                if name:lower() == mode or name:lower() == maps.mode_name(mode):lower() then own = mode end
            end
        end
        if own then return ("the game already has a %s '%s'"):format(kind, name) end
    end
    core.append(core.CUSTOM, core.pack(entry))
end

-- All modes in the order of the menu: `id` and `name`.
function maps.modes()
    local list = {}
    for _, mode in ipairs(OWN_MODES) do list[#list + 1] = { id = mode, name = maps.mode_name(mode) } end
    for _, one in ipairs(added("mode")) do list[#list + 1] = { id = one.id, name = one.name } end
    return list
end

local function contains(list, wanted)
    for _, one in ipairs(list) do
        if one == wanted then return true end
    end
    return false
end

-- Whether a map can be played in a mode. `custom` is the mode's entry if a mod added it.
local function fits(map, mode, custom)
    local own_map = type(map) == "string"
    if custom and custom.maps then return contains(custom.maps, own_map and map or map.id) end
    if own_map then return has(MAPS[map], mode) end
    return contains(map.modes, mode)
end

-- Returns what to open for a mode and a map, or nil and what is wrong. That is the package path
-- of a map, with options behind it, see `maps.split`.
function maps.find(mode_name, map_name)
    local mode, custom = mode_name:lower(), nil
    if not MODES[mode] then
        custom = find_added("mode", mode_name)
        if not custom then return nil, "unknown mode '" .. mode_name .. "'" end
        mode = custom.base
    end
    local map = maps.game_map(map_name) or find_added("map", map_name)
    if not map then return nil, "unknown map '" .. map_name .. "'" end
    local own_map = type(map) == "string"
    if not fits(map, mode, custom) then
        local name = own_map and map or map.name
        if custom then return nil, custom.name .. " can't be played on " .. name end
        return nil, name .. " has no " .. mode .. " version (it has: "
            .. (own_map and MAPS[map] or table.concat(map.modes, " ")) .. ")"
    end
    local base, options = own_map and map or map.base, ""
    local from = mode
    if not has(MAPS[base], mode) then
        from = MAPS[base]:match("%l+")
        options = "?game=" .. class_path(mode)
    end
    if not own_map then options = options .. "?BDSMMap=" .. map.id end
    if custom then options = options .. "?BDSMMode=" .. custom.id end
    return path_of(base, from) .. options
end

-- Returns what to open for the first map that a mod added, in its first mode, or nil.
function maps.of_mod(mod)
    for _, map in ipairs(added("map")) do
        if map.mod == mod then return (maps.find(map.modes[1], map.id)) end
    end
end

-- Takes a result of `maps.find` apart: the path, the options for the game, and what a mod
-- added to it: `{ path, map, mode }` with the IDs, or nil.
function maps.split(target)
    local path, options = target:match("^([^?]*)(.*)$")
    local map, mode = options:match("%?BDSMMap=([%w_-]+)"), options:match("%?BDSMMode=([%w_-]+)")
    options = options:gsub("%?BDSM%a+=[%w_-]+", "")
    return path, options, (map or mode) and { path = path, map = map, mode = mode } or nil
end

-- The class of the game mode that a map of the game has by itself. `path` is its package path.
function maps.own_class(path)
    local prefix = path:match("([^/_]+)_[^/]*$")
    for mode, one in pairs(MODES) do
        if one.prefix == prefix then return class_path(mode) end
    end
    return LOBBY_CLASS
end

-- What to call it in a text.
function maps.title(target)
    local path, _, custom = maps.split(target)
    local map = custom and custom.map and find_added("map", custom.map)
    return map and map.name or path:match("[^/]+$")
end

-- Tells the mods that the map which is opened next is one of theirs, or that it isn't. Returns
-- the path and the options for the game.
function maps.opening(target)
    local path, options, custom = maps.split(target)
    custom = custom or {}
    custom.number = core.next_number()
    core.set(core.OPENING, core.pack(custom))
    maps.set_ground(custom.map or custom.mode)
    return path, options
end

-- Whether a mod can make places walkable on the next map that is loaded: 2 allows it, and the
-- game itself has 1.
function maps.set_ground(open)
    local ground = StaticFindObject("/Script/NavigationSystem.Default__RecastNavMesh")
    if core.valid(ground) then ground.RuntimeGeneration = open and 2 or 1 end
end

function maps.is_mode(name) return MODES[name] ~= nil end

-- Returns the mode that a class of the game stands for, or nil.
function maps.mode_of_class(name) return CLASSES[name:lower()] end

-- Returns the name of a mode, such as "Team Deathmatch".
function maps.mode_name(mode)
    return (MODES[mode].folder:gsub("(%l)(%u)", "%1 %2"))
end

-- Returns the names of the maps for a mode, those of the game first, in alphabetical order.
function maps.with_mode(id)
    local names, more = {}, {}
    local custom = not MODES[id] and find_added("mode", id) or nil
    local mode = custom and custom.base or id
    for name in pairs(MAPS) do
        if fits(name, mode, custom) then names[#names + 1] = name end
    end
    for _, map in ipairs(added("map")) do
        if fits(map, mode, custom) then more[#more + 1] = map.name end
    end
    table.sort(names)
    table.sort(more)
    table.move(more, 1, #more, #names + 1, names)
    return names
end

-- Returns one line of text per map and per added mode, those of the game first.
function maps.list()
    local lines = {}
    for name, modes in pairs(MAPS) do lines[#lines + 1] = name .. ": " .. modes end
    table.sort(lines)
    for _, map in ipairs(added("map")) do
        lines[#lines + 1] = ("%s (%s): %s"):format(map.id, map.name, table.concat(map.modes, " "))
    end
    for _, mode in ipairs(added("mode")) do
        lines[#lines + 1] = ("mode %s (%s): %s"):format(mode.id, mode.name,
            mode.maps and table.concat(mode.maps, " ") or "all maps with " .. mode.base)
    end
    return lines
end

return maps

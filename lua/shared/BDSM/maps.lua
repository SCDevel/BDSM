-- Names of the game modes and maps that ship with Bodycam (build 27627648). Not for
-- mods: this can change in any version.

local maps = {}

-- In the order of the menu. src/mods.rs has the same list.
maps.MODES = { "tdm", "dm", "gg", "hp", "vs", "bb", "wm", "zb" }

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

-- Returns the package path of a map, or nil and what is wrong.
function maps.find(mode_name, map_name)
    local mode = MODES[mode_name:lower()]
    if not mode then return nil, "unknown mode '" .. mode_name .. "'" end
    for name, modes in pairs(MAPS) do
        if name:lower() == map_name:lower() then
            if not (" " .. modes .. " "):find(" " .. mode_name:lower() .. " ", 1, true) then
                return nil, name .. " has no " .. mode_name:lower() .. " version (it has: " .. modes .. ")"
            end
            local file = name == "Trenches" and TRENCHES or name
            return "/Game/GM_Maps/" .. mode.folder .. "/" .. mode.prefix .. "_" .. file
        end
    end
    return nil, "unknown map '" .. map_name .. "'"
end

function maps.is_mode(name) return MODES[name] ~= nil end

-- Returns the mode that a class of the game stands for, or nil.
function maps.mode_of_class(name) return CLASSES[name:lower()] end

-- Returns the name of a mode, such as "Team Deathmatch".
function maps.mode_name(mode)
    return (MODES[mode].folder:gsub("(%l)(%u)", "%1 %2"))
end

-- Returns the names of the maps that have a mode, in alphabetical order.
function maps.with_mode(mode)
    local names = {}
    for name, modes in pairs(MAPS) do
        if (" " .. modes .. " "):find(" " .. mode .. " ", 1, true) then names[#names + 1] = name end
    end
    table.sort(names)
    return names
end

-- Returns one line of text per map, in alphabetical order.
function maps.list()
    local lines = {}
    for name, modes in pairs(MAPS) do lines[#lines + 1] = name .. ": " .. modes end
    table.sort(lines)
    return lines
end

return maps

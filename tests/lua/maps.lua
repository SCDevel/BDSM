-- Maps and modes of mods, with stand-ins for UE4SS and the game. Run from the repository:
-- lua tests/lua/maps.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;mods/online_play/Scripts/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function fails(part, run, ...)
    local ok, problem = pcall(run, ...)
    if ok then error("wanted a failure: " .. part, 2) end
    if not tostring(problem):find(part, 1, true) then error(tostring(problem) .. "\nwanted: " .. part, 2) end
end

local printed, real_print = {}, print
function print(text) printed[#printed + 1] = text end

-- UE4SS and the game -------------------------------------------------------------

local shared, later, arrivals = {}, {}, {}
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
local loops = {}
function LoopInGameThreadWithDelay(_, run)
    loops[#loops + 1] = run
    return #loops
end
function CancelDelayedAction(loop) loops[loop] = false end
function RegisterHook() end
function FName(text) return text end
local function tick(times)
    for _ = 1, times or 1 do
        local waiting = later
        later = {}
        for _, run in ipairs(waiting) do run() end
    end
end

local address = 0
local function object(fields)
    address = address + 1
    local own = address
    fields.IsValid = fields.IsValid or function() return true end
    fields.GetAddress = function() return own end
    fields.GetFName = function() return { ToString = function() return fields.name or "?" end } end
    fields.K2_DestroyActor = function(self) self.bActorIsBeingDestroyed = true end
    return fields
end
local ground = object({ RuntimeGeneration = 1 })
local classes = { ["/Script/NavigationSystem.Default__RecastNavMesh"] = ground }
function StaticFindObject(path)
    classes[path] = classes[path] or object({ path = path, name = path:match("[^.]+$") })
    return classes[path]
end
function LoadAsset(path) return StaticFindObject(path) end
local present = {} -- what FindAllOf finds
function FindAllOf(name) return present[name] end

local world
package.loaded.UEHelpers = { GetWorld = function() return world end, GetPlayerController = function() end }

local sent = {}
package.loaded["BDSM.channel"] = nil
local topics = {}
package.loaded["BDSM.channel"] = {
    listen = function(topic, run) topics[topic] = run end,
    tell = function(topic, text, player) sent[#sent + 1] = { topic, text, player } return true end,
}
local now = {}
package.loaded["BDSM.game"] = { now = function() return now end, on_arrive = function(run) arrivals[#arrivals + 1] = run end }

local core = require("BDSM.core")
local session = { mods = {
    { id = "my-mod", name = "My Mod", status = "on", required = true },
    { id = "small", name = "Small", status = "on", required = false },
} }
function core.session() return session end
local maps, custom = require("BDSM.maps"), require("BDSM.custom")

-- Adding -----------------------------------------------------------------------

local heard, matches = {}, {}
local function start(match) matches[#matches + 1] = match end
local map = custom.add_map("my-mod", { id = "bunker", name = "The Bunker", base = "asylum", on_start = start })
local mode = custom.add_mode("my-mod", { id = "hardcore", name = "Hardcore", base = "zb", on_start = start })
custom.add_mode("my-mod", { id = "yard", name = "Yard Fight", base = "tdm", maps = { "asylum", "bunker" } })
map:on_event("power", function(event) heard[#heard + 1] = "map " .. tostring(event.value) end)
mode:on_event("power", function(event) heard[#heard + 1] = "mode " .. event.name end)
map:on_event("broken", function() error("on purpose") end)

local fine = { id = "x", name = "X", base = "Asylum" }
local function with(key, value)
    local copy = {}
    for name, one in pairs(fine) do copy[name] = one end
    copy[key] = value
    return copy
end
fails("knows no mod", custom.add_map, "gone", fine)
fails('side = "required"', custom.add_map, "small", fine)
for _, id in ipairs({ "", "A", "a b", "a?b", "../a", "-a", ("a"):rep(41) }) do
    fails("the id of a map", custom.add_map, "my-mod", with("id", id))
end
fails("needs a name", custom.add_map, "my-mod", with("name", " "))
fails("a map of the game", custom.add_map, "my-mod", with("base", "nope"))
fails("unknown mode", custom.add_map, "my-mod", with("modes", { "zb", "nope" }))
fails("at least one mode", custom.add_map, "my-mod", with("modes", {}))
fails("already has a map 'CQB'", custom.add_map, "my-mod", with("name", "CQB"))
fails("already has a map 'the bunker'", custom.add_map, "my-mod", with("name", "the bunker"))
fails("must be a function", custom.add_map, "my-mod", with("on_start", 1))
fails("a mode of the game", custom.add_mode, "my-mod", fine)
fails("already has a mode", custom.add_mode, "small", { id = "hardcore", name = "Other", base = "zb" })
fails("already has a mode 'Death Match'", custom.add_mode, "small", { id = "d", name = "Death Match", base = "zb" })
fails("name of an event", map.on_event, map, "a b", start)
fails("needs a function", map.on_event, map, "a")

-- The list ---------------------------------------------------------------------

local ASYLUM = "/Game/GM_Maps/Zombie/ZB_Asylum"
same(maps.find("zb", "asylum"), ASYLUM)
same(maps.find("zb", "bunker"), ASYLUM .. "?BDSMMap=bunker")
same(maps.of_mod("my-mod"), ASYLUM .. "?BDSMMap=bunker")
same(maps.of_mod("small"), nil)
same(maps.find("zb", "The Bunker"), ASYLUM .. "?BDSMMap=bunker")
same(maps.find("hardcore", "bunker"), ASYLUM .. "?BDSMMap=bunker?BDSMMode=hardcore")
same(maps.find("Hardcore", "village"), "/Game/GM_Maps/Zombie/ZB_Village?BDSMMode=hardcore")
local far = maps.find("yard", "Asylum")
same(far, ASYLUM .. "?game=/Game/GM/Gamemode/GM_TeamDeathMatch.GM_TeamDeathMatch_C?BDSMMode=yard")
same(select(2, maps.find("yard", "cqb")), "Yard Fight can't be played on CQB")
same(select(2, maps.find("tdm", "bunker")), "The Bunker has no tdm version (it has: zb)")
same(#maps.modes(), 10)
same(maps.modes()[9].name, "Hardcore")
same(table.concat(maps.with_mode("zb"), ","), "Asylum,Trenches,Village,The Bunker")
same(table.concat(maps.with_mode("yard"), ","), "Asylum,The Bunker")
same(#maps.list(), 16)
same(maps.title(maps.find("zb", "bunker")), "The Bunker")
same(maps.title(ASYLUM), "ZB_Asylum")
local path, options, added = maps.split(far)
same(path, ASYLUM)
same(options, "?game=/Game/GM/Gamemode/GM_TeamDeathMatch.GM_TeamDeathMatch_C")
same(added.mode, "yard")
same(select(3, maps.split(ASYLUM)), nil)
-- Each map can name its own mode.
same(maps.own_class("/Game/GM_Maps/Zombie/ZB_Main_Trenches_Level_Design"), "/Game/GM/Zombie/Gamemode/GM_Zombie.GM_Zombie_C")
same(maps.own_class("/Game/GM_Maps/TeamDeathmatch/TDM_CQB"), "/Game/GM/Gamemode/GM_TeamDeathMatch.GM_TeamDeathMatch_C")
same(maps.own_class("/Game/Map/Lobby/Lobby"), "/Game/GM/Gamemode/GM_Lobby.GM_Lobby_C")
do
    local ran
    world = object({ AuthorityGameMode = object({ OptionsString = { ToString = function() return "?listen?game=/x" end } }) })
    local helpers = package.loaded.UEHelpers
    helpers.GetKismetSystemLibrary = function()
        return { ExecuteConsoleCommand = function(_, _, command) ran = command end }
    end
    local net = require("net")
    net.travel(far)
    same(ran, "servertravel " .. ASYLUM .. "?listen?game=/Game/GM/Gamemode/GM_TeamDeathMatch.GM_TeamDeathMatch_C")
    net.travel("/Game/Map/Lobby/Lobby")
    same(ran, "servertravel /Game/Map/Lobby/Lobby?listen?game=/Game/GM/Gamemode/GM_Lobby.GM_Lobby_C")
    world.AuthorityGameMode = nil
    net.travel(ASYLUM)
    same(ran, "servertravel " .. ASYLUM .. "?listen")
end
-- Friends are only told the name of the file, which older versions of BDSM can read.
local presence = require("presence")
session.protocol, session.newest_protocol, session.running_port, session.build = 3, 4, 7777, "1"
same(presence.decode(presence.encode(session, maps.find("zb", "bunker"), "zb")).map, "ZB_Asylum")
same(presence.decode(presence.encode(session, far, "tdm")).map, "ZB_Asylum")
-- A mod that starts again replaces its own.
custom.add_map("my-mod", { id = "bunker", name = "The Bunker", base = "asylum", on_start = start }).events = map.events
same(#maps.list(), 16)

-- The host -----------------------------------------------------------------------

local function arrive(place, role, file)
    world, now = object({}), { place = place, role = role, map = file }
    for _, run in ipairs(arrivals) do run(now) end
end
same(#arrivals, 1)
arrive("lobby", "alone", "Lobby")
same(#matches, 0)
maps.opening(maps.find("hardcore", "bunker"))
same(ground.RuntimeGeneration, 2)
arrive("match", "host", "ZB_Asylum")
same(ground.RuntimeGeneration, 1)
same(#matches, 2)
local match = matches[1]
same(match, matches[2])
same(match.map, "bunker")
same(match.mode, "hardcore")
same(match.role, "host")
same(match:fire("power", "on"), true)
same(table.concat(heard, ","), "map on,mode power")
same(sent[1][1], "my-mod/event")
same(sent[1][2], "power\non")
same(match:fire("broken"), true)
fails("must be a text", match.fire, match, "power", 1)
topics["my-mod/match"]("which", "a guest")
same(sent[#sent][2], "bunker;hardcore")
same(sent[#sent][3], "a guest")
-- Loops end by themselves.
local rounds = 0
match:every(100, function() rounds = rounds + 1 end)
match:every(100, function() return true end)
loops[1]()
loops[2]()
same(loops[2], false)
same(match:is_running(), true)
fails("needs a function", match.every, match, 100)
fails("at least 1", match.every, match, 0, print)
-- Guests can't start events.
heard = {}
topics["my-mod/event"]("power\non", "a guest")
same(#heard, 0)
-- A map vote that ends on the same file is the game's own map again.
arrive("match", "host", "ZB_Asylum")
same(#matches, 2)
same(match:is_running(), false)
loops[1]()
same(loops[1], false)
same(rounds, 1)
same(match:fire("power"), false)
topics["my-mod/match"]("which", "a guest")
same(sent[#sent][2], ";")
-- An opening that didn't work doesn't count later.
maps.opening(maps.find("zb", "bunker"))
arrive("start", "alone", "LobbyHost")
arrive("match", "host", "ZB_Asylum")
same(#matches, 2)
maps.opening(ASYLUM)
same(ground.RuntimeGeneration, 1)

-- A guest -------------------------------------------------------------------------

sent = {}
arrive("match", "guest", "ZB_Asylum")
tick(3)
same(#sent, 4)
same(sent[1][2], "which")
topics["my-mod/match"]("nonsense")
topics["my-mod/match"]("bunker;")
same(#matches, 3)
same(matches[3].role, "guest")
same(matches[3].mode, nil)
topics["my-mod/match"]("bunker;")
same(#matches, 3)
tick(3)
same(#sent, 4)
heard = {}
topics["my-mod/event"]("power\non")
topics["my-mod/event"]("power")
topics["my-mod/event"]("unknown\nx")
same(table.concat(heard, ","), "map on,map nil")
same(matches[3]:fire("power"), false)
local box = { place = { X = 0, Y = 0, Z = 0 }, size = { X = 10, Y = 10, Z = 10 } }
same(matches[3]:walkable(box), nil)
arrive("match", "guest", "ZB_Asylum")
topics["my-mod/match"](";")
sent = {}
tick(3)
same(#sent, 0)
same(#matches, 3)

-- Zones ----------------------------------------------------------------------------

maps.opening(maps.find("zb", "bunker"))
arrive("match", "alone", "ZB_Asylum")
match = matches[4]
local function get_level() return object({ OwningWorld = world }) end
local registered, removed, initialized = {}, {}, 0
local manager = object({
    InitializeZone = function() initialized = initialized + 1 end,
    RegisterNewZone = function(_, tag) registered[#registered + 1] = tag.TagName end,
    UnregisterZone = function(_, tag) removed[#removed + 1] = tag.TagName end,
})
world.AuthorityGameMode = object({ GetComponentByClass = function() return manager end })
local actors = {}
function world.SpawnActor(_, class, place)
    local function set_box(self, half) self.half = half end
    local actor = object({ class = class.name, place = place, ZoneTag = {}, Spawners = {}, CurrentPlayersInZone = 1,
        SpawnersZone = { SetBoxExtent = set_box }, OuterZone = { SetBoxExtent = set_box }, GetLevel = get_level })
    actors[#actors + 1] = actor
    return actor
end
local own_zone = object({ PDAZombies = { "classic" }, GetLevel = get_level })
present.BP_ZoneDelimiter_C = { own_zone }
local options = { place = { X = 100, Y = 0, Z = 0 }, size = { X = 400, Y = 200, Z = 100 },
    spawns = { { X = 0, Y = 0, Z = 0 }, { X = 300, Y = 100, Z = 50 } } }
local zone = match:zombie_zone(options)
same(#actors, 3)
local made = actors[3]
same(made.class, "BP_ZoneDelimiter_C")
same(made.PDAZombies[1], "classic")
same(made.OuterZone.half.X, 200)
tick(3)
same(initialized, 0) -- its spawners are not found yet
made.Spawners = { actors[1], actors[2] }
tick()
same(initialized, 1)
same(registered[1], made.ZoneTag.TagName)
zone:remove()
same(removed[1], registered[1])
for _, actor in ipairs(actors) do same(actor.bActorIsBeingDestroyed, true) end
zone:remove()
same(#removed, 1)
options.spawns[2].X = 301
fails("spawn 2 is outside", match.zombie_zone, match, options)
options.spawns = {}
fails("at least one place", match.zombie_zone, match, options)
fails("above 0", match.walkable, match, { place = box.place, size = { X = 1, Y = 1, Z = 0 } })
fails("needs X, Y and Z", match.walkable, match, { place = { X = 0 / 0, Y = 0, Z = 0 }, size = box.size })
fails("no ground", match.walkable, match, box)
world.AuthorityGameMode = nil
options.spawns = { { X = 0, Y = 0, Z = 0 } }
fails("a mode with zombies", match.zombie_zone, match, options)

real_print("maps: ok")

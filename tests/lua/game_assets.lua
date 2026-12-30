-- The game's own assets for mods, with stand-ins for UE4SS and the game. Run from the
-- repository: lua tests/lua/game_assets.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function fails(part, run, ...)
    local given = table.pack(...)
    local ok, problem = pcall(function()
        local result = run(table.unpack(given, 1, given.n)) -- the line that the problem points at
        return result
    end)
    if ok then error("wanted a failure: " .. part, 2) end
    if not tostring(problem):find(part, 1, true) then error(tostring(problem) .. "\nwanted: " .. part, 2) end
    if not tostring(problem):find("tests/lua/game_assets.lua", 1, true) then error("points at BDSM: " .. tostring(problem), 2) end
end

local address = 0
local function thing(class, fields)
    address = address + 1
    local own, result = address, fields or {}
    function result:IsValid() return true end
    function result:IsA(name) return name == class end
    function result:GetAddress() return own end
    return result
end

local MESH = "/Script/Engine.StaticMesh"
local ON_DISK = {
    ["/Game/A/SM_Box.SM_Box"] = thing(MESH),
    ["/Game/A/M_Wall.M_Wall"] = thing("/Script/Engine.Material"),
}
local DOOR = thing("/Script/Engine.BlueprintGeneratedClass")
local loaded, loads, calls, last = { ["/Script/Engine.StaticMeshActor"] = thing("class") }, 0, {}, nil
function StaticFindObject(path) return loaded[path] end
function LoadAsset(path)
    loads = loads + 1
    if path == "/Game/A/BP_Door.BP_Door" then loaded[path .. "_C"] = DOOR end
    loaded[path] = ON_DISK[path]
    return loaded[path]
end
function FName(name) return name end
local function note(name) return function(_, value) calls[name] = value end end
local world = thing("world", { ExtraReferencedObjects = {}, SpawnActor = function(_, _, place)
    last = thing("actor", { place = place, SetActorScale3D = note("scale"), K2_SetActorRotation = note("rotation"),
        StaticMeshComponent = thing("component", { SetMobility = note("mobility"), SetStaticMesh = note("mesh"),
            SetCollisionProfileName = note("collision") }) })
    return last
end })
package.loaded.UEHelpers = { GetWorld = function() return world end }
local printed = {}
local real_print = print
function print(text) printed[#printed + 1] = text end

local game_assets = require("BDSM.game_assets")

-- Loaded once, and kept by the world.
local wall = game_assets.game_asset("/Game/A/M_Wall")
same(wall, ON_DISK["/Game/A/M_Wall.M_Wall"])
same(game_assets.game_asset("/Game/A/M_Wall"), wall)
same(loads, 1)
same(#world.ExtraReferencedObjects, 1)
same(world.ExtraReferencedObjects[1], wall)
-- Another map needs it again.
world.ExtraReferencedObjects = {}
game_assets.game_asset("/Game/A/M_Wall")
same(#world.ExtraReferencedObjects, 1)
same(game_assets.game_asset("/Game/A/BP_Door"), DOOR)
same(world.ExtraReferencedObjects[2], DOOR)

-- What the game doesn't have is in the log, once.
for _ = 1, 2 do
    local nothing, problem = game_assets.game_asset("/Game/A/Gone")
    same(nothing, nil)
    same(problem, "the game has no asset /Game/A/Gone")
end
same(#printed, 1)
for _, bad in ipairs({ "", "/Engine/Cube", "/Game/A/SM_Box.SM_Box", "/Game//SM_Box", "/Game/../x", "/Game/A/", 5, "/Game/" .. ("a"):rep(300) }) do
    fails("a path that starts with /Game/", game_assets.game_asset, bad)
end
fails("a path that starts with /Game/", game_assets.game_asset, nil)

-- Placed.
local actor = game_assets.place_asset("/Game/A/SM_Box", { place = { X = 1, Z = 3 }, rotation = { Yaw = 90 }, scale = 2 })
same(actor, last)
same(last.place.X, 1.0)
same(last.place.Y, 0.0)
same(calls.rotation.Yaw, 90.0)
same(calls.rotation.Roll, 0.0)
same(calls.scale.Z, 2.0)
same(calls.collision, "BlockAll")
same(calls.mobility, 0)
same(calls.mesh, ON_DISK["/Game/A/SM_Box.SM_Box"])
game_assets.place_asset("/Game/A/SM_Box", { place = {}, scale = { X = -1 }, solid = false, movable = true })
same(calls.scale.X, -1.0)
same(calls.scale.Y, 1.0)
same(calls.collision, "NoCollision")
same(calls.mobility, 2)
local nothing, problem = game_assets.place_asset("/Game/A/M_Wall", { place = {} })
same(nothing, nil)
same(problem, "the game has no mesh /Game/A/M_Wall")
fails("needs a place", game_assets.place_asset, "/Game/A/SM_Box")
fails("needs a place", game_assets.place_asset, "/Game/A/SM_Box", {})
fails("place.X must be a number", game_assets.place_asset, "/Game/A/SM_Box", { place = { X = "1" } })
fails("place.Y must be a number", game_assets.place_asset, "/Game/A/SM_Box", { place = { Y = 0 / 0 } })
fails("rotation must be a table", game_assets.place_asset, "/Game/A/SM_Box", { place = {}, rotation = 90 })
fails("scale.X must be up to 100", game_assets.place_asset, "/Game/A/SM_Box", { place = {}, scale = 0 })

real_print("game assets: ok")

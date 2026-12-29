-- The list of the game's meshes and materials, with a small game. Run from the repository:
-- lua tests/lua/asset_list.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;lua/BDSM/Scripts/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

local ASSETS = {
    StaticMesh = { "/Game/B/SM_Box", "/Game/A/SM_Air", "/Engine/Cube", "/Game/A/Odd name", "/Game/A/SM_Gone" },
    Material = { "/Game/A/M_Wall" },
    MaterialInstanceConstant = { "/Game/A/MI_Wall" },
}
local function text(value) return { ToString = function() return value end } end
local function mesh(boxes)
    return {
        IsValid = function() return true end,
        GetBounds = function() return { Origin = { X = 0, Y = 0, Z = 5 }, BoxExtent = { X = 1, Y = 2, Z = 5 } } end,
        GetNumTriangles = function() return 12 end,
        BodySetup = { IsValid = function() return true end, CollisionTraceFlag = 0, AggGeom = {
            BoxElems = boxes, SphereElems = {}, SphylElems = {}, ConvexElems = {}, TaperedCapsuleElems = {} } },
    }
end
local MESHES = { ["/Game/B/SM_Box.SM_Box"] = mesh({ 1 }), ["/Game/A/SM_Air.SM_Air"] = mesh({}) }
function FName(name) return name end
function LoadAsset(path) return MESHES[path] end
local registry = { GetAssetsByClass = function(_, class, found)
    for _, path in ipairs(ASSETS[class.AssetName]) do
        found[#found + 1] = { get = function() return { PackageName = text(path) } end }
    end
end }
function StaticFindObject() return { GetAssetRegistry = function() return registry end } end
local look
function LoopInGameThreadWithDelay(_, run) look = run return 1 end
function CancelDelayedAction() look = nil end

local folder = os.tmpname()
os.remove(folder)
-- On Linux, a path with these separators is one name.
os.getenv = function() return folder end
local path = folder .. "\\..\\assets.txt"
local function write(filter)
    local said = {}
    require("asset_list").write(filter, function(line) said[#said + 1] = line end)
    while look do look() end
    local file = io.open(path)
    local all = file and file:read("a")
    if file then file:close() end
    os.remove(path)
    return all, said[#said]
end

local list, said = write("")
same(list, "BDSM assets 1\n"
    .. "mesh\t/Game/A/SM_Air\t0.0 0.0 5.0\t2.0 4.0 10.0\t12\topen\n"
    .. "mesh\t/Game/B/SM_Box\t0.0 0.0 5.0\t2.0 4.0 10.0\t12\tsolid\n"
    .. "material\t/Game/A/MI_Wall\nmaterial\t/Game/A/M_Wall\n")
same(said, "2 meshes and 2 materials are listed in data/assets.txt")
list = write("/b/")
same(list, "BDSM assets 1\nmesh\t/Game/B/SM_Box\t0.0 0.0 5.0\t2.0 4.0 10.0\t12\tsolid\n")
list, said = write("nothing")
same(list, nil)
same(said, "The game has no assets with 'nothing'")
print("asset list: ok")

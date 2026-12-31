-- The game's own meshes and materials: their names, what they measure, and the list of them
-- for Unreal. Only names and measures; nothing is copied from the game.

local core = require("BDSM.core")
local files = require("files")

local assets = {}

local LIST = "assets.txt"
local PER_STEP, INTERVAL = 10, 50 -- how many are measured at once, and the milliseconds in between
assets.CLEAN = 500 -- after so many, the game may forget those that it doesn't use
local MESHES, MATERIALS = { "StaticMesh" }, { "Material", "MaterialInstanceConstant" }
local COMPLEX_AS_SIMPLE = 3
local SHAPES = { "BoxElems", "SphereElems", "SphylElems", "ConvexElems", "TaperedCapsuleElems" }

-- Paths of the game's assets of these classes, in alphabetical order.
local function paths(classes)
    local registry = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers"):GetAssetRegistry()
    local list = {}
    for _, class in ipairs(classes) do
        local found = {}
        registry:GetAssetsByClass({ PackageName = FName("/Script/Engine"), AssetName = FName(class) }, found, false)
        for index = 1, #found do
            local path = found[index]:get().PackageName:ToString()
            -- Others can't be used in maps.
            if path:find("^/Game/[%w_/-]+$") then list[#list + 1] = path end
        end
    end
    table.sort(list)
    return list
end

-- Lines for the list: each asset of a class, with the skeleton that the game's own register names.
-- Nothing is loaded.
local function add_animated(lines, kind, class)
    local helpers = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    local found, own = {}, {}
    helpers:GetAssetRegistry():GetAssetsByClass({ PackageName = FName("/Script/Engine"), AssetName = FName(class) }, found, false)
    for index = 1, #found do
        local data, tag = found[index]:get(), {}
        local path = data.PackageName:ToString()
        if path:find("^/Game/[%w_/-]+$") and helpers:GetTagValue(data, FName("Skeleton"), tag) then
            local skeleton = tag.OutTagValue:ToString():match("(/Game/[%w_/-]+)")
            if skeleton then own[#own + 1] = ("%s\t%s\t%s"):format(kind, path, skeleton) end
        end
    end
    table.sort(own)
    table.move(own, 1, #own, #lines + 1, lines)
end

-- The same for sounds: how long they are, and whether they end by themselves.
local ENDLESS = 10000 -- the seconds that Unreal gives a cue without an end
local function add_sounds(lines)
    local helpers = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    local own = {}
    for _, class in ipairs({ "SoundWave", "SoundCue" }) do
        local found = {}
        helpers:GetAssetRegistry():GetAssetsByClass({ PackageName = FName("/Script/Engine"), AssetName = FName(class) }, found, false)
        for index = 1, #found do
            local data = found[index]:get()
            local function tag(name)
                local value = {}
                return helpers:GetTagValue(data, FName(name), value) and value.OutTagValue:ToString() or ""
            end
            local path = data.PackageName:ToString()
            local seconds = tonumber(tag("Duration")) or 0
            local loops = seconds >= ENDLESS or tag("bLooping") == "True"
            -- A sound can only be loaded by its path if it has the same name.
            if path:find("^/Game/[%w_/-]+$") and data.AssetName:ToString() == path:match("[^/]+$") then
                own[#own + 1] = ("sound\t%s\t%.2f\t%s"):format(path, seconds, loops and "loop" or "once")
            end
        end
    end
    table.sort(own)
    table.move(own, 1, #own, #lines + 1, lines)
end

local all
---Every asset: `path`, `mesh` which is false for materials, `name`, and `search` in small letters.
function assets.all()
    if all then return all end
    all = {}
    for _, kind in ipairs({ { MESHES, true }, { MATERIALS, false } }) do
        for _, path in ipairs(paths(kind[1])) do
            all[#all + 1] = { path = path, mesh = kind[2], name = path:match("[^/]+$"), search = path:lower() }
        end
    end
    return all
end

---@return UObject? asset nil if it can't be loaded
function assets.load(path)
    local asset = LoadAsset(path .. "." .. path:match("[^/]+$"))
    return core.valid(asset) and asset or nil
end

local function is_solid(mesh)
    local body = mesh.BodySetup
    if not core.valid(body) then return false end
    if body.CollisionTraceFlag == COMPLEX_AS_SIMPLE then return true end
    for _, shape in ipairs(SHAPES) do
        if #body.AggGeom[shape] > 0 then return true end
    end
    return false
end

---What a mesh measures, in centimetres. Its box is around `middle`, seen from its own centre.
function assets.measure(mesh)
    local bounds = mesh:GetBounds()
    local middle, half = bounds.Origin, bounds.BoxExtent
    return {
        middle = { X = middle.X, Y = middle.Y, Z = middle.Z },
        size = { X = half.X * 2, Y = half.Y * 2, Z = half.Z * 2 },
        radius = bounds.SphereRadius,
        triangles = mesh:GetNumTriangles(0),
        solid = is_solid(mesh),
    }
end

-- The list for Unreal, as far as it is known: how many meshes and materials it has, and
-- whether it was made with this build of the game.
local known
function assets.listed()
    if known then return known end
    known = { meshes = 0, materials = 0, current = false }
    local same, complete = false, false
    local build = "build\t" .. tostring(core.session().build)
    for _, line in ipairs(files.read_lines(LIST)) do
        if line:find("^mesh\t") then known.meshes = known.meshes + 1
        elseif line:find("^material\t") then known.materials = known.materials + 1
        elseif line:find("^sound\t") then complete = true
        elseif line == build then same = true end
    end
    -- Lists of an older DevKit have no sounds, and even older ones no characters.
    known.current, known.incomplete = same and complete, same and not complete
    return known
end

---Makes the list for Unreal. Returns an object with `done`, `total` and `stop()`.
---@param finished fun(message: string)
function assets.write_list(world, finished)
    files.make_folder(world)
    local meshes, materials = {}, {}
    for _, asset in ipairs(assets.all()) do
        local list = asset.mesh and meshes or materials
        list[#list + 1] = asset.path
    end
    local lines = { "BDSM assets 1", "build\t" .. tostring(core.session().build) }
    local job = { done = 0, total = #meshes }
    local handle
    local function finish(message)
        CancelDelayedAction(handle)
        finished(message)
    end
    function job.stop() finish("Asset list stopped. The previous list was kept.") end
    handle = LoopInGameThreadWithDelay(INTERVAL, function()
        local ok, problem = pcall(function()
            for _ = 1, PER_STEP do
                local path = meshes[job.done + 1]
                if not path then break end
                job.done = job.done + 1
                local mesh = assets.load(path)
                if mesh then
                    local it = assets.measure(mesh)
                    lines[#lines + 1] = ("mesh\t%s\t%.1f %.1f %.1f\t%.1f %.1f %.1f\t%d\t%s"):format(path, it.middle.X,
                        it.middle.Y, it.middle.Z, it.size.X, it.size.Y, it.size.Z, it.triangles, it.solid and "solid" or "open")
                end
                if job.done % assets.CLEAN == 0 then
                    StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):CollectGarbage()
                end
            end
        end)
        if ok and job.done < #meshes then return end
        if ok then
            for _, path in ipairs(materials) do lines[#lines + 1] = "material\t" .. path end
            ok, problem = pcall(function()
                add_animated(lines, "skeletal", "SkeletalMesh")
                add_animated(lines, "animation", "AnimSequence")
                add_sounds(lines)
            end)
        end
        if ok then
            ok, problem = files.replace(LIST, function(file) file:write(table.concat(lines, "\n"), "\n") end)
            known = nil
        end
        if ok then return finish("Asset list updated.") end
        print("[devkit] asset list: " .. tostring(problem) .. "\n")
        finish("The asset list could not be made. See data/ue4ss/UE4SS.log.")
    end)
    return job
end

return assets

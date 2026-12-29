-- Writes a list of the game's own meshes and materials, for people who make maps: see
-- docs/modding/map-files.md. Only names and measures; the files of the game are not copied.

local core = require("BDSM.core")

local asset_list = {}

local PER_LOOK, EVERY = 10, 50 -- how many are measured at once, and the milliseconds in between
local CLEAN = 500 -- after so many, the game may forget those that it doesn't use
local MESHES, MATERIALS = { "StaticMesh" }, { "Material", "MaterialInstanceConstant" }
local COMPLEX_AS_SIMPLE = 3
local SHAPES = { "BoxElems", "SphereElems", "SphylElems", "ConvexElems", "TaperedCapsuleElems" }

local running = false

-- Paths of the game's assets of these classes, in alphabetical order.
local function paths(classes, text)
    local registry = StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers"):GetAssetRegistry()
    local list = {}
    for _, class in ipairs(classes) do
        local found = {}
        registry:GetAssetsByClass({ PackageName = FName("/Script/Engine"), AssetName = FName(class) }, found, false)
        for index = 1, #found do
            local path = found[index]:get().PackageName:ToString()
            -- Others can't be used in maps.
            if path:find("^/Game/[%w_/-]+$") and path:lower():find(text, 1, true) then list[#list + 1] = path end
        end
    end
    table.sort(list)
    return list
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

-- One line about a mesh: its box is around `middle`, seen from the mesh's own centre.
local function measure(path)
    local mesh = LoadAsset(path .. "." .. path:match("[^/]+$"))
    if not core.valid(mesh) then return nil end
    local bounds = mesh:GetBounds()
    local middle, half = bounds.Origin, bounds.BoxExtent
    return ("mesh\t%s\t%.1f %.1f %.1f\t%.1f %.1f %.1f\t%d\t%s\n"):format(path, middle.X, middle.Y, middle.Z, half.X * 2,
        half.Y * 2, half.Z * 2, mesh:GetNumTriangles(0), is_solid(mesh) and "solid" or "open")
end

---Writes data/assets.txt. Takes a few minutes for all.
---@param text string only paths with this text; "" for all
---@param say fun(text: string)
function asset_list.write(text, say)
    if running then return say("The list is already being made") end
    local meshes, materials = paths(MESHES, text), paths(MATERIALS, text)
    if #meshes + #materials == 0 then return say("The game has no assets with '" .. text .. "'") end
    local path = os.getenv("BDSM_RUN_DIR") .. "\\..\\assets.txt"
    local file = io.open(path .. ".new", "w")
    if not file then return say("The file data/assets.txt can't be written") end
    file:write("BDSM assets 1\n")
    running = true
    say(("Measuring %d meshes"):format(#meshes))
    local index, missing = 0, 0
    local function finish(message)
        running = false
        file:close()
        if message then return say(message) end
        os.remove(path)
        if not os.rename(path .. ".new", path) then return say("The file data/assets.txt can't be written") end
        say(("%d meshes and %d materials are listed in data/assets.txt"):format(#meshes - missing, #materials))
    end
    local handle
    handle = LoopInGameThreadWithDelay(EVERY, function()
        local ok, problem = pcall(function()
            for _ = 1, PER_LOOK do
                index = index + 1
                if not meshes[index] then break end
                local line = measure(meshes[index])
                if line then file:write(line) else missing = missing + 1 end
                if index % CLEAN == 0 then
                    StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):CollectGarbage()
                end
            end
        end)
        if ok and index <= #meshes then return end
        CancelDelayedAction(handle)
        if not ok then
            print("[BDSM] assets: " .. tostring(problem) .. "\n")
            return finish("The list could not be made. See the log for details.")
        end
        for _, material in ipairs(materials) do file:write("material\t", material, "\n") end
        finish()
    end)
end

return asset_list

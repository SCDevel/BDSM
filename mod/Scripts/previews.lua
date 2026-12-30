-- Takes the preview pictures: of each mesh and material one PNG file, for the DEVKIT page
-- and for Unreal, which cuts them the same way (BDSMGameContent.cpp):
--   a square of 192 with the object as it is, and next to it
--   mesh:     its front, side and top, 96 wide each, above their shapes, which are black where nothing is
--   material: a flat surface, 192 wide
-- `previews.txt` lists those that are done, in the order they were made.

local core = require("BDSM.core")
local assets = require("assets")
local files = require("files")
local stage = require("stage")
local subject = require("subject")

local previews = {}

local LIST = "previews.txt"
local STAGES, INTERVAL = 8, 20 -- how many pictures are taken at once, and the milliseconds of a step
-- Steps until the textures are there. The first ones take longer.
local WAIT, FIRST_WAIT = 12, 50
local SQUARE, SIDE = 192, 96
local PITCH, YAW = -27.3, 38.2 -- of the camera
local AWAY, WIDTH = 300, 100 -- of the cameras for the sides, and how much they see
-- How these cameras look: along X, along Y, and down.
local SIDES = { { -AWAY, 0, 0, 0, 0 }, { 0, -AWAY, 0, 0, 90 }, { 0, 0, AWAY, -90, 0 } }
-- The same from the other side, and how to mirror the picture so that it looks like the first.
local OPPOSITE = { { AWAY, 0, 0, 0, 180, "x" }, { 0, AWAY, 0, 0, -90, "x" }, { 0, 0, -AWAY, 90, 0, "y" } }
local THIN = 0.2 -- of its size; such objects, like paper, can often be seen from one side only
local CUBE = "/Engine/BasicShapes/Cube.Cube"

-- Settings of the engine while pictures are taken: it loads the parts of textures that it
-- sees, and by default looks at one of 16 x 16 pixels, too few for small pictures.
local FASTER = { ["r.VT.FeedbackFactor"] = 2, ["r.VT.MaxUploadsPerFrame"] = 256, ["r.VT.MaxTilesProducedPerFrame"] = 256 }

local function speed_up(world)
    local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local before = {}
    local function set(values)
        for name, value in pairs(values) do system:ExecuteConsoleCommand(world, ("%s %d"):format(name, value), nil) end
    end
    for name in pairs(FASTER) do before[name] = system:GetConsoleVariableIntValue(name) end
    set(FASTER)
    return function() set(before) end
end

local made, count
local function read()
    if made then return end
    made, count = {}, 0
    local last
    for _, path in ipairs(files.read_lines(LIST)) do
        if path ~= "" and not made[path] then made[path], count, last = true, count + 1, path end
    end
    -- The pictures may have been deleted.
    local file = last and io.open(files.picture(last), "rb")
    if file then file:close() else made, count = {}, 0 end
end

function previews.count()
    read()
    return count
end

---@return string? file nil if there is none yet
function previews.file(path)
    read()
    return made[path] and files.picture(path) or nil
end

-- One stage with what it needs for a picture.
local function new_studio(world, number)
    local on = stage.new(world, number)
    local studio = { on = on, object = on:add_mesh() }
    on:show(on.camera, studio.object)
    on:look(PITCH, YAW, 1)
    -- The sides are taken from a second one, stretched so that it fills the pictures.
    studio.flat, studio.flat_camera = on:add_mesh(), on:add_camera(WIDTH)
    on:show(studio.flat_camera, studio.flat)
    studio.lit, studio.colour = on:target(SQUARE, SQUARE), on:target(SQUARE, SQUARE)
    studio.mesh_picture, studio.material_picture = on:target(SQUARE + 3 * SIDE, SQUARE), on:target(2 * SQUARE, SQUARE)
    studio.surface = on:target(SQUARE, SQUARE)
    for index in ipairs(SIDES) do
        studio[index] = { colour = on:target(SIDE, SIDE), shape = on:fine_target(SIDE, SIDE) }
    end
    return studio
end

local function prepare(studio, asset)
    studio.asset = nil
    local info = subject.show(studio.on, studio.object, asset)
    if not info then return end
    studio.asset = asset
    local component, on = studio.flat.StaticMeshComponent, studio.on
    studio.thin = false
    if asset.mesh then
        component:SetStaticMesh(info.loaded)
        component:SetMaterial(0, info.loaded:GetMaterial(0))
        local size, middle = info.size, info.middle
        studio.thin = math.min(size.X, size.Y, size.Z) < THIN * math.max(size.X, size.Y, size.Z)
        local x, y, z = WIDTH / math.max(size.X, 0.1), WIDTH / math.max(size.Y, 0.1), WIDTH / math.max(size.Z, 0.1)
        studio.flat:SetActorScale3D({ X = x, Y = y, Z = z })
        on:put(studio.flat, on:at(-middle.X * x, -middle.Y * y, -middle.Z * z))
    else
        component:SetStaticMesh((LoadAsset(CUBE)))
        component:SetMaterial(0, info.material)
        studio.flat:SetActorScale3D({ X = 1.0, Y = 1.0, Z = 1.0 })
        on:put(studio.flat, on.place)
    end
end

local function look_at_side(studio, side)
    studio.on:put(studio.flat_camera, studio.on:at(side[1], side[2], side[3]), side[4], side[5])
end

local function take(studio)
    local on, asset = studio.on, studio.asset
    local picture = asset.mesh and studio.mesh_picture or studio.material_picture
    if asset.mesh then
        local flipped = {}
        for index, side in ipairs(SIDES) do
            local target = studio[index]
            look_at_side(studio, side)
            on:capture_depth(studio.flat_camera, target.shape)
            target.flip = nil
            if studio.thin and not on:has_depth(target.shape, SIDE) then
                look_at_side(studio, OPPOSITE[index])
                on:capture_depth(studio.flat_camera, target.shape)
                flipped[index] = on:has_depth(target.shape, SIDE)
                if flipped[index] then target.flip = OPPOSITE[index][6] else look_at_side(studio, side) end
            end
            on:capture_colour(studio.flat_camera, target.colour)
        end
        local yaw = flipped[1] and 180 - YAW or YAW
        on:look(flipped[3] and -PITCH or PITCH, flipped[2] and -yaw or yaw, 1)
    else
        on:look(PITCH, YAW, 1)
        look_at_side(studio, SIDES[1])
        on:capture_colour(studio.flat_camera, studio.surface)
    end
    on:shoot(studio.lit, studio.colour, picture, SQUARE, SQUARE, function(add)
        if not asset.mesh then return add(studio.surface, SQUARE, 0, SQUARE, SQUARE, 1) end
        for index = 1, #SIDES do
            local x = SQUARE + (index - 1) * SIDE
            add(studio[index].colour, x, 0, SIDE, SIDE, 1, studio[index].flip)
            -- The engine spreads the depth over all three colours. It is 0 where nothing is.
            add(studio[index].shape, x, SIDE, SIDE, SIDE, 1000, studio[index].flip)
        end
    end)
    on:export(picture, files.picture_folder(asset.path), asset.name .. ".png")
end

---Makes the pictures of those that have none. Returns an object with `done`, `total` and `stop()`.
---@param list table[] assets
---@param finished fun(message: string)
function previews.make(world, list, finished)
    read()
    files.make_folder(world)
    local todo = {}
    for _, asset in ipairs(list) do
        if not made[asset.path] then todo[#todo + 1] = asset end
    end
    local log, problem = io.open(files.FOLDER .. "\\" .. LIST, count == 0 and "wb" or "ab")
    if not log then error(problem) end
    local studios = {}
    local job = { done = 0, total = #todo }
    local next_one, wait, cleaned, failed = 0, 0, 0, 0
    local handle
    local slow_down = speed_up(world)
    local function finish(message)
        CancelDelayedAction(handle)
        slow_down()
        log:close()
        for _, studio in ipairs(studios) do studio.on:remove() end
        finished(message)
    end
    function job.stop() finish(("Stopped. %d previews made."):format(job.done - failed)) end

    local function step()
        if #studios < STAGES then
            studios[#studios + 1] = new_studio(world, #studios + 1)
            return
        end
        if wait > 0 then
            wait = wait - 1
            if wait > 0 then
                -- The engine loads the fine parts of textures only after it has drawn them.
                for _, studio in ipairs(studios) do
                    if studio.asset then studio.on:capture_colour(studio.on.camera, studio.colour) end
                end
                return
            end
            for _, studio in ipairs(studios) do
                if studio.asset then
                    take(studio)
                    made[studio.asset.path], count = true, count + 1
                    log:write(studio.asset.path, "\n")
                    studio.asset = nil
                end
            end
            log:flush()
            job.done = next_one
            if next_one - cleaned >= assets.CLEAN then
                cleaned = next_one
                StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):CollectGarbage()
            end
            return
        end
        if next_one == #todo then
            return finish(failed == 0 and ("%d previews made."):format(#todo)
                or ("%d previews made. %d assets could not be loaded."):format(#todo - failed, failed))
        end
        for _, studio in ipairs(studios) do
            local asset = todo[next_one + 1]
            if not asset then break end
            next_one = next_one + 1
            prepare(studio, asset)
            if not studio.asset then failed = failed + 1 end
        end
        wait = next_one <= 2 * STAGES and FIRST_WAIT or WAIT
    end
    handle = LoopInGameThreadWithDelay(INTERVAL, function()
        if studios[1] and not studios[1].on:is_valid() then return finish("Stopped because the map changed. Start again to continue.") end
        local ok, reason = pcall(step)
        if ok then return end
        print("[devkit] previews: " .. tostring(reason) .. "\n")
        finish("The previews could not be made. See data/ue4ss/UE4SS.log.")
    end)
    return job
end

return previews

-- The part ASSETS of the DEVKIT page. Shows the game's own meshes and materials, and prepares
-- them for the Unreal project.

local BDSM = require("BDSM")
local UEHelpers = require("UEHelpers")
local assets = require("assets")
local browser = require("browser")
local previews = require("previews")
local viewer = require("viewer")

local ROOT = "/Game/"
local PER_PAGE = 28
local ZOOM_STEP, NEAREST, FARTHEST = 1.25, 6, 0.5

local assets_page = {}

-- Has the page drawn again, with a message; main.lua puts it in.
function assets_page.refresh(_) end

local folder, kind, search, first = ROOT, "MESHES", "", 1
local viewed -- place of the asset in `shown` that the player looks at
local shown = {} -- assets of the current folder or search
local job, job_name -- what is being made

local function thousands(number)
    local text = tostring(number)
    repeat
        local changed
        text, changed = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
    until changed == 0
    return text
end

local function go(to)
    folder, first, viewed = to, 1, nil
end

local function start(name, make)
    job_name = name
    job = make(function(message)
        job = nil
        assets_page.refresh(message)
    end)
end

local function make_previews(list)
    start("Making previews", function(finished) return previews.make(UEHelpers.GetWorld(), list, finished) end)
end

local function draw_job(page)
    page:progress(job_name, function()
        if not job then return 1, "" end
        return job.total == 0 and 1 or job.done / job.total, ("%s of %s"):format(thousands(job.done), thousands(job.total))
    end)
    page:button("Finished previews are kept.", "STOP", function() job.stop() end)
end

local function draw_asset(page)
    local asset = shown[viewed]
    local target, info = viewer.show(UEHelpers.GetWorld(), asset)
    page:group(asset.name, ("%s of %s"):format(thousands(viewed), thousands(#shown)))
    local function move(by)
        return function() viewed = (viewed - 1 + by) % #shown + 1 end
    end
    page:buttons(asset.mesh and "Mesh" or "Material", {
        { text = "BACK", run = function()
            viewed = nil
            viewer.close()
        end },
        { text = "PREVIOUS", run = move(-1) },
        { text = "NEXT", run = move(1) },
    })
    if not info then return page:text("The game can't load this asset.") end
    page:picture(target, viewer.WIDTH, viewer.HEIGHT, viewer.update)
    page:text("Drag the picture to turn it.", true)
    local function zoom(by)
        return function() viewer.set("zoom", math.max(FARTHEST, math.min(NEAREST, viewer.get("zoom") * by))) end
    end
    page:buttons("Zoom", { { text = "-", run = zoom(1 / ZOOM_STEP) }, { text = "+", run = zoom(ZOOM_STEP) } })
    page:toggle("Turn automatically", viewer.get("turning"), function(on) viewer.set("turning", on) end)
    if asset.mesh then
        page:toggle("Show a person for scale (1.80 m)", viewer.get("person"), function(on) viewer.set("person", on) end)
        page:value("Size", ("%.0f x %.0f x %.0f cm"):format(info.size.X, info.size.Y, info.size.Z))
        page:value("Triangles", thousands(info.triangles))
        page:value("Collision", info.solid and "Yes" or "None")
    end
    page:toggle("Favourite", browser.is_favourite(asset.path), function(on)
        local ok, problem = browser.set_favourite(UEHelpers.GetWorld(), asset.path, on)
        if not ok then return "Could not save the favourites: " .. tostring(problem) end
    end)
    page:copy("Path", asset.path)
end

local function draw_browser(page)
    local typed = page:input("search", "Search", "door wood")
    if typed ~= search then search, first = typed, 1 end
    page:button("Words that the path contains", "SEARCH", function() end)
    page:choice("Show", kind, browser.KINDS, function(new) kind, first = new, 1 end)
    local folders, found, below = browser.find(folder, search, kind)
    shown = found
    if folder == ROOT then
        page:value("Folder", folder)
    else
        page:button("Folder", "UP", function() go(folder:match("^(.*/)[^/]+/$")) end, folder)
    end

    local count = #folders + #found
    if count == 0 then
        page:text(kind == "FAVOURITES" and search == "" and "No favourites here yet." or "Nothing found.")
        return below
    end
    if first > count then first = 1 end
    local tiles, runs = {}, {}
    for place = first, math.min(first + PER_PAGE - 1, count) do
        local one = folders[place]
        if one then
            local picture
            for _, asset in ipairs(one.list) do
                picture = previews.file(asset.path)
                if picture then break end
            end
            tiles[#tiles + 1] = { label = ("%s/  %s"):format(one.name, thousands(#one.list)), picture = picture }
            runs[#tiles] = function() go(folder .. one.name .. "/") end
        else
            local asset = found[place - #folders]
            tiles[#tiles + 1] = { label = asset.name, picture = previews.file(asset.path), marked = browser.is_favourite(asset.path) }
            runs[#tiles] = function() viewed = place - #folders end
        end
    end
    page:tiles(tiles, function(index) return runs[index]() end)
    if count > PER_PAGE then
        local last_page = (count - 1) // PER_PAGE
        local function turn(by)
            return function() first = ((first - 1) // PER_PAGE + by) % (last_page + 1) * PER_PAGE + 1 end
        end
        page:buttons(("Page %d of %d"):format((first - 1) // PER_PAGE + 1, last_page + 1),
            { { text = "PREVIOUS", run = turn(-1) }, { text = "NEXT", run = turn(1) } })
    end
    return below
end

local function draw_preparation(page, below)
    page:group("Previews", ("%s of %s"):format(thousands(previews.count()), thousands(#assets.all())))
    page:text("Pictures for this page and for Unreal. They stay on this computer. All of them take about 40 minutes and 2 GB.", true)
    local missing = 0
    for _, asset in ipairs(below) do
        if not previews.file(asset.path) then missing = missing + 1 end
    end
    if missing > 0 and #below < #assets.all() then
        page:button("Assets listed above", "MAKE", function() make_previews(below) end, thousands(missing) .. " missing")
    end
    if previews.count() < #assets.all() then
        page:button("All assets", "MAKE", function() make_previews(assets.all()) end,
            thousands(#assets.all() - previews.count()) .. " missing")
    end
    local listed = assets.listed()
    page:group("Asset list for Unreal", listed.meshes == 0 and "Not made yet"
        or listed.incomplete and "Without characters and animations"
        or not listed.current and "Made for another version of Bodycam" or "Up to date")
    page:text("Unreal needs the names and sizes of the game's assets.", true)
    page:button("Asset list", listed.meshes == 0 and "MAKE" or "UPDATE", function()
        start("Making the asset list", function(finished) return assets.write_list(UEHelpers.GetWorld(), finished) end)
    end)
end

function assets_page.draw(page)
    if BDSM.game().place ~= "lobby" then
        return page:text("Go to the main lobby to see Bodycam's meshes and materials.")
    end
    if job then return draw_job(page) end
    if viewed and shown[viewed] then return draw_asset(page) end
    draw_preparation(page, draw_browser(page))
end

-- Whether something is open that has buttons of its own to leave it.
function assets_page.is_inside() return viewed ~= nil end

return assets_page

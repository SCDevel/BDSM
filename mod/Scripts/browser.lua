-- Finds assets by folder, name and kind, and remembers the player's favourites.

local assets = require("assets")
local files = require("files")

local browser = {}

local FAVOURITES = "favourites.txt"
browser.KINDS = { "MESHES", "MATERIALS", "ALL", "FAVOURITES" }

local favourites
local function read_favourites()
    if favourites then return favourites end
    favourites = {}
    for _, path in ipairs(files.read_lines(FAVOURITES)) do favourites[path] = true end
    return favourites
end

function browser.is_favourite(path) return read_favourites()[path] == true end

function browser.set_favourite(world, path, on)
    read_favourites()[path] = on or nil
    files.make_folder(world)
    local list = {}
    for one in pairs(favourites) do list[#list + 1] = one end
    table.sort(list)
    return files.replace(FAVOURITES, function(file) file:write(table.concat(list, "\n"), "\n") end)
end

local function is_kind(asset, kind)
    if kind == "FAVOURITES" then return browser.is_favourite(asset.path) end
    return kind == "ALL" or asset.mesh == (kind == "MESHES")
end

local function has_words(asset, words)
    for _, word in ipairs(words) do
        if not asset.search:find(word, 1, true) then return false end
    end
    return true
end

---What a folder shows. While searching, and for favourites, that is everything in it and
---below; otherwise its folders first, then its own assets.
---@param folder string "/Game/" or below, with / at the end
---@return table[] folders each with `name`, `count` and its assets in `list`
---@return table[] found assets
---@return table[] below all assets in it and below
function browser.find(folder, search, kind)
    local words = {}
    for word in search:lower():gmatch("%S+") do words[#words + 1] = word end
    local flat = #words > 0 or kind == "FAVOURITES"
    local folders, by_name, found, below = {}, {}, {}, {}
    for _, asset in ipairs(assets.all()) do
        if asset.path:sub(1, #folder) == folder and is_kind(asset, kind) and has_words(asset, words) then
            below[#below + 1] = asset
            local name = not flat and asset.path:match("^([^/]+)/", #folder + 1)
            if name then
                local one = by_name[name]
                if not one then
                    one = { name = name, list = {} }
                    by_name[name], folders[#folders + 1] = one, one
                end
                one.list[#one.list + 1] = asset
            else
                found[#found + 1] = asset
            end
        end
    end
    table.sort(folders, function(a, b) return a.name:lower() < b.name:lower() end)
    return folders, found, below
end

return browser

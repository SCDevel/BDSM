-- What the DevKit keeps in data/devkit next to BDSM. The Unreal plugin reads it too.

local files = {}

files.FOLDER = os.getenv("BDSM_RUN_DIR") .. "\\..\\devkit"
files.PREVIEWS = files.FOLDER .. "\\previews"

local function engine(name) return StaticFindObject("/Script/Engine.Default__" .. name) end

-- Lua can't make folders, but the engine does when it writes a picture.
function files.make_folder(world)
    local file = io.open(files.FOLDER .. "\\folder.png", "rb")
    if file then return file:close() end
    local library = engine("KismetRenderingLibrary")
    local dot = library:CreateRenderTarget2D(world, 1, 1, 2, { R = 0, G = 0, B = 0, A = 1 }, false, false)
    library:ExportRenderTarget(world, dot, files.FOLDER, "folder.png")
    library:ReleaseRenderTarget2D(dot)
end

---@param name string in the folder
---@return string[] lines empty if there is no such file
function files.read_lines(name)
    local file = io.open(files.FOLDER .. "\\" .. name, "rb")
    if not file then return {} end
    local lines = {}
    for line in file:lines() do lines[#lines + 1] = line:gsub("\r$", "") end
    file:close()
    return lines
end

-- Replaces a file, but only when the new one is complete.
function files.replace(name, write)
    local path = files.FOLDER .. "\\" .. name
    local file, problem = io.open(path .. ".new", "wb")
    if not file then return false, problem end
    write(file)
    file:close()
    os.remove(path)
    return os.rename(path .. ".new", path)
end

-- Where the picture of an asset is: its path in the game, as folders.
function files.picture_folder(path) return files.PREVIEWS .. path:match("^(.*)/"):gsub("/", "\\") end
function files.picture(path) return files.PREVIEWS .. path:gsub("/", "\\") .. ".png" end

return files

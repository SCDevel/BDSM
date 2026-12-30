-- Installs a project when Unreal asks for it with "Export And Install". It writes the project's ID
-- into data/devkit/install.txt; see BDSMProject.cpp. BDSM.exe tells Unreal how it went.

local files = require("files")
local projects = require("projects")

local FILE, INTERVAL = "install.txt", 1000 -- milliseconds

local function take()
    local id = files.read_lines(FILE)[1]
    if id then os.remove(files.FOLDER .. "\\" .. FILE) end
    return id
end

-- BDSM.exe has already done what was asked before this start.
take()
LoopInGameThreadWithDelay(INTERVAL, function()
    local id = take()
    if id and id:match("^[%w_-]+$") then projects.ask("install-project", { id = id }) end
end)

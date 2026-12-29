-- Fixes for problems of Bodycam itself, each with a switch in the menu.

local BDSM = require("BDSM")
local music = require("music")

local options = BDSM.options("bug_fixes")

LoopInGameThreadWithDelay(1000, function()
    if not options.lobby_music then return end
    local ok, problem = pcall(music.update)
    if not ok then print("[bug_fixes] lobby music: " .. tostring(problem) .. "\n") end
end)

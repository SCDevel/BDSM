-- Runs when the game starts with this mod. What it prints goes to data/ue4ss/UE4SS.log.
-- What the API offers: https://github.com/SCDevel/BDSM/tree/main/docs

local BDSM = require("BDSM")

BDSM.on_arrive(function()
    print("[project-id] arrived in: " .. BDSM.game().place .. "\n")
end)

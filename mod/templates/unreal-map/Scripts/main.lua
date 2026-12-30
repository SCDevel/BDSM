local BDSM = require("BDSM")

-- The map that Unreal exports to the folder "map". "base" is the game's map that is loaded below it.
local map = BDSM.add_map("project-id", { id = "project-id", name = "project-name", base = "Asylum", folder = "map" })

-- What the Level Blueprint does. Each export writes blueprint.lua again, so put your own code here.
require("blueprint")(map)

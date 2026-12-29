-- Everything is in zombies.lua, so that the mod can also be started while the game runs.

require("BDSM").start("zombies_extended", function() require("zombies") end)

-- Shows how a mod reads its options. Prints to data/ue4ss/UE4SS.log.

local BDSM = require("BDSM")

local options = BDSM.options("example-mod", function(key, value)
    print(("[example-mod] %s is now %s\n"):format(key, tostring(value)))
end)

if options.greeting then
    print(("[example-mod] hello, speed %s, colour %s\n"):format(options.speed, options.colour))
end

BDSM.on_key("example-mod", "wave_key", function()
    print("[example-mod] wave\n")
end)

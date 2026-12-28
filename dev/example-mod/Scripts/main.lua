-- Shows how a mod reads its options and draws its own settings page. Prints to
-- data/ue4ss/UE4SS.log.

local BDSM = require("BDSM")

local options = BDSM.options("example-mod", function(key, value)
    print(("[example-mod] %s is now %s\n"):format(key, tostring(value)))
end)

if options.greeting then
    print(("[example-mod] hello, speed %s, colour %s\n"):format(options.speed, options.colour))
end

local waves, size, pet = 0, 3, "cat"
local refresh

BDSM.on_key("example-mod", "wave_key", function()
    print("[example-mod] wave\n")
    waves = waves + 1
    refresh() -- the page may be open
end)

-- The mod's own window in the menu. Without this and `settings_page` in mod.toml,
-- the menu lists the options by itself.
refresh = BDSM.settings_page("example-mod", function(page)
    if page:tab("Options") then
        page:heading("Saved by BDSM")
        page:option("greeting")
        page:option("wave_key")
        page:options("Movement") -- all options of a section
        page:options("Looks")
        page:heading("Presets")
        page:presets() -- from mod.toml, and those that the player saved
        page:button("Double the speed", "FASTER", function()
            BDSM.set_option("example-mod", "speed", math.min(options.speed * 2, 2.0))
            return "Faster!"
        end)
        if options.speed == 2.0 then page:text("That is as fast as it gets.", true) end
    end
    if page:tab("Try things") then
        page:text("These are only kept while the game runs.", true)
        page:value("Waves so far", waves)
        page:button("Wave without the key", "WAVE", function() waves = waves + 1 end)
        page:toggle("Waved already", waves > 0, function(on) waves = on and 1 or 0 end)
        page:number("Size", size, { min = 1, max = 10 }, function(value) size = value end)
        page:choice("Pet", pet, { "cat", "dog", "owl" }, function(value) pet = value end)
    end
end)

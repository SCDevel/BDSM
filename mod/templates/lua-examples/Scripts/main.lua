-- An option of each type, a key, a command and a settings page. Remove what you don't need.
-- What it prints goes to data/ue4ss/UE4SS.log.
-- What the API offers: https://github.com/SCDevel/BDSM/tree/main/docs

local BDSM = require("BDSM")

local ID = "project-id"

-- Has the current values. The function is called after each change.
local options = BDSM.options(ID, function(key, value)
    print(("[%s] %s is now %s\n"):format(ID, key, tostring(value)))
end)

local waves = 0
local refresh -- draws the settings page again

local function wave()
    waves = waves + 1
    BDSM.message(("Wave %d, in %s"):format(waves, options.colour))
    refresh()
end

-- The key that the player chose for the option `wave_key`.
BDSM.on_key(ID, "wave_key", wave)

-- In the console: bdsm wave
BDSM.command("wave", "bdsm wave    waves without the key", wave)

-- Called in the lobby and on each map.
BDSM.on_arrive(function()
    if options.greeting then BDSM.message("Hello from " .. ID .. "!") end
end)

-- The mod's own settings page. Without this and `settings_page` in mod.toml, the menu lists
-- the options by itself.
refresh = BDSM.settings_page(ID, function(page)
    if page:tab("Options") then
        page:option("greeting")
        page:option("wave_key")
        page:options("Movement") -- all options of a section
        page:options("Looks")
        page:heading("Presets")
        page:presets()
    end
    if page:tab("Waves") then
        page:value("Waves so far", waves)
        page:button("Wave without the key", "WAVE", wave)
        page:button("Start again", "RESET", function()
            waves = 0
            return "The waves were reset."
        end)
    end
end)

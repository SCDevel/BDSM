-- The API for mods. Everything is explained in docs/api.
--
--     local BDSM = require("BDSM")
--     local options = BDSM.options("my-mod")
--
-- Only what is listed here is for mods. The other files can change in any version.

local options = require("BDSM.options")
local messages = require("BDSM.messages")

return {
    -- docs/api/options.md
    options = options.options,
    host_options = options.host_options,
    set_option = options.set_option,
    -- docs/api/settings-page.md
    settings_page = require("BDSM.settings_page").settings_page,
    -- docs/api/assets.md
    asset = require("BDSM.assets").asset,
    -- docs/api/keys.md
    on_key = require("BDSM.keys").on_key,
    -- docs/api/commands.md
    command = require("BDSM.commands").command,
    -- docs/api/messages.md
    message = messages.message,
}

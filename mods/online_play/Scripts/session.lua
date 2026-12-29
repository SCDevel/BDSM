-- What BDSM.exe told about this run, with the mods as they are now. Settings that the
-- player changes here are kept in this table.

local core = require("BDSM.core")
local installed = require("BDSM.installed")

local start = core.session()

return setmetatable({
    -- How the menu hosts: through Steam, or for anyone with the address.
    with_steam = true,
    -- The port can be changed for the next start; this run keeps its own.
    running_port = start.host_port,
}, { __index = function(_, name)
    if name == "mods" then return installed.list() end
    return start[name]
end })

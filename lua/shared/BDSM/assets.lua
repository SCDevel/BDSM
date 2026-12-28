-- Files that BDSM downloaded for a mod. See docs/api/assets.md.

local core = require("BDSM.core")

local assets = {}

---The full path of a file that your mod lists under `[assets]` in mod.toml. The file is
---there whenever your mod runs.
---@param id string the id of your mod
---@param name string as in mod.toml, for example "sounds/horn.wav"
---@return string path
function assets.asset(id, name)
    for _, known in ipairs(core.find_mod(id).assets or {}) do
        if known == name then
            return core.session().assets_dir .. "\\" .. id .. "\\" .. (name:gsub("/", "\\"))
        end
    end
    error("mod '" .. id .. "' has no asset '" .. tostring(name) .. "'", 2)
end

return assets

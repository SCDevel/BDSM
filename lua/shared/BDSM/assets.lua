-- Files of a mod. See docs/api/assets.md.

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

---The full path of a file in your mod's own folder.
---@param id string the id of your mod
---@param name string as seen from the folder with mod.toml, for example "files/chair.glb"
---@return string path
function assets.file(id, name)
    core.find_mod(id)
    if type(name) ~= "string" or name == "" or name:find("[:%c]") or name:find("^[/\\]") or ("/" .. name .. "/"):find("[/\\]%.%.[/\\]") then
        error("'" .. tostring(name) .. "' is not a file in the mod's folder", 2)
    end
    return core.session().mods_dir .. "\\" .. id .. "\\" .. (name:gsub("/", "\\"))
end

return assets

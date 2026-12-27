-- For mods: reads the options a mod declares in its mod.toml, with the values
-- the player chose.
--
--     local options = require("BDSM").options("my-mod", function(key, value)
--         print(key .. " is now " .. tostring(value) .. "\n")
--     end)
--     print(options.speed)

local BDSM = {}

-- How often changes made in the menu are looked up, in milliseconds.
local INTERVAL = 250

-- Name of the variable through which the menu passes a changed option on.
function BDSM.variable(id, key)
    return "bdsm:" .. id .. ":" .. key
end

-- Describes this run: BDSM's version, installed mods and their options.
function BDSM.session()
    local folder = os.getenv("BDSM_RUN_DIR")
    if not folder then error("BDSM_RUN_DIR is not set; start the game with BDSM.exe") end
    return dofile(folder .. "\\session.lua")
end

-- Returns a table with the current value of each option. It follows changes the
-- player makes while playing; `changed(key, value)` is then called on the game
-- thread, if given.
function BDSM.options(id, changed)
    local declared
    for _, item in ipairs(BDSM.session().mods) do
        if item.id == id then declared = item.options end
    end
    if not declared then error("BDSM knows no mod with the id '" .. tostring(id) .. "'", 2) end

    local values = {}
    for _, option in ipairs(declared) do values[option.key] = option.value end
    local function update()
        for _, option in ipairs(declared) do
            local key = option.key
            local value = ModRef:GetSharedVariable(BDSM.variable(id, key))
            if value ~= nil and value ~= values[key] then
                values[key] = value
                if changed then
                    local ok, problem = pcall(changed, key, value)
                    if not ok then print(("[%s] option %s: %s\n"):format(id, key, problem)) end
                end
            end
        end
    end
    if #declared > 0 then LoopInGameThreadWithDelay(INTERVAL, update) end
    return values
end

return BDSM

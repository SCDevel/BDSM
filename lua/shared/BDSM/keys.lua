-- Keys that players choose. See docs/api/keys.md.

local options = require("BDSM.options")

local keys = {}

-- How long a newly bound key is ignored, in milliseconds: UE4SS reports a key
-- that was pressed at any time before as if it was pressed just then.
local SETTLE = 250

-- Windows' codes for keys that UE4SS's `Key` table doesn't have.
keys.MODIFIERS = {
    LEFT_SHIFT = 0xA0, RIGHT_SHIFT = 0xA1,
    LEFT_CONTROL = 0xA2, RIGHT_CONTROL = 0xA3,
    LEFT_ALT = 0xA4, RIGHT_ALT = 0xA5,
}

-- Keys that can be held while pressing another, in the order used in names such
-- as CONTROL+SHIFT+G.
keys.HELD = { "CONTROL", "SHIFT", "ALT" }

-- Every combination of held keys: the start of the name, and UE4SS's codes.
local function combinations()
    local all = { { prefix = "", codes = {} } }
    for _, name in ipairs(keys.HELD) do
        for index = 1, #all do
            local codes = { table.unpack(all[index].codes) }
            codes[#codes + 1] = ModifierKey[name]
            all[#all + 1] = { prefix = all[index].prefix .. name .. "+", codes = codes }
        end
    end
    return all
end

-- Calls `run(prefix)` on the game thread whenever a key or mouse button is
-- pressed. The prefix names the keys held meanwhile, such as "SHIFT+". A name
-- with a prefix, such as SHIFT+G, only counts with exactly those keys held.
-- Returns false if there is no key with that name.
function keys.on_press(name, run)
    local wanted, key = name:match("^(.*%+)([^+]+)$")
    local code = Key[key or name] or keys.MODIFIERS[key or name]
    if not code then return false end
    local found = false
    -- UE4SS only reports a key when exactly the registered keys are held.
    for _, held in ipairs(combinations()) do
        if not wanted or wanted == held.prefix then
            local function report() ExecuteInGameThread(function() run(held.prefix) end) end
            if #held.codes == 0 then
                found = pcall(RegisterKeyBind, code, report) or found
            else
                found = pcall(RegisterKeyBind, code, held.codes, report) or found
            end
        end
    end
    return found
end

---Calls `run` whenever the player presses the key they chose for an option with
---`type = "key"`. Follows changes made in the menu. A key without Ctrl, Shift or Alt also
---counts while those are held, for example while running.
---@param id string the id of your mod
---@param key string the key of the option
---@param run fun()
function keys.on_key(id, key, run)
    local values
    local bound = {}
    local function listen(name)
        if bound[name] ~= nil then return end
        bound[name] = false
        local found = keys.on_press(name, function()
            if bound[name] and values[key] == name then run() end
        end)
        ExecuteInGameThreadWithDelay(SETTLE, function() bound[name] = true end)
        if not found then print(("[%s] there is no key named %s\n"):format(id, name)) end
    end
    values = options.options(id, function(changed, value)
        if changed == key then listen(value) end
    end)
    if not values[key] then error("mod '" .. id .. "' has no option '" .. tostring(key) .. "'", 2) end
    listen(values[key])
end

return keys

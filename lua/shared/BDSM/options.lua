-- Options that a mod declares in its mod.toml. See docs/api/options.md.

local core = require("BDSM.core")

local options = {}

-- Returns why an option can't have this value, or false.
local function problem_with(option, value)
    if option.type == "toggle" then return type(value) ~= "boolean" and "it is true or false" end
    if option.type == "number" then
        return (type(value) ~= "number" or not (value >= option.min and value <= option.max))
            and ("it goes from %s to %s"):format(option.min, option.max)
    end
    if option.type == "choice" then
        for _, choice in ipairs(option.choices) do
            if choice == value then return false end
        end
        return "that is not one of its choices"
    end
    return "only the player sets keys"
end

-- What looks up changed options, so that a settings page never shows old ones.
local updates = {}
function options.update()
    for _, update in ipairs(updates) do update() end
end

-- Keeps `values` up to date with what `read(option)` returns, and tells about changes.
local function follow(id, declared, values, read, changed)
    for _, option in ipairs(declared) do values[option.key] = read(option) end
    local function update()
        for _, option in ipairs(declared) do
            local value = read(option)
            if value ~= values[option.key] then
                values[option.key] = value
                if changed then core.try(id .. ", option " .. option.key, changed, option.key, value) end
            end
        end
    end
    updates[#updates + 1] = update
    if #declared > 0 then LoopInGameThreadWithDelay(core.INTERVAL, update) end
    return values
end

local function own_value(id, option)
    local value = core.get(core.option_variable(id, option.key))
    if value == nil then return option.value end
    return value
end

---The options of your mod, with the values that this player chose. The table follows
---changes that the player makes while playing.
---@param id string the id of your mod
---@param changed? fun(key: string, value: boolean|number|string) called after each change
---@return table<string, boolean|number|string>
function options.options(id, changed)
    return follow(id, core.find_mod(id).options, {}, function(option) return own_value(id, option) end, changed)
end

-- The host's values come from another computer, so they are checked like any other.
local function parse(declared, text)
    local values = {}
    for key, value in text:gmatch("([%w_]+)=([^\n]*)") do
        for _, option in ipairs(declared) do
            if option.key == key and not option.personal then
                if option.type == "toggle" then
                    if value == "true" then value = true elseif value == "false" then value = false end
                elseif option.type == "number" then
                    value = tonumber(value)
                    value = value and value + 0.0
                end
                if not problem_with(option, value) then values[key] = value end
            end
        end
    end
    return values
end

---Like `options`, but in somebody else's game the host's values count. Options with
---`personal = true` in mod.toml, and keys, stay each player's own. The host needs the
---mod too.
---@param id string the id of your mod
---@param changed? fun(key: string, value: boolean|number|string) called after each change
---@return table<string, boolean|number|string> values
---@return fun(): boolean arrived whether the host's values are known; false for the host
function options.host_options(id, changed)
    local declared = core.find_mod(id).options
    local name, known, theirs = core.host_variable(id), "", {}
    core.append(core.FOLLOWERS, id)
    local function look()
        local text = core.get(name) or ""
        if text ~= known then known, theirs = text, parse(declared, text) end
    end
    look()
    local values = follow(id, declared, {}, function(option)
        look()
        local value = theirs[option.key]
        if value == nil then value = own_value(id, option) end
        return value
    end, changed)
    return values, function() return known ~= "" end
end

-- For BDSM and its own mods -----------------------------------------------------

-- Whether a mod wants its options to follow the host's.
function options.follows_host(id)
    return ("\n" .. (core.get(core.FOLLOWERS) or "")):find("\n" .. id .. "\n", 1, true) ~= nil
end

-- What guests need to know about the options of a mod.
function options.for_guests(id)
    local lines = {}
    for _, option in ipairs(core.find_mod(id).options) do
        if option.type ~= "key" and not option.personal then
            lines[#lines + 1] = option.key .. "=" .. tostring(own_value(id, option))
        end
    end
    return table.concat(lines, "\n")
end

-- Passes the host's values on to a mod: "key=value" per line, or "" outside of
-- somebody else's game.
function options.tell_host_values(id, text)
    if (core.get(core.host_variable(id)) or "") ~= text then core.set(core.host_variable(id), text) end
end

---Changes an option of your mod, as if this player did it in the menu: it is saved, and
---`changed` is called. Not for keys.
---@param id string the id of your mod
---@param key string
---@param value boolean|number|string
function options.set_option(id, key, value)
    local option
    for _, one in ipairs(core.find_mod(id).options) do
        if one.key == key then option = one end
    end
    if not option then error("mod '" .. id .. "' has no option '" .. tostring(key) .. "'", 2) end
    local problem = problem_with(option, value)
    if problem then error(("option '%s' can't be %s: %s"):format(key, tostring(value), problem), 2) end
    if option.type == "number" then value = value + 0.0 end
    core.set(core.option_variable(id, key), value)
    core.append(core.CHANGES, id .. "\t" .. key)
end

return options

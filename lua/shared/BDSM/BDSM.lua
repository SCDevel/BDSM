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
-- How long a newly bound key is ignored, in milliseconds: UE4SS reports a key
-- that was pressed at any time before as if it was pressed just then.
local SETTLE = 250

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

-- Texts of mods that wait to be shown, one per line.
local MESSAGES = "bdsm:messages"

-- Shows a short text at the top of the screen for a few seconds.
--
--     require("BDSM").message("Hello")
function BDSM.message(text)
    local waiting = ModRef:GetSharedVariable(MESSAGES) or ""
    local line = tostring(text):gsub("%c", " ")
    ModRef:SetSharedVariable(MESSAGES, waiting .. line .. "\n")
end

-- For BDSM's menu: calls `show(text)` for each text that waits.
function BDSM.each_message(show)
    local waiting = ModRef:GetSharedVariable(MESSAGES) or ""
    if waiting == "" then return end
    ModRef:SetSharedVariable(MESSAGES, "")
    for line in waiting:gmatch("[^\n]+") do show(line) end
end

-- Commands of mods, one per line: the name, a tab, and how it is used.
local COMMANDS = "bdsm:commands"
local function call_of(name) return "bdsm:command:" .. name end

-- Adds the console command `bdsm <name>`. `usage` explains it in `bdsm help`.
-- `run(...)` gets the words after the name, on the game thread. It can answer
-- with BDSM.message.
--
--     require("BDSM").command("greet", "bdsm greet <name>   say hello", function(name) ... end)
function BDSM.command(name, usage, run)
    local known = false
    for _, command in ipairs(BDSM.commands()) do known = known or command.name == name end
    if not known then
        local list = ModRef:GetSharedVariable(COMMANDS) or ""
        ModRef:SetSharedVariable(COMMANDS, list .. name .. "\t" .. usage:gsub("%c", " ") .. "\n")
    end
    LoopInGameThreadWithDelay(INTERVAL, function()
        local words = ModRef:GetSharedVariable(call_of(name)) or ""
        if words == "" then return end
        ModRef:SetSharedVariable(call_of(name), "")
        local list = {}
        for word in words:gmatch("%S+") do list[#list + 1] = word end
        local ok, problem = pcall(run, table.unpack(list))
        if not ok then print(("[BDSM] command %s: %s\n"):format(name, tostring(problem))) end
    end)
end

-- For BDSM's console: the commands of all mods that run.
function BDSM.commands()
    local list = {}
    for name, usage in (ModRef:GetSharedVariable(COMMANDS) or ""):gmatch("([^\t\n]+)\t([^\n]*)\n") do
        list[#list + 1] = { name = name, usage = usage }
    end
    return list
end

-- For BDSM's console: runs a mod's command. Returns false if there is none.
function BDSM.call(name, words)
    for _, command in ipairs(BDSM.commands()) do
        if command.name == name then
            -- Never empty, so that the mod notices a call without words.
            ModRef:SetSharedVariable(call_of(name), table.concat(words, " ") .. " ")
            return true
        end
    end
    return false
end

-- Windows' codes for keys that UE4SS's `Key` table doesn't have.
BDSM.MODIFIERS = {
    LEFT_SHIFT = 0xA0, RIGHT_SHIFT = 0xA1,
    LEFT_CONTROL = 0xA2, RIGHT_CONTROL = 0xA3,
    LEFT_ALT = 0xA4, RIGHT_ALT = 0xA5,
}

-- Keys that can be held while pressing another, in the order used in names such
-- as CONTROL+SHIFT+G.
BDSM.HELD = { "CONTROL", "SHIFT", "ALT" }

-- Every combination of held keys: the start of the name, and UE4SS's codes.
local function combinations()
    local all = { { prefix = "", codes = {} } }
    for _, name in ipairs(BDSM.HELD) do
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
function BDSM.on_press(name, run)
    local wanted, key = name:match("^(.*%+)([^+]+)$")
    local code = Key[key or name] or BDSM.MODIFIERS[key or name]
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

-- Calls `run` whenever the player presses the key they chose for an option with
-- `type = "key"`. Follows changes made in the menu. A key without Ctrl, Shift or
-- Alt also counts while those are held, for example while running.
--
--     require("BDSM").on_key("my-mod", "wave_key", function() ... end)
function BDSM.on_key(id, key, run)
    local options
    local bound = {}
    local function listen(name)
        if bound[name] ~= nil then return end
        bound[name] = false
        local found = BDSM.on_press(name, function()
            if bound[name] and options[key] == name then run() end
        end)
        ExecuteInGameThreadWithDelay(SETTLE, function() bound[name] = true end)
        if not found then print(("[%s] there is no key named %s\n"):format(id, name)) end
    end
    options = BDSM.options(id, function(changed, value)
        if changed == key then listen(value) end
    end)
    if not options[key] then error("mod '" .. id .. "' has no option '" .. tostring(key) .. "'", 2) end
    listen(options[key])
end

return BDSM

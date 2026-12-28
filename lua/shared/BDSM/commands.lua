-- Console commands of mods. See docs/api/commands.md.

local core = require("BDSM.core")

local commands = {}

-- The commands of all mods that run.
function commands.list()
    local list = {}
    for name, usage in (core.get(core.COMMANDS) or ""):gmatch("([^\t\n]+)\t([^\n]*)\n") do
        list[#list + 1] = { name = name, usage = usage }
    end
    return list
end

---Adds the console command `bdsm <name>`.
---@param name string one word, in lower case
---@param usage string explains it in `bdsm help`
---@param run fun(...: string) gets the words after the name, on the game thread
function commands.command(name, usage, run)
    local known = false
    for _, command in ipairs(commands.list()) do known = known or command.name == name end
    if not known then core.append(core.COMMANDS, name .. "\t" .. core.plain(usage)) end
    LoopInGameThreadWithDelay(core.INTERVAL, function()
        local words = core.take(core.call_variable(name))
        if words == "" then return end
        local list = {}
        for word in words:gmatch("%S+") do list[#list + 1] = word end
        core.try("command " .. name, run, table.unpack(list))
    end)
end

return commands

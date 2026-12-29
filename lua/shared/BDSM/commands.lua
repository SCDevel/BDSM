-- Console commands of mods. See docs/api/commands.md.

local core = require("BDSM.core")

local commands = {}

local own = {} -- this mod's, by name

-- The commands of all mods that run.
function commands.list()
    local list = {}
    for name, usage in (core.get(core.COMMANDS) or ""):gmatch("([^\t\n]+)\t([^\n]*)\n") do
        list[#list + 1] = { name = name, usage = usage }
    end
    return list
end

local function look()
    for name, run in pairs(own) do
        local words = core.take(core.call_variable(name))
        if words ~= "" then
            local list = {}
            for word in words:gmatch("%S+") do list[#list + 1] = word end
            core.try("command " .. name, run, table.unpack(list))
        end
    end
end

---Adds the console command `bdsm <name>`.
---@param name string one word, in lower case
---@param usage string explains it in `bdsm help`
---@param run fun(...: string) gets the words after the name, on the game thread
function commands.command(name, usage, run)
    local known = false
    for _, command in ipairs(commands.list()) do known = known or command.name == name end
    if not known then core.append(core.COMMANDS, name .. "\t" .. core.plain(usage)) end
    if not next(own) then LoopInGameThreadWithDelay(core.INTERVAL, look) end
    own[name] = run
end

---Writes a line to the console, and to the log.
---@param text string
function commands.reply(text)
    text = core.plain(text)
    print("[BDSM] " .. text .. "\n")
    local controller = require("UEHelpers").GetPlayerController()
    -- The engine writes such texts to the console of the player.
    if core.valid(controller) then controller:ClientMessage(text, FName("Event"), 0.0) end
end

return commands

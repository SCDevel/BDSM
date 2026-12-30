-- BDSM's own in-game mod: the menu, and what other mods need. Hosting and joining games is
-- a mod of its own, mods/online_play.

local menu_side = require("menu_side")
local game = require("BDSM.game")
local installed = require("BDSM.installed")
local keys = require("keys")
local menu = require("menu")
local messages = require("messages")
local pages = require("pages")

local session = menu_side.session()

local USAGE = {
    "bdsm settings             open the menu",
    "bdsm restart              restart Bodycam",
    "bdsm help                 list these commands",
}

-- Each command gets a function that shows a line of text.
local COMMANDS = {
    restart = function(say) game.restart(say) end,
    settings = function() menu.open() end,
    help = function(say)
        for _, command in ipairs(menu_side.commands()) do say(command.usage) end
        for _, line in ipairs(USAGE) do say(line) end
    end,
}

RegisterConsoleCommandHandler("bdsm", function(_, parts, output)
    -- The console's output only exists while the command runs. Later texts, such as
    -- replies from BDSM.exe, are shown on the screen.
    local over = false
    local function say(text)
        if over then return messages.add(text) end
        print("[BDSM] " .. text .. "\n")
        output:Log("[BDSM] " .. text)
    end
    local name = (parts[1] or "help"):lower()
    local command = COMMANDS[name]
    if command then
        local ok, message = pcall(command, say, parts[2])
        if not ok then say("Command failed: " .. tostring(message)) end
    elseif not menu_side.call(name, { table.unpack(parts, 2) }) then
        say("Unknown command '" .. name .. "'. See: bdsm help")
    end
    over = true
    return true
end)

pages.commands = USAGE
pages.mod_commands = menu_side.commands
pages.actions = {
    restart = game.restart,
    is_guest = function() return game.now().role == "guest" end,
}
local running = 0
for _, mod in ipairs(session.mods) do
    -- The menu changes the status for the next start; this run keeps its mods.
    mod.running = installed.starts(session, mod)
    if mod.running then running = running + 1 end
end

-- UE4SS has set the console's keys by the time this runs.
menu.start(session, keys.remove_console_shortcut)

print(("[BDSM] version %s, game build %s, %d of %d mod(s) on\n"):format(
    session.version, session.build, running, #session.mods))

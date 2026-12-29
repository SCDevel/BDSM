-- BDSM's own in-game mod: the menu, and what other mods need. Hosting and joining games is
-- a mod of its own, mods/online_play.

local asset_list = require("asset_list")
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
    "bdsm assets [text]        list the game's meshes and materials in data/assets.txt, for map makers",
    "bdsm help                 list these commands",
}

-- Each command gets a function that shows a line of text.
local COMMANDS = {
    assets = function(say, text)
        if game.now().place ~= "lobby" then return say("This works in the lobby only") end
        asset_list.write((text or ""):lower(), say)
    end,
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
    type_text = menu.type_text,
    restart = game.restart,
    is_guest = function() return game.now().role == "guest" end,
    use_menu_key = menu.use_key,
    use_console_key = function(name)
        local new = keys.engine_name(name)
        return new ~= nil and keys.set_console_key(new)
    end,
}
local running = 0
for _, mod in ipairs(session.mods) do
    -- The menu changes the status for the next start; this run keeps its mods.
    mod.running = installed.starts(session, mod)
    if mod.running then running = running + 1 end
end

menu.start(session, function()
    -- UE4SS has set F10 by now.
    local key = keys.engine_name(session.console_key)
    if not key or not keys.set_console_key(key) then
        print("[BDSM] the console key " .. session.console_key .. " can't be used; F10 still works\n")
    end
end)

print(("[BDSM] version %s, game build %s, %d of %d mod(s) on\n"):format(
    session.version, session.build, running, #session.mods))

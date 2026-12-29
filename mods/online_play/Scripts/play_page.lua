-- The PLAY page: hosting, and what the host can do about the players.

local game = require("BDSM.game")
local guests = require("guests")
local hosting = require("hosting")
local launcher = require("BDSM.launcher")
local maps = require("BDSM.maps")
local session = require("session")

local play_page = {}

local state = hosting.state
local mode, map = maps.MODES[1], nil

-- A password can be typed in the console too, where a space would end it.
function play_page.read_password(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" then return true, nil end
    if text:find("[%s%c]") or #text > 64 then
        return false, "Passwords can have up to 64 characters and no spaces."
    end
    return true, text
end

local function names_of_modes()
    local names = {}
    for index, one in ipairs(maps.MODES) do names[index] = maps.mode_name(one) end
    return names
end

local function has(list, wanted)
    for _, one in ipairs(list) do
        if one == wanted then return true end
    end
    return false
end

-- The other players, for the host.
local function add_guests(page, later)
    local list = guests.list()
    if #list == 0 then return end
    page:heading("Players in your game")
    for _, guest in ipairs(list) do
        local name = guest.name or "A player"
        if guest.leaving then
            page:value(name, "REMOVED")
        else
            page:buttons(name, {
                { text = "KICK", run = function()
                    guests.kick(guest)
                    return name .. " was removed. This player can join again unless blocked."
                end },
                { text = "BLOCK", run = later(function(say) guests.block(guest, say) end) },
            }, guests.has_password() and not guest.ready and "WAITING FOR PASSWORD" or nil)
        end
    end
end

local function add_blocked(page, later)
    if #session.blocked == 0 then return end
    page:heading("Blocked players")
    page:text("Blocked players can't join your games. A new BDSM installation counts as a new player.", true)
    for _, one in ipairs(session.blocked) do
        page:button(one.name, "UNBLOCK", later(function(say) guests.unblock(one, say) end))
    end
end

-- Adds what the host can choose. Returns the password for the new game, or false and what
-- is wrong with it.
local function add_connection(page, later)
    -- A party keeps its connection.
    if not state.party then
        page:choice("Connection", session.with_steam and "STEAM" or "DIRECT", { "STEAM", "DIRECT" }, function(new)
            session.with_steam = new == "STEAM"
        end)
    end
    if session.with_steam then
        page:toggle("Mod sync: friends can download required mods", session.share_mods, later(function(say, on)
            launcher.send({ action = "set-share-mods", enabled = on }, function(ok, message)
                if ok then session.share_mods = on end
                say(message)
            end)
        end))
        return true, nil
    end
    if state.party then return true, nil end
    page:text("Players join with the console command bdsm join. bdsm port shows your address and port.", true)
    return play_page.read_password(page:input("password", "Password (optional)", "no password", true))
end

-- `actions` are those of main.lua. `later(run)` makes what a button calls from a function
-- that gets `say`, which can be used at once or later.
function play_page.draw(page, actions, later)
    local fine, password -- known when a button is pressed
    local function opens(run)
        return later(function(say)
            if not fine then return say(password) end
            run(say)
        end)
    end
    if state.notice then page:text(state.notice) end
    if state.party then
        page:heading("Party")
        page:button("The party is open to others", "CLOSE", later(actions.leave))
        page:text("Select a match below. START moves the whole party to it.", true)
    elseif state.guest then
        page:heading("Connected to another player's game")
        page:text("The host selects the match. Hosting or joining another game disconnects you from this one.", true)
    elseif state.in_lobby then
        page:heading("Party")
        page:button("Gather players in this lobby", "OPEN PARTY",
            opens(function(say) actions.party(session.with_steam, say, password) end))
    end

    page:heading(state.party and "Start a match" or "Host a game")
    local names = names_of_modes()
    page:choice("Mode", maps.mode_name(mode), names, function(name)
        for index, one in ipairs(names) do
            if one == name then mode = maps.MODES[index] end
        end
    end)
    local choices = maps.with_mode(mode)
    if not has(choices, map) then map = choices[1] end
    page:choice("Map", map, choices, function(name) map = name end)
    fine, password = add_connection(page, later)
    page:button(state.party and "Moves the whole party to the match"
        or session.with_steam and "Steam friends can join" or "Anyone with your address can join",
        state.party and "START" or "HOST",
        opens(function(say) actions.host(maps.find(mode, map), session.with_steam, say, password) end))
    add_guests(page, later)
    add_blocked(page, later)

    page:heading("This game")
    if state.hosts then
        page:button("Return to the main lobby with all players", "LOBBY FOR ALL", later(actions.lobby_for_all))
    end
    if state.guest or not state.in_lobby then
        page:button(state.hosts and "Return to the main lobby and end the game for all players"
            or "Return to the main lobby", "LEAVE", later(actions.leave))
    end
    page:button("Restart Bodycam", "RESTART", later(function(say) game.restart(say) end))
    page:button("Close Bodycam", "QUIT", game.quit)
end

return play_page

-- The other end of the API for mods: what they asked for, for BDSM's own menu.

local commands = require("BDSM.commands")
local core = require("BDSM.core")

local menu_side = { session = core.session, commands = commands.list }

-- Calls `show(text)` for each text that mods want to show.
function menu_side.each_message(show)
    for line in core.take(core.MESSAGES):gmatch("[^\n]+") do show(line) end
end

-- Calls `send(player, text)` for each text for another player. `player` is the full
-- name of their controller.
function menu_side.each_player_message(send)
    for player, text in core.take(core.PLAYER_MESSAGES):gmatch("([^\t\n]+)\t([^\n]+)\n") do send(player, text) end
end

-- Runs a mod's command. Returns false if there is none.
function menu_side.call(name, words)
    for _, command in ipairs(commands.list()) do
        if command.name == name then
            -- Never empty, so that the mod notices a call without words.
            core.set(core.call_variable(name), table.concat(words, " ") .. " ")
            return true
        end
    end
    return false
end

-- Tells a running mod the new value of an option.
function menu_side.tell_option(id, key, value) core.set(core.option_variable(id, key), value) end

-- Calls `save(id, key, value)` for each option that mods changed.
function menu_side.each_change(save)
    local seen = {}
    for id, key in core.take(core.CHANGES):gmatch("([^\t\n]+)\t([^\n]+)\n") do
        local name = core.option_variable(id, key)
        if not seen[name] then save(id, key, core.get(name)) end
        seen[name] = true
    end
end

-- Whether a mod wants its options to follow the host's.
function menu_side.follows_host(id)
    return ("\n" .. (core.get(core.FOLLOWERS) or "")):find("\n" .. id .. "\n", 1, true) ~= nil
end

-- Passes the host's values on to a mod: "key=value" per line, or "" outside of
-- somebody else's game.
function menu_side.tell_host_values(id, text)
    if (core.get(core.host_variable(id)) or "") ~= text then core.set(core.host_variable(id), text) end
end

-- Asks for a mod's page. `question` has a `number`, and for a press
-- the `drawing`, the `row` and the `action`; `tab` is the one to show.
function menu_side.ask_page(id, question)
    core.set(core.page_variable(id, "ask"), table.concat({
        question.number, question.drawing or 0, question.row or 0, question.action or "", question.tab or "",
    }, "\t"))
end

-- The answer to a question, or nil. `text` is the same if the page is.
function menu_side.page_answer(id, number)
    local answer = core.get(core.page_variable(id, "answer")) or ""
    local asked, drawing, tab, message, text = answer:match("^(%d+)\t(%d+)\t([^\t\n]*)\t([^\t\n]*)\n(.*)$")
    if tonumber(asked) ~= number then return nil end
    local tabs, rows = {}, {}
    for line in text:gmatch("[^\n]+") do
        local fields = {}
        for name, value in line:gmatch("(%a+)=([^\t]*)") do fields[name] = value end
        local list = fields.kind == "tab" and tabs or rows
        list[#list + 1] = fields.kind == "tab" and fields.label or fields
    end
    return { drawing = tonumber(drawing), tab = tab, message = message, tabs = tabs, rows = rows, text = tab .. "\n" .. text }
end

-- Differs after the mod wants its page drawn again.
function menu_side.page_changes(id) return core.get(core.page_variable(id, "changed")) or 0 end

return menu_side

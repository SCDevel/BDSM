-- The other end of the API for mods: what they asked for, for BDSM's own menu.

local commands = require("BDSM.commands")
local core = require("BDSM.core")

local menu_side = { session = core.session, commands = commands.list }

-- Calls `show(text, seconds)` for each text that mods want to show.
function menu_side.each_message(show)
    for seconds, text in core.take(core.MESSAGES):gmatch("([^\t\n]+)\t([^\n]*)\n") do show(text, tonumber(seconds)) end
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

-- The pages that mods add to the menu: each with the `id` of the mod, `title`, `order` and
-- the `key` for questions about it.
function menu_side.pages()
    local list = {}
    for id, order, title in (core.get(core.PAGES) or ""):gmatch("([^\t\n]+)\t([^\t\n]+)\t([^\n]*)\n") do
        list[#list + 1] = { id = id, title = title, order = tonumber(order), key = id .. "/" .. title }
    end
    return list
end

-- Returns the title of the page that a mod wants to open the menu with, " " for any, or "".
function menu_side.page_to_open() return core.take(core.OPEN) end

-- Asks for a mod's page; see BDSM/page.lua for the question.
function menu_side.ask_page(key, question) core.set(core.page_variable(key, "ask"), core.pack(question)) end

-- The answer to a question, or nil. `text` is the same if the page is.
function menu_side.page_answer(key, number)
    local answer = core.unpack(core.get(core.page_variable(key, "answer")))
    if not answer or answer.number ~= number then return nil end
    answer.text = core.pack({ answer.tab or "", answer.tabs, answer.rows })
    return answer
end

-- How far the bar on a mod's page is: the part that is done, and a text.
function menu_side.page_progress(key)
    local now = core.unpack(core.get(core.page_variable(key, "progress")))
    return now and tonumber(now.part) or 0.0, now and now.text or ""
end

-- Tells a mod that the player sees the picture on its page, and how far the mouse was dragged
-- across it since the last time.
local pictures = {}
function menu_side.follow_picture(key, x, y)
    local now = pictures[key] or { count = 0, x = 0, y = 0 }
    pictures[key] = now
    now.count, now.x, now.y = now.count + 1, now.x + x, now.y + y
    core.set(core.page_variable(key, "picture"), core.pack(now))
end

-- Differs after the mod wants its page drawn again.
function menu_side.page_changes(key) return core.get(core.page_variable(key, "changed")) or 0 end

return menu_side

-- Asks BDSM's menu to do something that needs the player's agreement or changes the
-- installed mods. Only for BDSM's own mods: what is here can do harm, so it is not part
-- of the API, and can change in any version.

local core = require("BDSM.core")

local actions = {}

local INTERVAL = 50 -- milliseconds

-- Calls `done(ok, message)` once it is done, which can take until the player decided.
-- `details.page` is the page of the menu that asks. See answers.lua for the actions.
function actions.ask(action, details, done)
    local number = core.next_number()
    core.set(core.ask_variable(number), core.pack({ action = action, details = details }))
    core.append(core.ASKS, tostring(number))
    local function look()
        local answer = core.take(core.answer_variable(number))
        if answer == "" then return ExecuteInGameThreadWithDelay(INTERVAL, look) end
        answer = core.unpack(answer)
        done(answer.ok, answer.message)
    end
    look()
end

return actions

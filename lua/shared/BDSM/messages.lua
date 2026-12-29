-- Short texts on the screen. See docs/api/messages.md.

local core = require("BDSM.core")

local messages = {}

-- What another player's game knows such a text by.
messages.KIND = "BDSM.message"
local BRIEFLY = 3 -- seconds

---Shows a text at the top of the screen for a few seconds.
---@param text string
---@param player? any the PlayerController of another player who should see it instead.
---Only the host can do that.
---@param seconds? number how long, 3 if left out. Not for other players.
function messages.message(text, player, seconds)
    text = core.plain(text)
    if player == nil or player:IsLocalController() then
        return core.append(core.MESSAGES, ("%g\t%s"):format(seconds or BRIEFLY, text))
    end
    player:ClientMessage(text, FName(messages.KIND), 0.0)
end

return messages

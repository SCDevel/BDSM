-- Short texts on the screen. See docs/api/messages.md.

local core = require("BDSM.core")

local messages = {}

---Shows a text at the top of the screen for a few seconds.
---@param text string
---@param player? any the PlayerController of another player who should see it instead.
---Only the host can do that.
function messages.message(text, player)
    text = core.plain(text)
    if player == nil or player:IsLocalController() then return core.append(core.MESSAGES, text) end
    core.append(core.PLAYER_MESSAGES, player:GetFullName() .. "\t" .. text)
end

return messages

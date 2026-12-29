-- Texts between the copies of a mod in the games of several players. See
-- docs/api/player-messages.md. They use the game's own connection:
--
--   host to guest:  ClientMessage of the kind "BDSM.mod": the mod's ID, a line break, the text
--   guest to host:  ServerExecRPC: "bdsm-mod <the mod's ID> <the text>"

local core = require("BDSM.core")
local players = require("BDSM.players")
local UEHelpers = require("UEHelpers")

local channel = {}

local CONTROLLER, KIND = "/Script/Engine.PlayerController", "BDSM.mod"
local LONGEST = 4096 -- bytes

local receivers -- by the mod's ID

local function deliver(id, text, controller)
    local run = receivers[id]
    if not run or #text > LONGEST then return end
    -- Outside of the engine's own call.
    ExecuteInGameThreadWithDelay(1, function()
        if controller and not controller:IsValid() then return end
        core.try(id .. ", message from another player", run, text, controller)
    end)
end

local function listen()
    receivers = {}
    RegisterHook(CONTROLLER .. ":ClientMessage", function(_, text, kind)
        if kind:get():ToString() ~= KIND then return end
        local id, rest = text:get():ToString():match("^([%w_/-]+)\n(.*)$")
        if id then deliver(id, rest, nil) end
    end)
    RegisterHook(CONTROLLER .. ":ServerExecRPC", function(self, text)
        local id, rest = text:get():ToString():match("^bdsm%-mod ([%w_/-]+) (.*)$")
        if not id or not receivers[id] then return end
        -- Not from somebody who hasn't been let in.
        local name = self:get():GetFullName()
        if not ("\n" .. (core.get(core.GUESTS) or "")):find("\n" .. name .. "\n", 1, true) then return end
        deliver(id, rest, self:get())
    end)
end

-- For the API itself: like `on_receive`, for "<the mod's ID>/<what it is about>", so that it doesn't
-- take the place of the mod's own function.
function channel.listen(topic, run)
    if not receivers then listen() end
    receivers[topic] = run
end

---Receives what the same mod sends in the games of other players. The texts come from
---other computers: check them, and never run them.
---@param id string the id of your mod
---@param run fun(text: string, player: any) called on the game thread. For the host,
---`player` is the PlayerController of the sender. For guests it is nil: only the host can
---send them something.
function channel.on_receive(id, run)
    core.find_mod(id)
    channel.listen(id, run)
end

-- `topic` is a mod's ID, or as in `listen`.
function channel.tell(topic, text, player)
    if #text > LONGEST then error("the text is longer than " .. LONGEST .. " bytes", 3) end
    local world = UEHelpers.GetWorld()
    if not core.valid(world) or not core.valid(world.NetDriver) then return false end
    if core.valid(world.NetDriver.ServerConnection) then
        UEHelpers.GetPlayerController():ServerExecRPC(("bdsm-mod %s %s"):format(topic, text))
        return true
    end
    local sent = false
    for _, one in ipairs(players.players()) do
        if one.controller and not one.own and (player == nil or one.controller:GetFullName() == player:GetFullName()) then
            one.controller:ClientMessage(topic .. "\n" .. text, FName(KIND), 0.0)
            sent = true
        end
    end
    return sent
end

---Sends a text to the same mod in the games of other players: from the host to the guests,
---and from a guest to the host.
---@param id string the id of your mod
---@param text string up to 4096 bytes
---@param player? any the PlayerController of the only guest who should get it. Only for the host.
---@return boolean sent false if there is nobody to send it to
function channel.send(id, text, player)
    core.find_mod(id)
    return channel.tell(id, text, player)
end

return channel

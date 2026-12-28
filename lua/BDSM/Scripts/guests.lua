-- What the host's BDSM and those of its guests tell each other, through the game's
-- own connection: who somebody is, the password, the host's settings, and texts.
--
--   host:   BDSM.hello    "1 <number used once> <password needed: 0 or 1>"
--           BDSM.options  the ID of a mod, then "key=value", each on a line
--           BDSM.message  a text to show
--           BDSM.bye      why the player is removed, see REASONS
--   guest:  "bdsm 1 <the number> <player ID> <proof, or ->"
--
-- The proof shows that a guest knows the password without sending it. Everything
-- comes from another computer, so it is checked, and never carried out.

local launcher = require("launcher")
local menu_side = require("menu_side")
local mods = require("mods")
local players = require("players")
local sha256 = require("sha256")

local guests = {}

local CONTROLLER = "/Script/Engine.PlayerController"
local HELLO, OPTIONS, MESSAGE, BYE = "BDSM.hello", "BDSM.options", "BDSM.message", "BDSM.bye"
local ASK_EVERY, PATIENCE = 3, 30 -- seconds until a guest has to answer
local GOODBYE = 2 -- seconds for the reason to arrive before the connection ends
local IGNORED = 5 -- seconds until a guest who doesn't leave loses their character
local LONGEST, MOST = 300, 16384 -- bytes in a text to show, and in settings

local REASONS = {
    password = "Disconnected: the password is missing or incorrect.",
    kicked = "Disconnected: removed by the host.",
    blocked = "Disconnected: blocked by the host.",
}

local session
local password          -- of the game that this player hosts
local game, list = nil, {} -- guests in the hosted game
local own_password      -- for the game that this player joined
local host_values = {}  -- what the host sent, by mod
-- Set by the menu: what to show, and what to do when the host removes this player.
guests.show, guests.removed = function() end, function() end

local function log(text) print("[BDSM] guests: " .. text .. "\n") end

local function proof(number, id, word) return sha256(number .. ":" .. id .. ":" .. word) end

-- For the host ----------------------------------------------------------------

local function send(guest, kind, text)
    if not guest.controller:IsValid() then return end
    guest.controller:ClientMessage(text, FName(kind), 0.0)
end

local function remove(guest, reason)
    if guest.leaving then return end
    guest.leaving, guest.reason = GOODBYE, reason
    log("removing a player: " .. reason)
    send(guest, BYE, reason)
end

local function is_blocked(id)
    for _, one in ipairs(session.blocked) do
        if one.id == id then return true end
    end
    return false
end

-- What the guests of this player need to know about the settings, by mod.
local function settings()
    local texts = {}
    for _, mod in ipairs(session.mods) do
        if mod.running and menu_side.follows_host(mod.id) then
            local lines = { mod.id }
            for _, option in ipairs(mod.options) do
                if option.type ~= "key" and not option.personal then
                    lines[#lines + 1] = option.key .. "=" .. tostring(option.value)
                end
            end
            texts[mod.id] = table.concat(lines, "\n")
        end
    end
    return texts
end

local function look_after(guest, texts)
    if guest.leaving then
        guest.leaving = guest.leaving - 1
        if guest.leaving > 0 then return end
        -- The engine at the other end does this, also without BDSM. Tested in the game:
        -- destroying the controller, as the engine's own kick does, has no effect.
        guest.controller:ClientReturnToMainMenuWithTextReason(FText(REASONS[guest.reason]))
        -- Somebody with a changed game could ignore it, but can't play then.
        local pawn = guest.controller.Pawn
        if guest.leaving < -IGNORED and pawn:IsValid() then pawn:K2_DestroyActor() end
        return
    end
    if not guest.ready then
        if guest.age % ASK_EVERY == 0 then
            send(guest, HELLO, ("1 %s %d"):format(guest.number, password and 1 or 0))
        end
        guest.age = guest.age + 1
        if password and guest.age > PATIENCE then remove(guest, "password") end
        return
    end
    for id, text in pairs(texts) do
        if guest.sent[id] ~= text then
            send(guest, OPTIONS, text)
            guest.sent[id] = text
        end
    end
end

-- Call every second while hosting. `current` identifies the running game; `people` are
-- the other players, each with a `controller` and a `name`.
function guests.look(current, people)
    if current ~= game then game, list = current, {} end
    local known = {}
    for _, guest in ipairs(list) do known[guest.key] = guest end
    list = {}
    local texts = #people > 0 and settings()
    for _, person in ipairs(people) do
        local key = person.controller:GetFullName() .. person.controller:GetAddress()
        local guest = known[key] or {
            key = key, age = 0, sent = {}, number = ("%08x%08x"):format(math.random(0, 0xFFFFFFFF), math.random(0, 0xFFFFFFFF)),
        }
        guest.controller, guest.name = person.controller, players.shown_name(person.name) or guest.name
        list[#list + 1] = guest
        look_after(guest, texts)
    end
end

local function answered(controller, text)
    local number, id, given = text:match("^bdsm 1 (%x+) (%x+) ([%x-]+)$")
    if not id or #id ~= 32 or #given > 64 then return end
    for _, guest in ipairs(list) do
        -- After a change of the map, an answer to the last question can still arrive.
        if guest.number == number and guest.controller:GetFullName() == controller:GetFullName()
            and not guest.ready and not guest.leaving then
            guest.id = id
            if is_blocked(id) then return remove(guest, "blocked") end
            if password and given ~= proof(guest.number, id, password) then return remove(guest, "password") end
            guest.ready = true
            log("a player is in" .. (password and ", with the password" or ""))
        end
    end
end

-- Call when a game is opened to others. `word` is its password, or nil.
function guests.host(word) password, game, list = word, nil, {} end

function guests.has_password() return password ~= nil end
function guests.is_password(word) return word == password end

-- The guests in the hosted game, each with a `name`, and an `id` if it is known.
function guests.list() return list end

function guests.kick(guest) remove(guest, "kicked") end

-- Removes a guest, and keeps them out from now on.
function guests.block(guest, done)
    if not guest.id then return done("This player is not identified yet. Try again in a few seconds, or press KICK.") end
    local name = guest.name or "A player"
    launcher.send({ action = "block-player", player = guest.id, name = name }, function(ok, message)
        if not ok then return done(message) end
        session.blocked[#session.blocked + 1] = { id = guest.id, name = name }
        remove(guest, "blocked")
        done(name .. " is blocked. Blocked players are listed on the PLAY page.")
    end)
end

function guests.unblock(one, done)
    launcher.send({ action = "unblock-player", player = one.id }, function(ok, message)
        if not ok then return done(message) end
        for index, blocked in ipairs(session.blocked) do
            if blocked == one then table.remove(session.blocked, index) break end
        end
        done(one.name .. " is unblocked.")
    end)
end

-- Passes on what mods want to tell other players.
function guests.pass_messages()
    menu_side.each_player_message(function(player, text)
        for _, guest in ipairs(list) do
            if guest.controller:IsValid() and guest.controller:GetFullName() == player then send(guest, MESSAGE, text) end
        end
    end)
end

-- For guests ------------------------------------------------------------------

local function use_host_values()
    for _, mod in ipairs(session.mods) do
        if mod.running then menu_side.tell_host_values(mod.id, host_values[mod.id] or "") end
    end
end

-- Call before joining. `word` is the password that the player typed, or nil.
function guests.join(word) own_password = word end

-- Call when this player left a game: their own, or somebody else's.
function guests.left()
    host_values = {}
    guests.host(nil)
    use_host_values()
end

local FROM_HOST = {
    [HELLO] = function(controller, text)
        local number, needed = text:match("^1 (%x+) ([01])$")
        if not number or #number > 64 then return end
        local answer = needed == "1" and own_password and proof(number, session.player_id, own_password) or "-"
        controller:ServerExecRPC(("bdsm 1 %s %s %s"):format(number, session.player_id, answer))
    end,
    [OPTIONS] = function(_, text)
        local id, values = text:match("^([%w_-]+)\n(.*)$")
        if not id or #text > MOST or not mods.find(session, id) then return end
        -- Never empty, because that means that there is no host.
        host_values[id] = values .. "\n"
        use_host_values()
    end,
    [MESSAGE] = function(_, text)
        text = text:sub(1, LONGEST):gsub("%c", " ")
        guests.show(text)
    end,
    [BYE] = function(_, text)
        if REASONS[text] then guests.removed(REASONS[text]) end
    end,
}

-- Runs outside of the engine's own call, once the controller and the texts are copied.
local function soon(controller, run)
    ExecuteInGameThreadWithDelay(1, function()
        if not controller:IsValid() then return end
        local ok, problem = pcall(run)
        if not ok then log(tostring(problem)) end
    end)
end

function guests.start(current_session)
    session = current_session
    session.blocked = session.blocked or {}
    RegisterHook(CONTROLLER .. ":ClientMessage", function(self, text, kind)
        local run = FROM_HOST[kind:get():ToString()]
        if not run then return end
        local controller, copy = self:get(), text:get():ToString()
        soon(controller, function() run(controller, copy) end)
    end)
    RegisterHook(CONTROLLER .. ":ServerExecRPC", function(self, text)
        local controller, copy = self:get(), text:get():ToString()
        if copy:sub(1, 5) == "bdsm " then soon(controller, function() answered(controller, copy) end) end
    end)
end

return guests

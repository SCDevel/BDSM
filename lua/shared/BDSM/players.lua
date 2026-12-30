-- Who is in the game. See docs/api/players.md. Who joins and leaves is found out by
-- comparing the game's list of players again and again.

local core = require("BDSM.core")
local UEHelpers = require("UEHelpers")

local players = {}

local CONTROLLER = "/Script/Engine.PlayerController"

-- How often a new player is looked at before their name counts as unknown.
local PATIENCE = 5
-- How many looks it can take until the game has listed those who were there first.
local SETTLING = 5

-- A name worth showing, or nil. Without a login, Unreal makes names that end in
-- 32 random digits.
function players.shown_name(text)
    text = text:gsub("%c", ""):match("^%s*(.-)%s*$")
    if text == "" or text:find("%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$") then return nil end
    return text
end

local game, known, looks

-- `current` identifies the running game; `list` holds its players, each with an
-- `id` and a `name`. Returns what happened: the `event`, "joined" or "left", the `name`
-- if it is known, a `text` to show, and the same as `logged` without the name. Those who are there from the
-- start are not announced. Call once per second.
function players.changes(current, list)
    if game ~= current then
        game, known, looks = current, {}, 0
    end
    looks = looks + 1
    local messages, here = {}, {}
    local function add(one, event, player)
        local what = event == "joined" and " joined the game." or " left the game."
        messages[#messages + 1] = { event = event, name = one.name, text = (one.name or "A player") .. what,
            logged = "A player" .. what, player = player }
    end
    for _, player in ipairs(list) do here[player.id] = true end
    -- When the map changes, the game replaces the entries of players who stay.
    local replaced = {}
    for id, one in pairs(known) do
        if not here[id] then
            replaced[#replaced + 1] = one
            known[id] = nil
        end
    end
    local function same_player(name)
        for index, one in ipairs(replaced) do
            if name and one.name == name then return table.remove(replaced, index) end
        end
    end
    for _, player in ipairs(list) do
        local one = known[player.id] or same_player(player.name)
            or { looks = 0, told = looks <= SETTLING }
        known[player.id] = one
        one.name = player.name or one.name
        if not one.told then
            one.looks = one.looks + 1
            if one.name or one.looks >= PATIENCE then
                one.told = true
                add(one, "joined", player)
            end
        end
    end
    for _, one in ipairs(replaced) do
        if one.told then add(one, "left") end
    end
    return messages
end

-- Call outside of such games.
function players.forget() game, known, looks = nil, nil, nil end

---The people in the game, without bots.
---@return { name: string?, controller: any, own: boolean }[] players `name` is nil if the
---game doesn't know it. `controller` is the PlayerController; only the host has those of
---others.
function players.players()
    local world, list = UEHelpers.GetWorld(), {}
    local state = core.valid(world) and world.GameState
    if not core.valid(state) then return list end
    local driver = world.NetDriver
    local guest = core.valid(driver) and core.valid(driver.ServerConnection)
    for index = 1, #state.PlayerArray do
        local player = state.PlayerArray[index]
        if core.valid(player) then
            local owner = player:GetOwner()
            local controller = core.valid(owner) and owner:IsA(CONTROLLER) and owner or nil
            -- Only the host knows who controls whom; for others the game marks its bots.
            local human = controller ~= nil
            if guest and not human then human = not player.bIsABot end
            if human then
                list[#list + 1] = { id = player:GetFullName(), name = players.shown_name(player:GetPlayerName():ToString()),
                    controller = controller, own = controller ~= nil and controller:IsLocalController() }
            end
        end
    end
    return list
end

local listeners = {}

---Tells when somebody else joins or leaves the game, while this player hosts or is a guest.
---@param run fun(event: string, name: string?, change: table) `event` is "joined" or
---"left"; `change.player` is as in BDSM.players(), for those who joined; called on the game thread
function players.on_players(run)
    listeners[#listeners + 1] = run
    if #listeners > 1 then return end
    LoopInGameThreadWithDelay(1000, core.repeated("watching the players", function()
        local world = UEHelpers.GetWorld()
        if not core.valid(world) or not core.valid(world.NetDriver) then return players.forget() end
        if not core.valid(world.GameState) then return end
        for _, change in ipairs(players.changes(world.GameState:GetAddress(), players.players())) do
            for _, listener in ipairs(listeners) do
                core.try("telling about players", listener, change.event, change.name, change)
            end
        end
    end))
end

return players

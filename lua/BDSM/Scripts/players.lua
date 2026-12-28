-- Tells who joins and leaves a game with several players, by comparing the
-- game's list of players again and again.

local players = {}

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
-- `id` and a `name`. Returns the messages to show, as `text`, and as `logged`
-- without the name. Those who are there from the
-- start are not announced. Call once per second.
function players.changes(current, list)
    if game ~= current then
        game, known, looks = current, {}, 0
    end
    looks = looks + 1
    local messages, here = {}, {}
    local function add(one, what)
        messages[#messages + 1] = { text = (one.name or "A player") .. what, logged = "A player" .. what }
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
        local one = known[player.id] or same_player(players.shown_name(player.name))
            or { looks = 0, told = looks <= SETTLING }
        known[player.id] = one
        one.name = players.shown_name(player.name) or one.name
        if not one.told then
            one.looks = one.looks + 1
            if one.name or one.looks >= PATIENCE then
                one.told = true
                add(one, " joined the game.")
            end
        end
    end
    for _, one in ipairs(replaced) do
        if one.told then add(one, " left the game.") end
    end
    return messages
end

-- Call outside of such games.
function players.forget() game, known, looks = nil, nil, nil end

return players

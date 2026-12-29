-- Steam friends: who hosts a game, inviting them, and accepting their invites.
--
-- UE4SS can't return a Steam ID: Lua sees no fields in it, so it arrives empty.
-- Inside a hook the original is still there. So IDs are only used within
-- `with_id`, and are kept as text everywhere else.

local matching = require("BDSM.matching")
local presence = require("presence")

local steam = {}

local PLUGIN = "/Script/SteamCorePro."
-- Under these names friends find the description of a hosted game, and its mods.
local KEY, MODS_KEY = "bdsm", "bdsm_mods"
-- Steam starts the normal game with this text if the friend isn't playing. The
-- game ignores it, because of the dash.
local INVITE = "-bdsm"
local FRIENDS = 3 -- ESteamFriendFlags::Immediate
local OFFLINE = 0 -- ESteamPersonaState::Offline
-- An accepted invite is an event that starts with the friend's ID. This function
-- takes just an ID. It ends Steam's login check of a player, and somebody who sends
-- an invite from another game isn't being checked.
local INVITED = "EndAuthSession"
-- The same for a friend's computer that wants to talk: this only asks Steam to
-- refresh what a friend shows. BDSM uses it for that too, see `refresh`.
local CONTACTED = "RequestFriendRichPresence"
local CHANNEL, FILES = 27, 28 -- for messages between two copies of BDSM
local RELIABLE = 2 -- ESteamP2PSend::Reliable
local LONGEST = 16384 -- bytes in a message

local use        -- what to do with the next ID
local on_invite, on_contact
local bound = {} -- addresses of the objects that report invites

local function catch(_, id)
    if use then use(id:get()) end
end

local function default(class) return StaticFindObject(PLUGIN .. "Default__" .. class) end

local function helpers() return default("SteamUtilities") end

local function to_text(id)
    local text = helpers():BreakSteamID(id):ToString()
    if not text:find("^%d+$") then error("Steam returned an ID in an unknown form") end
    return text
end

-- The plugin only makes these objects when they are asked for.
local function api()
    local friends = default("SteamProFriends"):GetSteamFriends()
    if not friends:IsValid() then error("Steam's friends are not available") end
    return friends
end

local function network()
    local found = default("SteamProNetworking"):GetSteamNetworking()
    if not found:IsValid() then error("Steam's messages are not available") end
    return found
end

local refreshing = false
local function refresh(friends, friend)
    refreshing = true
    local ok, problem = pcall(function() friends:RequestFriendRichPresence(friend) end)
    refreshing = false
    if not ok then error(problem, 0) end
end

-- `call` makes the plugin return an ID; `run` gets it, and its result is returned.
local function with_id(call, run)
    local ok, result
    use = function(id)
        use = nil
        ok, result = pcall(run, id)
    end
    local called, problem = pcall(call)
    use = nil
    if not called then error(problem, 0) end
    if ok == nil then error("Steam returned no ID") end
    if not ok then error(result, 0) end
    return result
end

local function with_friend(id, run)
    return with_id(function() helpers():MakeSteamID(id) end, run)
end

function steam.available()
    return helpers():IsSteamAvailable() and default("SteamProUser"):BLoggedOn()
end

-- Returns friends who are online, those with a game first. `mods` are those that
-- their game needs, if known.
function steam.friends()
    local friends, list = api(), {}
    for index = 0, friends:GetFriendCount({ FRIENDS }) - 1 do
        local friend = with_id(function() friends:GetFriendByIndex(index, { FRIENDS }) end, function(id)
            if friends:GetFriendPersonaState(id) == OFFLINE then return false end
            refresh(friends, id)
            return {
                id = to_text(id),
                name = friends:GetFriendPersonaName(id):ToString(),
                game = presence.decode(friends:GetFriendRichPresence(id, KEY):ToString()),
                mods = matching.decode(friends:GetFriendRichPresence(id, MODS_KEY):ToString()),
            }
        end)
        if friend then list[#list + 1] = friend end
    end
    table.sort(list, function(a, b)
        if (a.game ~= nil) ~= (b.game ~= nil) then return a.game ~= nil end
        return a.name:lower() < b.name:lower()
    end)
    return list
end

-- Returns the game a friend hosts and the mods it needs, or nil for what isn't
-- known. Steam may only know after a while.
function steam.game_of(id)
    local friends = api()
    return with_friend(id, function(friend)
        refresh(friends, friend)
        return {
            name = friends:GetFriendPersonaName(friend):ToString(),
            game = presence.decode(friends:GetFriendRichPresence(friend, KEY):ToString()),
            mods = matching.decode(friends:GetFriendRichPresence(friend, MODS_KEY):ToString()),
        }
    end)
end

function steam.invite(id)
    local friends = api()
    return with_friend(id, function(friend) return friends:InviteUserToGame(friend, INVITE) end)
end

-- Shows friends the hosted game, or nothing if `text` is empty.
function steam.publish(text, mods)
    local friends = api()
    friends:SetRichPresence(MODS_KEY, mods)
    return friends:SetRichPresence(KEY, text)
end

-- Starts reporting accepted invites. Call again after a map change: Steam's
-- objects may not exist yet, or may be new ones.
function steam.listen()
    local friends, user = api(), default("SteamProUser"):GetSteamUser()
    if not user:IsValid() then error("Steam's user is not available") end
    if not bound[friends:GetAddress()] then
        friends.GameRichPresenceJoinRequested:Add(user, FName(INVITED))
        bound[friends:GetAddress()] = true
        print("[BDSM] steam: waiting for invites\n")
    end
    local messages = network()
    if bound[messages:GetAddress()] then return end
    messages.OnP2PSessionRequestDelegate:Add(friends, FName(CONTACTED))
    bound[messages:GetAddress()] = true
end

function steam.is_friend(id)
    local friends = api()
    return with_friend(id, function(friend) return friends:HasFriend(friend, { FRIENDS }) end)
end

function steam.name(id)
    local friends = api()
    return with_friend(id, function(friend) return friends:GetFriendPersonaName(friend):ToString() end)
end

-- Lists of bytes that the plugin gives back only exist during the call, so the
-- hooks below use them in that moment. They also empty the lists: UE4SS doesn't
-- free them, and would turn each byte into a Lua object.
local use_bytes -- what to do with the next list, for one call
local function with_bytes(call, run)
    local ok, result
    use_bytes = function(...)
        use_bytes = nil
        ok, result = pcall(run, ...)
    end
    local called, problem = pcall(call)
    use_bytes = nil
    if not called then error(problem, 0) end
    if ok == false then error(result, 0) end
    return result
end

local function hook_bytes(name, place)
    RegisterHook(PLUGIN .. name, function() end, function(_, result, ...)
        if not use_bytes then return end
        local bytes = place == 0 and result:get() or select(place, ...):get()
        use_bytes(bytes, select(2, ...))
        bytes:Empty()
    end)
end

local own_list = false -- the next list that is passed on is BDSM's
local function pass_on(run)
    own_list = true
    local ok, result = pcall(run)
    own_list = false
    if not ok then error(result, 0) end
    return result
end

local function hook_passed(name, place)
    RegisterHook(PLUGIN .. name, function() end, function(_, _, ...)
        if own_list then select(place, ...):get():Empty() end
    end)
end

-- Messages between two copies of BDSM. A message can hold any bytes. The first
-- one to somebody also accepts theirs; others have to be accepted.
function steam.send(id, text)
    local messages = network()
    return with_friend(id, function(friend)
        return pass_on(function()
            return messages:SendP2PPacket(friend, { text:byte(1, -1) }, RELIABLE, CHANNEL)
        end)
    end)
end

function steam.accept(id)
    local messages = network()
    return with_friend(id, function(friend) return messages:AcceptP2PSessionWithUser(friend) end)
end

function steam.hang_up(id)
    local messages = network()
    return with_friend(id, function(friend)
        messages:CloseP2PChannelWithUser(friend, FILES)
        return messages:CloseP2PChannelWithUser(friend, CHANNEL)
    end)
end

local function read_text(bytes)
    local count, text = #bytes, {}
    for start = 1, math.min(count, LONGEST), 128 do
        local part = {}
        for index = start, math.min(count, start + 127) do part[#part + 1] = bytes[index] end
        text[#text + 1] = string.char(table.unpack(part))
    end
    return table.concat(text)
end

-- Calls `run(bytes, sender)` with the next message on a channel, if there is one.
local function next_message(channel, run)
    local messages, size = network(), {}
    if not messages:IsP2PPacketAvailable(size, channel) then return nil end
    return with_bytes(function() messages:ReadP2PPacket({}, {}, size.MessageSize, channel) end,
        function(bytes, id) return run(bytes, to_text(id:get())) end)
end

-- Returns the sender's ID and the next message, or nil.
function steam.receive()
    local found = next_message(CHANNEL, function(bytes, sender) return { sender, read_text(bytes) } end)
    if found then return found[1], found[2] end
end

-- Sends a whole file as one message. Returns false if Steam doesn't take it now.
-- Paths have to be complete: the game would look for others in its own folder.
function steam.send_file(id, path, size)
    local messages = network()
    return with_friend(id, function(friend)
        return with_bytes(function() helpers():ReadFileToBytes(path) end, function(bytes)
            if #bytes ~= size then error("a part of the package can't be read") end
            return pass_on(function() return messages:SendP2PPacket(friend, bytes, RELIABLE, FILES) end)
        end)
    end)
end

-- Saves the next part from this friend. Returns nil if there is none yet, and
-- whether it was saved.
function steam.receive_file(id, path, size)
    return next_message(FILES, function(bytes, sender)
        if sender ~= id then return nil end
        if #bytes ~= size then return false end
        return pass_on(function() return helpers():WriteBytesToFile(true, path, bytes) end)
    end)
end

-- Throws away parts that are left of an earlier download.
function steam.drop_files()
    while next_message(FILES, function() return true end) do end
end

function steam.start(invited, contacted)
    on_invite, on_contact = invited, contacted
    -- The numbers are the list's place among the parameters; 0 is the result.
    hook_bytes("SteamProNetworking:ReadP2PPacket", 1)
    hook_bytes("SteamUtilities:ReadFileToBytes", 0)
    hook_passed("SteamProNetworking:SendP2PPacket", 2)
    hook_passed("SteamUtilities:WriteBytesToFile", 3)
    RegisterHook(PLUGIN .. "SteamProFriends:" .. CONTACTED, function(_, id)
        if refreshing then return end
        local ok, friend = pcall(to_text, id:get())
        if ok then on_contact(friend) end
    end)
    RegisterHook(PLUGIN .. "SteamUtilities:MakeSteamID", function() end, catch)
    RegisterHook(PLUGIN .. "SteamProFriends:GetFriendByIndex", function() end, catch)
    RegisterHook(PLUGIN .. "SteamProUser:" .. INVITED, function(_, id)
        local ok, friend = pcall(to_text, id:get())
        if ok then return on_invite(friend) end
        print("[BDSM] steam: could not read an invite: " .. tostring(friend) .. "\n")
    end)
end

return steam

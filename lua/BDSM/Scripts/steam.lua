-- Steam friends: who hosts a game, inviting them, and accepting their invites.
--
-- UE4SS can't return a Steam ID: Lua sees no fields in it, so it arrives empty.
-- Inside a hook the original is still there. So IDs are only used within
-- `with_id`, and are kept as text everywhere else.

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

local use        -- what to do with the next ID
local on_invite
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

-- Returns friends who are online, those with a game first.
function steam.friends()
    local friends, list = api(), {}
    for index = 0, friends:GetFriendCount({ FRIENDS }) - 1 do
        local friend = with_id(function() friends:GetFriendByIndex(index, { FRIENDS }) end, function(id)
            if friends:GetFriendPersonaState(id) == OFFLINE then return false end
            friends:RequestFriendRichPresence(id)
            return {
                id = to_text(id),
                name = friends:GetFriendPersonaName(id):ToString(),
                game = presence.decode(friends:GetFriendRichPresence(id, KEY):ToString()),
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
        friends:RequestFriendRichPresence(friend)
        return {
            game = presence.decode(friends:GetFriendRichPresence(friend, KEY):ToString()),
            mods = presence.decode_mods(friends:GetFriendRichPresence(friend, MODS_KEY):ToString()),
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
    if bound[friends:GetAddress()] then return end
    friends.GameRichPresenceJoinRequested:Add(user, FName(INVITED))
    bound[friends:GetAddress()] = true
    print("[BDSM] steam: waiting for invites\n")
end

function steam.start(invited)
    on_invite = invited
    RegisterHook(PLUGIN .. "SteamUtilities:MakeSteamID", function() end, catch)
    RegisterHook(PLUGIN .. "SteamProFriends:GetFriendByIndex", function() end, catch)
    RegisterHook(PLUGIN .. "SteamProUser:" .. INVITED, function(_, id)
        local ok, friend = pcall(to_text, id:get())
        if ok then return on_invite(friend) end
        print("[BDSM] steam: could not read an invite: " .. tostring(friend) .. "\n")
    end)
end

return steam

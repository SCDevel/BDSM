-- Development tool: tries out replacing Lua callbacks while the game runs.
--
--     bdsm hotreload    load payload.lua again
--     bdsm hotping      call the loaded payload; the key in the options does the same
--
-- A reload never registers or removes anything. This file stays as it is until the game is
-- restarted. It registers everything once, and its callbacks call whatever payload is
-- loaded at that moment.
--
-- Nothing of the payload is read or runs before the first `bdsm hotreload`, and it only ever
-- runs while this player is alone in the main lobby, without Online Play. That is checked
-- right before each use, because a key press can arrive after the player went elsewhere.

local BDSM = require("BDSM")
local candidate = require("candidate")
local UEHelpers = require("UEHelpers")

local ID = "hot-reload-poc"
local PATH = os.getenv("BDSM_RUN_DIR") .. "\\..\\..\\mods\\" .. ID .. "\\Scripts\\payload.lua"

local active -- the checked payload, or nil if none was ever fine
local generation = 0 -- how many payloads were loaded
local counts = { ping = 0, key = 0 }

-- Replaces the payload only if the new one passes every check. Returns the problem, or nil.
local function replace()
    local checked, problem = candidate.read(PATH)
    if not checked then return problem end
    active, generation = checked, generation + 1
end

local function loaded()
    return active and ("payload %s, generation %d"):format(active.version, generation) or "no payload"
end

local function refusal()
    -- While this player joins another game from the lobby, the role is still "alone". So
    -- the role only counts when nothing can host or join.
    local online = BDSM.mod("online_play")
    if not online or online.running ~= false then
        return "Online Play must be installed, but not running. Turn it off under MODS and restart"
    end
    -- BDSM.game() needs a world to tell the role.
    local world = UEHelpers.GetWorld()
    local now = world and world:IsValid() and BDSM.game()
    if not now or now.place ~= "lobby" or now.role ~= "alone" then
        return "only available alone in the main lobby"
    end
end

-- Returns why the payload can't be loaded or called now, or nil. If that can't be told, it
-- isn't allowed.
local function not_allowed()
    local ok, reason = pcall(refusal)
    if ok then return reason end
    return "the state of the game is unknown: " .. tostring(reason)
end

local function reload()
    local reason = not_allowed()
    if reason then return BDSM.reply("Reload refused: " .. reason .. ".") end
    local problem = replace()
    if problem then return BDSM.reply(("Reload failed, still using %s: %s"):format(loaded(), problem)) end
    BDSM.reply("Reloaded: " .. loaded() .. ".")
end

local function call(name)
    local reason = not_allowed()
    if reason then return "Payload not called: " .. reason .. "." end
    if not active then return "No payload is loaded. Use: bdsm hotreload" end
    counts[name] = counts[name] + 1
    local text, problem = candidate.call(active[name], counts[name])
    return ("[%s] %s"):format(loaded(), text or "'" .. name .. "' failed: " .. problem)
end

BDSM.command("hotreload", "bdsm hotreload            load payload.lua again (development only)", reload)
BDSM.command("hotping", "bdsm hotping              call the loaded payload (development only)",
    function() BDSM.reply(call("ping")) end)
BDSM.on_key(ID, "ping_key", function() BDSM.message(call("key")) end)
print(("[%s] Ready. No payload is loaded. Use: bdsm hotreload\n"):format(ID))

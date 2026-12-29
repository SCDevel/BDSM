-- Starting a mod, with the game or while it runs. See docs/api/start.md.
--
-- While the game runs, BDSM's menu has UE4SS load the mod; see BDSM/Scripts/live.lua. UE4SS
-- runs main.lua on a thread of its own then, although the game can call what main.lua
-- registers at once, and doesn't tell whether it worked. So the mod's work is done on the
-- game's thread, and the mod answers the menu itself.

local core = require("BDSM.core")
local game = require("BDSM.game")
local installed = require("BDSM.installed")

local starting = {}

-- Until UE4SS is through with main.lua, in milliseconds.
local SETTLE = 100
-- What mods add to for BDSM's menu while they start.
local SHARED = { core.COMMANDS, core.PAGES, core.FOLLOWERS }

-- Returns why no mod can start now, or nil. The mods of players who are connected were
-- compared already, and in a match a mod would miss what happened before.
function starting.refusal()
    local ok, now = pcall(game.now)
    if ok and now.place == "lobby" and now.role == "alone" and not game.is_travelling() then return nil end
    return "To start it without a restart, turn it off and on again in the main lobby, while no game or party is open"
end

-- Calls `run`. If it fails, nothing that it registered with UE4SS does anything, and the menu
-- shows nothing of it. UE4SS can't be told to forget it: it could take hooks of others along.
local function run_or_undo(id, run)
    local failed, real, before = false, {}, {}
    for _, name in ipairs(SHARED) do before[name] = core.get(name) or "" end
    for name, register in pairs(_G) do
        if type(register) == "function" and type(name) == "string"
            and (name:find("^Register") or name:find("^Notify") or name:find("^Execute") or name:find("^Loop")) then
            real[name] = register
        end
    end
    for name, register in pairs(real) do
        -- What UE4SS gets after a failure: true ends a loop, and a console command has to say
        -- whether it was handled.
        local nothing
        if name:find("^Loop") then nothing = true elseif name:find("ConsoleCommand") then nothing = false end
        _G[name] = function(...)
            local given = table.pack(...)
            for index = 1, given.n do
                local callback = given[index]
                if type(callback) == "function" then
                    given[index] = function(...)
                        if failed then return nothing end
                        return callback(...)
                    end
                end
            end
            return register(table.unpack(given, 1, given.n))
        end
    end
    local ok = core.try("starting " .. id, run)
    for name, register in pairs(real) do _G[name] = register end
    if ok then return true end
    failed = true
    for name, text in pairs(before) do core.set(name, text) end
    return false
end

---Starts your mod: `run` does everything that main.lua would do otherwise. With
---`live_start = true` in mod.toml, players can then turn the mod on without a restart. Call
---it once, and do nothing else in main.lua.
---@param id string the id of your mod
---@param run fun()
function starting.start(id, run)
    if installed.starts(core.session(), core.find_mod(id)) then return run() end
    ExecuteInGameThreadWithDelay(SETTLE, function()
        local name = core.start_variable(id)
        local status = core.get(name)
        -- The player turned it off meanwhile. Nothing is registered, so it can be asked again.
        if status == core.PAUSED then return core.set(name, core.CANCELLED) end
        -- The menu may have given up.
        if status ~= core.ASKED then return end
        -- The player may have gone elsewhere.
        if starting.refusal() then return core.set(name, core.REFUSED) end
        core.set(name, run_or_undo(id, run) and core.RUNNING or core.FAILED)
    end)
end

return starting

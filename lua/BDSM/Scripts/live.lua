-- Starts a mod while the game runs, after the player ticked its box. Only mods that support
-- it, see BDSM/starting.lua; all others run from the next start, as before.
--
-- UE4SS's RestartMod starts a mod that it found at the start of the game, but only queues
-- that and never tells how it went. So the mod counts as running when it says so itself.

local core = require("BDSM.core")
local installed = require("BDSM.installed")
local launcher = require("BDSM.launcher")
local starting = require("BDSM.starting")

local live = {}

local STEP, PATIENCE = 100, 100 -- milliseconds, and how many steps to wait for the mod
local CHECK_ATTEMPTS = 600 -- large mods take longer to read

local pending = {} -- by ID, until it is known how it went
-- Mods that UE4SS was told to start, by ID. Never twice, as what the first try registered
-- would still be there; except if the mod was turned off before it did anything.
local tried = {}

local function supported(session, mod)
    return mod.live_start == true and mod.status == "on" and not mod.running
        -- The files of another copy are only put in place at the next start.
        and not mod.installed and mod.assets_ready ~= false
        and (not session.safe or mod.built_in == true)
        and not installed.unmet(session, mod) and type(RestartMod) == "function"
end

-- The name of a mod that this one needs and that doesn't run yet, or nil.
local function waits_for(session, mod)
    for _, id in ipairs(mod.needs or {}) do
        local other = installed.find(session, id)
        if not other or not other.running then return other and other.name or id end
    end
end

-- Calls `done(status)` with the mod's answer, or nil if there was none.
local function wait(name, done, steps)
    ExecuteInGameThreadWithDelay(STEP, function()
        local status = core.get(name)
        if status ~= core.ASKED and status ~= core.PAUSED then return done(status) end
        if steps > 1 then return wait(name, done, steps - 1) end
        -- From now on, it doesn't start any more.
        core.set(name, "")
        done(nil)
    end)
end

-- Call when it was saved that a mod is on or off. A start that is still waiting for UE4SS
-- follows the latest choice.
function live.chosen(mod)
    if not pending[mod.id] then return end
    local name = core.start_variable(mod.id)
    local from, to = core.ASKED, core.PAUSED
    if mod.status == "on" then from, to = to, from end
    if core.get(name) == from then core.set(name, to) end
end

-- Call after a mod was turned on. `message` tells that it runs from the next start, and is
-- shown if that is all. Can call `done(message)` more than once.
function live.start(session, mod, message, done)
    if not supported(session, mod) then return done(message) end
    if pending[mod.id] then return done("Starting " .. mod.name .. "...") end
    if tried[mod.id] then return done(message .. ". It could not be started before. Restart required.") end
    local needed = waits_for(session, mod)
    if needed then return done(message .. ". " .. needed .. " is not running yet. Restart required.") end
    local reason = starting.refusal()
    if reason then return done(message .. ". " .. reason .. ".") end

    local function finish(text)
        pending[mod.id] = nil
        done(text)
    end
    pending[mod.id] = true
    done("Starting " .. mod.name .. "...")
    launcher.send({ action = "check-live-start", id = mod.id }, function(ok, problem)
        if not ok then return finish(("%s. It can't start now: %s."):format(message, (problem:gsub("%.$", "")))) end
        -- The player may have turned it off or gone elsewhere meanwhile.
        if not supported(session, mod) or waits_for(session, mod) then
            pending[mod.id] = nil
            return
        end
        reason = starting.refusal()
        if reason then return finish(message .. ". " .. reason .. ".") end

        local name = core.start_variable(mod.id)
        tried[mod.id] = true
        core.set(name, core.ASKED)
        if not core.try("starting " .. mod.id, RestartMod, mod.id) then
            core.set(name, "")
            return finish(message .. ". It could not be started now. Restart required.")
        end
        wait(name, function(status)
            if status == core.CANCELLED then
                pending[mod.id], tried[mod.id] = nil, nil
                -- Turned on again after the mod answered.
                if mod.status == "on" then live.start(session, mod, message, done) end
                return
            end
            if status ~= core.RUNNING then
                print(("[BDSM] %s did not start: %s\n"):format(mod.id, status or "no answer"))
                -- The player was told already that it is off.
                if mod.status ~= "on" then
                    pending[mod.id] = nil
                    return
                end
                return finish(mod.name .. " could not be started now. Restart required.")
            end
            mod.running = true
            -- Other mods compare it with those of other players from now on.
            installed.tell(session)
            print(("[BDSM] %s runs now\n"):format(mod.id))
            finish(mod.name .. (mod.status == "on" and " is on and running." or " is running, but off from the next start."))
        end, PATIENCE)
    end, CHECK_ATTEMPTS)
end

return live

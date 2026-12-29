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
-- What the MODS page shows until the game closes, by ID.
local failures = {}  -- why a start didn't work after UE4SS was asked
local refusals = {}  -- why the mod could not start, although nothing is wrong with it
local confirmed = {} -- mods that said that they run

local LOG = "data/ue4ss/UE4SS.log"

-- Why this session can't start the mod, whatever else the player does, or nil.
local function obstacle(session, mod)
    -- The files of another copy are only put in place at the next start.
    if mod.installed then return "Version " .. mod.installed.version .. " is loaded at the next start" end
    if session.safe and mod.built_in ~= true then return "Mods are disabled for this session" end
    if mod.live_start ~= true then return "It can't be started while the game runs" end
    if type(RestartMod) ~= "function" then return "UE4SS can't start mods while the game runs" end
end

-- Whether files or mods that it needs are missing or off. The MODS page shows which.
local function incomplete(session, mod)
    return mod.assets_ready == false or installed.unmet(session, mod) ~= nil
end

local function supported(session, mod)
    return mod.status == "on" and not mod.running and not incomplete(session, mod) and not obstacle(session, mod)
end

-- The name of a mod that this one needs and that doesn't run yet, or nil.
local function waits_for(session, mod)
    for _, id in ipairs(mod.needs or {}) do
        local other = installed.find(session, id)
        if not other or not other.running then return other and other.name or id end
    end
end

-- Whether the mod is on, but starting it during this session failed.
function live.failed(mod)
    return mod.status == "on" and not mod.running and not pending[mod.id] and failures[mod.id] ~= nil
end

-- Why a mod that is on and has all it needs doesn't run, and what to do about it.
local function reason_to_wait(session, mod)
    local reason = obstacle(session, mod) or failures[mod.id] or refusals[mod.id]
    local needed = not reason and waits_for(session, mod)
    if needed then reason = needed .. " is not running yet" end
    if reason then return reason .. ". Restart required." end
    return (starting.refusal() or "Turn it off and on again to start it now, or restart Bodycam") .. "."
end

-- What the MODS page shows below a mod if its box alone doesn't tell whether it runs, or nil.
function live.status(session, mod)
    local on = mod.status == "on"
    if mod.running then
        if not on then return "Running until Bodycam closes. Off from the next start." end
        if mod.installed then return "Running now. " .. obstacle(session, mod) .. ". Restart required." end
        return confirmed[mod.id] and "Running now. Started without a restart." or nil
    end
    if not on then
        return mod.installed and obstacle(session, mod) .. " if the mod is turned on." or nil
    end
    if pending[mod.id] then return "Starting. Not confirmed as running yet." end
    -- The page shows what is missing. A restart alone doesn't help.
    if incomplete(session, mod) then return nil end
    return "Turned on, but not running. " .. reason_to_wait(session, mod)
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
        refusals[mod.id] = nil
        if not ok then
            problem = problem:gsub("%.$", "")
            refusals[mod.id] = problem:gsub("^%l", string.upper)
            return finish(("%s. It can't start now: %s."):format(message, problem))
        end
        -- The player may have turned it off or gone elsewhere meanwhile.
        if not supported(session, mod) or waits_for(session, mod) then
            -- Drawn again, so that the page doesn't go on saying that it starts.
            if mod.status == "on" then return finish(message) end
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
            failures[mod.id] = "UE4SS could not start it. Details are in " .. LOG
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
                if status == core.REFUSED then
                    refusals[mod.id] = "The main lobby was left, or a game or party was opened, before it could start"
                elseif status == core.FAILED then
                    failures[mod.id] = "It failed to start. Details are in " .. LOG
                else
                    failures[mod.id] = ("It did not confirm its start within %d seconds. Check %s")
                        :format(STEP * PATIENCE // 1000, LOG)
                end
                -- The player was told already that it is off.
                if mod.status ~= "on" then
                    pending[mod.id] = nil
                    return
                end
                return finish(mod.name .. " could not be started now. Restart required.")
            end
            mod.running, confirmed[mod.id] = true, true
            -- Other mods compare it with those of other players from now on.
            installed.tell(session)
            print(("[BDSM] %s runs now\n"):format(mod.id))
            finish(mod.name .. (mod.status == "on" and " is on and running." or " is running, but off from the next start."))
        end, PATIENCE)
    end, CHECK_ATTEMPTS)
end

return live

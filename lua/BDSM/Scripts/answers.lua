-- Carries out what BDSM's own mods ask the menu to do; see BDSM/actions.lua.

local core = require("BDSM.core")
local installed = require("BDSM.installed")
local mods = require("mods")
local trust = require("trust")

local answers = {}

local ACTIONS = {
    -- Turns the mod `id` on or off.
    ["enable-mod"] = function(session, _, details, done)
        local mod = mods.find(session, details.id)
        if not mod then return done(false, details.id .. " is not installed.") end
        mods.enable(session, mod, details.enabled, done)
    end,
    -- Brings back the mod `id` as it comes with BDSM.
    ["restore-original"] = function(session, _, details, done)
        local mod = mods.find(session, details.id)
        if not mod or not mod.original then return done(false, details.id .. " does not come with BDSM.") end
        mods.restore_original(session, mod, function(ok, message)
            if not ok then return done(false, message) end
            mods.settle(session, mod.id, message, done)
        end)
    end,
    -- Shows what would change, and asks the player. See trust.ask.
    ["confirm-changes"] = function(session, state, details, done) trust.ask(session, state, details, done) end,
    -- Installs the download with this `hash`, which the player agreed to.
    ["install-mod"] = function(session, _, details, done) trust.install(session, details.hash, done) end,
}

-- Call regularly.
function answers.step(session, state)
    for number in core.take(core.ASKS):gmatch("[^\n]+") do
        local asked = core.unpack(core.take(core.ask_variable(number)))
        local function done(ok, message)
            -- What the mod looks up next is up to date.
            installed.tell(session)
            core.set(core.answer_variable(number), core.pack({ ok = ok == true, message = message or "" }))
            -- A question or a download may have been in place of the mod's page.
            if state.redraw then state.redraw("") end
        end
        local run = asked and ACTIONS[asked.action]
        if run then
            state.download_page = asked.details.page
            local ok, problem = pcall(run, session, state, asked.details, done)
            if not ok then
                print("[BDSM] " .. asked.action .. ": " .. tostring(problem) .. "\n")
                done(false, "Action failed. See data/ue4ss/UE4SS.log.")
            end
        else
            done(false, "This is not supported by this version of BDSM.")
        end
    end
end

return answers

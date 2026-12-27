-- Keeps the game from crashing while it closes.
--
-- When the game exits, it stops all sounds. The lobby's music player notices
-- that its song has ended and loads the next one, but loading is already shut
-- down by then, which the game treats as a fatal error. So the music player only
-- hears about it one frame later: while the game exits, no frame follows.

local UEHelpers = require("UEHelpers")

local music = {}

-- An engine function of every actor that takes nothing and does nothing.
local STAND_IN = "OnRep_Instigator"
local waiting = {} -- by address: the actor, and its function that starts the next song

RegisterHook("/Script/Engine.Actor:" .. STAND_IN, function(self)
    local entry = waiting[self:get():GetAddress()]
    if not entry then return end
    ExecuteInGameThreadWithDelay(1, function()
        if entry.actor:IsValid() then entry.actor[entry.name](entry.actor) end
    end)
end)

local function defer(component)
    for _, binding in ipairs(component.OnAudioFinished:GetBindings() or {}) do
        local actor, name = binding.Object, binding.FunctionName:ToString()
        if name ~= STAND_IN and actor:IsValid() and actor:IsA("/Script/Engine.Actor") then
            local address = actor:GetAddress()
            local known = waiting[address]
            -- An actor with two different functions keeps its second one.
            if not known or known.name == name or not known.actor:IsValid() then
                waiting[address] = { actor = actor, name = name }
                component.OnAudioFinished:Remove(actor, FName(name))
                component.OnAudioFinished:Add(actor, FName(STAND_IN))
                if not known then
                    print("[BDSM] music: " .. actor:GetClass():GetFName():ToString() .. " is safe to close\n")
                end
            end
        end
    end
end

-- Call regularly: every song can have its own sound.
function music.update()
    local world = UEHelpers.GetWorld()
    if not world:IsValid() or not world:GetFullName():find("/Game/Map/Lobby", 1, true) then return end
    for _, component in ipairs(FindAllOf("AudioComponent") or {}) do
        if component:IsValid() then defer(component) end
    end
end

return music

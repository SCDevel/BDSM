-- Small helpers that all parts of this mod use.
local tools = {}

function tools.say(text, ...) print(("[zombies] " .. text .. "\n"):format(...)) end

-- Runs `run`; a failure is written to the log once, not at every attempt.
local reported = {}
function tools.try(what, run, ...)
    local ok, problem = pcall(run, ...)
    if not ok and not reported[what] then
        reported[what] = true
        tools.say("%s: %s", what, tostring(problem))
    end
    return ok
end

function tools.valid(object) return object and object:IsValid() or false end

function tools.in_level(object) return object:GetFullName():find("PersistentLevel", 1, true) ~= nil end

-- Tells the game that a value it sends to the other players has changed; without
-- this it may not notice. `place`: the value's place among those the game sends.
function tools.changed(object, place, name)
    StaticFindObject("/Script/Engine.Default__NetPushModelHelpers"):MarkPropertyDirtyFromRepIndex(object, place, FName(name))
end

return tools

-- Parts of the API for mods, with stand-ins for UE4SS and the game. Run from the repository:
-- lua tests/lua/api.lua
package.path = "lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end
local function has(text, part)
    if not tostring(text):find(part, 1, true) then error(tostring(text) .. "\nwanted: " .. part, 2) end
end
local function fails(part, run, ...)
    local ok, problem = pcall(run, ...)
    if ok then error("wanted a failure: " .. part, 2) end
    has(problem, part)
end

local printed = {}
local real_print = print
function print(text) printed[#printed + 1] = text end

-- UE4SS ------------------------------------------------------------------------

local shared, loops, later, hooks = {}, {}, {}, {}
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
function LoopInGameThreadWithDelay(_, run) loops[#loops + 1] = run end
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
function RegisterHook(name, run) hooks[name] = run end
function FName(text) return text end
function FText(text) return text end
local function tick(times)
    for _ = 1, times or 1 do
        for _, run in ipairs(loops) do run() end
        local waiting = later
        later = {}
        for _, run in ipairs(waiting) do run() end
    end
end

local core = require("BDSM.core")
local session = { protocol = 3, assets_dir = "A", mods_dir = "M", mods = {
    { id = "asker", name = "Asker", status = "on", modes = {} },
    { id = "helper", name = "Helper", status = "on", modes = {} },
    { id = "off", name = "Off", status = "off", modes = {} },
    { id = "late", name = "Late", status = "on", modes = {}, newer_bdsm = "99.0.0" },
    { id = "user", name = "User", status = "on", modes = {}, needs = { "late" }, unmet = { "late" } },
} }
function core.session() return session end

-- Which mods run ---------------------------------------------------------------

local installed = require("BDSM.installed")
local function mod(id) return installed.find(session, id) end
same(installed.starts(session, mod("helper")), true)
same(installed.starts(session, mod("late")), false)
same(installed.unmet(session, mod("helper")), nil)
same(installed.unmet(session, mod("late")), "BDSM 99.0.0 or newer")
same(installed.unmet(session, mod("user")), "Late (can't run)")

-- Calls between mods -------------------------------------------------------------

local calls = require("BDSM.calls")
-- The other mod has its own copy of the file.
package.loaded["BDSM.calls"] = nil
local others = require("BDSM.calls")

local answer, problem, count
local function done(value, text) answer, problem, count = value, text, (count or 0) + 1 end
local function ask(...)
    answer, problem, count = nil, nil, 0
    calls.ask(...)
end

others.offer("helper", "double", function(value) return { n = value.n * 2, text = value.text .. "\n" } end)
others.offer("helper", "nothing", function() end)
others.offer("helper", "broken", function() error("on purpose") end)
others.offer("helper", "function", function() return print end)
ask("helper", "double", { n = 21, text = 'a"b\n' }, done)
same(count, 0) -- never at once
tick(2)
same(count, 1)
same(answer.n, 42)
same(answer.text, 'a"b\n\n')
same(problem, nil)
ask("helper", "nothing", nil, done)
tick(2)
same(count, 1)
same(answer, nil)
same(problem, nil)
for _, name in ipairs({ "broken", "function" }) do
    ask("helper", name, 1, done)
    tick(2)
    same(problem, "Helper could not answer '" .. name .. "'")
end
for id, text in pairs({ off = "Off is not running", late = "Late is not running", gone = "gone is not installed" }) do
    ask(id, "double", 1, done)
    same(count, 0)
    tick()
    same(problem, text)
end
ask("helper", "unknown", 1, done)
tick(30)
same(count, 1)
same(problem, "Helper does not offer 'unknown'")
-- One that doesn't answer in time gets nothing to do afterwards.
local ran = 0
others.offer("helper", "slow", function() ran = ran + 1 end)
local working = loops
loops = { loops[#loops] }
ask("helper", "slow", 1, done)
tick(30)
same(problem, "Helper did not answer 'slow'")
loops = working
tick(2)
same(ran, 0)
-- Answers and questions don't pile up.
for name, value in pairs(shared) do
    if name:find("^bdsm:question:") or name:find("^bdsm:result:") or name:find("^bdsm:queue:helper:[^u]") then same(value, "") end
end
ask("helper", "nothing") -- without a function for the answer
tick(2)
fails("can only get texts", calls.ask, "helper", "double", { run = print }, done)
fails("must be texts", calls.ask, nil, "double")
fails("knows no mod", calls.offer, "gone", "x", print)
fails("needs a function", calls.offer, "helper", "x")

-- Prompts ----------------------------------------------------------------------

local address, destroyed = 100, 0
local function object(fields)
    address = address + 1
    local own = address
    fields.IsValid = function() return true end
    fields.GetAddress = function() return own end
    fields.K2_DestroyActor = function(self)
        self.bActorIsBeingDestroyed = true
        destroyed = destroyed + 1
    end
    return setmetatable(fields, { __index = function(_, name)
        return name:find("^Set") and function() end or nil
    end })
end
local missing
function StaticFindObject(path) return path ~= missing and object({ path = path }) or nil end
local function component()
    return object({
        OnInteraction = { Add = function(self, actor, name) self.actor, self.name = actor, name end },
        UnlockInteraction = function(self) self.usable = true end,
        LockInteraction = function(self) self.usable = false end,
        UpdateInteractionText = function(self, text) self.text = text end,
    })
end
local spawned
local world = { SpawnActor = function()
    spawned = object({
        AddComponentByClass = component,
        K2_AttachToActor = function(self, parent) self.parent = parent end,
        K2_SetActorRelativeLocation = function(self, place) self.place = place end,
    })
    return spawned
end }
local function actor() return object({ GetWorld = function() return world end }) end

local prompt = require("BDSM.prompts").prompt
local chair, uses = actor(), 0
local options = { text = "SIT\nDOWN", place = { Z = 50 }, on_use = function() uses = uses + 1 end }
local sit = prompt(chair, options)
same(spawned.parent, chair)
same(spawned.place.Z, 50)
same(spawned.place.X, 0)
same(sit.component.text, "SIT DOWN")
same(sit.component.usable, true)
local function use(one) hooks["/Script/Engine.Actor:OnRep_Instigator"]({ get = function() return one end }) end
use(spawned)
same(uses, 0) -- a moment later
tick()
same(uses, 1)
use(chair) -- something else of the game
tick()
same(uses, 1)
sit:close()
same(sit.component.usable, false)
sit:open()
sit:set_text("STAND UP")
same(sit.component.text, "STAND UP")
use(spawned)
sit:remove()
tick()
same(uses, 1)
same(destroyed, 1)
sit:close() -- does nothing any more
sit:remove()
same(destroyed, 1)

-- It goes with its actor, and a failure in `on_use` stays in the log.
prompt(chair, { text = "BREAK", on_use = function() error("on purpose") end })
use(spawned)
tick()
has(printed[#printed], "using 'BREAK'")
chair:K2_DestroyActor()
tick()
same(spawned.bActorIsBeingDestroyed, true)
fails("needs an actor", prompt, chair, options)
fails("needs a text", prompt, actor(), {})
fails("on_use", prompt, actor(), { text = "x" })
-- Nothing is left behind if the game lacks something.
missing = "/Script/Bodycam.BodycamInteractableComponent"
fails("the game has no", prompt, actor(), options)
same(spawned.bActorIsBeingDestroyed, true)

-- Files ------------------------------------------------------------------------

local assets = require("BDSM.assets")
same(assets.file("helper", "files/a b.glb"), "M\\helper\\files\\a b.glb")
for _, name in ipairs({ "", "../x", "a/../../x", "a\\..\\x", "/x", "\\x", "C:x", "a\nb" }) do
    fails("is not a file in", assets.file, "helper", name)
end
fails("knows no mod", assets.file, "gone", "x")

real_print("api: ok")

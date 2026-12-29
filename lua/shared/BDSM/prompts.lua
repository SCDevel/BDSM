-- Places in the world that the player can use with the game's interaction key. See
-- docs/api/prompts.md.
--
-- The game looks for things to use around the player, and measures the distance and the
-- direction to the actor that they belong to. So each prompt is an actor of its own. Actors
-- that a mod makes aren't sent to other players.

local core = require("BDSM.core")

local prompts = {}

-- The game can only call its own functions. This one, which every actor has, does nothing.
local STAND_IN = "OnRep_Instigator"
local SIZE = 30 -- cm
-- The channels in which the game looks: WorldDynamic and PhysicsBody.
local CHANNELS = { 1, 5 }
local NONE, OVERLAP, SENSOR = 0, 1, 1
local KEEP_RELATIVE = 0

local all = {} -- by address of the prompt's actor

local function class(path)
    local found = StaticFindObject(path)
    if not core.valid(found) then error("the game has no " .. path) end
    return found
end

-- An actor that was destroyed stays in memory for a while. IsActorBeingDestroyed() always
-- returns false in UE4SS.
local function exists(actor) return core.valid(actor) and not actor.bActorIsBeingDestroyed end

local Prompt = {}
Prompt.__index = Prompt

---Lets the player use it.
function Prompt:open()
    if core.valid(self.component) then self.component:UnlockInteraction(true) end
end

---Hides it. The player can't use it until you open it again.
function Prompt:close()
    if core.valid(self.component) then self.component:LockInteraction(true) end
end

---@param text string
function Prompt:set_text(text)
    if core.valid(self.component) then self.component:UpdateInteractionText(FText(core.plain(text))) end
end

---Takes it away for good.
function Prompt:remove()
    all[self.address] = nil
    if exists(self.own) then self.own:K2_DestroyActor() end
    self.component = nil
end

local function used(self)
    local prompt = all[self:get():GetAddress()]
    if not prompt then return end
    -- Afterwards, because `on_use` can remove the prompt that the game is working with.
    ExecuteInGameThreadWithDelay(1, function()
        if all[prompt.address] == prompt and exists(prompt.own) then
            core.try("using '" .. prompt.name .. "'", prompt.on_use, prompt)
        end
    end)
end

-- Prompts go with what they belong to.
local function clean()
    for address, prompt in pairs(all) do
        if not exists(prompt.own) then
            all[address] = nil
        elseif not exists(prompt.actor) then
            prompt:remove()
        end
    end
end

local ready = false
local function prepare()
    if ready then return end
    ready = true
    RegisterHook("/Script/Engine.Actor:" .. STAND_IN, used)
    LoopInGameThreadWithDelay(core.INTERVAL, clean)
end

local function at(place)
    return {
        Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
        Translation = { X = place.X or 0, Y = place.Y or 0, Z = place.Z or 0 },
        Scale3D = { X = 1, Y = 1, Z = 1 },
    }
end

---Lets the player use an actor with the game's interaction key. Only this player sees it.
---Call it on the game thread.
---@param actor any the actor that it belongs to. It moves and goes away with it.
---@param options { text: string, on_use: fun(prompt: table), place: table?, size: number? }
---`text` says what the key does, `place` is where it is as seen from the actor, `size` its
---radius in centimetres
---@return table prompt with `open`, `close`, `set_text` and `remove`
function prompts.prompt(actor, options)
    if not exists(actor) then error("a prompt needs an actor", 2) end
    if type(options) ~= "table" or type(options.text) ~= "string" then error("a prompt needs a text", 2) end
    if type(options.on_use) ~= "function" then error("a prompt needs the function 'on_use'", 2) end
    prepare()

    local own = actor:GetWorld():SpawnActor(class("/Script/Engine.Actor"), {}, {})
    if not core.valid(own) then error("the game could not make the prompt") end
    local prompt = setmetatable({ own = own, actor = actor, address = own:GetAddress(), on_use = options.on_use,
        name = core.plain(options.text) }, Prompt)
    local made, problem = pcall(function()
        local place = at({})
        local sensor = own:AddComponentByClass(class("/Script/Engine.SphereComponent"), false, place, false)
        sensor:SetSphereRadius(options.size or SIZE, true)
        sensor:SetCollisionResponseToAllChannels(NONE)
        for _, channel in ipairs(CHANNELS) do sensor:SetCollisionResponseToChannel(channel, OVERLAP) end
        sensor:SetCollisionObjectType(CHANNELS[1])
        sensor:SetCollisionEnabled(SENSOR)
        own:K2_AttachToActor(actor, FName("None"), KEEP_RELATIVE, KEEP_RELATIVE, KEEP_RELATIVE, false)
        own:K2_SetActorRelativeLocation(at(options.place or {}).Translation, false, {}, true)

        local component = own:AddComponentByClass(class("/Script/Bodycam.BodycamInteractableComponent"), false, place, false)
        prompt.component = component
        component.bIsPickable = false
        component.bShouldExecuteOnServer = false
        component:SetShouldPerformLineOfSightCheck(false)
        component:SetWidgetAttachComponentOverride(sensor)
        component.OnInteraction:Add(own, FName(STAND_IN))
        prompt:set_text(options.text)
        prompt:open()
    end)
    if not made then
        prompt:remove()
        error(problem, 0)
    end
    all[prompt.address] = prompt
    return prompt
end

return prompts

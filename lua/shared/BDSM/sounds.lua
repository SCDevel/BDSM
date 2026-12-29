-- Sounds from a mod's own files. See docs/api/sounds.md.
--
-- The engine's media player opens a file in the background, which takes a moment. So the next
-- playback is always prepared, with a player of its own: one that is rewound plays with gaps.

local core = require("BDSM.core")

local sounds = {}

local FOLDER = "/Game/MenuSystemPro/ExampleContent/Sounds/SoundClass/"
-- The game's volume groups; its settings act on them.
local GROUPS = {
    effects = FOLDER .. "SFX_BC.SFX_BC",
    interface = FOLDER .. "UserInteface_BC.UserInteface_BC", -- the game's own spelling
    music = FOLDER .. "Music_BC.Music_BC",
    ambience = FOLDER .. "Ambiance_BC.Ambiance_BC",
}
local LOUDEST = 4 -- the most that the engine takes
local PATIENCE = 10 -- seconds until a file must be open
local REST = 0.5 -- seconds that a finished sound may still ring

local active = {} -- all players that are open
local all = {} -- the sounds of this mod

local function close(player)
    if core.valid(player.media) then player.media:Close() end
    if core.valid(player.component) then
        player.component:Stop()
        player.component:K2_DestroyComponent(player.component)
    end
    player.media, player.component = nil, nil
end

-- Returns nil while there is no player. What it returns goes with the map.
local function open(sound)
    local owner = require("UEHelpers").GetPlayerController()
    if not core.valid(owner) then return nil end
    local player = { sound = sound, asked = os.clock() }
    local made, problem = pcall(function()
        local place = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 },
            Scale3D = { X = 1, Y = 1, Z = 1 } }
        player.media = StaticConstructObject(StaticFindObject("/Script/MediaAssets.MediaPlayer"), owner)
        player.media.PlayOnOpen = false
        local component = owner:AddComponentByClass(StaticFindObject("/Script/MediaAssets.MediaSoundComponent"), true, place, true)
        player.component = component
        component.bAutoActivate = false
        component.bAllowSpatialization = false
        component.bStopWhenOwnerDestroyed = true
        local group = StaticFindObject(GROUPS[sound.group])
        if core.valid(group) then component.SoundClass = group end
        owner:FinishAddComponent(component, true, place)
        component:SetMediaPlayer(player.media) -- also keeps it in memory
        component:Start()
        if not player.media:OpenFile((sound.path:gsub("\\", "/"))) then error("the file can't be opened", 0) end
    end)
    if not made then
        pcall(close, player)
        error(problem, 0)
    end
    active[#active + 1] = player
    return player
end

local function is_there(player) return player and core.valid(player.media) and core.valid(player.component) end

-- Returns whether the player is still needed.
local function look_after(player)
    local sound = player.sound
    if not is_there(player) then return false end
    if player.started then
        local over = os.clock() - player.started > player.length + REST
        return not over and not sound.removed
    end
    if sound.removed or sound.ready ~= player then return false end
    if player.media:HasError() then error("the file can't be played", 0) end
    if player.media:IsReady() then
        if sound.wanted then sound:start(player) end
        return true
    end
    if os.clock() - player.asked > PATIENCE then error("the file did not open in time", 0) end
    return true
end

local function fail(sound, problem)
    print(("[BDSM] sound %s: %s\n"):format(sound.path, tostring(problem)))
    sound.failed, sound.wanted, sound.ready = true, nil, nil
end

local function look()
    local players = active
    active = {}
    for _, player in ipairs(players) do
        local ok, needed = pcall(look_after, player)
        if not ok then fail(player.sound, needed) end
        if ok and needed then active[#active + 1] = player else pcall(close, player) end
    end
    for index = #all, 1, -1 do
        local sound = all[index]
        if sound.removed or sound.failed then
            table.remove(all, index)
        elseif not is_there(sound.ready) and (sound.repeated or not sound.played) then
            local ok, player = pcall(open, sound)
            if ok then sound.ready = player else fail(sound, player) end
        end
    end
end

local Sound = {}
Sound.__index = Sound

function Sound:start(player)
    self.wanted, self.ready, self.played = nil, nil, true
    player.component:SetVolumeMultiplier(self.volume)
    player.started = os.clock()
    player.length = player.media:GetDuration().Ticks / 1e7
    player.media:Play()
end

---Plays it from the start. If it is still being prepared, for example right after the map
---changed or it was played, it plays as soon as it is ready.
function Sound:play()
    if self.removed or self.failed then return end
    if self:is_ready() then return self:start(self.ready) end
    self.wanted = true
    if not self.repeated then self.played = false end
end

---Stops what is playing.
function Sound:stop()
    self.wanted = nil
    for _, player in ipairs(active) do
        if player.sound == self and player.started then player.length = -REST end
    end
    look()
end

---@param volume number from 0 to 4, on top of the player's own settings. 1 is as loud as the
---file. Counts from the next `play`.
function Sound:set_volume(volume) self.volume = math.max(0, math.min(LOUDEST, volume)) end

---Whether it would play at once.
---@return boolean ready
function Sound:is_ready() return is_there(self.ready) and self.ready.media:IsReady() or false end

---Stops it and lets go of the file.
function Sound:remove()
    self.removed = true
    look()
end

local loops = false
---Prepares a sound for this player. Call it on the game thread.
---@param path string from `BDSM.file` or `BDSM.asset`
---@param options? { group: string?, volume: number?, once: boolean? } `group` decides which of the
---game's volume settings counts: "effects", "interface", "music" or "ambience". `once` if you
---play it only once.
---@return table sound with `play`, `stop`, `set_volume`, `is_ready` and `remove`
function sounds.sound(path, options)
    options = options or {}
    if type(path) ~= "string" then error("a sound needs the path of its file", 2) end
    local group = options.group or "effects"
    if not GROUPS[group] then error("the group of a sound is 'effects', 'interface', 'music' or 'ambience'", 2) end
    local file = io.open(path, "rb")
    if not file then error("there is no sound " .. path, 2) end
    file:close()
    local sound = setmetatable({ path = path, group = group, repeated = not options.once }, Sound)
    sound:set_volume(options.volume or 1)
    if not loops then
        loops = true
        LoopInGameThreadWithDelay(50, look)
    end
    all[#all + 1] = sound
    return sound
end

return sounds

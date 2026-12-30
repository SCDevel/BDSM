-- The game's own characters and other animated meshes on an exported map. Not for mods: this can change in
-- any version. See docs/modding/map-files.md.
--
-- They only have a look: nobody controls them, and they can't be hit. Each computer has its own, and the
-- host tells everyone what they do.

local core = require("BDSM.core")
local game_assets = require("BDSM.game_assets")
local map_file = require("BDSM.map_file")
local map_loader = require("BDSM.map_loader")

local map_characters = {}

local Characters = {}
Characters.__index = Characters

local function now(self) return StaticFindObject("/Script/Engine.Default__GameplayStatics"):GetTimeSeconds(self.world) end

-- `over`: how many seconds ago it began.
local function play(self, name, path, loop, over)
    local component = self.map.characters[name].component
    local animation = game_assets.find(path, "/Script/Engine.AnimSequence")
    if not animation then
        print(("[BDSM] map: the game has no animation %s\n"):format(path:match("^[^.]+")))
        return false
    end
    if not core.valid(component) then return false end
    -- Another skeleton would leave it in a heap.
    local own, other = component:GetSkeletalMeshAsset().Skeleton, animation.Skeleton
    if not core.valid(own) or not core.valid(other) or own:GetAddress() ~= other:GetAddress() then
        print(("[BDSM] map: the animation %s doesn't fit the skeleton of %s\n"):format(path:match("^[^.]+"), name))
        return false
    end
    component:PlayAnimation(animation, loop)
    if over > 0 then
        local length = animation:GetPlayLength()
        component:SetPosition(loop and length > 0 and over % length or math.min(over, length), false)
    end
    self.list[name] = { path = path, loop = loop, started = now(self) - over }
    return true
end

local function text_of(self, name)
    local one = self.list[name]
    return ("%s;%s;%.2f;%d"):format(name, one.path:match("^[^.]+"), now(self) - one.started, one.loop and 1 or 0)
end

---Only for the host. Returns whether there is such a character, and an animation that fits.
function Characters:animate(name, path, loop)
    if not self.map.characters[name] or not play(self, name, path, loop, 0) then return false end
    self.changed(text_of(self, name))
    return true
end

---For a guest who comes later: a text for each character that does something else than in map.json.
function Characters:state()
    local texts = {}
    for name in pairs(self.list) do
        if not self.list[name].first then texts[#texts + 1] = text_of(self, name) end
    end
    table.sort(texts)
    return texts
end

---For guests: does what the host's text says.
function Characters:apply(text)
    local name, path, over, loop = text:match("^([%w_.-]+);([^;]+);([%d.]+);([01])$")
    path, over = map_file.asset_path(path), tonumber(over)
    if name and self.map.characters[name] and path and over then play(self, name, path, loop == "1", over) end
end

---Call it once the map is built, which also places the characters.
---@param world any
---@param map table from map_loader.build
---@param changed fun(text: string) tells the guests; only for the host
---@return table characters
function map_characters.start(world, map, changed)
    local characters = setmetatable({ world = world, map = map, changed = changed, list = {} }, Characters)
    for name, one in pairs(map.characters) do
        core.try("a character of the map", function()
            local mesh = game_assets.find(one.mesh, "/Script/Engine.SkeletalMesh")
            if not mesh then return print(("[BDSM] map: the game has no character %s\n"):format(one.mesh:match("^[^.]+"))) end
            local actor = world:SpawnActor(StaticFindObject("/Script/Engine.SkeletalMeshActor"), map_loader.place(one.place),
                { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 })
            if not core.valid(actor) then error("the game could not place it", 0) end
            local component = actor.SkeletalMeshComponent
            component:SetSkeletalMeshAsset(mesh)
            component:SetCollisionEnabled(0)
            actor:SetActorScale3D(one.scale)
            actor:K2_SetActorRotation(one.rotation, false)
            one.component = component
            if one.gate then map_loader.join_gate(map, one.gate, actor, component) end
            if one.animation and play(characters, name, one.animation, one.loop, 0) then characters.list[name].first = true end
        end)
    end
    return characters
end

return map_characters

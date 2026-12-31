-- The DEVKIT page with a small game. Run from the branch's folder, with BDSM's lua/shared:
--     lua tests/mod.lua <folder of BDSM's branch main>
local bdsm = arg[1] or "../main"
package.path = ("mod/Scripts/?.lua;%s/lua/shared/?.lua;%s/lua/shared/?/?.lua;"):format(bdsm, bdsm) .. package.path

local function same(actual, expected)
    if actual ~= expected then
        error(("expected %s, got %s"):format(tostring(expected), tostring(actual)), 2)
    end
end

-- The game: names, meshes, and an engine that writes empty pictures.
local ASSETS = {
    StaticMesh = { "/Game/B/SM_Box", "/Game/A/SM_Air", "/Engine/Cube", "/Game/A/Odd name", "/Game/A/SM_Gone", "/Game/A/In/SM_Door" },
    Material = { "/Game/A/M_Wall" },
    MaterialInstanceConstant = { "/Game/A/MI_Wall" },
    SkeletalMesh = { "/Game/C/SK_Guard", "/Game/C/SK_Lost" },
    AnimSequence = { "/Game/C/A_Idle", "/Engine/A_Other" },
    SoundWave = { "/Game/S/Wind", "/Game/S/Horn", "/Game/S/OtherName" }, SoundCue = { "/Game/S/Rain" },
}
local SOUNDS = { ["/Game/S/Wind"] = { Duration = "3.500000", bLooping = "True" }, ["/Game/S/Horn"] = { Duration = "2.25", bLooping = "False" },
    ["/Game/S/OtherName"] = { Duration = "1" }, ["/Game/S/Rain"] = { Duration = "10000.000000" } }
-- An object that accepts everything.
local function thing(fields)
    return setmetatable(fields or {}, { __index = function(self, key)
        if key == "IsValid" then return function() return true end end
        if key:find("^Get.*Num") or key:find("^Get.*Value$") then return function() return 0 end end
        if key:find("Component$") or key:find("Component2D$") or key == "PostProcessSettings" then
            local part = thing()
            rawset(self, key, part)
            return part
        end
        if key:find("^[Kb]") and not key:find("^K2") then return nil end
        return function() end
    end })
end
local function text(value) return { ToString = function() return value end } end
local function mesh(boxes)
    return thing({
        GetBounds = function() return { Origin = { X = 0, Y = 0, Z = 5 }, BoxExtent = { X = 1, Y = 2, Z = 5 }, SphereRadius = 6 } end,
        GetNumTriangles = function() return 1234 end,
        BodySetup = { IsValid = function() return true end, CollisionTraceFlag = 0, AggGeom = {
            BoxElems = boxes, SphereElems = {}, SphylElems = {}, ConvexElems = {}, TaperedCapsuleElems = {} } },
    })
end
local MESHES = { ["/Game/B/SM_Box.SM_Box"] = mesh({ 1 }), ["/Game/A/SM_Air.SM_Air"] = mesh({}), ["/Game/A/In/SM_Door.SM_Door"] = mesh({ 1 }) }
function FName(name) return name end
function LoadAsset(path)
    if path:find("^/Engine/") or path:find("/MI?_") then return thing() end
    return MESHES[path]
end
-- The engine deletes pictures that no object of its own refers to.
local kept, captures = {}, 0
local function component()
    return thing({
        CreateDynamicMaterialInstance = function()
            return thing({ SetTextureParameterValue = function(_, _, picture) kept[picture] = true end })
        end,
        CaptureScene = function(self)
            captures = captures + 1
            if not kept[self.TextureTarget] then error("this picture would be deleted") end
        end,
    })
end
local world = thing({ SpawnActor = function()
    return thing({ StaticMeshComponent = component(), CaptureComponent2D = component() })
end })
local registry = { GetAssetsByClass = function(_, class, found)
    for _, path in ipairs(ASSETS[class.AssetName]) do
        found[#found + 1] = { get = function() return { PackageName = text(path), AssetName = text((path:match("[^/]+$"):gsub("^Other", ""))), path = path } end }
    end
end }
local exported = {}
local folder = os.tmpname()
os.remove(folder)
local files_made = {}
local function write_picture(path)
    local file = assert(io.open(path, "wb"))
    file:write("picture")
    file:close()
    files_made[#files_made + 1] = path
end
local rendering = thing({
    BeginDrawCanvasToRenderTarget = function(_, _, target, canvas)
        same(kept[target], true)
        canvas.Canvas = thing({ K2_DrawTexture = function() end })
    end,
    CreateRenderTarget2D = function() return thing({ GetFullName = function() return "Target /Engine/Transient.T" end }) end,
    ExportRenderTarget = function(_, _, _, where, name)
        exported[#exported + 1] = name
        write_picture(where .. "\\" .. name)
    end,
    ReadRenderTargetRawPixel = function() return { R = 0, G = 0, B = 0 } end,
})
function StaticFindObject(name)
    if name:find("AssetRegistryHelpers") then
        return { GetAssetRegistry = function() return registry end, GetTagValue = function(_, data, tag, out)
            local sound = SOUNDS[data.path]
            if sound then
                out.OutTagValue = text(tostring(sound[tostring(tag)]))
                return sound[tostring(tag)] ~= nil
            end
            out.OutTagValue = text("/Script/Engine.Skeleton'/Game/C/S_Human.S_Human'")
            return not data.path:find("Lost")
        end }
    end
    if name:find("KismetRenderingLibrary") then return rendering end
    return thing()
end
local loops = {}
function LoopInGameThreadWithDelay(_, run)
    loops[#loops + 1] = run
    return #loops
end
function CancelDelayedAction(handle) loops[handle] = false end
local function pass(steps)
    for _ = 1, steps do
        for index = 1, #loops do
            if loops[index] then loops[index]() end
        end
    end
end

-- On Linux, a path with these separators is one name.
os.getenv = function() return folder end
local ROOT = folder .. "\\..\\devkit\\"
local function read(name)
    local file = io.open(ROOT .. name)
    local all = file and file:read("a")
    if file then file:close() end
    return all
end

local place, draw, refreshed = "lobby", nil, nil
package.loaded.UEHelpers = { GetWorld = function() return world end }
package.loaded.BDSM = {
    game = function() return { place = place } end,
    mods = function() return { { id = "devkit", name = "BDSM DevKit" }, { id = "lib", name = "Library" } } end,
    menu_page = function(id, title, run)
        same(id .. title, "devkitDEVKIT")
        draw = run
        return function(message) refreshed = message end
    end,
}
require("BDSM.core").session = function() return { build = 7 } end
-- What BDSM.exe is asked for, and what it answers.
local asked, answers, projects_now = {}, {}, "[]"
package.loaded["BDSM.actions"] = { ask = function(action, details, done)
    if details.request == "list-projects" then
        return done(true, ('{"projects":%s,"editors":[{"id":"zed","name":"Zed"},{"id":"kate","name":"Kate"}],"editor":null}'):format(projects_now))
    end
    asked[#asked + 1] = { action = action, details = details }
    local answer = answers[details.request or action] or { true, "Done." }
    done(answer[1], answer[2])
end }
local function ask_from_unreal(id)
    local file = assert(io.open(ROOT .. "install.txt", "w"))
    file:write(id)
    file:close()
end
ask_from_unreal("before-the-start")
dofile("mod/Scripts/main.lua")

-- Unreal asks to install a project. What was asked before the start, BDSM.exe has done.
pass(1)
same(#asked, 0)
ask_from_unreal("my-map")
pass(2)
same(#asked, 1)
same(asked[1].details.request .. asked[1].details.id, "install-projectmy-map")
same(refreshed, "Done.")
same(read("install.txt"), nil)
asked = {}

-- The page, as rows with what they do.
local typed, texts, rows = "", {}, {}
local Page = setmetatable({}, { __index = function(_, kind)
    return function(_, ...) rows[#rows + 1] = { kind = kind, ... } end
end })
function Page.input(_, name, label, hint)
    rows[#rows + 1] = { kind = "input", label, hint, name = name }
    return name == "search" and typed or texts[label] or ""
end
function Page.id_input(self, name, label, source)
    local override = Page.input(self, name, label, "Generated from name")
    local input = rows[#rows - 1]
    same(input.name, source)
    return override ~= "" and override or require("BDSM.mod_id").suggest(texts[input[1]] or "")
end
function Page.tiles(_, tiles, run) rows[#rows + 1] = { kind = "tiles", tiles = tiles, run = run } end
local function show()
    rows = {}
    draw(Page)
end
local function row(kind, label)
    for _, one in ipairs(rows) do
        if one.kind == kind and (not label or one[1] == label) then return one end
    end
end
local function labels()
    local list = {}
    for index, tile in ipairs((row("tiles") or { tiles = {} }).tiles) do list[index] = tile.label end
    return table.concat(list, ",")
end
local function press(label, button)
    for _, one in ipairs(row("buttons", label)[2]) do
        if one.text == button then return one.run() end
    end
    error("no button " .. button)
end

-- Projects ---------------------------------------------------------------------

show()
same(row("group", "Projects")[2], 0)
row("button", "Create a mod")[3]()
show()
same(press("", "CREATE"), "Enter a name.")
texts = { Name = "  My Mod! 2 " }
show()
row("choice", "Start from")[4]("Lua: with examples")
show()
projects_now = '[{"id":"my-mod-2","name":"My Mod! 2","version":"0.1.0","required":false,"modes":[],"needs":["gone"],'
    .. '"live_start":false,"installed":null,"current":false,"enabled":false,"problem":null},'
    .. '{"id":"bad","name":"bad","version":"","required":false,"modes":[],"needs":[],"live_start":false,"installed":null,'
    .. '"current":false,"enabled":false,"problem":"unknown field `sied`"},'
    .. '{"id":"bunker","name":"Bunker","version":"0.1.0","required":true,"modes":[],"needs":[],"live_start":false,'
    .. '"installed":null,"current":false,"enabled":false,"problem":"no Scripts","unreal":true,"exported":false}]'
press("", "CREATE")
same(asked[1].details.request, "create-project")
same(asked[1].details.id, "my-mod-2")
same(asked[1].details.template, "lua-examples")
same(asked[1].details.from, "devkit")
same(refreshed, "Done.")
-- Then it is shown.
texts = {}
show()
show()
same(row("group", "My Mod! 2")[2], "0.1.0")
same(row("buttons", "Show"), nil)
same(row("group", "Mod")[2], "Not installed")
same(row("toggle", "On from the next start"), nil)
same(row("toggle", "BDSM DevKit")[2], false)
same(row("toggle", "gone (not installed)")[2], true)
same(press("mod.toml", "SAVE"), "There is nothing to save.")
row("choice", "Required for")[4]("Everyone")
row("toggle", "Library")[3](true)
show()
same(row("toggle", "Zombies"), nil)
row("toggle", "gone (not installed)")[3](false)
texts = { Version = "0.2.0" }
show()
same(row("group", "Details")[2], "Not saved")
press("mod.toml", "SAVE")
local saved = asked[2].details
same(saved.request, "edit-project")
same(saved.details.side, "required")
same(saved.details.version, "0.2.0")
same(saved.details.name, nil)
same(saved.details.modes, nil)
same(table.concat(saved.details.needs, " "), "lib")
-- A refused change is still there.
texts = {}
show()
row("toggle", "Library")[3](true)
answers["edit-project"] = { false, "mod.toml can't be saved" }
show()
press("mod.toml", "SAVE")
show()
same(row("toggle", "Library")[2], true)
press("mod.toml", "DISCARD")
show()
same(row("toggle", "Library")[2], false)
row("button", "In your own mods folder")[3]()
row("button", "ZIP file for others")[3]()
press("projects/my-mod-2", "OPEN")
press("projects/my-mod-2", "FOLDER")
local requests = {}
for index = 4, #asked do requests[#requests + 1] = asked[index].details.request end
same(table.concat(requests, " "), "install-project package-project open-project show-project")
press("projects/my-mod-2", "BACK")
show()
-- One that BDSM can't read.
row("button", "bad")[3]()
show()
same(row("text")[1], "unknown field `sied`")
same(row("group", "Details"), nil)
press("projects/bad", "BACK")
show()
-- One for Unreal: it can be installed after the export.
row("button", "Bunker")[3]()
show()
same(row("group", "Mod")[2], "Not exported")
same(row("button", "In your own mods folder"), nil)
press("projects/bunker", "UNREAL")
same(asked[#asked].details.code, nil)
same(asked[#asked].details.from, "devkit")
press("projects/bunker", "CODE")
same(asked[#asked].details.code, true)
projects_now = projects_now:gsub('"problem":"no Scripts","unreal":true,"exported":false', '"problem":null,"unreal":true,"exported":true')
show()
show()
same(row("button", "In your own mods folder")[2], "INSTALL")
press("projects/bunker", "BACK")
show()
row("choice", "Default editor")[4]("Kate")
same(asked[#asked].details.editor, "kate")
for _, name in ipairs({ "lua-empty", "lua-examples" }) do
    local file = assert(io.open("mod/templates/" .. name .. "/mod.toml"))
    local manifest = file:read("a")
    file:close()
    assert(manifest:find('id = "project-id"', 1, true) and manifest:find('version = "0.1.0"', 1, true), name)
end

-- Assets -----------------------------------------------------------------------

press("Show", "ASSETS")

-- Folders, then what is in them.
show()
same(labels(), "A/  3,B/  1")
row("tiles").run(1)
show()
same(labels(), "In/  1,SM_Air,SM_Gone")
row("button", "Folder")[3]()
row("choice", "Show")[4]("MATERIALS")
show()
same(labels(), "A/  2")
-- Words can be anywhere in the path.
row("choice", "Show")[4]("ALL")
typed = "a WALL"
show()
same(labels(), "MI_Wall,M_Wall")
typed = "nothing"
show()
same(row("text")[1], "Nothing found.")

-- One asset.
row("choice", "Show")[4]("MESHES")
typed = "box"
show()
row("tiles").run(1)
show()
same(row("group")[1], "SM_Box")
same(row("value", "Size")[2], "2 x 4 x 10 cm")
same(row("value", "Triangles")[2], "1,234")
same(row("value", "Collision")[2], "Yes")
same(row("copy")[2], "/Game/B/SM_Box")
local update = row("picture")[4]
update(0, 0)
update(10, 4)
show()
same(row("toggle", "Turn automatically")[2], false) -- the player turned it
row("toggle", "Show a person for scale (1.80 m)")[3](true)
row("toggle", "Favourite")[3](true)
same(read("favourites.txt"), "/Game/B/SM_Box\n")
press("Mesh", "BACK")
typed = ""
row("choice", "Show")
show()
row("choice", "Show")[4]("FAVOURITES")
show()
same(labels(), "SM_Box")
same(row("tiles").tiles[1].marked, true)

-- One that the game can't load.
row("choice", "Show")[4]("MESHES")
typed = "gone"
show()
row("tiles").run(1)
show()
same(row("text")[1], "The game can't load this asset.")
press("Mesh", "BACK")

-- Previews: only of what is listed, and only once.
typed = "/a/"
show()
same(row("button", "Assets listed above")[4], "3 missing")
exported = {}
row("button", "Assets listed above")[3]()
show()
same(row("progress")[1], "Making previews")
pass(80)
same(refreshed, "2 previews made. 1 assets could not be loaded.")
same(table.concat(exported, ","), "SM_Door.png,SM_Air.png")
same(read("previews.txt"), "/Game/A/In/SM_Door\n/Game/A/SM_Air\n")
show()
same(row("group", "Previews")[2], "2 of 6")
same(row("tiles").tiles[1].picture, ROOT .. "previews\\Game\\A\\In\\SM_Door.png")
exported = {}
row("button", "All assets")[3]()
pass(80)
same(#exported, 3)
-- The map changes meanwhile.
show()
row("button", "All assets")[3]()
pass(3)
world.IsValid = function() return false end
pass(1)
same(refreshed, "Stopped because the map changed. Start again to continue.")
world.IsValid = function() return true end

-- The list for Unreal.
show()
same(row("group", "Asset list for Unreal")[2], "Not made yet")
row("button", "Asset list")[3]()
show()
row("button", "Finished previews are kept.")
pass(5)
same(refreshed, "Asset list updated.")
same(read("assets.txt"), "BDSM assets 1\nbuild\t7\n"
    .. "mesh\t/Game/A/In/SM_Door\t0.0 0.0 5.0\t2.0 4.0 10.0\t1234\tsolid\n"
    .. "mesh\t/Game/A/SM_Air\t0.0 0.0 5.0\t2.0 4.0 10.0\t1234\topen\n"
    .. "mesh\t/Game/B/SM_Box\t0.0 0.0 5.0\t2.0 4.0 10.0\t1234\tsolid\n"
    .. "material\t/Game/A/MI_Wall\nmaterial\t/Game/A/M_Wall\n"
    .. "skeletal\t/Game/C/SK_Guard\t/Game/C/S_Human\nanimation\t/Game/C/A_Idle\t/Game/C/S_Human\n"
    .. "sound\t/Game/S/Horn\t2.25\tonce\nsound\t/Game/S/Rain\t10000.00\tloop\nsound\t/Game/S/Wind\t3.50\tloop\n")
show()
same(row("group", "Asset list for Unreal")[2], "Up to date")

place = "match"
show()
same(row("text")[1], "Go to the main lobby to see Bodycam's meshes and materials.")

for _, path in ipairs(files_made) do os.remove(path) end
for _, name in ipairs({ "favourites.txt", "previews.txt", "assets.txt" }) do os.remove(ROOT .. name) end
same(captures > 0, true)
print("devkit mod: ok")

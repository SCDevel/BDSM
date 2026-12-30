-- The part PROJECTS of the DEVKIT page: makes projects, changes their details, opens them in
-- an editor and makes mods of them.

local BDSM = require("BDSM")
local projects = require("projects")

local projects_page = {}

-- Folders in `templates`.
local TEMPLATES = {
    { id = "lua-empty", name = "Lua: empty" },
    { id = "lua-examples", name = "Lua: with examples" },
    { id = "unreal-map", name = "Unreal: map" },
    { id = "unreal-zombies", name = "Unreal: zombies map" },
}
local EVERYONE, PLAYER = "Everyone", "Only the player"

local creating = false
local template = TEMPLATES[1]
local managed -- ID of the project that is shown
local draft = {} -- changes to it that are not saved yet
local forms = 0 -- so that a new form has empty fields

function projects_page.refresh(_) end
function projects.changed(message) projects_page.refresh(message) end

local function names_of(items)
    local names = {}
    for index, item in ipairs(items) do names[index] = item.name end
    return names
end
local function by_name(items, name)
    for _, item in ipairs(items) do
        if item.name == name then return item end
    end
end

local function manage(id) managed, draft, creating, forms = id, {}, false, forms + 1 end

local function draw_form(page)
    page:group("New project")
    local name_field = "new-name-" .. forms
    local name = page:input(name_field, "Name", "My mod")
    local id = page:id_input("new-id-" .. forms, "ID", name_field)
    page:choice("Start from", template.name, names_of(TEMPLATES), function(new) template = by_name(TEMPLATES, new) end)
    page:text("The ID names the project and mod folders. Use lowercase letters, numbers, hyphens or underscores.", true)
    page:buttons("", {
        { text = "CREATE", run = function()
            if name == "" then return "Enter a name." end
            if id == "" then return "Enter an ID." end
            projects.ask("create-project", { id = id, name = name, from = "devkit", template = template.id }, function(ok)
                if ok then manage(id) end
            end)
        end },
        { text = "CANCEL", run = function() creating = false end },
    })
end

local function has(items, wanted)
    for _, item in ipairs(items) do
        if item == wanted then return true end
    end
    return false
end

-- A copy with `item` in it or not.
local function with(items, item, on)
    local new = {}
    for _, other in ipairs(items) do
        if other ~= item then new[#new + 1] = other end
    end
    if on then new[#new + 1] = item end
    return new
end

local function draw_needs(page, project, needs)
    page:group("Dependencies", #needs == 0 and "None" or nil)
    local listed = {}
    local function add(id, name)
        if id == project.id or listed[id] then return end
        listed[id] = true
        page:toggle(name, has(needs, id), function(on) draft.needs = with(needs, id, on) end)
    end
    for _, mod in ipairs(BDSM.mods()) do add(mod.id, mod.name) end
    for _, id in ipairs(needs) do add(id, id .. " (not installed)") end
end

local function draw_details(page, project)
    local function now(key)
        if draft[key] ~= nil then return draft[key] end
        return project[key]
    end
    page:group("Details", next(draft) and "Not saved" or nil)
    local name = page:input("name-" .. forms, "Name", project.name)
    local version = page:input("version-" .. forms, "Version", project.version)
    page:text("Leave a field empty to keep what it shows.", true)
    page:choice("Required for", now("required") and EVERYONE or PLAYER, { EVERYONE, PLAYER }, function(new)
        draft.required = new == EVERYONE
    end)
    draw_needs(page, project, now("needs"))
    page:group("Start without a restart")
    page:toggle("Players can turn it on in the main lobby", now("live_start"), function(on) draft.live_start = on end)
    page:text("Only for Lua mods whose main.lua uses BDSM.start.", true)
    page:group("Changes", next(draft) and "Not saved" or nil)
    page:buttons("mod.toml", {
        { text = "SAVE", run = function()
            local details = { needs = draft.needs, live_start = draft.live_start }
            if draft.required ~= nil then details.side = draft.required and "required" or "client" end
            -- Or they would stay in the file, and count again later.
            if draft.required == false and #project.modes > 0 then details.modes = {} end
            if name ~= "" and name ~= project.name then details.name = name end
            if version ~= "" and version ~= project.version then details.version = version end
            if not next(details) then return "There is nothing to save." end
            projects.ask("edit-project", { id = project.id, details = details }, function(ok)
                if ok then manage(project.id) end
            end)
        end },
        { text = "DISCARD", run = function() manage(project.id) end },
    })
end

local function draw_mod(page, project)
    local function ask(request)
        return function() projects.ask(request, { id = project.id }) end
    end
    page:group("Mod", not project.installed and "Not installed"
        or project.current and project.installed .. ", the same as the project"
        or project.installed .. ", older than the project")
    page:button("In your own mods folder", project.installed and "UPDATE" or "INSTALL", ask("install-project"))
    if project.installed then
        page:toggle("On from the next start", project.enabled, function(on) projects.enable(project.id, on) end)
    end
    page:button("ZIP file for others", "PACKAGE", ask("package-project"))
    page:text("Raise the version before you share a change: players in one game need the same version.", true)
end

-- Then BDSM also reports a problem, because the script is still missing. Without a version, the
-- problem is mod.toml.
local function not_exported(project) return project.unreal and not project.exported and project.version ~= "" end

local function draw_project(page, project)
    local function ask(request)
        return function() projects.ask(request, { id = project.id }) end
    end
    page:group(project.name, project.version)
    local buttons = {
        { text = "BACK", run = function() managed = nil end },
        { text = "OPEN", run = function() projects.ask("open-project", { id = project.id, from = "devkit" }) end },
        { text = "FOLDER", run = ask("show-project") },
    }
    if project.unreal then
        buttons[2].text = "UNREAL"
        table.insert(buttons, 3, { text = "CODE", run = function() projects.ask("open-project", { id = project.id, code = true }) end })
    end
    page:buttons("projects/" .. project.id, buttons)
    if not_exported(project) then
        page:group("Mod", "Not exported")
        page:text("Open the project in Unreal, and select Export Map in the BDSM menu there. Then you can install it here.")
    elseif project.problem then
        page:group("Problem")
        page:text(project.problem)
    else
        draw_mod(page, project)
    end
    -- Without a version, BDSM couldn't read mod.toml at all.
    if project.version ~= "" then draw_details(page, project) end
end

local function draw_list(page, list)
    page:group("Projects", #list.projects)
    page:button("Create a mod", "NEW PROJECT", function() creating, forms = true, forms + 1 end)
    for _, project in ipairs(list.projects) do
        local state = not_exported(project) and "not exported" or project.problem and "PROBLEM" or not project.installed and "not installed"
            or not project.current and "changed" or project.enabled and "on" or "off"
        page:button(project.name, "MANAGE", function() manage(project.id) end, project.version .. "   " .. state)
    end
    page:group("Code editor")
    if #list.editors == 0 then
        return page:text("No supported editor was found: VS Code, VSCodium, Zed, Kate or Sublime Text. On Linux, start BDSM with the run-proton.sh that came with this version.")
    end
    local chosen = "Not chosen"
    for _, editor in ipairs(list.editors) do
        if editor.id == list.editor then chosen = editor.name end
    end
    page:choice("Default editor", chosen, names_of(list.editors), function(new)
        projects.ask("set-editor", { editor = by_name(list.editors, new).id })
    end)
end

function projects_page.draw(page)
    local list, problem = projects.list()
    if problem then return page:text("The projects could not be listed: " .. problem) end
    if not list then return page:text("Reading the projects folder...") end
    if creating then return draw_form(page) end
    local project = managed and projects.find(managed)
    if project then return draw_project(page, project) end
    draw_list(page, list)
end

function projects_page.is_inside() return creating or managed ~= nil and projects.find(managed) ~= nil end

return projects_page

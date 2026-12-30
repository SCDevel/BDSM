-- The projects in BDSM's folder `projects`, and what BDSM.exe can do with them. A project is
-- what an author works on. A mod is made of it: in the own mods folder, or as a ZIP file.

local actions = require("BDSM.actions")
local json = require("BDSM.json")

local projects = {}

local FRESH = 2 -- seconds until the list is read again

local list, text, asked

-- Has the page drawn again; projects_page.lua puts it in.
function projects.changed(_) end

---Asks BDSM.exe for something and shows its answer. `done(ok)` is called before that.
---@param request string see answers.lua of BDSM
function projects.ask(request, details, done)
    details.request, details.page = request, "DEVKIT"
    actions.ask("project", details, function(ok, message)
        if done then done(ok) end
        asked = nil -- something may have changed
        projects.changed(message)
    end)
end

---Turns the mod that was made of a project on or off.
function projects.enable(id, enabled)
    actions.ask("enable-mod", { id = id, enabled = enabled, page = "DEVKIT" }, function(_, message)
        asked = nil
        projects.changed(message)
    end)
end

---What was read last: `projects`, `editors` and the chosen `editor`; nil before the first time.
---It is read again in the background, because files can change at any time.
---@return table? list
---@return string? problem
function projects.list()
    if not asked or os.clock() - asked > FRESH then
        asked = os.clock()
        actions.ask("project", { request = "list-projects", page = "DEVKIT" }, function(ok, answer)
            if answer == text then return end
            text = answer
            if ok then list = json.read(answer) end
            projects.problem = not ok and answer or nil
            projects.changed()
        end)
    end
    return list, projects.problem
end

function projects.find(id)
    for _, project in ipairs(list and list.projects or {}) do
        if project.id == id then return project end
    end
end

---An ID made of a name: "My Mod!" becomes "my-mod".
function projects.id_for(name)
    return (name:lower():gsub("[^a-z0-9_]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""):sub(1, 40))
end

return projects

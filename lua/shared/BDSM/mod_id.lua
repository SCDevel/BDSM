-- The ID suggested by an input linked to a mod or project name.
local mod_id = {}

function mod_id.suggest(name)
    return (name:lower():gsub("[^a-z0-9_]+", "-"):gsub("^%-+", ""):sub(1, 40):gsub("%-+$", ""))
end

return mod_id

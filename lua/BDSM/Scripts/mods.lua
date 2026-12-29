-- The installed mods, and changing them from the menu.

local installed = require("BDSM.installed")
local launcher = require("BDSM.launcher")
local menu_side = require("menu_side")

local mods = { find = installed.find, unmet = installed.unmet }

local INSTALL_ATTEMPTS = 6000

local function is_on(mod) return mod ~= nil and mod.status == "on" end

-- Called before a mod is turned on; the menu puts in what checks the mod's files.
-- `done(ok, message)`.
function mods.prepare(_, done) done(true) end

-- Called when it was saved that a mod is on or off; pages.lua puts in what tells a start
-- that is still waiting.
function mods.chosen(_) end

-- Remembers that a mod's files were replaced; they run after a restart. `answer` comes
-- from BDSM.exe: the name, and the mods that the new copy needs. Returns the name.
function mods.replaced(session, id, answer, version, hash)
    local name, list = answer:match("^([^\t]*)\t(.*)$")
    name = name or answer
    local needs = {}
    for needed in (list or ""):gmatch("%S+") do needs[#needs + 1] = needed end
    for _, pack in ipairs(session.packs or {}) do
        if pack.id == id then
            pack.installed, pack.needs = { version = version }, needs
            return name
        end
    end
    -- Only the main file of a modpack has no hash.
    if hash == "" then
        session.packs = session.packs or {}
        session.packs[#session.packs + 1] = { id = id, name = name, version = version, installed = { version = version },
            needs = needs, status = "new", resume = {}, settings = {}, misfits = {} }
        return name
    end
    local mod = mods.find(session, id)
    if mod then
        mod.installed, mod.needs = { version = version, hash = hash }, needs
        return name
    end
    -- What else it says about itself is only known after the restart.
    session.mods[#session.mods + 1] = {
        id = id, name = name, version = version, hash = hash, installed = { version = version, hash = hash },
        required = true, modes = {}, options = {}, status = "new", running = false, needs = needs,
    }
    return name
end

-- The mods that a mod needs and that are off, those that others need first.
local function helpers_of(session, mod, list, seen)
    for _, id in ipairs(mod.needs or {}) do
        local other = mods.find(session, id)
        if other and not seen[id] then
            seen[id] = true
            helpers_of(session, other, list, seen)
            if not is_on(other) then list[#list + 1] = other end
        end
    end
    return list
end

-- Turns only this mod on or off.
function mods.switch(mod, enabled, done)
    local function save()
        launcher.send({ action = "enable-mod", id = mod.id, enabled = enabled }, function(ok, message)
            if ok then
                mod.status = enabled and "on" or "off"
                mods.chosen(mod)
            end
            done(ok, message)
        end)
    end
    if not enabled then return save() end
    mods.prepare(mod, function(ok, message)
        if not ok then return done(false, message) end
        save()
    end)
end

-- Turns a mod on or off, starting with the next launch. Turning it on also turns on
-- the mods that it needs.
function mods.enable(session, mod, enabled, done)
    local list = enabled and helpers_of(session, mod, {}, { [mod.id] = true }) or {}
    local names = {}
    for index, other in ipairs(list) do names[index] = other.name end
    list[#list + 1] = mod
    local function next_one(index)
        mods.switch(list[index], enabled, function(ok, message)
            if not ok then return done(false, message) end
            if index < #list then return next_one(index + 1) end
            if #names > 0 then message = message .. ". Required mods also turned on: " .. table.concat(names, ", ") end
            local problem = enabled and mods.unmet(session, mod)
            if problem then message = message .. ". Can't run. Requires " .. problem end
            local users = {}
            for _, other in ipairs(enabled and {} or session.mods) do
                for _, id in ipairs(is_on(other) and other.needs or {}) do
                    if id == mod.id then users[#users + 1] = other.name end
                end
            end
            if #users > 0 then message = message .. ". Dependent mods that won't run: " .. table.concat(users, ", ") end
            done(true, message)
        end)
    end
    next_one(1)
end

-- Call when a mod got another copy, which may need other files and mods. `message` tells
-- that it worked. `done(ok, message)`.
function mods.settle(session, id, message, done)
    local mod = mods.find(session, id)
    if not mod or mod.status ~= "on" then return done(true, message) end
    mods.enable(session, mod, true, function(ok, problem)
        if not ok then return done(false, message .. " " .. problem) end
        local unmet = mods.unmet(session, mod)
        done(true, unmet and message .. " Can't run. Requires " .. unmet .. "." or message)
    end)
end

-- Brings back a mod as it comes with BDSM. `done(ok, message)`.
function mods.restore_original(session, mod, done)
    launcher.send({ action = "restore-original", id = mod.id }, function(ok, message)
        if not ok then return done(false, message) end
        local name = mods.replaced(session, mod.id, message, mod.original_version or mod.version, mod.original)
        done(true, name .. " is restored from the next start. Your copy is in mods-backup.")
    end, INSTALL_ATTEMPTS)
end

-- Brings back a copy that was kept.
function mods.restore_backup(session, index, done)
    local backup = session.backups[index]
    launcher.send({ action = "restore-backup", id = backup.id, number = backup.number }, function(ok, message)
        if not ok then return done(message) end
        table.remove(session.backups, index)
        local name = mods.replaced(session, backup.id, message, backup.version, backup.hash)
        mods.settle(session, backup.id,
            name .. " " .. backup.version .. " is used from the next start. The other copy is in mods-backup.",
            function(_, text) done(text) end)
    end, INSTALL_ATTEMPTS)
end

-- Uses a value for now, without saving it as the player's choice.
function mods.preview(mod, option, value)
    option.value = value
    menu_side.tell_option(mod.id, option.key, value)
end

local function change(mod, option, value)
    option.chosen = true
    mods.preview(mod, option, value)
end

-- Changes an option. A running mod sees the new value at once.
function mods.set(mod, option, value, done)
    change(mod, option, value)
    launcher.send({ action = "set-option", id = mod.id, key = option.key, value = value }, done)
end

-- Whether the mod's settings are those of the preset.
function mods.uses(mod, preset)
    for _, option in ipairs(mod.options) do
        local value = preset.values[option.key]
        if value ~= nil and option.type ~= "key" and value ~= option.value then return false end
    end
    return next(preset.values) ~= nil
end

-- Changes all options that the preset names.
function mods.use_preset(mod, preset, done)
    local values = {}
    for _, option in ipairs(mod.options) do
        local value = preset.values[option.key]
        if value ~= nil and value ~= option.value and option.type ~= "key" then
            change(mod, option, value)
            values[option.key] = value
        end
    end
    if not next(values) then return done(true, preset.name .. " is already in use.") end
    launcher.send({ action = "set-options", id = mod.id, values = values }, function(ok, message)
        done(ok, ok and "Preset applied: " .. preset.name or message)
    end)
end

-- Saves the current settings as a preset. Without a name, it gets a number.
function mods.save_preset(mod, name, done)
    name = (name or ""):match("^%s*(.-)%s*$")
    mod.presets = mod.presets or {}
    if name == "" then
        local taken = {}
        for _, preset in ipairs(mod.presets) do taken[preset.name] = true end
        local number = 1
        while taken["Preset " .. number] do number = number + 1 end
        name = "Preset " .. number
    end
    launcher.send({ action = "save-preset", id = mod.id, name = name }, function(ok, file)
        if not ok then return done(false, file) end
        local new = { file = file, name = name, values = {} }
        for _, option in ipairs(mod.options) do
            if option.type ~= "key" then new.values[option.key] = option.value end
        end
        local place = #mod.presets + 1
        for index, preset in ipairs(mod.presets) do
            if preset.file == file then place = index end
        end
        mod.presets[place] = new
        done(true, "Saved as " .. name .. ".")
    end)
end

function mods.rename_preset(mod, preset, name, done)
    name = (name or ""):match("^%s*(.-)%s*$")
    for _, other in ipairs(mod.presets) do
        if other ~= preset and other.name == name then return done(false, "Another preset is already named " .. name .. ".") end
    end
    launcher.send({ action = "rename-preset", file = preset.file, name = name }, function(ok, message)
        if ok then preset.name = name end
        done(ok, ok and "Renamed to " .. name .. "." or message)
    end)
end

function mods.delete_preset(mod, preset, done)
    launcher.send({ action = "delete-preset", file = preset.file }, function(ok, message)
        if not ok then return done(false, message) end
        for index, one in ipairs(mod.presets) do
            if one == preset then table.remove(mod.presets, index) break end
        end
        done(true, "Deleted " .. preset.name .. ".")
    end)
end

-- Returns the value after one press on "less" (-1) or "more" (1).
function mods.step(option, direction)
    if option.type == "toggle" then return not option.value end
    if option.type == "number" then
        local steps = math.floor((option.value - option.min) / option.step + 0.5) + direction
        local value = math.max(option.min, math.min(option.max, option.min + steps * option.step))
        -- Rounded, so 1.2 doesn't become 1.2000000000000002.
        return tonumber(("%.9g"):format(value)) + 0.0
    end
    for index, choice in ipairs(option.choices) do
        if choice == option.value then
            return option.choices[(index - 1 + direction) % #option.choices + 1]
        end
    end
end

return mods

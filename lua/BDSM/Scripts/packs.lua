-- Modpacks: several mods with one switch, see docs/modding/modpacks.md. Whether a mod runs is
-- decided by its own box. The switch of a pack changes those, and remembers them.

local launcher = require("BDSM.launcher")
local mods = require("mods")

local packs = {}

function packs.list(session) return session.packs or {} end

function packs.find(session, id)
    for _, pack in ipairs(packs.list(session)) do
        if pack.id == id then return pack end
    end
end

local function contains(list, id)
    for _, one in ipairs(list) do
        if one == id then return true end
    end
    return false
end

-- The pack that a mod is listed under: the first one that has it.
function packs.of(session, mod)
    for _, pack in ipairs(packs.list(session)) do
        if contains(pack.needs, mod.id) then return pack end
    end
end

-- The installed mods of a pack, and the IDs of those that are missing.
function packs.members(session, pack)
    local found, missing = {}, {}
    for _, id in ipairs(pack.needs) do
        local mod = mods.find(session, id)
        if mod then found[#found + 1] = mod else missing[#missing + 1] = id end
    end
    return found, missing
end

-- Saves whether the pack is on. `resume` are the mods to turn on together with it.
local function save(pack, enabled, resume, done)
    launcher.send({ action = "enable-modpack", id = pack.id, enabled = enabled, resume = #resume > 0 and resume or nil },
        function(ok, message)
            if ok then pack.status, pack.resume = enabled and "on" or "off", resume end
            done(ok, message)
        end)
end

-- Settings of the pack count at once for what the player didn't choose, as after a restart.
local function show_settings(session, pack)
    for id, values in pairs(pack.settings or {}) do
        local mod = mods.find(session, id)
        for _, option in ipairs(mod and mod.options or {}) do
            local value, first = values[option.key], nil
            for _, other in ipairs(packs.list(session)) do
                local theirs = other.status == "on" and (other.settings or {})[id]
                if theirs and theirs[option.key] ~= nil then first = first or other end
            end
            if value ~= nil and not option.chosen and first == pack then mods.preview(mod, option, value) end
        end
    end
end

-- Runs `step(item, go_on)` for each item, one after the other, and then `done()`.
local function in_turn(list, step, done, index)
    index = index or 1
    if index > #list then return done() end
    step(list[index], function() in_turn(list, step, done, index + 1) end)
end

-- Turns on mods of a pack. `done(problems)`.
function packs.turn_on(session, list, done)
    local problems = {}
    in_turn(list, function(mod, go_on)
        if mod.status == "on" then return go_on() end
        mods.enable(session, mod, true, function(ok, message)
            if not ok then problems[#problems + 1] = message end
            go_on()
        end)
    end, function() done(problems) end)
end

local function turn_on(session, pack, done)
    local wanted, before = {}, {}
    for _, mod in ipairs((packs.members(session, pack))) do
        if mod.status ~= "on" then
            before[#before + 1] = mod
            if pack.status == "new" or contains(pack.resume or {}, mod.id) then wanted[#wanted + 1] = mod end
        end
    end
    save(pack, true, {}, function(ok, message)
        if not ok then return done(false, message, {}) end
        show_settings(session, pack)
        packs.turn_on(session, wanted, function(problems)
            local started = {}
            for _, mod in ipairs(before) do
                if mod.status == "on" then started[#started + 1] = mod end
            end
            local _, missing = packs.members(session, pack)
            if #missing > 0 then message = message .. ". Not installed: " .. table.concat(missing, ", ") end
            if #problems > 0 then message = message .. ". " .. table.concat(problems, " ") end
            done(true, message, started)
        end)
    end)
end

local function turn_off(session, pack, done)
    local list, resume, pages = {}, {}, false
    for _, mod in ipairs((packs.members(session, pack))) do
        local shared = false
        for _, other in ipairs(packs.list(session)) do
            shared = shared or other ~= pack and other.status == "on" and contains(other.needs, mod.id)
        end
        if mod.status == "on" then resume[#resume + 1] = mod.id end
        if mod.status == "on" and not shared then
            list[#list + 1] = mod
            pages = pages or mod.id == "online_play"
        end
    end
    -- Saved first: if a mod can't be turned off, the pack still knows which were on.
    save(pack, false, resume, function(ok, message)
        if not ok then return done(false, message, {}) end
        local problems = {}
        in_turn(list, function(mod, go_on)
            mods.switch(mod, false, function(fine, problem)
                if not fine then problems[#problems + 1] = problem end
                go_on()
            end)
        end, function()
            if pages then message = message .. ". The PLAY and FRIENDS pages are not available then" end
            local users = {}
            for _, mod in ipairs(session.mods) do
                if mod.status == "on" and mods.unmet(session, mod) then users[#users + 1] = mod.name end
            end
            if #users > 0 then message = message .. ". Mods that can't run then: " .. table.concat(users, ", ") end
            if #problems > 0 then message = message .. ". " .. table.concat(problems, " ") end
            done(true, message, {})
        end)
    end)
end

-- Turns a pack on or off, starting with the next launch. Mods without a box of their own
-- are not touched. `done(ok, message, mods)`, with the mods that were turned on.
function packs.enable(session, pack, enabled, done)
    if enabled then return turn_on(session, pack, done) end
    turn_off(session, pack, done)
end

-- Has mods turned on when the pack is, because they were downloaded while it was off.
function packs.resume_later(pack, ids, done)
    if pack.status ~= "off" then return done(true, "") end
    local resume = {}
    for _, list in ipairs({ pack.resume or {}, ids }) do
        for _, id in ipairs(list) do
            if not contains(resume, id) then resume[#resume + 1] = id end
        end
    end
    save(pack, false, resume, done)
end

-- Whether a setting of the pack differs from what is used now.
function packs.has_other_settings(session, pack)
    for id, values in pairs(pack.settings or {}) do
        local mod = mods.find(session, id)
        if mod and next(values) and not mods.uses(mod, { values = values }) then return true end
    end
    return false
end

-- Uses all settings of the pack, also in place of what the player chose.
function packs.use_settings(session, pack, done)
    local list, problems = {}, {}
    for id, values in pairs(pack.settings or {}) do
        local mod = mods.find(session, id)
        if mod then list[#list + 1] = { mod = mod, values = values } end
    end
    in_turn(list, function(item, go_on)
        mods.use_preset(item.mod, { name = pack.name, values = item.values }, function(ok, message)
            if not ok then problems[#problems + 1] = message end
            go_on()
        end)
    end, function()
        done(#problems > 0 and table.concat(problems, " ") or "Settings of " .. pack.name .. " applied.")
    end)
end

return packs

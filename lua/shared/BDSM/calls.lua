-- What mods on the same computer do for each other. See docs/api/calls.md.

local core = require("BDSM.core")
local installed = require("BDSM.installed")

local calls = {}

local PATIENCE = 20 -- how often a mod looks for the answer before it gives up: 5 seconds

local offered = {} -- what this mod does for others: `queue` and `run`, by name
local waiting = {} -- what this mod asked for and has no answer to yet

local function answer(offer)
    for number in core.take(offer.queue):gmatch("%d+") do
        -- It is empty if the other mod gave up.
        local question = core.take(core.question_variable(number))
        if question ~= "" then
            local ok, result = core.try("answering " .. offer.name, offer.run, core.unpack(question).value)
            local text
            if ok then ok, text = core.try("answering " .. offer.name, core.pack, { value = result }) end
            core.set(core.result_variable(number), ok and text or core.pack({ failed = true }))
        end
    end
end

---Does something for other mods that run on the same computer.
---@param id string the id of your mod
---@param name string what others ask for
---@param run fun(value: any): any gets what the other mod passed on, on the game thread. What
---it returns is the answer.
function calls.offer(id, name, run)
    core.find_mod(id)
    if type(name) ~= "string" or name == "" then error("the name must be a text", 2) end
    if type(run) ~= "function" then error("'" .. name .. "' needs a function", 2) end
    if not next(offered) then
        LoopInGameThreadWithDelay(core.INTERVAL, function()
            for _, offer in pairs(offered) do answer(offer) end
        end)
    end
    offered[name] = { name = id .. ":" .. name, queue = core.queue_variable(id, name), run = run }
    core.set(core.offer_variable(id, name), true)
end

-- Returns whether there is an answer or a problem, and both.
local function result_of(call)
    if call.problem then return true, nil, call.problem end
    local text = core.take(core.result_variable(call.number))
    if text ~= "" then
        local result = core.unpack(text)
        if result.failed then return true, nil, ("%s could not answer '%s'"):format(call.mod, call.name) end
        return true, result.value
    end
    call.left = call.left - 1
    if call.left > 0 then return false end
    core.take(core.question_variable(call.number))
    local known = core.get(core.offer_variable(call.id, call.name))
    return true, nil, (known and "%s did not answer '%s'" or "%s does not offer '%s'"):format(call.mod, call.name)
end

local function look()
    local open = waiting
    waiting = {} -- `done` can ask for more
    for _, call in ipairs(open) do
        local over, value, problem = result_of(call)
        if not over then
            waiting[#waiting + 1] = call
        elseif call.done then
            core.try("the answer to " .. call.name, call.done, value, problem)
        end
    end
end

local looks = false
---Asks another mod on the same computer for something that it offers.
---@param id string the id of the other mod
---@param name string
---@param value? any a text, number, true, false, or a table of these
---@param done? fun(answer: any, problem: string?) called later, on the game thread. `problem`
---says why there is no answer.
function calls.ask(id, name, value, done)
    if type(id) ~= "string" or type(name) ~= "string" then error("the id and the name must be texts", 2) end
    local packed, text = pcall(core.pack, { value = value })
    if not packed then error("'" .. name .. "' can only get texts, numbers, true, false and tables", 2) end
    local mod = installed.mod(id)
    local call = { id = id, name = name, mod = mod and mod.name or id, done = done, left = PATIENCE }
    if not mod then
        call.problem = id .. " is not installed"
    elseif not mod.running then
        call.problem = mod.name .. " is not running"
    else
        call.number = core.next_number()
        core.set(core.question_variable(call.number), text)
        core.append(core.queue_variable(id, name), call.number)
    end
    waiting[#waiting + 1] = call
    if not looks then
        looks = true
        LoopInGameThreadWithDelay(core.INTERVAL, look)
    end
end

return calls

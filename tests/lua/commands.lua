-- The console command "bdsm", with stand-ins for the menu and the game. Run from the
-- repository: lua tests/lua/commands.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?.lua;" .. package.path
local real_print = print
function print() end

local session = { version = "1", build = "1", host_port = 7777, running_port = 7777, mods = {}, console_key = "F10" }
local function nothing() end
local stubs = {
    menu_side = { session = function() return session end, commands = function() return {} end,
        call = function(name) return name == "greet" end },
    menu = setmetatable({}, { __index = function() return nothing end }),
    steam = { start = nothing }, guests = {}, net = { quit = nothing }, keys = {}, share = {}, presence = {},
    pages = {},
}
local shown, reply = {}, nil
stubs.messages = { add = function(text) shown[#shown + 1] = text end }
stubs.launcher = { send = function(request, done) reply = { request = request, done = done } end }
for name, stub in pairs(stubs) do package.loaded[name] = stub end

local handler
function RegisterConsoleCommandHandler(_, run) handler = run end
require("main")

-- Runs a command. Its output must not be used once it has returned.
local function run(...)
    local lines, valid = {}, true
    assert(handler(nil, { ... }, { Log = function(_, text)
        assert(valid, "the console's output was used too late")
        lines[#lines + 1] = text
    end }) == true)
    valid = false
    return table.concat(lines, "\n")
end
local function has(text, part) assert(text:find(part, 1, true), text .. "\nwanted: " .. part) end

has(run("help"), "bdsm port set <port>")
has(run("port"), "UDP port: 7777")
has(run("nope"), "Unknown command 'nope'")
assert(run("greet") == "")

has(run("port", "check"), "Checking UDP port 7777")
assert(reply.request.action == "check-port")
has(run("port", "check"), "already running")
reply.done(true, "Port 7777 is open.")
has(shown[#shown], "Port 7777 is open.")
has(run("port"), "Last check: Port 7777 is open.")

run("port", "set", "7779")
reply.done(false, "could not save")
assert(session.host_port == 7777)
run("port", "set", "7779")
reply.done(true, "saved")
assert(session.host_port == 7779)
has(run("port"), "From the next start: 7779")
run("restart")
reply.done(false, "no")
assert(shown[#shown] == "no")

real_print("commands: ok")

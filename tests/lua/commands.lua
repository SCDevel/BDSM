-- The console command "bdsm", with stand-ins for the menu and the game. Run from the
-- repository: lua tests/lua/commands.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?.lua;" .. package.path
local real_print = print
function print() end

local shared, loops, later, answers = {}, {}, {}, {}
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
function LoopInGameThreadWithDelay(_, run) loops[#loops + 1] = run end
function ExecuteInGameThreadWithDelay(_, run) later[#later + 1] = run end
function RegisterInitGameStatePostHook() end
function RegisterHook() end
function FName(text) return text end
local written = {}
local controller = { IsValid = function() return true end, GetFullName = function() return "PC /Lobby/Lobby.Lobby:x" end,
    ClientMessage = function(_, text, kind)
        assert(kind == "Event")
        written[#written + 1] = text
    end }
local none = { IsValid = function() return false end }
package.loaded.UEHelpers = { GetPlayerController = function() return controller end, GetWorld = function() return none end }

local session = { version = "1", build = "1", host_port = 7777, blocked = {}, protocol = 3,
    mods = { { id = "online_play", status = "on", modes = {}, options = {
        { key = "join_messages", type = "toggle", value = true } } } }, console_key = "F10" }
require("BDSM.core").session = function() return session end
local function nothing() end
local shown, reply = {}, nil
package.loaded["BDSM.launcher"] = { send = function(request, done) reply = { request = request, done = done } end }
package.loaded.menu = setmetatable({}, { __index = function() return nothing end })
package.loaded.keys = {}
package.loaded.pages = {}
package.loaded.messages = { add = function(text) shown[#shown + 1] = text end }

local handler
function RegisterConsoleCommandHandler(_, run) handler = run end
require("main")

-- The mod Online Play, with its own modules.
package.loaded.main, package.loaded.pages = nil, nil
package.path = "mods/online_play/Scripts/?.lua;lua/shared/?/?.lua;" .. package.path
package.loaded.steam = { start = nothing, available = function() return false end, listen = nothing }
require("main")

-- Runs a command, and what the mod does with it. The console's output must not be used once the
-- command has returned.
local function run(...)
    local lines, valid = {}, true
    written = {}
    assert(handler(nil, { ... }, { Log = function(_, text)
        assert(valid, "the console's output was used too late")
        lines[#lines + 1] = text
    end }) == true)
    valid = false
    for _, step in ipairs(loops) do step() end
    table.move(written, 1, #written, #lines + 1, lines)
    return table.concat(lines, "\n")
end
local function has(text, part) assert(text:find(part, 1, true), text .. "\nwanted: " .. part) end
local function on_screen(part)
    has(shared["bdsm:messages"] or "", part)
    shared["bdsm:messages"] = ""
end

local help = run("help")
has(help, "bdsm port [check | set <port>]")
has(help, "bdsm restart")
has(run("port"), "UDP port: 7777")
has(run("nope"), "Unknown command 'nope'")
has(run("maps"), "Asylum: zb")
has(run("host"), "usage: bdsm host <mode> <map> [direct [password]]")
has(run("host", "tdm", "nowhere"), "unknown map 'nowhere'; see: bdsm maps")
has(run("host", "tdm", "airsoft"), "Can't host: Steam is not signed in.")
has(run("join", "example"), "example")
has(run("lobby"), "Only available to the host")

has(run("port", "check"), "Checking UDP port 7777")
assert(reply.request.action == "check-port")
has(run("port", "check"), "already running")
reply.done(true, "Port 7777 is open.")
on_screen("Port 7777 is open.")
has(run("port"), "Last check: Port 7777 is open.")

run("port", "set", "7779")
reply.done(false, "could not save")
has(run("port"), "UDP port: 7777")
run("port", "set", "7779")
reply.done(true, "saved")
has(run("port"), "From the next start: 7779")
run("restart")
reply.done(false, "no")
assert(shown[#shown] == "no")

real_print("commands: ok")

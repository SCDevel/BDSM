-- The console command "bdsm port": the address and port of direct games.

local launcher = require("BDSM.launcher")

local port = {}

-- The servers for the check may take a while to answer.
local CHECK_ATTEMPTS = 200
local checking, last_check = false, nil

local PORT = {
    check = function(session, say)
        if checking then return say("A port check is already running.") end
        checking = true
        say(("Checking UDP port %d. The result is shown on the screen."):format(session.host_port))
        say("The check contacts public STUN servers (sipgate, Nextcloud, FreeSWITCH). They see your public IP address.")
        launcher.send({ action = "check-port" }, function(_, message)
            checking, last_check = false, message
            say(message)
        end, CHECK_ATTEMPTS)
    end,
    set = function(session, say, text)
        local number = text and text:match("^%d+$") and math.tointeger(tonumber(text))
        if not number or number < 1024 or number > 65535 then return say("The port must be a number from 1024 to 65535.") end
        launcher.send({ action = "set-host-port", port = number }, function(ok, message)
            if ok then session.host_port = number end
            say(message)
        end)
    end,
}

local function show(session, say)
    say("UDP port: " .. session.running_port)
    if session.host_port ~= session.running_port then say("From the next start: " .. session.host_port) end
    say(session.local_address and ("Players on your network: bdsm join " .. session.local_address .. ":" .. session.running_port)
        or "No local network address found.")
    say("Players on the internet: forward the UDP port in your router, then run bdsm port check.")
    if last_check then say("Last check: " .. last_check) end
end

-- `say` shows a line of text, also after this has returned.
function port.run(session, args, say)
    if #args == 0 then return show(session, say) end
    local run = PORT[args[1]:lower()]
    if not run or #args ~= (run == PORT.set and 2 or 1) then
        return say("usage: bdsm port, bdsm port check, or bdsm port set <port>")
    end
    run(session, say, args[2])
end

return port

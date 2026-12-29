-- Two players with stand-ins for Steam and BDSM.exe: one hosts, the other gets the
-- host's mods. The page is the one of Online Play; the warnings and the installing are those
-- of BDSM's menu. Run from the repository: lua tests/lua/share.lua
package.path = "lua/BDSM/Scripts/?.lua;mods/online_play/Scripts/?.lua;lua/shared/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
local real_print, log = print, {}
function print(text) log[#log + 1] = text end
os.getenv = function() return "run" end
-- The current player's.
local shared, timers, loops = nil, nil, nil
ModRef = {
    GetSharedVariable = function(_, name) return shared[name] end,
    SetSharedVariable = function(_, name, value) shared[name] = value end,
}
function LoopInGameThreadWithDelay(_, run) loops[#loops + 1] = run end
function ExecuteInGameThreadWithDelay(_, run) timers[#timers + 1] = run end
package.loaded.UEHelpers = {}

-- Each player has their own copy of BDSM's modules, and files.
local mail, parcels, strangers = {}, {}, {}
local function new_player(id, name, session)
    local player = { id = id, name = name, session = session, files = {}, asked = {} }
    player.shared, player.timers, player.loops = {}, {}, {}
    shared, timers, loops = player.shared, player.timers, player.loops
    for module in pairs(package.loaded) do
        if module:find("^BDSM") then package.loaded[module] = nil end
    end
    for _, module in ipairs({ "share", "mismatch", "presence", "mods", "downloads", "trust", "answers", "session", "menu_side" }) do
        package.loaded[module] = nil
    end
    package.loaded.keys = {}
    package.loaded.steam = {
        is_friend = function(friend) return not strangers[friend] end,
        send = function(friend, text)
            if player.offline then return false end
            mail[#mail + 1] = { from = id, to = friend, text = text }
            return true
        end,
        receive = function()
            for index, message in ipairs(mail) do
                if message.to == id then
                    table.remove(mail, index)
                    return message.from, message.text
                end
            end
        end,
        send_file = function(friend, path, size)
            if player.busy then return false end
            if not player.files[path] then error("a part of the package can't be read") end
            same(#player.files[path], size)
            parcels[#parcels + 1] = { from = id, to = friend, data = player.files[path] }
            player.most = math.max(player.most or 0, #parcels)
            return true
        end,
        receive_file = function(friend, path, size)
            for index, parcel in ipairs(parcels) do
                if parcel.to == id and parcel.from == friend then
                    table.remove(parcels, index)
                    if #parcel.data ~= size or player.full then return false end
                    player.files[path] = parcel.data
                    return true
                end
            end
        end,
        drop_files = function()
            for index = #parcels, 1, -1 do
                if parcels[index].to == id then table.remove(parcels, index) end
            end
        end,
        accept = function() end,
        -- What the other one sent meanwhile is lost with the connection.
        hang_up = function(friend)
            player.hung_up = friend
            for index = #mail, 1, -1 do
                if mail[index].to == id and mail[index].from == friend then table.remove(mail, index) end
            end
        end,
    }
    package.loaded["BDSM.launcher"] = { send = function(request, done)
        player.asked[#player.asked + 1] = request
        if player.refuse then return done(false, player.refuse) end
        if request.action == "pack-mod" then
            for number, part in ipairs(player.package) do player.files["run\\share\\" .. request.id .. "\\" .. number] = part end
            return done(true, ("%d 5000000 1"):format(#table.concat(player.package)))
        end
        done(true, request.id == "bees" and "Bees" or "Ants")
    end }
    package.loaded["BDSM.game"] = { restart = function(_, friend) player.restarted = friend or "nobody" end }
    require("BDSM.core").session = function() return player.session end
    player.core, player.installed = require("BDSM.core"), require("BDSM.installed")
    player.share, player.mismatch, player.matching = require("share"), require("mismatch"), require("BDSM.matching")
    player.mods, player.answers, player.downloads = require("mods"), require("answers"), require("downloads")
    player.serve = require("BDSM.page").serve
    player.state = {} -- of the menu
    player.share.start("run")
    -- Runs something as this player.
    function player.as(run, ...)
        shared, timers, loops = player.shared, player.timers, player.loops
        player.installed.tell(player.session)
        return run(...)
    end
    function player.step()
        player.as(function()
            local waiting = player.timers
            player.timers = {}
            timers = player.timers
            for _, run in ipairs(waiting) do run() end
            for _, run in ipairs(player.loops) do run() end
            player.answers.step(player.session, player.state)
        end)
    end
    return player
end

local function mod(id, version, hash, status)
    return { id = id, name = id, version = version, hash = hash:rep(64), required = true, modes = {}, options = {},
        status = status or "on", running = (status or "on") == "on" }
end
local host = new_player("host", "Ann", { share_mods = true, mods = { mod("bees", "2.0", "b"), mod("ants", "1.0", "a") } })
local guest = new_player("guest", "Me", { mods = { mod("ants", "1.0", "c") }, backups = {} })
local hosting = true
host.share.is_open = function() return hosting end
host.share.find = function(id) return host.matching.needed(host.session, id) end
local sends = {}
host.share.sending = function(friend, item) sends[#sends + 1] = friend .. item.id end
guest.share.is_open = function() return false end
local PART = 256 * 1024
host.package = { ("a"):rep(PART), ("b"):rep(PART), ("c"):rep(PART), ("d"):rep(PART), "end" }

local function both(steps)
    for _ = 1, steps do
        host.step()
        guest.step()
    end
end

-- What the menu shows and does: the mod's page, or the warning in its place.
local wanted = host.matching.decode(host.matching.encode(host.session))
local state, message, number = {}, nil, 0
guest.as(function()
    guest.serve("p", { id = "online_play", options = {} }, function(page)
        if state.different then guest.mismatch.draw(page, state, function(text) message = text or message end) end
    end)
end)
local function done(text) message = text end
local function open() state.different = { friend = "host", name = "Ann", wanted = wanted } end
local drawing = 0
local function ask_page(row, action)
    number = number + 1
    guest.as(function()
        shared[guest.core.page_variable("p", "ask")] = guest.core.pack({ number = number, drawing = drawing, row = row, action = action })
        loops[#loops]()
        local answer = guest.core.unpack(shared[guest.core.page_variable("p", "answer")])
        same(answer.number, number)
        drawing = answer.drawing
        if row then message = answer.message or message end
    end)
end
local function rows()
    if guest.state.download then return guest.as(guest.downloads.rows, guest.session, guest.state) end
    ask_page()
    return guest.core.unpack(guest.shared[guest.core.page_variable("p", "answer")]).rows
end
local function find(label)
    for index, row in ipairs(rows()) do
        if (row.label or row.text or row.heading):find(label, 1, true) then return row, index end
    end
end
local function press(label)
    local row, index = find(label)
    if not row then error("no row " .. label, 2) end
    message = nil
    if type(row.press) == "function" then return guest.as(row.press, done) end
    ask_page(index, "press")
end
local function progress() return guest.core.unpack(guest.shared[guest.core.page_variable("p", "progress")]) end
open()

-- A missing mod: a warning first, then the download. It stays off.
assert(find("Not installed.") or find("not installed."))
press("Download from Ann")
assert(find("Asking Ann"))
both(3)
same(#parcels, 0) -- nothing before the player agrees
same(#sends, 0)
assert(find("WARNING"))
assert(find("Total download: 1.0 MB. Size on disk: 4.8 MB."))
assert(find("CONTAINS WINDOWS PROGRAMS"))
assert(find("read, change and delete any of your files"))
assert(find("stays off until you turn it on"))
press("Change nothing")
both(3)
same(find("WARNING"), nil)
press("Download from Ann")
both(3)
both(1000) -- the player may take their time
press("Trust Ann")
guest.step()
assert(find("Downloading bees"))
guest.step()
same(progress().text, "0% of 1.0 MB")
both(4)
assert(progress().part > 0.2)
both(20)
same(message, "Bees 2.0 is ready for the next start.")
for number, part in ipairs(host.package) do same(guest.files["run\\download\\" .. number], part) end
assert(host.most <= 2, host.most) -- not everything at once
local install = guest.asked[#guest.asked]
same(install.action .. install.id .. install.version .. install.hash, "install-modbees2.0" .. ("b"):rep(64))
same(install.size, 4 * PART + 3)
same(install.unpacked, 5000000)
same(install.programs, true)
same(sends[1], "guestbees")
same(host.hung_up, "guest")
press("Use from the next start")
both(3)
same(guest.asked[#guest.asked].enabled, true)

-- A mod with changed files: keep a backup, or not.
press("and back up yours")
both(3)
assert(find("moved to the mods-backup folder"))
assert(find("runs from the next start"))
press("Change nothing")
both(3)
press("and delete yours")
both(3)
assert(find("Your copies are deleted permanently: ants."))
press("Trust Ann")
both(20)
same(guest.asked[#guest.asked - 1].keep, false)
same(guest.asked[#guest.asked].action, "enable-mod") -- checks what the new copy needs
assert(find("Your mods match after a restart"))
press("Everything is ready")
same(guest.restarted, "host")
press("Return to the friends list")
same(state.different, nil)

-- The host uses the copy that comes with BDSM, so no download is needed.
guest.session.mods = { mod("ants", "1.0", "c"), mod("bees", "2.0", "b") }
guest.session.mods[1].original, guest.session.mods[1].original_version = ("a"):rep(64), "1.0"
open()
press("Use the version included with BDSM")
both(3)
same(guest.asked[#guest.asked - 1].action, "restore-original")
assert(find("Your mods match after a restart"))

-- An older copy comes back.
guest.session.backups = { { id = "ants", number = 1, name = "Ants", version = "0.9", hash = ("c"):rep(64) } }
guest.as(guest.mods.restore_backup, guest.session, 1, done)
same(#guest.session.backups, 0)
assert(find("the host has version 1.0, you have 0.9") or find("The host has version 1.0, you have 0.9"))

-- Everything at once: one download that is missing, one that differs, one to turn on,
-- one to turn off, and one that comes with BDSM. One warning, then restart and join.
host.session.mods = { mod("bees", "2.0", "b"), mod("ants", "1.0", "a"), mod("cats", "1.0", "d"), mod("dogs", "1.0", "e") }
wanted = host.matching.decode(host.matching.encode(host.session))
local function start_all()
    guest.session.mods = { mod("ants", "1.0", "c", "new"), mod("cats", "1.0", "d", "off"), mod("dogs", "1.0", "f"), mod("eels", "1", "9") }
    guest.session.mods[3].original, guest.session.mods[3].original_version = ("e"):rep(64), "1.0"
    open()
    guest.asked, guest.restarted, host.hung_up = {}, nil, nil
    press("Match the host's mods")
    both(6)
end
start_all()
assert(find("WARNING"))
assert(find("Total download: 2.0 MB. Size on disk: 9.5 MB."))
assert(find("In ants, bees: CONTAINS WINDOWS PROGRAMS"))
assert(find("downloaded mods are turned on"))
assert(find("Turned on: cats."))
assert(find("Turned off: eels."))
assert(find("Restored to the version included with BDSM, with your copy moved to mods-backup: dogs."))
same(#guest.asked, 0)
same(host.hung_up, nil)
press("Change nothing")
both(3)
same(host.hung_up, "guest")
same(#guest.asked, 0)
start_all()
press("Trust Ann and apply all changes")
both(60)
same(guest.restarted, "host")
local did = {}
for _, request in ipairs(guest.asked) do
    if request.action ~= "prepare-download" then
        did[#did + 1] = request.action .. " " .. request.id .. " " .. tostring(request.enabled or request.keep)
    end
end
same(table.concat(did, ","), "install-mod ants true,enable-mod ants true,install-mod bees true,enable-mod bees true,"
    -- Dogs was on already, so the menu checks what the restored copy needs too.
    .. "restore-original dogs nil,enable-mod dogs true,enable-mod dogs true,enable-mod cats true,enable-mod eels nil")
same(guest.session.mods[4].status, "off")
assert(find("Your mods match after a restart"))
press("Everything is ready")
same(guest.restarted, "host")

-- A mod that can't run doesn't lead to a restart that changes nothing.
start_all()
guest.session.mods[2].needs = { "lib" }
press("Trust Ann and apply all changes")
both(60)
same(guest.restarted, nil)
assert(message:find("cats can't run. Requires lib (not installed)", 1, true), message)
assert(find("Turned on, but can't run. Requires lib (not installed)."))
same(find("Your mods match after a restart"), nil)

-- Nothing is installed that the player didn't agree to.
do
    local answer
    guest.asked = {}
    guest.as(function()
        guest.core.set(guest.core.ask_variable(1000), guest.core.pack({ action = "install-mod", details = { hash = ("b"):rep(64) } }))
        guest.core.append(guest.core.ASKS, "1000")
        guest.answers.step(guest.session, guest.state)
        answer = guest.core.unpack(guest.core.take(guest.core.answer_variable(1000)))
    end)
    same(answer.ok, false)
    same(#guest.asked, 0)
end

-- The host's copy changes after the player agreed: nothing is installed.
start_all()
local package = host.package
host.package = { "small" }
press("Trust Ann and apply all changes")
both(20)
host.package = package
assert(message:find("has changed"), message)
same(#guest.asked, 0)
same(guest.restarted, nil)
start_all()
press("Trust Ann and apply all changes")
both(3)
press("Stop the download")
assert(message:find("Download cancelled"), message)
same(guest.restarted, nil)
both(5)
guest.session.mods = { mod("ants", "1.0", "c") }

-- What can go wrong.
local result
local function get(change)
    result, mail = nil, {}
    local item = { version = "2.0", hash = ("b"):rep(8) }
    if change then change(item) end
    parcels = {}
    guest.share.ask("host", "bees", item, {
        offered = function() guest.share.agree() end, progress = function() end,
        done = function(ok, text) result = tostring(ok) .. " " .. tostring(text) end,
    })
end
local function fails(part)
    if not (result or ""):find("false .*" .. part) then error(("%s, wanted: %s"):format(tostring(result), part), 2) end
end
get(function(item) item.hash = "ffffffff" end)
both(5)
fails("no longer uses this version")
host.refuse = "it has program libraries"
get()
both(5)
fails("can't be sent")
host.refuse = nil
hosting = false -- or downloads are turned off
get()
both(500)
fails("did not respond")
hosting = true
strangers.guest = true
local before = #sends
get()
both(500)
fails("did not respond")
same(#sends, before)
strangers = { host = true }
get()
fails("only be downloaded from Steam friends")
strangers = {}
guest.offline = true
get()
fails("could not connect")
guest.offline = false
get()
guest.share.cancel()
fails("Cancelled")
both(5)

get()
both(20)
assert(result:find("^true"), result)
guest.full = true
get()
both(20)
fails("free disk space")
guest.full = false
-- Steam takes no more for a while, and then the connection is gone.
host.busy = true
get()
both(100)
same(result, nil)
host.busy = false
both(20)
assert(result:find("^true"), result)
host.busy = true
get()
both(1300)
fails("did not respond")
host.busy = false
both(5)

-- Cancelled halfway: parts that still arrive don't end up in the next download.
get()
while #parcels == 0 do
    guest.step()
    host.step()
end
guest.share.cancel()
local late = parcels
get()
parcels = late
both(30)
assert(result:find("^true"), result)
for number, part in ipairs(host.package) do same(guest.files["run\\download\\" .. number], part) end
-- A part that can't be read ends only this download, with an answer.
get()
both(2)
host.files["run\\share\\bees\\4"] = nil
both(30)
fails("can't be sent")
both(5)

-- A mod that older versions of BDSM can't read is only packed for guests who saw the protocol
-- that it needs. Both forms of the question work for all other mods.
do
    local function packed()
        local count = 0
        for _, request in ipairs(host.asked) do
            if request.action == "pack-mod" then count = count + 1 end
        end
        return count
    end
    local bees = host.session.mods[1]
    local function asks(protocol, needs)
        bees.protocol, host.asked, mail, parcels, result = needs, {}, {}, {}, nil
        guest.share.ask("host", "bees", { version = "2.0", hash = ("b"):rep(8) }, {
            protocol = protocol, offered = function() guest.share.agree() end, progress = function() end,
            done = function(ok, text) result = tostring(ok) .. " " .. tostring(text) end,
        })
        return mail[1].text
    end
    for _, old in ipairs({ 3, false }) do
        same(asks(old or nil, 4), "G2 bees bbbbbbbb") -- as 9.4.1-beta.1 asks
        both(5)
        fails("Join again")
        same(packed(), 0)
        same(#parcels, 0)
    end
    for _, case in ipairs({ { 4, 4, "G3 4 bees bbbbbbbb" }, { 4, 3, "G3 4 bees bbbbbbbb" }, { 3, 3, "G2 bees bbbbbbbb" } }) do
        same(asks(case[1], case[2]), case[3])
        both(30)
        assert(result:find("^true"), result)
        same(packed(), 1)
    end
    bees.protocol = nil

    -- The page passes on what the host announced: for one mod, and for all at once.
    local asked = {}
    local real_ask = guest.share.ask
    guest.share.ask = function(friend, id, item, job)
        asked[#asked + 1] = job.protocol
        return real_ask(friend, id, item, job)
    end
    guest.session.mods = {}
    host.session.mods = { bees }
    wanted = host.matching.decode(host.matching.encode(host.session))
    open()
    state.different.protocol = 4
    mail, parcels = {}, {}
    press("Download from Ann")
    both(3)
    press("Change nothing")
    both(3)
    press("Match the host's mods")
    both(6)
    press("Trust Ann and apply all changes")
    both(60)
    same(table.concat(asked, ","), "4,4,4")
    same(guest.restarted, "host")
    guest.share.ask = real_ask
end

-- A host that doesn't keep to the rules.
local function lies(...)
    get()
    mail = {}
    for _, text in ipairs({ ... }) do mail[#mail + 1] = { from = "host", to = "guest", text = text } end
    guest.step()
end
local hash = ("b"):rep(64)
for _, offer in ipairs({ "S2 0 5 1 2.0 " .. hash, "S2 10 5 1 2.0 " .. ("c"):rep(64), "S2 10 5 1 3.0 " .. hash,
    "S2 10 5 1 2.0 bbbbbbbbb", "S2 10 5 2 2.0 " .. hash, "S2 nonsense" }) do
    lies(offer)
    fails("doesn't match")
end
lies("N nonsense")
fails("can't send this mod")
get()
mail = { { from = "other", to = "guest", text = "N gone" } }
guest.step()
same(result, nil) -- others can't interfere
mail = { { from = "host", to = "guest", text = "S2 9 5 1 2.0 " .. hash } }
guest.step()
mail, parcels = {}, { { from = "other", to = "guest", data = ("x"):rep(9) }, { from = "host", to = "guest", data = "x" } }
guest.step()
fails("art of the download was invalid")
get()
guest.share.cancel()

for _, line in ipairs(log) do assert(not line:find("attempt to", 1, true), line) end
real_print("share: ok")

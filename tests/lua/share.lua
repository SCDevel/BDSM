-- Two players with stand-ins for Steam and BDSM.exe: one hosts, the other gets the
-- host's mods. Run from the repository: lua tests/lua/share.lua
package.path = "lua/BDSM/Scripts/?.lua;lua/shared/?/?.lua;" .. package.path

local function same(got, wanted)
    if got ~= wanted then error(("got %s, wanted %s"):format(tostring(got), tostring(wanted)), 2) end
end
local real_print, log = print, {}
function print(text) log[#log + 1] = text end
os.getenv = function() return "run" end
ModRef = { SetSharedVariable = function() end }

-- Each player has their own copy of BDSM's modules, and files.
local mail, parcels, strangers = {}, {}, {}
local function new_player(id, name, session)
    local player = { id = id, name = name, session = session, files = {}, asked = {} }
    for _, module in ipairs({ "share", "mismatch", "presence", "mods" }) do package.loaded[module] = nil end
    package.loaded.BDSM = { variable = function() return "x" end }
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
        hang_up = function(friend) player.hung_up = friend end,
    }
    package.loaded.launcher = { send = function(request, done)
        player.asked[#player.asked + 1] = request
        if player.refuse then return done(false, player.refuse) end
        if request.action == "pack-mod" then
            for number, part in ipairs(player.package) do player.files["run\\share\\" .. request.id .. "\\" .. number] = part end
            return done(true, ("%d 5000000 1"):format(#table.concat(player.package)))
        end
        done(true, request.id == "bees" and "Bees" or "Ants")
    end }
    player.share, player.mismatch, player.presence = require("share"), require("mismatch"), require("presence")
    player.share.start("run")
    function player.step()
        player.share.step()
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
host.share.find = function(id) return host.presence.needed(host.session, id) end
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

-- What the page shows and does.
local wanted = host.presence.decode_mods(host.presence.encode_mods(host.session))
local state, message, restarted = {}, nil, 0
local function done(text) message = text end
guest.mismatch.open(state, { friend = "host", name = "Ann", wanted = wanted })
same(state.open_page, "FRIENDS")
local function rows() return guest.mismatch.rows(guest.session, state, function() restarted = restarted + 1 end) end
local function find(label)
    for _, row in ipairs(rows()) do
        if (row.label or row.text or row.heading):find(label, 1, true) then return row end
    end
end
local function press(label)
    local row = find(label)
    if not row then error("no row " .. label, 2) end
    message = nil
    row.press(done)
end

-- A missing mod: a warning first, then the download. It stays off.
assert(find("you don't have this mod") or find("You don't have this mod"))
press("Get it from Ann")
assert(find("Asking Ann"))
both(3)
same(#parcels, 0) -- nothing before the player agrees
same(#sends, 0)
assert(find("WARNING"))
assert(find("Download: 1.0 MB. On your disk: 4.8 MB."))
assert(find("CONTAINS WINDOWS PROGRAMS"))
assert(find("read, change and delete any of your files"))
assert(find("stays off until you turn it on"))
press("Change nothing")
both(3)
same(find("WARNING"), nil)
press("Get it from Ann")
both(3)
both(1000) -- the player may take their time
press("I trust Ann")
assert(find("Downloading..."))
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
press("Use it from the next start")
same(guest.asked[#guest.asked].enabled, true)

-- A mod with changed files: keep a backup, or not.
press("keep yours as a backup")
both(3)
assert(find("moved to the mods-backup folder"))
assert(find("runs from the next start"))
press("Change nothing")
both(3)
press("delete yours")
both(3)
assert(find("YOUR OWN COPY IS DELETED"))
press("I trust Ann")
both(20)
same(guest.asked[#guest.asked].keep, false)
assert(find("Your mods match after a restart"))
press("Everything is ready")
same(restarted, 1)
press("Back to the friends list")
same(state.different, nil)

-- The host uses the copy that comes with BDSM, so no download is needed.
guest.session.mods = { mod("ants", "1.0", "c"), mod("bees", "2.0", "b") }
guest.session.mods[1].original, guest.session.mods[1].original_version = ("a"):rep(64), "1.0"
guest.mismatch.open(state, { friend = "host", name = "Ann", wanted = wanted })
press("Use the copy that comes with BDSM")
same(guest.asked[#guest.asked].action, "restore-original")
assert(find("Your mods match after a restart"))

-- An older copy comes back.
guest.session.backups = { { id = "ants", number = 1, name = "Ants", version = "0.9", hash = ("c"):rep(64) } }
guest.mismatch.restore_backup(guest.session, 1, done)
same(#guest.session.backups, 0)
assert(find("the host has version 1.0, you have 0.9") or find("The host has version 1.0, you have 0.9"))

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
fails("doesn't use this copy")
host.refuse = "it has program libraries"
get()
both(5)
fails("can't be sent")
host.refuse = nil
hosting = false -- or downloads are turned off
get()
both(500)
fails("didn't answer")
hosting = true
strangers.guest = true
get()
both(500)
fails("didn't answer")
same(#host.asked > 0 and sends[3], nil)
strangers = { host = true }
get()
fails("only be downloaded from Steam friends")
strangers = {}
guest.offline = true
get()
fails("could not reach")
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
fails("enough free space")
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
fails("didn't answer")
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
    fails("something else")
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
fails("part of the download was wrong")
get()
guest.share.cancel()

for _, line in ipairs(log) do assert(not line:find("attempt to", 1, true), line) end
real_print("share: ok")

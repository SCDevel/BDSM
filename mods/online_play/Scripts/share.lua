-- Sends mods to Steam friends who want to join, and gets them from a host.
--
-- Messages on the first channel are short texts:
--   guest: "G2 <mod> <hash>"    asks what a mod is like
--          "G3 <protocol> <mod> <hash>"
--                               the same, if the host announced a protocol above OLD, which
--                               this guest can use too
--          "Y"                  the player agreed, so the parts can follow
--          "A <number>"         this part is saved
--          "C"                  finished, or not interested any more
--   host:  "W"                  still packing
--          "S2 <size> <unpacked> <programs: 0 or 1> <version> <hash>"
--          "N <reason>"         no
-- The second channel only has the parts, in order. Steam keeps messages complete.
-- Parts go directly between files and Steam, because Lua is slow with that many
-- bytes. BDSM.exe packs the host's files, and checks what arrived.

local core = require("BDSM.core")
local launcher = require("BDSM.launcher")
local steam = require("steam")

local share = {}

local STEP = 50 -- milliseconds
local PART = 256 * 1024 -- bytes, the same as in src/share.rs
local AHEAD = 2 -- parts on their way at the same time
local AT_ONCE = 8 -- messages per step
local OLD = 3 -- the protocol of guests that ask with G2, see presence.lua
-- How many steps to wait before giving up.
local QUIET = 400 -- for the first answer
local SLOW = 1200 -- for the next part, or for Steam to take one
local THINKING = 12000 -- while the player decides
local WORKING = 100 -- steps between two signs of life while packing
local PACK_ATTEMPTS = 6000

local REASONS = {
    gone = "The host no longer uses this version of the mod. Join again.",
    files = "The host's copy can't be sent. Its files changed while the game was running, or have unsupported names.",
}
local NO_ANSWER = "The host did not respond. Mod sync may be off, or the game closed."

-- Set by hosting.lua: returns the mod that a friend may have, and gets told about it.
share.find = function() end
share.sending = function() end
-- Whether friends can ask at all right now.
share.is_open = function() return false end

local folder -- where BDSM.exe and the game exchange files
local uploads = {} -- by the friend's ID
local download

local function log(text) print("[BDSM] share: " .. text .. "\n") end

local function parts_in(size) return math.ceil(size / PART) end

local function part_size(size, number) return math.min(PART, size - (number - 1) * PART) end

-- For the host ----------------------------------------------------------------

local function refuse(friend, reason)
    uploads[friend] = nil
    steam.send(friend, "N " .. reason)
end

local function asked(friend, text)
    if uploads[friend] and not uploads[friend].size then return end -- still packing
    local protocol, id, hash = text:match("^G3 (%d%d?%d?) ([%w_-]+) (%x+)$")
    if not id then
        protocol, id, hash = OLD, text:match("^G2 ([%w_-]+) (%x+)$")
    end
    local mod = id and share.find(id)
    if not mod or #hash < 8 or mod.hash:sub(1, #hash) ~= hash then return refuse(friend, "gone") end
    -- The guest didn't see the protocol that this mod needs, and may be unable to install it.
    -- Joining again tells what to do; older versions of BDSM only know this reason.
    if (mod.protocol or OLD) > tonumber(protocol) then
        log("not sending " .. id .. ": the guest has to join again, or needs a newer version of BDSM")
        return refuse(friend, "gone")
    end
    local upload = { mod = mod, quiet = 0, sent = 0, saved = 0 }
    uploads[friend] = upload
    launcher.send({ action = "pack-mod", id = id }, function(ok, message)
        if uploads[friend] ~= upload then return end
        local size, unpacked, programs = message:match("^(%d+) (%d+) ([01])$")
        if not ok or not size then
            log("could not send " .. id .. ": " .. tostring(message))
            return refuse(friend, "files")
        end
        upload.size, upload.quiet = math.tointeger(tonumber(size)), 0
        steam.send(friend, ("S2 %s %s %s %s %s"):format(size, unpacked, programs, mod.version, mod.hash))
    end, PACK_ATTEMPTS)
end

local function send_parts(friend, upload)
    if not upload.size then
        upload.waited = (upload.waited or 0) + 1
        if upload.waited % WORKING == 0 then steam.send(friend, "W") end
        return
    end
    upload.quiet = upload.quiet + 1
    if upload.agreed and upload.sent < parts_in(upload.size) and upload.sent < upload.saved + AHEAD then
        local number = upload.sent + 1
        local path = folder .. "\\share\\" .. upload.mod.id .. "\\" .. number
        -- Steam refuses it while too much is waiting; then the next step tries again.
        if steam.send_file(friend, path, part_size(upload.size, number)) then
            upload.sent, upload.quiet = number, 0
        end
    end
    if upload.quiet > (upload.agreed and SLOW or THINKING) then
        log("a friend stopped answering")
        uploads[friend] = nil
    end
end

local function from_guest(friend, text)
    local upload = uploads[friend]
    if text:sub(1, 1) == "G" then return asked(friend, text) end
    if text == "C" then
        uploads[friend] = nil
        return steam.hang_up(friend)
    end
    if not upload or not upload.size then return end
    if text == "Y" and not upload.agreed then
        upload.agreed, upload.quiet = true, 0
        log(("sending %s %s, %d bytes"):format(upload.mod.id, upload.mod.version, upload.size))
        share.sending(friend, upload.mod)
    end
    local saved = math.tointeger(tonumber(text:match("^A (%d+)$")))
    if saved and saved > upload.saved and saved <= upload.sent then upload.saved, upload.quiet = saved, 0 end
end

-- For the guest ---------------------------------------------------------------

local function finish(ok, message)
    local job = download
    download = nil
    if not ok then log("download failed: " .. message) end
    -- Steam would also drop the next question that follows this.
    if not (ok and job.more) then pcall(steam.send, job.friend, "C") end
    job.done(ok, message)
end

local function from_host(text)
    local job = download
    job.quiet = 0
    local reason = text:match("^N (%l+)$")
    if reason then return finish(false, REASONS[reason] or "The host can't send this mod.") end
    if text:sub(1, 1) ~= "S" or job.offer then return end
    local size, unpacked, programs, version, hash = text:match("^S2 (%d+) (%d+) ([01]) (%S+) (%x+)$")
    size, unpacked = math.tointeger(tonumber(size)), math.tointeger(tonumber(unpacked))
    if not size or not unpacked or size < 1 or version ~= job.version or #hash ~= 64
        or hash:sub(1, #job.wanted) ~= job.wanted then
        return finish(false, "The offered mod doesn't match the one the host uses.")
    end
    job.offer = { size = size, unpacked = unpacked, programs = programs == "1", hash = hash }
    job.offered(job.offer)
end

local function receive_parts()
    local job = download
    for _ = 1, AHEAD do
        local number = job.saved + 1
        local result = steam.receive_file(job.friend, folder .. "\\download\\" .. number,
            part_size(job.offer.size, number))
        if result == nil then return end
        if not result then
            return finish(false, "Part of the download was invalid or could not be saved. Check the free disk space.")
        end
        job.saved, job.quiet = number, 0
        if number == parts_in(job.offer.size) then
            log(("got %s %s, %d bytes"):format(job.id, job.version, job.offer.size))
            return finish(true, job.offer)
        end
        steam.send(job.friend, "A " .. number)
        job.progress(math.min(job.offer.size, number * PART))
    end
end

-- Both ------------------------------------------------------------------------

local function receive()
    for _ = 1, AT_ONCE do
        local friend, text = steam.receive()
        if not friend then return end
        if download and friend == download.friend and text:find("^[WSN]") then
            from_host(text)
        elseif text:find("^[GYAC]") and share.is_open() and steam.is_friend(friend) then
            from_guest(friend, text)
        end
    end
end

-- Call regularly.
function share.step()
    if next(uploads) and not share.is_open() then uploads = {} end
    if not download and not share.is_open() then return end
    receive()
    for friend, upload in pairs(uploads) do
        local ok, problem = pcall(send_parts, friend, upload)
        if not ok then
            log("could not send " .. upload.mod.id .. ": " .. tostring(problem))
            refuse(friend, "files")
        end
    end
    if not download then return end
    -- Parts of a cancelled download can still arrive.
    if not download.agreed then steam.drop_files() end
    if download.offer and not download.agreed then return end
    download.quiet = download.quiet + 1
    if download.agreed then receive_parts() end
    if download and download.quiet > (download.agreed and SLOW or QUIET) then finish(false, NO_ANSWER) end
end

-- A friend's computer wants to talk. Everyone else is ignored.
function share.contacted(friend)
    if not share.is_open() or not steam.is_friend(friend) then return end
    steam.accept(friend)
end

-- Asks the friend who hosts about a mod. `wanted`: its version and the start of
-- its hash. `job.protocol`: what the host announced, if known. Calls `job.offered(offer)`
-- with the `size`, the `unpacked` size, whether it has `programs`, and the whole `hash`.
-- With `job.more`, another question follows, so the host is not told that this was all.
-- After `share.agree`, calls
-- `job.progress(bytes)`, and at the end `job.done(ok, message)`, with the offer if it
-- worked.
function share.ask(friend, id, wanted, job)
    if download then return job.done(false, "Another download is in progress.") end
    if not steam.is_friend(friend) then return job.done(false, "Mods can only be downloaded from Steam friends.") end
    job.friend, job.id, job.version, job.wanted = friend, id, wanted.version, wanted.hash
    job.quiet, job.saved = 0, 0
    download = job
    local protocol = job.protocol or OLD
    local form = protocol > OLD and "G3 " .. protocol or "G2"
    if not steam.send(friend, ("%s %s %s"):format(form, id, wanted.hash)) then
        finish(false, "Steam could not connect to the host. Try again.")
    end
end

-- The player saw the offer and the warning, and wants the mod.
function share.agree()
    local job = download
    if not job or not job.offer or job.agreed then return end
    launcher.send({ action = "prepare-download" }, function(ok, message)
        if download ~= job then return end
        if not ok then return finish(false, message) end
        steam.drop_files()
        job.agreed, job.quiet = true, 0
        steam.send(job.friend, "Y")
    end)
end

-- Forgets the offer, to ask for the next one.
function share.put_back() download = nil end

-- Tells the host that no more questions follow.
function share.bye(friend) pcall(steam.send, friend, "C") end

function share.cancel(reason)
    if download then finish(false, reason or "Cancelled. Nothing was changed.") end
end

function share.start(run_dir)
    folder = run_dir
    LoopInGameThreadWithDelay(STEP, core.repeated("sharing mods", share.step))
end

return share

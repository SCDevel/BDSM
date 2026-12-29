-- The FRIENDS page: Steam friends who are online, joining and inviting them.

local hosting = require("hosting")
local mismatch = require("mismatch")
local presence = require("presence")
local session = require("session")
local steam = require("steam")

local friends_page = {}

local AGE = 5 -- seconds

local state = hosting.state
local friends, asked_at

-- Whether joining this friend works, in a few words.
local function mods_of(friend)
    local problem, different = presence.problem(session, friend.game, friend.mods)
    if not problem then return "Your mods match." end
    if not different then return problem end
    local names = {}
    for index, item in ipairs(different) do names[index] = item.name end
    return "Your mods don't match: " .. table.concat(names, ", ") .. ". Press JOIN for options."
end

local function add_friend(page, friend, actions, later)
    if friend.game then
        local map = friend.game.map or ""
        page:button(friend.name, "JOIN", later(function(say)
            state.notice = nil
            actions.join_friend(friend.id, say, say)
        end), map == "Lobby" and "IN A PARTY" or "HOSTING " .. map)
        page:text(mods_of(friend), true)
    elseif state.published then
        page:button(friend.name, "INVITE", function()
            return steam.invite(friend.id) and "Invited " .. friend.name .. "."
                or "The invite to " .. friend.name .. " could not be sent. Try again."
        end)
    else
        page:value(friend.name)
    end
end

-- `actions` and `later` are as in play_page.lua. `redraw(message)` draws the page again.
function friends_page.draw(page, actions, later, redraw)
    if state.different then return mismatch.draw(page, state, redraw) end
    local asked, available = pcall(steam.available)
    if not asked or not available then
        return page:text("Steam is not signed in. Restart Steam and the game to use this page.")
    end
    -- Asking Steam for every friend is slow, so not on every redraw.
    if not friends or os.time() - asked_at >= AGE then
        local ok, found = pcall(steam.friends)
        if not ok then
            print("[online_play] steam: " .. tostring(found) .. "\n")
            return page:text("The Steam friends list is unavailable. Reopen this page to try again.")
        end
        friends, asked_at = found, os.time()
    end
    page:button("Friends online: " .. #friends, "REFRESH", function() friends = nil end)
    page:text(state.published and "Players must start Bodycam through BDSM before accepting an invite."
        or "To invite players, open a party or host a game on the PLAY page with the STEAM connection.", true)
    if state.notice then page:text(state.notice) end
    for _, friend in ipairs(friends) do add_friend(page, friend, actions, later) end
end

return friends_page

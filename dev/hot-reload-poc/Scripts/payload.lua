-- The part that can be replaced while the game runs: edit it, then use `bdsm hotreload`.
--
-- It returns exactly these three fields. The functions turn a number into a text of up to
-- 200 bytes, and do nothing else: they are also called once to check a new version, and
-- anything kept in here is lost with the next one. `count` tells how often the command or
-- key called a payload since the game started. candidate.lua lists what else is available.

return {
    version = "1",
    ping = function(count) return "pong " .. count end,
    key = function(count) return "key press " .. count end,
}

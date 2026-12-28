-- When mystery boxes refill, by the name of the choice in mod.toml.
local boxes = {}

-- `rounds`: refill in every so many rounds. `timer`: keep the game's own timer.
boxes.styles = {
    ["every round"] = { rounds = 1 },
    ["every round + timer"] = { rounds = 1, timer = true },
    ["every 2 rounds"] = { rounds = 2 },
    ["every 3 rounds"] = { rounds = 3 },
    ["every 5 rounds"] = { rounds = 5 },
    ["only once"] = {},
    ["game default"] = { timer = true },
}

-- Whether boxes refill when round `now` starts. They are full in round 1, so
-- "every 3 rounds" means rounds 4, 7, 10 and so on.
function boxes.refill(style, now)
    return style.rounds ~= nil and now > 1 and (now - 1) % style.rounds == 0
end

return boxes

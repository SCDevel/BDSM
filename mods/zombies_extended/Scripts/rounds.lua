-- How many magazines a gun gets, and how spare rounds are spread over them.
local rounds = {}

-- Number of magazines for a gun, the loaded one included.
function rounds.magazines(options, starting)
    if starting then return math.floor(options.starting_magazines) end
    local low, high = math.floor(options.min_magazines), math.floor(options.max_magazines)
    if low > high then low, high = high, low end
    return math.random(low, high)
end

-- Rounds besides the loaded magazine, for `count` magazines of `size` and `more`
-- times as many rounds as usual.
function rounds.spare(count, size, more) return math.max(0, math.floor(count * size * more + 0.5) - size) end

-- Spreads spare rounds over full magazines; what is left goes into the last one.
function rounds.pack(spare, size)
    local list = {}
    if size < 1 then return list end
    while spare > 0 do
        list[#list + 1] = math.min(spare, size)
        spare = spare - size
    end
    return list
end

return rounds

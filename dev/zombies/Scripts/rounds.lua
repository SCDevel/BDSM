-- How many rounds a gun gets, and how they are spread over magazines.
local rounds = {}

-- Total for a gun, the loaded magazine included.
function rounds.total(options, starting)
    if starting then return math.floor(options.starting_rounds) end
    local low, high = math.floor(options.min_rounds), math.floor(options.max_rounds)
    if low > high then low, high = high, low end
    return math.random(low, high)
end

-- Magazines to carry besides the loaded one: full ones, then the rest.
function rounds.magazines(total, loaded, size)
    local spare, list = total - loaded, {}
    if size < 1 then return list end
    while spare > 0 do
        list[#list + 1] = math.min(spare, size)
        spare = spare - size
    end
    return list
end

return rounds

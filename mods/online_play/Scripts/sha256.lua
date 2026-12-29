-- SHA-256 as in FIPS 180-4. Lua has none, and a password must not be sent as it is.

-- The first 32 bits of the fractional parts of roots of the first primes: cube roots
-- for `K`, square roots for `START`.
local K, START = {}, {}
do
    local function fraction(number, root)
        -- Bit by bit. A number in Lua has enough digits for this.
        local low = 0
        for bit = 36, 0, -1 do
            local try = low + (1 << bit)
            local value = try / 2 ^ 32
            if (root == 2 and value * value or value * value * value) <= number then low = try end
        end
        return low & 0xFFFFFFFF
    end
    local number = 2
    while #K < 64 do
        local prime = true
        for divisor = 2, math.floor(number ^ 0.5) do
            if number % divisor == 0 then prime = false break end
        end
        if prime then
            K[#K + 1] = fraction(number, 3)
            if #START < 8 then START[#START + 1] = fraction(number, 2) end
        end
        number = number + 1
    end
end

local function rotate(word, bits) return ((word >> bits) | (word << (32 - bits))) & 0xFFFFFFFF end

-- Returns the hash of a text as 64 hexadecimal digits.
return function(text)
    local padded = text .. "\x80" .. ("\0"):rep((55 - #text) % 64) .. (">I8"):pack(#text * 8)
    local hash = { table.unpack(START) }
    for block = 1, #padded, 64 do
        local words = { (">" .. ("I4"):rep(16)):unpack(padded, block) }
        for i = 17, 64 do
            local a, b = words[i - 15], words[i - 2]
            words[i] = (words[i - 16] + (rotate(a, 7) ~ rotate(a, 18) ~ (a >> 3)) + words[i - 7]
                + (rotate(b, 17) ~ rotate(b, 19) ~ (b >> 10))) & 0xFFFFFFFF
        end
        local a, b, c, d, e, f, g, h = table.unpack(hash)
        for i = 1, 64 do
            local one = h + (rotate(e, 6) ~ rotate(e, 11) ~ rotate(e, 25)) + ((e & f) ~ (~e & g)) + K[i] + words[i]
            local two = (rotate(a, 2) ~ rotate(a, 13) ~ rotate(a, 22)) + ((a & b) ~ (a & c) ~ (b & c))
            h, g, f, e, d, c, b, a = g, f, e, (d + one) & 0xFFFFFFFF, c, b, a, (one + two) & 0xFFFFFFFF
        end
        for i, word in ipairs({ a, b, c, d, e, f, g, h }) do hash[i] = (hash[i] + word) & 0xFFFFFFFF end
    end
    return (("%08x"):rep(8)):format(table.unpack(hash))
end

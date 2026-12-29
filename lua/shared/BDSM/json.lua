-- Reads JSON. Not for mods: this can change in any version.

local json = {}

local DEEPEST = 100
local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local WORDS = { ["true"] = true, ["false"] = false }

local function fail(at) error("not valid JSON at byte " .. at, 0) end

local function skip(text, at) return text:find("[^ \t\r\n]", at) or #text + 1 end

local function read_string(text, at)
    local parts, from = {}, at + 1
    while true do
        local stop = text:find('["\\]', from) or fail(at)
        parts[#parts + 1] = text:sub(from, stop - 1)
        if text:byte(stop) == 34 then return table.concat(parts), stop + 1 end
        local kind = text:sub(stop + 1, stop + 1)
        from = stop + 2
        if kind == "u" then
            local code = tonumber(text:match("^%x%x%x%x", from) or fail(stop), 16)
            from = from + 4
            -- Two halves of one character.
            local low = code >= 0xD800 and code < 0xDC00 and text:match("^\\u([dD][c-fC-F]%x%x)", from)
            if low then
                code = 0x10000 + (code - 0xD800) * 0x400 + tonumber(low, 16) - 0xDC00
                from = from + 6
            end
            parts[#parts + 1] = utf8.char(code)
        else
            parts[#parts + 1] = ESCAPES[kind] or fail(stop)
        end
    end
end

local read

-- Reads what stands between two brackets, separated by commas.
local function read_list(text, at, close, item)
    at = skip(text, at + 1)
    if text:sub(at, at) == close then return at + 1 end
    while true do
        at = skip(text, item(at))
        local mark = text:sub(at, at)
        if mark == close then return at + 1 end
        if mark ~= "," then fail(at) end
        at = skip(text, at + 1)
    end
end

function read(text, at, depth)
    at = skip(text, at)
    if depth > DEEPEST then fail(at) end
    local first = text:sub(at, at)
    if first == '"' then return read_string(text, at) end
    local result = {}
    if first == "[" then
        return result, read_list(text, at, "]", function(from)
            local value, stop = read(text, from, depth + 1)
            result[#result + 1] = value
            return stop
        end)
    elseif first == "{" then
        return result, read_list(text, at, "}", function(from)
            if text:sub(from, from) ~= '"' then fail(from) end
            local key, colon = read_string(text, from)
            colon = skip(text, colon)
            if text:sub(colon, colon) ~= ":" then fail(colon) end
            local value, stop = read(text, colon + 1, depth + 1)
            result[key] = value
            return stop
        end)
    end
    local word = text:match("^%a+", at)
    if word == "null" then return nil, at + 4 end
    if WORDS[word] ~= nil then return WORDS[word], at + #word end
    local number = text:match("^-?%d[%d.eE+-]*", at)
    return tonumber(number) or fail(at), at + #(number or "")
end

---@param text string
---@return any value null becomes nil, also in lists
function json.read(text)
    local value, at = read(text, 1, 0)
    if skip(text, at) <= #text then fail(at) end
    return value
end

return json

-- Keys and mouse buttons: names, binding, and asking the player to press one.
--
-- Names are those of UE4SS's `Key` table. UE4SS can't remove a binding, so each
-- key is bound at most once and passed on to whoever wants it now.

local shared = require("BDSM.keys")

local keys = {}

local CANCEL = "ESCAPE"
local CAPTURE_LIMIT = 10000 -- milliseconds
-- How long Ctrl, Shift or Alt wait for a second key before they count alone.
local HOLD_LIMIT = 1500 -- milliseconds
-- A click with the left mouse button only counts after this, because it may turn
-- out to be on the button that cancels.
local CLICK_LIMIT = 500 -- milliseconds
-- The click on SET itself may be reported a little late.
local CLICK_BEGAN_WITHIN = 0.25 -- seconds

local LABELS = {
    LEFT_MOUSE_BUTTON = "LEFT MOUSE", RIGHT_MOUSE_BUTTON = "RIGHT MOUSE", MIDDLE_MOUSE_BUTTON = "MIDDLE MOUSE",
    XBUTTON_ONE = "MOUSE 4", XBUTTON_TWO = "MOUSE 5", RETURN = "ENTER", INS = "INSERT", DEL = "DELETE",
    ZERO = "0", ONE = "1", TWO = "2", THREE = "3", FOUR = "4",
    FIVE = "5", SIX = "6", SEVEN = "7", EIGHT = "8", NINE = "9",
    -- As printed on a US keyboard.
    OEM_ONE = ";", OEM_PLUS = "=", OEM_COMMA = ",", OEM_MINUS = "-", OEM_PERIOD = ".", OEM_TWO = "/",
    OEM_THREE = "~", OEM_FOUR = "[", OEM_FIVE = "\\", OEM_SIX = "]", OEM_SEVEN = "'",
}

-- The engine's names, needed for the console key.
local ENGINE = {
    LEFT_MOUSE_BUTTON = "LeftMouseButton", RIGHT_MOUSE_BUTTON = "RightMouseButton",
    MIDDLE_MOUSE_BUTTON = "MiddleMouseButton", XBUTTON_ONE = "ThumbMouseButton", XBUTTON_TWO = "ThumbMouseButton2",
    BACKSPACE = "BackSpace", TAB = "Tab", RETURN = "Enter", PAUSE = "Pause", CAPS_LOCK = "CapsLock",
    SPACE = "SpaceBar", PAGE_UP = "PageUp", PAGE_DOWN = "PageDown", END = "End", HOME = "Home",
    LEFT_ARROW = "Left", UP_ARROW = "Up", RIGHT_ARROW = "Right", DOWN_ARROW = "Down",
    INS = "Insert", DEL = "Delete", NUM_LOCK = "NumLock", SCROLL_LOCK = "ScrollLock",
    MULTIPLY = "Multiply", ADD = "Add", SUBTRACT = "Subtract", DECIMAL = "Decimal", DIVIDE = "Divide",
    OEM_ONE = "Semicolon", OEM_PLUS = "Equals", OEM_COMMA = "Comma", OEM_MINUS = "Hyphen", OEM_PERIOD = "Period",
    OEM_TWO = "Slash", OEM_THREE = "Tilde", OEM_FOUR = "LeftBracket", OEM_FIVE = "Backslash",
    OEM_SIX = "RightBracket", OEM_SEVEN = "Apostrophe",
    LEFT_SHIFT = "LeftShift", RIGHT_SHIFT = "RightShift", LEFT_CONTROL = "LeftControl",
    RIGHT_CONTROL = "RightControl", LEFT_ALT = "LeftAlt", RIGHT_ALT = "RightAlt",
}
for _, digit in ipairs({ "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }) do
    ENGINE[digit:upper()], ENGINE["NUM_" .. digit:upper()] = digit, "NumPad" .. digit
end

local HELD_LABELS = { CONTROL = "CTRL", SHIFT = "SHIFT", ALT = "ALT" }

function keys.display(name)
    local held, key = name:match("^(.*%+)([^+]+)$")
    key = key or name
    local label = LABELS[key] or key:gsub("_", " ")
    return (held or ""):gsub("(%u+)%+", function(part) return HELD_LABELS[part] .. " + " end) .. label
end

-- Returns the engine's name of a key, or nil if the engine doesn't have it.
function keys.engine_name(name)
    if name:match("^%u$") or name:match("^F%d$") or name:match("^F1[0-2]$") then return name end
    return ENGINE[name]
end

local actions = {}  -- key -> function
local bound = {}
local capture       -- called with the next key
local capture_began = 0
local clicked       -- the left mouse button with the keys held, until it counts

local function finish(name)
    local done = capture
    capture, clicked = nil, nil
    if not done then return end
    print("[BDSM] keys: " .. (name and "chose " .. name or "nothing chosen") .. "\n")
    done(name)
end

-- Chooses a key later, unless something else ends the wait first.
local function finish_later(name, delay)
    local waiting = capture
    ExecuteInGameThreadWithDelay(delay, function()
        if capture == waiting then finish(name) end
    end)
end

local function pressed(name, held)
    if not capture then
        if keys.typed and keys.typed(name) then return end
        local run = actions[held .. name] or actions[name]
        if run then run() end
        return
    end
    if name == CANCEL then return finish(nil) end
    if shared.MODIFIERS[name] then return finish_later(name, HOLD_LIMIT) end
    if name == "LEFT_MOUSE_BUTTON" then
        if os.clock() < capture_began + CLICK_BEGAN_WITHIN then return end
        clicked = held .. name
        return finish_later(clicked, CLICK_LIMIT)
    end
    finish(held .. name)
end

local function bind(name)
    name = name:match("[^+]+$") or name
    if bound[name] == nil then
        bound[name] = shared.on_press(name, function(held) pressed(name, held) end)
    end
    return bound[name]
end

-- Binds every key. UE4SS reports a key that was pressed at any time before it was
-- bound as if it was pressed just then, so this is done at the start and not when
-- the player is asked for a key.
function keys.start()
    for name in pairs(Key) do
        if not name:find("^IME_") then bind(name) end
    end
    for name in pairs(shared.MODIFIERS) do bind(name) end
end

-- Moves an action from one key to another. Returns false if there is no such key.
function keys.assign(old, new, run)
    if not bind(new) then return false end
    if old then actions[old] = nil end
    actions[new] = run
    return true
end

-- Calls `done(name)` with the next key or mouse button that is pressed, or
-- `done(nil)` when that is cancelled or nothing is pressed for a while.
function keys.capture(done)
    capture, capture_began = done, os.clock()
    finish_later(nil, CAPTURE_LIMIT)
end

-- Stops waiting for a key: the button that cancels was clicked. The mouse is
-- still there after pressing SET, so a click with Shift held isn't meant for it.
function keys.cancel()
    if clicked and clicked ~= "LEFT_MOUSE_BUTTON" then return end
    finish(nil)
end

-- Returns whether a key is being chosen; clicks on the menu don't count then.
function keys.is_choosing() return capture ~= nil end

-- Changes which key opens the console. The engine looks this up at every press.
-- It has several such keys; only UE4SS's F10 is replaced, or else one is added.
local console_position
function keys.set_console_key(name)
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    if not settings:IsValid() then return false end
    local list = settings.ConsoleKeys
    if not console_position then
        console_position = #list + 1
        for index = 1, #list do
            if list[index].KeyName:ToString() == "F10" then console_position = index end
        end
    end
    list[console_position].KeyName = FName(name)
    return true
end

return keys

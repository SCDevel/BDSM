-- Keys and mouse buttons: names, binding, and asking the player to press one.
--
-- Names are those of UE4SS's `Key` table. UE4SS can't remove a binding, so each
-- key is bound at most once and passed on to whoever wants it now. `keys.pressed(name)` is
-- called for each key, except while one is being chosen.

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

local HELD_LABELS = { CONTROL = "CTRL", SHIFT = "SHIFT", ALT = "ALT" }

function keys.display(name)
    local held, key = name:match("^(.*%+)([^+]+)$")
    key = key or name
    local label = LABELS[key] or key:gsub("_", " ")
    return (held or ""):gsub("(%u+)%+", function(part) return HELD_LABELS[part] .. " + " end) .. label
end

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
        if keys.pressed then keys.pressed(name) end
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

-- Leaves only the key to the left of 1 for the console: UE4SS also adds F10.
function keys.remove_console_shortcut()
    local settings = StaticFindObject("/Script/Engine.Default__InputSettings")
    if not settings:IsValid() then return end
    local list = settings.ConsoleKeys
    for index = 1, #list do
        if list[index].KeyName:ToString() == "F10" then list[index].KeyName = FName("Tilde") end
    end
end

return keys

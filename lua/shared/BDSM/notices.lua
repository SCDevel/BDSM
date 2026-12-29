-- Texts on the screen in a style of your own. See docs/api/notices.md.

local core = require("BDSM.core")

local notices = {}

local PLACES = { top = 0.12, middle = 0.45, bottom = 0.8 } -- share of the screen's height
local LAYER = 800 -- below BDSM's menu and messages
local STEP = 16 -- milliseconds
local HIDDEN, PASS_THROUGH = 2, 3 -- the second one takes no clicks or keys
local shown = {} -- by place

local Notice = {}
Notice.__index = Notice

---@param text string
function Notice:set_text(text)
    if core.valid(self.label) then self.label:SetText(FText(core.plain(text))) end
end

---Takes it off the screen at once.
function Notice:remove()
    if shown[self.place] == self then shown[self.place] = nil end
    if core.valid(self.widget) then self.widget:RemoveFromParent() end
    self.widget, self.label = nil, nil
end

-- "#RRGGBB" as the engine wants it.
local function colour_of(text)
    local red, green, blue = tostring(text):match("^#(%x%x)(%x%x)(%x%x)$")
    if not red then return nil end
    local function part(hex)
        local value = tonumber(hex, 16) / 255
        return value <= 0.04045 and value / 12.92 or ((value + 0.055) / 1.055) ^ 2.4
    end
    return { R = part(red), G = part(green), B = part(blue), A = 1 }
end

local function create(class, owner)
    local widget = StaticConstructObject(StaticFindObject("/Script/UMG." .. class), owner)
    if not core.valid(widget) then error("could not create a " .. class, 0) end
    return widget
end

local function build(notice, text, colour, size)
    local controller = require("UEHelpers").GetPlayerController()
    if not core.valid(controller) then error("there is no player yet", 0) end
    local widget = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        :Create(controller, StaticFindObject("/Script/UMG.UserWidget"), controller)
    if not core.valid(widget) then error("could not create a widget", 0) end
    if not core.valid(widget.WidgetTree) then widget.WidgetTree = create("WidgetTree", widget) end
    local label = create("TextBlock", widget.WidgetTree)
    local other = FindFirstOf("CommonTextBlock") -- for the game's font
    if core.valid(other) then label:SetFont(other.Font) end
    label.Font.Size = size
    label:SetColorAndOpacity({ SpecifiedColor = colour, ColorUseRule = 0 })
    label:SetShadowOffset({ X = 1.5, Y = 1.5 })
    label:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.7 })
    label:SetJustification(1) -- centre
    widget.WidgetTree.RootWidget = label
    notice.widget, notice.label = widget, label
    notice:set_text(text)
    widget:SetVisibility(HIDDEN)
    widget:AddToViewport(LAYER)
    local place = { X = 0.5, Y = PLACES[notice.place] }
    widget:SetAnchorsInViewport({ Minimum = place, Maximum = place })
    widget:SetAlignmentInViewport({ X = 0.5, Y = 0.5 })
end

-- How visible it is after this time, or nil when it is over.
function notices.strength(time, seconds, fade)
    if time >= seconds then return nil end
    if fade <= 0 then return 1 end
    return math.max(0, math.min(1, time / fade, (seconds - time) / fade))
end

local function step(notice)
    if not core.valid(notice.widget) then return notice:remove() end
    local time = os.clock() - notice.started
    local strength = notices.strength(time, notice.seconds, notice.fade)
    if not strength then return notice:remove() end
    notice.widget:SetRenderOpacity(strength)
    notice.widget:SetVisibility(PASS_THROUGH)
    -- Nothing changes until it fades out.
    local wait = strength == 1 and math.max(0, notice.seconds - notice.fade - time) * 1000 or 0
    ExecuteInGameThreadWithDelay(math.max(STEP, math.ceil(wait)), function()
        core.try("a notice", step, notice)
    end)
end

local function number(value, default, low, high, name)
    if value == nil then return default end
    if type(value) ~= "number" or not (value >= low and value <= high) then
        error(("'%s' of a notice must be from %g to %g"):format(name, low, high), 3)
    end
    return value
end

---Shows a text on this player's screen. Your next one at the same place replaces it. Call it on
---the game thread.
---@param text string
---@param style? { place: string?, colour: string?, size: number?, seconds: number?, fade: number? }
---`place` is "top", "middle" or "bottom", `colour` is "#RRGGBB"
---@return table notice with `set_text` and `remove`
function notices.notice(text, style)
    if type(text) ~= "string" then error("a notice needs a text", 2) end
    style = style or {}
    local place = style.place or "bottom"
    if not PLACES[place] then error("the place of a notice is 'top', 'middle' or 'bottom'", 2) end
    local colour = colour_of(style.colour or "#FFFFFF") or error("the colour of a notice is '#RRGGBB'", 2)
    local size = number(style.size, 24, 6, 100, "size")
    local seconds = number(style.seconds, 4, 0.1, 60, "seconds")
    local fade = math.min(number(style.fade, 0.3, 0, 10, "fade"), seconds / 2)
    if shown[place] then shown[place]:remove() end
    local notice = setmetatable({ place = place, seconds = seconds, fade = fade }, Notice)
    local made, problem = pcall(build, notice, text, colour, size)
    if not made then
        notice:remove()
        error(problem, 0)
    end
    shown[place] = notice
    notice.started = os.clock()
    step(notice)
    return notice
end

return notices

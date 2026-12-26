if select(2, ...).inactive then return end
local _, ns = ...

-- The eight-segment wheel: how it is drawn and how it takes input. There
-- is ONE wheel, the feature wheel (Wheel.lua), and it is the only caller of
-- ns.CreateDirectionalMenu. Quick Chat, Consumables, Quest Items and the
-- mail recipients are lists on it (Wheel.lua, "Lists"): a new wheel of any
-- kind registers pages there (ns.RegisterWheelFeature) and never creates a
-- menu of its own (user, 2026-12-11).
--   right stick           point at a segment, let go to activate it (like
--                         Blizzard's wheel)
--   D-pad                 select; two directions together pick a diagonal
--   Cross                 activate the selected segment
--   Circle                OnBack (default: close)
--   L1 / R1               OnShoulder(-1 / 1), e.g. pages
--   L2 / R2               OnTrigger(-1 / 1)
--   Square                OnSquare
--   Triangle              OnTriangle (return false to pass the press on)
--   wheel button          close
-- Works with the mouse too: hover selects, click activates, a right-click
-- calls OnRightClick(direction) when the menu has one.
--
-- menu.delegate (e.g. the feature wheel's picker window, WheelPicker.lua):
-- while set, every button goes to delegate:OnButton(button) (true = used,
-- false = on to the game) and the right stick selects nothing (the
-- delegate reads it with ns.RightStick); the wheel itself stays as it is,
-- the mouse included.
--
-- menu.crossUse, menu.stickKeys: set by CrossUse.lua for a menu whose
-- selection a secure button uses. crossUse hears whether the stick picked
-- the selection; while stickKeys is set the stick is also read every frame.
--
-- menu.inputOff: while set the menu takes no input at all, controller or
-- mouse, and only draws. The feature wheel sets it for the length of a
-- fight, where secure buttons steer it (WheelCombat.lua); its frame then
-- passes every press on to the bindings.

-- Clockwise from the top. Segment i of a menu sits on DIRECTIONS[i].
local DIRECTIONS = { "UP", "UPRIGHT", "RIGHT", "DOWNRIGHT", "DOWN", "DOWNLEFT", "LEFT", "UPLEFT" }
ns.DIRECTIONS = DIRECTIONS

local ANGLES = {
  RIGHT = 0, UPRIGHT = 45, UP = 90, UPLEFT = 135,
  LEFT = 180, DOWNLEFT = 225, DOWN = 270, DOWNRIGHT = 315,
}
-- Counterclockwise from the right in 45 degree steps, as the stick's angle
-- counts.
local SECTORS = { "RIGHT", "UPRIGHT", "UP", "UPLEFT", "LEFT", "DOWNLEFT", "DOWN", "DOWNRIGHT" }

local DPAD_KEYS = { "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT" }
local DPAD_DIRECTIONS = {
  ["UP"] = "UP", ["DOWN"] = "DOWN", ["LEFT"] = "LEFT", ["RIGHT"] = "RIGHT",
  ["UP+RIGHT"] = "UPRIGHT", ["UP+LEFT"] = "UPLEFT",
  ["DOWN+RIGHT"] = "DOWNRIGHT", ["DOWN+LEFT"] = "DOWNLEFT",
}

-- Layout copied from Blizzard's own gamepad wheel (GamepadRadial, captured
-- with /tradecat uidiff on Forever 1.60.1): same atlases, sizes, radii, fonts,
-- scale and screen position, and the same eight segments.
local FRAME_WIDTH, FRAME_HEIGHT = 400, 590
-- Used only when Blizzard's wheel is missing; normally ours copies the live
-- frame's scale and sits right on top of it (see OnShow).
local BLIZZARD_SCALE = 0.6 -- GamepadRadial's effective scale when captured
local POSITION_X = 312 -- GamepadRadial: CENTER of UIParent, 312 to the right
local SEGMENT_RADIUS = 150 -- highlight and disabled art
local ICON_RADIUS = 130 -- icons sit a little inward, labels outward
local ICON_LABEL_DISTANCE = 60 -- Blizzard: label 60 outward from the icon
-- Blizzard draws its radial icon atlases at 40%, 50% when selected.
local ICON_SCALE = 0.4
local ICON_SCALE_SELECTED = 0.5
local TEXT_RADIUS = 172 -- text-only segments
local TEXT_WIDTH = 108 -- narrow enough that neighbouring segments don't touch
local HIT_SIZE = 110
local FILE_ICON_SIZE = 120 -- before ICON_SCALE, like an atlas
local STICK_SELECT = 0.6 -- pushed this far: select
local STICK_RELEASE = 0.3 -- back under this: let go, activate
local STICK_NAME = "Right" -- OnGamePadStick also reports Camera and Look for the same stick
-- The left stick, under both names OnGamePadStick reports it with.
local MOVE_STICKS = { Left = true, Movement = true }
-- The sticks' directions as keys (CVar GamePadStickAxisButtons).
local STICK_DIRECTION_KEYS = {
  PADRSTICKUP = true, PADRSTICKDOWN = true, PADRSTICKLEFT = true, PADRSTICKRIGHT = true,
  PADLSTICKUP = true, PADLSTICKDOWN = true, PADLSTICKLEFT = true, PADLSTICKRIGHT = true,
}
local INPUT_LOG_SIZE = 40
local CENTER_ICON_SIZE = 84 -- fits the wheel's inner ring
local CENTER_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local PAGE_DOT_SIZE = 15 -- Blizzard's page indicator
local PAGE_DOT_GAP = 5
local MAX_PAGES = 9 -- quick chat: favorites + 8 groups; the feature wheel: page 1 + 8

-- Blizzard's controller cursor and focus glow while a menu is up. A window
-- that has the controller (the bags, say) keeps it when one of our menus
-- opens, and its cursor, the selected button's tooltip and the glow around
-- the window stayed on screen next to the menu as if the window were still
-- the one being steered. The menu takes the buttons and the right stick
-- anyway, so only the looks change, until the last menu closes:
--   the cursor is hidden keeping its button, the way Blizzard's own panels
--   do it (world map, shop): SmartNavigation's HideCursor and ShowCursor
--   are behind its secure helper and may be called by addons out of combat;
--   the selected button's highlight is unlocked and locked again after;
--   the glow (the window's FrameGlow, FocusEffects.lua) gets alpha 0 and
--   its old alpha back (Blizzard sets that from GamepadFocusStateOpacity).
--   Shown and hidden stay Blizzard's, and nothing is written to its tables.
-- Not Blizzard's way for its own wheel,
-- FrameControlsManager:SetUIFocusState(false): that one isn't behind the
-- secure helper, and addon code running it would write tainted fields into
-- the focus manager.
local lookHiders = {} -- menu -> true
local cursorHidden = false
local unlocked -- the button whose highlight lock ours took off
local glow, glowAlpha

-- nil in a session where the game has forbidden its cursor frame to addons
-- (ns.Nav): the cursor then stays as it is under the menu.
local function CursorCalls()
  local nav = ns.Nav()
  if nav and nav.HideCursor and nav.ShowCursor and nav.IsCursorHidden and not InCombatLockdown() then
    return nav
  end
end

-- The focused window's glow, if it shows.
local function FocusGlow()
  local manager = GamepadMode and GamepadMode.FrameControlsManager
  local frame = manager and manager.GetActiveFrame and manager:GetActiveFrame()
  if not frame or not frame.GetFocusFrameGlow then
    return
  end
  local ok, found = pcall(frame.GetFocusFrameGlow, frame)
  if ok and found and found.IsVisible and not ns.Forbidden(found) and found:IsVisible() then
    return found
  end
end

-- Hides what shows right now. Run again every frame while a menu is up
-- (lookWatcher): the window can get the controller back after the menu
-- opened. The main menu does that when the top button switches to ours: it
-- announces its hide, which opens ours, and only then gives the bags the
-- focus back, cursor and glow with it.
local function ApplyHide()
  local nav = CursorCalls()
  if nav and nav:IsShown() and not nav:IsCursorHidden() then
    nav:HideCursor(true)
    GameTooltip:Hide()
    cursorHidden = true
  end
  -- The cursor's button keeps its highlight locked on (SmartNavigation's
  -- SelectButton), also under a hidden cursor. Unlocked every frame: only a
  -- widget call, and Blizzard may lock it again without telling.
  local button = nav and nav:IsShown() and nav.currentButton
  if button and button.SetHighlightLocked and not ns.Forbidden(button) then
    button:SetHighlightLocked(false)
    unlocked = button
  end
  local found = FocusGlow()
  if found and found:GetAlpha() > 0 then
    if glow and glow ~= found then
      glow:SetAlpha(glowAlpha or 1)
    end
    glow, glowAlpha = found, found:GetAlpha()
    found:SetAlpha(0)
  end
end

local lookWatcher = CreateFrame("Frame")
lookWatcher:Hide()
lookWatcher:SetScript("OnUpdate", ApplyHide)

local function HideFocusLooks(menu)
  lookHiders[menu] = true
  ApplyHide()
  lookWatcher:Show()
end

local function RestoreFocusLooks()
  wipe(lookHiders)
  lookWatcher:Hide()
  if glow then
    glow:SetAlpha(glowAlpha or 1)
    glow, glowAlpha = nil, nil
  end
  -- Only if the cursor is still as we left it: a window that closed or took
  -- the controller in the meantime has dealt with it itself.
  if unlocked then
    local nav = CursorCalls()
    if nav and nav:IsShown() and nav.currentButton == unlocked then
      unlocked:SetHighlightLocked(true)
    end
    unlocked = nil
  end
  if cursorHidden then
    cursorHidden = false
    local nav = CursorCalls()
    if nav and nav:IsShown() and nav:IsCursorHidden() then
      nav:ShowCursor(false)
    end
  end
end

local function ShowFocusLooks(menu)
  if not lookHiders[menu] then
    return
  end
  lookHiders[menu] = nil
  if not next(lookHiders) then
    RestoreFocusLooks()
  end
end

-- The cursor calls are refused in combat, so everything comes back when
-- combat starts (still allowed then), whatever menu is up.
ns.On("PLAYER_REGEN_DISABLED", function()
  if next(lookHiders) then
    RestoreFocusLooks()
  end
end)

-- Blizzard's segment art (selected and disabled) is drawn facing down and
-- rotated by the segment's angle + 90 degrees (Blizzard's own rotations per
-- the capture; the selected art confirmed on a screenshot).
local function ArtRotation(direction)
  return math.rad(ANGLES[direction] + 90)
end

local function Offset(direction, radius)
  local angle = math.rad(ANGLES[direction])
  return math.cos(angle) * radius, math.sin(angle) * radius
end

function ns.DirectionIndex(direction)
  for i, dir in ipairs(DIRECTIONS) do
    if dir == direction then
      return i
    end
  end
end

-- Debug: the last controller events the menus got, saved as inputLog, to
-- diagnose input problems after /reload. Only while /tradecat watch is on, so
-- players don't write every press to disk.
local function LogInput(self, text)
  if not ns.db or not ns.watching then
    return
  end
  ns.db.inputLog = ns.db.inputLog or {}
  local log = ns.db.inputLog
  table.insert(log, ("%.2f %s %s"):format(GetTime(), self.frame:GetName(), text))
  while #log > INPUT_LOG_SIZE do
    table.remove(log, 1)
  end
end

---------------------------------------------------------------------------
-- Reading the controller directly
---------------------------------------------------------------------------

local function MappedState()
  local id = C_GamePad.GetActiveDeviceID()
  return id and C_GamePad.GetDeviceMappedState(id)
end

-- Whether a PAD* key is held right now; nil when it can't be read.
local function ReadKey(key)
  local state = MappedState()
  local index = C_GamePad.ButtonBindingToIndex(key)
  if not state or not state.buttons or not index then
    return nil
  end
  return state.buttons[index + 1] == true -- buttons is 1-based, index 0-based
end

local function IsKeyHeld(key)
  local ok, held = pcall(ReadKey, key)
  if ok then
    return held
  end
end

ns.IsKeyHeld = IsKeyHeld

-- The right stick's position right now: x, y and how far it is pushed, or
-- nothing when it can't be read. For scrolling a list, and as a fallback
-- in case no OnGamePadStick event arrives when it returns to center.
local rightStickIndex

local function ReadRightStick()
  local state = MappedState()
  if not state or not state.sticks then
    return nil
  end
  if not rightStickIndex then
    for i = 1, #state.sticks do
      if C_GamePad.StickIndexToConfigName(i - 1) == STICK_NAME then
        rightStickIndex = i
      end
    end
  end
  local stick = rightStickIndex and state.sticks[rightStickIndex]
  if stick then
    return stick.x, stick.y, stick.len or math.sqrt(stick.x ^ 2 + stick.y ^ 2)
  end
end

function ns.RightStick()
  local ok, x, y, len = pcall(ReadRightStick)
  if ok then
    return x, y, len
  end
end

-- Where the right stick sits in the controller state's sticks, for a secure
-- snippet's GetGamePadState (CrossUse.lua). Nil when it can't be read.
function ns.RightStickIndex()
  ns.RightStick()
  return rightStickIndex
end

---------------------------------------------------------------------------
-- Menu
---------------------------------------------------------------------------

local Menu = {}
Menu.__index = Menu

function Menu:UpdateSlot(direction)
  local slot, data = self.slots[direction], self.data[direction]
  local usable = data ~= nil and not data.disabled
  slot.disabled:SetShown(not usable)
  local shade = usable and 1 or 0.5
  local scale = (usable and direction == self.selected) and ICON_SCALE_SELECTED or ICON_SCALE
  slot.icon:SetSize(slot.iconWidth * scale, slot.iconHeight * scale)
  slot.icon:SetDesaturated(not usable)
  slot.icon:SetVertexColor(shade, shade, shade)
  if usable then
    slot.iconLabel:SetTextColor(1, 0.82, 0)
    slot.text:SetTextColor(1, 0.82, 0)
  else
    slot.iconLabel:SetTextColor(0.5, 0.5, 0.5)
    slot.text:SetTextColor(0.5, 0.5, 0.5)
  end
end

-- The legend under the wheel (Menu:SetHintParts).
-- A longer line is stacked. 430 of the bar's 570: set by the user with the
-- /tradecat legend slider on the wheels (2026-12-13).
local HINT_WIDTH = 430
local hintWidth = HINT_WIDTH -- the same, while /tradecat legend moves it (LegendTest.lua)
local HINT_MAX_ROWS = 3
local HINT_PITCH = ns.WHEEL_GLYPH + 4 -- from one row to the next
local HINT_SEPARATOR = "    "
local HINT_GAP = 16 -- about the separator's width

-- How the sweeps were set since login. Secret times: from a duration
-- object, the object refused by the game, or no object to show. Plain
-- times: from the numbers, or the numbers refused.
local swipeRoads = { object = 0, objectRefused = 0, none = 0, numbers = 0, refused = 0 }

-- Whether a cooldown's times are kept secret by the game (in a fight).
local function SecretTimes(times)
  return times ~= nil and (ns.IsSecret(times[1]) or ns.IsSecret(times[2]))
end

-- The cooldown sweep and its numbers on a slot's icon. times: { start,
-- duration } as the game gave them, or nil for none. The values may be
-- secret in a fight: handed on untouched and never compared. Comparing
-- them was caught (pcall) but left a line with our name in the game's
-- taint log each time; a secret pair now simply counts as new.
local function SetSwipe(slot, times)
  local shown = slot.swipeTimes
  local same = not SecretTimes(shown) and not SecretTimes(times)
    and (shown and shown[1]) == (times and times[1]) and (shown and shown[2]) == (times and times[2])
  if same then
    return
  end
  slot.swipeTimes = times
  if not times then
    slot.swipe:Hide()
  elseif times.object ~= nil then
    -- Secret times, in a fight: the game's duration object, or none.
    local set = slot.swipe.SetCooldownFromDurationObject
    if not (times.object and set) then
      swipeRoads.none = swipeRoads.none + 1
      slot.swipe:Hide()
    elseif pcall(set, slot.swipe, times.object) then
      swipeRoads.object = swipeRoads.object + 1
      slot.swipe:Show()
    else
      swipeRoads.objectRefused = swipeRoads.objectRefused + 1
      slot.swipe:Hide()
    end
  elseif pcall(slot.swipe.SetCooldown, slot.swipe, times[1], times[2]) then
    swipeRoads.numbers = swipeRoads.numbers + 1
    slot.swipe:Show()
  else
    swipeRoads.refused = swipeRoads.refused + 1
  end
end

-- For the tests: how often the sweep was set by which road.
function ns.SwipeRoads()
  return swipeRoads
end

-- data: { label = text, atlas = Blizzard atlas or icon = texture file,
-- disabled = bool, cooldown = { start, duration } } or nil. With an icon the label sits beside it, like
-- Blizzard's segments; without one the label fills the segment.
function Menu:SetSlot(direction, data)
  self.data[direction] = data
  local slot = self.slots[direction]
  local hasIcon = data and (data.atlas or data.icon)
  slot.icon:SetShown(hasIcon ~= nil)
  slot.iconLabel:SetShown(hasIcon ~= nil)
  slot.text:SetShown(not hasIcon)
  slot.iconWidth, slot.iconHeight = FILE_ICON_SIZE, FILE_ICON_SIZE
  if data and data.atlas then
    slot.icon:SetAtlas(data.atlas, true)
    slot.iconWidth, slot.iconHeight = slot.icon:GetSize()
  elseif data and data.icon then
    slot.icon:SetTexture(data.icon)
  end
  SetSwipe(slot, hasIcon and data.cooldown or nil)
  local label = data and data.label or ""
  slot.iconLabel:SetText(label)
  slot.text:SetText(label)
  self:UpdateSlot(direction)
end

function Menu:Select(direction)
  local data = direction and self.data[direction]
  if direction and not (data and not data.disabled) then
    direction = nil -- empty segments can't be selected
  end
  local previous = self.selected
  self.selected = direction
  if previous then
    self:UpdateSlot(previous)
  end
  if direction then
    self:UpdateSlot(direction)
    self.highlight:ClearAllPoints()
    self.highlight:SetPoint("CENTER", self.background, "CENTER", Offset(direction, SEGMENT_RADIUS))
    self.highlight:SetRotation(ArtRotation(direction))
    self.highlight:Show()
  else
    self.highlight:Hide()
  end
  if self.OnSelect then
    self:OnSelect(direction, data)
  end
end

function Menu:Activate(direction)
  direction = direction or self.selected
  local data = direction and self.data[direction]
  if data and not data.disabled and self.OnActivate then
    self:OnActivate(direction, data)
  end
end

function Menu:SetTitle(text)
  self.title:SetText(text or "")
end

-- The legend under the wheel: one line while it fits the bar, stacked in
-- rows once it gets longer (user, 2026-12-13: the Quick Chat wheel's line
-- ran too wide). Each row is a text of its own at a fixed pitch, since a
-- glyph taller than the font doesn't make a line of text any higher.
--   parts: the entries, each "glyph label". lead: a line above them (a
--   list's "nothing here" text), or nil.
-- A part's width is its glyphs at their size plus its plain text, measured
-- without the glyphs.
local function PartWidth(self, part)
  local glyphs = 0
  local plain = part:gsub("|A.-|a", function()
    glyphs = glyphs + 1
    return ""
  end)
  self.hintMeasure:SetText(plain)
  return glyphs * ns.WHEEL_GLYPH + (self.hintMeasure:GetStringWidth() or 0)
end

function Menu:SetHintParts(parts, lead)
  local widths, total = {}, 0
  for index, part in ipairs(parts) do
    widths[index] = PartWidth(self, part)
    total = total + widths[index] + (index > 1 and HINT_GAP or 0)
  end
  self.hintParts, self.hintLead, self.hintTotal = parts, lead, total
  local rowCount = math.max(1, math.min(HINT_MAX_ROWS, math.ceil(total / hintWidth)))
  -- Rows of about the same width: a row is full once it has its share.
  local share = total / rowCount
  local rows, row, width = {}, {}, 0
  local reckoned = {} -- each row's width as reckoned here, for /tradecat legend
  for index, part in ipairs(parts) do
    local with = width + widths[index] + (#row > 0 and HINT_GAP or 0)
    if #row > 0 and #rows < rowCount - 1 and with > share + widths[index] / 2 then
      rows[#rows + 1] = table.concat(row, HINT_SEPARATOR)
      reckoned[#rows] = width
      row, with = {}, widths[index]
    end
    row[#row + 1] = part
    width = with
  end
  if #row > 0 then
    rows[#rows + 1] = table.concat(row, HINT_SEPARATOR)
    reckoned[#rows] = width
  end
  if lead then
    table.insert(rows, 1, lead)
    table.insert(reckoned, 1, 0)
  end
  self.hintReckoned = reckoned
  -- Centered on the bar as a block; the notice is the row after the last.
  local top = math.max(0, #rows - 1) / 2 * HINT_PITCH
  for index, text in ipairs(self.hintRows) do
    text:SetText(rows[index] or "")
    text:ClearAllPoints()
    text:SetPoint("CENTER", self.footer, "CENTER", 0, top - (index - 1) * HINT_PITCH)
  end
  self.notice:ClearAllPoints()
  self.notice:SetPoint("CENTER", self.footer, "CENTER", 0, top - math.max(1, #rows) * HINT_PITCH)
  self.hintRowCount = #rows
end

function Menu:SetHint(text)
  if text and text ~= "" then
    self:SetHintParts({ text })
  else
    self:SetHintParts({})
  end
end

-- A pulsing line under the button hints, for something that wants the
-- player's eye (the report after an error of ours). nil takes it away.
function Menu:SetNotice(text)
  if text == self.noticeText then
    return
  end
  self.noticeText = text
  self.notice:SetText(text or "")
  self.notice:SetShown(text ~= nil)
  if text then
    self.noticePulse:Play()
  else
    self.noticePulse:Stop()
  end
end

-- Picture and short label in the wheel's middle. icon: { atlas = name } or
-- { file = path } (square icons get a round mask), or nil to clear. warning
-- puts a marker over the icon and turns the label red (the icon keeps its
-- colors). The marker is warningIcon ({ atlas } or { file }) when given,
-- otherwise a drawn red bar.
function Menu:SetCenter(icon, label, warning, warningIcon)
  -- Two textures, so the round mask never has to be removed again.
  local atlas, file = self.centerAtlas, self.centerFile
  atlas:SetShown(icon ~= nil and icon.atlas ~= nil)
  file:SetShown(icon ~= nil and icon.atlas == nil and icon.file ~= nil)
  if icon and icon.atlas then
    atlas:SetAtlas(icon.atlas)
  elseif icon and icon.file then
    file:SetTexture(icon.file)
  end
  self.centerLabel:SetText(label or "")
  local marked = warning and icon ~= nil
  local markerAtlas = marked and warningIcon and warningIcon.atlas
  local markerFile = marked and warningIcon and not warningIcon.atlas and warningIcon.file
  self.centerMarker:SetShown((markerAtlas or markerFile) and true or false)
  if markerAtlas then
    self.centerMarker:SetAtlas(markerAtlas)
  elseif markerFile then
    self.centerMarker:SetTexture(markerFile)
  end
  if markerAtlas or markerFile then
    self.centerMarker:SetSize(CENTER_ICON_SIZE * 0.7, CENTER_ICON_SIZE * 0.7)
  end
  local bar = (marked and not (markerAtlas or markerFile)) and true or false
  self.centerStrikeShadow:SetShown(bar)
  self.centerStrike:SetShown(bar)
  if warning then
    self.centerLabel:SetTextColor(1, 0.33, 0.33)
  else
    self.centerLabel:SetTextColor(1, 1, 1)
  end
end

-- Page dots under the title with L1/R1 glyphs either side, like Blizzard's
-- wheel. count <= 1 hides them.
function Menu:SetPages(count, current)
  count = math.min(count or 0, MAX_PAGES)
  local show = count > 1
  local width = count * PAGE_DOT_SIZE + (count - 1) * PAGE_DOT_GAP
  for i, dot in ipairs(self.pageDots) do
    dot:SetShown(show and i <= count)
    if show and i <= count then
      dot:SetAtlas(i == current and "gamepad-radialgamemenu-cursorbg-neutral"
        or "gamepad-radialgamemenu-cursorbg-inactive")
      dot:SetSize(PAGE_DOT_SIZE, PAGE_DOT_SIZE)
      dot:ClearAllPoints()
      dot:SetPoint("LEFT", self.pageAnchor, "CENTER",
        -width / 2 + (i - 1) * (PAGE_DOT_SIZE + PAGE_DOT_GAP), 0)
    end
  end
  self.pageLeft:SetShown(show)
  self.pageRight:SetShown(show)
  if show then
    self.pageLeft:SetText(ns.KeyGlyph("PADLSHOULDER", 30))
    self.pageRight:SetText(ns.KeyGlyph("PADRSHOULDER", 30))
    self.pageLeft:ClearAllPoints()
    self.pageLeft:SetPoint("RIGHT", self.pageAnchor, "CENTER", -width / 2 - 10, 0)
    self.pageRight:ClearAllPoints()
    self.pageRight:SetPoint("LEFT", self.pageAnchor, "CENTER", width / 2 + 10, 0)
  end
end

function Menu:Show()
  self.frame:Show()
end

function Menu:Hide()
  self.frame:Hide()
end

function Menu:IsShown()
  return self.frame:IsShown()
end

function Menu:Toggle()
  self.frame:SetShown(not self.frame:IsShown())
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

-- The direction the held D-pad buttons point to, counting the button just
-- pressed (the controller state may lag the event by a frame).
local function DpadDirection(pressed)
  local held = {}
  for _, key in ipairs(DPAD_KEYS) do
    held[key] = key == pressed or IsKeyHeld(key) == true
  end
  local vertical = held.PADDUP and "UP" or (held.PADDDOWN and "DOWN" or nil)
  local horizontal = held.PADDRIGHT and "RIGHT" or (held.PADDLEFT and "LEFT" or nil)
  if vertical and horizontal then
    return DPAD_DIRECTIONS[vertical .. "+" .. horizontal]
  end
  return vertical or horizontal
end

-- The stick picked what is selected (or no longer did: the D-pad moved it,
-- the menu opened). CrossUse.lua only uses on the stick's release what the
-- stick picked.
local function Aimed(self, aimed)
  if self.crossUse then
    self.crossUse:Aimed(aimed)
  end
end

-- Letting go of the stick activates the selection, unless the menu asks
-- to keep it (OnStickRelease): a protected action needs a real button
-- press that the game delivers to a secure button itself. With "Let go to
-- use" that press is the stick's own direction key coming up (CrossUse.lua).
local function ReleaseStick(self, how)
  self.stickArmed = false
  LogInput(self, "stick release (" .. how .. ")")
  if self.OnStickRelease then
    self:OnStickRelease()
  else
    self:Activate()
  end
end

local function HandleStick(self, stick, x, y, len)
  if stick ~= STICK_NAME or type(len) ~= "number" then
    return
  end
  if self.delegate then
    self.stickArmed = false
    return
  end
  if len >= STICK_SELECT then
    -- Nearest of the eight segments.
    local angle = math.deg(math.atan2(y, x)) % 360
    local direction = SECTORS[math.floor((angle + 22.5) / 45) % 8 + 1]
    if direction ~= self.selected then -- the stick reports many times a second
      self:Select(direction)
    end
    if self.selected and not self.stickArmed then
      self.stickArmed, self.stickArmedAt = true, GetTime()
      LogInput(self, "stick armed " .. self.selected)
      Aimed(self, true)
    end
  elseif len < STICK_RELEASE and self.stickArmed then
    ReleaseStick(self, "event")
  end
end

local STICK_EVENT_QUIET = 0.25 -- seconds without a stick event before the poll selects

local function PollStick(self)
  if self.inputOff or not (self.stickKeys or self.stickArmed) then
    return
  end
  local x, y, len = ns.RightStick()
  if not len then
    return
  end
  if self.stickArmed and len < STICK_RELEASE and GetTime() - self.stickArmedAt > 0.1 then
    ReleaseStick(self, "poll")
  elseif self.stickKeys and len >= STICK_SELECT and GetTime() - (self.stickEventAt or 0) > STICK_EVENT_QUIET then
    -- The stick's directions arrive as keys (CrossUse.lua). Should the game
    -- then send no stick events, the selection follows the stick from here.
    -- Only once events have been quiet: the state can lag an event by a
    -- frame, and the two must not pull the selection back and forth.
    HandleStick(self, STICK_NAME, x, y, len)
  end
end

-- Returns true when the menu uses the button. Unused ones (Options, PS,
-- stick presses, ...) go on to the game, e.g. to open Blizzard's wheel.
local function HandleButton(self, button)
  LogInput(self, "down " .. tostring(button))
  if self.delegate then
    return self.delegate:OnButton(button) ~= false
  end
  if button == "PADDUP" or button == "PADDDOWN" or button == "PADDLEFT" or button == "PADDRIGHT" then
    Aimed(self, false)
    self:Select(DpadDirection(button))
  elseif button == "PAD1" then
    if self.crossBound then
      return false -- Cross goes on to the menu's override binding (a secure button)
    end
    self:Activate()
  elseif button == "PAD2" then
    if self.OnBack then
      self:OnBack()
    else
      self:Hide()
    end
  elseif button == "PADLSHOULDER" or button == "PADRSHOULDER" then
    if self.OnShoulder then
      self:OnShoulder(button == "PADRSHOULDER" and 1 or -1)
    end
  elseif button == "PADLTRIGGER" or button == "PADRTRIGGER" then
    if self.OnTrigger then
      self:OnTrigger(button == "PADRTRIGGER" and 1 or -1)
    end
  elseif button == "PAD3" then
    if self.OnSquare then
      self:OnSquare()
    end
  elseif button == "PAD4" then
    -- OnTriangle returning false passes the press on to the game.
    if self.OnTriangle and self:OnTriangle() == false then
      return false
    end
  elseif self.OnExtraButton and self:OnExtraButton(button) then
    return true -- a button of the owner's own (the report hint's)
  elseif ns.IsWheelKey and ns.IsWheelKey(button) then
    self:Hide()
  else
    return false
  end
  return true
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------

local allMenus = {}

-- Closes the wheel, whatever it shows (its own pages or a list). Blizzard's
-- wheel opening calls it, so only one wheel is on screen (Wheel.lua).
function ns.HideAllWheels()
  for _, menu in ipairs(allMenus) do
    if menu:IsShown() then
      menu:Hide()
    end
  end
end

-- For /tradecat legend (LegendTest.lua, a developer file): the width a legend
-- may have before it is stacked, moved while a wheel is up, with a line at
-- each end of that width on the bar. width nil: back to the built-in one.
function ns.LegendWidth()
  return hintWidth, HINT_WIDTH
end

function ns.SetLegendWidth(width, guides)
  hintWidth = width or HINT_WIDTH
  for _, menu in ipairs(allMenus) do
    if guides and not menu.hintGuides then
      menu.hintGuides = {}
      for index = 1, 2 do
        local line = menu.frame:CreateTexture(nil, "OVERLAY")
        line:SetColorTexture(1, 0.2, 0.2, 0.9)
        line:SetSize(2, 150)
        menu.hintGuides[index] = line
      end
    end
    for index, line in ipairs(menu.hintGuides or {}) do
      line:ClearAllPoints()
      line:SetPoint("CENTER", menu.footer, "CENTER", (index == 1 and -1 or 1) * hintWidth / 2, 0)
      line:SetShown(guides and true or false)
    end
    menu:SetHintParts(menu.hintParts or {}, menu.hintLead)
  end
end

-- The legend of the wheel that is up: its width in one line as reckoned
-- (Menu:SetHintParts), and per row the reckoned width and the width the
-- game drew. Nil without a wheel on screen.
function ns.LegendMeasure()
  for _, menu in ipairs(allMenus) do
    if menu:IsShown() then
      local rows = {}
      for index = 1, menu.hintRowCount or 0 do
        rows[index] = {
          reckoned = menu.hintReckoned and menu.hintReckoned[index] or 0,
          drawn = menu.hintRows[index]:GetStringWidth() or 0,
        }
      end
      return menu.hintTotal or 0, rows
    end
  end
end

local function AnyWheelShown()
  for _, menu in ipairs(allMenus) do
    if menu:IsShown() then
      return true
    end
  end
  return false
end

-- For BagSort.lua: a wheel over the bags owns the controller.
ns.AnyWheelShown = AnyWheelShown

-- Blizzard's button legend (top left, GamepadPersistentInputLegend) hides
-- while the main menu is up but stayed while ours was. Its own visibility
-- check only knows Blizzard's frames, so ours fades it out by alpha: the
-- frame isn't protected, Blizzard never sets its alpha, and nothing of
-- Blizzard's state is written, so no taint.
local legendAlpha -- the legend's alpha before a wheel faded it, nil if not faded

local function UpdateLegend()
  local legend = GamepadPersistentInputLegend
  if not (legend and legend.SetAlpha) then
    return
  end
  local anyShown = AnyWheelShown()
  if anyShown and not legendAlpha then
    legendAlpha = legend:GetAlpha()
    legend:SetAlpha(0)
  elseif not anyShown and legendAlpha then
    legend:SetAlpha(legendAlpha)
    legendAlpha = nil
  end
end

-- The action bars keep their focus while ours is up; the main menu drops it
-- by pushing its own binding group onto Blizzard's gamepad binding stack
-- (InputBindingManager:IsOnlyCoreBindingSetActive). Pushing an empty group
-- from here, out of combat only, was tried and taken out again (2026-11-11):
-- /tradecat taint showed SetPreferredGamepadInteractTarget blocked on every
-- push, and in combat afterwards over 1,100 blocks of Blizzard's own code
-- (SetOverrideBinding when the bags take focus, action bar SetPoint, SetSize,
-- SetFrameLevel) with no addon code on the stack. Don't touch the stack.

function ns.CreateDirectionalMenu(name)
  local self = setmetatable({ slots = {}, data = {}, pageDots = {} }, Menu)
  table.insert(allMenus, self)

  local frame = CreateFrame("Frame", name, UIParent)
  frame:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
  frame:SetFrameStrata("DIALOG")
  frame:EnableMouse(true)
  frame:Hide()
  table.insert(UISpecialFrames, name) -- Escape closes it
  self.frame = frame

  self.background = frame:CreateTexture(nil, "BACKGROUND")
  self.background:SetAtlas("gamepad-radial-menu-wheelbg")
  self.background:SetSize(540, 541)
  self.background:SetPoint("CENTER", 0, 10)

  self.highlight = frame:CreateTexture(nil, "ARTWORK")
  self.highlight:SetAtlas("gamepad-radial-menu-selected")
  self.highlight:SetSize(169, 165)
  self.highlight:Hide()

  self.centerAtlas = frame:CreateTexture(nil, "ARTWORK")
  self.centerAtlas:SetSize(CENTER_ICON_SIZE, CENTER_ICON_SIZE)
  self.centerAtlas:SetPoint("CENTER", self.background, "CENTER", 0, 8)
  self.centerAtlas:Hide()
  self.centerFile = frame:CreateTexture(nil, "ARTWORK")
  self.centerFile:SetAllPoints(self.centerAtlas)
  pcall(self.centerFile.SetMask, self.centerFile, CENTER_MASK)
  self.centerFile:Hide()
  -- Red strike-through for unavailable channels: a diagonal bar from top
  -- left to bottom right, on a dark outline so it reads on any icon.
  self.centerStrikeShadow = frame:CreateTexture(nil, "OVERLAY", nil, 1)
  self.centerStrikeShadow:SetColorTexture(0, 0, 0, 0.85)
  self.centerStrikeShadow:SetSize(CENTER_ICON_SIZE * 1.15, 12)
  self.centerStrikeShadow:SetPoint("CENTER", self.centerAtlas, "CENTER")
  self.centerStrikeShadow:SetRotation(math.rad(-45))
  self.centerStrikeShadow:Hide()
  self.centerStrike = frame:CreateTexture(nil, "OVERLAY", nil, 2)
  self.centerStrike:SetColorTexture(0.9, 0.12, 0.12, 1)
  self.centerStrike:SetSize(CENTER_ICON_SIZE * 1.1, 7)
  self.centerStrike:SetPoint("CENTER", self.centerAtlas, "CENTER")
  self.centerStrike:SetRotation(math.rad(-45))
  self.centerStrike:Hide()
  self.centerMarker = frame:CreateTexture(nil, "OVERLAY", nil, 3)
  self.centerMarker:SetPoint("CENTER", self.centerAtlas, "CENTER")
  self.centerMarker:Hide()

  self.centerLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  self.centerLabel:SetPoint("TOP", self.centerAtlas, "BOTTOM", 0, -2)
  self.centerLabel:SetWidth(130)
  self.centerLabel:SetWordWrap(false)

  -- Header: title with Blizzard's ornament; page dots (or a subtitle) where
  -- Blizzard shows its page dots.
  self.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  self.title:SetPoint("BOTTOM", frame, "TOP", 0, 25)
  local header = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
  header:SetAtlas("gamepad-radial-menu-toptext")
  header:SetSize(487, 75)
  header:SetPoint("TOP", self.title, "BOTTOM", 0, 4)

  self.pageAnchor = CreateFrame("Frame", nil, frame)
  self.pageAnchor:SetSize(1, PAGE_DOT_SIZE)
  self.pageAnchor:SetPoint("TOP", self.title, "BOTTOM", 0, -24)
  for i = 1, MAX_PAGES do
    local dot = frame:CreateTexture(nil, "OVERLAY")
    dot:Hide()
    self.pageDots[i] = dot
  end
  self.pageLeft = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  self.pageRight = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  self.pageLeft:Hide()
  self.pageRight:Hide()

  -- Footer: Blizzard's bottom bar, holding the button hints.
  local footer = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
  footer:SetAtlas("gamepad-radial-menu-bottomtext")
  footer:SetSize(570, 151)
  footer:SetPoint("CENTER", frame, "BOTTOM", 0, -5)
  self.footer = footer
  self.hintRows = {}
  for index = 1, HINT_MAX_ROWS + 1 do -- one more for a list's line above them
    local text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("CENTER", footer, "CENTER", 0, -(index - 1) * HINT_PITCH)
    self.hintRows[index] = text
  end
  self.hint = self.hintRows[1]
  self.hintMeasure = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  self.hintMeasure:Hide()
  self.notice = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  self.notice:SetPoint("CENTER", footer, "CENTER", 0, -HINT_PITCH)
  self.notice:Hide()
  self.noticePulse = self.notice:CreateAnimationGroup()
  self.noticePulse:SetLooping("BOUNCE")
  local fade = self.noticePulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(1)
  fade:SetToAlpha(0.3)
  fade:SetDuration(0.7)
  fade:SetSmoothing("IN_OUT")

  for _, direction in ipairs(DIRECTIONS) do
    local slot = {}
    slot.disabled = frame:CreateTexture(nil, "BORDER")
    slot.disabled:SetAtlas("gamepad-radial-menu-disabled")
    slot.disabled:SetSize(169, 164)
    slot.disabled:SetPoint("CENTER", self.background, "CENTER", Offset(direction, SEGMENT_RADIUS))
    slot.disabled:SetRotation(ArtRotation(direction))

    slot.icon = frame:CreateTexture(nil, "OVERLAY")
    slot.icon:SetPoint("CENTER", self.background, "CENTER", Offset(direction, ICON_RADIUS))

    slot.swipe = CreateFrame("Cooldown", nil, frame, "CooldownFrameTemplate")
    slot.swipe:SetAllPoints(slot.icon)
    slot.swipe:SetDrawEdge(true)
    slot.swipe:Hide()

    slot.iconLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    slot.iconLabel:SetPoint("CENTER", self.background, "CENTER",
      Offset(direction, ICON_RADIUS + ICON_LABEL_DISTANCE))
    slot.iconLabel:SetWidth(100)

    slot.text = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    slot.text:SetPoint("CENTER", self.background, "CENTER", Offset(direction, TEXT_RADIUS))
    slot.text:SetWidth(TEXT_WIDTH)
    slot.text:SetWordWrap(true)
    slot.text:SetMaxLines(3)

    local hit = CreateFrame("Button", nil, frame)
    hit:SetSize(HIT_SIZE, HIT_SIZE)
    hit:SetPoint("CENTER", self.background, "CENTER", Offset(direction, TEXT_RADIUS))
    hit:SetScript("OnEnter", function()
      if not self.delegate and not self.inputOff then
        self:Select(direction)
      end
    end)
    hit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    hit:SetScript("OnClick", function(_, mouseButton)
      if self.delegate or self.inputOff then
        return
      end
      self:Select(direction)
      if mouseButton == "RightButton" then
        if self.OnRightClick then
          self:OnRightClick(direction)
        end
      else
        self:Activate(direction)
      end
    end)

    self.slots[direction] = slot
    self:SetSlot(direction, nil)
  end

  -- Every controller event sets whether it goes on to the game, so a button
  -- passed on no longer leaves the frame passing everything on (the right
  -- stick turned the camera after one, until 0.5.7).
  local passedButtons = {}
  -- A stick's direction key (they arrive with "Let go to use", CrossUse.lua)
  -- goes on to its binding, but must not leave the frame passing on: the
  -- stick behind it would turn the camera, or stop walking the character,
  -- until its next event. So the frame goes back to what the last other
  -- event set (passingBefore), on the next frame.
  local passingBefore

  local function KeepPassing(f, button)
    if STICK_DIRECTION_KEYS[button] and passingBefore == nil then
      passingBefore = f:GetPropagateKeyboardInput() == true
    elseif not STICK_DIRECTION_KEYS[button] then
      passingBefore = nil
    end
  end

  frame:SetScript("OnGamePadButtonDown", function(f, button)
    if self.inputOff then
      return
    end
    KeepPassing(f, button)
    local used = HandleButton(self, button)
    if ns.PassButtonThrough(f, not used) then
      passedButtons[button] = not used or nil
    else
      self:Hide() -- in combat: can't pass it on, so get out of the way
    end
  end)

  -- The release goes where the press went: a passed-on press's release
  -- still has to reach the binding that got it, and a used press's release
  -- must not (the left stick may have left the frame passing on).
  frame:SetScript("OnGamePadButtonUp", function(f, button)
    if self.inputOff then
      return
    end
    LogInput(self, "up " .. tostring(button))
    KeepPassing(f, button)
    ns.PassButtonThrough(f, passedButtons[button] == true)
    passedButtons[button] = nil
  end)

  -- The left stick goes on to the game, so you can walk with a wheel open,
  -- as with Blizzard's. The other sticks stay ours (the right one picks a
  -- segment and must not turn the camera). In combat the frame can't switch
  -- (see ns.PassButtonThrough) and keeps every stick, as before.
  frame:SetScript("OnGamePadStick", function(f, stick, x, y, len)
    if self.inputOff then
      return
    end
    passingBefore = nil
    ns.PassButtonThrough(f, MOVE_STICKS[stick] == true)
    if stick == STICK_NAME then
      self.stickEventAt = GetTime()
    end
    HandleStick(self, stick, x, y, len)
  end)

  frame:SetScript("OnUpdate", function(f)
    if passingBefore ~= nil then
      ns.PassButtonThrough(f, passingBefore)
      passingBefore = nil
    end
    PollStick(self)
  end)

  -- Controller input stays enabled for good: a hidden frame gets none, and
  -- switching it off and on while a button was held is the suspected cause
  -- of the D-pad freezing on the second open. Done here, out of combat.
  pcall(frame.EnableGamePadButton, frame, true)
  pcall(frame.EnableGamePadStick, frame, true)

  frame:SetScript("OnShow", function(f)
    -- Exactly where Blizzard's wheel is, at its size: copy its current
    -- effective scale and anchor to its center (both frames are 400x590 with
    -- the same layout). Only reads Blizzard's frame, which doesn't taint it.
    local blizzard = GamepadRadial
    f:ClearAllPoints()
    if blizzard and blizzard.GetEffectiveScale and blizzard:GetNumPoints() > 0 then
      f:SetScale(blizzard:GetEffectiveScale() / UIParent:GetEffectiveScale())
      f:SetPoint("CENTER", blizzard, "CENTER")
    else
      f:SetScale(BLIZZARD_SCALE / UIParent:GetEffectiveScale())
      f:SetPoint("CENTER", UIParent, "CENTER", POSITION_X, 0)
    end
    -- The button that closed it last time (e.g. the main menu's own button)
    -- was passed on after the hide, so the frame
    -- would still pass everything on: the right stick moved the camera when
    -- the main menu switched back to the wheel.
    ns.PassButtonThrough(f, false)
    wipe(passedButtons) -- a release while hidden never came
    passingBefore = nil
    self.stickArmed = false
    Aimed(self, false)
    LogInput(self, "show")
    UpdateLegend()
    HideFocusLooks(self)
    if self.OnShown then
      self:OnShown()
    end
  end)

  frame:SetScript("OnHide", function(f)
    ns.PassButtonThrough(f, false)
    self.stickArmed = false
    LogInput(self, "hide")
    UpdateLegend()
    ShowFocusLooks(self)
    if self.OnHidden then
      self:OnHidden()
    end
  end)

  return self
end

if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The size of our windows: each has its own, from 60% to 130%.
--
-- A window is known by an id ("links", "settings", "picker",
-- "boxes" here; "items", "auction", "trader" in the extensions), and its
-- size is in ns.db.windowScale[id], in percent. The bags and the bank keep
-- theirs with the bags' other sizes (TradeCat_Bags). The wheel
-- has none: it is the size of the game's own wheel (DirectionalMenu.lua).
--
-- Set in two places, as the bags' sizes are:
--   * in the settings, a slider per window (ns.WindowScale.Row);
--   * on the window itself, and the window follows every change at once.
--     A window with tabs has a last tab for it, Options
--     (ns.WindowScale.Page: Chat Links, the auction house window; user,
--     2026-12-22). One without has the bags' gear button in its header
--     row (ns.WindowScale.Gear: Bags & Banks, the Trader): Up from the
--     window's top row goes to it, Cross (or a click) opens a small panel
--     beside the window with the size.
--
--   ns.WindowScale.Factor(id)     the size, 1 for 100%
--   ns.WindowScale.Set(id, percent)
--   ns.WindowScale.Attach(id, frame, opts)
--       frame is kept at that size. opts.after(frame, factor) runs after
--       each change of it (to put it back in place). opts.max(frame) is
--       the most it may grow: our tall windows fill the screen's height
--       at 100% already, so above that they move up as far as there is
--       room (WindowRow.lua) and never grow past the screen
--       (ns.WindowScale.MaxFromTop, MaxCentered)
--   ns.WindowScale.OnChange(id, fn)
--       fn() after id's size changed: for a window that works its scale
--       out itself (the auction house window) with Factor
--   ns.WindowScale.Row(api, id, name)   its slider on a settings page
--   ns.WindowScale.Page(parent, id)     see "The options page"
--   ns.WindowScale.Gear(id, window, name, onChange, place)   see "The gear"
--
-- Only widget calls on frames (SetScale). A frame that is protected is
-- left alone in a fight and gets its size when the fight is over.

local Scale = {}
ns.WindowScale = Scale

local MIN, MAX, STEP, DEFAULT = 60, 130, 5, 100
Scale.MIN, Scale.MAX, Scale.STEP, Scale.DEFAULT = MIN, MAX, STEP, DEFAULT

-- Under a window: its prompt bar (Skin.lua, ns.CreatePromptBar).
local BELOW = 44
-- A window's top edge is never closer to the screen's than this.
local TOP_MIN = 8
Scale.BELOW, Scale.TOP_MIN = BELOW, TOP_MIN

local attached = {} -- id -> { { frame, after, max }, ... }
local listeners = {} -- id -> { fn, ... }
local waiting = {} -- frames whose size waits for the end of a fight

local function Clamp(value)
  value = tonumber(value) or DEFAULT
  return math.max(MIN, math.min(MAX, math.floor(value / STEP + 0.5) * STEP))
end

function Scale.Text(value)
  return ("%d%%"):format(math.floor((tonumber(value) or DEFAULT) + 0.5))
end

local function Saved()
  local db = ns.db
  if not db then
    return nil
  end
  if type(db.windowScale) ~= "table" then
    db.windowScale = {}
  end
  return db.windowScale
end

-- id's size in percent.
function Scale.Percent(id)
  local saved = Saved()
  if saved and type(saved[id]) == "number" then
    return Clamp(saved[id])
  end
  return DEFAULT
end

function Scale.Factor(id)
  return Scale.Percent(id) / 100
end

---------------------------------------------------------------------------
-- Fitting the screen
---------------------------------------------------------------------------

-- The most a window with a prompt bar under it can grow: its top edge
-- `top` under the screen's (default: as high as a window goes) ...
function Scale.MaxFromTop(frame, top)
  return (UIParent:GetHeight() - (top or TOP_MIN)) / (frame:GetHeight() + BELOW)
end

-- ... or centered on the screen, `offset` up or down from the middle.
function Scale.MaxCentered(frame, offset)
  return (UIParent:GetHeight() / 2) / (frame:GetHeight() / 2 + BELOW + math.abs(offset or 0))
end

-- The size picked, or the most that fits when that is less; fitting never
-- takes a window under the smallest size there is to pick.
function Scale.Fit(factor, most)
  if type(most) == "number" and most > 0 then
    return math.min(factor, math.max(MIN / 100, most))
  end
  return factor
end

---------------------------------------------------------------------------
-- Applying
---------------------------------------------------------------------------

local function Wanted(id, entry)
  local factor = Scale.Factor(id)
  if entry.max then
    local ok, most = pcall(entry.max, entry.frame)
    if ok then
      factor = Scale.Fit(factor, most)
    end
  end
  return factor
end

local function ApplyTo(id, entry)
  local frame = entry.frame
  if InCombatLockdown() and frame.IsProtected and frame:IsProtected() then
    waiting[frame] = { id = id, entry = entry }
    return
  end
  local factor = Wanted(id, entry)
  if math.abs(frame:GetScale() - factor) < 0.0005 then
    return
  end
  frame:SetScale(factor)
  if entry.after then
    local ok, err = pcall(entry.after, frame, factor)
    if not ok then
      ns.RecordError("window scale " .. tostring(id) .. ": " .. tostring(err))
    end
  end
  -- A free window in the game's row goes back to its spot at its new size.
  if ns.WindowRow and ns.WindowRow.Resized then
    ns.WindowRow.Resized(frame)
  end
end

-- id's frames and listeners; every id without one.
local function Apply(id)
  if not ns.db then
    return
  end
  for key, list in pairs(attached) do
    if not id or key == id then
      for _, entry in ipairs(list) do
        ApplyTo(key, entry)
      end
    end
  end
  for key, list in pairs(listeners) do
    if not id or key == id then
      for _, fn in ipairs(list) do
        local ok, err = pcall(fn)
        if not ok then
          ns.RecordError("window scale " .. tostring(key) .. ": " .. tostring(err))
        end
      end
    end
  end
end

function Scale.Attach(id, frame, opts)
  attached[id] = attached[id] or {}
  local entry = { frame = frame, after = opts and opts.after, max = opts and opts.max }
  table.insert(attached[id], entry)
  if ns.db then
    ApplyTo(id, entry)
  end
end

function Scale.OnChange(id, fn)
  listeners[id] = listeners[id] or {}
  table.insert(listeners[id], fn)
end

function Scale.Set(id, value)
  local saved = Saved()
  value = Clamp(value)
  if saved and Scale.Percent(id) ~= value then
    saved[id] = value
    Apply(id)
  end
end

-- Every frame kept at a size here: fn(id, frame, factor), factor the size
-- it should have now. For the tests.
function Scale.Each(fn)
  for id, list in pairs(attached) do
    for _, entry in ipairs(list) do
      fn(id, entry.frame, Wanted(id, entry))
    end
  end
end

-- Everything at its size again, after the saved values were written from
-- outside (the tests put the player's sizes back).
function Scale.Refresh()
  Apply()
end

ns.OnInit(function()
  Apply()
end)

-- The screen's height in UIParent's units changed: what fits did too.
ns.On("UI_SCALE_CHANGED", function()
  Apply()
end)
ns.On("DISPLAY_SIZE_CHANGED", function()
  Apply()
end)

ns.On("PLAYER_REGEN_ENABLED", function()
  for frame, held in pairs(waiting) do
    waiting[frame] = nil
    ApplyTo(held.id, held.entry)
  end
end)

---------------------------------------------------------------------------
-- The panel: a window's size, changed on the open window
---------------------------------------------------------------------------

-- One small panel for all windows, as the bags' layout panel
-- (TradeCat_Bags, BagsTweak.lua): beside the window on the side
-- with room for it, inside its top right corner when there is none.
--   D-pad left/right  change the size (hold to repeat); the window follows
--   Square            back to 100%
--   Circle, Cross     close
-- A free window in the game's row of windows (WindowRow.lua) that places
-- itself: it takes the controller when it opens, so the window under it
-- has none meanwhile, and gives it back to that window when it closes.
-- Out of fights only; a fight starting closes it, the window closing or a
-- wheel coming up too.

local PANEL_WIDTH = 320
local ROW_HEIGHT, TITLE_HEIGHT = 28, 30
local CONTROL_WIDTH, ARROW_SIZE = 150, 22
local REPEAT_DELAY, REPEAT_RATE = 0.4, 0.08
local GAP = 8 -- between the window and the panel

-- Passed on to the game: the main menu, the system button and the wheel's
-- buttons. Everything else is kept while the panel is up.
local PASSED = { PADFORWARD = true, PADSYSTEM = true, PADSOCIAL = true }

local panel, insets = ns.CreateSkinnedFrame("tooltip", "TradeCatWindowSize", UIParent)
panel:SetSize(PANEL_WIDTH, insets.top + TITLE_HEIGHT + ROW_HEIGHT + 6 + insets.bottom)
panel:SetPoint("CENTER")
panel:SetFrameStrata("DIALOG")
panel:SetToplevel(true)
panel:SetClampedToScreen(true)
panel:EnableMouse(true)
panel:Hide()
table.insert(UISpecialFrames, panel:GetName()) -- Escape closes it

local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -(insets.top + 6))

local row = CreateFrame("Frame", nil, panel)
row:SetHeight(ROW_HEIGHT)
row:SetPoint("TOPLEFT", insets.left + 6, -(insets.top + TITLE_HEIGHT))
row:SetPoint("TOPRIGHT", -(insets.right + 6), -(insets.top + TITLE_HEIGHT))
local selection = row:CreateTexture(nil, "BACKGROUND")
selection:SetAllPoints()
ns.SkinHighlight(selection)

local control = CreateFrame("Frame", nil, row)
control:SetPoint("TOPRIGHT", -2, 0)
control:SetPoint("BOTTOMRIGHT", -2, 0)
control:SetWidth(CONTROL_WIDTH)

local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
label:SetPoint("LEFT", 8, 0)
label:SetPoint("RIGHT", control, "LEFT", -6, 0)
label:SetJustifyH("LEFT")
label:SetWordWrap(false)
label:SetText(L["Window size"])

local function ArrowButton(texture, parent)
  local arrow = CreateFrame("Button", nil, parent or control)
  arrow:SetSize(ARROW_SIZE, ARROW_SIZE)
  arrow:SetNormalTexture(texture .. "-Up")
  arrow:SetPushedTexture(texture .. "-Down")
  arrow:SetDisabledTexture(texture .. "-Disabled")
  arrow:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  return arrow
end

local left = ArrowButton("Interface\\Buttons\\UI-SpellbookIcon-PrevPage")
left:SetPoint("LEFT", 2, 0)
local right = ArrowButton("Interface\\Buttons\\UI-SpellbookIcon-NextPage")
right:SetPoint("RIGHT", -2, 0)
local valueText = control:CreateFontString(nil, "OVERLAY", "GameFontNormal")
valueText:SetPoint("LEFT", left, "RIGHT", 2, 0)
valueText:SetPoint("RIGHT", right, "LEFT", -2, 0)
valueText:SetWordWrap(false)

local footer = ns.CreatePromptBar(panel)
footer:SetPoint("TOPRIGHT", panel, "BOTTOMRIGHT", 0, 0)

local target -- { id, window } while the panel is up
local repeatButton, repeatTimer

local function Sound(name)
  local kit = SOUNDKIT and SOUNDKIT[name]
  if kit then
    PlaySound(kit)
  end
end

-- Beside the window on the side with room, its top level with the
-- window's; inside the window's top right corner without room on either
-- side. An anchor's offsets are in the panel's own size.
local function PlacePanel()
  local window = target and target.window
  if not (window and window:GetLeft()) then
    return
  end
  local ratio = window:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local need = PANEL_WIDTH + GAP
  local roomLeft = window:GetLeft() * ratio
  local roomRight = UIParent:GetWidth() - window:GetRight() * ratio
  panel:ClearAllPoints()
  if roomRight >= need then
    panel:SetPoint("TOPLEFT", window, "TOPRIGHT", GAP, 0)
  elseif roomLeft >= need then
    panel:SetPoint("TOPRIGHT", window, "TOPLEFT", -GAP, 0)
  else
    panel:SetPoint("TOPRIGHT", window, "TOPRIGHT", -GAP, -40)
  end
end

local function RenderPanel()
  if not (target and panel:IsShown()) then
    return
  end
  local value = Scale.Percent(target.id)
  valueText:SetText(Scale.Text(value))
  left:SetEnabled(value > MIN)
  right:SetEnabled(value < MAX)
  PlacePanel()
end

local function Step(dir)
  if not target or InCombatLockdown() then
    return
  end
  local value = Scale.Percent(target.id)
  local new = Clamp(value + dir * STEP)
  if new ~= value then
    Scale.Set(target.id, new)
    Sound("U_CHAT_SCROLL_BUTTON")
  end
  RenderPanel()
end

left:SetScript("OnClick", function()
  Step(-1)
end)
right:SetScript("OnClick", function()
  Step(1)
end)

local function Passed(button)
  if PASSED[button] then
    return true
  end
  for _, key in ipairs(ns.WheelKeys and ns.WheelKeys() or {}) do
    if key == button then
      return true
    end
  end
  return false
end

-- A press while the panel is up: true when it is kept.
local function Handle(button)
  if Passed(button) then
    return false
  end
  if button == "PADDLEFT" then
    Step(-1)
  elseif button == "PADDRIGHT" then
    Step(1)
  elseif button == "PAD3" then
    if target and Scale.Percent(target.id) ~= DEFAULT then
      Scale.Set(target.id, DEFAULT)
      Sound("IG_MAINMENU_OPTION_CHECKBOX_OFF")
      RenderPanel()
    end
  elseif button == "PAD2" or button == "PAD1" then
    panel:Hide()
  end
  return true
end

panel:SetScript("OnGamePadButtonDown", function(self, button)
  if InCombatLockdown() then
    -- A fight closes the panel before it starts (below); should one be on
    -- anyway, the press can't be passed on from here: get out of the way.
    self:Hide()
    return
  end
  local handled = Handle(button)
  ns.PassButtonThrough(self, not handled)
  if handled and (button == "PADDLEFT" or button == "PADDRIGHT") and self:IsShown() then
    repeatButton, repeatTimer = button, REPEAT_DELAY
  end
end)

panel:SetScript("OnGamePadButtonUp", function(_, button)
  if button == repeatButton then
    repeatButton = nil
  end
end)

panel:SetScript("OnUpdate", function(self, elapsed)
  if not (target and target.window:IsShown()) or (ns.AnyWheelShown and ns.AnyWheelShown()) then
    self:Hide()
    return
  end
  if not repeatButton then
    return
  end
  if ns.IsKeyHeld and ns.IsKeyHeld(repeatButton) == false then
    repeatButton = nil
    return
  end
  repeatTimer = repeatTimer - elapsed
  if repeatTimer <= 0 then
    repeatTimer = REPEAT_RATE
    Handle(repeatButton)
  end
end)

-- Enabled once, out of combat (at load); a hidden frame gets no input.
pcall(panel.EnableGamePadButton, panel, true)

if ns.WindowRow then
  ns.WindowRow.Register(panel, { place = false })
end

panel:SetScript("OnShow", function()
  repeatButton = nil
  footer:SetPrompts({
    { "PADDRIGHT", L["Change"] }, { "PAD3", L["Default"] }, { "PAD2", _G.CLOSE or "Close" },
  })
  if ns.WindowRow then
    ns.WindowRow.Opened(panel) -- it takes the controller
  end
  Sound("IG_CHARACTER_INFO_OPEN")
  RenderPanel()
end)

panel:SetScript("OnHide", function(self)
  repeatButton = nil
  ns.PassButtonThrough(self, false)
  local window = target and target.window
  target = nil
  if ns.WindowRow then
    ns.WindowRow.Closed(panel)
    -- Back to the window it was opened on (a stand-in gets the controller
    -- from the game's focus by itself).
    if window and window:IsShown() then
      ns.WindowRow.Take(window)
    end
  end
  Sound("IG_CHARACTER_INFO_CLOSE")
end)

-- A fight takes the controller back; the panel can't keep it there.
ns.On("PLAYER_REGEN_DISABLED", function()
  if panel:IsShown() then
    panel:Hide()
  end
end)

-- Opens the panel for window (id's), or closes it when it is up for it.
function Scale.TogglePanel(id, window, name)
  if panel:IsShown() then
    local same = target and target.window == window
    panel:Hide()
    if same then
      return
    end
  end
  if InCombatLockdown() then
    ns.Print(L["Not in combat"])
    return
  end
  target = { id = id, window = window }
  title:SetText(name)
  panel:Show()
end

-- The window the panel is up for, or nil.
function Scale.PanelFor()
  return panel:IsShown() and target and target.window or nil
end

---------------------------------------------------------------------------
-- The gear: the button on a window that opens the panel
---------------------------------------------------------------------------

-- The gear of the bags' header (TradeCat_Bags, BagsTweak.lua),
-- measure for measure: a header button's gray face with the item icon the
-- user picked there, lit by the square highlight. It goes in the window's
-- own header row, as on the bags, never in its title bar (user,
-- 2026-12-22): Bags & Banks has it right of its search bar, the Trader at
-- the right end of its summary. A click opens the panel. With the
-- controller the window brings its selection to it:
--
--   local gear = ns.WindowScale.Gear(id, window, name, onChange, place)
--       place(button) anchors it in the window's header row;
--       ns.WindowScale.GEAR_WIDTH is the room it takes there
--   gear:Focus()          from the window: Up from its top row. From then
--                         on gear.focused is true: the window hides its
--                         own cursor and shows gear:Prompts() in its bar
--   gear:Press(button)    every press while gear.focused, before the
--                         window's own handling: true when the gear kept
--                         it (Cross opens the panel, Down goes back to the
--                         window's rows, the other D-pad directions do
--                         nothing). Any other press lets the gear go and
--                         returns nil: the press is the window's
--   gear:Blur()           the window's selection is its own again
--   gear:SetActive(has)   whether the window has the controller: the
--                         cursor arrow shows only then
-- onChange() runs when gear.focused changes, for the window to draw its
-- cursor and prompts again.
local GEAR_WIDTH, GEAR_HEIGHT = 28, 26 -- a button of the bags' header (BagBar.lua)
local GEAR_ICON = 16
Scale.GEAR_WIDTH = GEAR_WIDTH

function Scale.Gear(id, window, name, onChange, place)
  local button = CreateFrame("Button", nil, window)
  button:SetSize(GEAR_WIDTH, GEAR_HEIGHT)
  button:RegisterForClicks("LeftButtonUp")
  place(button)

  local back = button:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()
  if ns.AtlasExists("common-button-square-gray-up") then
    back:SetAtlas("common-button-square-gray-up")
  else
    back:Hide()
  end
  -- An item icon, so without its border.
  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetPoint("CENTER")
  icon:SetSize(GEAR_ICON, GEAR_ICON)
  icon:SetTexture("Interface\\Icons\\Trade_Engineering")
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  -- Lit: under the mouse, and while the controller's selection is on it.
  local lit = button:CreateTexture(nil, "OVERLAY")
  lit:SetPoint("CENTER")
  lit:SetSize(24, 23)
  lit:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
  lit:SetBlendMode("ADD")
  lit:Hide()
  local cursor = ns.CreateListCursor(button)
  cursor:SetPoint("RIGHT", button, "LEFT", ns.LIST_CURSOR_GAP, 0)
  cursor:Hide()

  local gear = { button = button, focused = false }
  local active = true
  local hovered = false

  local function Draw()
    lit:SetShown(gear.focused or hovered)
    cursor:SetShown(gear.focused and active)
  end

  local function SetFocused(focused)
    if gear.focused == focused then
      return
    end
    gear.focused = focused
    Draw()
    if onChange then
      local ok, err = pcall(onChange)
      if not ok then
        ns.RecordError("window size gear " .. tostring(id) .. ": " .. tostring(err))
      end
    end
  end

  local function Open()
    Scale.TogglePanel(id, window, name)
  end

  function gear:Focus()
    if InCombatLockdown() then
      return false -- the panel is for out of fights
    end
    SetFocused(true)
    Sound("U_CHAT_SCROLL_BUTTON")
    return true
  end

  function gear:Blur()
    SetFocused(false)
  end

  function gear:Press(pressed)
    if not self.focused then
      return nil
    end
    if pressed == "PAD1" then
      Open()
      return true
    elseif pressed == "PADDDOWN" then
      SetFocused(false)
      Sound("U_CHAT_SCROLL_BUTTON")
      return true
    elseif pressed == "PADDUP" or pressed == "PADDLEFT" or pressed == "PADDRIGHT" then
      return true
    end
    SetFocused(false)
    return nil
  end

  -- The window's prompt bar while the selection is on the gear.
  function gear:Prompts()
    return { { "PAD1", L["Window size"] }, { "PADDDOWN", _G.BACK or "Back" } }
  end

  function gear:SetActive(has)
    active = has and true or false
    Draw()
  end

  button:SetScript("OnClick", Open)
  button:SetScript("OnEnter", function(self)
    hovered = true
    Draw()
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip_SetTitle(GameTooltip, L["Window size"], HIGHLIGHT_FONT_COLOR)
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function()
    hovered = false
    Draw()
    GameTooltip_Hide()
  end)
  -- A window that closes forgets where its selection was.
  button:SetScript("OnHide", function()
    hovered = false
    SetFocused(false)
    Draw()
  end)
  return gear
end

---------------------------------------------------------------------------
-- The options page: a window's size as a tab of the window
---------------------------------------------------------------------------

-- For a window with tabs (Chat Links, the auction house window): its last
-- tab, Options, shows this page where the other tabs have their lists, so
-- the shoulder buttons lead to it like to any tab.
--   local page = ns.WindowScale.Page(parent, id)
--                        a frame, hidden; the window places it and shows
--                        it with its tab
--   page.Press(button)   a press while it shows: true when it was the
--                        page's. Left and right change the size (the
--                        window follows at once), Square puts it back to
--                        100%; up and down are kept (one row)
--   page.Prompts()       its buttons, for the window's prompt bar
--   page.SetActive(has)  whether the window has the controller: the
--                        cursor arrow shows only then
local PAGE_ROW_WIDTH, PAGE_PADDING = 420, 8

function Scale.Page(parent, id)
  local page = CreateFrame("Frame", nil, parent)
  page:Hide()

  local line = CreateFrame("Frame", nil, page)
  line:SetSize(PAGE_ROW_WIDTH, ROW_HEIGHT)
  line:SetPoint("TOPLEFT", PAGE_PADDING, -PAGE_PADDING)
  local chosen = line:CreateTexture(nil, "BACKGROUND")
  chosen:SetAllPoints()
  ns.SkinHighlight(chosen)

  local box = CreateFrame("Frame", nil, line)
  box:SetPoint("TOPRIGHT", -2, 0)
  box:SetPoint("BOTTOMRIGHT", -2, 0)
  box:SetWidth(CONTROL_WIDTH)
  local name = line:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  name:SetPoint("LEFT", 8, 0)
  name:SetPoint("RIGHT", box, "LEFT", -6, 0)
  name:SetJustifyH("LEFT")
  name:SetWordWrap(false)
  name:SetText(L["Window size"])

  local less = ArrowButton("Interface\\Buttons\\UI-SpellbookIcon-PrevPage", box)
  less:SetPoint("LEFT", 2, 0)
  local more = ArrowButton("Interface\\Buttons\\UI-SpellbookIcon-NextPage", box)
  more:SetPoint("RIGHT", -2, 0)
  local value = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  value:SetPoint("LEFT", less, "RIGHT", 2, 0)
  value:SetPoint("RIGHT", more, "LEFT", -2, 0)
  value:SetWordWrap(false)

  local arrow = ns.CreateListCursor(page)
  arrow:SetPoint("RIGHT", line, "LEFT", ns.LIST_CURSOR_GAP, 0)
  local active = true

  local function Refresh()
    local percent = Scale.Percent(id)
    value:SetText(Scale.Text(percent))
    less:SetEnabled(percent > MIN)
    more:SetEnabled(percent < MAX)
    arrow:SetShown(active)
  end

  local function Change(to)
    if InCombatLockdown() then
      return -- (a window of ours has no controller in a fight; the mouse)
    end
    to = Clamp(to)
    if to ~= Scale.Percent(id) then
      Scale.Set(id, to)
      Sound("U_CHAT_SCROLL_BUTTON")
    end
    Refresh()
  end

  less:SetScript("OnClick", function()
    Change(Scale.Percent(id) - STEP)
  end)
  more:SetScript("OnClick", function()
    Change(Scale.Percent(id) + STEP)
  end)

  function page.Press(button)
    if button == "PADDLEFT" then
      Change(Scale.Percent(id) - STEP)
    elseif button == "PADDRIGHT" then
      Change(Scale.Percent(id) + STEP)
    elseif button == "PAD3" then
      Change(DEFAULT)
    elseif button ~= "PADDUP" and button ~= "PADDDOWN" then
      return false
    end
    return true
  end

  function page.Prompts()
    return { { "DPAD_LEFTRIGHT", L["Change"] }, { "PAD3", L["Default"] } }
  end

  function page.SetActive(has)
    active = has and true or false
    Refresh()
  end

  page:SetScript("OnShow", Refresh)
  -- (changed in the settings while the window is open)
  Scale.OnChange(id, function()
    if page:IsShown() then
      Refresh()
    end
  end)
  return page
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

-- id's slider on a settings page.
function Scale.Row(api, id, name, tooltip)
  return api.Slider(Saved(), id, DEFAULT, name, tooltip or L["The size of this window."],
    MIN, MAX, STEP, Scale.Text, function()
      Apply(id)
    end)
end

-- The main addon's windows, in the order of their rows.
local CORE = {
  { "settings", L["Settings"] },
  { "boxes", "报告窗口" },
}

-- Once the saved settings are there: Settings.lua loads after this file.
ns.OnInit(function()
  ns.RegisterSettingsSection(60, L["Window size"], function(api)
    -- (the extensions' windows aren't in this list; user, 2026-12-22)
    api.Note(L["The other windows have their size on their own tab of these settings, and on the window itself."])
    for _, window in ipairs(CORE) do
      Scale.Row(api, window[1], window[2], window[3])
    end
  end)
end)

if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The addon's settings in a window of its own, opened by the wheel's
-- Settings slice and /tradecat settings. It shows the same controls as
-- Blizzard's panel (Options > AddOns > TradeCat), read from the
-- rows Settings.lua keeps while it builds that panel, so a section added
-- there shows here too. A change goes through the same setting object, so
-- both show the same value.
--
-- One tab per page (ns.SettingsPages): TradeCat first, then
-- each extension (an addon of its own, such as the auction house), the
-- way Blizzard's panel lists them as child nodes. An extension that is
-- installed but turned off keeps its tab, grayed: its page says what it
-- does (its own notes from the addon list) and has a button that turns it
-- on and reloads the interface.
--
-- Why not Blizzard's panel: opened from addon code it runs in the addon's
-- name, and closing it then gets SetPreferredGamepadInteractTarget
-- forbidden (Settings.lua has the details).
--
-- Controls, while the window is up:
--   D-pad up/down     select (hold to repeat)
--   D-pad left/right  change a slider or choice (hold to repeat)
--   Cross             toggle a checkbox, press a button, next choice
--   L1 / R1           previous / next tab
--   L2 / R2           previous / next section
--   Right stick       scroll, faster the further it is pushed
--   Circle            close (Escape too)
-- The mouse works as well: click a tab, a row, the arrows, or a button;
-- the wheel scrolls.
--
-- Taint: the window takes the controller with its own
-- OnGamePadButtonDown (no override bindings) and is never one of the
-- game's windows (no ShowUIPanel), so nothing of Blizzard's controller UI
-- runs from here. Out of combat only: a fight starting closes it. The
-- buttons that open menus (the main menu's, the wheel's) are passed on, and
-- the window lets the controller go while a wheel or one of the addon's own
-- boxes is up over it (the wheel button box, cards, the quick chat editor).

local HEIGHT = 594 -- as the chat links window
local CENTER_UP = 20 -- above the middle of the screen
local LIST_WIDTH = 657 -- the quest-log panel, as there
local LIST_PADDING = 8
local ROW_HEIGHT = 30
local HELP_HEIGHT = 58 -- under the list: the selected row's tooltip
local TABS_HEIGHT = 36 -- the tab row between the title bar and the list, as in Chat Links
local TAB_PADDING = 16
local DIMMED = 0.35 -- a tab hint at the first or last tab
local CONTROL_WIDTH = 220 -- the right part of a row: checkbox, value, button
local CHECK_SIZE = 26
local ARROW_SIZE = 24
local PORTRAIT = "Interface\\AddOns\\TradeCat\\Cat.tga"
local REPEAT_DELAY, REPEAT_SLOW, REPEAT_FAST, FAST_AFTER = 0.4, 0.1, 0.05, 1
local REFRESH = 0.25 -- seconds between reading every value again
local STICK_DEADZONE = 0.3 -- the right stick's scrolling, as in Chat Links
local STICK_MIN_RATE, STICK_MAX_RATE = 4, 24 -- rows per second

-- Passed on to the game: the main menu (Options), the system button and
-- the wheel's buttons (Create by default, or the one picked).
local PASSED = { PADFORWARD = true, PADSYSTEM = true, PADSOCIAL = true }

-- The addon's own boxes that take the controller themselves (the auction
-- house ones come with TradeCat_Auction).
local YIELD_TO = {
  "TradeCatWheelBind", "TradeCatWelcome", "TradeCatWhatsNew",
  "TradeCatQuickChatEditor", "TradeCatAuctionWindow",
  "TradeCatAuctionFilters", "TradeCatKeyboard", "TradeCatAuctionPopup",
}

local function Sound(name)
  local kit = SOUNDKIT and SOUNDKIT[name]
  if kit then
    PlaySound(kit)
  end
end

local function Selectable(entry)
  return entry ~= nil and entry.kind ~= "header" and entry.kind ~= "note" and not entry.disabled
end

local window, list, scrollBar, footer, helpText, cursor
local tabRow, leftHint, rightHint, offPanel
local rowFrames = {}
local tabFrames = {}
local visibleRows = 0
local pages = {}
local pageIndex = 1
local entries = {}
local selected = 0
local offset = 0
local taken = false -- the window has the controller (TakeController)

---------------------------------------------------------------------------
-- Values
---------------------------------------------------------------------------

local function Get(entry)
  local ok, value = pcall(entry.get)
  if ok then
    return value
  end
end

local function Set(entry, value)
  local ok, err = pcall(entry.set, value)
  if not ok then
    ns.RecordError("settings window " .. tostring(entry.name) .. ": " .. tostring(err))
  end
end

local function SliderText(entry, value)
  if type(value) ~= "number" then
    return "?"
  end
  local format = entry.format
  if type(format) == "function" then
    local ok, text = pcall(format, value)
    if ok and text ~= nil then
      return tostring(text)
    end
  elseif type(format) == "string" then
    local ok, text = pcall(string.format, format, value)
    if ok then
      return text
    end
  end
  return tostring(math.floor(value * 100 + 0.5) / 100)
end

local function ValueText(entry)
  if entry.kind == "slider" then
    return SliderText(entry, Get(entry))
  end
  local choice = entry.choices[Get(entry) or 1]
  return choice and choice[2] or "?"
end

local function ButtonText(entry)
  local text = entry.buttonText
  if type(text) == "function" then
    local ok, result = pcall(text)
    text = ok and result or "?"
  end
  return tostring(text or "")
end

-- Steps a slider or choice by dir (-1 or 1); a choice wraps when wrap is set.
local function Step(entry, dir, wrap)
  if entry.kind == "slider" then
    local value = Get(entry)
    if type(value) ~= "number" then
      return false
    end
    local step = entry.step or 1
    local new = math.max(entry.min, math.min(entry.max, value + dir * step))
    -- Back onto the grid of steps, without float crumbs (0.1 * 3).
    new = entry.min + math.floor((new - entry.min) / step + 0.5) * step
    new = math.floor(new * 1e6 + 0.5) / 1e6
    if math.abs(new - value) < 1e-9 then
      return false
    end
    Set(entry, new)
  elseif entry.kind == "choice" then
    local count = #entry.choices
    local position = (Get(entry) or 1) + dir
    if wrap then
      position = (position - 1) % count + 1
    elseif position < 1 or position > count then
      return false
    end
    Set(entry, position)
  else
    return false
  end
  Sound("U_CHAT_SCROLL_BUTTON")
  return true
end

-- Whether a slider or choice can still go down and up: its arrows gray
-- out at either end.
local function CanStep(entry)
  if entry.disabled then
    return false, false
  end
  local value = Get(entry)
  if entry.kind == "slider" then
    if type(value) ~= "number" then
      return false, false
    end
    return value - entry.min > 1e-9, entry.max - value > 1e-9
  end
  local position = value or 1
  return position > 1, position < #entry.choices
end

-- Cross, or a click on the row.
local function Activate(entry)
  if not Selectable(entry) then
    return
  end
  if entry.kind == "checkbox" then
    local on = not Get(entry)
    Set(entry, on)
    Sound(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
  elseif entry.kind == "button" then
    Sound("IG_MAINMENU_OPTION")
    local ok, err = pcall(entry.run)
    if not ok then
      ns.RecordError("settings window " .. tostring(entry.name) .. ": " .. tostring(err))
    end
  elseif entry.kind == "choice" then
    Step(entry, 1, true)
  end
end

---------------------------------------------------------------------------
-- Selection and scrolling
---------------------------------------------------------------------------

local function ClampOffset()
  offset = math.max(0, math.min(offset, #entries - visibleRows))
end

-- Keeps the selected row on screen, with its section's header when that is
-- just above it.
local function EnsureVisible()
  local top = selected
  if entries[top - 1] and entries[top - 1].kind == "note" then
    top = top - 1 -- (a section's note sits between its header and its rows)
  end
  if entries[top - 1] and entries[top - 1].kind == "header" then
    top = top - 1
  end
  if top <= offset then
    offset = top - 1
  elseif selected > offset + visibleRows then
    offset = selected - visibleRows
  end
  ClampOffset()
end

local function FirstSelectable(from, dir)
  local i = from
  while entries[i] and not Selectable(entries[i]) do
    i = i + dir
  end
  return entries[i] and i or nil
end

local function Select(index)
  if index and index ~= selected then
    selected = index
    EnsureVisible()
    return true
  end
  return false
end

local function Move(dir)
  if Select(FirstSelectable(selected + dir, dir)) then
    Sound("U_CHAT_SCROLL_BUTTON")
    return true
  end
  return false
end

-- The right stick scrolls the list by delta rows; the selection keeps its
-- place on screen (the nearest row that can be selected), the rows move
-- under it. At an end, the selection goes on instead.
local function Scroll(delta)
  local dir = delta > 0 and 1 or -1
  local newOffset = math.max(0, math.min(offset + delta, #entries - visibleRows))
  if newOffset == offset then
    return Move(dir)
  end
  local onScreen = selected - offset
  offset = newOffset
  local target = math.max(offset + 1, math.min(offset + onScreen, offset + visibleRows))
  local index = FirstSelectable(target, dir)
  if not index or index > offset + visibleRows or index <= offset then
    index = FirstSelectable(target, -dir)
  end
  if index and index > offset and index <= offset + visibleRows then
    selected = index
  end
  return true
end

-- To the first row of the next or previous section, its header at the top.
local function JumpSection(dir)
  local headers = {}
  for i, entry in ipairs(entries) do
    if entry.kind == "header" then
      table.insert(headers, i)
    end
  end
  local current = 0 -- the header of the selected row's section
  for _, h in ipairs(headers) do
    if h < selected then
      current = h
    end
  end
  local target
  if dir > 0 then
    for _, h in ipairs(headers) do
      if h > selected then
        target = h
        break
      end
    end
  else
    for _, h in ipairs(headers) do
      if h < current then
        target = h
      end
    end
    target = target or 0
  end
  local index = target and FirstSelectable(target + 1, 1)
  if not index or index == selected then
    return false
  end
  selected = index
  offset = target > 0 and target - 1 or 0
  ClampOffset()
  EnsureVisible()
  Sound("IG_CHARACTER_INFO_TAB")
  return true
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------

local promptsFor -- the kind the footer shows prompts for

local function Headers()
  local count = 0
  for _, entry in ipairs(entries) do
    if entry.kind == "header" then
      count = count + 1
    end
  end
  return count
end

local function UpdateFooter(entry)
  local page = pages[pageIndex]
  local kind = page and page.off and "off" or (entry and entry.kind or "none")
  local key = tostring(page and page.id) .. ":" .. kind
  if key == promptsFor then
    return
  end
  promptsFor = key
  local prompts = {}
  if kind == "off" then
    table.insert(prompts, { "PAD1", L["Turn on and reload"] })
  elseif kind == "checkbox" then
    table.insert(prompts, { "PAD1", L["Toggle"] })
  elseif kind == "button" then
    table.insert(prompts, { "PAD1", L["Press"] })
  elseif kind == "slider" or kind == "choice" then
    table.insert(prompts, { "PADDRIGHT", L["Change"] })
  end
  if kind ~= "off" and Headers() > 1 then
    table.insert(prompts, { "PADRTRIGGER", L["Next section"] })
  end
  table.insert(prompts, { "PAD2", _G.CLOSE or "Close" })
  footer:SetPrompts(prompts)
end

-- The tab row: the selected tab in a pill, a turned-off extension's tab
-- grayed, the L1/R1 glyphs at either end (dimmed at the first and last).
local function RenderTabs()
  tabRow:SetShown(#pages > 1)
  local x = 0
  for i, page in ipairs(pages) do
    local tab = tabFrames[i]
    if not tab then
      tab = CreateFrame("Button", nil, tabRow)
      tab:SetHeight(20)
      tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      tab.text:SetPoint("CENTER", -2, 0)
      tab.pill = ns.CreatePill(tab)
      tab:SetScript("OnClick", function(self)
        if self.index ~= pageIndex then
          Sound("IG_CHARACTER_INFO_TAB")
          ns.SettingsWindowShowPage(self.index)
        end
      end)
      tabFrames[i] = tab
    end
    tab.index = i
    tab.text:SetText(page.label)
    local active = i == pageIndex
    if page.off then
      tab.text:SetTextColor(0.5, 0.5, 0.5)
    else
      tab.text:SetTextColor(active and 1 or 0.6, active and 0.82 or 0.6, active and 0 or 0.6)
    end
    for _, piece in ipairs(tab.pill) do
      piece:SetShown(active)
    end
    local width = tab.text:GetStringWidth() + TAB_PADDING
    tab:SetWidth(width)
    tab:ClearAllPoints()
    tab:SetPoint("LEFT", x, 0)
    tab:Show()
    x = x + width
  end
  for i = #pages + 1, #tabFrames do
    tabFrames[i]:Hide()
  end
  tabRow:SetWidth(math.max(1, x))
  leftHint:SetText(ns.PageGlyph("PADLSHOULDER"))
  rightHint:SetText(ns.PageGlyph("PADRSHOULDER"))
  leftHint:SetAlpha(pageIndex > 1 and 1 or DIMMED)
  rightHint:SetAlpha(pageIndex < #pages and 1 or DIMMED)
end

-- A turned-off extension's page: what it does and the button.
local function RenderOff(page)
  for i = 1, visibleRows do
    rowFrames[i]:Hide()
  end
  offPanel.title:SetText(page.title or page.label)
  offPanel.notes:SetText(page.notes or "")
  if page.reason == nil or page.reason == "" or page.reason == "DISABLED" then
    offPanel.status:SetText(L["It is turned off in the addon list."])
  else
    offPanel.status:SetText(L["It could not load: %s"]:format(_G["ADDON_" .. page.reason] or page.reason))
  end
  offPanel:Show()
  cursor:ClearAllPoints()
  cursor:SetPoint("RIGHT", offPanel.button, "LEFT", ns.LIST_CURSOR_GAP, 0)
  cursor:Show()
  helpText:SetText(L["Turns it on for this character and reloads the interface."])
  scrollBar:Update(0, 1, 0)
  scrollBar:SetStickHint(false)
  UpdateFooter(nil)
end

local function Render()
  if not window then
    return
  end
  RenderTabs()
  local page = pages[pageIndex]
  if page and page.off then
    RenderOff(page)
    return
  end
  offPanel:Hide()
  for i = 1, visibleRows do
    local frame = rowFrames[i]
    local index = offset + i
    local entry = entries[index]
    frame.index = index
    frame.check:Hide()
    frame.check.mark:Hide()
    frame.value:Hide()
    frame.left:Hide()
    frame.right:Hide()
    frame.button:Hide()
    frame.line:Hide()
    frame.selection:SetShown(entry ~= nil and index == selected)
    if not entry then
      frame:Hide()
    else
      frame:Show()
      frame.label:SetText(entry.name or "")
      -- A note is plain words over the row's whole width, two lines at
      -- most; every other row keeps its label left of its control.
      local note = entry.kind == "note"
      frame.label:SetPoint("RIGHT", note and frame or frame.control, note and "RIGHT" or "LEFT", note and -10 or -8, 0)
      frame.label:SetWordWrap(note)
      if note then
        frame.label:SetFontObject("GameFontDisableSmall")
      elseif entry.kind == "header" then
        frame.label:SetFontObject("GameFontNormalLarge")
        frame.line:Show()
      else
        frame.label:SetFontObject(entry.disabled and "GameFontDisable" or "GameFontHighlight")
      end
      if entry.kind == "checkbox" then
        frame.check:Show()
        frame.check.mark:SetShown(Get(entry) and true or false)
        frame.check:SetDesaturated(entry.disabled and true or false)
      elseif entry.kind == "slider" or entry.kind == "choice" then
        frame.value:SetText(ValueText(entry))
        frame.value:SetFontObject(entry.disabled and "GameFontDisable" or "GameFontNormal")
        frame.value:Show()
        frame.left:Show()
        frame.right:Show()
        local down, up = CanStep(entry)
        frame.left:SetEnabled(down)
        frame.right:SetEnabled(up)
      elseif entry.kind == "button" then
        frame.button:SetText(ButtonText(entry))
        frame.button:SetEnabled(not entry.disabled)
        frame.button:Show()
      end
    end
  end

  local entry = entries[selected]
  local shownRow = selected > offset and selected <= offset + visibleRows and rowFrames[selected - offset]
  if shownRow and Selectable(entry) then
    cursor:ClearAllPoints()
    cursor:SetPoint("RIGHT", shownRow, "LEFT", ns.LIST_CURSOR_GAP, 0)
    cursor:Show()
  else
    cursor:Hide()
  end
  helpText:SetText(entry and entry.tooltip or "")
  scrollBar:Update(offset, visibleRows, #entries)
  scrollBar:SetStickHint(taken and #entries > visibleRows)
  UpdateFooter(entry)
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------

local function ArrowButton(parent, texture)
  local arrow = CreateFrame("Button", nil, parent)
  arrow:SetSize(ARROW_SIZE, ARROW_SIZE)
  arrow:SetNormalTexture(texture .. "-Up")
  arrow:SetPushedTexture(texture .. "-Down")
  arrow:SetDisabledTexture(texture .. "-Disabled")
  arrow:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  return arrow
end

local function CreateRow(i)
  local frame = CreateFrame("Button", nil, list)
  frame:SetHeight(ROW_HEIGHT)
  local y = -(LIST_PADDING + (i - 1) * ROW_HEIGHT)
  frame:SetPoint("TOPLEFT", LIST_PADDING, y)
  frame:SetPoint("TOPRIGHT", -LIST_PADDING, y)
  frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")

  frame.selection = frame:CreateTexture(nil, "BACKGROUND")
  frame.selection:SetAllPoints()
  ns.SkinHighlight(frame.selection)

  local control = CreateFrame("Frame", nil, frame)
  control:SetPoint("TOPRIGHT", -6, 0)
  control:SetPoint("BOTTOMRIGHT", -6, 0)
  control:SetWidth(CONTROL_WIDTH)
  frame.control = control

  frame.label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.label:SetPoint("LEFT", 10, 0)
  frame.label:SetPoint("RIGHT", control, "LEFT", -8, 0)
  frame.label:SetJustifyH("LEFT")
  frame.label:SetWordWrap(false)

  -- Under a section's name, as the game's settings headers.
  frame.line = frame:CreateTexture(nil, "ARTWORK")
  frame.line:SetHeight(1)
  frame.line:SetPoint("BOTTOMLEFT", 8, 2)
  frame.line:SetPoint("BOTTOMRIGHT", -8, 2)
  frame.line:SetColorTexture(1, 0.82, 0, 0.35)

  frame.check = control:CreateTexture(nil, "ARTWORK")
  frame.check:SetSize(CHECK_SIZE, CHECK_SIZE)
  frame.check:SetPoint("CENTER")
  frame.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
  frame.check.mark = control:CreateTexture(nil, "OVERLAY")
  frame.check.mark:SetAllPoints(frame.check)
  frame.check.mark:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")

  frame.left = ArrowButton(control, "Interface\\Buttons\\UI-SpellbookIcon-PrevPage")
  frame.left:SetPoint("LEFT", 4, 0)
  frame.right = ArrowButton(control, "Interface\\Buttons\\UI-SpellbookIcon-NextPage")
  frame.right:SetPoint("RIGHT", -4, 0)
  frame.value = control:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  frame.value:SetPoint("LEFT", frame.left, "RIGHT", 2, 0)
  frame.value:SetPoint("RIGHT", frame.right, "LEFT", -2, 0)
  frame.value:SetWordWrap(false)

  frame.button = CreateFrame("Button", nil, control, "UIPanelButtonTemplate")
  frame.button:SetSize(CONTROL_WIDTH - 20, 24)
  frame.button:SetPoint("CENTER")

  local function OnStep(dir)
    local entry = entries[frame.index]
    if Selectable(entry) then
      Select(frame.index)
      Step(entry, dir)
      Render()
    end
  end
  frame.left:SetScript("OnClick", function()
    OnStep(-1)
  end)
  frame.right:SetScript("OnClick", function()
    OnStep(1)
  end)
  frame.button:SetScript("OnClick", function()
    local entry = entries[frame.index]
    Select(frame.index)
    Activate(entry)
    Render()
  end)
  frame:SetScript("OnClick", function(_, mouseButton)
    local entry = entries[frame.index]
    if not Selectable(entry) then
      return
    end
    Select(frame.index)
    if entry.kind == "slider" or entry.kind == "choice" then
      Step(entry, mouseButton == "RightButton" and -1 or 1, entry.kind == "choice")
    else
      Activate(entry)
    end
    Render()
  end)
  -- The mouse moves the selection, so the help text follows it; the list
  -- does not scroll for it.
  frame:SetScript("OnEnter", function()
    if Selectable(entries[frame.index]) and frame.index ~= selected then
      selected = frame.index
      Render()
    end
  end)
  return frame
end

-- Controller input (below) and the window's update need these first.
local TakeController, OnUpdate, OnButtonDown, OnButtonUp

local function Create()
  local inset
  window, inset = ns.CreateWindow("TradeCatSettings", UIParent, L["TradeCat"], PORTRAIT)
  local listHeight = HEIGHT - inset.top - TABS_HEIGHT - HELP_HEIGHT - inset.bottom
  visibleRows = math.floor((listHeight - 2 * LIST_PADDING) / ROW_HEIGHT)
  local width = inset.left + LIST_WIDTH + 24 + inset.right -- 24: the scrollbar beside the list
  window:SetSize(width, HEIGHT)
  window:SetPoint("CENTER", 0, CENTER_UP)
  window:SetFrameStrata("HIGH")
  window:SetClampedToScreen(true)
  window:EnableMouse(true)
  window:Hide()
  -- Its size is a row of its own list (Window size, WindowScale.lua).
  ns.WindowScale.Attach("settings", window, { max = function(frame)
    return ns.WindowScale.MaxCentered(frame, CENTER_UP)
  end })
  table.insert(UISpecialFrames, window:GetName()) -- Escape closes it

  -- Tabs right of the portrait, centered over the list, as in Chat Links.
  tabRow = CreateFrame("Frame", nil, window)
  tabRow:SetHeight(20)
  tabRow:SetPoint("TOP", window, "TOPLEFT", inset.left + LIST_WIDTH / 2 + (inset.portrait or 0) / 2, -(inset.top + 8))
  leftHint = tabRow:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  leftHint:SetPoint("RIGHT", tabRow, "LEFT", -4, 0)
  rightHint = tabRow:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  rightHint:SetPoint("LEFT", tabRow, "RIGHT", 4, 0)

  list = ns.CreateQuestPanel(window)
  list:SetSize(LIST_WIDTH, listHeight)
  list:SetPoint("TOPLEFT", inset.left, -(inset.top + TABS_HEIGHT))
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta)
    offset = offset - delta * 3
    ClampOffset()
    Render()
  end)

  scrollBar = ns.CreateScrollIndicator(window)
  scrollBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 8, 2)
  scrollBar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 8, -4)

  helpText = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  helpText:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 6, -10)
  helpText:SetWidth(LIST_WIDTH - 12)
  helpText:SetHeight(HELP_HEIGHT - 14)
  helpText:SetJustifyH("LEFT")
  helpText:SetJustifyV("TOP")

  footer = ns.CreatePromptBar(window)
  footer:SetPoint("TOPRIGHT", window, "BOTTOMRIGHT", 0, 0)

  for i = 1, visibleRows do
    rowFrames[i] = CreateRow(i)
  end
  cursor = ns.CreateListCursor(list)
  cursor:Hide()

  -- A turned-off extension's page.
  offPanel = CreateFrame("Frame", nil, list)
  offPanel:SetAllPoints()
  offPanel:Hide()
  offPanel.title = offPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  offPanel.title:SetPoint("TOP", 0, -48)
  offPanel.title:SetWidth(LIST_WIDTH - 80)
  offPanel.notes = offPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  offPanel.notes:SetPoint("TOP", offPanel.title, "BOTTOM", 0, -14)
  offPanel.notes:SetWidth(LIST_WIDTH - 80)
  offPanel.status = offPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  offPanel.status:SetPoint("TOP", offPanel.notes, "BOTTOM", 0, -18)
  offPanel.status:SetWidth(LIST_WIDTH - 80)
  offPanel.button = CreateFrame("Button", nil, offPanel, "UIPanelButtonTemplate")
  offPanel.button:SetSize(240, 26)
  offPanel.button:SetPoint("TOP", offPanel.status, "BOTTOM", 0, -24)
  offPanel.button:SetText(L["Turn on and reload"])
  offPanel.button:SetScript("OnClick", function()
    local page = pages[pageIndex]
    if page and page.off then
      ns.TurnOnExtension(page.addon)
    end
  end)

  window:SetScript("OnUpdate", OnUpdate)
  window:SetScript("OnGamePadButtonDown", OnButtonDown)
  window:SetScript("OnGamePadButtonUp", OnButtonUp)
  window:SetScript("OnGamePadStick", function() end) -- the character stands still
  -- Setting the handlers turns input on; off until the window shows.
  pcall(window.EnableGamePadButton, window, false)
  pcall(window.EnableGamePadStick, window, false)
  window:SetScript("OnShow", function()
    promptsFor = nil
    Sound("IG_CHARACTER_INFO_OPEN")
    Render()
  end)
  window:SetScript("OnHide", function()
    TakeController(false)
    Sound("IG_CHARACTER_INFO_CLOSE")
  end)
end

---------------------------------------------------------------------------
-- Controller input: kept presses, except the ones that open menus
---------------------------------------------------------------------------

local downs = {} -- button -> true while a press we kept is down
local heldKey, heldSince, nextRepeat

-- Never in combat, either way (as the auction window): a fight starting
-- closes the window first, while the change is still allowed.
TakeController = function(on)
  if on == taken or InCombatLockdown() then
    return
  end
  taken = on
  if not on then
    ns.PassButtonThrough(window, false)
    heldKey = nil
    wipe(downs)
  end
  pcall(window.EnableGamePadButton, window, on)
  pcall(window.EnableGamePadStick, window, on)
end

-- For the button catchers on the game's windows (ns.CreateButtonCatcher):
-- while this window has the controller, they keep nothing. They sit above
-- it and would take L1/R1 on the open bags before the tabs here got them.
function ns.SettingsWindowHasController()
  return taken == true
end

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

-- Something else owns the controller now: a wheel, the main menu, or one
-- of the addon's boxes over the window.
local function ShouldYield()
  if InCombatLockdown() or (ns.AnyWheelShown and ns.AnyWheelShown()) then
    return true
  end
  if GamepadRadial and GamepadRadial:IsShown() then
    return true
  end
  for _, name in ipairs(YIELD_TO) do
    local frame = _G[name]
    if frame and frame:IsShown() then
      return true
    end
  end
  return false
end

local function SwitchPage(dir)
  local index = pageIndex + dir
  if pages[index] then
    Sound("IG_CHARACTER_INFO_TAB")
    ns.SettingsWindowShowPage(index)
  end
end

-- A press; true when it may repeat while held.
local function Press(button)
  local entry = entries[selected]
  local page = pages[pageIndex]
  if button == "PADLSHOULDER" then
    SwitchPage(-1)
  elseif button == "PADRSHOULDER" then
    SwitchPage(1)
  elseif button == "PAD2" then
    window:Hide()
  elseif page and page.off then
    if button == "PAD1" then
      Sound("IG_MAINMENU_OPTION")
      ns.TurnOnExtension(page.addon)
    end
  elseif button == "PADDUP" then
    Move(-1)
    return true
  elseif button == "PADDDOWN" then
    Move(1)
    return true
  elseif button == "PADDLEFT" or button == "PADDRIGHT" then
    if entry then
      Step(entry, button == "PADDLEFT" and -1 or 1)
    end
    return true
  elseif button == "PAD1" then
    Activate(entry)
  elseif button == "PADLTRIGGER" then
    JumpSection(-1)
  elseif button == "PADRTRIGGER" then
    JumpSection(1)
  end
  return false
end

OnButtonDown = function(self, button)
  local pass = Passed(button)
  if not ns.PassButtonThrough(self, pass) or pass then
    return
  end
  downs[button] = true
  if Press(button) then
    heldKey, heldSince, nextRepeat = button, GetTime(), GetTime() + REPEAT_DELAY
  end
  if window:IsShown() then
    Render()
  end
end

-- A kept press has its release kept too. Any other release goes on to the
-- game: its press came before the window took the controller (the wheel's
-- Cross that opened it) or was passed on.
OnButtonUp = function(self, button)
  if button == heldKey then
    heldKey = nil
  end
  local kept = downs[button]
  downs[button] = nil
  ns.PassButtonThrough(self, not kept)
end

local sinceRefresh = 0
local scrollCarry = 0

-- Read from the controller, not taken from the game's stick events (the
-- window takes those so the character stands still).
local function ScrollWithStick(elapsed)
  local _, y = ns.RightStick()
  if not y or math.abs(y) < STICK_DEADZONE then
    scrollCarry = 0
    return false
  end
  local push = (math.abs(y) - STICK_DEADZONE) / (1 - STICK_DEADZONE)
  local rate = STICK_MIN_RATE + (STICK_MAX_RATE - STICK_MIN_RATE) * math.min(1, push)
  scrollCarry = scrollCarry + rate * elapsed
  local rowsToMove = math.floor(scrollCarry)
  if rowsToMove > 0 then
    scrollCarry = scrollCarry - rowsToMove
    return Scroll(y > 0 and -rowsToMove or rowsToMove) -- pushed up: toward the top
  end
  return false
end

OnUpdate = function(_, elapsed)
  TakeController(not ShouldYield())
  if taken and ScrollWithStick(elapsed) then
    Render()
    sinceRefresh = 0
  end
  if taken and heldKey then
    if ns.IsKeyHeld(heldKey) == false then
      heldKey = nil -- let go without the release reaching us
    elseif GetTime() >= nextRepeat then
      local held = GetTime() - heldSince
      nextRepeat = GetTime() + (held >= FAST_AFTER and REPEAT_FAST or REPEAT_SLOW)
      Press(heldKey)
      Render()
      sinceRefresh = 0
    end
  end
  -- Values can change from outside (the wheel button box, the Blizzard
  -- panel, a slash command), so every row is read again now and then.
  sinceRefresh = sinceRefresh + elapsed
  if sinceRefresh >= REFRESH then
    sinceRefresh = 0
    Render()
  end
end

---------------------------------------------------------------------------
-- Opening
---------------------------------------------------------------------------

function ns.ShowSettingsWindow()
  if InCombatLockdown() then
    ns.Print(L["Not in combat"])
    return
  end
  if not window then
    Create()
  end
  pages = ns.SettingsPages()
  -- Always the first tab from the top, never where it was left last time.
  if not window:IsShown() then
    ns.SettingsWindowShowPage(1)
  else
    ns.SettingsWindowShowPage(math.min(pageIndex, #pages), true)
  end
  window:Show()
  Render()
end

-- Shows a tab, from its top (keep: an already open window keeps its place).
function ns.SettingsWindowShowPage(index, keep)
  pageIndex = math.max(1, index)
  local page = pages[pageIndex]
  entries = page and page.rows or {}
  if not keep then
    selected = FirstSelectable(1, 1) or 0
    offset = 0
  end
  EnsureVisible()
  promptsFor = nil
  Render()
end

-- A fight takes the controller back; the window can't keep it there.
ns.On("PLAYER_REGEN_DISABLED", function()
  if window and window:IsShown() then
    window:Hide()
  end
end)

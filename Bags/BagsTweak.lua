if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The bags' layout and sizes, changed on the open bags: a small panel next
-- to them, every change showing at once (docs/bags-window-plan.md, "Live
-- tweaking"). The same values are in the settings; here they are set while
-- looking at what they do.
--
-- Opened with /tradecat bags or the settings' "Adjust on the open bags"
-- button. Asked for while the bags are closed, it opens with them the next
-- time they do: opening the bags from addon code would run Blizzard's
-- controller code in the addon's name.
--
-- Controls, while the panel has the controller:
--   D-pad up/down     pick a row
--   D-pad left/right  change it (hold to repeat); the bags follow at once
--   Cross             a choice's next value
--   Square            the row back to its default
--   L2 / R2           to the bags and back, as between the game's windows
--   Circle            close
--
-- A free window in the game's row of windows (WindowRow.lua), placed by
-- itself left of the bags: it takes the controller when it opens, R2 goes
-- to the bags to try the layout with the cursor, L2 comes back. Out of
-- fights only; a fight starting closes it, and the bags closing does too.

local Layout = ns.BagsLayout
local bags = ContainerFrameCombinedBags
if not (Layout and bags and ns.WindowRow) then
  return
end

local WIDTH = 360
local ROW_HEIGHT = 28
local TITLE_HEIGHT = 30
local HELP_HEIGHT = 46
local CONTROL_WIDTH = 170
local ARROW_SIZE = 22
local REPEAT_DELAY, REPEAT_RATE = 0.4, 0.08
local REPEATABLE = { PADDUP = true, PADDDOWN = true, PADDLEFT = true, PADDRIGHT = true }

-- Passed on to the game: the main menu, the system button and the wheel's
-- buttons. Everything else is kept while the panel has the controller, or
-- Blizzard's bag buttons (Cross, Square, Triangle) would act on the item
-- under its unseen cursor.
local PASSED = { PADFORWARD = true, PADSYSTEM = true, PADSOCIAL = true }

-- The rows: the layout's settings, "The game's own" included. With that
-- one the sizes below do nothing until a layout of ours is picked again;
-- the panel and its gear button stay, so the way back is here too.
local rows = {}
for _, option in ipairs(Layout.OPTIONS) do
  local row = { option = option }
  if option.kind == "choice" then
    row.choices = {}
    for _, choice in ipairs(option.choices) do
      table.insert(row.choices, choice)
    end
  end
  table.insert(rows, row)
end

local selected = 1

---------------------------------------------------------------------------
-- Values
---------------------------------------------------------------------------

local function ChoiceIndex(row)
  local value = Layout.Get(row.option.key)
  for index, choice in ipairs(row.choices) do
    if choice[1] == value then
      return index
    end
  end
  return 1
end

local function ValueText(row)
  local option = row.option
  local value = Layout.Get(option.key)
  if option.kind == "choice" then
    return row.choices[ChoiceIndex(row)][2]
  end
  local text = option.format and option.format(value) or tostring(value)
  -- The bags widened themselves to fit the height.
  if option.key == "columns" and bags:IsShown() and Layout.columns and Layout.columns ~= value then
    text = L["%s (now %d)"]:format(text, Layout.columns)
  end
  return text
end

-- Whether the row can still go down and up.
local function CanStep(row)
  local option = row.option
  if option.kind == "choice" then
    return true, true -- wraps
  end
  local value = Layout.Get(option.key)
  return value > option.min, value < option.max
end

local function Sound(name)
  local kit = SOUNDKIT and SOUNDKIT[name]
  if kit then
    PlaySound(kit)
  end
end

local function Step(row, dir)
  local option = row.option
  if option.kind == "choice" then
    local count = #row.choices
    local index = (ChoiceIndex(row) - 1 + dir) % count + 1
    Layout.Set(option.key, row.choices[index][1])
  else
    local value = Layout.Get(option.key)
    local new = math.max(option.min, math.min(option.max, value + dir * option.step))
    if new == value then
      return false
    end
    Layout.Set(option.key, new)
  end
  Sound("U_CHAT_SCROLL_BUTTON")
  return true
end

local function Reset(row)
  local key = row.option.key
  if Layout.Get(key) ~= Layout.Default(key) then
    Layout.Set(key, Layout.Default(key))
    Sound("IG_MAINMENU_OPTION_CHECKBOX_OFF")
  end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------

-- The bag column's border (BagBar.lua's panel), so the two read as a pair.
local panel, insets = ns.CreateSkinnedFrame("tooltip", "TradeCatBagsTweak", UIParent)
panel:SetSize(WIDTH, insets.top + TITLE_HEIGHT + #rows * ROW_HEIGHT + HELP_HEIGHT + insets.bottom)
panel:SetPoint("CENTER")
panel:SetClampedToScreen(true)
panel:EnableMouse(true)
panel:Hide()
table.insert(UISpecialFrames, panel:GetName()) -- Escape closes it

local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -(insets.top + 6))
title:SetText(L["Bag layout"])

local helpText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
helpText:SetPoint("BOTTOMLEFT", insets.left + 8, insets.bottom + 4)
helpText:SetPoint("BOTTOMRIGHT", -(insets.right + 8), insets.bottom + 4)
helpText:SetHeight(HELP_HEIGHT - 8)
helpText:SetJustifyH("LEFT")
helpText:SetJustifyV("TOP")

local footer = ns.CreatePromptBar(panel)
footer:SetPoint("TOPRIGHT", panel, "BOTTOMRIGHT", 0, 0)
footer:SetPrompts({
  { "PADDRIGHT", L["Change"] }, { "PAD3", L["Default"] }, { "PAD2", _G.CLOSE or "Close" },
})

local cursor = ns.CreateListCursor(panel)
cursor:Hide()

local Render -- below; the rows' clicks need it

local function ArrowButton(parent, texture)
  local arrow = CreateFrame("Button", nil, parent)
  arrow:SetSize(ARROW_SIZE, ARROW_SIZE)
  arrow:SetNormalTexture(texture .. "-Up")
  arrow:SetPushedTexture(texture .. "-Down")
  arrow:SetDisabledTexture(texture .. "-Disabled")
  arrow:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  return arrow
end

for index, row in ipairs(rows) do
  local frame = CreateFrame("Button", nil, panel)
  frame:SetHeight(ROW_HEIGHT)
  local y = -(insets.top + TITLE_HEIGHT + (index - 1) * ROW_HEIGHT)
  frame:SetPoint("TOPLEFT", insets.left + 6, y)
  frame:SetPoint("TOPRIGHT", -(insets.right + 6), y)
  row.frame = frame

  row.selection = frame:CreateTexture(nil, "BACKGROUND")
  row.selection:SetAllPoints()
  ns.SkinHighlight(row.selection)

  local control = CreateFrame("Frame", nil, frame)
  control:SetPoint("TOPRIGHT", -2, 0)
  control:SetPoint("BOTTOMRIGHT", -2, 0)
  control:SetWidth(CONTROL_WIDTH)

  local label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  label:SetPoint("LEFT", 8, 0)
  label:SetPoint("RIGHT", control, "LEFT", -6, 0)
  label:SetJustifyH("LEFT")
  label:SetWordWrap(false)
  label:SetText(row.option.name)

  row.left = ArrowButton(control, "Interface\\Buttons\\UI-SpellbookIcon-PrevPage")
  row.left:SetPoint("LEFT", 2, 0)
  row.right = ArrowButton(control, "Interface\\Buttons\\UI-SpellbookIcon-NextPage")
  row.right:SetPoint("RIGHT", -2, 0)
  row.value = control:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  row.value:SetPoint("LEFT", row.left, "RIGHT", 2, 0)
  row.value:SetPoint("RIGHT", row.right, "LEFT", -2, 0)
  row.value:SetWordWrap(false)

  -- The mouse works too: the arrows, a click on the row (right: back).
  local function OnStep(dir)
    if InCombatLockdown() then
      return
    end
    selected = index
    Step(row, dir)
    Render()
  end
  row.left:SetScript("OnClick", function()
    OnStep(-1)
  end)
  row.right:SetScript("OnClick", function()
    OnStep(1)
  end)
  frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  frame:SetScript("OnClick", function(_, mouseButton)
    OnStep(mouseButton == "RightButton" and -1 or 1)
  end)
  frame:SetScript("OnEnter", function()
    if selected ~= index then
      selected = index
      Render()
    end
  end)
end

-- Left of the bag column, its top level with the column's, and as far
-- from it as the column is from the bags. With the column folded away:
-- that far from the bags, its top where the column's would be. It follows
-- the bags as they grow. An anchor's offsets are in the panel's own scale.
local COLUMN_TOP = 56 -- the column's top edge below the bags', in the bags' units

local function PlacePanel()
  local ratio = bags:GetEffectiveScale() / panel:GetEffectiveScale()
  local room, gap = 0, 9
  if ns.BagColumnRoom then
    room, gap = ns.BagColumnRoom()
  end
  local column = _G.TradeCatBagBar
  panel:ClearAllPoints()
  if room > 0 and column and column:IsShown() then
    panel:SetPoint("TOPRIGHT", column, "TOPLEFT", -gap * ratio, 0)
  else
    panel:SetPoint("TOPRIGHT", bags, "TOPLEFT", -gap * ratio, -COLUMN_TOP * ratio)
  end
end

-- A free window in the game's row that places itself (see the top).
ns.WindowRow.Register(panel, { place = false })

local function Active()
  return panel:IsShown() and ns.WindowRow.Has(panel)
end

Render = function()
  if not panel:IsShown() then
    return
  end
  local active = Active()
  for index, row in ipairs(rows) do
    row.selection:SetShown(index == selected)
    row.value:SetText(ValueText(row))
    local down, up = CanStep(row)
    row.left:SetEnabled(down)
    row.right:SetEnabled(up)
  end
  local row = rows[selected]
  cursor:ClearAllPoints()
  cursor:SetPoint("RIGHT", row.frame, "LEFT", ns.LIST_CURSOR_GAP, 0)
  cursor:SetShown(active)
  footer:SetShown(active)
  helpText:SetText(row.option.tooltip or "")
  PlacePanel()
end

---------------------------------------------------------------------------
-- Controller input
---------------------------------------------------------------------------

local repeatButton, repeatTimer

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

-- A press while the panel has the controller: true when it is kept.
local function Handle(button)
  if Passed(button) then
    return false
  end
  local row = rows[selected]
  if button == "PADDUP" or button == "PADDDOWN" then
    local index = selected + (button == "PADDUP" and -1 or 1)
    if rows[index] then
      selected = index
      Sound("U_CHAT_SCROLL_BUTTON")
    end
  elseif button == "PADDLEFT" then
    Step(row, -1)
  elseif button == "PADDRIGHT" then
    Step(row, 1)
  elseif button == "PAD1" then
    if row.option.kind == "choice" then
      Step(row, 1)
    end
  elseif button == "PAD3" then
    Reset(row)
  elseif button == "PAD2" then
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
  local trigger = button == "PADLTRIGGER" or button == "PADRTRIGGER"
  local handled
  if trigger then
    -- Along the game's row: to the bags and back (WindowRow.lua decides).
    handled = ns.WindowRow.Trigger(self, button)
  elseif Active() then
    handled = Handle(button)
  else
    handled = false -- the bags have the controller: every press is theirs
  end
  ns.PassButtonThrough(self, not handled)
  if handled and REPEATABLE[button] and Active() then
    repeatButton, repeatTimer = button, REPEAT_DELAY
  end
  Render()
end)

panel:SetScript("OnGamePadButtonUp", function(_, button)
  if button == repeatButton then
    repeatButton = nil
  end
end)

local wasActive

panel:SetScript("OnUpdate", function(self, elapsed)
  if not bags:IsShown() then
    self:Hide()
    return
  end
  ns.MatchBagsLayer(self) -- the bags' layer, as the bag column
  local active = Active()
  if active ~= wasActive then
    wasActive = active
    if not active then
      repeatButton = nil
    end
    Render()
  end
  if not repeatButton then
    return
  end
  if not active or ns.IsKeyHeld(repeatButton) == false then
    repeatButton = nil
    return
  end
  repeatTimer = repeatTimer - elapsed
  if repeatTimer <= 0 then
    repeatTimer = REPEAT_RATE
    Handle(repeatButton)
    Render()
  end
end)

-- Enabled once, out of combat (at load); a hidden frame gets no input.
pcall(panel.EnableGamePadButton, panel, true)

panel:SetScript("OnShow", function()
  wasActive = nil
  ns.MatchBagsLayer(panel)
  PlacePanel()
  ns.WindowRow.Opened(panel) -- it takes the controller
  Sound("IG_CHARACTER_INFO_OPEN")
  Render()
end)

panel:SetScript("OnHide", function(self)
  repeatButton = nil
  ns.PassButtonThrough(self, false)
  ns.WindowRow.Closed(panel)
  Sound("IG_CHARACTER_INFO_CLOSE")
end)

-- A fight takes the controller back; the panel can't keep it there.
ns.On("PLAYER_REGEN_DISABLED", function()
  if panel:IsShown() then
    panel:Hide()
  end
end)

---------------------------------------------------------------------------
-- Opening
---------------------------------------------------------------------------

local pending -- asked for while the bags were closed

local function Open()
  if InCombatLockdown() then
    ns.Print(L["Not in combat"])
    return
  end
  if not Layout.Usable() then
    return -- no controller UI: the bags are the game's alone
  end
  -- The settings window takes the controller while it is up.
  local settings = _G.TradeCatSettings
  if settings and settings:IsShown() then
    settings:Hide()
  end
  if not bags:IsShown() then
    pending = true
    ns.Print(L["Open your bags: the panel opens with them."])
    return
  end
  pending = nil
  selected = 1
  panel:Show()
end

function ns.OpenBagsTweak()
  if panel:IsShown() then
    return
  end
  Open()
end

bags:HookScript("OnShow", function()
  if not pending then
    return
  end
  -- A frame later: outside Blizzard's own opening of the bags.
  C_Timer.After(0, function()
    if pending and bags:IsShown() and not InCombatLockdown() then
      Open()
    end
  end)
end)

---------------------------------------------------------------------------
-- The header's button
---------------------------------------------------------------------------

-- A button in the bags' header, right of the search box: Cross (or a
-- click) on it opens the panel. Like BagBar.lua's fold button and
-- BagSort.lua's sort button it is no child of the bags (the cursor would
-- read an addon button's fields in its grid, see BagSort.lua): it lives on
-- UIParent, drawn over the bags, and the cursor comes to it over jump
-- overrides: Up from the item under it, or Right from the sort button
-- (from the fold button when the sort button is off), past the search box.
-- Down and Left go back. Out of fights only, as the panel.
local HEADER = ns.BagHeader
local DIR = SMART_NAV_INPUT_DIRECTION
local CROSS = "PAD1"

local opener = CreateFrame("Button", "TradeCatBagLayoutButton", UIParent)
opener:SetSize(HEADER.width, HEADER.height)
opener:RegisterForClicks("LeftButtonUp")
opener:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
opener:GetHighlightTexture():SetSize(24, 23)
opener:GetHighlightTexture():ClearAllPoints()
opener:GetHighlightTexture():SetPoint("CENTER")
opener:Hide()

local openerFrame = opener:CreateTexture(nil, "BACKGROUND")
openerFrame:SetAllPoints()
if ns.AtlasExists("common-button-square-gray-up") then
  openerFrame:SetAtlas("common-button-square-gray-up")
else
  openerFrame:Hide()
end
local openerIcon = opener:CreateTexture(nil, "ARTWORK")
openerIcon:SetPoint("CENTER")
openerIcon:SetSize(HEADER.height - 10, HEADER.height - 10)
-- Picked by eye from /tradecat icons gear (user, 2026-11-29); an item icon,
-- so without its border, like the bag on the fold button.
openerIcon:SetTexture("Interface\\Icons\\Trade_Engineering")
openerIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local function OpenerOn()
  return Layout.Usable() and bags:IsShown() and ns.GamepadUI()
end

-- For BagSort.lua and BagBar.lua: the button while it shows, and how much
-- of the header it takes (the search box starts right of it).
function ns.BagLayoutButton()
  return OpenerOn() and opener or nil
end

function ns.BagLayoutWidth()
  return OpenerOn() and (HEADER.width + HEADER.spacing) or 0
end

-- The button's left edge from the bags': it ends where the search box did.
local SEARCH_RIGHT = 12
local function OpenerLeft()
  return bags:GetWidth() - SEARCH_RIGHT - HEADER.width
end

---------------------------------------------------------------------------
-- The header row: the cursor's way to the buttons beside the search box
---------------------------------------------------------------------------

-- The header's buttons (BagBar.lua's fold, BagSort.lua's Clean Up, the All
-- Items button of BagsViewer.lua, this gear) aren't in the cursor's grid.
-- All the jumps to and from them are set here, in one place, as one row
-- above the items (user, 2026-12-01):
--   * Up from every item of the top row goes to the header button nearest
--     above it; under the search box, to the nearer of the two beside it.
--     So every button can be reached, whatever is under it (a short
--     section may leave nothing under a button).
--   * Down from a header button goes to the top row's item nearest under
--     it, Up round to the bottom row's (the game's own wrap from the top
--     row to the bottom one, one step later).
--   * Left and Right go along the header; Right from the last one stays.
--   * Left from the first header button (the fold button) goes to the
--     bag column's top button while the column shows (BagBar.lua), else to
--     the bags' portrait (the game's button in the top left corner). The
--     portrait is never reached from an item: only from there, or Up from
--     the column's top button (user, 2026-12-01).
-- Overrides set by an addon are refused in a fight, so they are dropped
-- while one lasts and set again after it.
local headerLinks = {} -- { button, direction, target }

local function CanLinkHeader()
  return DIR and SmartNavigation_AddJumpNavigationOverride
    and SmartNavigation_ClearJumpNavigationOverridesInDirection and not InCombatLockdown()
end

local function Override(button, direction)
  return button["smartNavigationOverride-" .. (direction.dirKey or "")]
end

local function UnlinkHeader()
  if not CanLinkHeader() then
    return
  end
  for _, link in ipairs(headerLinks) do
    -- Only while it is still ours (the other files set overrides on items too).
    if Override(link[1], link[2]) == link[3] then
      SmartNavigation_ClearJumpNavigationOverridesInDirection(link[1], link[2])
    end
  end
  wipe(headerLinks)
end

-- target true: the cursor stays put in that direction.
local function HeaderLink(button, direction, target)
  if button and target and button ~= target then
    SmartNavigation_AddJumpNavigationOverride(button, direction, target)
    headerLinks[#headerLinks + 1] = { button, direction, target }
  end
end

-- The header's buttons that show, left to right.
local function HeaderButtons()
  local list = {}
  local sort = _G.TradeCatBagSortButton
  for _, button in ipairs({
    ns.BagFoldButton and ns.BagFoldButton() or false,
    sort and sort:IsShown() and sort or false,
    ns.BagItemsButton and ns.BagItemsButton() or false,
    OpenerOn() and opener or false,
  }) do
    if button and button:IsShown() then
      list[#list + 1] = button
    end
  end
  return list
end

-- A button's middle across the screen (the header's buttons sit on
-- UIParent, the items in the bags: both at the bags' scale, but measured
-- the same way to be sure).
local function Middle(button)
  local x = button:GetCenter()
  return x and x * button:GetEffectiveScale() or nil
end

-- The top and the bottom row of items: our layout's first and last row
-- (its slots, not the dim fillers); the game's own, by column.
local function EdgeRows()
  local lines = Layout.rows or {}
  if Layout.Active() and #lines > 0 then
    local top, bottom = {}, {}
    for column, button in ipairs(lines[1].buttons) do
      if lines[1].real[column] then
        top[#top + 1] = button
      end
    end
    local last = lines[#lines]
    for column, button in ipairs(last.buttons) do
      if last.real[column] then
        bottom[#bottom + 1] = button
      end
    end
    return top, bottom
  end
  if not bags.EnumerateValidItems then
    return {}, {}
  end
  -- The game's own: the highest and the lowest item of each column (its
  -- top row may be short on the left).
  local highest, lowest = {}, {}
  for _, item in bags:EnumerateValidItems() do
    if item:IsVisible() then
      local x, y = item:GetCenter()
      if x and y then
        local scale = item:GetEffectiveScale()
        local column = math.floor(x * scale / 4 + 0.5) -- a column's items share their middle
        y = y * scale
        if not highest[column] or y > highest[column][2] then
          highest[column] = { item, y }
        end
        if not lowest[column] or y < lowest[column][2] then
          lowest[column] = { item, y }
        end
      end
    end
  end
  local top, bottom = {}, {}
  for _, entry in pairs(highest) do
    top[#top + 1] = entry[1]
  end
  for _, entry in pairs(lowest) do
    bottom[#bottom + 1] = entry[1]
  end
  return top, bottom
end

-- Of list, the button whose middle is nearest x (the left one of two as near).
local function Nearest(list, x)
  local best, bestDistance
  for _, button in ipairs(list) do
    local middle = Middle(button)
    if middle and x then
      local distance = math.abs(middle - x)
      if not best or distance < bestDistance - 0.5 then
        best, bestDistance = button, distance
      end
    end
  end
  return best
end

local function LinkHeader()
  UnlinkHeader()
  if not CanLinkHeader() or not bags:IsShown() then
    return
  end
  local header = HeaderButtons()
  if #header == 0 then
    return
  end
  local top, bottom = EdgeRows()
  local column = ns.BagColumnTop and ns.BagColumnTop()
  local portrait = bags.PortraitButton
  for index, button in ipairs(header) do
    local x = Middle(button)
    HeaderLink(button, DIR.DOWN, Nearest(top, x) or true)
    HeaderLink(button, DIR.UP, Nearest(bottom, x) or true)
    HeaderLink(button, DIR.LEFT, header[index - 1] or column or portrait or true)
    HeaderLink(button, DIR.RIGHT, header[index + 1] or true)
  end
  for _, item in ipairs(top) do
    HeaderLink(item, DIR.UP, Nearest(header, Middle(item)))
  end
  -- The portrait: Right to the first header button, Down to the bag
  -- column's top button (or the items when the column is folded).
  if portrait then
    HeaderLink(portrait, DIR.RIGHT, header[1])
    HeaderLink(portrait, DIR.DOWN, column or Nearest(top, Middle(portrait)) or header[1])
  end
end

-- From all four header buttons' files and after every layout: what shows
-- and what is under it may have changed.
function ns.LinkBagHeader()
  local ok, err = pcall(LinkHeader)
  if not ok then
    ns.RecordError("bag header links: " .. tostring(err))
  end
end

-- For BagBar.lua: the header button nearest above a button (its bag
-- column's, when the bags have no portrait).
function ns.BagHeaderAbove(button)
  return Nearest(HeaderButtons(), Middle(button))
end

-- For the tests: where Up from the top row's items goes, and how many.
function ns.BagHeaderState()
  local top = EdgeRows()
  local reached = {}
  for _, item in ipairs(top) do
    local target = Override(item, DIR.UP)
    if type(target) == "table" then
      reached[target] = true
    end
  end
  local header = HeaderButtons()
  local count = 0
  for _, button in ipairs(header) do
    if reached[button] then
      count = count + 1
    end
  end
  return #header, count, #top
end

-- From BagSort.lua's refresh and after every layout.
function ns.UpdateBagLayoutButton()
  local show = OpenerOn()
  if show then
    ns.RaiseAboveBags(opener)
    opener:ClearAllPoints()
    opener:SetPoint("TOPLEFT", bags, "TOPLEFT", OpenerLeft(), -HEADER.top)
  end
  opener:SetShown(show)
  if ns.PlaceBagItemsButton then
    ns.PlaceBagItemsButton() -- BagsViewer.lua: shown before Left is linked to it
  end
  ns.LinkBagHeader()
end

opener:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip_SetTitle(GameTooltip, L["Bag layout"], HIGHLIGHT_FONT_COLOR)
  GameTooltip:Show()
end)
opener:SetScript("OnLeave", GameTooltip_Hide)
opener:SetScript("OnClick", function()
  if panel:IsShown() then
    panel:Hide()
  else
    Open()
  end
end)

local function CursorOnOpener()
  -- The cursor's last button stays selected when the focus leaves the windows.
  return ns.UIFocused() and ns.NavButton() == opener
end

-- Cross while the cursor is on the button; up only then.
local openerCatcher = ns.CreateButtonCatcher(function(button)
  if button == CROSS and not InCombatLockdown() and CursorOnOpener() and not panel:IsShown() then
    opener:Click()
    return true
  end
  return false
end)

opener:SetScript("OnUpdate", function()
  local want = CursorOnOpener() and not InCombatLockdown() and not panel:IsShown()
  if want ~= openerCatcher:IsShown() and not openerCatcher.kept then
    openerCatcher:SetShown(want)
  end
end)
opener:SetScript("OnHide", function()
  openerCatcher:Hide()
end)

ns.On("PLAYER_REGEN_DISABLED", function()
  openerCatcher:Hide()
  UnlinkHeader()
end)
ns.On("PLAYER_REGEN_ENABLED", function()
  ns.UpdateBagLayoutButton()
end)
bags:HookScript("OnHide", function()
  opener:Hide()
end)

ns.RegisterCommand("bags", "the bags' layout: 'bags' opens the panel next to the open bags, 'bags reset' sets every size back", function(arg)
  arg = (arg or ""):lower()
  if arg == "reset" then
    for _, option in ipairs(Layout.OPTIONS) do
      if option.key ~= "layout" and ns.db.bags then
        ns.db.bags[option.key] = Layout.Default(option.key)
      end
    end
    Layout.Apply()
    Render()
    ns.Print(L["The bags' sizes are back to their defaults."])
  elseif panel:IsShown() then
    panel:Hide()
  else
    Open()
  end
end)

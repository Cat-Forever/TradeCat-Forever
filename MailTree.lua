if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The mail recipients as a menu with flyouts instead of a wheel
-- (ns.db.mail.style = "list"), built like Blizzard's dropdown menus (the
-- Friends list's Filter > Status, for one): Triangle on the recipient box
-- opens a menu right under the box with the groups (Characters, Friends,
-- Whispers, Guild, Recent), each with an arrow, and the selected group's
-- names fly out to the right of it.
--   D-pad up/down       select (hold to repeat)
--   D-pad right, Cross  into the names / pick the name
--   D-pad left, Circle  back to the groups (Circle on the groups closes)
--   L1 / R1             previous / next group
--   Square              forget a remembered name, as on the wheel
--   Triangle            switch to the wheel (Mail.lua, SwitchRecipientPicker)
--   wheel button        opens the wheel (the menu closes)
-- Mouse: hover selects, click picks, right-click forgets.
--
-- The look is Blizzard's menu style (Skin.lua, "menu").
--
-- The names, the filling of the box and the Triangle catcher are in
-- Mail.lua (ns.MailRecipients).

local ROW_HEIGHT = 20
local VISIBLE_NAMES = 14
local ROOT_MIN_WIDTH = 110
local SUB_MIN_WIDTH, SUB_MAX_WIDTH = 150, 340
local GAP = 12 -- between the name and the detail on its right
local REPEAT_DELAY = 0.35
local REPEAT_RATE = 0.07
local ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow"
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"
local MORE_UP = "Interface\\Buttons\\Arrow-Up-Up"
local MORE_DOWN = "Interface\\Buttons\\Arrow-Down-Up"

local function R()
  return ns.MailRecipients
end

local function CreatePanel(name, parent)
  local panel, inset = ns.CreateSkinnedFrame("menu", name, parent)
  panel:SetFrameStrata("DIALOG")
  panel:SetClampedToScreen(true)
  panel:EnableMouse(true)
  panel.inset = inset
  return panel
end

local function CreateRow(panel, i)
  local row = CreateFrame("Button", nil, panel)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("TOPLEFT", panel.inset.left, -(panel.inset.top + (i - 1) * ROW_HEIGHT))
  row:SetPoint("TOPRIGHT", -panel.inset.right, -(panel.inset.top + (i - 1) * ROW_HEIGHT))
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

  row.highlight = row:CreateTexture(nil, "BACKGROUND")
  row.highlight:SetAllPoints()
  row.highlight:SetBlendMode("ADD")
  row.highlight:SetTexture(HIGHLIGHT)
  row.highlight:Hide()

  row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.text:SetPoint("LEFT")
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)

  row.detail = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  row.detail:SetJustifyH("RIGHT")
  row.index = i
  return row
end

-- The groups.
local root = CreatePanel("TradeCatRecipientList", UIParent)
root:Hide()
table.insert(UISpecialFrames, root:GetName()) -- Escape closes it

local rootRows = {}
for i = 1, 8 do
  local row = CreateRow(root, i)
  row.arrow = row:CreateTexture(nil, "ARTWORK")
  row.arrow:SetSize(16, 16)
  row.arrow:SetPoint("RIGHT")
  row.arrow:SetTexture(ARROW)
  row.detail:SetPoint("RIGHT", row.arrow, "LEFT", -2, 0)
  rootRows[i] = row
end

local emptyText = root:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
emptyText:SetPoint("TOPLEFT", root.inset.left, -root.inset.top)
emptyText:SetWidth(220)
emptyText:SetJustifyH("LEFT")
emptyText:SetText(L["No other characters, friends or recent recipients known yet."])

-- The names of the selected group, to the right of it.
local sub = CreatePanel(nil, root)
local subRows = {}
for i = 1, VISIBLE_NAMES do
  local row = CreateRow(sub, i)
  row.detail:SetPoint("RIGHT")
  subRows[i] = row
end

local moreUp = sub:CreateTexture(nil, "OVERLAY")
moreUp:SetSize(12, 12)
moreUp:SetPoint("TOP", 0, -1)
moreUp:SetTexture(MORE_UP)
local moreDown = sub:CreateTexture(nil, "OVERLAY")
moreDown:SetSize(12, 12)
moreDown:SetPoint("BOTTOM", 0, 1)
moreDown:SetTexture(MORE_DOWN)

-- The buttons, under the lower of the two panels.
local hint = ns.CreateSkinnedFrame("tooltip", nil, root)
hint:SetFrameStrata("DIALOG")
hint:SetHeight(26)
local hintText = hint:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
hintText:SetPoint("LEFT", 12, 0)

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

local groups = {} -- { { group = GROUPS item, names = { entry, ... } }, ... }, the ones with names
local groupIndex = 1
local lastGroup -- key of the group selected last; kept between openings this session
local inNames = false -- the focus: the names, or the groups
local nameIndex = 1
local offset = 0

local function Build()
  local collected = R().Collect()
  wipe(groups)
  for _, group in ipairs(R().GROUPS) do
    local names = collected[group.key]
    if #names > 0 then
      table.insert(groups, { group = group, names = names })
    end
  end
end

local function CurrentGroup()
  return groups[groupIndex]
end

local function SelectedEntry()
  local current = CurrentGroup()
  return inNames and current and current.names[nameIndex]
end

local function Removable(entry)
  return entry and entry.remove ~= nil and not entry.online
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------

local function UpdateHint(names)
  local G = ns.KeyGlyph
  local parts = {}
  if inNames then
    table.insert(parts, G("PAD1") .. " " .. L["Pick"])
    if Removable(SelectedEntry()) then
      table.insert(parts, G("PAD3") .. " " .. L["Remove"])
    end
    table.insert(parts, G("PADLSHOULDER") .. G("PADRSHOULDER") .. " " .. L["Group"])
    table.insert(parts, G("PAD2") .. " " .. L["Back"])
    table.insert(parts, ("|cffaaaaaa%d/%d|r"):format(nameIndex, #names))
  else
    if #groups > 0 then
      table.insert(parts, G("PAD1") .. " " .. L["Open"])
    end
    table.insert(parts, G("PAD4") .. " " .. L["Wheel"])
    table.insert(parts, G("PAD2") .. " " .. L["Close"])
  end
  hintText:SetText(table.concat(parts, "   "))
  hint:SetWidth(hintText:GetStringWidth() + 24)
end

local function RenderRoot()
  local width = ROOT_MIN_WIDTH
  for i, row in ipairs(rootRows) do
    local entry = groups[i]
    if entry then
      row.text:SetText(entry.group.label)
      row.detail:SetText(#entry.names)
      row.highlight:SetShown(i == groupIndex)
      row.highlight:SetAlpha(inNames and 0.5 or 1) -- the open group, dimmed while the focus is on its names
      row:Show()
      width = math.max(width, row.text:GetStringWidth() + row.detail:GetStringWidth() + 16 + GAP + 4)
    else
      row:Hide()
    end
  end
  local inset = root.inset
  emptyText:SetShown(#groups == 0)
  if #groups == 0 then
    root:SetSize(emptyText:GetWidth() + inset.left + inset.right, emptyText:GetStringHeight() + inset.top + inset.bottom)
  else
    root:SetSize(width + inset.left + inset.right, #groups * ROW_HEIGHT + inset.top + inset.bottom)
  end
end

-- Returns how far the names panel reaches below the top of the groups panel.
local function RenderSub()
  local current = CurrentGroup()
  if not current then
    sub:Hide()
    return 0
  end
  local names = current.names
  local shown = math.min(#names, VISIBLE_NAMES)
  nameIndex = math.max(1, math.min(nameIndex, #names))
  if nameIndex <= offset then
    offset = nameIndex - 1
  elseif nameIndex > offset + shown then
    offset = nameIndex - shown
  end
  offset = math.max(0, math.min(offset, #names - shown))

  local width = SUB_MIN_WIDTH
  for i, row in ipairs(subRows) do
    local entry = names[offset + i]
    if i <= shown and entry then
      local name = entry.display or entry.name
      if entry.online then
        name = "|cff80ff80" .. name .. "|r"
      end
      row.text:SetText(name)
      row.detail:SetText(entry.detail or "")
      row.highlight:SetShown(inNames and offset + i == nameIndex)
      row:Show()
      width = math.max(width, row.text:GetStringWidth() + GAP + row.detail:GetStringWidth())
    else
      row:Hide()
    end
  end
  width = math.min(width, SUB_MAX_WIDTH)
  for _, row in ipairs(subRows) do
    row.text:SetPoint("RIGHT", row, "RIGHT", -(row.detail:GetStringWidth() + GAP), 0)
  end
  moreUp:SetShown(offset > 0)
  moreDown:SetShown(offset + shown < #names)

  local inset = sub.inset
  local height = shown * ROW_HEIGHT + inset.top + inset.bottom
  sub:SetSize(width + inset.left + inset.right, height)
  -- Next to its group, the first name level with the group's name.
  local anchor = rootRows[groupIndex]
  sub:ClearAllPoints()
  sub:SetPoint("TOPLEFT", anchor, "TOPRIGHT", root.inset.right + 6, inset.top)
  sub:Show()
  return (groupIndex - 1) * ROW_HEIGHT + root.inset.top - inset.top + height
end

local function Render()
  groupIndex = math.max(1, math.min(groupIndex, #groups))
  RenderRoot()
  local subReach = RenderSub()
  local current = CurrentGroup()
  UpdateHint(current and current.names or {})
  hint:ClearAllPoints()
  if subReach > root:GetHeight() then
    hint:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -6)
  else
    hint:SetPoint("TOPLEFT", root, "BOTTOMLEFT", 0, -6)
  end
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

local function SelectGroup(index)
  if #groups == 0 then
    return
  end
  local wrapped = (index - 1) % #groups + 1
  if wrapped ~= groupIndex then
    groupIndex = wrapped
    nameIndex, offset = 1, 0
  end
  lastGroup = groups[groupIndex].group.key
  Render()
end

local function SelectName(index)
  local current = CurrentGroup()
  if current then
    inNames = true
    nameIndex = math.max(1, math.min(index, #current.names))
    Render()
  end
end

local function Move(delta)
  if inNames then
    SelectName(nameIndex + delta)
  elseif #groups > 0 then
    SelectGroup(math.max(1, math.min(groupIndex + delta, #groups)))
  end
end

local function Pick()
  local entry = SelectedEntry()
  if entry then
    root:Hide()
    R().Fill(entry)
  end
end

-- D-pad right and Cross: into the names; Cross on a name picks it.
local function Forward(pick)
  if inNames then
    if pick then
      Pick()
    end
  elseif CurrentGroup() then
    SelectName(nameIndex)
  end
end

-- D-pad left and Circle: back to the groups; Circle there closes.
local function Back(close)
  if inNames then
    inNames = false
    Render()
  elseif close then
    root:Hide()
  end
end

local function RemoveSelected()
  local entry = SelectedEntry()
  if not Removable(entry) then
    return
  end
  local key = CurrentGroup().group.key
  entry.remove()
  Build()
  -- The same group, or the one now in its place.
  for i, current in ipairs(groups) do
    if current.group.key == key then
      groupIndex = i
    end
  end
  if not (groups[groupIndex] and groups[groupIndex].group.key == key) then
    inNames = false -- that was its last name: the group is gone
  end
  Render()
end

for _, row in ipairs(rootRows) do
  row:SetScript("OnEnter", function(self)
    inNames = false
    SelectGroup(self.index)
  end)
  row:SetScript("OnClick", function(self)
    SelectGroup(self.index)
    Forward(false)
  end)
end

for _, row in ipairs(subRows) do
  row:SetScript("OnEnter", function(self)
    SelectName(offset + self.index)
  end)
  row:SetScript("OnClick", function(self, mouse)
    SelectName(offset + self.index)
    if mouse == "RightButton" then
      RemoveSelected()
    else
      Pick()
    end
  end)
end

sub:EnableMouseWheel(true)
sub:SetScript("OnMouseWheel", function(_, delta)
  SelectName(nameIndex - delta)
end)

---------------------------------------------------------------------------
-- Controller input (only while the menu is open)
---------------------------------------------------------------------------

local REPEATABLE = { PADDUP = true, PADDDOWN = true }
local repeatButton, repeatTimer

local function HandleButton(button)
  if button == "PADDUP" then
    Move(-1)
  elseif button == "PADDDOWN" then
    Move(1)
  elseif button == "PADDRIGHT" then
    Forward(false)
  elseif button == "PADDLEFT" then
    Back(false)
  elseif button == "PAD1" then
    Forward(true)
  elseif button == "PAD2" then
    Back(true)
  elseif button == "PAD3" then
    RemoveSelected()
  elseif button == "PADLSHOULDER" then
    SelectGroup(groupIndex - 1)
  elseif button == "PADRSHOULDER" then
    SelectGroup(groupIndex + 1)
  elseif button == "PAD4" then
    ns.SwitchRecipientPicker() -- to the wheel, as Triangle in the wheel comes here
  elseif ns.IsWheelKey(button) then
    -- The wheel's: it goes on and opens the wheel, and the menu closes, as
    -- the game's menus do when something else is used.
    root:Hide()
    return false
  else
    return false -- not ours: goes on to the game
  end
  return true
end

root:SetScript("OnGamePadButtonDown", function(self, button)
  if not ns.PassButtonThrough(self, not HandleButton(button)) then
    self:Hide() -- in combat: can't pass it on, so get out of the way
  end
  if REPEATABLE[button] then
    repeatButton, repeatTimer = button, REPEAT_DELAY
  end
end)

root:SetScript("OnGamePadButtonUp", function(_, button)
  if button == repeatButton then
    repeatButton = nil
  end
end)

root:SetScript("OnUpdate", function(_, elapsed)
  if not repeatButton then
    return
  end
  repeatTimer = repeatTimer - elapsed
  if repeatTimer <= 0 then
    repeatTimer = REPEAT_RATE
    HandleButton(repeatButton)
  end
end)

-- Enabled once and never switched off, as the links menu does (a hidden
-- frame gets no input anyway).
pcall(root.EnableGamePadButton, root, true)

root:SetScript("OnShow", function(self)
  self:ClearAllPoints()
  if SendMailNameEditBox then
    self:SetPoint("TOPLEFT", SendMailNameEditBox, "BOTTOMLEFT", -6, -4)
  else
    self:SetPoint("CENTER")
  end
  Build()
  -- On the group picked from last time, in the groups.
  groupIndex, nameIndex, offset, inNames = 1, 1, 0, false
  for i, current in ipairs(groups) do
    if current.group.key == lastGroup then
      groupIndex = i
    end
  end
  Render()
  R().Refresh() -- the Triangle catcher steps aside while the menu is up
end)

root:SetScript("OnHide", function(self)
  ns.PassButtonThrough(self, false)
  repeatButton = nil
  R().Refresh()
end)

ns.OnInit(function()
  if EventRegistry then
    EventRegistry:RegisterCallback("Gamepad.ShowMainMenu", function()
      root:Hide()
    end, root)
  end
end)

function ns.OpenRecipientList()
  root:Show()
end

function ns.HideRecipientList()
  root:Hide()
end

function ns.RecipientListShown()
  return root:IsShown()
end

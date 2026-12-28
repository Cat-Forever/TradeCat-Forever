if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- A focused search EditBox, recent searches and optional controller keys.
-- Let the client handle editing, paste and IME composition. The caller
-- still routes controller buttons here while the popup is visible.
--
--   D-pad      move the cursor (held, it keeps moving)
--   Cross      search the field or the selected recent, or type a letter
--   Triangle   delete the last letter
--   Square     search for the text
--   Circle     close, the search as it was
--
--   ns.Keyboard.Show(o)   o = {
--       owner     who shows it (ns.Keyboard.Owner() tells them apart)
--       over      the frame it belongs to: its scale, and its middle unless
--                 place is given
--       place     fn(popup): anchors the popup itself
--       dim       false: nothing behind it is darkened
--       skin      "dialog" (the default) or "tooltip", the bag column's border
--       text      the text to start from
--       maxLength the most letters (40)
--       maxBytes  additional byte limit (auction house)
--       recents   the list of last searches to show and add to, or none
--       onChange  fn(text) after each letter
--       onSearch  fn(text)
--       onClose   fn() }
--   ns.Keyboard.Hide() / IsShown() / Owner()
--   ns.Keyboard.Prompts()                 buttons for the window's footer
--   ns.Keyboard.Press(button, held)       true: it is up and took it
--   ns.Keyboard.Remember(text, recents)   adds text to a list of searches

local KEY, KEY_GAP = 30, 2
local RECENT_ROW = 20
local RECENTS_SHOWN, RECENTS_KEPT = 5, 15
local MAX_LENGTH = 40

-- QWERTY, or QWERTZ with the umlauts for German clients.
local locale = GetLocale()
local LETTERS = {
  { "q", "w", "e", "r", "t", "y", "u", "i", "o", "p" },
  { "a", "s", "d", "f", "g", "h", "j", "k", "l", "'" },
  { "z", "x", "c", "v", "b", "n", "m", "-", ":", "." },
}
if locale == "deDE" then
  LETTERS = {
    { "q", "w", "e", "r", "t", "z", "u", "i", "o", "p", "ü" },
    { "a", "s", "d", "f", "g", "h", "j", "k", "l", "ö", "ä" },
    { "y", "x", "c", "v", "b", "n", "m", "ß", "-", ":", "'" },
  }
end
local COLUMNS = #LETTERS[1]
local WIDTH_KEYS = COLUMNS * KEY + (COLUMNS - 1) * KEY_GAP

local K = {}
ns.Keyboard = K

-- The old bagKeyboard flag defaulted to true, including on Chinese clients.
-- Don't carry that default over to the new, shared preference.
K.DEFAULT_LETTER_KEYS = locale ~= "zhCN" and locale ~= "zhTW"
ns.OnInit(function()
  if ns.db.searchLetterKeys == nil then
    ns.db.searchLetterKeys = K.DEFAULT_LETTER_KEYS and ns.db.bagKeyboard ~= false
  end
end)

local popup = CreateFrame("Frame", "TradeCatKeyboard", UIParent)

-- Its look, by who shows it: "dialog" over a window (the auction house),
-- "tooltip" beside the bags, the border of the bag column and its options
-- panel. Both are made at load and one shows.
local skins = {}
for _, style in ipairs({ "dialog", "tooltip" }) do
  local frame, styleInsets = ns.CreateSkinnedFrame(style, nil, popup)
  frame:SetAllPoints()
  frame:Hide()
  skins[style] = { frame = frame, insets = styleInsets }
end
-- The text and the keys, above either look.
local content = CreateFrame("Frame", nil, popup)
content:SetAllPoints()
content:SetFrameLevel(popup:GetFrameLevel() + 10)
popup:SetFrameStrata("FULLSCREEN_DIALOG")
popup:SetToplevel(true)
popup:SetClampedToScreen(true)
popup:EnableMouse(true)
popup:Hide()

local dim = CreateFrame("Frame", nil, UIParent)
dim:SetFrameStrata("DIALOG")
dim:EnableMouse(true)
dim:Hide()
local dimTexture = dim:CreateTexture(nil, "BACKGROUND")
dimTexture:SetAllPoints()
dimTexture:SetColorTexture(0, 0, 0, 0.6)

local PAD = 14

local box = CreateFrame("EditBox", "TradeCatSearchEditBox", content)
box:SetAutoFocus(false)
box:EnableMouse(true)
box:SetFontObject("GameFontHighlight")
box:SetTextInsets(20, 8, 0, 0)
box:SetHeight(26)
box:SetWidth(WIDTH_KEYS)
ns.CreatePill(box)
local icon = box:CreateTexture(nil, "ARTWORK")
icon:SetSize(12, 12)
icon:SetPoint("LEFT", 2, -1)
if ns.AtlasExists("common-search-magnifyingglass") then
  icon:SetAtlas("common-search-magnifyingglass")
else
  icon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
end
local recentTitle = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
recentTitle:SetText(L["Recent searches"])
local hint = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
local HINT_GLYPH = 24
local grid = CreateFrame("Frame", nil, content)
grid:SetAllPoints()

local function CreateCell(parent, width, height, kind)
  local cell = CreateFrame(kind or "Frame", nil, parent)
  cell:SetSize(width, height)
  cell.back = cell:CreateTexture(nil, "BACKGROUND")
  cell.back:SetAllPoints()
  cell.back:SetColorTexture(1, 1, 1, 0.06)
  cell.selection = cell:CreateTexture(nil, "BORDER")
  cell.selection:SetAllPoints()
  ns.SkinHighlight(cell.selection)
  cell.selection:Hide()
  cell.text = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  cell.text:SetPoint("CENTER")
  return cell
end

-- Without the letter grid, the input itself is the first controller row.
local recentCells, keyRows, bottomCells = {}, {}, {}

for i = 1, RECENTS_SHOWN do
  local cell = CreateCell(content, WIDTH_KEYS, RECENT_ROW, "Button")
  cell:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  cell.back:Hide()
  cell.text:ClearAllPoints()
  cell.text:SetPoint("LEFT", 8, 0)
  cell.text:SetPoint("RIGHT", -8, 0)
  cell.text:SetJustifyH("LEFT")
  cell.text:SetWordWrap(false)
  cell.text:SetFontObject("GameFontNormalSmall")
  recentCells[i] = cell
end

for r, letters in ipairs(LETTERS) do
  keyRows[r] = {}
  for c, letter in ipairs(letters) do
    local cell = CreateCell(grid, KEY, KEY)
    cell.text:SetText(letter)
    cell.letter = letter
    keyRows[r][c] = cell
  end
end

local BOTTOM = {
  { action = "space", label = L["Space"], glyph = nil },
  { action = "delete", label = _G.DELETE or L["Delete"], glyph = "PAD4" },
  { action = "search", label = _G.SEARCH or "Search", glyph = "PAD3" },
}
local bottomWidth = (WIDTH_KEYS - 2 * KEY_GAP) / #BOTTOM
for i, entry in ipairs(BOTTOM) do
  local cell = CreateCell(grid, bottomWidth, KEY)
  cell.action = entry.action
  cell.label, cell.glyph = entry.label, entry.glyph
  bottomCells[i] = cell
end

local state = {} -- the options of K.Show
local row, column = 1, 1
local rows = {} -- built on show: the cell lists in view

local NO_RECENTS = {}

local function Recents()
  return state.recents or NO_RECENTS
end

function K.Remember(search, recents)
  if not search or search == "" or not recents then
    return
  end
  for index = #recents, 1, -1 do
    if recents[index]:lower() == search:lower() then
      table.remove(recents, index)
    end
  end
  table.insert(recents, 1, search)
  while #recents > RECENTS_KEPT do
    table.remove(recents)
  end
end

local function Layout()
  wipe(rows)
  local skin = skins[state.skin] or skins.dialog
  for _, other in pairs(skins) do
    other.frame:SetShown(other == skin)
  end
  local insets = skin.insets
  local left, top = insets.left + PAD, insets.top + PAD
  box:ClearAllPoints()
  box:SetPoint("TOPLEFT", left, -top)
  local y = top + 26 + 10
  grid:SetShown(state.letters)
  hint:SetShown(not state.letters)
  if not state.letters then
    -- A on the field submits it; Down moves to the most recent search.
    table.insert(rows, { box })
  end
  local recents = Recents()
  recentTitle:SetShown(#recents > 0)
  if #recents > 0 then
    recentTitle:SetPoint("TOPLEFT", left, -y)
    y = y + RECENT_ROW
  end
  for i, cell in ipairs(recentCells) do
    local recent = recents[i]
    cell:SetShown(recent ~= nil)
    if recent then
      cell.text:SetText(recent)
      cell.value = recent
      cell:ClearAllPoints()
      cell:SetPoint("TOPLEFT", left, -y)
      y = y + RECENT_ROW
      table.insert(rows, { cell })
    end
  end
  if #recents > 0 then
    y = y + 8
  end
  if not state.letters then
    -- Match the window footer and the active controller on each open.
    local labels = {}
    for i, prompt in ipairs(K.Prompts()) do
      labels[i] = ns.KeyGlyph(prompt[1], HINT_GLYPH) .. " " .. prompt[2]
    end
    hint:SetText(table.concat(labels, "    "))
    hint:SetPoint("TOP", 0, -y)
    popup:SetSize(WIDTH_KEYS + 2 * left, y + HINT_GLYPH + insets.bottom + PAD)
    return
  end
  for _, cells in ipairs(keyRows) do
    for c, cell in ipairs(cells) do
      cell:ClearAllPoints()
      cell:SetPoint("TOPLEFT", left + (c - 1) * (KEY + KEY_GAP), -y)
    end
    table.insert(rows, cells)
    y = y + KEY + KEY_GAP
  end
  for i, cell in ipairs(bottomCells) do
    cell:ClearAllPoints()
    cell:SetPoint("TOPLEFT", left + (i - 1) * (bottomWidth + KEY_GAP), -y)
    cell.text:SetText(cell.glyph and ("%s %s"):format(ns.KeyGlyph(cell.glyph, 22), cell.label) or cell.label)
  end
  table.insert(rows, bottomCells)
  y = y + KEY
  popup:SetSize(WIDTH_KEYS + 2 * left, y + insets.bottom + PAD)
end

local function Draw()
  row = math.max(1, math.min(row, #rows))
  column = math.max(1, math.min(column, #rows[row]))
  for r, cells in ipairs(rows) do
    for c, cell in ipairs(cells) do
      if cell ~= box then
        cell.selection:SetShown(r == row and c == column)
      end
    end
  end
end

function K.Show(o)
  popup:Hide()
  wipe(state)
  for key, value in pairs(o) do
    state[key] = value
  end
  state.letters = ns.db.searchLetterKeys
  local maxLength = state.maxLength or MAX_LENGTH
  box:SetMaxLetters(maxLength)
  box:SetMaxBytes(state.maxBytes or 4 * maxLength)
  box:SetText(o.text or "")
  -- At the size of the window it is shown over; over none, at the size
  -- of our boxes (WindowScale.lua).
  local over = state.over or UIParent
  local factor = state.over == nil and ns.WindowScale and ns.WindowScale.Factor("boxes") or 1
  popup:SetScale(over:GetEffectiveScale() / UIParent:GetEffectiveScale() * factor)
  Layout()
  popup:ClearAllPoints()
  if state.place then
    state.place(popup)
  else
    popup:SetPoint("CENTER", over, "CENTER", 0, 0)
  end
  dim:ClearAllPoints()
  dim:SetAllPoints(over)
  dim:SetShown(over ~= UIParent and state.dim ~= false)
  row, column = state.letters and #rows - #keyRows or 1, 1
  popup:Show()
  box:SetFocus()
  if state.letters then
    box:SetCursorPosition(#box:GetText())
  else
    box:HighlightText()
  end
  Draw()
end

function K.Owner()
  return popup:IsShown() and state.owner or nil
end

function K.Hide()
  popup:Hide()
end

function K.IsShown()
  return popup:IsShown()
end

function K.Prompts()
  local prompts = {
    { "PAD1", state.letters and L["Select"] or L["Search"] },
    { "PAD4", _G.DELETE or L["Delete"] },
    { "PAD2", _G.CANCEL or L["Cancel"] },
  }
  if state.letters then
    table.insert(prompts, 3, { "PAD3", L["Search"] })
  end
  return prompts
end

popup:SetScript("OnHide", function()
  dim:Hide()
  box:ClearFocus()
end)

local function Close()
  popup:Hide()
  if state.onClose then
    state.onClose()
  end
end

-- Never rewrite the edit buffer while the IME is composing. Exclude game
-- escape codes and pasted control characters from queries and labels.
local function Text()
  return (box:GetText():gsub("[|%c]", ""))
end

local function Search(search)
  if not popup:IsShown() or box:IsInIMECompositionMode() then
    return
  end
  search = strtrim(search or Text())
  K.Remember(search, state.recents)
  popup:Hide()
  if state.onSearch then
    state.onSearch(search)
  end
end

for _, cell in ipairs(recentCells) do
  cell:SetScript("OnClick", function(self)
    Search(self.value)
  end)
end

box:SetScript("OnTextChanged", function(self)
  if not popup:IsShown() or self:IsInIMECompositionMode() then
    return
  end
  if not state.letters then
    row = 1
    Draw()
  end
  if state.onChange then
    state.onChange(Text())
  end
end)

box:SetScript("OnEnterPressed", function()
  Search()
end)

box:SetScript("OnEscapePressed", function(self)
  if popup:IsShown() and not self:IsInIMECompositionMode() then
    Close()
  end
end)

box:SetScript("OnEditFocusLost", function()
  if popup:IsShown() then
    Close()
  end
end)

local function Type(letter)
  box:Insert(letter)
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
end

-- Controller delete removes a whole UTF-8 character, not just its last byte.
local function Delete()
  local text = box:GetText()
  if text == "" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  local cut = #text
  while cut > 1 and text:byte(cut) >= 128 and text:byte(cut) < 192 do
    cut = cut - 1
  end
  box:SetText(text:sub(1, cut - 1))
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
end

-- The same place in a row of another width (3 wide under 10 or 11).
local function ColumnIn(from, to)
  if #from == #to then
    return column
  end
  return math.max(1, math.min(#to, math.floor((column - 0.5) / #from * #to) + 1))
end

function K.Press(button, held)
  if not popup:IsShown() then
    return false
  end
  if box:IsInIMECompositionMode() and button ~= "PAD2" then
    return true
  end
  if button == "PADDUP" or button == "PADDDOWN" then
    local to = row + (button == "PADDUP" and -1 or 1)
    if rows[to] then
      column = ColumnIn(rows[row], rows[to])
      row = to
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    end
  elseif button == "PADDLEFT" or button == "PADDRIGHT" then
    -- Round the end of the row to its other end.
    local count = #rows[row]
    if count > 1 then
      column = (column - 1 + (button == "PADDLEFT" and -1 or 1)) % count + 1
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    end
  elseif held then
    return true
  elseif button == "PAD1" then
    local cell = rows[row][column]
    if cell.value then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      Search(cell.value)
      return true
    elseif cell.letter then
      Type(cell.letter)
    elseif cell.action == "space" then
      local text = box:GetText()
      if text ~= "" and text:sub(-1) ~= " " then
        Type(" ")
      end
    elseif cell.action == "delete" then
      Delete()
    else
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      Search()
      return true
    end
  elseif button == "PAD4" then
    Delete()
  elseif button == "PAD3" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    Search()
    return true
  elseif button == "PAD2" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    Close()
    return true
  end
  Draw()
  return true -- while it is up, every press is the keyboard's
end

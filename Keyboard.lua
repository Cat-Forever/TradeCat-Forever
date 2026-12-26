if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- Typing without a keyboard: a popup of our own with the text on top, under
-- it the last searches, under those the letters. The auction house window's
-- Buy tab uses it (TradeCat_Auction/AuctionKeyboard.lua), and the
-- bags' search box (BagsSearch.lua).
--
--   D-pad      move the cursor (held, it keeps moving)
--   Cross      type the letter, or search for the recent search under the
--              cursor
--   Triangle   delete the last letter
--   Square     search for the text
--   Circle     close, the search as it was
--
-- Searches don't mind upper and lower case, so there is one set of
-- letters. The popup takes no input itself: its user hands it the presses
-- (ns.Keyboard.Press).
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
--       recents   the list of last searches to show and add to, or none
--       setKeys   fn(keys or nil): for a real keyboard, keys.Char(letter)
--                 and keys.Key(key) while the popup is up
--       onChange  fn(text) after each letter
--       onSearch  fn(text)
--       onClose   fn() }
--   ns.Keyboard.Hide() / IsShown() / Owner()
--   ns.Keyboard.SetText(text)             typed elsewhere meanwhile
--   ns.Keyboard.Press(button, held)       true: it is up and took it
--   ns.Keyboard.Remember(text, recents)   adds text to a list of searches

local KEY, KEY_GAP = 30, 2
local RECENT_ROW = 20
local RECENTS_SHOWN, RECENTS_KEPT = 5, 15
local MAX_LENGTH = 40

-- QWERTY, or QWERTZ with the umlauts for German clients.
local LETTERS = {
  { "q", "w", "e", "r", "t", "y", "u", "i", "o", "p" },
  { "a", "s", "d", "f", "g", "h", "j", "k", "l", "'" },
  { "z", "x", "c", "v", "b", "n", "m", "-", ":", "." },
}
if GetLocale() == "deDE" then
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
local insets = skins.dialog.insets
-- The text and the keys, above either look.
local content = CreateFrame("Frame", nil, popup)
content:SetAllPoints()
content:SetFrameLevel(popup:GetFrameLevel() + 10)
popup:SetFrameStrata("FULLSCREEN_DIALOG")
popup:SetToplevel(true)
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
local left, top = insets.left + PAD, insets.top + PAD -- set again on each show

-- The text, in a box like the game's search boxes.
local box = CreateFrame("Frame", nil, content)
box:SetHeight(26)
box:SetPoint("TOPLEFT", left, -top)
box:SetWidth(WIDTH_KEYS)
local boxBack = box:CreateTexture(nil, "BACKGROUND")
boxBack:SetAllPoints()
boxBack:SetColorTexture(0, 0, 0, 0.5)
local boxText = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
boxText:SetPoint("LEFT", 8, 0)
boxText:SetPoint("RIGHT", -8, 0)
boxText:SetJustifyH("LEFT")
boxText:SetWordWrap(false)

local function CreateCell(width, height)
  local cell = CreateFrame("Frame", nil, content)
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

-- The rows the cursor moves through, top to bottom: each a list of cells.
--   { kind = "recent", cells = { cell } }, ..., { kind = "keys", cells = ... },
--   the last: space, delete, search
local recentCells, keyRows, bottomCells = {}, {}, {}

for i = 1, RECENTS_SHOWN do
  local cell = CreateCell(WIDTH_KEYS, RECENT_ROW)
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
    local cell = CreateCell(KEY, KEY)
    cell.text:SetText(letter)
    cell.letter = letter
    keyRows[r][c] = cell
  end
end

local BOTTOM = {
  { action = "space", label = L["Space"], glyph = nil },
  { action = "delete", label = _G.DELETE or "Delete", glyph = "PAD4" },
  { action = "search", label = _G.SEARCH or "Search", glyph = "PAD3" },
}
local bottomWidth = (WIDTH_KEYS - 2 * KEY_GAP) / #BOTTOM
for i, entry in ipairs(BOTTOM) do
  local cell = CreateCell(bottomWidth, KEY)
  cell.action = entry.action
  cell.label, cell.glyph = entry.label, entry.glyph
  bottomCells[i] = cell
end

local state = {} -- the options of K.Show
local text = ""
local row, column = 1, 1
local rows = {} -- built on show: the cell lists in view
local keys = {} -- what a real keyboard does: Char, Key (below)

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
  insets = skin.insets
  left, top = insets.left + PAD, insets.top + PAD
  box:ClearAllPoints()
  box:SetPoint("TOPLEFT", left, -top)
  local y = top + 26 + 10
  local recents = Recents()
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
  if #rows > 0 then
    y = y + 8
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
  boxText:SetText(text .. "|cffffd100_|r")
  row = math.max(1, math.min(row, #rows))
  column = math.max(1, math.min(column, #rows[row]))
  for r, cells in ipairs(rows) do
    for c, cell in ipairs(cells) do
      cell.selection:SetShown(r == row and c == column)
    end
  end
end

function K.Show(o)
  wipe(state)
  for key, value in pairs(o) do
    state[key] = value
  end
  text = o.text or ""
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
  -- The cursor starts on the letters: the first key of the first key row.
  row, column = #rows - #keyRows, 1
  popup:Show()
  if state.setKeys then
    state.setKeys(keys)
  end
  Draw()
end

function K.Owner()
  return popup:IsShown() and state.owner or nil
end

-- The text was changed elsewhere (a real keyboard in an edit box).
function K.SetText(new)
  text = new or ""
  if popup:IsShown() then
    Draw()
  end
end

function K.Hide()
  popup:Hide()
end

function K.IsShown()
  return popup:IsShown()
end

popup:SetScript("OnHide", function()
  dim:Hide()
  if state.setKeys then
    state.setKeys(nil)
  end
end)

local function Close()
  popup:Hide()
  if state.onClose then
    state.onClose()
  end
end

local function Search(search)
  search = strtrim(search or text)
  K.Remember(search, state.recents)
  popup:Hide()
  if state.onSearch then
    state.onSearch(search)
  end
end

local function Changed()
  if state.onChange then
    state.onChange(text)
  end
end

local function Type(letter)
  if strlenutf8(text) >= (state.maxLength or MAX_LENGTH) then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  text = text .. letter
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  Changed()
end

-- The last letter off, whole (umlauts are two bytes).
local function Delete()
  if text == "" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  local cut = #text
  while cut > 1 and text:byte(cut) >= 128 and text:byte(cut) < 192 do
    cut = cut - 1
  end
  text = text:sub(1, cut - 1)
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  Changed()
end

-- Typed on a real keyboard.

function keys.Char(typed)
  -- (no "|": it starts the game's escape codes; no leading or double space)
  -- Nor what Backspace, Enter and Escape send as a letter here.
  local byte = typed:byte() or 0
  if byte < 32 or byte == 127 or typed == "|" or (typed == " " and (text == "" or text:sub(-1) == " ")) then
    return
  end
  Type(typed)
  boxText:SetText(text .. "|cffffd100_|r")
end

function keys.Key(key)
  if key == "BACKSPACE" then
    Delete()
    boxText:SetText(text .. "|cffffd100_|r")
  elseif key == "ENTER" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    Search()
  elseif key == "ESCAPE" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    Close()
  end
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

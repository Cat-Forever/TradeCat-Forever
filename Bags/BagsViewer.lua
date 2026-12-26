if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- Bags & Banks: a look into your characters' bags and banks from anywhere
-- (docs/bags-window-plan.md, step 7). It shows what BagsContents.lua
-- remembered, laid out like your own bags: the layout you picked (one bag,
-- categories, bag by bag), your columns, slot size and spacing. First the
-- bags, under them the bank. Nothing in it is used or moved.
--
--   D-pad            move over the items (hold to repeat)
--   Right stick      scroll
--   L1 / R1          the next character of this realm
--   Search button    (the bags' one; Square too) search with the on-screen
--                    keyboard (Keyboard.lua): the text shows in the search
--                    bar at the top, what doesn't match fades, as in your
--                    bags
--   Triangle         jump between bags and bank; with a search on, clear it
--   L2 / R2          to the window beside it and back
--   Circle           close
--
-- Opened from a button in the bags' header (left of the gear), from the
-- wheel, or with /tradecat items ('items forget Name' drops a character that
-- is gone). Built like the Chat Links window (LinksMenu.lua): a free window
-- in the game's row of windows (WindowRow.lua) that shows and hides by
-- itself and takes the controller with its own handler. Out of fights
-- only. The items are textures on one frame of ours, so nothing but
-- textures is made while it is open.

local Contents = ns.BagsContents
local Keyboard = ns.Keyboard
local Layout = ns.BagsLayout
if not (Contents and Keyboard and Layout and Layout.Flow and ns.CreateWindow and ns.WindowRow) then
  return
end

local HEIGHT = 594
local CELL = 37 -- the game's item button
local LABEL = 18 -- a headline's line above a section's first row
local TITLE = 30 -- "Bags", "Bank"
local PAD = 12
local MIN_LIST_WIDTH = 400
local TABS_HEIGHT = 36
local SEARCH_HEIGHT = 30 -- the search bar's line under the name
local SEARCH_BUTTON = _G.GAMEPAD_MENU_LEFT or "PADBACK" -- as in the bags (BagsSearch.lua)
local STATUS_HEIGHT = 26
local SCROLL_ROOM = 24
local PORTRAIT = "Interface\\Icons\\INV_Misc_Spyglass_03"
local REPEAT_DELAY, REPEAT_RATE = 0.35, 0.07
local DIMMED = 0.2
local OWNER = "items"

local menu, inset = ns.CreateWindow("TradeCatItemsWindow", UIParent, L["Bags & Banks"], PORTRAIT)
local LIST_HEIGHT = HEIGHT - inset.top - TABS_HEIGHT - SEARCH_HEIGHT - STATUS_HEIGHT - inset.bottom
menu:SetSize(inset.left + MIN_LIST_WIDTH + SCROLL_ROOM + inset.right, HEIGHT)
menu:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
menu:SetFrameStrata("HIGH")
menu:SetClampedToScreen(true)
menu:EnableMouse(true)
menu:Hide()

table.insert(UISpecialFrames, menu:GetName()) -- Escape closes it

ns.WindowRow.Register(menu)
ns.WindowScale.Attach("items", menu, { max = ns.WindowScale.MaxFromTop })
-- The gear right of the search bar, the one the bags have right of
-- theirs (WindowScale.lua): Up from the top row of items goes to it, Cross
-- on it opens the window's size beside the window.
local gear
local GEAR_GAP = 4 -- between the search bar and the gear

local function Active()
  return menu:IsShown() and ns.WindowRow.Has(menu)
end

---------------------------------------------------------------------------
-- The window's parts
---------------------------------------------------------------------------

-- Whose bags show: the name in a pill, L1 and R1 at its sides.
local scope = CreateFrame("Frame", nil, menu)
scope:SetSize(120, 20)
scope:SetPoint("TOP", menu, "TOP", inset.portrait / 2, -(inset.top + 6))
scope.text = scope:CreateFontString(nil, "OVERLAY", "GameFontNormal")
scope.text:SetPoint("CENTER", -2, 0)
scope.pill = ns.CreatePill(scope)
local leftHint = menu:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
local rightHint = menu:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
leftHint:SetPoint("RIGHT", scope, "LEFT", -2, 0)
rightHint:SetPoint("LEFT", scope, "RIGHT", 2, 0)

local list = ns.CreateQuestPanel(menu)
list:SetSize(MIN_LIST_WIDTH, LIST_HEIGHT)
list:SetPoint("TOPLEFT", inset.left, -(inset.top + TABS_HEIGHT + SEARCH_HEIGHT))

local scrollBar = ns.CreateScrollIndicator(menu)
scrollBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 8, 2)
scrollBar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 8, -4)

-- The search bar, where the bags have theirs: the search button's glyph,
-- then the field with what is searched for. It is a picture of a field,
-- not an edit box: the text comes from the on-screen keyboard.
local searchBar = CreateFrame("Frame", nil, menu)
searchBar:SetHeight(20)
ns.CreatePill(searchBar)

-- The search button's glyph left of the bar, the same picture at the same
-- size on screen as the one at the bags' search box. The game draws that
-- one in an 18 box, 7 left of the box, the art 5 over the box's edges
-- (ContainerFrame.xml, InputIconTextureMixin:ApplyTextureLayout): 28 at
-- the bags' scale. Its picture and its real size are read from the game's
-- own (only read), so the bags' window scale counts too.
local GAME_GLYPH, GAME_BOX, GAME_GAP = 28, 18, 7
local searchGlyph = menu:CreateTexture(nil, "OVERLAY")

local function PlaceSearchGlyph()
  local atlas, size
  local icon = ContainerFrameCombinedBags and ContainerFrameCombinedBags.SearchBoxIcon
  local art = type(icon) == "table" and icon.NormalTexture or nil
  if type(art) == "table" and art.GetAtlas and art.GetWidth and art.GetEffectiveScale then
    local ok, found = pcall(art.GetAtlas, art)
    atlas = ok and type(found) == "string" and found ~= "" and found or nil
    local okSize, width = pcall(art.GetWidth, art)
    local okScale, artScale = pcall(art.GetEffectiveScale, art)
    if okSize and okScale and type(width) == "number" and width > 1 and type(artScale) == "number" then
      size = width * artScale / menu:GetEffectiveScale()
    end
  end
  size = math.max(20, math.min(size or GAME_GLYPH, 60))
  local factor = size / GAME_GLYPH
  if not (atlas and pcall(searchGlyph.SetAtlas, searchGlyph, atlas)) then
    local own = ns.KeyGlyphAtlas(SEARCH_BUTTON)
    if own then
      searchGlyph:SetAtlas(own)
    end
  end
  searchGlyph:SetSize(size, size)
  searchBar:ClearAllPoints()
  searchBar:SetPoint("BOTTOMLEFT", list, "TOPLEFT", (GAME_BOX + GAME_GAP + 6) * factor + 4, 7)
  searchBar:SetPoint("BOTTOMRIGHT", list, "TOPRIGHT", -(2 + ns.WindowScale.GEAR_WIDTH + GEAR_GAP), 7)
  searchGlyph:ClearAllPoints()
  searchGlyph:SetPoint("CENTER", searchBar, "LEFT", -(GAME_GAP + GAME_BOX / 2) * factor, 0)
end
local searchIcon = searchBar:CreateTexture(nil, "ARTWORK")
searchIcon:SetSize(12, 12)
searchIcon:SetPoint("LEFT", 2, -1)
if not pcall(searchIcon.SetAtlas, searchIcon, "common-search-magnifyingglass") then
  searchIcon:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
end
local searchText = searchBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
searchText:SetPoint("LEFT", searchIcon, "RIGHT", 4, 1)
searchText:SetPoint("RIGHT", -6, 1)
searchText:SetJustifyH("LEFT")
searchText:SetWordWrap(false)

local function UpdateSearchBar(text)
  if text ~= "" then
    searchText:SetText(text)
    searchText:SetTextColor(1, 1, 1)
    searchIcon:SetVertexColor(1, 1, 1)
  else
    searchText:SetText(_G.SEARCH or L["Search"])
    searchText:SetTextColor(0.5, 0.5, 0.5)
    searchIcon:SetVertexColor(0.6, 0.6, 0.6)
  end
end

local statusText = menu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
statusText:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 4, -12)

local emptyText = list:CreateFontString(nil, "OVERLAY", "GameFontDisable")
emptyText:SetPoint("TOP", 0, -40)

local footer = ns.CreatePromptBar(menu)
footer:SetPoint("TOPRIGHT", menu, "BOTTOMRIGHT", 0, 0)
footer:Hide()

-- Everything drawn in the list: pools of textures and texts that grow as
-- needed (textures and font strings, never frames).
local canvas = CreateFrame("Frame", nil, list)
canvas:SetAllPoints()

local cells, labels, titles = {}, {}, {}

local function Cell(index)
  local cell = cells[index]
  if not cell then
    cell = {}
    cell.slot = canvas:CreateTexture(nil, "BACKGROUND")
    if not pcall(cell.slot.SetAtlas, cell.slot, "bags-item-slot64") then
      cell.slot:SetColorTexture(0, 0, 0, 0.5)
    end
    cell.icon = canvas:CreateTexture(nil, "ARTWORK")
    cell.icon:SetAllPoints(cell.slot)
    cell.border = canvas:CreateTexture(nil, "OVERLAY")
    cell.border:SetTexture("Interface\\Common\\WhiteIconFrame")
    cell.border:SetAllPoints(cell.slot)
    cell.count = canvas:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    cell.count:SetPoint("BOTTOMRIGHT", cell.slot, "BOTTOMRIGHT", -2, 2)
    cells[index] = cell
  end
  return cell
end

local function HideCell(cell)
  cell.slot:Hide()
  cell.icon:Hide()
  cell.border:Hide()
  cell.count:Hide()
end

local function Label(index)
  local label = labels[index]
  if not label then
    label = canvas:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    labels[index] = label
  end
  return label
end

local function Title(index)
  local title = titles[index]
  if not title then
    title = { text = canvas:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"),
      note = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall") }
    title.note:SetPoint("BOTTOMLEFT", title.text, "BOTTOMRIGHT", 8, 1)
    titles[index] = title
  end
  return title
end

local selection = canvas:CreateTexture(nil, "OVERLAY", nil, 7)
selection:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
selection:SetBlendMode("ADD")
selection:Hide()

-- The game's golden arrow on the item under the cursor, as in the bags.
local arrow = ns.CreateListCursor(canvas)
arrow:Hide()
local ARROW_ONTO = 8 -- how far its tip reaches onto the item

local tooltip = CreateFrame("GameTooltip", "TradeCatItemsTooltip", UIParent, "GameTooltipTemplate")
tooltip:SetFrameStrata("TOOLTIP")

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

local characters = {} -- Contents.Characters(), read when the window opens or the contents change
local scopeIndex = 1
local scopeName -- the character shown, kept by name
local filter = ""
-- What shows, top to bottom. A row is a title ({ title, note, block,
-- height }) or a row of items ({ cells = { [column] = item }, labels,
-- block, height }); an item is { id, n, q, link, name, match }.
local rows = {}
local itemCount, matchCount = 0, 0
local columns, scale, spacing, pitch = 10, 1, 5, 42
local selRow, selColumn = 0, 0
local offset = 1 -- the first row drawn
local lastDrawn = 0
local tooltipItem

local function ScopeCharacter()
  return characters[scopeIndex]
end

local function NameOf(item)
  local found = type(item.link) == "string" and item.link:match("%[(.-)%]")
  return found or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item.id)) or ""
end

local function IconOf(itemID)
  return (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID)) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function Age(timestamp)
  if not timestamp then
    return L["not seen yet"]
  end
  local seconds = math.max(0, time() - timestamp)
  if seconds < 3600 then
    return L["just now"]
  elseif seconds < 86400 then
    return L["%d h ago"]:format(math.floor(seconds / 3600))
  end
  return L["%d d ago"]:format(math.floor(seconds / 86400))
end

-- The groups of one block (the bags, or the bank) in the bags' layout:
-- { { label = text or nil, list = { items } } }, and its free slots.
local function Groups(containers, mode)
  local groups, free = {}, 0
  local needle = filter ~= "" and filter:lower() or nil
  local bySection = {}
  local all = { list = {} }
  for _, container in ipairs(containers) do
    local own = { list = {} }
    local used = 0
    for slot = 1, container.size or 0 do
      local saved = container.slots and container.slots[slot]
      if saved then
        used = used + 1
        local item = { id = saved.id, n = saved.n or 1, q = saved.q, link = saved.link }
        item.name = NameOf(item)
        item.match = not needle or item.name:lower():find(needle, 1, true) ~= nil
        itemCount = itemCount + 1
        if needle and item.match then
          matchCount = matchCount + 1
        end
        if mode == "categories" then
          local key = Layout.SectionOfItem(item.id, item.q)
          bySection[key] = bySection[key] or {}
          table.insert(bySection[key], item)
        elseif mode == "bybag" then
          own.list[#own.list + 1] = item
        else
          all.list[#all.list + 1] = item
        end
      end
    end
    local bagFree = (container.size or 0) - used
    free = free + bagFree
    if mode == "bybag" then
      own.label = L["%s (%d free)"]:format(container.name or _G.BAGSLOT or "Bag", bagFree)
      groups[#groups + 1] = own
    end
  end
  if mode == "categories" then
    for _, section in ipairs(Layout.SECTIONS) do
      if bySection[section.key] then
        groups[#groups + 1] = { label = section.label, list = bySection[section.key] }
      end
    end
  elseif mode ~= "bybag" then
    groups[1] = all
  end
  return groups, free
end

local function Build()
  wipe(rows)
  itemCount, matchCount = 0, 0
  local character = ScopeCharacter()
  if not character or character.unseen then
    return -- nothing remembered: the window says so
  end
  local mode = Layout.Get("layout")
  for _, block in ipairs({
    { key = "bags", title = L["Bags"], seen = character.data.bagsSeen },
    { key = "bank", title = L["Bank"], seen = character.data.bankSeen },
  }) do
    local containers = character.data[block.key] or {}
    local groups, free = Groups(containers, mode)
    local note = block.seen and ("%s - %s"):format(L["%d free"]:format(free), Age(block.seen))
      or (block.key == "bank" and L["not seen yet: open the bank on this character once"] or Age(nil))
    rows[#rows + 1] = { title = block.title, note = note, block = block.key, height = TITLE }
    for _, row in ipairs(Layout.Flow(groups, columns, mode == "categories")) do
      row.block = block.key
      row.height = (row.labels and LABEL or 0) + pitch
      rows[#rows + 1] = row
    end
  end
end

local function ItemAt(row, column)
  local found = rows[row]
  return found and found.cells and found.cells[column] or nil
end

local function SelectedItem()
  return ItemAt(selRow, selColumn)
end

-- The column with an item in row nearest to column.
local function NearestColumn(row, column)
  local found = rows[row]
  if not (found and found.cells) then
    return nil
  end
  local best
  for candidate in pairs(found.cells) do
    if not best or math.abs(candidate - column) < math.abs(best - column)
      or (math.abs(candidate - column) == math.abs(best - column) and candidate < best) then
      best = candidate
    end
  end
  return best
end

-- The first item at or after row (step 1) or before it (step -1).
local function FindRow(from, step, column)
  local row = from
  while rows[row] do
    local found = NearestColumn(row, column)
    if found then
      return row, found
    end
    row = row + step
  end
end

local function HideTooltip()
  tooltipItem = nil
  tooltip:Hide()
end

local function UpdateTooltip()
  local item = SelectedItem()
  if not item or not Active() or Keyboard.Owner() == OWNER then
    HideTooltip()
    return
  end
  local ratio = menu:GetEffectiveScale() / UIParent:GetEffectiveScale() -- its edges are in its own size
  local roomLeft = (menu:GetLeft() or 0) * ratio
  local roomRight = UIParent:GetWidth() - (menu:GetRight() or 0) * ratio
  tooltip:SetOwner(menu, "ANCHOR_NONE")
  tooltip:ClearAllPoints()
  if roomRight >= roomLeft then
    tooltip:SetPoint("TOPLEFT", menu, "TOPRIGHT", 4, 0)
  else
    tooltip:SetPoint("TOPRIGHT", menu, "TOPLEFT", -4, 0)
  end
  local ok = pcall(tooltip.SetHyperlink, tooltip, item.link or ("item:" .. item.id))
  if not ok or tooltip:NumLines() == 0 then
    tooltip:SetText(item.link or item.name)
  end
  tooltip:Show()
  tooltipItem = item
end

local function UpdateFooter()
  if Keyboard.Owner() == OWNER then
    footer:SetPrompts({ { "PAD2", L["Close"] } }) -- the keyboard's
    return
  end
  if gear.focused then
    footer:SetPrompts(gear:Prompts())
    return
  end
  local prompts = {} -- no D-pad prompt: the bags have none either (user, 2026-12-01)
  if lastDrawn < #rows or offset > 1 then
    prompts[#prompts + 1] = { "RSTICK_UPDOWN", L["Scroll"] }
  end
  prompts[#prompts + 1] = { SEARCH_BUTTON, L["Search"] }
  if filter ~= "" then
    prompts[#prompts + 1] = { "PAD4", L["Clear search"] }
  elseif rows[selRow] then
    prompts[#prompts + 1] = { "PAD4", rows[selRow].block == "bank" and L["Bags"] or L["Bank"] }
  end
  -- No L2/R2 prompts: the triggers go to the window beside it as everywhere,
  -- and no other window lists them (user, 2026-12-01).
  prompts[#prompts + 1] = { "PAD2", L["Close"] }
  footer:SetPrompts(prompts)
end

-- How many rows from first fit the list's height.
local function Fits(first)
  local used, last = 2 * PAD, first - 1
  for index = first, #rows do
    used = used + rows[index].height
    if used > LIST_HEIGHT then
      break
    end
    last = index
  end
  return last
end

local QUALITY_COLORS = _G.ITEM_QUALITY_COLORS
local scrolled = false -- this drawing comes from the right stick's scrolling

local function Render()
  if not menu:IsShown() then
    return
  end
  -- The selected row in view; a title or headline right above it too.
  offset = math.max(1, math.min(offset, math.max(1, #rows)))
  if selRow > 0 then
    local top = selRow
    if not scrolled and rows[top - 1] and rows[top - 1].title then
      top = top - 1 -- (not while the stick scrolls: it would pull the view back)
    end
    if top < offset then
      offset = top
    end
    while Fits(offset) < selRow and offset < selRow do
      offset = offset + 1
    end
  end
  lastDrawn = Fits(offset)

  local cellIndex, labelIndex, titleIndex = 0, 0, 0
  local size = CELL * scale
  local y = PAD
  selection:Hide()
  arrow:Hide()
  gear:SetActive(Active())
  for index = offset, lastDrawn do
    local row = rows[index]
    if row.title then
      titleIndex = titleIndex + 1
      local title = Title(titleIndex)
      title.text:ClearAllPoints()
      title.text:SetPoint("BOTTOMLEFT", canvas, "TOPLEFT", PAD, -(y + TITLE - 8))
      title.text:SetText(row.title)
      title.note:SetText(row.note or "")
      title.text:Show()
      title.note:Show()
    else
      local top = y
      for _, label in ipairs(row.labels or {}) do
        labelIndex = labelIndex + 1
        local text = Label(labelIndex)
        text:ClearAllPoints()
        text:SetPoint("TOPLEFT", canvas, "TOPLEFT", PAD + label.column * pitch, -(y + 2))
        text:SetWidth(math.max(20, label.width * pitch - spacing))
        text:SetText(label.text)
        text:Show()
      end
      if row.labels then
        top = top + LABEL
      end
      for column, item in pairs(row.cells) do
        cellIndex = cellIndex + 1
        local cell = Cell(cellIndex)
        cell.slot:ClearAllPoints()
        cell.slot:SetSize(size, size)
        cell.slot:SetPoint("TOPLEFT", canvas, "TOPLEFT", PAD + (column - 1) * pitch, -top)
        cell.icon:SetTexture(IconOf(item.id))
        local alpha = item.match and 1 or DIMMED
        cell.slot:SetAlpha(alpha)
        cell.icon:SetAlpha(alpha)
        cell.slot:Show()
        cell.icon:Show()
        local color = item.q and item.q >= 2 and QUALITY_COLORS and QUALITY_COLORS[item.q]
        if color then
          cell.border:SetVertexColor(color.r, color.g, color.b, alpha)
        end
        cell.border:SetShown(color and true or false)
        cell.count:SetText(item.n > 1 and item.n or "")
        cell.count:SetAlpha(alpha)
        cell.count:Show()
        if index == selRow and column == selColumn and Active() and not gear.focused then
          selection:ClearAllPoints()
          selection:SetPoint("TOPLEFT", cell.slot, "TOPLEFT", -2, 2)
          selection:SetPoint("BOTTOMRIGHT", cell.slot, "BOTTOMRIGHT", 2, -2)
          selection:Show()
          arrow:ClearAllPoints()
          arrow:SetPoint("RIGHT", cell.slot, "LEFT", ARROW_ONTO, 0)
          arrow:Show()
        end
      end
    end
    y = y + row.height
  end
  for index = cellIndex + 1, #cells do
    HideCell(cells[index])
  end
  for index = labelIndex + 1, #labels do
    labels[index]:Hide()
  end
  for index = titleIndex + 1, #titles do
    titles[index].text:Hide()
    titles[index].note:Hide()
  end

  scrollBar:Update(offset - 1, lastDrawn - offset + 1, #rows)
  scrollBar:SetStickHint(Active() and (lastDrawn < #rows or offset > 1))
  local status
  if filter ~= "" then
    status = ("|cffffd100\"%s\"|r  %s"):format(filter,
      matchCount == 1 and L["1 item"] or L["%d items"]:format(matchCount))
  else
    status = itemCount == 1 and L["1 item"] or L["%d items"]:format(itemCount)
  end
  statusText:SetText(status)
  UpdateSearchBar(filter)
  UpdateFooter()
  if SelectedItem() ~= tooltipItem then
    UpdateTooltip()
  end
end

-- The sizes are the bags': read when the window opens.
local function Resize()
  columns = Layout.Get("columns") or 10
  scale = (Layout.Get("slot") or 100) / 100
  spacing = Layout.Get("spacing") or 5
  pitch = CELL * scale + spacing
  local width = math.max(MIN_LIST_WIDTH, columns * pitch - spacing + 2 * PAD)
  list:SetWidth(width)
  emptyText:SetWidth(width - 48)
  menu:SetWidth(inset.left + width + SCROLL_ROOM + inset.right)
end

gear = ns.WindowScale.Gear("items", menu, L["Bags & Banks"], Render, function(button)
  button:SetPoint("LEFT", searchBar, "RIGHT", GEAR_GAP, 0)
end)

local function Rebuild()
  if not menu:IsShown() then
    return
  end
  characters = Contents.Characters()
  scopeIndex = 1
  for index, character in ipairs(characters) do
    if character.name == scopeName then
      scopeIndex = index
    end
  end
  local character = ScopeCharacter()
  scopeName = character and character.name or nil

  -- The item under the cursor keeps the cursor where it can.
  local before = SelectedItem()
  local beforeID, beforeBlock = before and before.id, rows[selRow] and rows[selRow].block
  Build()
  local found
  if beforeID then
    for index, row in ipairs(rows) do
      if row.cells and row.block == beforeBlock then
        for column, item in pairs(row.cells) do
          if item.id == beforeID and (not found or index < found[1] or (index == found[1] and column < found[2])) then
            found = { index, column }
          end
        end
      end
      if found then
        break
      end
    end
  end
  if found then
    selRow, selColumn = found[1], found[2]
  else
    selRow, selColumn = FindRow(1, 1, 1)
    selRow, selColumn = selRow or 0, selColumn or 0
    offset = 1
  end

  scope.text:SetText(character and Contents.Colored(character.label, character.class) or "")
  scope:SetWidth(math.max(60, scope.text:GetStringWidth() + 16))
  local several = #characters > 1
  -- Always there, dim while there is nobody to page to (as the settings
  -- window's at the ends of its tabs).
  leftHint:SetAlpha(several and 1 or 0.35)
  rightHint:SetAlpha(several and 1 or 0.35)
  local unseen = character ~= nil and character.unseen == true
  emptyText:SetShown(unseen or #rows == 0)
  emptyText:SetText(unseen
    and L["Not seen yet. Log in on %s once and the bags are remembered; the bank when you open it there."]:format(character.label)
    or L["Nothing here yet. Bags are remembered as you play, the bank when you open it."])
  tooltipItem = nil
  Render()
end

-- Sounds as in the bags and our other windows: the backpack's for opening
-- and closing, the tab sound for another character, the section jump's
-- tick for bags <-> bank. Steps of the cursor stay silent, as in the bags.
local function Sound(name)
  local kit = SOUNDKIT and SOUNDKIT[name]
  if kit then
    PlaySound(kit)
  end
end

local function MoveTo(row, column)
  if row and column then
    selRow, selColumn = row, column
    Render()
    return true
  end
  return false
end

-- (true when there was a row to go to)
local function MoveRows(step)
  return MoveTo(FindRow(selRow + step, step, selColumn))
end

local function MoveColumns(step)
  local row = rows[selRow]
  if not (row and row.cells) then
    return
  end
  local column = selColumn + step
  while column >= 1 and column <= columns do
    if row.cells[column] then
      MoveTo(selRow, column)
      return
    end
    column = column + step
  end
end

local function SwitchScope(delta)
  if #characters < 2 then
    return
  end
  -- (round from the last character to the first: one name shows at a time)
  scopeIndex = (scopeIndex - 1 + delta) % #characters + 1
  scopeName = characters[scopeIndex].name
  selRow, selColumn, offset = 0, 0, 1
  Rebuild()
  Sound("IG_CHARACTER_INFO_TAB")
end

-- From the bags to the bank's first item, or back.
local function SwitchBlock()
  local now = rows[selRow] and rows[selRow].block
  for index, row in ipairs(rows) do
    if row.cells and row.block ~= now then
      local column = NearestColumn(index, 1)
      if column then
        offset = math.max(1, index - 1) -- its title at the top
        if rows[index - 1] and not rows[index - 1].title then
          offset = index
        end
        if MoveTo(index, column) then
          Sound("U_CHAT_SCROLL_BUTTON")
        end
        return
      end
    end
  end
end

-- The first item that matches, after a search.
local function ToFirstMatch()
  for index, row in ipairs(rows) do
    if row.cells then
      local best
      for column, item in pairs(row.cells) do
        if item.match and (not best or column < best) then
          best = column
        end
      end
      if best then
        MoveTo(index, best)
        return
      end
    end
  end
end

---------------------------------------------------------------------------
-- Search
---------------------------------------------------------------------------

local function Recents()
  ns.db.itemSearches = ns.db.itemSearches or {}
  return ns.db.itemSearches
end

local function SetFilter(text)
  filter = strtrim(text or "")
  Rebuild()
end

-- A real keyboard types into the popup too: the window takes the keys
-- while it is up.
local typing
local function SetKeys(handler)
  typing = handler
  menu:EnableKeyboard(handler ~= nil)
end

menu:SetScript("OnChar", function(_, text)
  if typing and typing.Char then
    typing.Char(text)
  end
end)
menu:SetScript("OnKeyDown", function(_, key)
  if typing and typing.Key and not key:find("^PAD") then
    typing.Key(key)
  end
end)
menu:EnableKeyboard(false)

local function OpenSearch()
  local before = filter
  HideTooltip()
  Keyboard.Show({
    owner = OWNER,
    over = menu,
    dim = false, -- the items stay in view: they fade as you type
    place = function(popup)
      popup:SetPoint("TOP", menu, "BOTTOM", 0, -4)
    end,
    text = filter,
    recents = Recents(),
    setKeys = SetKeys,
    onChange = SetFilter,
    onSearch = function(text)
      SetFilter(text)
      if filter ~= "" then
        ToFirstMatch()
      end
    end,
    onClose = function()
      SetFilter(before)
    end,
  })
  UpdateFooter()
end

local function CloseSearch()
  if Keyboard.Owner() == OWNER then
    Keyboard.Hide()
  end
end

---------------------------------------------------------------------------
-- Controller input
---------------------------------------------------------------------------

local REPEATABLE = { PADDUP = true, PADDDOWN = true, PADDLEFT = true, PADDRIGHT = true }
local repeatButton, repeatTimer

local function HandleButton(button)
  -- On the gear: Cross and the D-pad are its own; any other press lets it
  -- go and is handled as always.
  if gear.focused and gear:Press(button) then
    return true
  end
  if button == "PADDUP" then
    -- Up from the top row, on a press of its own (not a held one running
    -- into the top): to the gear.
    if not MoveRows(-1) and not repeatButton then
      gear:Focus()
    end
  elseif button == "PADDDOWN" then
    MoveRows(1)
  elseif button == "PADDLEFT" then
    MoveColumns(-1)
  elseif button == "PADDRIGHT" then
    MoveColumns(1)
  elseif button == "PADLSHOULDER" then
    SwitchScope(-1)
  elseif button == "PADRSHOULDER" then
    SwitchScope(1)
  elseif button == SEARCH_BUTTON or button == "PAD3" then
    OpenSearch() -- the bags' search button; Square does the same
  elseif button == "PAD4" then
    if filter ~= "" then
      SetFilter("")
      Sound("IG_MAINMENU_OPTION_CHECKBOX_OFF")
    else
      SwitchBlock()
    end
  elseif button == "PAD2" then
    menu:Hide()
  else
    return false -- the game's (the wheel button too)
  end
  return true
end

local KEYBOARD_BUTTONS = {
  PADDUP = true, PADDDOWN = true, PADDLEFT = true, PADDRIGHT = true,
  PAD1 = true, PAD2 = true, PAD3 = true, PAD4 = true,
}

local function Handle(button, held)
  if Keyboard.Owner() == OWNER then
    if button == SEARCH_BUTTON then
      Keyboard.Press("PAD3", false) -- the search button again: done, as in the bags
      Render()
      return true
    end
    if KEYBOARD_BUTTONS[button] then
      Keyboard.Press(button, held or false)
      if Keyboard.Owner() ~= OWNER then
        Render() -- it closed: prompts and tooltip are back
      end
      return true
    end
    if ns.IsWheelKey and ns.IsWheelKey(button) then
      CloseSearch() -- the wheel button is the wheel's
      Render()
      return false
    end
    return true -- nothing else does anything while typing
  end
  return HandleButton(button)
end

local STICK_DEADZONE = 0.3
local STICK_MIN_RATE, STICK_MAX_RATE = 3, 14 -- rows per second
local scrollCarry = 0

-- The right stick scrolls the view by rows; the cursor stays on its item
-- and only follows when that item leaves the view. (The D-pad moves the
-- cursor, and the view follows it.)
local function ScrollView(step)
  local last = Fits(offset)
  if step > 0 and last >= #rows then
    return
  end
  local target = math.max(1, math.min(offset + step, #rows))
  if target == offset then
    return
  end
  offset = target
  last = Fits(offset)
  -- Render keeps the selected row in view: bring the cursor in first.
  local top = offset
  if selRow < top or selRow > last then
    local row, column
    if selRow < top then
      row, column = FindRow(top, 1, selColumn)
    else
      row, column = FindRow(last, -1, selColumn)
    end
    if row and row >= offset and row <= last then
      selRow, selColumn = row, column
    end
  end
  scrolled = true
  Render()
  scrolled = false
end

local function ScrollWithStick(elapsed)
  local _, y = ns.RightStick()
  if not y or math.abs(y) < STICK_DEADZONE then
    scrollCarry = 0
    return
  end
  local push = (math.abs(y) - STICK_DEADZONE) / (1 - STICK_DEADZONE)
  local rate = STICK_MIN_RATE + (STICK_MAX_RATE - STICK_MIN_RATE) * math.min(1, push)
  scrollCarry = scrollCarry + rate * elapsed
  local rowsToMove = math.floor(scrollCarry)
  if rowsToMove > 0 then
    scrollCarry = scrollCarry - rowsToMove
    ScrollView(y > 0 and -rowsToMove or rowsToMove)
  end
end

-- In a fight everything passes on (see LinksMenu.lua).
local function LeftToCombat(self)
  if not InCombatLockdown() then
    return false
  end
  if not self:GetPropagateKeyboardInput() then
    self:Hide()
  end
  return true
end

menu:SetScript("OnGamePadButtonDown", function(self, button)
  if LeftToCombat(self) then
    return
  end
  local trigger = button == "PADLTRIGGER" or button == "PADRTRIGGER"
  local typingNow = Keyboard.Owner() == OWNER
  local handled
  if not Active() then
    handled = trigger and ns.WindowRow.Trigger(self, button)
  elseif trigger and not typingNow then
    handled = ns.WindowRow.Trigger(self, button)
  else
    handled = Handle(button)
  end
  ns.PassButtonThrough(self, not handled)
  if REPEATABLE[button] and handled and Active() then
    repeatButton, repeatTimer = button, REPEAT_DELAY
  end
end)

local SCROLL_STICKS = { Right = true, Camera = true, Look = true }

menu:SetScript("OnGamePadStick", function(self, stick)
  if LeftToCombat(self) then
    return
  end
  ns.PassButtonThrough(self, not (Active() and SCROLL_STICKS[stick]))
end)

ns.On("PLAYER_REGEN_DISABLED", function()
  if menu:IsShown() then
    CloseSearch()
    menu:SetPropagateKeyboardInput(true)
  end
  repeatButton = nil
end)

menu:SetScript("OnGamePadButtonUp", function(_, button)
  if button == repeatButton then
    repeatButton = nil
  end
end)

local wasActive
local function UpdateActive()
  local active = Active()
  if active == wasActive then
    return
  end
  wasActive = active
  footer:SetShown(active)
  if active then
    UpdateTooltip()
  else
    repeatButton = nil
    CloseSearch()
    HideTooltip()
  end
  Render()
end

local PLACE_EVERY = 0.2
local sincePlaced = 0

menu:SetScript("OnUpdate", function(_, elapsed)
  sincePlaced = sincePlaced + elapsed
  if sincePlaced >= PLACE_EVERY then
    sincePlaced = 0
    UpdateFooter()
  end
  UpdateActive()
  if wasActive and Keyboard.Owner() ~= OWNER then
    ScrollWithStick(elapsed)
  end
  if not repeatButton then
    return
  end
  if ns.IsKeyHeld(repeatButton) == false then
    repeatButton = nil
    return
  end
  repeatTimer = repeatTimer - elapsed
  if repeatTimer <= 0 then
    repeatTimer = REPEAT_RATE
    Handle(repeatButton, true)
  end
end)

-- Enabled once, out of combat, and never switched off (see LinksMenu.lua).
pcall(menu.EnableGamePadButton, menu, true)
pcall(menu.EnableGamePadStick, menu, true)

menu:SetScript("OnShow", function()
  Sound("IG_BACKPACK_OPEN")
  wasActive = nil
  Resize()
  Contents.SaveNow() -- what you carry right now
  ns.WindowRow.Opened(menu)
  PlaceSearchGlyph()
  leftHint:SetText(ns.PageGlyph("PADLSHOULDER"))
  rightHint:SetText(ns.PageGlyph("PADRSHOULDER"))
  -- Opened with the bags open: their search goes on here (user,
  -- 2026-12-01), an empty one included. Only read from the game's box.
  local box, bags = _G.BagItemSearchBox, _G.ContainerFrameCombinedBags
  local carried = false
  if bags and bags:IsShown() and box and box:IsVisible() then
    filter = strtrim(box:GetText() or "")
    carried = filter ~= ""
  end
  Rebuild()
  if carried then
    ToFirstMatch()
  end
  UpdateActive()
end)

menu:SetScript("OnHide", function(self)
  Sound("IG_BACKPACK_CLOSE")
  CloseSearch()
  ns.PassButtonThrough(self, false)
  repeatButton = nil
  ns.WindowRow.Closed(menu)
  HideTooltip()
end)

Contents.OnChanged(Rebuild)

local function Open()
  if InCombatLockdown() then
    ns.Print(L["Not in combat"])
    return
  end
  menu:Show()
end

local function Toggle()
  if menu:IsShown() then
    menu:Hide()
  else
    Open()
  end
end


ns.RegisterCommand("items", "open Bags & Banks, your characters' bags and banks ('items forget Name' drops a character that is gone)", function(args)
  local who = (args or ""):match("^%s*forget%s+(.-)%s*$")
  if who and who ~= "" then
    ns.Print(Contents.Forget(who) and L["%s is forgotten."]:format(who) or L["No other character of that name here."])
    return
  end
  Toggle()
end)

-- For the tests.
function ns.BagsViewerState()
  local character = ScopeCharacter()
  return {
    shown = menu:IsShown(), active = Active(), count = itemCount, matches = matchCount, filter = filter,
    scope = character and character.name or nil, typing = Keyboard.Owner() == OWNER,
    block = rows[selRow] and rows[selRow].block or nil, rows = #rows,
  }
end

---------------------------------------------------------------------------
-- The button in the bags' header
---------------------------------------------------------------------------

-- Left of BagsTweak.lua's gear, built and linked the same way: on UIParent,
-- drawn over the bags, reached over jump overrides (Left from the gear,
-- Right from the sort button, Up from the item under it).
local bags = ContainerFrameCombinedBags
local HEADER = ns.BagHeader
if not (bags and HEADER) then
  return
end

local opener = CreateFrame("Button", "TradeCatBagItemsButton", UIParent)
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
openerIcon:SetTexture(PORTRAIT)
openerIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local function OpenerOn()
  return Layout.Usable() and bags:IsShown() and ns.GamepadUI() and ns.db ~= nil and ns.db.bagItemsButton ~= false
end

-- For BagSort.lua, BagBar.lua and BagsTweak.lua: the button while it shows,
-- and how much of the header it takes.
function ns.BagItemsButton()
  return OpenerOn() and opener or nil
end

function ns.BagItemsWidth()
  return OpenerOn() and (HEADER.width + HEADER.spacing) or 0
end

local SEARCH_RIGHT = 12
local function OpenerLeft()
  return bags:GetWidth() - SEARCH_RIGHT - HEADER.width - (ns.BagLayoutWidth and ns.BagLayoutWidth() or 0)
end

-- Shown and placed; BagsTweak.lua links the header (ns.LinkBagHeader).
function ns.PlaceBagItemsButton()
  local show = OpenerOn()
  if show then
    ns.RaiseAboveBags(opener)
    opener:ClearAllPoints()
    opener:SetPoint("TOPLEFT", bags, "TOPLEFT", OpenerLeft(), -HEADER.top)
  end
  opener:SetShown(show)
end

opener:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip_SetTitle(GameTooltip, L["Bags & Banks"], HIGHLIGHT_FONT_COLOR)
  GameTooltip:Show()
end)
opener:SetScript("OnLeave", GameTooltip_Hide)
opener:SetScript("OnClick", Toggle)

local function CursorOnOpener()
  return ns.UIFocused() and ns.NavButton() == opener
end

local openerCatcher = ns.CreateButtonCatcher(function(button)
  if button == "PAD1" and not InCombatLockdown() and CursorOnOpener() then
    opener:Click()
    return true
  end
  return false
end)

opener:SetScript("OnUpdate", function()
  local want = CursorOnOpener() and not InCombatLockdown()
  if want ~= openerCatcher:IsShown() and not openerCatcher.kept then
    openerCatcher:SetShown(want)
  end
end)
opener:SetScript("OnHide", function()
  openerCatcher:Hide()
end)

ns.On("PLAYER_REGEN_DISABLED", function()
  openerCatcher:Hide()
end)
bags:HookScript("OnHide", function()
  opener:Hide()
end)

ns.RegisterSettingsSection(52, L["Bags & Banks"], function(api)
  api.Checkbox(ns.db, "bagItemsButton", true, L["Bags & Banks button on the bags"],
    L["A button in the bags' header opens Bags & Banks: a look into the bags and banks of your characters on this realm, from anywhere."],
    function()
      if ns.RefreshBagHeader then
        ns.RefreshBagHeader() -- the search box's room, the header's links
      end
    end)
  ns.WindowScale.Row(api, "items", L["Window size"], L["The size of the Bags & Banks window."])
end, "bags")

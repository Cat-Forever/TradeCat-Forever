if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The Buy tab of the auction house window (AuctionWindow.lua): Blizzard's
-- categories down the left, the results on the right.
--
--   D-pad            move the cursor: up/down in a list, left/right between
--                    the categories and the results; up from the first
--                    result goes to the column headers
--   Cross            on a category: pick it (it opens to its subcategories,
--                    as Blizzard's list) and search; again: let go of it.
--                    On a column header: sort by it, again: the other way.
--                    On the three lines above the categories: Search opens
--                    the search editor (AuctionKeyboard.lua), Filter
--                    the filters (AuctionFilters.lua), Favorites lists
--                    your favourites
--   Triangle         on a result: favourite on / off (the star, kept by the
--                    game). On the left: clears the search text
--   Square           search again
--   Right stick      scroll the results
--   R3               item tooltip on / off (kept)
--   Circle           close (the window does it)
--
-- The categories are Blizzard's AuctionCategories table, only read: names,
-- subcategories and the filters each one searches with. Results come from
-- AuctionData.lua. More results load as the cursor nears the end.
--
-- Cross on a result that is a stackable good opens its page
-- (AuctionCommodity.lua) in place of the two lists, on anything else its
-- auctions (AuctionItem.lua); Circle there comes back.

local Data = ns.AuctionData
local Window = ns.AuctionWindow
local Commodity = ns.AuctionCommodity
local Item = ns.AuctionItem
local Keyboard = ns.AuctionKeyboard
local Filters = ns.AuctionFilters

local SEARCH_LABEL = _G.SEARCH or "Search"
local FILTER_LABEL = _G.FILTER or _G.FILTERS or "Filter"
local FAVORITES_LABEL = _G.FAVORITES or "Favorites"
-- Blizzard's star, in line with a name.
local STAR = ns.AtlasExists("auctionhouse-icon-favorite") and "|A:auctionhouse-icon-favorite:12:12|a " or "|cffffd100*|r "

-- The item's page that is up in place of the lists, if any.
local function Detail()
  return (Commodity.IsOpen() and Commodity) or (Item.IsOpen() and Item) or nil
end

local CATEGORY_WIDTH = 190
local GAP = 14
local CATEGORY_ROW, RESULT_ROW, HEADER_HEIGHT = 20, 24, 22
local PADDING = 8
local INDENT = 12
local LOAD_AHEAD = 15 -- rows from the end at which the next batch is asked for
local SCROLL_PUSH = 0.35 -- how far the right stick has to be pushed
local SCROLL_EVERY = 0.05

-- Columns of the results: where they sit, what they sort by.
local COLUMNS = {
  { key = "name", label = _G.NAME or "Name", sort = Enum.AuctionHouseSortOrder.Name },
  -- The level needed to use it, as Blizzard's own list shows it.
  { key = "level", label = _G.AUCTION_HOUSE_BROWSE_HEADER_REQUIRED_LEVEL or _G.REQ_LEVEL_ABBR or "Req. Lvl", width = 70,
    sort = Enum.AuctionHouseSortOrder.Level },
  { key = "quantity", label = _G.AUCTION_HOUSE_BROWSE_HEADER_AVAILABLE or _G.AVAILABLE or "Available", width = 90 },
  -- The lowest price for one. For gear that is the cheapest auction.
  { key = "price", label = _G.AUCTION_HOUSE_UNIT_PRICE_LABEL or _G.AUCTION_HOUSE_BROWSE_HEADER_PRICE or "Unit Price",
    width = 120, sort = Enum.AuctionHouseSortOrder.Price },
}

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

local zone = "categories" -- where the cursor is: "categories", "headers", "results"
local categoryIndex, headerIndex, resultIndex = 1, 4, 1
local categoryOffset, resultOffset = 0, 0
local path = {} -- the picked category: { i }, { i, j } or { i, j, k }; empty: everything
local sortOrder, sortReverse = Enum.AuctionHouseSortOrder.Price, false
-- The rows on the left in view order: the search, the filters and the
-- favourites ({ special = "search" | "filters" | "favorites" }), then the
-- categories ({ category, depth, path }).
local entries = {}
local searchText = "" -- what the search box holds
local favorites = false -- the results are your favourites, not a search
local dirty = true
local hasFocus = true -- the window has the controller's focus

local categoryPanel, resultPanel, headerRow, emptyText, scrollBar, cursor
local categoryRows, resultRows, headers = {}, {}, {}
local categoryVisible, resultVisible = 1, 1

---------------------------------------------------------------------------
-- Categories
---------------------------------------------------------------------------

local function SamePath(a, b, depth)
  for i = 1, depth do
    if a[i] ~= b[i] then
      return false
    end
  end
  return true
end

-- The rows: every main category, and under the picked one its
-- subcategories, and under a picked subcategory its own.
local function BuildEntries()
  wipe(entries)
  table.insert(entries, { special = "search" })
  table.insert(entries, { special = "filters" })
  if C_AuctionHouse.FavoritesAreAvailable and C_AuctionHouse.FavoritesAreAvailable() then
    table.insert(entries, { special = "favorites" })
  end
  for i, category in ipairs(AuctionCategories or {}) do
    -- (the WoW Token has its own page in Blizzard's window; not ours)
    if not (category.HasFlag and category:HasFlag("WOW_TOKEN_FLAG")) then
      table.insert(entries, { category = category, depth = 1, path = { i } })
      if path[1] == i and category.subCategories then
        for j, sub in ipairs(category.subCategories) do
          table.insert(entries, { category = sub, depth = 2, path = { i, j } })
          if path[2] == j and sub.subCategories then
            for k, subSub in ipairs(sub.subCategories) do
              table.insert(entries, { category = subSub, depth = 3, path = { i, j, k } })
            end
          end
        end
      end
    end
  end
end

local function PickedCategory()
  local category
  local list = AuctionCategories
  for _, index in ipairs(path) do
    category = list and list[index]
    list = category and category.subCategories
  end
  return category
end

local function Search()
  local category = PickedCategory()
  local minLevel, maxLevel, filters = Filters.Query()
  if category and category.implicitFilter then
    table.insert(filters, category.implicitFilter)
  end
  resultIndex, resultOffset = 1, 0
  Data.Browse({
    favorites = favorites,
    text = searchText,
    minLevel = minLevel,
    maxLevel = maxLevel,
    filters = filters,
    itemClassFilters = category and category.filters or nil,
    sortOrder = sortOrder,
    reverse = sortReverse,
  })
end

-- Cross on a category row: pick it, or let go of it when it is the one
-- picked (back to its parent, or to everything).
local function PickCategory(entry)
  local picked = #path == entry.depth and SamePath(path, entry.path, entry.depth)
  wipe(path)
  for i = 1, entry.depth - (picked and 1 or 0) do
    path[i] = entry.path[i]
  end
  BuildEntries()
  -- The cursor stays on the row it was on.
  for index, other in ipairs(entries) do
    if other.depth == entry.depth and SamePath(other.path, entry.path, entry.depth) then
      categoryIndex = index
    end
  end
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  favorites = false
  Search()
end

local function Over()
  return categoryPanel:GetParent():GetParent()
end

-- A popup of the left side is up: it gets the presses.
local function PopupShown()
  return Keyboard.IsShown() or Filters.IsShown()
end

-- Cross on one of the lines above the categories.
local function PickSpecial(special)
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  if special == "search" then
    Keyboard.Show({
      over = Over(),
      text = searchText,
      onSearch = function(text)
        searchText, favorites = text, false
        Search()
      end,
      onClose = function()
        dirty = true
        Window.Render()
      end,
    })
  elseif special == "filters" then
    Filters.Show({
      over = Over(),
      onSearch = function()
        if not favorites then
          Search()
        end
      end,
    })
  else
    favorites = not favorites
    Search()
  end
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function CreateRow(parent, height)
  local row = CreateFrame("Frame", nil, parent)
  row:SetHeight(height)
  row.selection = row:CreateTexture(nil, "BACKGROUND")
  row.selection:SetAllPoints()
  ns.SkinHighlight(row.selection)
  row.selection:Hide()
  return row
end

local function Build(parent)
  categoryPanel = ns.CreateQuestPanel(parent)
  categoryPanel:SetPoint("TOPLEFT")
  categoryPanel:SetPoint("BOTTOMLEFT")
  categoryPanel:SetWidth(CATEGORY_WIDTH)

  resultPanel = ns.CreateQuestPanel(parent)
  resultPanel:SetPoint("TOPLEFT", categoryPanel, "TOPRIGHT", GAP, 0)
  resultPanel:SetPoint("BOTTOMRIGHT", -22, 0) -- room for the scroll bar

  scrollBar = ns.CreateScrollIndicator(parent)
  scrollBar:SetPoint("TOPLEFT", resultPanel, "TOPRIGHT", 8, 2)
  scrollBar:SetPoint("BOTTOMLEFT", resultPanel, "BOTTOMRIGHT", 8, -4)

  headerRow = CreateFrame("Frame", nil, resultPanel)
  headerRow:SetHeight(HEADER_HEIGHT)
  headerRow:SetPoint("TOPLEFT", PADDING, -PADDING)
  headerRow:SetPoint("TOPRIGHT", -PADDING, -PADDING)
  local right = 0
  for index = #COLUMNS, 1, -1 do
    local column = COLUMNS[index]
    local header = CreateRow(headerRow, HEADER_HEIGHT)
    header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header.arrow = header:CreateTexture(nil, "OVERLAY")
    if ns.AtlasExists("auctionhouse-ui-sortarrow") then
      header.arrow:SetAtlas("auctionhouse-ui-sortarrow", true)
    else
      header.arrow:SetSize(8, 8)
      header.arrow:SetColorTexture(1, 0.82, 0)
    end
    header.arrow:SetPoint("LEFT", header.text, "RIGHT", 3, 0)
    header.arrow:Hide()
    if column.width then
      header:SetPoint("TOPRIGHT", -right, 0)
      header:SetWidth(column.width)
      header.text:SetPoint("RIGHT", -16, 0)
      right = right + column.width
    else
      header:SetPoint("TOPLEFT")
      header:SetPoint("TOPRIGHT", -right, 0)
      header.text:SetPoint("LEFT", 4, 0)
    end
    headers[index] = header
  end

  emptyText = resultPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  emptyText:SetPoint("TOP", 0, -80)

  cursor = ns.CreateListCursor(parent)

  Commodity.Build(parent)
  Item.Build(parent)
end

-- The two lists in view, or away while an item's page is up.
local function ShowLists(show)
  categoryPanel:SetShown(show)
  resultPanel:SetShown(show)
  if not show then
    scrollBar:Hide()
    cursor:Hide()
  end
end

-- As many rows as the panels are tall now.
local function EnsureRows()
  categoryVisible = math.max(1, math.floor((categoryPanel:GetHeight() - 2 * PADDING) / CATEGORY_ROW))
  for i = #categoryRows + 1, categoryVisible do
    local row = CreateRow(categoryPanel, CATEGORY_ROW)
    row:SetPoint("TOPLEFT", PADDING, -(PADDING + (i - 1) * CATEGORY_ROW))
    row:SetPoint("TOPRIGHT", -PADDING, -(PADDING + (i - 1) * CATEGORY_ROW))
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row.text:SetPoint("RIGHT", -4, 0)
    -- Behind what narrows the results, so it stands out: a search text,
    -- filters that are set, the category searched in, the favourites.
    row.active = row:CreateTexture(nil, "BACKGROUND", nil, -1)
    row.active:SetAllPoints()
    row.active:SetColorTexture(1, 0.82, 0, 0.18)
    row.active:Hide()
    if i == 1 then
      -- The first visible row is reused for categories when scrolled.
      row.search = CreateFrame("Button", "TradeCatAuctionSearchButton", row)
      row.search:SetAllPoints()
      row.search:SetScript("OnClick", function()
        if not InCombatLockdown() and not PopupShown() then
          zone, categoryIndex = "categories", 1
          PickSpecial("search")
          dirty = true
          Window.Render()
        end
      end)
    end
    categoryRows[i] = row
  end
  local top = PADDING + HEADER_HEIGHT + 2
  resultVisible = math.max(1, math.floor((resultPanel:GetHeight() - top - PADDING) / RESULT_ROW))
  for i = #resultRows + 1, resultVisible do
    local row = CreateRow(resultPanel, RESULT_ROW)
    row:SetPoint("TOPLEFT", PADDING, -(top + (i - 1) * RESULT_ROW))
    row:SetPoint("TOPRIGHT", -PADDING, -(top + (i - 1) * RESULT_ROW))
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(RESULT_ROW - 4, RESULT_ROW - 4)
    row.icon:SetPoint("LEFT", 2, 0)
    -- One right-aligned text per column with a width, under its header.
    local right, leftmost = 0, nil
    for index = #COLUMNS, 1, -1 do
      local column = COLUMNS[index]
      if column.width then
        local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("RIGHT", -right - 4, 0)
        text:SetWidth(column.width - 4)
        text:SetJustifyH("RIGHT")
        text:SetWordWrap(false)
        row[column.key] = text
        right = right + column.width
        leftmost = text
      end
    end
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", leftmost, "LEFT", -8, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    resultRows[i] = row
  end
end

---------------------------------------------------------------------------
-- Item tooltip (the window's: AuctionWindow.lua)
---------------------------------------------------------------------------

local TooltipOn, HideTooltip = Window.TooltipOn, Window.HideTooltip

local REST = 0.3 -- the cursor on a result this long: real items are looked up
local AROUND = 4 -- for it and this many results above and below it
local restResult, restSince, restAsked

-- The result's real item, with its true stats, in place of the group's
-- tooltip and its "may vary" line. As Blizzard's window does it
-- (GetAuctionHouseTooltipType): the game's own sample link for the group,
-- which is there with the results and needs no request. Only where the
-- game has none is the cheapest auction looked up (Data.Sample). Stackable
-- goods are all the same: theirs is the item's.
local function ShowTooltip(result)
  local info = Data.Info(result.itemKey)
  local gear = info and not info.isCommodity
  local link = gear and Data.SampleLink(result.itemKey)
  if link then
    Window.ShowTooltip(result.itemKey, link)
    return
  end
  local sample = gear and Data.Sample(result.itemKey)
  if sample then
    local note = sample.count > 1 and (L["The cheapest of %d auctions. Cross shows them all."]):format(sample.count) or nil
    Window.ShowTooltip(result.itemKey, sample.link, note)
  else
    Window.ShowTooltip(result.itemKey)
  end
end

-- From Update: once the cursor rests on a result, asks for the real item
-- of it and of the results around it, nearest first, so they are there
-- when the cursor gets to them.
local function RestOnResult(result, index)
  if result ~= restResult then
    restResult, restSince, restAsked = result, GetTime(), false
    return
  end
  if not result or restAsked or GetTime() - restSince < REST then
    return
  end
  restAsked = true
  local keys = {}
  local function Add(at)
    local other = Data.results[at]
    local info = other and Data.Info(other.itemKey)
    -- (only what the game has no sample link for)
    if info and not info.isCommodity and not Data.SampleLink(other.itemKey) then
      table.insert(keys, other.itemKey)
    end
  end
  Add(index)
  for distance = 1, AROUND do
    Add(index + distance)
    Add(index - distance)
  end
  Data.RequestSamples(keys)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function Clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

-- Keeps offset so that index is in view.
local function Follow(index, offset, visible, total)
  if index <= offset then
    offset = index - 1
  elseif index > offset + visible then
    offset = index - visible
  end
  return Clamp(offset, 0, math.max(0, total - visible))
end

local function Draw()
  dirty = false
  if not categoryPanel or not categoryPanel:IsVisible() then
    return
  end
  EnsureRows()
  local results = Data.results

  -- The cursor's place stays valid as lists change.
  categoryIndex = Clamp(categoryIndex, 1, math.max(1, #entries))
  resultIndex = Clamp(resultIndex, 1, math.max(1, #results))
  if zone == "results" and #results == 0 then
    zone = "categories"
  end
  categoryOffset = Follow(categoryIndex, categoryOffset, categoryVisible, #entries)
  if zone == "results" then
    resultOffset = Follow(resultIndex, resultOffset, resultVisible, #results)
  else
    resultOffset = Clamp(resultOffset, 0, math.max(0, #results - resultVisible))
  end

  local cursorRow
  for i, row in ipairs(categoryRows) do
    local index = categoryOffset + i
    local entry = i <= categoryVisible and entries[index]
    row:SetShown(entry and true or false)
    if row.search then
      row.search:SetShown(entry and entry.special == "search")
    end
    if entry then
      local picked, depth, text
      local active
      if entry.special == "search" then
        active = searchText ~= ""
        picked, depth = active, 1
        text = active and ("|cffffd100%s:|r %s"):format(SEARCH_LABEL, searchText) or (SEARCH_LABEL .. "...")
      elseif entry.special == "filters" then
        local changed = Filters.Changed()
        active = changed > 0
        picked, depth = active, 1
        text = active and ("|cffffd100%s:|r %d"):format(FILTER_LABEL, changed) or FILTER_LABEL
      elseif entry.special == "favorites" then
        picked, depth, text = favorites, 1, STAR .. FAVORITES_LABEL
        active = favorites
      else
        picked = not favorites and #path >= entry.depth and SamePath(path, entry.path, entry.depth)
        -- (the category searched in, not the ones it sits under)
        active = picked and #path == entry.depth
        depth, text = entry.depth, entry.category.name or "?"
      end
      row.text:SetPoint("LEFT", 4 + (depth - 1) * INDENT, 0)
      row.text:SetText(text)
      row.text:SetFontObject(picked and "GameFontHighlight" or "GameFontNormal")
      -- (a favourites list goes by no search text and no filters)
      row.active:SetShown(active and (entry.special == "favorites" or not favorites))
      local here = zone == "categories" and index == categoryIndex
      row.selection:SetShown(here)
      if here then
        cursorRow = row
      end
    end
  end

  for i, header in ipairs(headers) do
    local column = COLUMNS[i]
    -- Blizzard's sort arrow, flipped for the other way (as its table
    -- headers do with the one atlas).
    local sorted = column.sort ~= nil and column.sort == sortOrder
    header.arrow:SetShown(sorted)
    if sorted then
      if sortReverse then
        header.arrow:SetTexCoord(0, 1, 0, 1)
      else
        header.arrow:SetTexCoord(0, 1, 1, 0)
      end
    end
    header.text:SetText(column.label)
    local here = zone == "headers" and i == headerIndex
    header.selection:SetShown(here)
    if here then
      cursorRow = header
    end
  end

  for i, row in ipairs(resultRows) do
    local index = resultOffset + i
    local result = i <= resultVisible and results[index]
    row:SetShown(result and true or false)
    if result then
      local info = Data.Info(result.itemKey)
      row.icon:SetTexture(info and info.iconFileID or ns.FALLBACK_ICON)
      row.name:SetText((Data.Favorite(result.itemKey) and STAR or "") .. (info and info.itemName or "..."))
      local color = info and ITEM_QUALITY_COLORS[info.quality]
      if color then
        row.name:SetTextColor(color.r, color.g, color.b)
      else
        row.name:SetTextColor(1, 1, 1)
      end
      local level = Data.RequiredLevel(result.itemKey)
      row.level:SetText(level > 1 and level or "")
      row.quantity:SetText(BreakUpLargeNumbers(result.totalQuantity or 0))
      row.price:SetText(GetMoneyString(result.minPrice or 0))
      local here = zone == "results" and index == resultIndex
      row.selection:SetShown(here)
      if here then
        cursorRow = row
      end
    end
  end

  -- Without the focus no cursor, as in Blizzard's windows.
  if cursorRow and hasFocus and not PopupShown() then
    cursor:ClearAllPoints()
    cursor:SetPoint("RIGHT", cursorRow, "LEFT", ns.LIST_CURSOR_GAP, 0)
    cursor:Show()
  else
    cursor:Hide()
  end

  local under = hasFocus and zone == "results" and TooltipOn() and not PopupShown() and results[resultIndex]
  if under then
    ShowTooltip(under)
  else
    HideTooltip()
  end

  scrollBar:Update(resultOffset, resultVisible, #results)
  scrollBar:SetStickHint(#results > resultVisible)

  if Data.searching then
    emptyText:SetText(_G.SEARCHING or "Searching...")
  elseif Data.failed then
    emptyText:SetText(_G.AUCTION_HOUSE_BROWSE_FAILURE or _G.ERR_AUCTION_DATABASE_ERROR or "The search failed.")
  else
    emptyText:SetText(_G.BROWSE_NO_RESULTS or "No items found")
  end
  emptyText:SetShown(#results == 0)

  if Data.searching then
    Window.SetStatus(_G.SEARCHING or "Searching...")
  else
    -- What narrows the results, then how many there are.
    local parts = {}
    if not favorites then
      if searchText ~= "" then
        table.insert(parts, ("\"%s\""):format(searchText))
      end
      local changed = Filters.Changed()
      if changed > 0 then
        table.insert(parts, ("%s: %d"):format(FILTER_LABEL, changed))
      end
    end
    if #results > 0 then
      table.insert(parts, ("%s%s"):format(BreakUpLargeNumbers(#results), Data.full and "" or "+"))
    end
    Window.SetStatus(table.concat(parts, "  -  "))
  end

  -- The next batch before the cursor (or the view) gets to the end.
  local deepest = math.max(zone == "results" and resultIndex or 0, resultOffset + resultVisible)
  if not Data.full and #results - deepest < LOAD_AHEAD then
    Data.More()
  end
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

local function Move(delta)
  if zone == "categories" then
    local to = Clamp(categoryIndex + delta, 1, #entries)
    if to == categoryIndex then
      return false
    end
    categoryIndex = to
  elseif zone == "headers" then
    if delta > 0 and #Data.results > 0 then
      zone = "results"
    else
      return false
    end
  else
    if delta < 0 and resultIndex == 1 then
      zone = "headers"
    else
      local to = Clamp(resultIndex + delta, 1, #Data.results)
      if to == resultIndex then
        return false
      end
      resultIndex = to
    end
  end
  return true
end

local function Side(delta)
  if zone == "categories" then
    if delta > 0 then
      zone = #Data.results > 0 and "results" or "headers"
      resultIndex = Clamp(resultIndex, resultOffset + 1, resultOffset + resultVisible)
      return true
    end
  elseif zone == "results" then
    if delta < 0 then
      zone = "categories"
      return true
    end
  else
    -- Along the headers that sort; left of the first, the categories.
    local to = headerIndex + delta
    while COLUMNS[to] and not COLUMNS[to].sort do
      to = to + delta
    end
    if COLUMNS[to] then
      headerIndex = to
      return true
    elseif delta < 0 then
      zone = "categories"
      return true
    end
  end
  return false
end

local function Press(button, held)
  if Keyboard.Press(button, held) or Filters.Press(button, held) then
    dirty = true
    return true
  end
  local detail = Detail()
  if detail then
    if detail.Press(button, held) then
      return true
    elseif button == "PAD2" and not held then
      -- Back to the results, the cursor where it was.
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
      detail.Close()
      ShowLists(true)
      dirty = true
      return true
    end
    return false
  end
  local moved
  if button == "PADDUP" then
    moved = Move(-1)
  elseif button == "PADDDOWN" then
    moved = Move(1)
  elseif button == "PADDLEFT" then
    moved = Side(-1)
  elseif button == "PADDRIGHT" then
    moved = Side(1)
  elseif held then
    return false
  elseif button == "PAD1" then
    if zone == "categories" and entries[categoryIndex] then
      if entries[categoryIndex].special then
        PickSpecial(entries[categoryIndex].special)
      else
        PickCategory(entries[categoryIndex])
      end
    elseif zone == "headers" then
      local order = COLUMNS[headerIndex].sort
      if order == sortOrder then
        sortReverse = not sortReverse
      else
        sortOrder, sortReverse = order, false
      end
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      Search()
    else
      local result = Data.results[resultIndex]
      local info = result and Data.Info(result.itemKey)
      if info then
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        ShowLists(false)
        HideTooltip()
        -- Stackable goods are bought by amount, everything else auction
        -- by auction.
        if info.isCommodity then
          Commodity.Open(result, info)
        else
          Item.Open(result, info)
        end
      else
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
      end
    end
    dirty = true
    return true
  elseif button == "PADRSTICK" then
    Window.ToggleTooltip()
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    dirty = true
    return true
  elseif button == "PAD3" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    Search()
    dirty = true
    return true
  elseif button == "PAD4" then
    local result = zone == "results" and Data.results[resultIndex]
    if result then
      -- The star on or off.
      local on = not Data.Favorite(result.itemKey)
      PlaySound(Data.SetFavorite(result.itemKey, on) and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
        or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    elseif zone == "categories" and searchText ~= "" then
      searchText = ""
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
      if not favorites then
        Search()
      end
    end
    dirty = true
    return true
  else
    return false
  end
  if moved then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    dirty = true
  end
  return true -- a D-pad press is ours also at a list's end
end

local lastScroll = 0

local function Update()
  local detail = Detail()
  if detail then
    detail.Update()
    return
  end
  -- The right stick scrolls the results; the cursor comes along when it
  -- is in them.
  local _, y = ns.RightStick()
  local now = GetTime()
  if y and math.abs(y) >= SCROLL_PUSH and now - lastScroll >= SCROLL_EVERY then
    lastScroll = now
    local total = #Data.results
    local to = Clamp(resultOffset + (y > 0 and -1 or 1), 0, math.max(0, total - resultVisible))
    if to ~= resultOffset then
      resultOffset = to
      if zone == "results" then
        resultIndex = Clamp(resultIndex, resultOffset + 1, resultOffset + resultVisible)
      end
      dirty = true
    end
  end
  RestOnResult(hasFocus and zone == "results" and TooltipOn() and Data.results[resultIndex] or nil, resultIndex)
  if dirty then
    Draw()
  end
end

local function Prompts()
  local detail = Detail()
  if detail then
    return detail.Prompts()
  end
  if Keyboard.IsShown() then
    return Keyboard.Prompts()
  elseif Filters.IsShown() then
    return Filters.Prompts()
  end
  local prompts = {}
  if zone == "categories" then
    table.insert(prompts, { "PAD1", L["Select"] })
    if searchText ~= "" then
      table.insert(prompts, { "PAD4", L["Clear search"] })
    end
  elseif zone == "results" then
    table.insert(prompts, { "PAD1", L["Select"] })
    local result = Data.results[resultIndex]
    if result and C_AuctionHouse.FavoritesAreAvailable and C_AuctionHouse.FavoritesAreAvailable() then
      table.insert(prompts, { "PAD4", Data.Favorite(result.itemKey)
        and (_G.AUCTION_HOUSE_DROPDOWN_REMOVE_FAVORITE or L["Remove favourite"])
        or (_G.AUCTION_HOUSE_DROPDOWN_SET_FAVORITE or L["Add favourite"]) })
    end
  elseif zone == "headers" then
    table.insert(prompts, { "PAD1", L["Sort"] })
  end
  table.insert(prompts, { "PAD3", _G.SEARCH or "Search" })
  if #Data.results > resultVisible then
    table.insert(prompts, { "RSTICK_UPDOWN", L["Scroll"] })
  end
  if zone == "results" then
    table.insert(prompts, { "PADRSTICK", TooltipOn() and L["Hide tooltip"] or L["Show tooltip"] })
  end
  table.insert(prompts, { "PAD2", _G.CLOSE or "Close" })
  return prompts
end

local shown = false
local searched = false -- this visit to the auction house

-- A new visit starts with an empty search box, as Blizzard's.
ns.On("AUCTION_HOUSE_CLOSED", function()
  searched, searchText, favorites = false, "", false
end)

Data.OnChange(function()
  dirty = true
  if shown and not Detail() then
    Draw()
    Window.Render()
  end
end)

-- For the Trader (TradeCat_Trader): an item's page, as Cross on
-- its result opens it. The Buy tab has to be the one in view
-- (ns.AuctionWindow.ShowTab). False while the game doesn't know the item
-- yet. plan: what the Trader would buy, its limit and what to tell it of
-- a purchase (C.Open in AuctionCommodity.lua, I.Open in AuctionItem.lua).
ns.AuctionBuy = {
  OpenItem = function(itemKey, plan)
    local info = Data.Info(itemKey)
    if not (shown and info) then
      return false
    end
    Keyboard.Hide()
    Filters.Hide()
    Commodity.Close()
    Item.Close()
    ShowLists(false)
    HideTooltip()
    if info.isCommodity then
      Commodity.Open({ itemKey = itemKey }, info, plan)
    else
      Item.Open({ itemKey = itemKey }, info, plan)
    end
    dirty = true
    Window.Render()
    return true
  end,
}

Window.AddPage("Buy", {
  Build = Build,
  Show = function()
    shown = true
    ShowLists(true)
    BuildEntries()
    -- Once per visit to the auction house, ours asks: what Blizzard's
    -- window searched for as it opened went by its filters, not ours.
    if Data.scanChangedBrowse or not searched or (#Data.results == 0 and not Data.searching) then
      searched = true
      Search()
    end
    Draw()
  end,
  Hide = function()
    shown = false
    Keyboard.Hide()
    Filters.Hide()
    Commodity.Close()
    Item.Close()
    ShowLists(false)
    HideTooltip()
  end,
  Press = Press,
  Update = Update,
  Focus = function(has)
    hasFocus = has
    if not has then
      Keyboard.Hide()
      Filters.Hide()
    end
    Commodity.Focus(has)
    Item.Focus(has)
    if shown and not Detail() then
      Draw()
    end
  end,
  Prompts = Prompts,
})

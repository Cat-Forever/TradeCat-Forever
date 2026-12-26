if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The search filters of the auction house window's Buy tab (AuctionBuy.lua),
-- as the Filter menu of Blizzard's window: a level range and the filters
-- the game offers (C_AuctionHouse.GetFilterGroups: usable only, the
-- qualities...), in a popup of our own.
--
--   D-pad up / down     move the cursor
--   D-pad left / right  on a level: one down / up, held it keeps counting
--                       (0: no limit)
--   Cross               tick or untick; on a level: no limit
--   Triangle            all as at first
--   Square or Circle    close and search with them
--
-- The filters are our own copy, kept with the addon's settings; Blizzard's
-- (g_auctionHouseFilters) are only read for what a fresh set looks like
-- (AUCTION_HOUSE_DEFAULT_FILTERS) and never written.
--
--   ns.AuctionFilters.Show(o)     o = { over = frame, onSearch = fn() }
--   ns.AuctionFilters.Hide() / IsShown()
--   ns.AuctionFilters.Press(button, held)   true: it is up and took it
--   ns.AuctionFilters.Query()     minLevel, maxLevel, filters (an array),
--                                 for the browse query
--   ns.AuctionFilters.Changed()   how many differ from a fresh set
--   ns.AuctionFilters.Prompts()   the legend while it is up

local WIDTH = 300
local ROW = 22
local PAD = 14
-- The highest level there is to ask for: the game's level cap, read when
-- the popup opens (a fixed number was wrong for this client).
local MAX_LEVEL = 80

local function LevelCap()
  for _, name in ipairs({ "GetMaxLevelForLatestExpansion", "GetMaxLevelForPlayerExpansion", "GetMaxPlayerLevel" }) do
    local read = _G[name]
    local ok, level = pcall(read or error)
    if ok and type(level) == "number" and level > 0 then
      return level
    end
  end
  return MAX_LEVEL
end

local F = {}
ns.AuctionFilters = F

local popup, insets = ns.CreateSkinnedFrame("dialog", "TradeCatAuctionFilters", UIParent)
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

local title = popup:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOP", 0, -(insets.top + PAD))
title:SetText(_G.FILTER or _G.FILTERS or "Filter")

---------------------------------------------------------------------------
-- The filters
---------------------------------------------------------------------------

local function Defaults()
  local filters = {}
  for filter, on in pairs(_G.AUCTION_HOUSE_DEFAULT_FILTERS or {}) do
    filters[filter] = on and true or false
  end
  return filters
end

-- Ours, kept: { minLevel, maxLevel, filters = { [filter] = bool } }. A
-- filter the game has since added or dropped is taken from a fresh set.
local function Saved()
  local saved = ns.db.auctionFilters
  local fresh = Defaults()
  if type(saved) ~= "table" or type(saved.filters) ~= "table" then
    saved = { minLevel = 0, maxLevel = 0, filters = fresh }
    ns.db.auctionFilters = saved
  else
    for filter in pairs(saved.filters) do
      if fresh[filter] == nil then
        saved.filters[filter] = nil
      end
    end
    for filter, on in pairs(fresh) do
      if saved.filters[filter] == nil then
        saved.filters[filter] = on
      end
    end
  end
  return saved
end

function F.Query()
  local saved = Saved()
  local filters = {}
  for filter, on in pairs(saved.filters) do
    if on then
      table.insert(filters, filter)
    end
  end
  table.sort(filters)
  return saved.minLevel > 0 and saved.minLevel or nil, saved.maxLevel > 0 and saved.maxLevel or nil, filters
end

function F.Changed()
  local saved = Saved()
  local count = (saved.minLevel > 0 and 1 or 0) + (saved.maxLevel > 0 and 1 or 0)
  for filter, on in pairs(Defaults()) do
    if saved.filters[filter] ~= on then
      count = count + 1
    end
  end
  return count
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------

-- What the cursor moves through: the two levels, the filters in the
-- game's order (group by group).
local entries = {} -- { kind = "min" | "max" | "filter", filter, label }
local rowFrames = {}
local index = 1
local state = {}

local function FilterName(filter)
  local names = _G.AUCTION_HOUSE_FILTER_STRINGS
  local name = names and names[filter]
  return name and name ~= "" and name or ("Filter %s"):format(tostring(filter))
end

local function BuildEntries()
  wipe(entries)
  table.insert(entries, { kind = "min", label = L["Min level"] })
  table.insert(entries, { kind = "max", label = L["Max level"] })
  local saved = Saved()
  local seen = {}
  local ok, groups = pcall(C_AuctionHouse.GetFilterGroups)
  for _, group in ipairs(ok and groups or {}) do
    for _, filter in ipairs(group.filters or {}) do
      if saved.filters[filter] ~= nil and not seen[filter] then
        seen[filter] = true
        table.insert(entries, { kind = "filter", filter = filter, label = FilterName(filter) })
      end
    end
  end
  -- (whatever the groups leave out, so nothing set stays out of reach)
  local rest = {}
  for filter in pairs(saved.filters) do
    if not seen[filter] then
      table.insert(rest, filter)
    end
  end
  table.sort(rest)
  for _, filter in ipairs(rest) do
    table.insert(entries, { kind = "filter", filter = filter, label = FilterName(filter) })
  end
end

local function EnsureRows()
  for i = #rowFrames + 1, #entries do
    local row = CreateFrame("Frame", nil, popup)
    row:SetHeight(ROW)
    local y = insets.top + PAD + 24 + (i - 1) * ROW
    row:SetPoint("TOPLEFT", insets.left + PAD, -y)
    row:SetPoint("TOPRIGHT", -(insets.right + PAD), -y)
    row.selection = row:CreateTexture(nil, "BACKGROUND")
    row.selection:SetAllPoints()
    ns.SkinHighlight(row.selection)
    -- The game's tick box.
    row.box = row:CreateTexture(nil, "ARTWORK")
    row.box:SetSize(ROW, ROW)
    row.box:SetPoint("LEFT", 0, 0)
    row.box:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
    row.check = row:CreateTexture(nil, "OVERLAY")
    row.check:SetAllPoints(row.box)
    row.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetPoint("LEFT", ROW + 4, 0)
    row.value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.value:SetPoint("RIGHT", -6, 0)
    rowFrames[i] = row
  end
  popup:SetSize(WIDTH, insets.top + PAD + 24 + #entries * ROW + PAD + insets.bottom)
end

local function Draw()
  local saved = Saved()
  index = math.max(1, math.min(index, #entries))
  for i, row in ipairs(rowFrames) do
    local entry = entries[i]
    row:SetShown(entry ~= nil)
    if entry then
      local here = i == index
      row.selection:SetShown(here)
      row.label:SetText(entry.label)
      local ticked = entry.kind == "filter"
      row.box:SetShown(ticked)
      row.check:SetShown(ticked and saved.filters[entry.filter] == true)
      row.label:ClearAllPoints()
      row.label:SetPoint("LEFT", ticked and (ROW + 4) or 6, 0)
      if entry.kind == "min" or entry.kind == "max" then
        local level = entry.kind == "min" and saved.minLevel or saved.maxLevel
        local text = level > 0 and tostring(level) or ("|cff808080%s|r"):format(L["No limit"])
        -- The arrows of a value left / right change, on the row in hand.
        row.value:SetText(here and ("%s  %s"):format(ns.KeyGlyph("DPAD_LEFTRIGHT", 22), text) or text)
      else
        row.value:SetText("")
      end
    end
  end
end

---------------------------------------------------------------------------
-- The popup
---------------------------------------------------------------------------

function F.Show(o)
  wipe(state)
  for key, value in pairs(o) do
    state[key] = value
  end
  MAX_LEVEL = LevelCap()
  BuildEntries()
  EnsureRows()
  index = 1
  local over = state.over or UIParent
  popup:SetScale(over:GetEffectiveScale() / UIParent:GetEffectiveScale())
  popup:ClearAllPoints()
  popup:SetPoint("CENTER", over, "CENTER", 0, 0)
  dim:ClearAllPoints()
  dim:SetAllPoints(over)
  dim:SetShown(over ~= UIParent)
  popup:Show()
  Draw()
end

function F.Hide()
  popup:Hide()
end

function F.IsShown()
  return popup:IsShown()
end

popup:SetScript("OnHide", function()
  dim:Hide()
end)

function F.Press(button, held)
  if not popup:IsShown() then
    return false
  end
  local saved = Saved()
  local entry = entries[index]
  if button == "PADDUP" or button == "PADDDOWN" then
    local to = math.max(1, math.min(#entries, index + (button == "PADDUP" and -1 or 1)))
    if to ~= index then
      index = to
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    end
  elseif button == "PADDLEFT" or button == "PADDRIGHT" then
    if entry.kind == "min" or entry.kind == "max" then
      local key = entry.kind == "min" and "minLevel" or "maxLevel"
      local step = button == "PADDLEFT" and -1 or 1
      local to = math.max(0, math.min(MAX_LEVEL, saved[key] + step))
      -- The two never cross, and neither moves the other. The lowest
      -- level stops at the highest. The highest counts from the lowest:
      -- up from "no limit" it starts there, and down past it is "no limit"
      -- again (down from "no limit" starts at the top).
      if key == "minLevel" then
        if saved.maxLevel > 0 then
          to = math.min(to, saved.maxLevel)
        end
      elseif saved[key] == 0 then
        to = step > 0 and math.max(1, saved.minLevel) or MAX_LEVEL
      elseif to < saved.minLevel then
        to = 0
      end
      if to ~= saved[key] then
        saved[key] = to
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      end
    end
  elseif held then
    return true
  elseif button == "PAD1" then
    if entry.kind == "filter" then
      saved.filters[entry.filter] = not saved.filters[entry.filter]
      PlaySound(saved.filters[entry.filter] and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
        or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    else
      -- A level: Cross takes its limit off.
      saved[entry.kind == "min" and "minLevel" or "maxLevel"] = 0
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    end
  elseif button == "PAD4" then
    saved.minLevel, saved.maxLevel, saved.filters = 0, 0, Defaults()
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
  elseif button == "PAD2" or button == "PAD3" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    popup:Hide()
    if state.onSearch then
      state.onSearch()
    end
    return true
  end
  Draw()
  return true -- while it is up, every press is the popup's
end

-- The legend: what Cross does on the row in hand, Triangle only while
-- something is set.
function F.Prompts()
  local saved = Saved()
  local entry = entries[index]
  local prompts = {}
  if entry and entry.kind == "filter" then
    table.insert(prompts, { "PAD1", L["Select"] })
  elseif entry then
    table.insert(prompts, { "DPAD_LEFTRIGHT", L["Change"] })
    if saved[entry.kind == "min" and "minLevel" or "maxLevel"] > 0 then
      table.insert(prompts, { "PAD1", L["No limit"] })
    end
  end
  if F.Changed() > 0 then
    table.insert(prompts, { "PAD4", L["Clear filters"] })
  end
  -- Both close and search: one entry, the two glyphs before it.
  table.insert(prompts, { { "PAD3", "PAD2" }, _G.SEARCH or "Search" })
  return prompts
end

ns.On("AUCTION_HOUSE_CLOSED", F.Hide)

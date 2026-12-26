if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The bags' layout (docs/bags-window-plan.md, build step 1).
--
-- Blizzard's own bag window stays the window: its item buttons are placed
-- again after each of Blizzard's own passes, so its cursor, its buttons and
-- its actions work as they are, in fights too. Three layouts:
--   One bag     every slot in one grid, the backpack first, no bag buttons
--               between the items
--   Categories  the items in sections (Equipment, Consumables, ...), a
--               label above each; sections that fit share a row, one slot
--               apart, so a handful of small sections stays a few rows
--   By bag      Blizzard's order, each bag starting on a new row under a
--               label with its name and free slots
-- and "The game's own": the bags stay as the game lays them out, without
-- our bag column. The helpers that don't need a layout of ours still work
-- there (Layout.Usable): marks, the R3 menu, search, Square by place. To
-- leave the bags alone altogether (for another bag addon), this addon is
-- turned off: it is an addon of its own (TradeCat_Bags).
--
-- Size: columns (6 to 20), the slots' size and spacing, the window's scale,
-- and the most height the bags may take on screen. When the rows don't fit
-- that height, the bags get more columns, one at a time, until they do;
-- only when 20 columns don't fit either does the window scale down (not
-- below half size: past that the bags go over the limit instead).
--
-- A section starts on a new row, under its headline. Every row is full:
-- short rows are padded with filler buttons (ours, made at load), drawn as
-- dim slots, so Blizzard's cursor grid (one column per distinct x, the
-- same count in the next column) never changes rows on Left/Right. The
-- cursor can rest on a dim slot; nothing happens there. Out of fights jump
-- overrides take it past them to the nearest real slot; in a fight
-- Blizzard's cursor refuses an addon's overrides, so there it can stop on
-- one. With "one empty slot per kind" all but one free slot of each kind
-- of bag lose their place (not drawn, skipped by the cursor); the one kept
-- shows the count.
--
-- The slots' size is each button's scale, so everything on a button (icon,
-- border, count, cooldown) grows with it; places are divided by it, since
-- a frame's anchor offsets are in its own scale.
--
-- Rules (the plan's "Rules"): post-hooks only; on Blizzard's frames only
-- widget calls (SetPoint, SetScale, SetSize); nothing written onto them;
-- every frame of ours made at load, never while the bags are open.
--
-- The bag buttons go into BagBar.lua's column (ns.UpdateBagColumn), which
-- reads the rows from here. BagsTweak.lua changes the settings on the open
-- bags; ns.BagsLayout.Apply() lays them out again at once.

local Layout = {}
ns.BagsLayout = Layout

local DEFAULTS = {
  layout = "onebag", -- "onebag" | "categories" | "bybag" | "off"
  columns = 10,
  height = 100, -- percent of the room above the bags' bottom edge
  slot = 100, -- percent of Blizzard's slot size
  spacing = 5, -- between slots
  scale = 100, -- percent, the whole window
  bankScale = 100, -- percent, the bank's whole window (BankLayout.lua)
  empty = "all", -- "all" | "one" (one free slot per kind of bag, with a count)
}
local MIN_COLUMNS, MAX_COLUMNS = 6, 20

local function Percent(value)
  return ("%d%%"):format(math.floor(value + 0.5))
end

-- The settings, for the settings panel and the tweak panel: both build
-- their rows from this list. choices: { value, label }.
Layout.OPTIONS = {
  {
    key = "layout", kind = "choice", name = L["Layout"],
    tooltip = L["How your bags are laid out. The game's own keeps the game's layout, with the marks, the item menu and the search still working."],
    choices = {
      { "onebag", L["One bag"] }, { "categories", L["Categories"] }, { "bybag", L["By bag"] },
      { "off", L["The game's own"] },
    },
  },
  {
    key = "columns", kind = "slider", name = L["Columns"], min = MIN_COLUMNS, max = MAX_COLUMNS, step = 1,
    tooltip = L["How many slots wide the bags are. They get wider by themselves when they would not fit the height below."],
  },
  {
    key = "height", kind = "slider", name = L["Height limit"], min = 40, max = 100, step = 5, format = Percent,
    tooltip = L["The most height the bags may take on screen. Bags that would be taller get more columns until they fit."],
  },
  {
    key = "slot", kind = "slider", name = L["Slot size"], min = 80, max = 130, step = 5, format = Percent,
    tooltip = L["The size of each slot."],
  },
  {
    key = "spacing", kind = "slider", name = L["Spacing"], min = 0, max = 12, step = 1,
    tooltip = L["The room between slots."],
  },
  {
    key = "scale", kind = "slider", name = L["Window size"], min = 60, max = 130, step = 5, format = Percent,
    tooltip = L["The size of the whole bag window."],
  },
  {
    key = "bankScale", kind = "slider", name = L["Bank window size"], min = 60, max = 130, step = 5, format = Percent,
    tooltip = L["The size of the whole bank window. Open the bank to see it change."],
  },
  {
    key = "empty", kind = "choice", name = L["Empty slots"],
    tooltip = L["Every empty slot, or one per kind of bag with the number of free slots on it."],
    choices = { { "all", L["All"] }, { "one", L["One per kind"] } },
  },
}
for _, option in ipairs(Layout.OPTIONS) do
  option.default = DEFAULTS[option.key]
end

local function Opt(key)
  local saved = ns.db and ns.db.bags
  local value = saved and saved[key]
  if value == nil then
    return DEFAULTS[key]
  end
  return value
end
Layout.Get = Opt

ns.OnInit(function()
  if type(ns.db.bags) ~= "table" then
    ns.db.bags = {}
    -- 1.x's "Bags in a column" off meant: leave the game's bags alone.
    if ns.db.bagBar == false then
      ns.db.bags.layout = "off"
    end
  end
  for key, value in pairs(DEFAULTS) do
    if ns.db.bags[key] == nil then
      ns.db.bags[key] = value
    end
  end
end)

local bags = ContainerFrameCombinedBags
local GamepadUI = ns.GamepadUI

local usable = bags ~= nil and GamepadBagBar ~= nil and bags.UpdateItemLayout ~= nil
  and bags.UpdateFrameSize ~= nil and bags.EnumerateValidItems ~= nil

-- Whether the bags are ours to help with at all: the controller UI is on.
local function Usable()
  return usable and ns.db ~= nil and GamepadUI() and GamepadBagBar.GetBagButton ~= nil
end
Layout.Usable = Usable

-- Whether a layout of ours arranges them (not "The game's own").
local function Active()
  return Usable() and Opt("layout") ~= "off"
end
Layout.Active = Active

-- What the last layout placed, for BagBar.lua: rows = { { y = top edge from
-- the window's top, buttons = { by column } }, ... } top to bottom, in the
-- window's units; cell and pitch a slot's size and row distance there;
-- slotScale each button's scale; bottom the last row's bottom edge.
Layout.rows = {}
-- For BagsInput.lua: each section's first button, in order, and the
-- section's number by button (a bag in By bag, a category in Categories).
Layout.sections, Layout.sectionOf = {}, {}
Layout.cell, Layout.pitch, Layout.slotScale, Layout.bottom, Layout.columns = 37, 42, 1, 63, 10

if not usable then
  function Layout.Apply() end
  return
end

local ITEM = 37 -- Blizzard's item button
local LEFT, RIGHT = 7, 8 -- window's edges to the first and last column
local TOP = 63 -- window's top to the first row (Blizzard's)
local LABEL = 18 -- a headline's line above a section's first row
local GROUP_GAP = 6 -- more room above a headline, after the rows before it
local INLINE_MIN = 2 -- a section beside another is at least this wide, for its headline
local MIN_FIT = 0.5 -- the window is never scaled below this to fit
local SCREEN_TOP = 20 -- kept free above the bags
local NATIVE_SPACING = 5
local FILLERS, LABELS, COUNTS = 240, 16, 12
local FILLER_ATLAS = "bags-item-slot64"
local FILLER_ALPHA = 0.35 -- a dim slot: no slot here, but the cursor can rest on it
local DEFAULT_BOTTOM = 45 -- until Blizzard's own size was measured

---------------------------------------------------------------------------
-- Frames of ours, made now (at load), never while the bags are open
---------------------------------------------------------------------------

-- Fillers: Buttons, so Blizzard's cursor collects them and can rest on one.
-- No click, no fields: only placed or not.
local fillers = {}
for i = 1, FILLERS do
  local filler = CreateFrame("Button", nil, bags)
  filler:SetSize(ITEM, ITEM)
  local art = filler:CreateTexture(nil, "BACKGROUND")
  art:SetAllPoints()
  if not pcall(art.SetAtlas, art, FILLER_ATLAS) then
    art:SetColorTexture(0.1, 0.1, 0.1, 1)
  end
  art:SetAlpha(FILLER_ALPHA)
  art:SetDesaturated(true)
  fillers[i] = filler
end

-- Headlines and counts: font strings on a plain frame (not a Button, so the
-- cursor never sees it), drawn above the items.
local labelHolder = CreateFrame("Frame", nil, bags)
labelHolder:SetAllPoints()
labelHolder:SetFrameLevel(bags:GetFrameLevel() + 20)
local labels = {}
for i = 1, LABELS do
  local label = labelHolder:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  label:SetJustifyH("LEFT")
  label:SetWordWrap(false)
  label:Hide()
  labels[i] = label
end
local countTexts = {}
for i = 1, COUNTS do
  local count = labelHolder:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  count:Hide()
  countTexts[i] = count
end

---------------------------------------------------------------------------
-- The items, in reading order
---------------------------------------------------------------------------

local KEYRING = (Enum and Enum.BagIndex and Enum.BagIndex.Keyring) or KEYRING_CONTAINER or -1
local CLASS = Enum and Enum.ItemClass or {}

local function BagRank(bag)
  return bag == KEYRING and 100 or bag -- the key ring last
end

local extendedFirst

local function ReadingOrder(a, b)
  -- An account without an authenticator: the backpack's locked extra slots
  -- sit apart, at the top, as in Blizzard's order.
  if extendedFirst then
    local extendedA, extendedB = a:IsExtended(), b:IsExtended()
    if extendedA ~= extendedB then
      return extendedA
    end
  end
  local bagA, bagB = BagRank(a:GetBagID()), BagRank(b:GetBagID())
  if bagA ~= bagB then
    return bagA < bagB
  end
  return a:GetID() < b:GetID()
end

-- Every slot Blizzard shows (not those of a bag folded with Square on its
-- bag button), the backpack's first slot first.
local function ShownItems()
  local items = {}
  for _, item in bags:EnumerateValidItems() do
    local bagButton = GamepadBagBar:GetBagButton(item:GetBagID())
    if not bagButton or bagButton.isCollapsed ~= true then
      items[#items + 1] = item
    end
  end
  extendedFirst = IsAccountSecured ~= nil and not IsAccountSecured()
  table.sort(items, ReadingOrder)
  return items
end

local function IsEmpty(item)
  return C_Container.GetContainerItemInfo(item:GetBagID(), item:GetID()) == nil
end

-- What a bag takes: 0 for an ordinary bag, the bag family of a quiver, ammo
-- pouch, soul or profession bag, -1 for the key ring. A free slot is only
-- as good as its kind: an ammo pouch's takes nothing but ammo.
local function KindOf(bag)
  if bag == KEYRING then
    return -1
  end
  local _, family = C_Container.GetContainerNumFreeSlots(bag)
  return family or 0
end

---------------------------------------------------------------------------
-- Sections (the Categories layout)
---------------------------------------------------------------------------

local SECTIONS = {
  { key = "new", label = L["New"] },
  { key = "equipment", label = L["Equipment"] },
  { key = "consumables", label = L["Consumables"] },
  { key = "quest", label = L["Quest"] },
  { key = "trade", label = L["Trade Goods"] },
  { key = "ammo", label = L["Ammo"] },
  { key = "containers", label = L["Containers"] },
  { key = "keys", label = L["Keys"] },
  { key = "other", label = L["Other"] },
  { key = "junk", label = L["Junk"] },
}

local function ClassSection(classID)
  if classID == CLASS.Weapon or classID == CLASS.Armor then
    return "equipment"
  end
  if classID == CLASS.Consumable then
    return "consumables"
  end
  if classID == CLASS.Tradegoods or classID == CLASS.Reagent or classID == CLASS.Gem then
    return "trade"
  end
  if classID == CLASS.Projectile then
    return "ammo"
  end
  if classID == CLASS.Key then
    return "keys"
  end
  return "other"
end

local function SectionOf(bag, slot)
  if bag == KEYRING then
    return "keys"
  end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  if not info then
    return "other"
  end
  if C_NewItems and C_NewItems.IsNewItem and C_NewItems.IsNewItem(bag, slot) then
    return "new"
  end
  if info.quality == 0 or (ns.BagsData and ns.BagsData.IsJunk(info.itemID)) then
    return "junk"
  end
  local classID
  if info.itemID and C_Item.GetItemInfoInstant then
    classID = select(6, C_Item.GetItemInfoInstant(info.itemID))
  end
  local quest = C_Container.GetContainerItemQuestInfo and C_Container.GetContainerItemQuestInfo(bag, slot)
  if classID == CLASS.Questitem or (quest and (quest.isQuestItem or quest.questID)) then
    return "quest"
  end
  if info.hasLoot then
    return "containers"
  end
  return ClassSection(classID)
end

-- For BagsViewer.lua: the section of an item that isn't in a slot here (a
-- remembered one), by what is known of it without the slot.
function Layout.SectionOfItem(itemID, quality)
  if quality == 0 or (ns.BagsData and ns.BagsData.IsJunk(itemID)) then
    return "junk"
  end
  local classID = itemID and C_Item.GetItemInfoInstant and select(6, C_Item.GetItemInfoInstant(itemID)) or nil
  if classID == CLASS.Questitem then
    return "quest"
  end
  return ClassSection(classID)
end
Layout.SECTIONS = SECTIONS

---------------------------------------------------------------------------
-- Groups: what goes where, before any button is touched
---------------------------------------------------------------------------

local function BagLabel(bag, free)
  local name = C_Container.GetBagName(bag)
  if not name or name == "" then
    name = bag == KEYRING and (_G.KEYRING or L["Keys"]) or (_G.BAGSLOT or "Bag")
  end
  return L["%s (%d free)"]:format(name, free)
end

-- groups = { { label = text or nil, list = { buttons } }, ... } in order,
-- counts = button -> the number on a kept free slot, spare = the free slots
-- that lose their place, inline = whether groups that fit share a row.
local function Build(items)
  local mode = Opt("layout")
  local single = Opt("empty") == "one"
  local groups, counts, spare = {}, {}, {}

  -- The free slots of one kind into list: all of them, or the first with
  -- the count.
  local function AddFree(list, free)
    if single and #free > 1 then
      list[#list + 1] = free[1]
      counts[free[1]] = #free
      for i = 2, #free do
        spare[#spare + 1] = free[i]
      end
    else
      for _, item in ipairs(free) do
        list[#list + 1] = item
      end
    end
  end

  -- Free slots by kind of bag, ordinary bags first.
  local function ByKind(free)
    local byKind, kinds = {}, {}
    for _, item in ipairs(free) do
      local kind = KindOf(item:GetBagID())
      if not byKind[kind] then
        byKind[kind] = {}
        kinds[#kinds + 1] = kind
      end
      table.insert(byKind[kind], item)
    end
    table.sort(kinds, function(a, b)
      if (a == 0) ~= (b == 0) then
        return a == 0
      end
      return a > b -- the key ring (-1) last
    end)
    return byKind, kinds
  end

  if mode == "bybag" then
    local byBag, order = {}, {}
    for _, item in ipairs(items) do
      local bag = item:GetBagID()
      if not byBag[bag] then
        byBag[bag] = { all = {}, used = {}, free = {} }
        order[#order + 1] = bag
      end
      table.insert(byBag[bag].all, item)
      table.insert(IsEmpty(item) and byBag[bag].free or byBag[bag].used, item)
    end
    table.sort(order, function(a, b)
      return BagRank(a) < BagRank(b)
    end)
    for _, bag in ipairs(order) do
      local entry = byBag[bag]
      local list = entry.all -- every slot in its place, as the bag has them
      if single then
        list = entry.used
        AddFree(list, entry.free)
      end
      groups[#groups + 1] = { label = BagLabel(bag, #entry.free), list = list }
    end
  elseif mode == "categories" then
    local bySection, free = {}, {}
    for _, item in ipairs(items) do
      if IsEmpty(item) then
        free[#free + 1] = item
      else
        local key = SectionOf(item:GetBagID(), item:GetID())
        bySection[key] = bySection[key] or {}
        table.insert(bySection[key], item)
      end
    end
    for _, section in ipairs(SECTIONS) do
      local list = bySection[section.key]
      if list then
        groups[#groups + 1] = { label = section.label, list = list }
      end
    end
    if #free > 0 then
      local list = {}
      local byKind, kinds = ByKind(free)
      for _, kind in ipairs(kinds) do
        AddFree(list, byKind[kind])
      end
      groups[#groups + 1] = { label = L["Empty (%d)"]:format(#free), list = list }
    end
  else -- one bag
    local list = items
    if single then
      list = {}
      local free = {}
      for _, item in ipairs(items) do
        if IsEmpty(item) then
          free[#free + 1] = item
        else
          list[#list + 1] = item
        end
      end
      local byKind, kinds = ByKind(free)
      for _, kind in ipairs(kinds) do
        AddFree(list, byKind[kind])
      end
    end
    groups[1] = { list = list }
  end
  return groups, counts, spare, mode == "categories"
end

---------------------------------------------------------------------------
-- Size: columns, height, scale
---------------------------------------------------------------------------

local bottomMargin -- what Blizzard keeps below the items (money, currencies)

-- From Blizzard's own size, right after it set it: its height less the top
-- and its rows.
local function MeasureBottom()
  local ok, rows = pcall(bags.GetRows, bags)
  if ok and type(rows) == "number" and rows > 0 then
    local margin = bags:GetHeight() - TOP - (rows * ITEM + (rows - 1) * NATIVE_SPACING)
    if margin > 0 and margin < 400 then
      bottomMargin = margin
    end
  end
end

-- The groups as rows of cells, top to bottom: each row { cells = { by
-- column: a button, or nil for a filler }, labels = { { column (from 0),
-- width (in cells), text }, ... } or nil }. A group starts on a new row
-- under its headline. With inline, a group of one row goes beside the one
-- before it when both fit the row, one cell apart.
local function Flow(groups, columns, inline)
  local rows = {}
  local open -- the row a next small group may share, and how much of it is taken
  for _, group in ipairs(groups) do
    local list = group.list
    local count = #list
    local width = math.max(count, INLINE_MIN)
    local small = inline and group.label ~= nil and width <= columns
    if count == 0 then -- luacheck: ignore 542
      -- nothing to show, not even a headline
    elseif small and open and open.used + 1 + width <= columns then
      local start = open.used + 1
      table.insert(open.row.labels, { column = start, width = width, text = group.label })
      for i, button in ipairs(list) do
        open.row.cells[start + i] = button
      end
      open.used = start + width
    else
      local row
      for from = 1, count, columns do
        row = { cells = {} }
        for i = 1, math.min(columns, count - from + 1) do
          row.cells[i] = list[from + i - 1]
        end
        if from == 1 and group.label then
          row.labels = { { column = 0, width = small and width or columns, text = group.label } }
        end
        rows[#rows + 1] = row
      end
      open = small and { row = row, used = width } or nil
    end
  end
  return rows
end

Layout.Flow = Flow -- BagsViewer.lua lays remembered bags out the same way

-- The last row's bottom edge, from the window's top.
local function Bottom(rows, pitch, spacing)
  local y = TOP
  for index, row in ipairs(rows) do
    if row.labels then
      y = y + LABEL + (index > 1 and GROUP_GAP or 0)
    end
    y = y + pitch
  end
  return y - spacing
end

-- The most height the window may take, in its parent's units.
local function Room()
  local parent = bags:GetParent() or UIParent
  local ratio = UIParent:GetEffectiveScale() / parent:GetEffectiveScale()
  local offset = _G.CONTAINER_OFFSET_Y or 85 -- the bags' bottom edge above the screen's
  local room = (UIParent:GetHeight() - offset - SCREEN_TOP) * ratio
  return room * math.max(10, math.min(100, Opt("height"))) / 100
end

-- The rows, the columns, the window's height and its scale: the columns
-- asked for when the rows fit the room at the scale asked for; else more
-- columns, one at a time, until they fit; and when no width fits, the
-- narrowest of the lowest, scaled down to fit (not below MIN_FIT).
local function Fit(groups, inline, pitch, spacing)
  local wanted = math.max(0.3, Opt("scale") / 100)
  local room = Room()
  local below = bottomMargin or DEFAULT_BOTTOM
  local first = math.max(MIN_COLUMNS, math.min(MAX_COLUMNS, math.floor(Opt("columns") + 0.5)))
  local rows, columns, bottom
  for candidate = first, MAX_COLUMNS do
    local candidateRows = Flow(groups, candidate, inline)
    local candidateBottom = Bottom(candidateRows, pitch, spacing)
    if not bottom or candidateBottom < bottom - 0.01 then
      rows, columns, bottom = candidateRows, candidate, candidateBottom
    end
    if (candidateBottom + below) * wanted <= room then
      break
    end
  end
  local height = bottom + below
  local scale = wanted
  if height * wanted > room then
    scale = math.min(wanted, math.max(MIN_FIT, room / height))
  end
  return rows, columns, bottom, height, scale
end

---------------------------------------------------------------------------
-- Placing
---------------------------------------------------------------------------

local wantedScale -- the window's scale from the last layout
local lastWidth, lastHeight

local function Resize()
  if not lastWidth then
    return
  end
  if math.abs(bags:GetWidth() - lastWidth) > 0.01 then
    bags:SetWidth(lastWidth)
  end
  if math.abs(bags:GetHeight() - lastHeight) > 0.01 then
    bags:SetHeight(lastHeight)
    if NineSliceUtil and NineSliceUtil.UpdateCornerCropping then
      pcall(NineSliceUtil.UpdateCornerCropping, bags, lastHeight)
    end
  end
end

-- The window's scale, keeping the corner it hangs from where it is: its
-- anchor's offsets are in its own scale (Blizzard: the bottom right corner,
-- UpdateContainerFrameAnchors).
local function Rescale()
  if not wantedScale then
    return
  end
  local current = bags:GetScale()
  if math.abs(current - wantedScale) < 0.0005 then
    return
  end
  local point, relativeTo, relativePoint, x, y = bags:GetPoint(1)
  bags:SetScale(wantedScale)
  if point and bags:GetNumPoints() == 1 then
    local ratio = current / wantedScale
    bags:ClearAllPoints()
    bags:SetPoint(point, relativeTo, relativePoint, (x or 0) * ratio, (y or 0) * ratio)
  end
end

local function Put(button, x, y, scale)
  if math.abs(button:GetScale() - scale) > 0.0005 then
    button:SetScale(scale)
  end
  button:ClearAllPoints()
  button:SetPoint("TOPLEFT", bags, "TOPLEFT", x / scale, -y / scale)
end

---------------------------------------------------------------------------
-- The cursor goes past the dim slots (out of fights)
---------------------------------------------------------------------------

-- Jump overrides take every move that would end on a filler to the nearest
-- slot instead: Up and Down to the nearest slot of that row (Down round the
-- window's bottom too; Up from the top row is the header's), Left and Right over a gap to the next slot
-- of the same row (round the row's end to its other end). Overrides set by
-- an addon are refused in a fight, so they are dropped while one lasts (as
-- BagBar.lua's); there the cursor can stop on a dim slot.
--
-- BagBar.lua and BagSort.lua set overrides on items too (Left to the bag
-- column, Up to the header's buttons), and take theirs back by button and
-- direction when the item under them changes. So ours never go where one
-- is already, are only taken back while they are still ours, and are set
-- once more a frame after each layout, when those two have set theirs.
local DIR = SMART_NAV_INPUT_DIRECTION
local jumps = {} -- { button, direction, target }

local function CanJump()
  return DIR and SmartNavigation_AddJumpNavigationOverride
    and SmartNavigation_ClearJumpNavigationOverridesInDirection and not InCombatLockdown()
end

-- Where Blizzard keeps a button's override for a direction (only read).
local function Override(button, direction)
  return button["smartNavigationOverride-" .. (direction.dirKey or "")]
end

local function Unjump()
  if not CanJump() then
    return
  end
  for _, jump in ipairs(jumps) do
    if Override(jump[1], jump[2]) == jump[3] then
      SmartNavigation_ClearJumpNavigationOverridesInDirection(jump[1], jump[2])
    end
  end
  wipe(jumps)
end

local function Jump(button, direction, target)
  if button and target and button ~= target and Override(button, direction) == nil then
    SmartNavigation_AddJumpNavigationOverride(button, direction, target)
    jumps[#jumps + 1] = { button, direction, target }
  end
end

-- The slot of row nearest column (the left one of two as near).
local function NearestSlot(row, column)
  for distance = 0, #row.buttons do
    if row.real[column - distance] then
      return row.buttons[column - distance]
    elseif row.real[column + distance] then
      return row.buttons[column + distance]
    end
  end
end

-- The next slot of row from column in step's direction, round the end.
local function NextSlot(row, column, step)
  local count = #row.buttons
  for offset = 1, count - 1 do
    local index = (column - 1 + step * offset) % count + 1
    if row.real[index] then
      return row.buttons[index]
    end
  end
end

local function LinkPastFillers()
  Unjump()
  if not CanJump() then
    return
  end
  local rows = Layout.rows
  for index, row in ipairs(rows) do
    -- Up from the first row goes to the header (BagsTweak.lua's
    -- ns.LinkBagHeader), Down from the last comes round to the first.
    local above, below = rows[index - 1], rows[index + 1] or rows[1]
    for column, button in ipairs(row.buttons) do
      if row.real[column] then
        if above and not above.real[column] then
          Jump(button, DIR.UP, NearestSlot(above, column))
        end
        if below ~= row and not below.real[column] then
          Jump(button, DIR.DOWN, NearestSlot(below, column))
        end
        -- Not Left from the first column: that goes to the bag column.
        if column > 1 and not row.real[column - 1] then
          Jump(button, DIR.LEFT, NextSlot(row, column, -1))
        end
        if column < #row.buttons and not row.real[column + 1] then
          Jump(button, DIR.RIGHT, NextSlot(row, column, 1))
        end
      end
    end
  end
end

-- Once more a frame later (see above).
local relinking
local function LinkAgainSoon()
  if relinking then
    return
  end
  relinking = true
  C_Timer.After(0, function()
    relinking = false
    if Active() and bags:IsShown() then
      LinkPastFillers()
    end
  end)
end

ns.On("PLAYER_REGEN_DISABLED", Unjump) -- just before the lockdown starts
ns.On("PLAYER_REGEN_ENABLED", function()
  if Active() and bags:IsShown() then
    LinkPastFillers()
    LinkAgainSoon()
  end
end)

-- The cursor keeps its place when the slot under it empties (an item
-- sold, used up, moved away): the emptied slot goes to the free slots or
-- loses its place, and the cursor would go with it. Out of fights the
-- cursor is put on the slot now in that place instead.
local filled = {} -- button -> true while it held an item at the last layout

-- Where button was in the rows of the last layout: row index, column.
local function CellOf(button)
  for index, row in ipairs(Layout.rows) do
    for column, cell in ipairs(row.buttons) do
      if cell == button then
        return index, column
      end
    end
  end
end

local function CursorButton()
  return ns.NavButton()
end

local function KeepCursorPlace(current, oldRow, oldColumn)
  if not (ns.Nav() and SmartNavigation.SetTargetButtonForFrame) or InCombatLockdown() then
    return
  end
  local rows = Layout.rows
  local row = rows[math.min(oldRow, #rows)]
  local target = row and NearestSlot(row, math.min(oldColumn, #row.buttons))
  if not target or target == current then
    return
  end
  -- A frame later: outside Blizzard's own update of the bags.
  C_Timer.After(0, function()
    if not InCombatLockdown() and bags:IsShown() and CursorButton() == current
      and (not ns.UIFocused or ns.UIFocused()) then
      SmartNavigation:SetTargetButtonForFrame(bags, target)
    end
  end)
end

local function Run()
  if not Active() or not bags:IsShown() then
    return
  end
  -- Before anything moves: where the cursor is, and whether its slot held
  -- an item.
  local cursorButton = CursorButton()
  local cursorRow, cursorColumn
  if cursorButton and filled[cursorButton] then
    cursorRow, cursorColumn = CellOf(cursorButton)
  end
  local slotScale = math.max(0.5, Opt("slot") / 100)
  local spacing = math.max(0, Opt("spacing"))
  local cell = ITEM * slotScale
  local pitch = cell + spacing

  local groups, counts, spare, inline = Build(ShownItems())
  local flow, columns, bottom, height, scale = Fit(groups, inline, pitch, spacing)

  local rows = {}
  local y = TOP
  local fillerIndex, labelIndex, countIndex = 0, 0, 0
  for index, line in ipairs(flow) do
    if line.labels then
      y = y + (index > 1 and GROUP_GAP or 0)
      for _, entry in ipairs(line.labels) do
        labelIndex = labelIndex + 1
        local label = labels[labelIndex]
        if label then
          label:SetText(entry.text)
          label:SetWidth(math.max(10, entry.width * pitch - 2))
          label:ClearAllPoints()
          label:SetPoint("BOTTOMLEFT", bags, "TOPLEFT", LEFT + entry.column * pitch + 1, -(y + LABEL - 4))
          label:Show()
        end
      end
      y = y + LABEL
    end
    -- Every cell gets a button, a filler where the row has none, so every
    -- column has as many buttons as the next.
    local row = { y = y, buttons = {}, real = {} }
    for column = 1, columns do
      local button = line.cells[column]
      row.real[column] = button ~= nil
      if not button then
        fillerIndex = fillerIndex + 1
        button = fillers[fillerIndex]
      end
      if button then
        Put(button, LEFT + (column - 1) * pitch, y, slotScale)
        row.buttons[#row.buttons + 1] = button
      end
    end
    rows[#rows + 1] = row
    y = y + pitch
  end
  for i = labelIndex + 1, LABELS do
    labels[i]:Hide()
  end
  for i = fillerIndex + 1, FILLERS do
    fillers[i]:ClearAllPoints()
  end
  for _, button in ipairs(spare) do
    button:ClearAllPoints() -- no place: not drawn, and the cursor skips it
  end
  for button, count in pairs(counts) do
    countIndex = countIndex + 1
    local text = countTexts[countIndex]
    if text then
      text:ClearAllPoints()
      text:SetPoint("CENTER", button, "CENTER")
      text:SetText(count)
      text:Show()
    end
  end
  for i = countIndex + 1, COUNTS do
    countTexts[i]:Hide()
  end

  Layout.rows, Layout.columns = rows, columns
  local sections, sectionOf = {}, {}
  for _, group in ipairs(groups) do
    if #group.list > 0 then
      sections[#sections + 1] = group.list[1]
      for _, button in ipairs(group.list) do
        sectionOf[button] = #sections
      end
    end
  end
  Layout.sections, Layout.sectionOf = sections, sectionOf

  wipe(filled)
  for _, row in ipairs(rows) do
    for column, button in ipairs(row.buttons) do
      if row.real[column] and not IsEmpty(button) then
        filled[button] = true
      end
    end
  end
  if cursorRow and not filled[cursorButton] then
    KeepCursorPlace(cursorButton, cursorRow, cursorColumn)
  end
  Layout.cell, Layout.pitch, Layout.slotScale, Layout.bottom = cell, pitch, slotScale, bottom

  lastWidth = LEFT + columns * pitch - spacing + RIGHT
  lastHeight = height
  Resize()
  -- Blizzard scales the bags only when it anchors them (on opening); more
  -- rows from loot meanwhile are fitted here.
  wantedScale = scale
  Rescale()

  LinkPastFillers()
  if ns.UpdateBagColumn then
    ns.UpdateBagColumn()
  end
  if ns.UpdateBagMarks then
    ns.UpdateBagMarks() -- BagsLook.lua
  end
  if ns.UpdateBagLayoutButton then
    ns.UpdateBagLayoutButton() -- BagsTweak.lua: Down from it goes to an item
  end
  LinkAgainSoon()
end

local function Safe(reason)
  return function()
    local ok, err = pcall(Run)
    if not ok then
      ns.RecordError(("bags layout (%s): %s"):format(reason, tostring(err)))
    end
  end
end

-- Gives the buttons back: on the next of Blizzard's own passes they are
-- placed its way again.
local restored = true

local function Restore()
  if restored then
    return
  end
  restored = true
  for i = 1, LABELS do
    labels[i]:Hide()
  end
  for i = 1, FILLERS do
    fillers[i]:ClearAllPoints()
  end
  for i = 1, COUNTS do
    countTexts[i]:Hide()
  end
  for _, item in bags:EnumerateValidItems() do
    if math.abs(item:GetScale() - 1) > 0.0005 then
      item:SetScale(1)
    end
  end
  Layout.rows = {}
  Layout.sections, Layout.sectionOf = {}, {}
  Unjump()
  if ns.UpdateBagMarks then
    ns.UpdateBagMarks()
  end
  lastWidth, lastHeight, wantedScale = nil, nil, nil
  if ns.UpdateBagColumn then
    ns.UpdateBagColumn()
  end
end

local function OnPass(reason)
  local run = Safe(reason)
  return function()
    if Active() then
      restored = false
      run()
    else
      Restore()
      if ns.UpdateBagMarks then
        ns.UpdateBagMarks() -- the game's own layout: the marks follow it
      end
    end
  end
end

hooksecurefunc(bags, "UpdateFrameSize", function()
  if Active() then
    MeasureBottom()
    Resize()
  end
end)
hooksecurefunc(bags, "UpdateItemLayout", OnPass("items"))
-- Blizzard rebuilds its cursor's grid from the buttons' places right after
-- this, in Update: placing them here first makes the grid ours. It also
-- runs on every bag update, when an item may have changed its section.
if bags.UpdateFilterIcon then
  hooksecurefunc(bags, "UpdateFilterIcon", OnPass("update"))
end
-- Blizzard scales and anchors the bags here, after sizing and placing.
if UpdateContainerFrameAnchors then
  hooksecurefunc("UpdateContainerFrameAnchors", function()
    if Active() and bags:IsShown() then
      Rescale()
      if ns.UpdateBagColumn then
        ns.UpdateBagColumn()
      end
    end
  end)
end

---------------------------------------------------------------------------
-- Applying a changed setting
---------------------------------------------------------------------------

-- Lays the open bags out again now, the way Blizzard does when they open,
-- and lets the cursor pick up the new places. In a fight the next bag
-- update does it.
function Layout.Apply()
  if bags:IsShown() and not InCombatLockdown() then
    bags:UpdateFrameSize()
    bags:UpdateItemLayout()
    if UpdateContainerFrameAnchors then
      UpdateContainerFrameAnchors()
    end
    if GamepadUI() and ns.Nav() and SmartNavigation.RefreshButtonGroups then
      SmartNavigation:RefreshButtonGroups(bags)
    end
  elseif not Active() then
    Restore()
  end
  if ns.RefreshBagHeader then
    ns.RefreshBagHeader() -- the search box's width and the header buttons' links
  end
  if ns.BagsInputRefresh then
    ns.BagsInputRefresh() -- its catcher is up only with a layout of ours
  end
  if ns.BagsSearchRefresh then
    ns.BagsSearchRefresh()
  end
  if ns.UpdateBankLayout then
    ns.UpdateBankLayout() -- the open bank's slots follow the bags' sizes
  end
end

-- Sets one setting and shows it at once.
function Layout.Set(key, value)
  if not (ns.db and ns.db.bags) or DEFAULTS[key] == nil then
    return
  end
  if value == nil then
    value = DEFAULTS[key]
  end
  if ns.db.bags[key] ~= value then
    ns.db.bags[key] = value
    Layout.Apply()
  end
end

function Layout.Default(key)
  return DEFAULTS[key]
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

ns.RegisterSettingsSection(50, L["Bag layout"], function(api)
  for _, option in ipairs(Layout.OPTIONS) do
    if option.kind == "choice" then
      api.Choice(ns.db.bags, option.key, option.default, option.name, option.tooltip, option.choices, Layout.Apply)
    else
      api.Slider(ns.db.bags, option.key, option.default, option.name, option.tooltip, option.min, option.max,
        option.step, option.format, Layout.Apply)
    end
  end
  api.Button(L["Adjust on the open bags"], L["Adjust"], function()
    if ns.OpenBagsTweak then
      ns.OpenBagsTweak(true)
    end
  end, L["Opens a small panel next to your open bags: change the layout and the sizes there and see every change at once. Open your bags first."])
end, "bags")

if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The Sell tab of the auction house window (AuctionWindow.lua).
--
-- First the item: the right side lists what in the bags the auction house
-- takes (stacks of the same good as one line with their total). Cross
-- picks one. Then its listing on the left: Quantity, Duration, Price,
-- with Deposit and Total under them; the right side shows what the same
-- item is on sale for now, cheapest first.
--
-- Picking:
--   D-pad up / down     move the cursor        Right stick   scroll
--   Cross               pick the item          Circle        close
-- The listing:
--   D-pad up            from Quantity: onto the item on top, which shows
--                       its tooltip while the cursor is there
--   D-pad up / down     move between Quantity, Duration, Price and, for
--                       what isn't sold by the unit, Starting Bid (none
--                       unless set; with one, the price may stay at 0 for
--                       an auction without buyout)
--   D-pad left / right  on Quantity and Duration: change it; held, it
--                       keeps counting. Quantity by 1 (L1/R1 are the tabs,
--                       so no bigger step: hold it), Duration through the
--                       three
--   Cross               on Quantity: set to one. On a price: a popup with
--                       gold, silver and copper side by side, set like a
--                       clock: left / right picks the coin, up / down
--                       changes it, Cross takes the amount
--   D-pad right         on a price: into the list of what the item is on
--                       sale for now. There up / down moves, Cross takes
--                       the line's price, Triangle that less one copper,
--                       left or Circle goes back. Your own auctions are
--                       in the list too, marked, so the price of any of
--                       them can be taken the same way
--   Triangle            the lowest price now on sale, less one copper
--   Square, held        Post (half a second, with the hold ring on the
--                       button; a short press does nothing)
--   Circle              back to the bags' list
--
-- Posting is C_AuctionHouse.PostCommodity (goods sold by the unit) or
-- PostItem (everything else, by its buyout), inside the press. Where the
-- server wants the price confirmed (far under the market), our popup asks
-- and ConfirmPostCommodity / ConfirmPostItem follows.
--
-- From the Trader (TradeCat_Trader, ns.AuctionSellFromBags with
-- a plan): the quantity starts at what the Trader holds of it, the price
-- at the Trader's (plan.Price, from the lowest price on sale once that is
-- in: under it, never under what was paid plus the cut, else above it at
-- the Trader's target), the line under the button saying so. A posting is
-- told to the Trader (plan.onPosted).

local AH = C_AuctionHouse
local Data = ns.AuctionData
local Window = ns.AuctionWindow
local Popup = ns.AuctionPopup

local LEFT_WIDTH = 300
local GAP = 14
local PADDING = 10
local ROW, HEADER_HEIGHT = 24, 22
local LINE = 28
local SCROLL_PUSH, SCROLL_EVERY = 0.35, 0.05
local UNITS = { 10000, 100, 1 } -- gold, silver, copper
-- The game's coin icons, as its money strings draw them (GetMoneyString).
local UNIT_ICONS = {
  "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
  "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
  "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
local DURATIONS = { _G.AUCTION_DURATION_ONE or "12 Hours", _G.AUCTION_DURATION_TWO or "24 Hours", _G.AUCTION_DURATION_THREE or "48 Hours" }
-- The fields of a listing the cursor moves through. Everything that isn't
-- sold by the unit can also get a starting bid, as in Blizzard's window
-- with "Buyout" unticked: none (0) unless set.
local POST_TEXT = _G.AUCTION_HOUSE_POST_BUTTON or _G.CREATE_AUCTION or "Create Auction"
local POST_HOLD = 0.5 -- seconds Square is held to post
local FIELDS_GOODS = { "quantity", "duration", "price" }
local FIELDS_ITEM = { "quantity", "duration", "price", "bid" }
local LINES_TOP = -(PADDING + 4 + 40 + 18)
local LINE_ORDER = { "quantity", "duration", "price", "bid", "deposit", "total" }
local TIME_LEFT = {
  [0] = _G.TIME_LEFT_SHORT, [1] = _G.TIME_LEFT_MEDIUM, [2] = _G.TIME_LEFT_LONG, [3] = _G.TIME_LEFT_VERY_LONG,
}

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

local shown = false
local hasFocus = true
local dirty = true
local message

-- Picking: the bags' sellable items.
local bagItems = {} -- { location, itemID, link, icon, name, quality, count, commodity }
local bagIndex, bagOffset = 1, 0

-- The listing: nil while picking.
local listing -- { item = bag entry, key = itemKey, quantity, max, duration, price, unit, field, priced }
local listOffset = 0
local visible = 1

local leftPanel, rightPanel, icon, iconRow, nameText, lines, postButton, postHint, messageText
local headerLeft, headerRight, emptyText, scrollBar, cursor
local rows = {}

---------------------------------------------------------------------------
-- The bags
---------------------------------------------------------------------------

local function ScanBags()
  wipe(bagItems)
  local byItem = {}
  ns.EachBagItem(function(bag, slot, info)
    if info.isLocked then
      return
    end
    local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
    local ok, valid = pcall(AH.IsSellItemValid, location, false)
    if not (ok and valid) then
      return
    end
    local okStatus, status = pcall(AH.GetItemCommodityStatus, location)
    local commodity = okStatus and status == Enum.ItemCommodityStatus.Commodity
    -- Goods sold by the unit come as one line per item; so does what
    -- stacks without being sold by the unit (Green Power Crystals on
    -- Forever), one line per link, its stacks kept to post from in turn.
    local okStack, maxStack = pcall(C_Item.GetItemMaxStackCount, info.itemID)
    local stacks = not commodity and okStack and type(maxStack) == "number" and maxStack > 1
    local mergeKey = commodity and info.itemID or (stacks and info.hyperlink) or nil
    local count = info.stackCount or 1
    local entry = mergeKey and byItem[mergeKey]
    if entry then
      entry.count = entry.count + count
      if entry.stacks then
        table.insert(entry.stacks, { location = location, count = count })
      end
    else
      entry = {
        location = location, itemID = info.itemID, link = info.hyperlink, icon = info.iconFileID,
        name = info.itemName or (info.hyperlink and info.hyperlink:match("%[(.-)%]")) or "?",
        quality = info.quality, count = count, commodity = commodity,
        stacks = stacks and { { location = location, count = count } } or nil,
      }
      table.insert(bagItems, entry)
      if mergeKey then
        byItem[mergeKey] = entry
      end
    end
  end)
  -- The biggest stack first: the listing posts from it.
  for _, entry in ipairs(bagItems) do
    if entry.stacks and #entry.stacks > 1 then
      table.sort(entry.stacks, function(a, b)
        return a.count > b.count
      end)
      entry.location = entry.stacks[1].location
    end
  end
end

---------------------------------------------------------------------------
-- The listing
---------------------------------------------------------------------------

local function ExistingRows()
  if not listing then
    return {}
  end
  if listing.item.commodity then
    local prices = Data.prices
    return prices and prices.itemID == listing.item.itemID and prices.rows or {}
  end
  local auctions = Data.auctions
  return auctions and auctions.itemKey.itemID == listing.item.itemID and auctions.rows or {}
end

-- The list of what it is on sale for has come (also when empty).
local function ListLoaded()
  local data
  if listing.item.commodity then
    data = Data.prices
    data = data and data.itemID == listing.item.itemID and data or nil
  else
    data = Data.auctions
    data = data and data.itemKey.itemID == listing.item.itemID and data or nil
  end
  return data ~= nil and not data.loading
end

local function RowPrice(row)
  return row.unitPrice or row.buyoutAmount or 0
end

local function RowMine(row)
  return row.mine or row.containsOwnerItem or false
end

-- The lowest price the same item is on sale for now (not our own), or nil.
-- For gear, as Blizzard's window picks it (GetBestEntry): the cheapest
-- buyout among the auctions of the same item level, any level for green
-- items, whose versions differ only by their random stats.
local function LowestPrice()
  local lowest
  for _, row in ipairs(ExistingRows()) do
    local price = row.unitPrice or row.buyoutAmount
    local mine = row.mine or row.containsOwnerItem
    local comparable = not listing.itemLevel or not row.itemKey or row.itemKey.itemLevel == listing.itemLevel
    if price and price > 0 and not mine and comparable and (not lowest or price < lowest) then
      lowest = price
    end
  end
  return lowest
end

-- quantity: by default the whole listing.
local function Deposit(quantity)
  local item = listing.item
  quantity = quantity or listing.quantity
  local ok, deposit
  if item.commodity then
    ok, deposit = pcall(AH.CalculateCommodityDeposit, item.itemID, listing.duration, quantity)
  elseif item.stacks and #item.stacks > 1 then
    -- (from the one stack: the same for each auction)
    ok, deposit = pcall(AH.CalculateItemDeposit, item.location, listing.duration, 1)
    deposit = ok and deposit and deposit * quantity
  else
    ok, deposit = pcall(AH.CalculateItemDeposit, item.location, listing.duration, quantity)
  end
  return ok and deposit or 0
end

-- How many one press of Post puts up. Several stacks of the same item:
-- what the game lets go from the biggest stack, which may be only that
-- stack; the rest stays in the listing for the next press (posting needs
-- a press each, so it can't go on by itself).
local function PostQuantity()
  return math.min(listing.quantity, listing.perPost or listing.quantity)
end

-- The game's count for a stack of several: at most that stack, unless it
-- counts all of them (then all of them).
local function StackPostCount(item)
  local okMax, max = pcall(AH.GetAvailablePostCount, item.location)
  local first = item.stacks[1].count
  ns.RecordNote(("ahsell: %d stacks of %d, %d in all, game allows %s"):format(#item.stacks, item.itemID, item.count,
    tostring(okMax and max)))
  if okMax and type(max) == "number" and max >= item.count then
    return item.count
  end
  return math.max(1, okMax and type(max) == "number" and max > 0 and math.min(max, first) or first)
end

local function StartListing(item, plan)
  local okKey, key = pcall(AH.GetItemKeyFromItem, item.location)
  if not okKey or not key then
    message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
    return
  end
  local okMax, max = pcall(AH.GetAvailablePostCount, item.location)
  local info = Data.Info(key)
  local equipment = info and info.isEquipment or false
  -- The item level to compare prices at: gear that isn't green.
  local itemLevel
  if equipment and item.quality ~= Enum.ItemQuality.Uncommon then
    local okLevel, level = pcall(C_Item.GetCurrentItemLevel, item.location)
    itemLevel = okLevel and level or nil
  end
  local perPost
  if item.stacks and #item.stacks > 1 then
    max, perPost = item.count, StackPostCount(item)
  end
  -- Aggregate saleable stacks, capped by the server. perPost still limits a single press.
  local limit = okMax and type(max) == "number" and max > 0 and math.min(max, item.count) or item.count
  listing = {
    item = item, key = key, itemLevel = itemLevel, quantity = limit, max = limit,
    perPost = perPost,
    duration = 2, price = 0, bid = 0, field = 1, priced = false, inList = false, listIndex = 1,
    fields = item.commodity and FIELDS_GOODS or FIELDS_ITEM, plan = plan,
  }
  if plan and plan.quantity then
    listing.quantity = math.max(1, math.min(listing.max, plan.quantity))
  end
  listOffset, message = 0, nil
  -- What it sells for now: the price to start from comes with it.
  if item.commodity then
    Data.Prices(key)
  else
    Data.Auctions(key, equipment)
  end
end

local function StopListing()
  Popup.Hide()
  listing = nil
  Data.ClearPrices()
  Data.ClearAuctions()
  ScanBags()
end

local function Change(delta)
  local field = listing.fields[listing.field]
  if field == "quantity" then
    local to = math.max(1, math.min(listing.max, listing.quantity + delta))
    if to == listing.quantity then
      return false
    end
    listing.quantity = to
  elseif field == "duration" then
    local to = math.max(1, math.min(#DURATIONS, listing.duration + delta))
    if to == listing.duration then
      return false
    end
    listing.duration = to
  else
    return false -- a price: set in its popup or taken from the list
  end
  message = nil
  return true
end

---------------------------------------------------------------------------
-- Posting
---------------------------------------------------------------------------

local pendingPost -- { commodity, args = { ... }, deposit }: waiting for the server or the confirm popup
local Restack -- (below)

local function PostArgs()
  local item = listing.item
  if item.commodity then
    return { item.location, listing.duration, listing.quantity, listing.price }
  end
  -- A starting bid and a buyout, either or both: nil where there is none.
  return { item.location, listing.duration, PostQuantity(), listing.bid > 0 and listing.bid or nil,
    listing.price > 0 and listing.price or nil }
end

local function AskConfirm()
  if not pendingPost then
    return
  end
  local post = pendingPost
  Popup.Show({
    over = leftPanel:GetParent():GetParent(),
    title = listing and listing.item.link or "",
    text = _G.CONFIRM_AUCTION_POSTING_TEXT or L["This price is far below the market. Post it anyway?"],
    accept = _G.ACCEPT or "Accept",
    onAccept = function()
      Popup.Hide()
      ns.RecordNote("ahsell: confirm post")
      if post.commodity then
        pcall(AH.ConfirmPostCommodity, unpack(post.args, 1, 4))
      else
        pcall(AH.ConfirmPostItem, unpack(post.args, 1, 5))
      end
    end,
    onCancel = function()
      Popup.Hide()
      pendingPost = nil
      dirty = true
    end,
  })
end

-- What a vendor pays for one of the item, or nil where the game doesn't
-- say (yet).
local function VendorPrice(item)
  local ok, _, _, _, _, _, _, _, _, _, _, price = pcall(C_Item.GetItemInfo, item.link or item.itemID)
  return ok and type(price) == "number" and price > 0 and price or nil
end

-- What one of them brings when it sells: the price less the auction
-- house's cut (the deposit comes back with a sale).
local AUCTION_CUT = 0.05

local function Proceeds(price)
  return math.floor(price * (1 - AUCTION_CUT))
end

local Post

-- A vendor pays as much or more: a popup says so before the auction goes
-- up. Accept posts it anyway, inside that press.
local function WarnVendor(vendor, price)
  Popup.Show({
    over = leftPanel:GetParent():GetParent(),
    title = listing.item.link or listing.item.name,
    text = L["A vendor pays more for this."],
    note = (L["Vendor: %s each. This auction, after the auction house's cut: %s each."]):format(
      GetMoneyString(vendor), GetMoneyString(Proceeds(price))),
    accept = L["Post anyway"],
    onAccept = function()
      Popup.Hide()
      if listing then
        listing.vendorOk = price
        Post()
      end
    end,
    onCancel = function()
      Popup.Hide()
      dirty = true
    end,
  })
end

function Post()
  if not listing or pendingPost then
    return
  end
  if listing.restack then
    -- (the bags haven't caught up with the last press yet)
    message = L["The auction house is busy. Try again in a moment."]
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  if listing.price <= 0 and listing.bid <= 0 then
    message = _G.AUCTION_HOUSE_SELL_FRAME_ERROR_PRICE or L["Set a price first."]
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  if listing.bid > 0 and listing.price > 0 and listing.price <= listing.bid then
    message = _G.AUCTION_HOUSE_SELL_FRAME_ERROR_BUYOUT or L["The buyout must be higher than the starting bid."]
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  if Deposit() > (GetMoney() or 0) then
    message = _G.AUCTION_HOUSE_SELL_FRAME_ERROR_DEPOSIT or _G.ERR_NOT_ENOUGH_MONEY or "Not enough money"
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  if not Data.Ready() then
    message = L["The auction house is busy. Try again in a moment."]
    return
  end
  -- The price a buyer pays for one: the buyout, or the starting bid of an
  -- auction without one. (Gear is posted one to an auction, at its price.)
  local price = listing.price > 0 and listing.price or listing.bid
  local vendor = VendorPrice(listing.item)
  if vendor and Proceeds(price) <= vendor and listing.vendorOk ~= price then
    ns.RecordNote(("ahsell: vendor pays %d, price %d"):format(vendor, price))
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    WarnVendor(vendor, price)
    return
  end
  local commodity = listing.item.commodity
  local args = PostArgs()
  local quantity = commodity and listing.quantity or PostQuantity()
  pendingPost = { commodity = commodity, args = args, deposit = Deposit(quantity), quantity = quantity, created = 0 }
  ns.RecordNote(("ahsell: post %d x item %d at %d, bid %d"):format(quantity, listing.item.itemID, listing.price,
    listing.bid))
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  local ok, needsConfirm
  if commodity then
    ok, needsConfirm = pcall(AH.PostCommodity, unpack(args, 1, 4))
  else
    ok, needsConfirm = pcall(AH.PostItem, unpack(args, 1, 5))
  end
  if not ok then
    ns.RecordNote("ahsell: " .. tostring(needsConfirm))
    pendingPost = nil
    message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
  elseif needsConfirm then
    AskConfirm()
  end
end

ns.On("AUCTION_HOUSE_POST_WARNING", function()
  if pendingPost and not Popup.IsShown() then
    AskConfirm()
  end
end)

-- After a press that left stacks to go: the stacks as they are now.
function Restack()
  if not listing or not listing.restack or pendingPost then
    return
  end
  ScanBags()
  local link = listing.item.link
  for _, item in ipairs(bagItems) do
    if item.link == link and not item.commodity then
      listing.item, listing.restack = item, nil
      listing.max = item.count
      listing.quantity = math.max(1, math.min(listing.quantity, item.count))
      listing.perPost = item.stacks and #item.stacks > 1 and StackPostCount(item) or nil
      dirty = true
      Window.Render()
      return
    end
  end
  StopListing()
  dirty = true
  Window.Render()
end

-- A press that left stacks to go is done once all its auctions are up:
-- the listing waits for the bags, then takes the next press.
local function StackDone(created)
  local post = pendingPost
  if post and post.rest and created >= post.quantity then
    pendingPost = nil
    if listing then
      listing.restack = true
      -- (the bags may have settled before the last auction said so)
      C_Timer.After(0.5, Restack)
    end
    dirty = true
  end
end

ns.On("AUCTION_HOUSE_AUCTION_CREATED", function()
  local post = pendingPost
  if not post then
    return
  end
  ns.RecordNote("ahsell: posted")
  post.created = (post.created or 0) + 1
  if not post.noted then
    PlaySound(SOUNDKIT.LOOT_WINDOW_COIN_SOUND)
  end
  if listing and not post.noted then
    -- (once for several stacks of gear, which come one event each)
    post.noted = true
    local quantity = post.quantity or listing.quantity
    local each = listing.price > 0 and listing.price or listing.bid
    ns.AuctionHistory.Add("posted", { name = listing.item.name, link = listing.item.link, itemID = listing.item.itemID,
      count = quantity, total = each * quantity })
    local plan = listing.plan
    if plan and plan.onPosted then
      local ok, err = pcall(plan.onPosted, quantity, each, post.deposit)
      if not ok then
        ns.RecordNote("ahsell: trader " .. tostring(err))
      end
    end
    -- Stacks to go: the listing stays with the rest, the price kept.
    local rest = not post.commodity and listing.quantity - quantity or 0
    if rest > 0 then
      post.rest, listing.quantity = rest, rest
      message = (L["Posted %d. %d to go: Post again."]):format(quantity, rest)
    end
  end
  if post.rest then
    StackDone(post.created)
    Window.Render()
    return
  end
  pendingPost = nil
  local name = listing and listing.item.link or ""
  -- Back to the bags, which have changed.
  if listing then
    StopListing()
  end
  message = (L["Posted %s."]):format(name)
  dirty = true
  Window.Render()
end)

local function PostFailed(text)
  if pendingPost then
    ns.RecordNote("ahsell: failed")
    if pendingPost.rest and listing then
      -- (part of a press with stacks to go: what is left, from the bags)
      listing.restack = true
      C_Timer.After(0.5, Restack)
    end
    pendingPost = nil
    Popup.Hide()
    message = text or _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
    dirty = true
  end
end
ns.On("AUCTION_HOUSE_POST_ERROR", function()
  PostFailed(_G.AUCTION_POSTING_ERROR_TEXT)
end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function()
  PostFailed()
end)
ns.On("AUCTION_MULTISELL_UPDATE", function(_, created, total)
  if pendingPost then
    if pendingPost.rest then
      StackDone(created or 0)
    else
      message = ("%d / %d"):format(created or 0, total or 0)
    end
    dirty = true
  end
end)
ns.On("AUCTION_MULTISELL_FAILURE", function()
  PostFailed()
end)

---------------------------------------------------------------------------
-- Setting a price
---------------------------------------------------------------------------

local PriceText -- (below, with the drawing)

local function SetPrice(field, amount)
  if field == "bid" then
    listing.bid = amount
  else
    listing.price, listing.priced = amount, true
  end
  message = nil
end

-- The popup for the price under the cursor (field: "price" or "bid"):
-- gold, silver and copper side by side, set like a clock. Left / right
-- picks the coin, up / down changes it (silver and copper turn over at 99
-- without touching the next coin; gold counts in tens once held a while),
-- Cross takes the amount, Circle leaves the price as it was.
local function AskPrice(field)
  local amount = field == "bid" and listing.bid or listing.price
  local unit = amount >= UNITS[1] and 1 or 2 -- gold where there is some, else silver
  local repeats = 0
  local function Fields()
    return {
      text = PriceText(amount, unit),
      note = ("%s %s   %s %s"):format(ns.KeyGlyph("DPAD_LEFTRIGHT", 22), L["Coin"],
        ns.KeyGlyph("DPAD_UPDOWN", 22), L["Change"]),
    }
  end
  local fields = Fields()
  fields.over = leftPanel:GetParent():GetParent()
  fields.title = lines[field].label:GetText()
  fields.accept = _G.OKAY or "Okay"
  fields.onAccept = function()
    SetPrice(field, amount)
    Popup.Hide()
    dirty = true
  end
  fields.onCancel = function()
    Popup.Hide()
    dirty = true
  end
  fields.onAdjust = function(button, held)
    repeats = held and repeats + 1 or 0
    if button == "PADDLEFT" or button == "PADDRIGHT" then
      if held then
        return
      end
      local to = math.max(1, math.min(#UNITS, unit + (button == "PADDLEFT" and -1 or 1)))
      if to == unit then
        return
      end
      unit = to
    else
      local direction = button == "PADDUP" and 1 or -1
      local size = UNITS[unit]
      local coins = math.floor(amount / size)
      if unit > 1 then
        coins = coins % 100
      end
      local to
      if unit == 1 then
        to = math.max(0, coins + direction * (repeats > 10 and 10 or 1))
      else
        to = (coins + direction) % 100
      end
      if to == coins then
        return
      end
      amount = amount + (to - coins) * size
    end
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    Popup.Update(Fields())
  end
  Popup.Show(fields)
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function Line(parent, label, y)
  local line = CreateFrame("Frame", nil, parent)
  line:SetHeight(LINE - 4)
  line:SetPoint("TOPLEFT", PADDING, y)
  line:SetPoint("TOPRIGHT", -PADDING, y)
  line.selection = line:CreateTexture(nil, "BACKGROUND")
  line.selection:SetAllPoints()
  ns.SkinHighlight(line.selection)
  line.selection:Hide()
  line.label = line:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  line.label:SetPoint("LEFT", 4, 0)
  line.label:SetText(label)
  line.value = line:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  line.value:SetPoint("RIGHT", -4, 0)
  return line
end

local function Build(parent)
  leftPanel = ns.CreateQuestPanel(parent)
  leftPanel:SetPoint("TOPLEFT")
  leftPanel:SetPoint("BOTTOMLEFT")
  leftPanel:SetWidth(LEFT_WIDTH)

  icon = leftPanel:CreateTexture(nil, "ARTWORK")
  icon:SetSize(40, 40)
  icon:SetPoint("TOPLEFT", PADDING + 4, -(PADDING + 4))
  nameText = leftPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  nameText:SetPoint("LEFT", icon, "RIGHT", 10, 0)
  nameText:SetPoint("RIGHT", leftPanel, "RIGHT", -PADDING, 0)
  nameText:SetJustifyH("LEFT")
  nameText:SetMaxLines(2)
  -- The item on top as a place for the cursor (field 0, up from the first
  -- line): there its tooltip shows.
  iconRow = CreateFrame("Frame", nil, leftPanel)
  iconRow:SetPoint("TOPLEFT", icon, "TOPLEFT", -4, 4)
  iconRow:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", -4, -4)
  iconRow:SetPoint("RIGHT", leftPanel, "RIGHT", -PADDING, 0)
  iconRow:SetFrameLevel(leftPanel:GetFrameLevel())
  iconRow.selection = iconRow:CreateTexture(nil, "BACKGROUND")
  iconRow.selection:SetAllPoints()
  ns.SkinHighlight(iconRow.selection)
  iconRow.selection:Hide()

  local top = LINES_TOP -- (placed again as a listing is drawn: PlaceLines)
  lines = {
    quantity = Line(leftPanel, _G.AUCTION_HOUSE_QUANTITY_LABEL or _G.QUANTITY or "Quantity", top),
    duration = Line(leftPanel, _G.AUCTION_HOUSE_DURATION_LABEL or _G.AUCTION_DURATION or "Duration", top - LINE),
    price = Line(leftPanel, _G.AUCTION_HOUSE_UNIT_PRICE_LABEL or "Unit Price", top - 2 * LINE),
    bid = Line(leftPanel, _G.AUCTION_HOUSE_BID_LABEL or _G.STARTING_PRICE or "Starting Bid", top - 3 * LINE),
    deposit = Line(leftPanel, _G.AUCTION_HOUSE_DEPOSIT_LABEL or _G.DEPOSIT or "Deposit", top - 3 * LINE - 8),
    total = Line(leftPanel, _G.AUCTION_HOUSE_TOTAL_PRICE_LABEL or "Total Price", top - 4 * LINE - 8),
  }

  postButton = CreateFrame("Button", nil, leftPanel, "UIPanelButtonTemplate")
  postButton:SetSize(160, 24)
  postButton:SetPoint("TOP", leftPanel, "TOP", 0, top - 6 * LINE - 22)
  postButton:SetText(POST_TEXT)
  -- Square is held to post (POST_HOLD): on the button, the glyph with
  -- Blizzard's hold ring before the text, in place of the button's own.
  postHint = Window.CreateHoldHint(postButton, "GameFontNormal")
  postHint:SetPoint("CENTER")
  postHint:Hide()

  messageText = leftPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  messageText:SetPoint("TOP", postButton, "BOTTOM", 0, -12)
  messageText:SetWidth(LEFT_WIDTH - 2 * PADDING - 8)

  rightPanel = ns.CreateQuestPanel(parent)
  rightPanel:SetPoint("TOPLEFT", leftPanel, "TOPRIGHT", GAP, 0)
  rightPanel:SetPoint("BOTTOMRIGHT", -22, 0)

  headerLeft = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  headerLeft:SetPoint("TOPLEFT", PADDING + 4, -(PADDING + 4))
  headerRight = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  headerRight:SetPoint("TOPRIGHT", -(PADDING + 4), -(PADDING + 4))

  emptyText = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  emptyText:SetPoint("TOP", 0, -80)
  emptyText:SetWidth(300)

  scrollBar = ns.CreateScrollIndicator(parent)
  scrollBar:SetPoint("TOPLEFT", rightPanel, "TOPRIGHT", 8, 2)
  scrollBar:SetPoint("BOTTOMLEFT", rightPanel, "BOTTOMRIGHT", 8, -4)

  cursor = ns.CreateListCursor(parent)
end

local function EnsureRows()
  local top = PADDING + HEADER_HEIGHT
  visible = math.max(1, math.floor((rightPanel:GetHeight() - top - PADDING) / ROW))
  for i = #rows + 1, visible do
    local row = CreateFrame("Frame", nil, rightPanel)
    row:SetHeight(ROW)
    row:SetPoint("TOPLEFT", PADDING, -(top + (i - 1) * ROW))
    row:SetPoint("TOPRIGHT", -PADDING, -(top + (i - 1) * ROW))
    row.selection = row:CreateTexture(nil, "BACKGROUND")
    row.selection:SetAllPoints()
    ns.SkinHighlight(row.selection)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW - 4, ROW - 4)
    row.icon:SetPoint("LEFT", 2, 0)
    row.right = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.right:SetPoint("RIGHT", -4, 0)
    row.left = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.left:SetPoint("RIGHT", row.right, "LEFT", -8, 0)
    row.left:SetJustifyH("LEFT")
    row.left:SetWordWrap(false)
    rows[i] = row
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- The price coin by coin, with the game's coin icons. unit: the coin in
-- hand in the price popup, set off with brackets.
function PriceText(price, unit)
  local parts = {}
  local rest = price
  for index, size in ipairs(UNITS) do
    local amount = math.floor(rest / size)
    rest = rest - amount * size
    -- The part in hand in gold with brackets, the icon inside them.
    local text
    if index == unit then
      text = ("|cffffd100[%d|r%s|cffffd100]|r"):format(amount, UNIT_ICONS[index])
    else
      text = ("%d%s"):format(amount, UNIT_ICONS[index])
    end
    table.insert(parts, text)
  end
  return table.concat(parts, " ")
end

-- The listing's lines under each other, without the starting bid for goods
-- sold by the unit; Deposit and Total set off a little.
local function PlaceLines()
  local y = LINES_TOP
  for _, key in ipairs(LINE_ORDER) do
    local line = lines[key]
    local used = key ~= "bid" or not listing.item.commodity
    line:SetShown(used)
    if used then
      if key == "deposit" then
        y = y - 8
      end
      line:ClearAllPoints()
      line:SetPoint("TOPLEFT", PADDING, y)
      line:SetPoint("TOPRIGHT", -PADDING, y)
      y = y - LINE
    end
  end
end

local function Draw()
  dirty = false
  if not shown or not leftPanel:IsVisible() then
    return
  end
  EnsureRows()
  local cursorRow
  local showCursor = hasFocus and not Popup.IsShown()

  if listing then
    local item = listing.item
    -- The price to start from, once: the lowest it is on sale for now;
    -- the Trader's, from that, once the list is in.
    if not listing.priced and listing.price == 0 then
      local lowest = LowestPrice()
      local plan = listing.plan
      if plan and plan.Price then
        if lowest or ListLoaded() then
          local price, why = plan.Price(lowest)
          listing.priced = true
          if price and price > 0 then
            listing.price = price
            message = message or why or (L["Trader's price: %s"]):format(GetMoneyString(price))
          else
            message = message or why
          end
        end
      elseif lowest then
        listing.price = lowest
      end
    end

    icon:SetTexture(item.icon or ns.FALLBACK_ICON)
    icon:Show()
    nameText:SetText(item.name)
    local color = ITEM_QUALITY_COLORS[item.quality]
    nameText:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)

    -- What isn't sold by the unit goes up one item to an auction, also
    -- what stacks in the bags (Blizzard's window posts the quantity as
    -- that many auctions): the lines say so (2026-12-04, the user couldn't
    -- tell whether 47 Green Power Crystals meant 47 auctions or stacks).
    lines.price.label:SetText(item.commodity and (_G.AUCTION_HOUSE_UNIT_PRICE_LABEL or "Unit Price")
      or (listing.max > 1 and L["Buyout, each auction"]) or (_G.AUCTION_HOUSE_BUYOUT_LABEL or _G.BUYOUT or "Buyout"))
    lines.quantity.label:SetText((not item.commodity and listing.max > 1) and L["Auctions, 1 item each"]
      or (_G.AUCTION_HOUSE_QUANTITY_LABEL or _G.QUANTITY or "Quantity"))
    lines.quantity.value:SetText(("%s / %s"):format(BreakUpLargeNumbers(listing.quantity), BreakUpLargeNumbers(listing.max)))
    lines.duration.value:SetText(DURATIONS[listing.duration])
    lines.price.value:SetText(PriceText(listing.price))
    lines.bid.value:SetText(listing.bid > 0 and PriceText(listing.bid) or ("|cff808080%s|r"):format(_G.NONE or "None"))
    lines.deposit.value:SetText(GetMoneyString(Deposit()))
    lines.total.value:SetText(GetMoneyString((listing.price > 0 and listing.price or listing.bid) * listing.quantity))
    lines.bid.selection:Hide()
    local onItem = listing.field == 0
    iconRow.selection:SetShown(onItem)
    if onItem then
      cursorRow = iconRow
    end
    for index, field in ipairs(listing.fields) do
      local here = index == listing.field
      lines[field].selection:SetShown(here)
      if here and not listing.inList then
        cursorRow = lines[field]
      end
    end
    PlaceLines()
    postButton:Show()
    postButton:SetEnabled((listing.price > 0 or listing.bid > 0) and not pendingPost)
    local holdable = hasFocus and postButton:IsEnabled()
    if holdable then
      postHint:SetHint(POST_TEXT, "PAD3")
    end
    postHint:SetShown(holdable)
    postButton:SetText(holdable and "" or POST_TEXT)

    -- What it is on sale for now.
    local list = ExistingRows()
    headerLeft:SetText(lines.price.label:GetText())
    headerRight:SetText(item.commodity and (_G.AUCTION_HOUSE_BROWSE_HEADER_AVAILABLE or "Available")
      or (_G.AUCTION_HOUSE_HEADER_TIME_LEFT or "Time Left"))
    if listing.inList and #list == 0 then
      listing.inList = false -- the list emptied under the cursor
    end
    if listing.inList then
      -- The cursor in the list: kept in view.
      listing.listIndex = math.max(1, math.min(listing.listIndex, #list))
      if listing.listIndex <= listOffset then
        listOffset = listing.listIndex - 1
      elseif listing.listIndex > listOffset + visible then
        listOffset = listing.listIndex - visible
      end
    end
    listOffset = math.max(0, math.min(listOffset, #list - visible))
    for i, row in ipairs(rows) do
      local at = listOffset + i
      local entry = i <= visible and list[at]
      row:SetShown(entry and true or false)
      if entry then
        row.icon:Hide()
        local here = listing.inList and at == listing.listIndex
        row.selection:SetShown(here)
        if here then
          cursorRow = row
        end
        row.left:ClearAllPoints()
        row.left:SetPoint("LEFT", 4, 0)
        local price = RowPrice(entry)
        local text = price > 0 and GetMoneyString(price) or "-"
        -- Your own auctions, marked: their price can be taken like any other.
        if RowMine(entry) then
          text = ("%s  |cffffd100%s|r"):format(text, L["Yours"])
        end
        row.left:SetText(text)
        row.left:SetTextColor(1, 1, 1)
        if entry.unitPrice then
          row.right:SetText(BreakUpLargeNumbers(entry.quantity or 0))
        else
          row.right:SetText(TIME_LEFT[entry.timeLeft] or "")
        end
        row.left:SetAlpha(1)
        row.right:SetAlpha(1)
      end
    end
    scrollBar:Update(listOffset, visible, #list)
    scrollBar:SetStickHint(hasFocus and #list > visible)
    emptyText:SetText(_G.AUCTION_HOUSE_TOOLTIP_TITLE_NONE_AVAILABLE or "None available")
    emptyText:SetShown(#list == 0)
    -- On the item: its tooltip, whatever R3 says on the bag list.
    if onItem and showCursor and item.link then
      Window.ShowTooltip(nil, item.link)
    else
      Window.HideTooltip()
    end
  else
    icon:Hide()
    iconRow.selection:Hide()
    nameText:SetText(_G.AUCTION_HOUSE_SELL_FRAME_ERROR_ITEM or L["Pick an item to sell."])
    nameText:SetTextColor(0.5, 0.5, 0.5)
    for _, line in pairs(lines) do
      line:Hide()
    end
    postButton:Hide()
    postHint:Hide()

    headerLeft:SetText(_G.NAME or "Name")
    headerRight:SetText(_G.AUCTION_HOUSE_QUANTITY_LABEL or _G.QUANTITY or "Quantity")
    bagIndex = math.max(1, math.min(bagIndex, math.max(1, #bagItems)))
    if bagIndex <= bagOffset then
      bagOffset = bagIndex - 1
    elseif bagIndex > bagOffset + visible then
      bagOffset = bagIndex - visible
    end
    bagOffset = math.max(0, math.min(bagOffset, #bagItems - visible))
    for i, row in ipairs(rows) do
      local at = bagOffset + i
      local entry = i <= visible and bagItems[at]
      row:SetShown(entry and true or false)
      if entry then
        row.icon:SetTexture(entry.icon or ns.FALLBACK_ICON)
        row.icon:Show()
        row.left:ClearAllPoints()
        row.left:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.left:SetPoint("RIGHT", row.right, "LEFT", -8, 0)
        row.left:SetText(entry.name)
        local color = ITEM_QUALITY_COLORS[entry.quality]
        row.left:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
        row.left:SetAlpha(1)
        row.right:SetAlpha(1)
        row.right:SetText(entry.count > 1 and BreakUpLargeNumbers(entry.count) or "")
        local here = at == bagIndex
        row.selection:SetShown(here)
        if here then
          cursorRow = row
        end
      end
    end
    scrollBar:Update(bagOffset, visible, #bagItems)
    scrollBar:SetStickHint(hasFocus and #bagItems > visible)
    emptyText:SetText(L["Nothing in your bags the auction house takes."])
    emptyText:SetShown(#bagItems == 0)
    local under = bagItems[bagIndex]
    if under and hasFocus and Window.TooltipOn() and under.link then
      Window.ShowTooltip(nil, under.link)
    else
      Window.HideTooltip()
    end
  end

  messageText:SetText(message or "")
  if cursorRow and showCursor then
    cursor:ClearAllPoints()
    cursor:SetPoint("RIGHT", cursorRow, "LEFT", ns.LIST_CURSOR_GAP, 0)
    cursor:Show()
  else
    cursor:Hide()
  end
  Window.SetStatus("")
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

local function Press(button, held)
  if Popup.Press(button, held) then
    dirty = true
    return true
  end
  if listing and listing.inList then
    -- In the list of what the item is on sale for now.
    local list = ExistingRows()
    local entry = list[listing.listIndex]
    if button == "PADDUP" or button == "PADDDOWN" then
      local to = math.max(1, math.min(#list, listing.listIndex + (button == "PADDUP" and -1 or 1)))
      if to ~= listing.listIndex then
        listing.listIndex = to
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        dirty = true
      end
      return true
    elseif button == "PADDRIGHT" or held then
      return true
    elseif button == "PADDLEFT" or button == "PAD2" then
      listing.inList = false
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    elseif button == "PAD1" or button == "PAD4" then
      -- The line's price as it is, or (Triangle) less one copper.
      local price = entry and RowPrice(entry) or 0
      if price <= 0 then
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
        return true
      end
      SetPrice(listing.fields[listing.field], button == "PAD4" and math.max(1, price - 1) or price)
      listing.inList = false
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    end
    dirty = true
    return true
  end
  if listing then
    local field = listing.fields[listing.field]
    local priced = field == "price" or field == "bid"
    if priced and (button == "PADDLEFT" or button == "PADDRIGHT") then
      -- Right: into the list, to take a price from it.
      if button == "PADDRIGHT" and not held then
        if #ExistingRows() > 0 then
          listing.inList = true
          listing.listIndex = math.max(1, math.min(listOffset + 1, #ExistingRows()))
          PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
          dirty = true
        else
          PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
        end
      end
      return true
    end
    if button == "PADDUP" or button == "PADDDOWN" then
      -- (0: the item on top, for its tooltip)
      local to = math.max(0, math.min(#listing.fields, listing.field + (button == "PADDUP" and -1 or 1)))
      if to ~= listing.field then
        listing.field = to
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        dirty = true
      end
      return true
    elseif button == "PADDLEFT" or button == "PADDRIGHT" then
      if field and Change(button == "PADDLEFT" and -1 or 1) then
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        dirty = true
      end
      return true
    elseif held then
      return false
    elseif button == "PAD1" then
      if not field then
        return true -- on the item: nothing to press
      elseif priced then
        AskPrice(field)
      elseif field == "quantity" then
        listing.quantity = 1 -- idempotent, even after manual adjustment
      end
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    elseif button == "PAD4" then
      local lowest = LowestPrice()
      if lowest then
        listing.price, listing.priced = math.max(1, lowest - 1), true
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      else
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
      end
    elseif button == "PAD3" then
      return true -- held, not pressed: Hold and Held below
    elseif button == "PAD2" then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
      pendingPost = nil
      StopListing()
    else
      return false
    end
    dirty = true
    return true
  end

  if button == "PADDUP" or button == "PADDDOWN" then
    local to = math.max(1, math.min(math.max(1, #bagItems), bagIndex + (button == "PADDUP" and -1 or 1)))
    if to ~= bagIndex then
      bagIndex = to
      message = nil
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      dirty = true
    end
    return true
  elseif button == "PADDLEFT" or button == "PADDRIGHT" then
    return true
  elseif held then
    return false
  elseif button == "PAD1" then
    local item = bagItems[bagIndex]
    if item then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      StartListing(item)
    end
  elseif button == "PADRSTICK" then
    Window.ToggleTooltip()
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  else
    return false -- Circle: the window closes the auction house
  end
  dirty = true
  return true
end

-- Square on a listing is held to post, so a slip of the thumb doesn't put
-- an auction up. The window sees the hold through and calls Held in the
-- release.
local function Hold(button)
  if button == "PAD3" and listing and not listing.inList and not Popup.IsShown() and postButton:IsEnabled() then
    return POST_HOLD
  end
end

local function Holding(_, seconds)
  if seconds then
    postHint:BeginHold(seconds)
  else
    postHint:EndHold()
  end
end

local function Held(button)
  if button == "PAD3" and listing and not listing.inList and not Popup.IsShown() then
    Post()
    dirty = true
  end
end

local lastScroll = 0

local function Update()
  if not Popup.IsShown() then
    local _, y = ns.RightStick()
    local now = GetTime()
    if y and math.abs(y) >= SCROLL_PUSH and now - lastScroll >= SCROLL_EVERY then
      lastScroll = now
      local step = y > 0 and -1 or 1
      if listing then
        local to = math.max(0, math.min(listOffset + step, #ExistingRows() - visible))
        if to ~= listOffset then
          listOffset = to
          listing.listIndex = math.max(listOffset + 1, math.min(listing.listIndex, listOffset + visible))
          dirty = true
        end
      else
        local to = math.max(0, math.min(bagOffset + step, #bagItems - visible))
        if to ~= bagOffset then
          bagOffset = to
          bagIndex = math.max(bagOffset + 1, math.min(bagIndex, bagOffset + visible))
          dirty = true
        end
      end
    end
  end
  if dirty then
    Draw()
  end
end

local function Prompts()
  if Popup.IsShown() then
    return {}
  end
  if not listing then
    return {
      { "PAD1", L["Select"] },
      { "PADRSTICK", Window.TooltipOn() and L["Hide tooltip"] or L["Show tooltip"] },
      { "PAD2", _G.CLOSE or "Close" },
    }
  end
  if listing.inList then
    return {
      { "PAD1", L["Use this price"] },
      { "PAD4", L["Undercut"] },
      { "PAD2", _G.BACK or "Back" },
    }
  end
  local prompts = {}
  local field = listing.fields[listing.field]
  if field == "price" or field == "bid" then
    table.insert(prompts, { "PAD1", L["Set price"] })
    if #ExistingRows() > 0 then
      table.insert(prompts, { "PADDRIGHT", L["Pick from the list"] })
    end
  elseif field then -- (none: on the item, its tooltip is up, nothing to change)
    table.insert(prompts, { "DPAD_LEFTRIGHT", L["Change"] })
    if field == "quantity" and listing.max > 1 then
      table.insert(prompts, { "PAD1", "最少数量（1）" })
    end
  end
  table.insert(prompts, { "PAD4", L["Undercut"] })
  table.insert(prompts, { "PAD3", L["Hold: %s"]:format(POST_TEXT) })
  table.insert(prompts, { "PAD2", _G.BACK or "Back" })
  return prompts
end

Data.OnChange(function()
  dirty = true
  if shown then
    Draw()
  end
end)
ns.On("BAG_UPDATE_DELAYED", function()
  if shown and not listing then
    ScanBags()
    dirty = true
  elseif listing and listing.restack and not pendingPost then
    Restack()
  end
end)

-- From the bags (the main addon's BagsInput.lua, Square on a bag item while
-- this window is up): the Sell tab with that item picked. The controller
-- stays where it is, in the bags; L2 / R2 bring it here. False when the
-- item can't be sold here. plan: from the Trader, { quantity, Price =
-- function(lowest) -> price | nil, why; onPosted = function(quantity,
-- each, deposit) }.
function ns.AuctionSellFromBags(bag, slot, plan)
  local info = C_Container.GetContainerItemInfo(bag, slot)
  if not info or not Window.ShowTab("Sell") then
    return false
  end
  if listing then
    StopListing() -- scans the bags again
  else
    ScanBags()
  end
  local function InSlot(location)
    local itemBag, itemSlot = location:GetBagAndSlot()
    return itemBag == bag and itemSlot == slot
  end
  for _, item in ipairs(bagItems) do
    local found = (item.commodity and item.itemID == info.itemID) or InSlot(item.location)
    for _, stack in ipairs(not found and item.stacks or {}) do
      found = found or InSlot(stack.location)
    end
    if found then
      StartListing(item, plan)
      Draw()
      Window.Render()
      return true
    end
  end
  Draw()
  return false
end

-- For the Trader's test: the listing being set up, nil while picking.
function ns.AuctionSellListing()
  return listing
end

Window.AddPage("Sell", {
  Build = Build,
  Show = function()
    shown = true
    leftPanel:Show()
    rightPanel:Show()
    if not listing then
      ScanBags()
    end
    Draw()
  end,
  Hide = function()
    shown = false
    pendingPost = nil
    if listing then
      StopListing()
    end
    leftPanel:Hide()
    rightPanel:Hide()
    scrollBar:Hide()
    cursor:Hide()
    postHint:Hide()
    Window.HideTooltip()
  end,
  Press = Press,
  Hold = Hold,
  Holding = Holding,
  Held = Held,
  Update = Update,
  Prompts = Prompts,
  Focus = function(has)
    hasFocus = has
    if not has and shown then
      Popup.Hide()
    end
    if shown then
      Draw()
    end
  end,
})

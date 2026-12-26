if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The Auctions tab of the auction house window (AuctionWindow.lua): on the
-- left the two lists, your own auctions and the auctions you bid on; on
-- the right the one picked, each line with its bid, buyout and time left.
-- A third list is the history.
--
--   D-pad left          to the lists on the left; there up / down picks
--                       one, right or Cross goes back into it
--   D-pad up / down     move the cursor        Right stick   scroll
--   Your auctions:
--     Square            Cancel Auction: a popup with what it costs
--                       (Cross cancels it, Circle keeps it)
--   Your bids:
--     Cross             Buyout, with a popup to confirm
--     Square            Bid again, where you were outbid: the amount as on
--                       the Buy tab (AuctionItem.lua)
--   History:            what you bought, bid, posted and cancelled, and
--                       what sold, expired or was outbid, newest first
--                       (AuctionHistory.lua). To read; nothing to press
--   Triangle            refresh; on your auctions it also checks each
--                       item's lowest price again (below)
--   R3                  tooltip on / off; under the item it names the high
--                       bidder or the buyer
--
-- Your auctions are checked against the market (AuctionData.lua's Check:
-- one search per item, once per visit and on Triangle): one that somebody
-- else now sells for less has its buyout in red and that lower price after
-- its name. Putting it up again is not offered: a cancelled auction comes
-- back by mail, not into the bags.
--   Circle              close
--
-- C_AuctionHouse.CancelAuction and PlaceBid are called inside the press
-- that confirms.

local AH = C_AuctionHouse
local Data = ns.AuctionData
local History = ns.AuctionHistory
local Window = ns.AuctionWindow
local Popup = ns.AuctionPopup

local LEFT_WIDTH = 180
local GAP = 14
local PADDING = 10
local ROW, HEADER_HEIGHT = 24, 22
local SCROLL_PUSH, SCROLL_EVERY = 0.35, 0.05
local SILVER, GOLD = 100, 10000

local LISTS = {
  { key = "owned", label = _G.AUCTION_HOUSE_ALL_AUCTIONS or _G.AUCTIONS or "Auctions" },
  { key = "bids", label = _G.AUCTION_HOUSE_BIDS_SUB_TAB or _G.BIDS or "Bids" },
  -- What you bought, posted and cancelled, and what sold, expired or was
  -- outbid (AuctionHistory.lua): to read, nothing to press.
  { key = "history", label = L["History"] },
}

-- What a line of the history says in the middle column, and its colour.
local HISTORY_KINDS = {
  bought = { L["Bought"], 1, 1, 1 },
  won = { L["Won"], 1, 1, 1 },
  bid = { L["Bid placed"], 0.7, 0.7, 0.7 },
  posted = { L["Posted"], 0.7, 0.7, 0.7 },
  cancelled = { L["Cancelled"], 0.7, 0.7, 0.7 },
  sold = { L["Sold"], 0.1, 1, 0.1 },
  expired = { L["Expired"], 1, 0.4, 0.4 },
  outbid = { L["Outbid"], 1, 0.4, 0.4 },
}
-- The column headers over the history.
local HISTORY_HEADERS = { time = L["Date"], buyout = _G.AUCTION_HOUSE_BROWSE_HEADER_PRICE or L["Price"], bid = "" }
local SHORT_DATE = GetLocale() == "deDE" and "%d.%m." or "%m/%d"

-- Today's by the clock, older ones by the day.
local function HistoryTime(at)
  if date("%Y%m%d", at) == date("%Y%m%d") then
    return date("%H:%M", at)
  end
  return date(SHORT_DATE, at)
end

local COLUMNS = {
  { key = "time", label = _G.AUCTION_HOUSE_HEADER_TIME_LEFT or _G.CLOSES_IN or "Time Left", width = 110 },
  { key = "buyout", label = _G.AUCTION_HOUSE_HEADER_BUYOUT or _G.BUYOUT or "Buyout", width = 130 },
  { key = "bid", label = _G.AUCTION_HOUSE_HEADER_BID or _G.BID or "Bid", width = 130 },
}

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
local listIndex = 1 -- into LISTS
local inLists = false -- the cursor is on the left, in the lists
local cursors = { owned = { index = 1, offset = 0 }, bids = { index = 1, offset = 0 }, history = { index = 1, offset = 0 } }
local visible = 1
local pending -- { kind = "cancel" | "bid" | "buyout", auctionID, amount, name }
local wanted -- an auction to put the cursor on once the list has it (ns.AuctionOwnShow)

local leftPanel, rightPanel, messageText, emptyText, scrollBar, cursor
local listRows, rows = {}, {}

local function Kind()
  return LISTS[listIndex].key
end

local function List()
  if Kind() == "history" then
    return History.Rows()
  end
  local data = Data[Kind()]
  return data and data.rows or {}
end

local function Selected()
  return List()[cursors[Kind()].index]
end

local function Sold(auction)
  return auction.status ~= nil and auction.status == (Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1)
end

-- A bid of yours that someone has gone over.
local function Outbid(bid)
  return bid.bidder ~= nil and bid.bidder ~= UnitGUID("player")
end

-- The lowest price somebody else sells the auction's item for, when that
-- is under this auction's buyout; nil otherwise (also while not known).
local function Undercut(auction)
  local check = auction.itemKey and Data.Lowest(auction.itemKey)
  local buyout = auction.buyoutAmount or 0
  if check and check.lowest and buyout > 0 and check.lowest < buyout and not Sold(auction) then
    return check.lowest
  end
end

local checked = false -- this visit, your auctions were checked once

-- check: also look up the lowest prices again (Triangle; not on every
-- change of list).
local function Refresh(check)
  if Kind() == "owned" then
    Data.Owned()
    if check then
      Data.Check(List(), true)
      checked = true
    end
  elseif Kind() == "bids" then
    Data.Bids()
  end
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function Build(parent)
  leftPanel = ns.CreateQuestPanel(parent)
  leftPanel:SetPoint("TOPLEFT")
  leftPanel:SetPoint("BOTTOMLEFT")
  leftPanel:SetWidth(LEFT_WIDTH)

  for i, list in ipairs(LISTS) do
    local row = CreateFrame("Frame", nil, leftPanel)
    row:SetHeight(ROW)
    row:SetPoint("TOPLEFT", PADDING, -(PADDING + (i - 1) * ROW))
    row:SetPoint("TOPRIGHT", -PADDING, -(PADDING + (i - 1) * ROW))
    row.selection = row:CreateTexture(nil, "BACKGROUND")
    row.selection:SetAllPoints()
    ns.SkinHighlight(row.selection)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.text:SetPoint("LEFT", 6, 0)
    row.text:SetText(list.label)
    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.count:SetPoint("RIGHT", -6, 0)
    listRows[i] = row
  end

  messageText = leftPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  messageText:SetPoint("TOP", 0, -(PADDING + #LISTS * ROW + 16))
  messageText:SetWidth(LEFT_WIDTH - 2 * PADDING - 8)

  rightPanel = ns.CreateQuestPanel(parent)
  rightPanel:SetPoint("TOPLEFT", leftPanel, "TOPRIGHT", GAP, 0)
  rightPanel:SetPoint("BOTTOMRIGHT", -22, 0)

  -- Column headers, from the right; the item takes the room left.
  local right = PADDING + 4
  for _, column in ipairs(COLUMNS) do
    local header = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetPoint("TOPRIGHT", -right, -(PADDING + 4))
    header:SetText(column.label)
    column.header = header
    column.right = right
    right = right + column.width
  end
  local name = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  name:SetPoint("TOPLEFT", PADDING + 4, -(PADDING + 4))
  name:SetText(_G.AUCTION_HOUSE_HEADER_ITEM or _G.NAME or "Name")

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
    for _, column in ipairs(COLUMNS) do
      local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      text:SetPoint("RIGHT", -(column.right - PADDING), 0)
      text:SetWidth(column.width - 6)
      text:SetJustifyH("RIGHT")
      text:SetWordWrap(false)
      row[column.key] = text
    end
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.name:SetPoint("RIGHT", row.bid, "LEFT", -8, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    rows[i] = row
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function Money(amount)
  return amount and amount > 0 and GetMoneyString(amount) or "-"
end

-- What is left of an auction of yours, from its seconds.
local function TimeText(auction)
  local seconds = auction.timeLeftSeconds
  if not seconds then
    return TIME_LEFT[auction.timeLeft] or ""
  elseif seconds >= 3600 then
    return (_G.HOUR_ONELETTER_ABBR or "%d h"):format(math.floor(seconds / 3600))
  end
  return (_G.MINUTE_ONELETTER_ABBR or "%d m"):format(math.max(1, math.floor(seconds / 60)))
end

-- The item's name in its quality's colour, for the popups.
local function ItemName(auction)
  if auction.itemLink then
    return auction.itemLink
  end
  local info = Data.Info(auction.itemKey)
  local name = info and info.itemName or "?"
  local color = info and ITEM_QUALITY_COLORS[info.quality]
  return color and color.color and color.color:WrapTextInColorCode(name) or name
end

-- The grey line under the tooltip: who bids highest, or who bought it.
local function TooltipNote(auction)
  if Kind() == "bids" then
    return Outbid(auction) and (_G.AUCTION_HOUSE_OUTBID or L["You were outbid."]) or nil
  end
  local lower = Undercut(auction)
  if lower then
    return (L["Lowest price now: %s"]):format(GetMoneyString(lower))
  end
  local bidder = auction.bidder
  if not bidder or bidder == "" then
    return nil
  elseif Sold(auction) then
    return (_G.AUCTION_HOUSE_BUYER_FORMAT or "Buyer: %s"):format(bidder)
  end
  return (_G.AUCTION_HOUSE_HIGH_BIDDER_FORMAT or "High bidder: %s"):format(bidder)
end

local function Draw()
  dirty = false
  if not shown or not leftPanel:IsVisible() then
    return
  end
  EnsureRows()
  local kind = Kind()
  local list = List()
  local at = cursors[kind]

  for i, row in ipairs(listRows) do
    local data = Data[LISTS[i].key]
    row.selection:SetShown(i == listIndex)
    row.text:SetFontObject(i == listIndex and "GameFontHighlight" or "GameFontNormal")
    if LISTS[i].key == "history" then
      local count = #History.Rows()
      row.count:SetText(count > 0 and BreakUpLargeNumbers(count) or "")
    else
      row.count:SetText(data and #data.rows > 0 and (BreakUpLargeNumbers(#data.rows) .. (data.full and "" or "+")) or "")
    end
  end
  for _, column in ipairs(COLUMNS) do
    column.header:SetText(kind == "history" and HISTORY_HEADERS[column.key] or column.label)
  end
  messageText:SetText(message or "")

  at.index = math.max(1, math.min(at.index, math.max(1, #list)))
  if at.index <= at.offset then
    at.offset = at.index - 1
  elseif at.index > at.offset + visible then
    at.offset = at.index - visible
  end
  at.offset = math.max(0, math.min(at.offset, #list - visible))

  -- With nothing in the list the cursor is on the left, where the other
  -- lists are.
  if #list == 0 then
    inLists = true
  end
  local cursorRow = inLists and listRows[listIndex] or nil
  for i, row in ipairs(rows) do
    local position = at.offset + i
    local auction = i <= visible and list[position]
    row:SetShown(auction and true or false)
    if auction and kind == "history" then
      -- A line of the history: the item, what happened, the money, when.
      local okIcon, texture = pcall(C_Item.GetItemIconByID, auction.itemID or 0)
      row.icon:SetTexture(okIcon and texture or ns.FALLBACK_ICON)
      row.icon:SetAlpha(1)
      local name = auction.name or "?"
      if (auction.count or 1) > 1 then
        name = ("%s x%s"):format(name, BreakUpLargeNumbers(auction.count))
      end
      row.name:SetText(name)
      row.name:SetAlpha(1)
      local okQuality, quality = pcall(C_Item.GetItemQualityByID, auction.itemID or 0)
      local color = okQuality and quality and ITEM_QUALITY_COLORS[quality]
      row.name:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
      local what = HISTORY_KINDS[auction.kind] or { auction.kind or "", 1, 1, 1 }
      row.bid:SetText(what[1])
      row.bid:SetTextColor(what[2], what[3], what[4])
      row.buyout:SetText(Money(auction.total))
      row.buyout:SetTextColor(1, 1, 1)
      row.time:SetText(HistoryTime(auction.time or 0))
      row.time:SetTextColor(1, 1, 1)
      local here = not inLists and position == at.index
      row.selection:SetShown(here)
      if here then
        cursorRow = row
      end
    elseif auction then
      local info = Data.Info(auction.itemKey)
      local sold = kind == "owned" and Sold(auction)
      row.icon:SetTexture(info and info.iconFileID or ns.FALLBACK_ICON)
      local name = info and info.itemName or "..."
      if (auction.quantity or 1) > 1 then
        name = ("%s x%s"):format(name, BreakUpLargeNumbers(auction.quantity))
      end
      local lower = kind == "owned" and Undercut(auction)
      if lower then
        name = ("%s  |cffff4040%s|r"):format(name, (L["Undercut: %s"]):format(GetMoneyString(lower)))
      end
      row.name:SetText(name)
      local color = info and ITEM_QUALITY_COLORS[info.quality]
      row.name:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)

      row.buyout:SetText(Money(auction.buyoutAmount))
      row.buyout:SetTextColor(1, lower and 0.25 or 1, lower and 0.25 or 1)
      if kind == "owned" then
        -- A sold one shows what is on its way to you instead of a bid.
        row.bid:SetText(sold and "" or Money(auction.bidAmount))
        row.time:SetText(sold and (L["Sold"]) or TimeText(auction))
        row.time:SetTextColor(sold and 0.1 or 1, 1, sold and 0.1 or 1)
      else
        local outbid = Outbid(auction)
        row.bid:SetText(Money(auction.bidAmount or auction.minBid))
        row.time:SetText(TIME_LEFT[auction.timeLeft] or "")
        row.time:SetTextColor(1, 1, 1)
        row.bid:SetTextColor(1, outbid and 0.1 or 1, outbid and 0.1 or 1)
      end
      if kind == "owned" then
        row.bid:SetTextColor(1, 1, 1)
      end
      local shade = sold and 0.5 or 1
      row.icon:SetAlpha(shade)
      row.name:SetAlpha(shade)

      local here = not inLists and position == at.index
      row.selection:SetShown(here)
      if here then
        cursorRow = row
      end
    end
  end

  local free = hasFocus and not Popup.IsShown()
  if cursorRow and free then
    cursor:ClearAllPoints()
    cursor:SetPoint("RIGHT", cursorRow, "LEFT", ns.LIST_CURSOR_GAP, 0)
    cursor:Show()
  else
    cursor:Hide()
  end

  local selected = not inLists and list[at.index] or nil
  if selected and free and Window.TooltipOn() and kind == "history" then
    if selected.link or selected.itemID then
      Window.ShowTooltip(nil, selected.link or ("item:%d"):format(selected.itemID))
    else
      Window.HideTooltip()
    end
  elseif selected and free and Window.TooltipOn() then
    Window.ShowTooltip(selected.itemKey, selected.itemLink, TooltipNote(selected))
  else
    Window.HideTooltip()
  end

  scrollBar:Update(at.offset, visible, #list)
  scrollBar:SetStickHint(hasFocus and #list > visible)
  emptyText:SetText(kind == "owned" and L["You have no auctions."] or kind == "bids" and L["You have no bids."]
    or L["Nothing has happened yet."])
  emptyText:SetShown(#list == 0)
  Window.SetStatus("")
end

---------------------------------------------------------------------------
-- Cancelling, bidding, buying
---------------------------------------------------------------------------

local function Fail(text)
  message = text
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
end

local function Over()
  return leftPanel:GetParent():GetParent()
end

local function ClosePopup()
  Popup.Hide()
  dirty = true
end

local function AskCancel()
  local auction = Selected()
  if not auction then
    return
  elseif Sold(auction) then
    return Fail(nil)
  elseif not Data.Ready() then
    return Fail(L["The auction house is busy. Try again in a moment."])
  end
  local okCan, can = pcall(AH.CanCancelAuction, auction.auctionID)
  if okCan and can == false then
    return Fail(_G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error.")
  end
  local okCost, cost = pcall(AH.GetCancelCost, auction.auctionID)
  cost = okCost and tonumber(cost) or 0
  local name = ItemName(auction)
  local lower = Undercut(auction)
  local note = cost > 0 and GetMoneyString(cost) or nil
  if lower then
    local line = (L["Lowest price now: %s"]):format(GetMoneyString(lower))
    note = note and (note .. "\n" .. line) or line
  end
  message = nil
  Popup.Show({
    over = Over(),
    title = name,
    text = cost > 0 and (_G.CANCEL_AUCTION_CONFIRMATION_MONEY or "Cancelling this auction will cost you:")
      or (_G.CANCEL_AUCTION_CONFIRMATION or "Cancel this auction?"),
    note = note,
    accept = _G.AUCTION_HOUSE_CANCEL_AUCTION_BUTTON or _G.CANCEL_AUCTION or "Cancel Auction",
    cancel = _G.BACK or "Back",
    onAccept = function()
      ns.RecordNote("ahown: cancel auction " .. tostring(auction.auctionID))
      pending = { kind = "cancel", auctionID = auction.auctionID, name = name }
      Popup.Hide()
      local ok, err = pcall(AH.CancelAuction, auction.auctionID)
      if not ok then
        ns.RecordNote("ahown: " .. tostring(err))
        pending = nil
        message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
      end
      dirty = true
    end,
    onCancel = ClosePopup,
  })
end

local function Place(auction, amount, buyout)
  ns.RecordNote(("ahown: %s %d on auction %d"):format(buyout and "buyout" or "bid", amount, auction.auctionID))
  pending = { kind = buyout and "buyout" or "bid", auctionID = auction.auctionID, amount = amount, name = ItemName(auction) }
  Popup.Hide()
  local ok, err = pcall(AH.PlaceBid, auction.auctionID, amount)
  if not ok then
    ns.RecordNote("ahown: " .. tostring(err))
    pending = nil
    message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
  end
  dirty = true
end

-- Why amount can't be spent now, or nil.
local function Blocked(amount)
  if amount > (GetMoney() or 0) then
    return _G.AUCTION_HOUSE_TOOLTIP_TITLE_NOT_ENOUGH_MONEY or _G.ERR_NOT_ENOUGH_MONEY or "Not enough money"
  elseif not Data.Ready() then
    return L["The auction house is busy. Try again in a moment."]
  end
end

local function AskBuyout()
  local auction = Selected()
  local amount = auction and auction.buyoutAmount or 0
  if not auction or amount <= 0 then
    return Fail(nil)
  end
  local blocked = Blocked(amount)
  if blocked then
    return Fail(blocked)
  end
  message = nil
  Popup.Show({
    over = Over(),
    title = ItemName(auction),
    text = ("%s  %s"):format(_G.BUYOUT or "Buyout", GetMoneyString(amount)),
    accept = _G.AUCTION_HOUSE_DIALOG_BUY_NOW or _G.BUYOUT or "Buyout",
    onAccept = function()
      Place(auction, amount, true)
    end,
    onCancel = ClosePopup,
  })
end

local function AskBid()
  local auction = Selected()
  local lowest = auction and auction.minBid or 0
  if not auction or lowest <= 0 or not Outbid(auction) then
    return Fail(nil)
  end
  local blocked = Blocked(lowest)
  if blocked then
    return Fail(blocked)
  end
  message = nil
  local amount = lowest
  -- A bid at the buyout buys, so it stops just below; and at the money.
  local highest = GetMoney() or 0
  if auction.buyoutAmount and auction.buyoutAmount > 0 then
    highest = math.min(highest, auction.buyoutAmount - 1)
  end
  highest = math.max(highest, lowest)
  local function Fields()
    return {
      text = ("%s  %s"):format(_G.BID or "Bid", GetMoneyString(amount)),
      note = ("%s 1%s   %s 1%s"):format(
        ns.KeyGlyph("DPAD_UPDOWN", 22), _G.SILVER_AMOUNT_SYMBOL or "s",
        ns.KeyGlyph("DPAD_LEFTRIGHT", 22), _G.GOLD_AMOUNT_SYMBOL or "g"),
    }
  end
  local fields = Fields()
  fields.over = Over()
  fields.title = ItemName(auction)
  fields.accept = _G.AUCTION_HOUSE_BID_BUTTON or _G.BID or "Bid"
  fields.onAccept = function()
    Place(auction, amount, false)
  end
  fields.onCancel = ClosePopup
  fields.onAdjust = function(button)
    local step = (button == "PADDUP" and SILVER) or (button == "PADDDOWN" and -SILVER)
      or (button == "PADDRIGHT" and GOLD) or (button == "PADDLEFT" and -GOLD) or 0
    local to = math.max(lowest, math.min(highest, amount + step))
    if to ~= amount then
      amount = to
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      Popup.Update(Fields())
    end
  end
  Popup.Show(fields)
end

-- The server's answers. The lists are asked for again by AuctionData.lua.
local function Answered(kind, text)
  if not pending or pending.kind ~= kind then
    return
  end
  ns.RecordNote("ahown: " .. kind .. " done")
  PlaySound(kind == "buyout" and SOUNDKIT.LOOT_WINDOW_COIN_SOUND or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  message = text(pending)
  pending = nil
  dirty = true
end

ns.On("AUCTION_CANCELED", function()
  Answered("cancel", function(done)
    History.Add("cancelled", { name = done.name })
    return _G.ERR_AUCTION_REMOVED or L["Auction cancelled."]
  end)
end)
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function()
  Answered("buyout", function(done)
    History.Bought({ name = done.name, total = done.amount })
    return (L["Bought %s."]):format(done.name)
  end)
  if shown then
    Data.Bids()
  end
end)
ns.On("BID_ADDED", function()
  Answered("bid", function(done)
    History.Add("bid", { name = done.name, total = done.amount })
    return (L["Bid %s on %s."]):format(GetMoneyString(done.amount), done.name)
  end)
end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
  if not pending then
    return
  end
  ns.RecordNote("ahown: error " .. tostring(code))
  message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
  -- Blizzard's own text for the error, where its table has one.
  local texts = _G.AuctionHouseErrorToErrorText
  local key = texts and texts[code]
  if key and _G[key] then
    message = _G[key]
  end
  local name = pending.name
  pending = nil
  -- In a popup, with Triangle to get the list as it is now.
  if shown then
    Popup.Show({
      over = Over(),
      title = name,
      text = message,
      cancel = _G.OKAY or "Okay",
      extra = _G.REFRESH or "Refresh",
      onCancel = ClosePopup,
      onExtra = function()
        Popup.Hide()
        message = nil
        Refresh(true)
        dirty = true
      end,
    })
  end
  dirty = true
end)

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

local function Press(button, held)
  if Popup.Press(button) then
    dirty = true
    return true
  end
  local at = cursors[Kind()]
  if inLists then
    -- On the left: up / down picks the list, right or Cross goes into it.
    if button == "PADDUP" or button == "PADDDOWN" then
      local to = math.max(1, math.min(#LISTS, listIndex + (button == "PADDUP" and -1 or 1)))
      if to ~= listIndex then
        listIndex = to
        message = nil
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        Refresh()
        dirty = true
        Window.Render()
      end
      return true
    elseif button == "PADDLEFT" then
      return true
    elseif button == "PADDRIGHT" or (button == "PAD1" and not held) then
      if #List() > 0 and not held then
        inLists = false
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        dirty = true
      end
      return true
    elseif held then
      return false
    elseif button == "PAD3" then
      return true -- nothing under the cursor to cancel or bid on
    end
  elseif button == "PADDUP" or button == "PADDDOWN" then
    local to = math.max(1, math.min(math.max(1, #List()), at.index + (button == "PADDUP" and -1 or 1)))
    if to ~= at.index then
      at.index = to
      message = nil
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      dirty = true
    end
    return true
  elseif button == "PADDLEFT" then
    if not held then
      inLists = true
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      dirty = true
    end
    return true
  elseif button == "PADDRIGHT" then
    return true
  end
  if held then
    return false
  elseif button == "PAD3" then
    if Kind() == "owned" then
      AskCancel()
    elseif Kind() == "bids" then
      AskBid()
    end
  elseif button == "PAD1" then
    if Kind() == "bids" then
      AskBuyout()
    end
  elseif button == "PAD4" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    message = nil
    Refresh(true)
  elseif button == "PADRSTICK" then
    Window.ToggleTooltip()
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  else
    return false -- Circle: the window closes the auction house
  end
  dirty = true
  return true
end

local lastScroll = 0

local function Update()
  if not Popup.IsShown() then
    local _, y = ns.RightStick()
    local now = GetTime()
    if y and math.abs(y) >= SCROLL_PUSH and now - lastScroll >= SCROLL_EVERY then
      lastScroll = now
      local at = cursors[Kind()]
      local to = math.max(0, math.min(at.offset + (y > 0 and -1 or 1), #List() - visible))
      if to ~= at.offset then
        at.offset = to
        at.index = math.max(at.offset + 1, math.min(at.index, at.offset + visible))
        dirty = true
      end
    end
  end
  if dirty then
    Draw()
    Window.Render() -- the legend follows the line under the cursor
  end
end

local function Prompts()
  if Popup.IsShown() then
    return {}
  end
  local prompts = {}
  if inLists then
    if #List() > 0 then
      table.insert(prompts, { "PAD1", L["Select"] })
    end
    if Kind() ~= "history" then
      table.insert(prompts, { "PAD4", Kind() == "owned" and L["Check prices"] or (_G.REFRESH or "Refresh") })
    end
    table.insert(prompts, { "PAD2", _G.CLOSE or "Close" })
    return prompts
  end
  local auction = Selected()
  if Kind() == "history" then
    table.insert(prompts, { "PADRSTICK", Window.TooltipOn() and L["Hide tooltip"] or L["Show tooltip"] })
    table.insert(prompts, { "PAD2", _G.CLOSE or "Close" })
    return prompts
  elseif auction and Kind() == "owned" then
    if not Sold(auction) then
      table.insert(prompts, { "PAD3", _G.AUCTION_HOUSE_CANCEL_AUCTION_BUTTON or _G.CANCEL_AUCTION or "Cancel Auction" })
    end
  elseif auction then
    if auction.buyoutAmount and auction.buyoutAmount > 0 then
      table.insert(prompts, { "PAD1", _G.BUYOUT or "Buyout" })
    end
    if Outbid(auction) and auction.minBid and auction.minBid > 0 then
      table.insert(prompts, { "PAD3", _G.BID or "Bid" })
    end
  end
  table.insert(prompts, { "PAD4", Kind() == "owned" and L["Check prices"] or (_G.REFRESH or "Refresh") })
  table.insert(prompts, { "PADRSTICK", Window.TooltipOn() and L["Hide tooltip"] or L["Show tooltip"] })
  table.insert(prompts, { "PAD2", _G.CLOSE or "Close" })
  return prompts
end

ns.On("AUCTION_HOUSE_CLOSED", function()
  checked = false
end)

History.OnChange(function()
  dirty = true
end)

-- For the history: the character's auctions by their number, so a sale or
-- an expiry anywhere in the world finds its amount and price.
local function KeepForHistory()
  local owned = Data.owned
  if not owned or not owned.full then
    return
  end
  local kept = {}
  for _, auction in ipairs(owned.rows) do
    local info = Data.Info(auction.itemKey)
    local count = auction.quantity or 1
    local buyout = auction.buyoutAmount or 0
    kept[auction.auctionID] = {
      name = info and info.itemName or nil,
      link = auction.itemLink,
      itemID = auction.itemKey and auction.itemKey.itemID,
      count = count,
      -- (goods sold by the unit are listed at the price of one)
      total = (info and info.isCommodity) and buyout * count or buyout,
    }
  end
  History.Keep(kept)
end

-- The cursor onto the wanted auction, once your auctions are listed.
local function FindWanted()
  if not wanted or not Data.owned then
    return
  end
  for index, auction in ipairs(Data.owned.rows) do
    if auction.auctionID == wanted then
      listIndex, inLists = 1, false
      cursors.owned.index = index
      wanted = nil
      return
    end
  end
end

Data.OnChange(function()
  dirty = true
  KeepForHistory()
  FindWanted()
  -- Once per visit, as soon as your auctions are there.
  if shown and not checked and Data.owned and #Data.owned.rows > 0 then
    checked = true
    Data.Check(Data.owned.rows)
  end
  if shown then
    Draw()
    Window.Render()
  end
end)

-- For the Trader (TradeCat_Trader): the Auctions tab on your
-- auctions, the cursor on this one (once the list has it), to cancel it
-- with Square. False when the tab can't be shown.
function ns.AuctionOwnShow(auctionID)
  wanted = auctionID
  listIndex, inLists = 1, false
  if not Window.ShowTab("Auctions") then
    wanted = nil
    return false
  end
  FindWanted()
  dirty = true
  if shown then
    Draw()
  end
  return true
end

-- For the Trader's test: the auction under the cursor on your auctions.
function ns.AuctionOwnSelected()
  return shown and Kind() == "owned" and not inLists and Selected() or nil
end

Window.AddPage("Auctions", {
  Build = Build,
  Show = function()
    shown = true
    message = nil
    leftPanel:Show()
    rightPanel:Show()
    -- Both, so the left side has its counts.
    Data.Owned()
    Data.Bids()
    Draw()
  end,
  Hide = function()
    shown = false
    pending = nil
    Popup.Hide()
    leftPanel:Hide()
    rightPanel:Hide()
    scrollBar:Hide()
    cursor:Hide()
    Window.HideTooltip()
  end,
  Press = Press,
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

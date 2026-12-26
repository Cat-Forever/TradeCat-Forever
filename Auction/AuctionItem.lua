if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- An item's page on the Buy tab for everything that isn't sold by the unit
-- (gear, bags, recipes...), opened from the results with Cross
-- (AuctionBuy.lua): the item on top, under it its auctions, cheapest
-- buyout first, each with its bid, buyout and time left.
--
--   D-pad up / down   move the cursor
--   Right stick       scroll
--   Cross             Buyout: a popup to confirm (Cross buys, Circle cancels)
--   Square            Bid: a popup with the amount, starting at the lowest
--                     bid the auction takes; D-pad up / down a silver,
--                     right / left a gold; Cross bids
--   Triangle          refresh
--   R3                tooltip of the auction's exact item on / off
--   Circle            back to the results
--
-- Bid and buyout are the same call, C_AuctionHouse.PlaceBid(auctionID,
-- amount): the buyout amount buys. It is made inside the press that
-- confirms. Your own auctions are dimmed and can't be bought.
--
-- Opened from the Trader (TradeCat_Trader) with a plan: the line
-- under the item says how many the Trader planned and its limit per item;
-- a buyout over that limit is shown in red and its popup says so; a
-- buyout is told to the Trader (plan.onBought), which remembers it with
-- its price.

local AH = C_AuctionHouse
local Data = ns.AuctionData
local Window = ns.AuctionWindow
local Popup = ns.AuctionPopup

local PADDING = 10
local TOP_HEIGHT = 56 -- the item's header
local ROW, HEADER_HEIGHT = 24, 22
local LOAD_AHEAD = 15
local SCROLL_PUSH, SCROLL_EVERY = 0.35, 0.05
local SILVER, GOLD = 100, 10000

local COLUMNS = {
  { key = "time", label = _G.AUCTION_HOUSE_HEADER_TIME_LEFT or _G.CLOSES_IN or "Time Left", width = 110 },
  { key = "buyout", label = _G.AUCTION_HOUSE_HEADER_BUYOUT or _G.BUYOUT or "Buyout", width = 150 },
  { key = "bid", label = _G.AUCTION_HOUSE_HEADER_BID or _G.BID or "Bid", width = 150 },
}

local TIME_LEFT = {
  [0] = _G.TIME_LEFT_SHORT, [1] = _G.TIME_LEFT_MEDIUM, [2] = _G.TIME_LEFT_LONG, [3] = _G.TIME_LEFT_VERY_LONG,
}

local I = {}
ns.AuctionItem = I

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

local item -- { key, info, plan }, nil while closed
local index, offset, visible = 1, 0, 1
local dirty = true
local hasFocus = true
local message
local pending -- { auctionID, amount, buyout = bool }: asked for, no answer yet

local panel, icon, nameText, messageText, emptyText, scrollBar, cursor
local rows = {}

local function Auctions()
  local auctions = Data.auctions
  return auctions and item and auctions.itemKey.itemID == item.key.itemID and auctions or nil
end

local function Selected()
  local auctions = Auctions()
  return auctions and auctions.rows[index]
end

local function Mine(auction)
  return auction.containsOwnerItem or auction.containsAccountItem or false
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

function I.Build(parent)
  panel = ns.CreateQuestPanel(parent)
  panel:SetPoint("TOPLEFT")
  panel:SetPoint("BOTTOMRIGHT", -22, 0)

  icon = panel:CreateTexture(nil, "ARTWORK")
  icon:SetSize(40, 40)
  icon:SetPoint("TOPLEFT", PADDING + 4, -(PADDING + 2))
  nameText = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  nameText:SetPoint("LEFT", icon, "RIGHT", 10, 0)
  messageText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  messageText:SetPoint("RIGHT", panel, "TOPRIGHT", -(PADDING + 4), -(PADDING + 22))

  -- Column headers, from the right; the seller takes the room left.
  local right = PADDING + 4
  for _, column in ipairs(COLUMNS) do
    local header = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetPoint("TOPRIGHT", -right, -(PADDING + TOP_HEIGHT))
    header:SetText(column.label)
    column.right = right
    right = right + column.width
  end
  local seller = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  seller:SetPoint("TOPLEFT", PADDING + 4, -(PADDING + TOP_HEIGHT))
  seller:SetText(_G.AUCTION_HOUSE_HEADER_SELLER or _G.AUCTION_CREATOR or "Seller")

  emptyText = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  emptyText:SetPoint("TOP", 0, -(PADDING + TOP_HEIGHT + 60))

  scrollBar = ns.CreateScrollIndicator(parent)
  scrollBar:SetPoint("TOPLEFT", panel, "TOPRIGHT", 8, 2)
  scrollBar:SetPoint("BOTTOMLEFT", panel, "BOTTOMRIGHT", 8, -4)

  cursor = ns.CreateListCursor(parent)
  panel:Hide()
end

local function EnsureRows()
  local top = PADDING + TOP_HEIGHT + HEADER_HEIGHT
  visible = math.max(1, math.floor((panel:GetHeight() - top - PADDING) / ROW))
  for i = #rows + 1, visible do
    local row = CreateFrame("Frame", nil, panel)
    row:SetHeight(ROW)
    row:SetPoint("TOPLEFT", PADDING, -(top + (i - 1) * ROW))
    row:SetPoint("TOPRIGHT", -PADDING, -(top + (i - 1) * ROW))
    row.selection = row:CreateTexture(nil, "BACKGROUND")
    row.selection:SetAllPoints()
    ns.SkinHighlight(row.selection)
    for _, column in ipairs(COLUMNS) do
      local text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      text:SetPoint("RIGHT", -(column.right - PADDING), 0)
      text:SetWidth(column.width - 6)
      text:SetJustifyH("RIGHT")
      text:SetWordWrap(false)
      row[column.key] = text
    end
    row.seller = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.seller:SetPoint("LEFT", 4, 0)
    row.seller:SetPoint("RIGHT", row.bid, "LEFT", -8, 0)
    row.seller:SetJustifyH("LEFT")
    row.seller:SetWordWrap(false)
    rows[i] = row
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function SellerText(auction)
  local owners = auction.owners or {}
  if #owners == 0 then
    return ""
  elseif (auction.totalNumberOfOwners or #owners) > 1 then
    return (_G.AUCTION_HOUSE_NUM_SELLERS or "%d sellers"):format(auction.totalNumberOfOwners or #owners)
  end
  -- (the player's own name comes as "player")
  return owners[1] == "player" and (UnitName("player") or owners[1]) or owners[1]
end

local function Draw()
  dirty = false
  if not item or not panel:IsVisible() then
    return
  end
  EnsureRows()
  local auctions = Auctions()
  local list = auctions and auctions.rows or {}

  local info = item.info
  icon:SetTexture(info.iconFileID or ns.FALLBACK_ICON)
  nameText:SetText(info.itemName or "?")
  local color = ITEM_QUALITY_COLORS[info.quality]
  if color then
    nameText:SetTextColor(color.r, color.g, color.b)
  end
  local plan = item.plan
  local planLine = plan and plan.maxUnit
    and (L["Trader: %d planned, up to %s each"]):format(plan.quantity, GetMoneyString(plan.maxUnit)) or nil
  messageText:SetText(message or planLine or "")

  index = math.max(1, math.min(index, math.max(1, #list)))
  if index <= offset then
    offset = index - 1
  elseif index > offset + visible then
    offset = index - visible
  end
  offset = math.max(0, math.min(offset, #list - visible))

  local cursorRow
  for i, row in ipairs(rows) do
    local at = offset + i
    local auction = i <= visible and list[at]
    row:SetShown(auction and true or false)
    if auction then
      row.seller:SetText(SellerText(auction))
      -- The bid placed so far, else the lowest one it takes.
      local bid = auction.bidAmount or auction.minBid
      row.bid:SetText(bid and bid > 0 and GetMoneyString(bid) or "-")
      row.buyout:SetText(auction.buyoutAmount and auction.buyoutAmount > 0 and GetMoneyString(auction.buyoutAmount) or "-")
      if plan and plan.maxUnit and auction.buyoutAmount and auction.buyoutAmount > 0 then
        local over = auction.buyoutAmount / math.max(1, auction.quantity or 1) > plan.maxUnit
        row.buyout:SetTextColor(over and 1 or 0.4, over and 0.4 or 1, over and 0.4 or 0.4)
      else
        row.buyout:SetTextColor(1, 1, 1)
      end
      row.time:SetText(TIME_LEFT[auction.timeLeft] or "")
      local shade = Mine(auction) and 0.5 or 1
      for _, text in ipairs({ row.seller, row.bid, row.buyout, row.time }) do
        text:SetAlpha(shade)
      end
      local here = at == index
      row.selection:SetShown(here)
      if here then
        cursorRow = row
      end
    end
  end

  if cursorRow and hasFocus and not Popup.IsShown() then
    cursor:ClearAllPoints()
    cursor:SetPoint("RIGHT", cursorRow, "LEFT", ns.LIST_CURSOR_GAP, 0)
    cursor:Show()
  else
    cursor:Hide()
  end

  local selected = list[index]
  if selected and hasFocus and Window.TooltipOn() and not Popup.IsShown() then
    Window.ShowTooltip(item.key, selected.itemLink)
  else
    Window.HideTooltip()
  end

  scrollBar:Update(offset, visible, #list)
  scrollBar:SetStickHint(hasFocus and #list > visible)

  if auctions and auctions.loading then
    emptyText:SetText(_G.SEARCHING or "Searching...")
  else
    emptyText:SetText(_G.AUCTION_HOUSE_TOOLTIP_TITLE_NONE_AVAILABLE or _G.BROWSE_NO_RESULTS or "None available")
  end
  emptyText:SetShown(#list == 0)

  Window.SetStatus(#list > 0 and BreakUpLargeNumbers(#list) .. (auctions.full and "" or "+") or "")
  if auctions and not auctions.full and #list - (offset + visible) < LOAD_AHEAD then
    Data.MoreAuctions()
  end
end

---------------------------------------------------------------------------
-- Buying and bidding
---------------------------------------------------------------------------

local function ItemName(auction)
  if auction.itemLink then
    return auction.itemLink
  end
  local name = item.info.itemName or "?"
  local color = ITEM_QUALITY_COLORS[item.info.quality]
  return color and color.color and color.color:WrapTextInColorCode(name) or name
end

-- Why the selected auction can't be bought or bid on, or nil.
local function Blocked(auction, amount)
  if not auction then
    return ""
  elseif Mine(auction) then
    return _G.AUCTION_HOUSE_TOOLTIP_TITLE_OWN_AUCTION or _G.ERR_AUCTION_BID_OWN or "This is your own auction."
  elseif amount > (GetMoney() or 0) then
    return _G.AUCTION_HOUSE_TOOLTIP_TITLE_NOT_ENOUGH_MONEY or _G.ERR_NOT_ENOUGH_MONEY or "Not enough money"
  elseif not Data.Ready() then
    return L["The auction house is busy. Try again in a moment."]
  end
end

local function Place(auction, amount, buyout)
  ns.RecordNote(("ahitem: %s %d on auction %d"):format(buyout and "buyout" or "bid", amount, auction.auctionID))
  pending = { auctionID = auction.auctionID, amount = amount, buyout = buyout, name = ItemName(auction),
    count = auction.quantity or 1, link = auction.itemLink, plan = item.plan }
  Popup.Hide()
  local ok, err = pcall(AH.PlaceBid, auction.auctionID, amount)
  if not ok then
    ns.RecordNote("ahitem: " .. tostring(err))
    pending = nil
    message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
  end
  dirty = true
end

local function AskBuyout()
  local auction = Selected()
  local amount = auction and auction.buyoutAmount or 0
  if not auction or amount <= 0 then
    -- No buyout on it: only a bid.
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  message = Blocked(auction, amount)
  if message then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  local plan = item.plan
  local note
  if plan and plan.maxUnit and amount / math.max(1, auction.quantity or 1) > plan.maxUnit then
    note = ("|cffff6060%s|r"):format(L["Over the Trader's limit."])
  end
  Popup.Show({
    over = panel:GetParent():GetParent(),
    title = ItemName(auction),
    text = ("%s  %s"):format(_G.BUYOUT or "Buyout", GetMoneyString(amount)),
    note = note,
    accept = _G.AUCTION_HOUSE_DIALOG_BUY_NOW or _G.BUYOUT or "Buyout",
    onAccept = function()
      Place(auction, amount, true)
    end,
    onCancel = function()
      Popup.Hide()
      dirty = true
    end,
  })
end

local function AskBid()
  local auction = Selected()
  local lowest = auction and auction.minBid or 0
  if not auction or lowest <= 0 then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  message = Blocked(auction, lowest)
  if message then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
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
  fields.over = panel:GetParent():GetParent()
  fields.title = ItemName(auction)
  fields.accept = _G.AUCTION_HOUSE_BID_BUTTON or _G.BID or "Bid"
  fields.onAccept = function()
    Place(auction, amount, false)
  end
  fields.onCancel = function()
    Popup.Hide()
    dirty = true
  end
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

-- The server's answers.
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
  if pending and pending.buyout and (not auctionID or auctionID == pending.auctionID) then
    ns.RecordNote("ahitem: bought")
    ns.AuctionHistory.Bought({ name = pending.name, itemID = item and item.key.itemID, count = pending.count,
      total = pending.amount })
    if pending.plan and pending.plan.onBought then
      local ok, err = pcall(pending.plan.onBought, pending.count, pending.amount, pending.link)
      if not ok then
        ns.RecordNote("ahitem: trader " .. tostring(err))
      end
    end
    PlaySound(SOUNDKIT.LOOT_WINDOW_COIN_SOUND)
    message = (L["Bought %s."]):format(pending.name)
    pending = nil
    dirty = true
    if item then
      Data.Auctions(item.key)
    end
  end
end)
ns.On("BID_ADDED", function()
  if pending and not pending.buyout then
    ns.RecordNote("ahitem: bid placed")
    ns.AuctionHistory.Add("bid", { name = pending.name, itemID = item and item.key.itemID, total = pending.amount })
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    message = (L["Bid %s on %s."]):format(GetMoneyString(pending.amount), pending.name)
    pending = nil
    dirty = true
    if item then
      Data.Auctions(item.key)
    end
  end
end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
  if pending then
    ns.RecordNote("ahitem: error " .. tostring(code))
    message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
    -- Blizzard's own text for the error, where its table has one.
    local texts = _G.AuctionHouseErrorToErrorText
    local key = texts and texts[code]
    if key and _G[key] then
      message = _G[key]
    end
    -- In a popup, with Triangle to see what is on sale now: most often
    -- the auction just went to somebody else.
    local name = pending.name
    pending = nil
    if item and panel and panel:IsVisible() then
      Popup.Show({
        over = panel:GetParent():GetParent(),
        title = name,
        text = message,
        cancel = _G.OKAY or "Okay",
        extra = _G.REFRESH or "Refresh",
        onCancel = function()
          Popup.Hide()
          dirty = true
        end,
        onExtra = function()
          Popup.Hide()
          message = nil
          if item then
            Data.Auctions(item.key)
          end
          dirty = true
        end,
      })
    end
    dirty = true
  end
end)

---------------------------------------------------------------------------
-- The page, as AuctionBuy.lua uses it
---------------------------------------------------------------------------

function I.IsOpen()
  return item ~= nil
end

-- For the test: the Trader's plan on the page now.
function I.Plan()
  return item and item.plan
end

-- plan (from the Trader, or nil): { quantity, maxUnit (copper per item),
-- onBought = function(count, total, link) }.
function I.Open(result, info, plan)
  item = { key = result.itemKey, info = info, plan = plan }
  index, offset, message, pending = 1, 0, nil, nil
  panel:Show()
  Data.Auctions(result.itemKey)
  Draw()
end

function I.Close()
  Popup.Hide()
  item, pending = nil, nil
  Data.ClearAuctions()
  if panel then
    panel:Hide()
    scrollBar:Hide()
    cursor:Hide()
    Window.HideTooltip()
  end
end

function I.Press(button, held)
  if Popup.Press(button) then
    dirty = true
    return true
  end
  local auctions = Auctions()
  local count = auctions and #auctions.rows or 0
  if button == "PADDUP" or button == "PADDDOWN" then
    local to = math.max(1, math.min(math.max(1, count), index + (button == "PADDUP" and -1 or 1)))
    if to ~= index then
      index = to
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
    AskBuyout()
  elseif button == "PAD3" then
    AskBid()
  elseif button == "PAD4" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    Data.Auctions(item.key)
  elseif button == "PADRSTICK" then
    Window.ToggleTooltip()
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  else
    return false -- Circle: AuctionBuy.lua goes back to the results
  end
  dirty = true
  return true
end

local lastScroll = 0

function I.Update()
  if not Popup.IsShown() then
    local _, y = ns.RightStick()
    local now = GetTime()
    if y and math.abs(y) >= SCROLL_PUSH and now - lastScroll >= SCROLL_EVERY then
      lastScroll = now
      local auctions = Auctions()
      local count = auctions and #auctions.rows or 0
      local to = math.max(0, math.min(offset + (y > 0 and -1 or 1), count - visible))
      if to ~= offset then
        offset = to
        index = math.max(offset + 1, math.min(index, offset + visible))
        dirty = true
      end
    end
  end
  if dirty then
    Draw()
  end
end

function I.Prompts()
  if Popup.IsShown() then
    return {}
  end
  local prompts = {}
  local auction = Selected()
  if auction and not Mine(auction) then
    if auction.buyoutAmount and auction.buyoutAmount > 0 then
      table.insert(prompts, { "PAD1", _G.BUYOUT or "Buyout" })
    end
    if auction.minBid and auction.minBid > 0 then
      table.insert(prompts, { "PAD3", _G.BID or "Bid" })
    end
  end
  table.insert(prompts, { "PAD4", _G.REFRESH or "Refresh" })
  table.insert(prompts, { "PADRSTICK", Window.TooltipOn() and L["Hide tooltip"] or L["Show tooltip"] })
  table.insert(prompts, { "PAD2", _G.BACK or "Back" })
  return prompts
end

function I.Focus(has)
  hasFocus = has
  if not has and item then
    Popup.Hide()
  end
  dirty = true
  if item then
    Draw()
  end
end

Data.OnChange(function()
  dirty = true
  if item and panel and panel:IsVisible() then
    Draw()
  end
end)

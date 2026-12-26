if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- A stackable good's page on the Buy tab (cloth, herbs, ore: what the
-- auction house sells by the unit), opened from the results with Cross
-- (AuctionBuy.lua). Left: the item, how many to buy, what one and all of
-- them cost, the Buy button. Right: the price list, cheapest first, the
-- rows the amount buys from highlighted, as in Blizzard's window.
--
--   D-pad up / down      one more / one less
--   D-pad right / left   ten more / ten less; held, it keeps counting
--   Right stick          scroll the price list
--   Square               Buy: asks the server for its price, then a popup
--                        to confirm (Cross buys, Circle cancels)
--   Cross                into the price list: up / down move the cursor
--                        along the listings, and the amount is everything
--                        up to and including the one it is on (as far as
--                        the money goes). Cross keeps that amount, Square
--                        buys it, left or Circle puts the old amount back
--   Triangle             refresh the price list
--   Circle               back to the results
--
-- The amount stops at what is on offer and at what the player can pay.
-- The total is worked out here from the price list: the cheapest first,
-- row by row, until the amount is full.
--
-- Buying is the game's two steps, both made inside the press that asks for
-- them: C_AuctionHouse.StartCommoditiesPurchase gets the server's quote
-- (COMMODITY_PRICE_UPDATED), ConfirmCommoditiesPurchase buys at it. A
-- quote not used is given back (CancelCommoditiesPurchase) when the popup
-- closes, as Blizzard's does.
--
-- Opened from the Trader (TradeCat_Trader) with a plan: the
-- amount starts at what the Trader planned, as far as the price list has
-- it at or under the Trader's limit per unit, once the list is in; the
-- limit is shown under the Buy button; a purchase is told to the Trader
-- (plan.onBought), which remembers it with its price.

local AH = C_AuctionHouse
local Data = ns.AuctionData
local Window = ns.AuctionWindow
local Popup = ns.AuctionPopup

local LEFT_WIDTH = 300
local GAP = 14
local PADDING = 10
local ROW, HEADER_HEIGHT = 22, 22
local LINE = 26
local LOAD_AHEAD = 15
local SCROLL_PUSH, SCROLL_EVERY = 0.35, 0.05
local QUOTE_WARNING = 10 -- seconds of the quote left at which they are shown
local QUOTE_TIMEOUT = 8 -- no answer to the quote request by then: given up
local PRICE_UP_LIMIT = 1.05 -- as Blizzard's popup: a quote this far over the preview isn't offered

local C = {}
ns.AuctionCommodity = C

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

local item -- { key = itemKey, info = ItemKeyInfo, plan }, nil while closed
local quantity = 1
local offset = 0
local visible = 1
local dirty = true
local hasFocus = true
local message -- one line under the Buy button (an error, "Bought ...")
-- The cursor in the price list: the amount follows it. before: the amount
-- as it was, for Circle.
local inList, listIndex, before = false, 1, nil

-- The purchase under way: nil, or { state = "quote" | "confirm" | "buying"
-- | "gone", quantity, preview (our total), total (the server's), asked }
local purchase

local leftPanel, rightPanel, icon, nameText, lines, buyButton, buyGlyph, messageText
local rows, scrollBar, emptyText, cursor = {}, nil, nil, nil

---------------------------------------------------------------------------
-- Prices
---------------------------------------------------------------------------

local function Prices()
  local prices = Data.prices
  return prices and item and prices.itemID == item.key.itemID and prices or nil
end

-- What n of them cost, cheapest first, and how many rows that reaches
-- into (the last maybe only in part); nil when fewer are listed.
local function Cost(n)
  local prices = Prices()
  if not prices then
    return
  end
  local total, left = 0, n
  for index, row in ipairs(prices.rows) do
    local take = math.min(left, row.quantity)
    total = total + take * row.unitPrice
    left = left - take
    if left <= 0 then
      return total, index
    end
  end
end

-- The most that can be bought: what is listed, and what the money pays.
local function MaxQuantity()
  local prices = Prices()
  if not prices then
    return 1
  end
  local money, count = GetMoney() or 0, 0
  for _, row in ipairs(prices.rows) do
    local affordable = row.unitPrice > 0 and math.floor(money / row.unitPrice) or row.quantity
    local take = math.min(row.quantity, affordable)
    count = count + take
    money = money - take * row.unitPrice
    if take < row.quantity then
      break
    end
  end
  return math.max(1, count)
end

local function SetQuantity(n)
  local to = math.max(1, math.min(MaxQuantity(), math.floor(n)))
  if to == quantity then
    return false
  end
  quantity = to
  message = nil
  return true
end

-- How many there are up to and including the listing at index.
local function UpTo(index)
  local prices = Prices()
  local count = 0
  for i = 1, math.min(index, prices and #prices.rows or 0) do
    count = count + prices.rows[i].quantity
  end
  return count
end

-- The list cursor on a listing: the amount is all of it and of the ones
-- before it, or as many of them as the money pays for.
local function PointAt(index)
  local prices = Prices()
  local count = prices and #prices.rows or 0
  if count == 0 then
    return false
  end
  listIndex = math.max(1, math.min(count, index))
  local wanted = UpTo(listIndex)
  SetQuantity(wanted)
  message = quantity < wanted and L["Your money doesn't reach that far."] or nil
  return true
end

local function LeaveList(keep)
  if inList and not keep and before then
    quantity = before
  end
  inList, before, message = false, nil, nil
end

-- The Trader's plan, once the price list has come: the amount it planned,
-- as many of them as are listed at or under its limit (others' auctions:
-- one's own can't be bought).
local function ApplyPlan()
  local plan = item and item.plan
  local prices = Prices()
  if not plan or plan.applied or not prices or (prices.loading and #prices.rows == 0) then
    return
  end
  local count, past = 0, false
  for _, row in ipairs(prices.rows) do
    if plan.maxUnit and row.unitPrice > plan.maxUnit then
      past = true
      break
    end
    if not row.mine then
      count = count + row.quantity
    end
  end
  if not (past or prices.full or count >= plan.quantity) then
    return -- more of the list to come
  end
  plan.applied = true
  local wanted = math.min(plan.quantity, count)
  if wanted > 0 then
    quantity = 1
    SetQuantity(wanted)
  end
  plan.set = quantity
  plan.none = wanted == 0
end

-- The line under the Buy button for a plan: the Trader's limit.
local function PlanLine()
  local plan = item and item.plan
  if not plan or not plan.maxUnit then
    return nil
  end
  if plan.none then
    return (L["Nothing listed at or under the Trader's limit (%s) now."]):format(GetMoneyString(plan.maxUnit))
  end
  return (L["Trader: %d planned, up to %s each"]):format(plan.quantity, GetMoneyString(plan.maxUnit))
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function Line(parent, label, y)
  local line = {}
  line.label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  line.label:SetPoint("TOPLEFT", PADDING + 4, y)
  line.label:SetText(label)
  line.value = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  line.value:SetPoint("TOPRIGHT", -(PADDING + 4), y)
  return line
end

function C.Build(parent)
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
  nameText:SetWordWrap(true)
  nameText:SetMaxLines(2)

  local top = -(PADDING + 4 + 40 + 20)
  lines = {
    quantity = Line(leftPanel, _G.AUCTION_HOUSE_QUANTITY_LABEL or _G.QUANTITY or "Quantity", top),
    unit = Line(leftPanel, _G.AUCTION_HOUSE_UNIT_PRICE_LABEL or "Unit Price", top - LINE),
    total = Line(leftPanel, _G.AUCTION_HOUSE_TOTAL_PRICE_LABEL or "Total Price", top - 2 * LINE),
    available = Line(leftPanel, _G.AUCTION_HOUSE_BROWSE_HEADER_AVAILABLE or _G.AVAILABLE or "Available", top - 3 * LINE),
  }

  buyButton = CreateFrame("Button", nil, leftPanel, "UIPanelButtonTemplate")
  buyButton:SetSize(160, 24)
  buyButton:SetPoint("TOP", leftPanel, "TOP", 0, top - 4 * LINE - 14)
  buyButton:SetText(_G.AUCTION_HOUSE_DIALOG_BUY_NOW or _G.AUCTION_HOUSE_BUYOUT_BUTTON or _G.BUYOUT or "Buy")
  buyGlyph = ns.CreateButtonGlyph("PAD3")

  messageText = leftPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  messageText:SetPoint("TOP", buyButton, "BOTTOM", 0, -12)
  messageText:SetWidth(LEFT_WIDTH - 2 * PADDING - 8)

  rightPanel = ns.CreateQuestPanel(parent)
  rightPanel:SetPoint("TOPLEFT", leftPanel, "TOPRIGHT", GAP, 0)
  rightPanel:SetPoint("BOTTOMRIGHT", -22, 0)

  scrollBar = ns.CreateScrollIndicator(parent)
  scrollBar:SetPoint("TOPLEFT", rightPanel, "TOPRIGHT", 8, 2)
  scrollBar:SetPoint("BOTTOMLEFT", rightPanel, "BOTTOMRIGHT", 8, -4)

  for index, label in ipairs({ lines.unit.label:GetText(), lines.available.label:GetText() }) do
    local header = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    header:SetText(label)
    if index == 1 then
      header:SetPoint("TOPLEFT", PADDING + 4, -(PADDING + 4))
    else
      header:SetPoint("TOPRIGHT", -(PADDING + 4), -(PADDING + 4))
    end
  end

  emptyText = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  emptyText:SetPoint("TOP", 0, -80)

  cursor = ns.CreateListCursor(parent)
  cursor:Hide()

  leftPanel:Hide()
  rightPanel:Hide()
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
    row.price = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.price:SetPoint("LEFT", 4, 0)
    row.quantity = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.quantity:SetPoint("RIGHT", -4, 0)
    rows[i] = row
  end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function Draw()
  dirty = false
  if not item or not leftPanel:IsVisible() then
    return
  end
  EnsureRows()
  local prices = Prices()
  local list = prices and prices.rows or {}

  ApplyPlan()
  quantity = math.max(1, math.min(quantity, MaxQuantity()))
  local total, reach = Cost(quantity)

  local info = item.info
  icon:SetTexture(info.iconFileID or ns.FALLBACK_ICON)
  nameText:SetText(info.itemName or "?")
  local color = ITEM_QUALITY_COLORS[info.quality]
  if color then
    nameText:SetTextColor(color.r, color.g, color.b)
  end

  -- The amount with the D-pad's glyph, so it reads as the thing to change.
  lines.quantity.value:SetText(("%s %s"):format(ns.KeyGlyph("DPAD", 22), BreakUpLargeNumbers(quantity)))
  lines.unit.value:SetText(total and GetMoneyString(math.ceil(total / quantity)) or "-")
  lines.total.value:SetText(total and GetMoneyString(total) or "-")
  lines.available.value:SetText(prices and BreakUpLargeNumbers(prices.total) or "-")

  local canBuy = total ~= nil and total <= (GetMoney() or 0) and not purchase
  buyButton:SetEnabled(canBuy)
  if hasFocus then
    buyGlyph:ShowOn(buyButton, leftPanel:GetParent():GetParent())
  else
    buyGlyph:Hide()
  end
  if total and total > (GetMoney() or 0) then
    messageText:SetText(_G.AUCTION_HOUSE_TOOLTIP_TITLE_NOT_ENOUGH_MONEY or _G.ERR_NOT_ENOUGH_MONEY or "Not enough money")
  else
    -- Over the Trader's limit: the last unit of the amount costs more
    -- than the Trader would pay.
    local plan, over = item.plan, nil
    if plan and plan.maxUnit and reach and list[reach] and list[reach].unitPrice > plan.maxUnit then
      over = ("|cffff6060%s|r"):format(L["Over the Trader's limit."])
    end
    messageText:SetText(message or over or PlanLine() or "")
  end

  if inList then
    -- The cursor's listing stays in view.
    listIndex = math.max(1, math.min(listIndex, math.max(1, #list)))
    if listIndex <= offset then
      offset = listIndex - 1
    elseif listIndex > offset + visible then
      offset = listIndex - visible
    end
  end
  offset = math.max(0, math.min(offset, #list - visible))
  local cursorRow
  for i, row in ipairs(rows) do
    local index = offset + i
    local entry = i <= visible and list[index]
    row:SetShown(entry and true or false)
    if entry then
      row.price:SetText(GetMoneyString(entry.unitPrice))
      row.quantity:SetText(BreakUpLargeNumbers(entry.quantity))
      row.selection:SetShown(reach ~= nil and index <= reach)
      if inList and index == listIndex then
        cursorRow = row
      end
      -- Your own auctions, as Blizzard marks them: dimmed.
      local shade = entry.mine and 0.5 or 1
      row.price:SetAlpha(shade)
      row.quantity:SetAlpha(shade)
    end
  end
  if cursorRow and hasFocus and not purchase then
    cursor:ClearAllPoints()
    cursor:SetPoint("RIGHT", cursorRow, "LEFT", ns.LIST_CURSOR_GAP, 0)
    cursor:Show()
  else
    cursor:Hide()
  end
  scrollBar:Update(offset, visible, #list)
  scrollBar:SetStickHint(hasFocus and #list > visible)

  if prices and prices.loading then
    emptyText:SetText(_G.SEARCHING or "Searching...")
  else
    emptyText:SetText(_G.AUCTION_HOUSE_TOOLTIP_TITLE_NONE_AVAILABLE or _G.BROWSE_NO_RESULTS or "None available")
  end
  emptyText:SetShown(#list == 0)

  Window.SetStatus("")
  if prices and not prices.full and #list - (offset + visible) < LOAD_AHEAD then
    Data.MorePrices()
  end
end

---------------------------------------------------------------------------
-- Buying
---------------------------------------------------------------------------

local function ItemLine(n)
  local info = item.info
  local name = info.itemName or "?"
  local color = ITEM_QUALITY_COLORS[info.quality]
  if color and color.color then
    name = color.color:WrapTextInColorCode(name)
  end
  return ("%s x%s"):format(name, BreakUpLargeNumbers(n))
end

local function EndPurchase(text)
  local had = purchase
  purchase = nil
  Popup.Hide()
  -- A quote not used goes back. (Not after a purchase: it is used up.)
  if had and had.state ~= "bought" then
    pcall(AH.CancelCommoditiesPurchase)
  end
  message = text
  dirty = true
  Window.Render()
end

-- The popup for the purchase's state.
local function ShowPurchase()
  local window = leftPanel:GetParent():GetParent()
  local fields = { over = window, title = ItemLine(purchase.quantity) }
  if purchase.state == "quote" then
    fields.text = GetMoneyString(purchase.preview)
    fields.note = _G.AUCTION_HOUSE_DIALOG_WAITING or _G.SEARCHING or "Waiting for the price..."
    fields.accept = _G.AUCTION_HOUSE_DIALOG_BUY_NOW or "Buy Now"
    fields.acceptEnabled, fields.cancelEnabled = false, true
  elseif purchase.state == "confirm" or purchase.state == "buying" then
    fields.text = GetMoneyString(purchase.total)
    if purchase.total > purchase.preview then
      fields.note = _G.AUCTION_HOUSE_DIALOG_PRICE_UPDATED or "The price has gone up."
    end
    fields.accept = _G.AUCTION_HOUSE_DIALOG_BUY_NOW or "Buy Now"
    fields.acceptEnabled = purchase.state == "confirm"
    fields.cancelEnabled = purchase.state == "confirm"
  else -- "gone"
    fields.text = _G.AUCTION_HOUSE_DIALOG_PRICE_UNAVAILABLE or "That price is no longer available."
    fields.cancel = _G.OKAY or "Okay"
    -- Triangle, right there: the price list as it is now.
    fields.extra = _G.REFRESH or "Refresh"
    fields.onExtra = function()
      LeaveList(false)
      EndPurchase(nil)
      if item then
        Data.Prices(item.key)
      end
    end
  end
  fields.onAccept = function()
    if purchase and purchase.state == "confirm" then
      purchase.state = "buying"
      purchase.asked = GetTime()
      ns.RecordNote("ahbuy: confirm " .. purchase.quantity)
      AH.ConfirmCommoditiesPurchase(item.key.itemID, purchase.quantity)
      ShowPurchase()
    end
  end
  fields.onCancel = function()
    EndPurchase(nil)
  end
  Popup.Show(fields)
end

-- Square or Cross on the page: the quote request, inside the press.
local function StartPurchase()
  local total = Cost(quantity)
  if purchase or not total then
    return
  end
  if total > (GetMoney() or 0) then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    return
  end
  if not Data.Ready() then
    message = L["The auction house is busy. Try again in a moment."]
    return
  end
  purchase = { state = "quote", quantity = quantity, preview = total, asked = GetTime() }
  ns.RecordNote(("ahbuy: quote for %d, preview %d"):format(quantity, total))
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  local ok, err = pcall(AH.StartCommoditiesPurchase, item.key.itemID, quantity)
  if not ok then
    ns.RecordNote("ahbuy: " .. tostring(err))
    purchase = nil
    message = _G.ERR_AUCTION_DATABASE_ERROR or "Internal auction error."
    return
  end
  ShowPurchase()
end

ns.On("COMMODITY_PRICE_UPDATED", function(_, _, total)
  if not purchase or purchase.state ~= "quote" then
    return
  end
  ns.RecordNote("ahbuy: quote " .. tostring(total))
  purchase.total = total or purchase.preview
  -- As Blizzard's popup: a quote far over what was shown isn't offered.
  if purchase.total / purchase.quantity > purchase.preview / purchase.quantity * PRICE_UP_LIMIT then
    purchase.state = "gone"
  else
    purchase.state = "confirm"
  end
  ShowPurchase()
end)

local function PurchaseGone()
  if purchase and purchase.state ~= "gone" then
    ns.RecordNote("ahbuy: unavailable or failed")
    purchase.state = "gone"
    ShowPurchase()
  end
end
ns.On("COMMODITY_PRICE_UNAVAILABLE", PurchaseGone)
ns.On("COMMODITY_PURCHASE_FAILED", PurchaseGone)

ns.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  if not purchase then
    return
  end
  ns.RecordNote("ahbuy: bought")
  PlaySound(SOUNDKIT.LOOT_WINDOW_COIN_SOUND)
  local bought = purchase.quantity
  local paid = purchase.total or purchase.preview
  ns.AuctionHistory.Bought({ name = item.info.itemName, itemID = item.key.itemID, count = bought, total = paid })
  if item.plan and item.plan.onBought then
    local ok, err = pcall(item.plan.onBought, bought, paid)
    if not ok then
      ns.RecordNote("ahbuy: trader " .. tostring(err))
    end
  end
  purchase.state = "bought"
  LeaveList(true)
  EndPurchase((L["Bought %s."]):format(ItemLine(bought)))
  quantity = 1
  -- The list has changed: what is left, from the server.
  if item then
    Data.Prices(item.key)
  end
end)

---------------------------------------------------------------------------
-- The page, as AuctionBuy.lua uses it
---------------------------------------------------------------------------

function C.IsOpen()
  return item ~= nil
end

-- For the test: the Trader's plan on the page now, and the amount set.
function C.Plan()
  return item and item.plan, quantity
end

-- plan (from the Trader, or nil): { quantity, maxUnit (copper), onBought
-- = function(count, total) }.
function C.Open(result, info, plan)
  item = { key = result.itemKey, info = info, plan = plan }
  quantity, offset, message, purchase = 1, 0, nil, nil
  inList, listIndex, before = false, 1, nil
  leftPanel:Show()
  rightPanel:Show()
  Data.Prices(result.itemKey)
  Draw()
end

function C.Close()
  if purchase then
    EndPurchase(nil)
  end
  item = nil
  inList, before = false, nil
  Data.ClearPrices()
  if leftPanel then
    leftPanel:Hide()
    rightPanel:Hide()
    scrollBar:Hide()
    buyGlyph:Hide()
    cursor:Hide()
  end
end

function C.Press(button, held)
  if Popup.Press(button) then
    return true
  end
  local changed
  if inList then
    -- In the price list: the amount follows the cursor.
    if button == "PADDUP" or button == "PADDDOWN" then
      local at = listIndex
      PointAt(listIndex + (button == "PADDUP" and -1 or 1))
      if listIndex ~= at then
        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      end
    elseif button == "PADDRIGHT" then
      return true -- nothing further right
    elseif held then
      return true
    elseif button == "PADDLEFT" or button == "PAD2" then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
      LeaveList(false)
    elseif button == "PAD1" then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      LeaveList(true)
    elseif button == "PAD3" then
      StartPurchase()
    elseif button == "PAD4" then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      LeaveList(false)
      Data.Prices(item.key)
    else
      return false
    end
    dirty = true
    return true
  end
  if button == "PADDUP" then
    changed = SetQuantity(quantity + 1)
  elseif button == "PADDDOWN" then
    changed = SetQuantity(quantity - 1)
  elseif button == "PADDRIGHT" then
    changed = SetQuantity(quantity + 10)
  elseif button == "PADDLEFT" then
    changed = SetQuantity(quantity - 10)
  elseif held then
    return false
  elseif button == "PAD3" then
    StartPurchase()
    dirty = true
    return true
  elseif button == "PAD1" then
    -- Into the price list, the cursor on the last listing the amount
    -- reaches now.
    local _, reach = Cost(quantity)
    local was = quantity
    if PointAt(reach or 1) then
      inList, before = true, was
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    else
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
    end
    dirty = true
    return true
  elseif button == "PAD4" then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    Data.Prices(item.key)
    dirty = true
    return true
  else
    return false -- Circle: AuctionBuy.lua goes back to the results
  end
  if changed then
    PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
    dirty = true
  end
  return true
end

local lastScroll = 0

function C.Update()
  if purchase then
    local now = GetTime()
    if purchase.state == "quote" and now - purchase.asked > QUOTE_TIMEOUT then
      PurchaseGone()
    elseif purchase.state == "buying" and now - purchase.asked > QUOTE_TIMEOUT then
      PurchaseGone()
    elseif purchase.state == "confirm" then
      -- The quote runs out: its last seconds are counted down, then it
      -- closes, as Blizzard's popup.
      local left = AH.GetQuoteDurationRemaining and AH.GetQuoteDurationRemaining() or nil
      if left and left <= 0 then
        EndPurchase(nil)
      elseif left and left <= QUOTE_WARNING and left ~= purchase.shownLeft then
        purchase.shownLeft = left
        Popup.Update({ note = tostring(left) })
      end
    end
  else
    local _, y = ns.RightStick()
    local now = GetTime()
    if y and math.abs(y) >= SCROLL_PUSH and now - lastScroll >= SCROLL_EVERY then
      lastScroll = now
      local prices = Prices()
      local total = prices and #prices.rows or 0
      local to = math.max(0, math.min(offset + (y > 0 and -1 or 1), total - visible))
      if to ~= offset then
        offset = to
        if inList then
          -- The cursor comes along, and the amount with it.
          PointAt(math.max(offset + 1, math.min(listIndex, offset + visible)))
        end
        dirty = true
      end
    end
  end
  if dirty then
    Draw()
  end
end

function C.Prompts()
  if Popup.IsShown() then
    return {}
  end
  if inList then
    return {
      { "PAD1", L["Buy up to here"] },
      { "PAD3", buyButton:GetText() },
      { "PAD2", _G.BACK or "Back" },
    }
  end
  return {
    { "DPAD", lines.quantity.label:GetText() },
    { "PAD1", L["Pick from the list"] },
    { "PAD3", buyButton:GetText() },
    { "PAD4", _G.REFRESH or "Refresh" },
    { "PAD2", _G.BACK or "Back" },
  }
end

function C.Focus(has)
  hasFocus = has
  -- Away from the window with a quote open: it is given back.
  if not has and purchase and purchase.state ~= "buying" then
    EndPurchase(nil)
  end
  dirty = true
  if item then
    Draw()
  end
end

Data.OnChange(function()
  dirty = true
  if item and leftPanel and leftPanel:IsVisible() then
    Draw()
  end
end)
ns.On("PLAYER_MONEY", function()
  dirty = true
end)

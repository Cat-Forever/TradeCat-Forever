if select(2, ...).inactive then return end
local _, ns = ...

-- The auction house's data for our window (AuctionWindow.lua): searches
-- sent, results kept, changes announced. No frames here. Everything goes
-- through C_AuctionHouse; Blizzard's window, open underneath, listens to
-- the same events and keeps its own copy, which is never touched.
--
-- The server takes one request at a time
-- (C_AuctionHouse.IsThrottledMessageSystemReady). A request made while it
-- is busy waits here; a newer one of the same kind replaces it, so moving
-- through the categories quickly sends only the last.
--
--   ns.AuctionData.Browse(query)   query = { text, filters, itemClassFilters,
--                                  minLevel, maxLevel, sortOrder, reverse,
--                                  favorites = true: your favourites
--                                  instead of a search }
--   ns.AuctionData.Favorite(itemKey)        it is one of your favourites
--   ns.AuctionData.SetFavorite(itemKey, on) true when the game took it
--   ns.AuctionData.More()          the next batch of the same search
--   ns.AuctionData.results         BrowseResultInfo, as the game gives them
--   ns.AuctionData.searching       a search is out or waiting
--   ns.AuctionData.full            the results are all there
--   ns.AuctionData.failed          the last search failed
--   ns.AuctionData.Info(itemKey)   name, quality, icon... or nil until the
--                                  game has them (then OnChange fires)
--   ns.AuctionData.Prices(itemKey) asks for a stackable good's price list
--   ns.AuctionData.MorePrices()    the next batch of it
--   ns.AuctionData.prices          { itemID, rows = { { unitPrice, quantity,
--                                  mine }, ... } cheapest first, total (on
--                                  offer in all), full, loading }, or nil
--   ns.AuctionData.Auctions(itemKey)  asks for an item's auctions (gear)
--   ns.AuctionData.MoreAuctions()  the next batch of them
--   ns.AuctionData.auctions        { itemKey, rows = ItemSearchResultInfo...,
--                                  full, loading }, or nil
--   ns.AuctionData.Owned()         asks for your own auctions
--   ns.AuctionData.owned           { rows = OwnedAuctionInfo..., full }, or nil
--   ns.AuctionData.Bids()          asks for the auctions you bid on
--   ns.AuctionData.bids            { rows = BidInfo..., full }, or nil
--   ns.AuctionData.Sample(itemKey) the cheapest auction of a result that
--                                  isn't sold by the unit: { link, count },
--                                  or nil until asked for and answered
--   ns.AuctionData.RequestSamples(itemKeys)   asks for them, in that order
--                                  (each result once)
--   ns.AuctionData.Check(auctions, again)   looks up, for each of these
--                                  auctions of yours, the lowest price
--                                  anyone else has the item on sale for
--                                  (one request per item; again: also
--                                  those already looked up)
--   ns.AuctionData.Lowest(itemKey) nil: not looked up; false: on its way;
--                                  else { lowest = that price, nil when
--                                  nobody else sells it; ladder = { {
--                                  price per unit, units }, ... } of the
--                                  others' auctions, cheapest first (the
--                                  first LADDER_ROWS; for the Trader) }
--   ns.AuctionData.Ready()         the server takes a request now
--   ns.AuctionData.OnChange(fn)    fn() after any of the above changed
--
-- A scan of the whole auction house (the Trader, TradeCat_Trader)
-- is a browse too, and the game keeps one list of browse results. So the
-- scan waits behind every other request, its results go to it and not into
-- ns.AuctionData.results, and a search of the player's own ends it:
--   ns.AuctionData.ScanBrowse(handler)  handler = { Results = fn(results,
--                                  full), Failed = fn(), Stopped = fn() }
--   ns.AuctionData.ScanMore()      the scan's next batch
--   ns.AuctionData.StopScan()      ends it (Stopped is not called)
--   ns.AuctionData.Scanning()      a scan is under way

local AH = C_AuctionHouse

local D = { results = {}, searching = false, full = true, failed = false }
ns.AuctionData = D

local listeners = {}

function D.OnChange(fn)
  table.insert(listeners, fn)
end

local function Changed()
  for _, fn in ipairs(listeners) do
    fn()
  end
end

local function Note(message)
  if ns.RecordNote then
    ns.RecordNote("ahdata: " .. message)
  end
end

local open = false -- the auction house session

---------------------------------------------------------------------------
-- The queue: one waiting request per kind
---------------------------------------------------------------------------

local waiting = {} -- kind -> function
local order = { "browse", "prices", "auctions", "owned", "bids", "more", "morePrices", "moreAuctions", "sample", "check",
  "scan", "scanMore" }

-- Whose browse the results that come in are: "window" or "scan", set as
-- the request goes out.
local browseBy
local scanner -- the scan's handler while it runs

local function Ready()
  return open and (not AH.IsThrottledMessageSystemReady or AH.IsThrottledMessageSystemReady())
end

local function Pump()
  if not Ready() then
    return
  end
  for _, kind in ipairs(order) do
    local request = waiting[kind]
    if request then
      waiting[kind] = nil
      local ok, err = pcall(request)
      if not ok then
        Note(kind .. " failed: " .. tostring(err))
        D.searching, D.failed = false, true
        Changed()
      end
      return -- one at a time; the next when the server is ready again
    end
  end
end

D.Ready = Ready

local pump = CreateFrame("Frame")
pump:Hide()
pump:SetScript("OnUpdate", function(self)
  if not next(waiting) then
    self:Hide()
    return
  end
  Pump()
end)

local function Queue(kind, request)
  waiting[kind] = request
  pump:Show()
  Pump()
end

---------------------------------------------------------------------------
-- Browsing
---------------------------------------------------------------------------

-- The scan gives way to a search of the player's own.
local function EndScan(tell)
  local handler = scanner
  scanner = nil
  waiting.scan, waiting.scanMore = nil, nil
  if handler and tell and handler.Stopped then
    pcall(handler.Stopped)
  end
end

function D.Browse(query)
  D.scanChangedBrowse = nil
  if ns.Market then ns.Market.Interrupt() end
  D.searching, D.failed = true, false
  waiting.more = nil
  EndScan(true)
  Queue("browse", function()
    browseBy = "window"
    Note(("browse \"%s\""):format(query.text or ""))
    local sorts = { { sortOrder = query.sortOrder or Enum.AuctionHouseSortOrder.Price, reverseSort = query.reverse or false } }
    -- Name breaks ties when sorting by price, as Blizzard's default.
    if sorts[1].sortOrder ~= Enum.AuctionHouseSortOrder.Name then
      table.insert(sorts, { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false })
    end
    if query.favorites then
      AH.SearchForFavorites(sorts) -- (comes back as browse results)
      return
    end
    AH.SendBrowseQuery({
      searchString = query.text or "",
      sorts = sorts,
      minLevel = query.minLevel,
      maxLevel = query.maxLevel,
      filters = query.filters or {},
      itemClassFilters = query.itemClassFilters or {},
    })
  end)
  Changed()
end

function D.More()
  if D.full or D.searching or waiting.more then
    return
  end
  Queue("more", function()
    if browseBy ~= "window" then
      return -- the list is the scan's now
    end
    Note("more results")
    AH.RequestMoreBrowseResults()
  end)
end

function D.ScanBrowse(handler)
  if not open or scanner then
    return false
  end
  EndScan(false)
  scanner = handler
  Queue("scan", function()
    if scanner ~= handler then
      return
    end
    browseBy = "scan"
    Note("scan")
    D.scanChangedBrowse = true
    local query = {
      searchString = "",
      sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } },
      filters = {},
      itemClassFilters = {},
    }
    -- Mark only this request as ours, including during the secure post-hook.
    if handler.Sent then handler.Sent(query) end
    local ok, err = pcall(AH.SendBrowseQuery, query)
    if handler.Returned then handler.Returned() end
    if not ok then
      EndScan(false)
      if handler.Failed then handler.Failed() end
      ns.RecordError("market browse: " .. tostring(err))
    end
  end)
  return true
end

function D.ScanMore()
  local handler = scanner
  if not handler then
    return
  end
  Queue("scanMore", function()
    if scanner ~= handler or browseBy ~= "scan" then
      return
    end
    AH.RequestMoreBrowseResults()
  end)
end

function D.StopScan()
  EndScan(false)
end

function D.Scanning()
  return scanner ~= nil
end

local function ResultsIn()
  if not open then
    return
  end
  if browseBy == "scan" then
    if scanner then
      local results = AH.GetBrowseResults() or {}
      local full = AH.HasFullBrowseResults and AH.HasFullBrowseResults() or false
      local handler = scanner
      if full then
        -- Done: the game sends the same results again whenever item data
        -- arrives (trader1 run 4 saved one scan three times), which is
        -- nothing new for the scan.
        EndScan(false)
      end
      local ok, err = pcall(handler.Results, results, full)
      if not ok then
        Note("scan handler failed: " .. tostring(err))
        ns.RecordError("auction scan handler: " .. tostring(err)) -- (kept in the saved errors, read after a reload)
      end
    end
    return
  end
  D.results = AH.GetBrowseResults() or {}
  D.full = not AH.HasFullBrowseResults or AH.HasFullBrowseResults() or false
  D.searching, D.failed = false, false
  Note(("%d results%s"):format(#D.results, D.full and ", all" or ""))
  Changed()
end

---------------------------------------------------------------------------
-- A stackable good's price list
---------------------------------------------------------------------------

function D.Prices(itemKey)
  D.prices = { itemID = itemKey.itemID, rows = {}, total = 0, full = true, loading = true }
  waiting.morePrices = nil
  Queue("prices", function()
    Note("prices of item " .. tostring(itemKey.itemID))
    AH.SendSearchQuery(itemKey, { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }, false)
  end)
  Changed()
end

function D.MorePrices()
  local prices = D.prices
  if not prices or prices.full or prices.loading or waiting.morePrices then
    return
  end
  Queue("morePrices", function()
    AH.RequestMoreCommoditySearchResults(prices.itemID)
  end)
end

function D.ClearPrices()
  D.prices = nil
  waiting.prices, waiting.morePrices = nil, nil
end

local CheckPricesIn -- (the undercut check's, set below)

local function PricesIn(_, itemID)
  if CheckPricesIn then
    CheckPricesIn(itemID)
  end
  local prices = D.prices
  if not open or not prices or (itemID and itemID ~= prices.itemID) then
    return
  end
  wipe(prices.rows)
  for index = 1, AH.GetNumCommoditySearchResults(prices.itemID) or 0 do
    local row = AH.GetCommoditySearchResultInfo(prices.itemID, index)
    if row then
      table.insert(prices.rows, {
        unitPrice = row.unitPrice,
        quantity = row.quantity,
        mine = row.containsOwnerItem or false,
      })
    end
  end
  prices.total = AH.GetCommoditySearchResultsQuantity(prices.itemID) or 0
  prices.full = not AH.HasFullCommoditySearchResults or AH.HasFullCommoditySearchResults(prices.itemID) or false
  prices.loading = false
  Note(("%d price rows, %d on offer"):format(#prices.rows, prices.total))
  Changed()
end

---------------------------------------------------------------------------
-- An item's auctions (everything that isn't sold by the unit)
---------------------------------------------------------------------------

-- sellEquipment: from the Sell tab for a piece of gear. As Blizzard's
-- window asks (AuctionHouseFrameMixin:QueryItem, byItemID): the item key
-- without item level and suffix, through SendSellSearchQuery, so every
-- version of the item comes back to compare with; your own auctions in
-- line with the rest. itemKey is changed to that key.
function D.Auctions(itemKey, sellEquipment)
  if sellEquipment then
    itemKey.itemLevel, itemKey.itemSuffix = 0, 0
  end
  D.auctions = { itemKey = itemKey, rows = {}, full = true, loading = true }
  waiting.moreAuctions = nil
  Queue("auctions", function()
    Note("auctions of item " .. tostring(itemKey.itemID))
    -- Cheapest buyout first; your own auctions listed apart, as Blizzard's.
    local sortOrder = Enum.AuctionHouseSortOrder.Buyout or Enum.AuctionHouseSortOrder.Price
    local sorts = { { sortOrder = sortOrder, reverseSort = false } }
    if sellEquipment then
      AH.SendSellSearchQuery(itemKey, sorts, false)
    else
      AH.SendSearchQuery(itemKey, sorts, true)
    end
  end)
  Changed()
end

function D.MoreAuctions()
  local auctions = D.auctions
  if not auctions or auctions.full or auctions.loading or waiting.moreAuctions then
    return
  end
  Queue("moreAuctions", function()
    AH.RequestMoreItemSearchResults(auctions.itemKey)
  end)
end

function D.ClearAuctions()
  D.auctions = nil
  waiting.auctions, waiting.moreAuctions = nil, nil
end

---------------------------------------------------------------------------
-- Your own auctions and bids (the Auctions tab)
---------------------------------------------------------------------------

-- By name, then price, as Blizzard's window asks for them.
local function OwnSorts()
  return {
    { sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false },
    { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
  }
end

function D.Owned()
  D.owned = D.owned or { rows = {}, full = true }
  Queue("owned", function()
    Note("own auctions")
    AH.QueryOwnedAuctions(OwnSorts())
  end)
end

function D.Bids()
  D.bids = D.bids or { rows = {}, full = true }
  -- The auctions bid on so far go along, as Blizzard's window sends them:
  -- the server then reports those you were outbid on too.
  local known = {}
  for _, bid in ipairs(D.bids.rows) do
    table.insert(known, bid.auctionID)
  end
  Queue("bids", function()
    Note("bids")
    AH.QueryBids(OwnSorts(), known)
  end)
end

local function OwnedIn()
  local owned = D.owned
  if not open or not owned then
    return
  end
  wipe(owned.rows)
  for index = 1, AH.GetNumOwnedAuctions() or 0 do
    local row = AH.GetOwnedAuctionInfo(index)
    if row then
      table.insert(owned.rows, row)
    end
  end
  owned.full = not AH.HasFullOwnedAuctionResults or AH.HasFullOwnedAuctionResults() or false
  Note(("%d own auctions"):format(#owned.rows))
  Changed()
end

local function BidsIn()
  local bids = D.bids
  if not open or not bids then
    return
  end
  wipe(bids.rows)
  for index = 1, AH.GetNumBids() or 0 do
    local row = AH.GetBidInfo(index)
    if row then
      table.insert(bids.rows, row)
    end
  end
  bids.full = not AH.HasFullBidResults or AH.HasFullBidResults() or false
  Note(("%d bids"):format(#bids.rows))
  Changed()
end

---------------------------------------------------------------------------
-- A result's real item
---------------------------------------------------------------------------

-- A result in the list stands for a group of auctions, and the game's
-- tooltip for the group says its items "may vary in stats and appearance".
-- What is really for sale is only known per auction, so the cheapest
-- auction of the result under the cursor and of the results around it is
-- looked up (one request each, kept until the auction house closes) and
-- its exact item shown instead.
local samples = {} -- key -> { link, count } or false while asked for
local sampleKey -- the item key the request out now is for

local function KeyString(itemKey)
  return ("%d:%d:%d:%d"):format(itemKey.itemID or 0, itemKey.itemLevel or 0, itemKey.itemSuffix or 0,
    itemKey.battlePetSpeciesID or 0)
end

function D.Sample(itemKey)
  return samples[KeyString(itemKey)] or nil
end

-- Asks for the real items of itemKeys, in that order (the cursor's result
-- first, then its neighbours), one request after the other. A new list
-- replaces what is still waiting of the last: the cursor has moved on.
local sampleQueue = {}
local sampleAsked = 0

local function NextSample()
  while #sampleQueue > 0 do
    local itemKey = table.remove(sampleQueue, 1)
    local key = KeyString(itemKey)
    if samples[key] == nil then
      samples[key] = false
      sampleKey, sampleAsked = itemKey, GetTime()
      AH.SendSearchQuery(itemKey, { { sortOrder = Enum.AuctionHouseSortOrder.Buyout or Enum.AuctionHouseSortOrder.Price,
        reverseSort = false } }, true)
      return
    end
  end
end

local SAMPLE_TIMEOUT = 3 -- no answer by then: on with the next

local function QueueSamples()
  if sampleKey and GetTime() - sampleAsked > SAMPLE_TIMEOUT then
    sampleKey = nil
  end
  if #sampleQueue > 0 and not sampleKey then
    Queue("sample", NextSample)
  end
end

function D.RequestSamples(itemKeys)
  wipe(sampleQueue)
  for _, itemKey in ipairs(itemKeys) do
    if samples[KeyString(itemKey)] == nil then
      table.insert(sampleQueue, itemKey)
    end
  end
  QueueSamples()
end

local function SampleIn(itemKey)
  if not sampleKey or not itemKey or KeyString(itemKey) ~= KeyString(sampleKey) then
    return
  end
  local count = AH.GetNumItemSearchResults(sampleKey) or 0
  local first = count > 0 and AH.GetItemSearchResultInfo(sampleKey, 1)
  if first and first.itemLink then
    samples[KeyString(sampleKey)] = { link = first.itemLink, count = count }
    Note("sample of item " .. tostring(sampleKey.itemID))
  end
  sampleKey = nil
  QueueSamples() -- the next of the list
  Changed()
end

---------------------------------------------------------------------------
-- Your auctions against the market
---------------------------------------------------------------------------

-- For the Auctions tab: is an auction of yours still the cheapest? The
-- item is searched for like on the Buy tab (one request each, after
-- everything else that waits) and the lowest price not your own kept
-- until the auction house closes.
local checks = {} -- key -> { lowest } or false while asked for
local checkQueue = {}
local checkTries = {} -- key -> times asked without an answer
local checkKey, checkAsked
local CHECK_TIMEOUT = 3
local CHECK_TRIES = 2
local CHECK_MOST = 25 -- items looked up for one call
local LADDER_ROWS = 40

-- How the checks went this session (for the Trader's log and test).
D.checkStats = { asked = 0, answered = 0, timedOut = 0, loose = 0 }

function D.Lowest(itemKey)
  return checks[KeyString(itemKey)]
end

-- Checks still waiting or out.
function D.Checking()
  return checkKey ~= nil or #checkQueue > 0
end

local QueueChecks

local function NextCheck()
  while #checkQueue > 0 do
    local itemKey = table.remove(checkQueue, 1)
    local key = KeyString(itemKey)
    if checks[key] == nil then
      checks[key] = false
      checkKey, checkAsked = itemKey, GetTime()
      D.checkStats.asked = D.checkStats.asked + 1
      Note("check item " .. tostring(itemKey.itemID))
      local info = D.Info(itemKey)
      local sortOrder = Enum.AuctionHouseSortOrder.Buyout or Enum.AuctionHouseSortOrder.Price
      if info and info.isCommodity then
        sortOrder = Enum.AuctionHouseSortOrder.Price
      end
      AH.SendSearchQuery(itemKey, { { sortOrder = sortOrder, reverseSort = false } }, false)
      -- An unanswered check held up the rest until the next call
      -- (trader1 run 5: 27 answers of 185): on to the next after the
      -- time out.
      C_Timer.After(CHECK_TIMEOUT + 0.1, function()
        if checkKey == itemKey then
          QueueChecks()
          Changed() -- (the last one's time out ends the lot)
        end
      end)
      return
    end
  end
end

function QueueChecks()
  if checkKey and GetTime() - checkAsked > CHECK_TIMEOUT then
    local key = KeyString(checkKey)
    checks[key] = nil -- no answer: unknown again
    D.checkStats.timedOut = D.checkStats.timedOut + 1
    checkTries[key] = (checkTries[key] or 0) + 1
    if checkTries[key] < CHECK_TRIES then
      table.insert(checkQueue, checkKey) -- once more, after the rest
    end
    checkKey = nil
  end
  if #checkQueue > 0 and not checkKey then
    Queue("check", NextCheck)
  end
end

function D.Check(auctions, again)
  wipe(checkQueue)
  local seen = {}
  for _, auction in ipairs(auctions) do
    local key = auction.itemKey and KeyString(auction.itemKey)
    if key and not seen[key] and #checkQueue < CHECK_MOST then
      seen[key] = true
      if again and checks[key] then
        checks[key] = nil
      end
      if checks[key] == nil then
        table.insert(checkQueue, auction.itemKey)
      end
    end
  end
  QueueChecks()
  Changed()
end

-- The answer to the check that is out: goods sold by the unit come as a
-- price list, everything else as auctions.
local function CheckIn(commodity, itemKey, itemID)
  if not checkKey then
    return
  end
  local lowest
  local ladder = {}
  if commodity then
    if itemID ~= checkKey.itemID then
      return
    end
    for index = 1, AH.GetNumCommoditySearchResults(itemID) or 0 do
      local row = AH.GetCommoditySearchResultInfo(itemID, index)
      -- (a line may hold yours and others' at the one price)
      local mine = row and (row.numOwnerItems or (row.containsOwnerItem and row.quantity) or 0)
      if row and row.quantity > mine then
        lowest = lowest or row.unitPrice
        table.insert(ladder, { row.unitPrice, row.quantity - mine })
        if #ladder >= LADDER_ROWS then
          break
        end
      end
    end
  else
    if not itemKey or itemKey.itemID ~= checkKey.itemID or (itemKey.itemSuffix or 0) ~= (checkKey.itemSuffix or 0) then
      return
    end
    -- The answer may name another item level than the one asked for (a
    -- record without its level asks with 0): the item's results are read
    -- under the key the answer gives.
    if KeyString(itemKey) ~= KeyString(checkKey) then
      D.checkStats.loose = D.checkStats.loose + 1
    end
    for index = 1, AH.GetNumItemSearchResults(itemKey) or 0 do
      local row = AH.GetItemSearchResultInfo(itemKey, index)
      local buyout = row and not row.containsOwnerItem and row.buyoutAmount
      if buyout and buyout > 0 and (not lowest or buyout < lowest) then
        lowest = buyout
      end
      if buyout and buyout > 0 and #ladder < LADDER_ROWS then
        local count = math.max(1, row.quantity or 1)
        table.insert(ladder, { buyout / count, count })
      end
    end
    table.sort(ladder, function(a, b)
      return a[1] < b[1]
    end)
  end
  checks[KeyString(checkKey)] = { lowest = lowest, ladder = ladder }
  D.checkStats.answered = D.checkStats.answered + 1
  Note(("checked item %d: %s"):format(checkKey.itemID or 0, tostring(lowest)))
  checkKey = nil
  QueueChecks()
  Changed()
end

function CheckPricesIn(itemID)
  CheckIn(true, nil, itemID)
end

local function AuctionsIn(_, itemKey)
  SampleIn(itemKey)
  CheckIn(false, itemKey)
  local auctions = D.auctions
  if not open or not auctions or (itemKey and itemKey.itemID ~= auctions.itemKey.itemID) then
    return
  end
  wipe(auctions.rows)
  for index = 1, AH.GetNumItemSearchResults(auctions.itemKey) or 0 do
    local row = AH.GetItemSearchResultInfo(auctions.itemKey, index)
    if row then
      table.insert(auctions.rows, row)
    end
  end
  auctions.full = not AH.HasFullItemSearchResults or AH.HasFullItemSearchResults(auctions.itemKey) or false
  auctions.loading = false
  Note(("%d auctions"):format(#auctions.rows))
  Changed()
end

-- A link to an item of the result's group, as the game has it at hand
-- with the search results (no request): what Blizzard's own window fills
-- its result tooltips with, the item with its real stats. nil when the
-- game has none.
function D.SampleLink(itemKey)
  if not AH.GetItemKeySampleLink then
    return
  end
  local ok, link = pcall(AH.GetItemKeySampleLink, itemKey)
  return ok and link or nil
end

-- Favourites, as the star in Blizzard's window: kept by the game.
function D.Favorite(itemKey)
  local ok, favorite = pcall(AH.IsFavoriteItem, itemKey)
  return ok and favorite or false
end

function D.SetFavorite(itemKey, on)
  if not AH.FavoritesAreAvailable or not AH.FavoritesAreAvailable() then
    return false
  elseif on and AH.HasMaxFavorites and AH.HasMaxFavorites() then
    return false
  end
  return (pcall(AH.SetFavoriteItem, itemKey, on))
end

-- The level needed to use the item; 1 when none is.
function D.RequiredLevel(itemKey)
  local ok, level = pcall(AH.GetItemKeyRequiredLevel, itemKey)
  return ok and tonumber(level) or 1
end

function D.Info(itemKey)
  local ok, info = pcall(AH.GetItemKeyInfo, itemKey)
  return ok and info or nil
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

function D.Opened()
  open = true
  D.results, D.searching, D.full, D.failed = {}, false, true, false
end
ns.On("AUCTION_HOUSE_SHOW", D.Opened)
ns.On("AUCTION_HOUSE_CLOSED", function()
  open = false
  EndScan(true)
  browseBy = nil
  wipe(waiting)
  D.results, D.searching, D.full, D.failed = {}, false, true, false
  D.prices, D.auctions, D.owned, D.bids = nil, nil, nil, nil
  wipe(samples)
  sampleKey = nil
  wipe(sampleQueue)
  wipe(checks)
  checkKey = nil
  wipe(checkQueue)
  wipe(checkTries)
  Changed()
end)
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", ResultsIn)
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", ResultsIn)
ns.On("AUCTION_HOUSE_BROWSE_FAILURE", function()
  if browseBy == "scan" then
    local handler = scanner
    EndScan(false)
    Note("scan failure")
    if handler and handler.Failed then
      pcall(handler.Failed)
    end
    return
  end
  D.searching, D.failed = false, true
  Note("browse failure")
  Changed()
end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", PricesIn)
ns.On("COMMODITY_SEARCH_RESULTS_ADDED", PricesIn)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", AuctionsIn)
ns.On("ITEM_SEARCH_RESULTS_ADDED", AuctionsIn)
ns.On("OWNED_AUCTIONS_UPDATED", OwnedIn)
ns.On("BIDS_UPDATED", BidsIn)
-- Something of yours changed: the lists that are in use are asked for again.
local function OwnedAgain()
  if open and D.owned then
    D.Owned()
  end
end
ns.On("AUCTION_CANCELED", OwnedAgain)
ns.On("AUCTION_HOUSE_AUCTION_CREATED", OwnedAgain)
ns.On("AUCTION_HOUSE_NEW_BID_RECEIVED", OwnedAgain)
ns.On("BID_ADDED", function()
  if open and D.bids then
    D.Bids()
  end
end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", Pump)
-- An item's name and icon arrived: lists showing it draw again.
ns.On("ITEM_KEY_ITEM_INFO_RECEIVED", Changed)
ns.On("AUCTION_HOUSE_FAVORITES_UPDATED", Changed)

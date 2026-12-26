if select(2, ...).inactive then return end
local _, ns = ...

-- What this character did at the auction house and what became of its
-- auctions, newest first: the History list of the Auctions tab
-- (TradeCat_Auction/AuctionOwn.lua). No frames here. In the main
-- addon, since the auction house addon is loaded only at the auction house
-- and sales come anywhere; nothing is written down while that addon is
-- turned off.
--
-- Written down as it happens:
--   bought, bid, posted, cancelled   by the pages of our window, which know
--                                    the item, the amount and the price
--                                    (ns.AuctionHistory.Add)
--   sold, expired, outbid, won       from the game's own notification, the
--                                    one its chat line is written from
--                                    (AUCTION_HOUSE_SHOW_FORMATTED_
--                                    NOTIFICATION), anywhere in the world
--
-- The notification names the item and the auction, not the price. So the
-- character's own auctions are kept by their number each time the auction
-- house lists them, and a sale or an expiry looks its auction up there:
-- that gives the amount and the buyout. An auction sold to a bid is still
-- shown with its buyout; one that sold while the addon didn't know it
-- (posted with the addon off, sold while logged out) has no price. One
-- that sold before it was listed here is filled in afterwards (Complete).
--
--   ns.AuctionHistory.Add(kind, entry)   entry = { name, link, itemID,
--                                        count, total (copper, for all of
--                                        them; nil: not known) }
--   ns.AuctionHistory.Rows()             { time, kind, name, link, itemID,
--                                        count, total }, newest first
--   ns.AuctionHistory.OnChange(fn)

local KEPT = 200

local H = {}
ns.AuctionHistory = H

local listeners = {}

function H.OnChange(fn)
  table.insert(listeners, fn)
end

-- This character's part of the saved table.
local function Character()
  ns.db.auctionHistory = ns.db.auctionHistory or {}
  local key = ("%s-%s"):format(ns.UnitFullName("player") or "?", GetRealmName() or "?")
  local data = ns.db.auctionHistory[key]
  if not data then
    data = { rows = {}, owned = {} }
    ns.db.auctionHistory[key] = data
  end
  data.rows, data.owned = data.rows or {}, data.owned or {}
  return data
end

function H.Rows()
  return ns.db and Character().rows or {}
end

local function ItemID(text)
  return text and tonumber(text:match("item:(%d+)")) or nil
end

-- A link's plain name; other text as it is.
local function PlainName(text)
  return text and (text:match("%[(.-)%]") or text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) or "?"
end

function H.Add(kind, entry)
  if not ns.db then
    return
  end
  local link = entry.link or (entry.name and entry.name:find("|Hitem:") and entry.name) or nil
  local rows = Character().rows
  table.insert(rows, 1, {
    time = time(),
    kind = kind,
    name = PlainName(entry.name or link),
    link = link,
    itemID = entry.itemID or ItemID(link),
    count = entry.count or 1,
    total = entry.total and entry.total > 0 and entry.total or nil,
    auctionID = entry.auctionID, -- only on a line still to be filled in (Complete)
  })
  while #rows > KEPT do
    table.remove(rows)
  end
  for _, fn in ipairs(listeners) do
    fn()
  end
end

---------------------------------------------------------------------------
-- The character's auctions, by their number
---------------------------------------------------------------------------

-- What is up now replaces what was kept: { [auctionID] = { name, link,
-- itemID, count, total } }, from the auction house addon each time the
-- character's auctions are all listed (its AuctionOwn.lua).
function H.Keep(kept)
  if ns.db then
    Character().owned = kept
    H.Complete()
  end
end

-- A sale or an expiry can come before the auction was ever listed here:
-- one posted and sold within seconds (2026-11-26: Jade, sold 2 s after it
-- went up), its line then has a name and nothing else. Such lines are
-- filled in afterwards: from the auction itself once the auction house
-- lists it (a sold auction stays in the list until its money is taken),
-- or else from the line that says it was posted, the nearest one before
-- it with the same name.
function H.Complete()
  local data = Character()
  local rows, changed = data.rows, false
  for index, row in ipairs(rows) do
    if (row.kind == "sold" or row.kind == "expired") and not row.itemID then
      local from = row.auctionID and data.owned[row.auctionID]
      if not from then
        for older = index + 1, #rows do
          local other = rows[older]
          if other.kind == "posted" and other.name == row.name then
            from = other
            break
          end
        end
      end
      if from then
        row.itemID, row.link, row.count = from.itemID, from.link, from.count or row.count
        row.total = row.kind == "sold" and from.total or nil
        row.auctionID = nil
        changed = true
      end
    end
  end
  if changed then
    for _, fn in ipairs(listeners) do
      fn()
    end
  end
end

---------------------------------------------------------------------------
-- The game's notifications
---------------------------------------------------------------------------

local lastBought = 0 -- when a page last wrote down a purchase

ns.On("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(_, notification, text, auctionID)
  local kinds = Enum.AuctionHouseNotification
  if not kinds or not ns.db or not ns.AuctionAddonEnabled() then
    return
  end
  local kind = (notification == kinds.AuctionSold and "sold") or (notification == kinds.AuctionExpired and "expired")
    or (notification == kinds.AuctionOutbid and "outbid") or (notification == kinds.AuctionWon and "won") or nil
  if not kind then
    return
  end
  -- A buyout made here is written down by its page; the game then says
  -- "won" for the same thing.
  if kind == "won" and GetTime() - lastBought < 5 then
    return
  end
  local owned = Character().owned
  local known = (kind == "sold" or kind == "expired") and auctionID and owned[auctionID] or nil
  if known then
    owned[auctionID] = nil
    H.Add(kind, { name = known.name or text, link = known.link, itemID = known.itemID, count = known.count,
      total = kind == "sold" and known.total or nil })
  else
    H.Add(kind, { name = text, auctionID = (kind == "sold" or kind == "expired") and auctionID or nil })
    H.Complete() -- (from the line that says it was posted, if there is one)
  end
end)

-- For the pages: a purchase, so the game's "won" for it is not a second line.
function H.Bought(entry)
  lastBought = GetTime()
  H.Add("bought", entry)
end

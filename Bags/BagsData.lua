if select(2, ...).inactive then return end
local _, ns = ...

-- The player's own marks on items (docs/bags-window-plan.md, step 4):
--   junk  an item marked as junk is sold with the gray items by Vendor.lua,
--         carries the junk coin (BagsLook.lua) and sorts into Junk in the
--         Categories layout. By item, for every character.
--   lock  a locked item is never sold by Vendor.lua and can't be marked
--         junk. By item, per character (one character's keepsake is
--         another's vendor trash). The menu only offers it on what
--         Vendor.lua would sell by itself, the gray items.
-- Set from the bags' R3 menu (BagsMenu.lua). The lock does not stop the
-- game's own Square from selling an item at a vendor: that press is the
-- game's.

local Data = {}
ns.BagsData = Data

local function Junk()
  ns.db.bagJunk = ns.db.bagJunk or {}
  return ns.db.bagJunk
end

local characterKey
local function Locks()
  ns.db.bagLocks = ns.db.bagLocks or {}
  if not characterKey then
    characterKey = ("%s-%s"):format(ns.UnitFullName("player") or UnitName("player") or "?", GetRealmName() or "?")
  end
  ns.db.bagLocks[characterKey] = ns.db.bagLocks[characterKey] or {}
  return ns.db.bagLocks[characterKey]
end

local function Usable(itemID)
  return ns.db ~= nil and type(itemID) == "number"
end

function Data.IsJunk(itemID)
  return Usable(itemID) and Junk()[itemID] == true
end

function Data.IsLocked(itemID)
  return Usable(itemID) and Locks()[itemID] == true
end

local function Changed()
  if ns.BagsLayout and ns.BagsLayout.Apply then
    ns.BagsLayout.Apply() -- a marked item changes its section and its marks
  end
end

-- False when the item is locked.
function Data.SetJunk(itemID, on)
  if not Usable(itemID) or (on and Data.IsLocked(itemID)) then
    return false
  end
  Junk()[itemID] = on and true or nil
  Changed()
  return true
end

-- Locking takes the junk mark off.
function Data.SetLocked(itemID, on)
  if not Usable(itemID) then
    return false
  end
  Locks()[itemID] = on and true or nil
  if on then
    Junk()[itemID] = nil
  end
  Changed()
  return true
end

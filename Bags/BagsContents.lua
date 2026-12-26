if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- Remembered contents (docs/bags-window-plan.md, step 7): what every
-- character of yours carries and has in the bank, saved so it can be looked
-- up from anywhere and from your other characters.
--
--   * The bags are saved after every change (a moment later, and after a
--     fight when one is on), the bank whenever it is open and changes.
--   * Kept per realm and character in the saved variables: every bag and
--     bank bag with its slots as they are (item, count, quality, link).
--   * Item tooltips get one line with the counts: "Bags 12  Bank 40
--     Name 5". Only when the bank or another character has the item, and
--     only for characters on the realm you are on: those are the ones you
--     can send it between.
--
-- Everything here only reads the game (C_Container) and writes our own
-- saved variables. The tooltip line is added the game's own way for
-- addons (TooltipDataProcessor.AddTooltipPostCall).
--
--   ns.BagsContents.Characters()        this realm's, the one you play first
--   ns.BagsContents.Counts(itemID)      bags, bank, { { name, class, count } }
--   ns.BagsContents.Forget(name)        another character's, gone for good
--   ns.BagsContents.OnChanged(fn)

local Contents = {}
ns.BagsContents = Contents

local SAVE_AFTER = 0.5 -- seconds after the last change

local realm, name
local listeners = {}

local VERSION = 3 -- of a character's saved contents
local OLDEST = 2 -- still read (the same slots, saved under the first name alone); older ones are dropped

-- The realm's name, once the game knows it: early in a session (and for
-- some of them all the way) GetRealmName() is an empty text in Forever.
local function RealmName()
  if not realm then
    local now = GetRealmName()
    if type(now) == "string" and now ~= "" then
      realm = now
    end
  end
  return realm
end

local function Newer(a, b)
  return math.max(a.bagsSeen or 0, a.bankSeen or 0) > math.max(b.bagsSeen or 0, b.bankSeen or 0)
end

-- This realm's characters by name. What was saved while the realm had no
-- name yet moves over once it has one.
local function Realm()
  ns.db.bagContents = ns.db.bagContents or {}
  local store = ns.db.bagContents
  local key = RealmName() or ""
  store[key] = store[key] or {}
  local all = store[key]
  if key ~= "" and store[""] then
    for character, data in pairs(store[""]) do
      if type(data) == "table" and (type(all[character]) ~= "table" or Newer(data, all[character])) then
        all[character] = data
      end
    end
    store[""] = nil
  end
  for character, data in pairs(all) do
    if type(data) ~= "table" or type(data.v) ~= "number" or data.v < OLDEST then
      all[character] = nil
    end
  end
  return all
end

local function Me()
  name = name or ns.UnitFullName("player") or UnitName("player") or "?" -- first name and surname
  local all = Realm()
  -- Saved under the first name alone before: taken over, never dropped.
  local first = UnitName("player")
  if type(first) == "string" and first ~= name and all[first] then
    if not all[name] then
      all[name] = all[first]
    end
    all[first] = nil
  end
  if not all[name] then
    all[name] = { bags = {}, bank = {} }
  end
  local me = all[name]
  me.v = VERSION
  me.class = select(2, UnitClass("player")) or me.class
  me.faction = UnitFactionGroup("player") or me.faction
  return me
end

function Contents.OnChanged(fn)
  listeners[#listeners + 1] = fn
end

local totals = setmetatable({}, { __mode = "k" }) -- a character's data -> counts by item, until it changes

local function Notify()
  wipe(totals)
  for _, fn in ipairs(listeners) do
    fn()
  end
end

---------------------------------------------------------------------------
-- Saving
---------------------------------------------------------------------------

-- What is saved of a character, for the bags and for the bank alike: its
-- containers in order, each with its slots as they are.
--   { { bag = id, name = text, size = slots, slots = { [slot] = { id = item,
--       n = count, q = quality, link = link } } }, ... }

-- One container, or nil when something in it couldn't be read (a fight's
-- hidden values).
local function ReadBag(bag)
  local size = C_Container.GetContainerNumSlots(bag) or 0
  if ns.IsSecret(size) or type(size) ~= "number" then
    return nil
  end
  local bagName = C_Container.GetBagName and C_Container.GetBagName(bag) or nil
  if ns.IsSecret(bagName) or type(bagName) ~= "string" then
    bagName = nil
  end
  local saved = { bag = bag, name = bagName, size = size, slots = {} }
  for slot = 1, size do
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then
      local itemID, count, quality, link = info.itemID, info.stackCount, info.quality, info.hyperlink
      if ns.IsSecret(itemID) or ns.IsSecret(count) or type(itemID) ~= "number" then
        return nil
      end
      saved.slots[slot] = {
        id = itemID,
        n = tonumber(count) or 1,
        q = (not ns.IsSecret(quality) and type(quality) == "number") and quality or nil,
        link = (not ns.IsSecret(link) and type(link) == "string") and link or nil,
      }
    end
  end
  return saved
end

local function ReadBags(ids)
  local list = {}
  for _, bag in ipairs(ids) do
    local saved = ReadBag(bag)
    if not saved then
      return nil
    end
    if saved.size > 0 then
      list[#list + 1] = saved
    end
  end
  return list
end

local function SaveBags()
  if not ns.db or InCombatLockdown() then
    return
  end
  local ids = {}
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
    ids[#ids + 1] = bag
  end
  local list = ReadBags(ids)
  if list then
    local me = Me()
    me.bags, me.bagsSeen = list, time()
    Notify()
  end
end

local function SaveBank()
  if not ns.db or InCombatLockdown() or not (ns.BankIsOpen and ns.BankIsOpen() and ns.BankBagIDs) then
    return
  end
  local ids = ns.BankBagIDs()
  local list = ids and #ids > 0 and ReadBags(ids) or nil
  if list then
    local me = Me()
    me.bank, me.bankSeen = list, time()
    Notify()
  end
end

local pending = false
local function Save()
  pending = false
  SaveBags()
  SaveBank()
end

-- Many bag events come in a burst (a sort, a mailbox emptied): one save
-- after the last of them.
local function Changed()
  if pending then
    return
  end
  pending = true
  C_Timer.After(SAVE_AFTER, Save)
end

for _, event in ipairs({
  "BAG_UPDATE_DELAYED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED",
  "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED",
}) do
  if ns.IsEventValid(event) then
    ns.On(event, Changed)
  end
end

-- For the viewer and the tests: now, not a moment later.
function Contents.SaveNow()
  Save()
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------

-- Characters the addon knows of without having their bags: whoever has
-- wheel pages or item locks, saved as "Name-Realm". An addon can't ask the
-- game for the account's characters; it only knows those it ran on.
local function KnownNames()
  local known = {}
  local here = RealmName()
  local function Add(key)
    local who, where = tostring(key):match("^(.-)%-(.*)$")
    if who and who ~= "" and who ~= "?" and (where == "" or not here or where == here) then
      known[who] = true
    end
  end
  for key in pairs(ns.db.bagLocks or {}) do
    Add(key)
  end
  local wheel = ns.db.wheel
  for key in pairs(type(wheel) == "table" and type(wheel.characters) == "table" and wheel.characters or {}) do
    Add(key)
  end
  return known
end

local EMPTY = { bags = {}, bank = {} } -- a character known by name only

-- This realm's characters as { name, label, class, data, me, unseen }, the
-- one you play first, the others by name. name is what it is saved under,
-- label what to show (the full name where it is known). unseen: known by
-- name only, nothing remembered yet.
function Contents.Characters()
  local list = {}
  if not ns.db then
    return list
  end
  Me()
  local known = KnownNames()
  for character, data in pairs(Realm()) do
    local label = character
    for full in pairs(known) do
      if full == character then
        known[full] = nil
      elseif full:sub(1, #character + 1) == character .. " " then
        label, known[full] = full, nil -- saved under the first name alone
      end
    end
    list[#list + 1] = { name = character, label = label, class = data.class, data = data, me = character == name }
  end
  for full in pairs(known) do
    list[#list + 1] = { name = full, label = full, data = EMPTY, me = false, unseen = true }
  end
  table.sort(list, function(a, b)
    if a.me ~= b.me then
      return a.me
    end
    return a.label < b.label
  end)
  return list
end

-- A character's counts by item: { bags = { [item] = n }, bank = { ... } }.
local function Totals(data)
  local found = totals[data]
  if not found then
    found = { bags = {}, bank = {} }
    for place, counts in pairs(found) do
      for _, container in ipairs(data[place] or {}) do
        for _, item in pairs(container.slots or {}) do
          counts[item.id] = (counts[item.id] or 0) + (item.n or 1)
        end
      end
    end
    totals[data] = found
  end
  return found
end

-- How many of an item: in your bags, in your bank, and on your other
-- characters (bags and bank together) as { { name, class, count } }.
function Contents.Counts(itemID)
  local bags, bank, others = 0, 0, {}
  if not ns.db or type(itemID) ~= "number" then
    return bags, bank, others
  end
  for _, character in ipairs(Contents.Characters()) do
    local counts = Totals(character.data)
    local inBags, inBank = counts.bags[itemID] or 0, counts.bank[itemID] or 0
    if character.me then
      bags, bank = inBags, inBank
    elseif inBags + inBank > 0 then
      others[#others + 1] = { name = character.label, class = character.class, count = inBags + inBank }
    end
  end
  return bags, bank, others
end

-- Another character's contents, for good (a character that is gone).
-- Yours can't go: they would be back with the next change.
function Contents.Forget(character)
  local all = ns.db and Realm()
  if not all or character == name or not all[character] then
    return false
  end
  all[character] = nil
  Notify()
  return true
end

-- A character's name in its class colour.
function Contents.Colored(character, class)
  local colors = _G.RAID_CLASS_COLORS
  local color = class and colors and colors[class]
  if color and color.colorStr then
    return ("|c%s%s|r"):format(color.colorStr, character)
  end
  return character
end

---------------------------------------------------------------------------
-- The tooltip line
---------------------------------------------------------------------------

local function Enabled()
  return ns.db ~= nil and ns.db.bagTooltipCounts ~= false
end

-- The line for an item, or nil when only your bags hold it (or nothing).
function Contents.TooltipLine(itemID)
  local bags, bank, others = Contents.Counts(itemID)
  if bank == 0 and #others == 0 then
    return nil
  end
  local parts = {}
  if bags > 0 then
    parts[#parts + 1] = ("%s |cffffffff%d|r"):format(L["Bags"], bags)
  end
  if bank > 0 then
    parts[#parts + 1] = ("%s |cffffffff%d|r"):format(L["Bank"], bank)
  end
  for _, other in ipairs(others) do
    parts[#parts + 1] = ("%s |cffffffff%d|r"):format(Contents.Colored(other.name, other.class), other.count)
  end
  return table.concat(parts, "   ")
end

local function OnItemTooltip(tooltip, data)
  if not Enabled() or type(data) ~= "table" or not tooltip or not tooltip.AddLine then
    return
  end
  local itemID = data.id
  if ns.IsSecret(itemID) or type(itemID) ~= "number" then
    return
  end
  local line = Contents.TooltipLine(itemID)
  if line then
    tooltip:AddLine(line, 0.6, 0.6, 0.6)
  end
end

local Processor = _G.TooltipDataProcessor
if Processor and Processor.AddTooltipPostCall and Enum and Enum.TooltipDataType
  and Enum.TooltipDataType.Item then
  Processor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
    local ok, err = pcall(OnItemTooltip, tooltip, data)
    if not ok then
      ns.RecordError("item counts: " .. tostring(err))
    end
  end)
end

ns.RegisterSettingsSection(52.1, "", function(api)
  api.Checkbox(ns.db, "bagTooltipCounts", true, L["Item counts in tooltips"],
    L["An item's tooltip shows how many of it are in your bags, in your bank and on your other characters on this realm."])
end, "bags")

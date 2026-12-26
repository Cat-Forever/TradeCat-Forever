if select(2, ...).inactive then return end
local _, ns = ...

-- What our bags show on top of the game's own (docs/bags-window-plan.md,
-- "Marks" and "Header line").
--
-- The game's item buttons already draw the quality border, the "!" of an
-- item that starts a quest, the glow of a new item, counts and cooldowns.
-- Added here, with every layout of ours:
--   * the junk coin on gray items that sell, always (the game shows it only
--     at a vendor; there it is left to the game), and on what the player
--     marked as junk (BagsData.lua), at a vendor too
--   * a small lock in the bottom left corner of what the player locked
--   * a soft red glow round the edge of what your character can't use (a
--     red line in the item's tooltip: level, class, skill, already known).
--     It is the game's own bag glow, the one new items get, in red and
--     standing still; the icon itself stays as it is. It sits just inside
--     the slot's edge and is drawn over what is there, not added to it:
--     added to a blue quality border or a new item's glow it turned
--     purple (user, 2026-11-29).
--
-- All of it is textures on a plain frame of ours (not
-- a Button: the cursor never sees it), made at load. Nothing is written
-- onto the game's buttons; each mark is anchored to its slot.

local Layout = ns.BagsLayout
local bags = ContainerFrameCombinedBags
if not (Layout and bags) then
  return
end

local Look = { junk = 0, unusable = 0, locked = 0 } -- what shows now, for TestRun.lua
ns.BagsLook = Look

local JUNK_ATLAS = "bags-junkcoin"
local JUNK_SIZE = 16
local LOCK_SIZE = 13
local LOCK_ATLAS = "AdventureMapIcon-Lock" -- picked by eye from /tradecat icons lock (user, 2026-11-29)
local LOCK_TEXTURE = "Interface\\Buttons\\LockButton-Locked-Up" -- where that art is missing
local GLOW_ATLAS = "bags-glow-white" -- the new-item glow, coloured here
local GLOW_COLOR = { 1, 0.1, 0.1, 1 }
local GLOW_INSET = 2 -- inside the quality border, in the slot's units

-- One set of marks per window (the bags, the bank): a plain frame over its
-- slots and the textures drawn on it. Textures may be made at any time
-- (only frames make the cursor look at the window again), so the pools
-- grow as needed.
local function NewMarks(parent, level)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetAllPoints()
  holder:SetFrameLevel(parent:GetFrameLevel() + level)
  return { holder = holder, coins = {}, glows = {}, locks = {} }
end

local bagMarks = NewMarks(bags, 19) -- under the layout's headlines and counts

local function Lock(marks, index)
  local lock = marks.locks[index]
  if not lock then
    lock = marks.holder:CreateTexture(nil, "OVERLAY")
    if not pcall(lock.SetAtlas, lock, LOCK_ATLAS) then
      lock:SetTexture(LOCK_TEXTURE)
      lock:SetTexCoord(0.2, 0.8, 0.15, 0.85)
    end
    marks.locks[index] = lock
  end
  return lock
end

local function Coin(marks, index)
  local coin = marks.coins[index]
  if not coin then
    coin = marks.holder:CreateTexture(nil, "OVERLAY")
    if not pcall(coin.SetAtlas, coin, JUNK_ATLAS) then
      coin:SetTexture("Interface\\MoneyFrame\\UI-CopperIcon")
    end
    marks.coins[index] = coin
  end
  return coin
end

local function Glow(marks, index)
  local glow = marks.glows[index]
  if not glow then
    glow = marks.holder:CreateTexture(nil, "OVERLAY")
    if pcall(glow.SetAtlas, glow, GLOW_ATLAS) then
      glow:SetBlendMode("BLEND") -- "ADD" mixes with the colours under it
      glow:SetVertexColor(unpack(GLOW_COLOR))
    else
      glow:SetColorTexture(1, 0.12, 0.12, 0.18) -- no such art: a faint wash
    end
    marks.glows[index] = glow
  end
  return glow
end

---------------------------------------------------------------------------
-- What an item is
---------------------------------------------------------------------------

-- By item link: whether the tooltip has a red line below the name. Asked
-- once per link; forgotten when what you can use may have changed.
local unusable = {}

local function IsRed(color)
  return color ~= nil and color.r ~= nil and color.r > 0.9 and color.g < 0.3 and color.b < 0.3
end

local function Unusable(bag, slot, link)
  if not link or not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then
    return false
  end
  local known = unusable[link]
  if known ~= nil then
    return known
  end
  local ok, data = pcall(C_TooltipInfo.GetBagItem, bag, slot)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
    return false -- not there yet: asked again on the next pass
  end
  local red = false
  for index, line in ipairs(data.lines) do
    if index > 1 and ((line.leftText and IsRed(line.leftColor)) or (line.rightText and IsRed(line.rightColor))) then
      red = true
      break
    end
  end
  unusable[link] = red
  return red
end

local function Forget()
  wipe(unusable)
  if ns.UpdateBagMarks then
    ns.UpdateBagMarks()
  end
end
ns.On("PLAYER_LEVEL_UP", Forget)
ns.On("SKILL_LINES_CHANGED", Forget)
ns.On("LEARNED_SPELL_IN_TAB", Forget)

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function HideMarks(marks)
  for _, pool in ipairs({ marks.coins, marks.glows, marks.locks }) do
    for _, texture in ipairs(pool) do
      texture:Hide()
    end
  end
end

-- Draws the marks for a list of { button, bag, slot } at the slots' scale.
-- coinOnGray: whether gray items get our coin (not where the game draws
-- its own). Returns how many coins, glows and locks show.
local function Draw(marks, list, scale, coinOnGray)
  local coinIndex, glowIndex, lockIndex = 0, 0, 0
  local data = ns.BagsData
  for _, entry in ipairs(list) do
    local button, bag, slot = entry[1], entry[2], entry[3]
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then
      -- Gray: ours away from a vendor, the game's own at one. Marked
      -- by the player: always ours, the game doesn't know of it.
      local gray = info.quality == 0
      local marked = not gray and data ~= nil and data.IsJunk(info.itemID)
      if not info.hasNoValue and ((gray and coinOnGray) or marked) then
        coinIndex = coinIndex + 1
        local coin = Coin(marks, coinIndex)
        coin:ClearAllPoints()
        coin:SetSize(JUNK_SIZE * scale, JUNK_SIZE * scale)
        coin:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
        coin:Show()
      end
      if data ~= nil and data.IsLocked(info.itemID) then
        lockIndex = lockIndex + 1
        local lock = Lock(marks, lockIndex)
        lock:ClearAllPoints()
        lock:SetSize(LOCK_SIZE * scale, LOCK_SIZE * scale)
        lock:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 1, 1)
        lock:Show()
      end
      if Unusable(bag, slot, info.hyperlink) then
        glowIndex = glowIndex + 1
        local glow = Glow(marks, glowIndex)
        glow:ClearAllPoints()
        glow:SetPoint("TOPLEFT", button, "TOPLEFT", GLOW_INSET * scale, -GLOW_INSET * scale)
        glow:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -GLOW_INSET * scale, GLOW_INSET * scale)
        glow:Show()
      end
    end
  end
  for index = coinIndex + 1, #marks.coins do
    marks.coins[index]:Hide()
  end
  for index = glowIndex + 1, #marks.glows do
    marks.glows[index]:Hide()
  end
  for index = lockIndex + 1, #marks.locks do
    marks.locks[index]:Hide()
  end
  return coinIndex, glowIndex, lockIndex
end

local function HideAll()
  if ns.AuctionShade then ns.AuctionShade.Clear() end
  HideMarks(bagMarks)
  Look.junk, Look.unusable, Look.locked = 0, 0, 0
end

local function Update()
  if not (Layout.Usable() and bags:IsShown()) then
    HideAll()
    return
  end
  -- A layout of ours: its rows. The game's own: every slot where it is.
  local ours = Layout.Active()
  local list = {}
  if ours then
    if #Layout.rows == 0 then
      HideAll()
      return
    end
    for _, row in ipairs(Layout.rows) do
      for column, button in ipairs(row.buttons) do
        if row.real[column] then
          list[#list + 1] = { button, button:GetBagID(), button:GetID() }
        end
      end
    end
  else
    for _, button in bags:EnumerateValidItems() do
      list[#list + 1] = { button, button:GetBagID(), button:GetID() }
    end
  end
  if ns.AuctionShade then ns.AuctionShade.Draw(list) end
  local merchant = _G.MerchantFrame
  local atVendor = merchant ~= nil and merchant:IsShown() -- the game's own coin shows there
  Look.junk, Look.unusable, Look.locked = Draw(bagMarks, list, ours and Layout.slotScale or 1, not atVendor)
end

---------------------------------------------------------------------------
-- The bank's slots: the same marks
---------------------------------------------------------------------------

local bankPanel = _G.BankPanel
local bankMarks = bankPanel and NewMarks(bankPanel, 19) or nil
Look.bank = { junk = 0, unusable = 0, locked = 0 }

local function UpdateBank()
  if not bankMarks then
    return
  end
  local bank = Look.bank
  if not (Layout.Usable() and bankPanel:IsVisible() and bankPanel.EnumerateValidItems) then
    HideMarks(bankMarks)
    bank.junk, bank.unusable, bank.locked = 0, 0, 0
    return
  end
  local list, scale = {}, 1
  for button in bankPanel:EnumerateValidItems() do
    if button.GetBankTabID and button.GetContainerSlotID and button:IsShown() then
      list[#list + 1] = { button, button:GetBankTabID(), button:GetContainerSlotID() }
      scale = button:GetScale()
    end
  end
  bank.junk, bank.unusable, bank.locked = Draw(bankMarks, list, scale, true)
end

function ns.UpdateBankMarks()
  local ok, err = pcall(UpdateBank)
  if not ok then
    ns.RecordError("bank marks: " .. tostring(err))
  end
end

if bankPanel then
  -- After the game placed or refreshed the bank's slots (post-hooks).
  for _, method in ipairs({ "GenerateItemSlotsForSelectedTab", "RefreshAllItemsForSelectedTab" }) do
    if bankPanel[method] then
      hooksecurefunc(bankPanel, method, function()
        -- A frame later: BankLayout.lua's hook moves the slots first.
        C_Timer.After(0, ns.UpdateBankMarks)
      end)
    end
  end
  bankPanel:HookScript("OnHide", ns.UpdateBankMarks)
end

-- From BagsLayout.lua, after every layout and when it stops.
function ns.UpdateBagMarks()
  local ok, err = pcall(Update)
  if not ok then
    ns.RecordError("bag marks: " .. tostring(err))
  end
  if bankMarks and bankPanel:IsVisible() then
    ns.UpdateBankMarks() -- a mark set or taken shows in both windows
  end
end

-- A vendor opening or closing changes who draws the junk coin.
ns.On("MERCHANT_SHOW", ns.UpdateBagMarks)
ns.On("MERCHANT_CLOSED", ns.UpdateBagMarks)
bags:HookScript("OnHide", HideAll)

if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- At a vendor: sell the gray items and repair, by themselves, with one chat
-- line saying what it brought and cost. Every controller addon for Forever
-- has this, and with a controller the merchant window's repair and sell
-- buttons are a long way from the items.
--
-- Only the game's own merchant functions, out of combat, one sale at a time
-- (the server takes them in turn, like Blizzard's own Sell All Junk). Items
-- in a bag the player excluded from junk selling (bag menu) are left alone.

local DEFAULTS = { sellJunk = false, repair = false, guildRepair = false }
local SELL_GAP = 0.15 -- seconds between sales
local POOR = Enum and Enum.ItemQuality and Enum.ItemQuality.Poor or 0

local function Options()
  return ns.db and ns.db.vendor
end

local atMerchant = false
local visit = 0
local selling = false

local function Money(amount)
  if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then
    return C_CurrencyInfo.GetCoinTextureString(amount)
  end
  return GetCoinTextureString and GetCoinTextureString(amount) or tostring(amount)
end

local function BagExcluded(bag)
  local ok, excluded = pcall(function()
    if bag == 0 then
      return C_Container.GetBackpackSellJunkDisabled and C_Container.GetBackpackSellJunkDisabled()
    end
    local flag = Enum.BagSlotFlags and Enum.BagSlotFlags.ExcludeJunkSell
    return flag and C_Container.GetBagSlotFlag(bag, flag)
  end)
  return ok and excluded or false
end

local function SellPrice(info)
  local price = select(11, C_Item.GetItemInfo(info.hyperlink or info.itemID))
  return (price or 0) * (info.stackCount or 1)
end

-- What a vendor buys of the gray items and of those the player marked as
-- junk, without the ones locked (BagsData.lua): { bag, slot, link, value }.
local function Junk()
  local list = {}
  local data = ns.BagsData
  ns.EachBagItem(function(bag, slot, info)
    local marked = data ~= nil and data.IsJunk(info.itemID)
    local kept = data ~= nil and data.IsLocked(info.itemID)
    if not ns.IsSecret(info.quality) and (info.quality == POOR or marked) and not kept
      and not info.hasNoValue and not info.isLocked and not BagExcluded(bag) then
      table.insert(list, { bag = bag, slot = slot, link = info.hyperlink, value = SellPrice(info) })
    end
  end)
  return list
end

local function Repair()
  if not (CanMerchantRepair and CanMerchantRepair()) then
    return
  end
  local cost, canRepair = GetRepairAllCost()
  if not canRepair or not cost or cost <= 0 then
    return
  end
  local guild = Options().guildRepair and CanGuildBankRepair and CanGuildBankRepair()
  if guild then
    local allowed = GetGuildBankWithdrawMoney and GetGuildBankWithdrawMoney() or 0
    local bank = GetGuildBankMoney and GetGuildBankMoney() or 0
    guild = (allowed == -1 and bank or math.min(allowed, bank)) >= cost
  end
  if guild then
    RepairAllItems(true)
    ns.Print(L["Repaired with guild funds for %s."]:format(Money(cost)))
  elseif GetMoney() >= cost then
    RepairAllItems()
    ns.Print(L["Repaired for %s."]:format(Money(cost)))
  else
    ns.Print(L["Not enough money to repair (%s)."]:format(Money(cost)))
  end
end

local function SellJunk(onDone)
  local list = Junk()
  if #list == 0 or selling then
    if onDone then
      onDone()
    end
    return
  end
  selling = true
  local i, sold, total = 0, 0, 0
  local token = visit
  local function Step()
    if token ~= visit then return end
    i = i + 1
    local item = list[i]
    if not item or not atMerchant or InCombatLockdown() then
      selling = false
      if sold > 0 then
        if sold == 1 then
          ns.Print(L["Sold 1 junk item for %s."]:format(Money(total)))
        else
          ns.Print(L["Sold %d junk items for %s."]:format(sold, Money(total)))
        end
      end
      if onDone and atMerchant and not InCombatLockdown() then
        onDone()
      end
      return
    end
    -- Still that item there (nothing moved meanwhile).
    local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
    if info and item.link and info.hyperlink == item.link and not info.isLocked and not BagExcluded(item.bag)
      and not (ns.BagsData and ns.BagsData.IsLocked(info.itemID)) and not info.hasNoValue
      and (info.quality == POOR or (ns.BagsData and ns.BagsData.IsJunk(info.itemID))) then
      C_Container.UseContainerItem(item.bag, item.slot)
      sold, total = sold + 1, total + (item.value > 0 and item.value or SellPrice(info))
    end
    C_Timer.After(SELL_GAP, Step)
  end
  Step()
end

local function RunAll()
  if InCombatLockdown() or not atMerchant then
    return
  end
  local options = Options()
  local function AfterSelling()
    if options.repair then
      Repair()
    end
  end
  if options.sellJunk then
    SellJunk(AfterSelling) -- the junk's money first: it can pay the repair
  else
    AfterSelling()
  end
end

-- From the wheel or /tradecat vendor: always both, whatever the automatic
-- settings say.
local function RunNow()
  if not atMerchant then
    ns.Print(L["No vendor open"] .. ".")
    return
  end
  SellJunk(Repair)
end

ns.On("MERCHANT_SHOW", function()
  atMerchant = true
  RunAll()
end)
ns.On("MERCHANT_CLOSED", function()
  atMerchant = false
  visit = visit + 1
  selling = false
end)

ns.OnInit(function()
  ns.db.vendor = ns.db.vendor or {}
  for key, value in pairs(DEFAULTS) do
    if ns.db.vendor[key] == nil then
      ns.db.vendor[key] = value
    end
  end
end)

ns.RegisterSettingsSection(60, L["Vendor"], function(api)
  local options = Options()
  api.Checkbox(options, "sellJunk", DEFAULTS.sellJunk, L["Sell gray items"],
    L["At a vendor, sell the gray (poor quality) items in your bags by themselves."])
  api.Checkbox(options, "repair", DEFAULTS.repair, L["Repair"],
    L["At a vendor who repairs, repair all your gear by itself."])
  api.Checkbox(options, "guildRepair", DEFAULTS.guildRepair, L["Repair with guild funds"],
    L["Use the guild bank for repairs when the guild allows it."])
end, "bags")


ns.RegisterCommand("vendor", "输入 vendor run 在当前商人处卖垃圾并修理", function(arg)
  if arg == "run" then RunNow() else ns.Print("手动出售垃圾并修理：/tcat vendor run。自动执行请在 /tcat 中设置。") end
end)

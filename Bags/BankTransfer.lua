if select(2, ...).inactive then return end
local _, ns = ...

-- Square moves the selected item between your bags and the bank while the
-- bank is open, the way Square sells at a vendor.
--
-- Blizzard's gamepad bags (ContainerFrame.lua, SetupGamepad) put "Sell" on
-- Square at a vendor; it right-clicks the selected slot. With the bank open
-- a right-click already moves the item, but Blizzard's Square actions there
-- only exist for items you can use, equip, read or open, so herbs, cloth
-- and the like can't be moved with the controller. The bank window has no
-- Square action at all.
--
-- While the bank is open, a frame with controller input enabled sees every
-- press first. It keeps Square when Blizzard's selection (SmartNavigation)
-- is on an item in your bags or in the bank, and passes every other press on
-- to the game's bindings (ns.PassButtonThrough), so navigation is unchanged.
-- The move itself is what a right-click does: C_Container.UseContainerItem.

local SQUARE = "PAD3"

local function Enabled()
  return ns.db and ns.db.bankTransfer ~= false
end

local function BankOpen()
  return BankFrame and BankFrame:IsShown()
end

-- The game can keep the last button selected while a wheel, a search
-- editor or the character has the input. It isn't a usable selection then.
local function CanSelectItem()
  return ns.UIFocused() and not (ns.AnyWheelShown and ns.AnyWheelShown())
    and not (ns.BagsSearchActive and ns.BagsSearchActive())
end

-- The bag item Blizzard's controller selection is on, if it can be moved
-- (nothing on the cursor, not locked): its button, bag and slot. Also for
-- MailAttach.lua.
function ns.SelectedBagItem()
  if not CanSelectItem() then
    return
  end
  local button = ns.NavButton()
  if not button or not button:IsVisible() or CursorHasItem() or not (button.GetBagID and button.GetID) then
    return
  end
  local bag, slot = button:GetBagID(), button:GetID()
  -- Backpack and bags only (the key ring is -2, bank bags are above).
  if type(bag) ~= "number" or bag < 0 or bag > (NUM_TOTAL_BAG_FRAMES or NUM_BAG_FRAMES or 4) or type(slot) ~= "number" then
    return
  end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  if not info or info.isLocked then
    return
  end
  return button, bag, slot
end

-- The same for an item in the bank window: its button, bank bag and slot.
-- Also for BagsMenu.lua.
function ns.SelectedBankItem()
  if not CanSelectItem() then
    return
  end
  local button = ns.NavButton()
  if not (button and button.GetBankTabID and button.GetContainerSlotID) then
    return
  end
  if not button:IsVisible() or CursorHasItem() then
    return
  end
  local bag, slot = button:GetBankTabID(), button:GetContainerSlotID()
  if type(bag) ~= "number" or type(slot) ~= "number" then
    return
  end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  if not info or info.isLocked then
    return
  end
  return button, bag, slot
end

-- The item Blizzard's controller selection is on, if it can be moved:
-- "bank" (bags to bank) or "bags" (bank to bags), then the bag and slot.
local function Movable()
  if not ns.UIFocused() then
    return
  end
  local _, bankBag, bankSlot = ns.SelectedBankItem()
  if bankBag then
    return "bags", bankBag, bankSlot
  end
  local _, bag, slot = ns.SelectedBagItem()
  if bag then
    return "bank", bag, slot
  end
end

local function Move(direction, bag, slot)
  if direction == "bags" then
    C_Container.UseContainerItem(bag, slot)
    return
  end
  -- Same as Blizzard's right-click in the bags (ContainerFrameItemButton_OnClick).
  local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
  if BankUtil_IsAccountBankDepositRefundable and BankUtil_IsAccountBankDepositRefundable(location) then
    StaticPopup_Show("ACCOUNT_BANK_DEPOSIT_NO_REFUND_CONFIRM", nil, nil, {
      itemToDeposit = Item:CreateFromItemGUID(C_Item.GetItemGUID(location)),
      targetItemLocation = nil,
    })
    return
  end
  local bankType = BankFrame.GetActiveBankType and BankFrame:GetActiveBankType() or nil
  C_Container.UseContainerItem(bag, slot, nil, bankType, false)
end

-- For BagsMenu.lua ("Move all to bank"): one bag slot into the bank shown.
function ns.BankDeposit(bag, slot)
  if BankOpen() and not InCombatLockdown() then
    Move("bank", bag, slot)
    return true
  end
  return false
end

function ns.BankIsOpen()
  return BankOpen() and true or false
end

-- Every item in the bank shown (all its bags, not only the page in view):
-- fn(bag, slot, info).
function ns.EachBankItem(fn)
  if not (BankOpen() and C_Bank and C_Bank.FetchPurchasedBankTabData) then
    return
  end
  local bankType = BankFrame.GetActiveBankType and BankFrame:GetActiveBankType()
  local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabData, bankType)
  if not ok or type(tabs) ~= "table" then
    return
  end
  for _, tab in ipairs(tabs) do
    local bag = tab.ID
    if type(bag) == "number" then
      for slot = 1, C_Container.GetContainerNumSlots(bag) do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then
          fn(bag, slot, info)
        end
      end
    end
  end
end

-- For BagsContents.lua: the bank's bags in the game's order, while it is open.
function ns.BankBagIDs()
  if not (BankOpen() and C_Bank and C_Bank.FetchPurchasedBankTabData) then
    return nil
  end
  local bankType = BankFrame.GetActiveBankType and BankFrame:GetActiveBankType()
  local ok, tabs = pcall(C_Bank.FetchPurchasedBankTabData, bankType)
  if not ok or type(tabs) ~= "table" then
    return nil
  end
  local ids = {}
  for _, tab in ipairs(tabs) do
    if type(tab.ID) == "number" then
      ids[#ids + 1] = tab.ID
    end
  end
  return ids
end

local function FreeBagSlots()
  local free = 0
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
    free = free + (C_Container.GetContainerNumFreeSlots(bag) or 0)
  end
  return free
end

-- For BagsMenu.lua ("Move all to the bags"): one bank slot into the bags.
-- False when the bags are full.
function ns.BankWithdraw(bag, slot)
  if not BankOpen() or InCombatLockdown() or FreeBagSlots() == 0 then
    return false
  end
  Move("bags", bag, slot)
  return true
end

---------------------------------------------------------------------------
-- Hint under the selected item: "[Square] To bank" / "[Square] To bags"
---------------------------------------------------------------------------

local hint = ns.CreateButtonHint("TOP", "BOTTOM", 0, -2)

local HINT_TEXTS = { bank = "To bank", bags = "To bags" }

local function UpdateHint()
  local direction = Enabled() and not InCombatLockdown() and Movable()
  local button = direction and ns.NavButton()
  if not button then
    hint:Hide()
    return
  end
  hint:ShowFor(button, SQUARE, ns.L[HINT_TEXTS[direction]])
end

---------------------------------------------------------------------------
-- Square catcher
---------------------------------------------------------------------------

local catcher = ns.CreateButtonCatcher(function(button)
  if button == SQUARE and Enabled() and not InCombatLockdown() then
    local direction, bag, slot = Movable()
    if direction then
      Move(direction, bag, slot)
      return true
    end
  end
  return false
end)

catcher:SetScript("OnUpdate", UpdateHint)

catcher:HookScript("OnHide", function()
  hint:Hide()
end)

local function Refresh()
  if BankOpen() and Enabled() and not InCombatLockdown() then
    catcher:Show()
  else
    catcher:Hide()
  end
end

if BankFrame then
  BankFrame:HookScript("OnShow", Refresh)
  BankFrame:HookScript("OnHide", Refresh)
end
ns.On("BANKFRAME_OPENED", Refresh)
ns.On("BANKFRAME_CLOSED", Refresh)
-- Can't pass presses on in combat (see ns.PassButtonThrough): step aside.
ns.On("PLAYER_REGEN_DISABLED", function()
  catcher:Hide()
end)
ns.On("PLAYER_REGEN_ENABLED", Refresh)

ns.RegisterCommand("bank", "Square moves the selected item between bags and bank while the bank is open (on|off)", function(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "off" then
    ns.db.bankTransfer = arg == "on"
    Refresh()
  end
  ns.Print(("Square bank transfer is %s. /tradecat bank on|off"):format(Enabled() and "on" or "off"))
end)

ns.RegisterSettingsSection(53, ns.L["Bank"], function(api)
  api.Checkbox(ns.db, "bankTransfer", true, ns.L["Square moves items at the bank"],
    ns.L["While the bank is open, Square moves the selected item from your bags to the bank or back."],
    Refresh)
end, "bags")

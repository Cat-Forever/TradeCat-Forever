if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The bags' extras with the controller, out of fights
-- (docs/bags-window-plan.md, "Controls" and "Square, by place").
--
--   L1 / R1   the cursor to the first slot of the previous / next section
--             (a bag in By bag, a category in Categories). In One bag, and
--             anywhere off the items, they stay the game's: previous / next
--             bag button.
--   Square    where the game has nothing or the wrong thing for it:
--               trade window open:   the item into the next free trade slot
--               our auction window:  the item into its Sell tab, picked
--             Everywhere else Square stays the game's (use, equip, open,
--             read, sell). The bank and the mailbox have their own files
--             (BankTransfer.lua, MailAttach.lua).
--
-- Tried and dropped (user, 2026-11-29): a hold on Square to sell green and
-- better items at a vendor, and a tap on R3 for the game's item comparison.
--
-- One catcher sees every press while the bags are open with a layout of
-- ours, keeps the ones above and passes every other on to the game
-- (ns.PassButtonThrough). A press can't be passed on in a fight, so the
-- catcher stands down when one starts: there every button is the game's.

local Layout = ns.BagsLayout
local bags = ContainerFrameCombinedBags
if not (Layout and bags) then
  return
end

local SQUARE, LEFT_SHOULDER, RIGHT_SHOULDER = "PAD3", "PADLSHOULDER", "PADRSHOULDER"

local function On(key)
  return ns.db ~= nil and ns.db[key] ~= false
end

local function Shown(frame)
  return frame ~= nil and frame.IsShown ~= nil and frame:IsShown()
end

local function Current()
  return ns.NavButton()
end

---------------------------------------------------------------------------
-- L1 / R1: sections
---------------------------------------------------------------------------

-- The first slot of the section before or after the cursor's, round the
-- ends. Nil where the press is the game's.
local function SectionTarget(step)
  if not On("bagJump") or not ns.UIFocused() then
    return
  end
  local sections, sectionOf = Layout.sections, Layout.sectionOf
  local current = Current()
  local index = current and sectionOf and sectionOf[current]
  if not index or not sections or #sections < 2 then
    return
  end
  local target = sections[(index - 1 + step) % #sections + 1]
  if target and target ~= current then
    return target
  end
end

local function Jump(step)
  local target = SectionTarget(step)
  if not target or not (ns.Nav() and SmartNavigation.SetTargetButtonForFrame) then
    return false
  end
  SmartNavigation:SetTargetButtonForFrame(bags, target)
  PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
  return true
end

---------------------------------------------------------------------------
-- Square, by place
---------------------------------------------------------------------------

local function AuctionOpen()
  return ns.AuctionSellFromBags ~= nil and Shown(_G.TradeCatAuctionWindow)
end

-- What Square does on the selected bag item here: "trade" or "auction",
-- then the bag and slot. Nil where Square is the game's.
local function Target()
  if ns.AnyWheelShown and ns.AnyWheelShown() then
    return -- a wheel over the bags owns the controller (and no hint under it)
  end
  local _, bag, slot = ns.SelectedBagItem()
  if not bag then
    return
  end
  if Shown(_G.TradeFrame) then
    return On("bagTradeSquare") and "trade" or nil, bag, slot
  end
  if AuctionOpen() then
    return On("bagAuctionSquare") and "auction" or nil, bag, slot
  end
end

local function Complain(text)
  UIErrorsFrame:AddMessage(text, 1, 0.1, 0.1)
end

-- What dragging does: pick the item up and drop it on the first free slot
-- of your side of the trade.
local function Trade(bag, slot)
  local free
  for index = 1, (_G.MAX_TRADABLE_ITEMS or 6) do
    if not GetTradePlayerItemInfo(index) then
      free = index
      break
    end
  end
  if not free then
    Complain(L["No free trade slot."])
    return
  end
  C_Container.PickupContainerItem(bag, slot)
  ClickTradeButton(free)
  if CursorHasItem() then
    ClearCursor() -- the game refused it (soulbound, a quest item): back in the bag
  end
end

local function Auction(bag, slot)
  local ok, picked = pcall(ns.AuctionSellFromBags, bag, slot)
  if not ok then
    ns.RecordError("bags to auction: " .. tostring(picked))
  elseif not picked then
    Complain(_G.ERR_AUCTION_BOUND_ITEM or L["This can't be sold at the auction house."])
  end
end

local hint = ns.CreateButtonHint("TOP", "BOTTOM", 0, -2)
local HINT_TEXTS = { trade = "Trade", auction = "Sell at auction" }

---------------------------------------------------------------------------
-- The catcher
---------------------------------------------------------------------------

local catcher = ns.CreateButtonCatcher(function(button)
  if InCombatLockdown() then
    return false
  end
  if button == LEFT_SHOULDER then
    return Jump(-1)
  elseif button == RIGHT_SHOULDER then
    return Jump(1)
  elseif button == SQUARE then
    local action, bag, slot = Target()
    if action == "trade" then
      Trade(bag, slot)
    elseif action == "auction" then
      Auction(bag, slot)
    else
      return false
    end
    return true
  end
  return false
end)

catcher:SetScript("OnUpdate", function()
  local action = Target()
  local button = action and Current()
  if button then
    hint:ShowFor(button, SQUARE, L[HINT_TEXTS[action]])
  else
    hint:Hide()
  end
end)

catcher:HookScript("OnHide", function()
  hint:Hide()
end)

local function Refresh()
  local want = bags:IsShown() and Layout.Usable() and not InCombatLockdown()
  if want ~= catcher:IsShown() then
    catcher:SetShown(want)
  end
end

bags:HookScript("OnShow", Refresh)
bags:HookScript("OnHide", Refresh)
-- A press can't be passed on in a fight (ns.PassButtonThrough): step aside.
ns.On("PLAYER_REGEN_DISABLED", function()
  catcher:Hide()
end)
ns.On("PLAYER_REGEN_ENABLED", Refresh)
ns.OnInit(Refresh)
-- "The game's own" turns the layout off and on while the bags are open.
ns.BagsInputRefresh = Refresh

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

ns.RegisterSettingsSection(51, L["Bag buttons"], function(api)
  api.Checkbox(ns.db, "bagJump", true, L["L1 / R1 jump between sections"],
    L["In the Categories and By bag layouts, L1 and R1 move the cursor to the first slot of the previous or next section. Off: they go to the bag buttons, as the game has it."],
    Refresh)
  api.Checkbox(ns.db, "bagTradeSquare", true, L["Square puts items into a trade"],
    L["With the trade window open, Square puts the selected bag item into the next free trade slot."],
    Refresh)
  api.Checkbox(ns.db, "bagAuctionSquare", true, L["Square picks items for the auction house"],
    L["With the auction house open, Square puts the selected bag item into the Sell tab."],
    Refresh)
end, "bags")

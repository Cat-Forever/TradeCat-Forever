if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The bags already bind View to BagItemSearchBox:SetFocus(). Pass it
-- through: calling SetFocus/ClearFocus ourselves would taint the controller
-- bindings installed by ContainerFrameCombinedBagsMixin:SetUpSearchGamepad.
-- The bank has a plain BankItemSearchBox without those bindings. Give it
-- the same shortcut. BagSearch_OnTextChanged keeps the two in sync.
-- The optional controller letter grid still writes to the bags as before.

local Layout = ns.BagsLayout
local Keyboard = ns.Keyboard
local bags = ContainerFrameCombinedBags
local box = BagItemSearchBox
if not (Layout and Keyboard and bags and box) then
  return
end

local OWNER = "bags"
local SEARCH_BUTTON = _G.GAMEPAD_MENU_LEFT or "PADBACK"
local COLUMN_TOP = 56 -- as BagsTweak.lua, where the bag column would start
local REPEAT_DELAY, REPEAT_RATE = 0.4, 0.08
local MOVES = { PADDUP = true, PADDDOWN = true, PADDLEFT = true, PADDRIGHT = true }
local KEPT = { PADDUP = true, PADDDOWN = true, PADDLEFT = true, PADDRIGHT = true,
  PAD1 = true, PAD2 = true, PAD3 = true, PAD4 = true }

local function Up()
  return Keyboard.Owner() == OWNER
end

local function BankBox()
  local bank = _G.BankFrame
  local search = _G.BankItemSearchBox or (bank and bank.BankItemSearchBox)
  if bank and bank:IsShown() and search and search:IsVisible() then
    return search
  end
end

-- SmartNavigation can still point at an item while editing. It must not
-- be transferred, mailed or listed when the player presses a search key.
function ns.BagsSearchActive()
  local bank = BankBox()
  return Keyboard.IsShown() or box:HasFocus() or (bank and bank:HasFocus())
end

local function Recents()
  ns.db.bagSearches = ns.db.bagSearches or {}
  return ns.db.bagSearches
end

local function SetBox(text)
  if box:GetText() ~= text then
    box:SetText(text)
  end
end

---------------------------------------------------------------------------
-- The cursor to the first item found
---------------------------------------------------------------------------

local function Found(button)
  if not (button.GetBagID and button.GetID) then
    return false
  end
  local info = C_Container.GetContainerItemInfo(button:GetBagID(), button:GetID())
  return info ~= nil and info.itemID ~= nil and not info.isFiltered
end

local function FirstFound()
  for _, row in ipairs(Layout.rows or {}) do
    for _, button in ipairs(row.buttons or {}) do
      local ok, found = pcall(Found, button)
      if ok and found then
        return button
      end
    end
  end
  if Layout.Active() then
    return
  end
  -- The game's own layout: no rows of ours. Top to bottom, left to right.
  local best, bestTop, bestLeft
  for _, button in bags:EnumerateValidItems() do
    local ok, found = pcall(Found, button)
    local top, left = button:GetTop(), button:GetLeft()
    if ok and found and top and left
      and (not best or top > bestTop + 1 or (math.abs(top - bestTop) <= 1 and left < bestLeft)) then
      best, bestTop, bestLeft = button, top, left
    end
  end
  return best
end

-- Not when the search was started with the cursor in the bank: it stays
-- there, among the bank's own finds.
local function CursorToFirst(fromBank)
  if fromBank then
    return
  end
  C_Timer.After(0.1, function()
    if InCombatLockdown() or not bags:IsShown() or not Layout.Usable() or box:GetText() == "" then
      return
    end
    if not (ns.UIFocused() and ns.Nav() and SmartNavigation.SetTargetButtonForFrame) then
      return
    end
    local button = FirstFound()
    if button then
      SmartNavigation:SetTargetButtonForFrame(bags, button)
    end
  end)
end

---------------------------------------------------------------------------
-- Optional controller letter grid
---------------------------------------------------------------------------

-- Where the options panel goes (BagsTweak.lua): left of the bag column,
-- top to top, as far from it as it is from the bags. The popup has the
-- bags' scale. The screen's edge holds it back where there is no room.
local BANK_FOOT = 120 -- the strip under the bank's slots (bank bags, money)

local function Place(popup)
  local room, gap = 0, 9
  if ns.BagColumnRoom then
    room, gap = ns.BagColumnRoom()
  end
  local column = _G.TradeCatBagBar
  local anchor = room > 0 and column and column:IsShown() and column or bags
  -- With the bank open the search goes for both windows, and the bank
  -- stands left of the bags: where the popup would lie over the bank's
  -- slots, it goes to the bank's foot instead, where no slots are (the
  -- screen's edge pushes it up as far as it must).
  local bank = _G.BankFrame
  if bank and bank:IsShown() and bank:GetRight() and anchor:GetLeft() then
    local left = anchor:GetLeft() * anchor:GetEffectiveScale() - (gap + popup:GetWidth()) * popup:GetEffectiveScale()
    if left < bank:GetRight() * bank:GetEffectiveScale() then
      popup:SetPoint("TOPLEFT", bank, "BOTTOMLEFT", 0, BANK_FOOT)
      return
    end
  end
  if anchor == bags then
    popup:SetPoint("TOPRIGHT", bags, "TOPLEFT", -gap, -COLUMN_TOP)
  else
    popup:SetPoint("TOPRIGHT", column, "TOPLEFT", -gap, 0)
  end
end

-- Away with the keyboard, the search as it stands.
local function Close()
  if Up() then
    Keyboard.Remember(strtrim(box:GetText() or ""), Recents())
    Keyboard.Hide()
  end
end

local function Open(fromBank)
  local tweak = _G.TradeCatBagsTweak
  if tweak and tweak:IsShown() then
    tweak:Hide() -- the same place, and one thing at a time takes the controller
  end
  local before = box:GetText() or ""
  local letters = box.GetMaxLetters and box:GetMaxLetters() or 0
  Keyboard.Show({
    owner = OWNER,
    over = bags,
    place = Place,
    dim = false,
    skin = "tooltip", -- the bag column's border, as the options panel
    text = before,
    maxLength = letters > 0 and letters or 15,
    recents = Recents(),
    onChange = SetBox,
    onSearch = function(text)
      SetBox(text)
      CursorToFirst(fromBank)
    end,
    onClose = function()
      SetBox(before)
    end,
  })
end

---------------------------------------------------------------------------
-- The presses
---------------------------------------------------------------------------

local repeatButton, repeatTimer

local function SearchPress(button)
  local bank = BankBox()
  if bank and bank:HasFocus() then
    if button == "PADLTRIGGER" or button == "PADRTRIGGER" then
      bank:ClearFocus()
      return false -- let the game switch windows
    elseif button == SEARCH_BUTTON or button == "PAD1" or button == "PAD2" then
      bank:ClearFocus()
      return true
    elseif button == "PAD3" then
      bank:SetText("")
      return true
    end
    return false
  end
  if button ~= SEARCH_BUTTON or box:HasFocus() or (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()) then
    return false
  end
  local fromBank = bank and ns.UIFocused(BankFrame)
  if ns.db.searchLetterKeys and bags:IsShown() and (fromBank or ns.UIFocused(bags)) then
    Open(fromBank)
    return Up()
  elseif fromBank then
    bank:SetFocus()
    return bank:HasFocus()
  end
  return false -- the bags' own binding focuses the search box
end

local catcher = ns.CreateButtonCatcher(function(button)
  if ns.CombatLocked() then
    return false
  end
  if not Up() then
    return SearchPress(button)
  end
  if button == SEARCH_BUTTON then
    Keyboard.Press("PAD3", false) -- the search button again: done
    return true
  end
  if not KEPT[button] then
    Close() -- any other button is the game's, and ends the typing
    return false
  end
  Keyboard.Press(button, false)
  if MOVES[button] and Up() then
    repeatButton, repeatTimer = button, REPEAT_DELAY
  end
  return true
end)

catcher:SetScript("OnUpdate", function(_, elapsed)
  if not repeatButton then
    return
  end
  if not Up() or ns.IsKeyHeld(repeatButton) == false then
    repeatButton = nil
    return
  end
  repeatTimer = repeatTimer - elapsed
  if repeatTimer <= 0 then
    repeatTimer = REPEAT_RATE
    Keyboard.Press(repeatButton, true)
  end
end)

catcher:HookScript("OnHide", function()
  repeatButton = nil
end)

local function Refresh()
  local want = Layout.Usable() and not ns.CombatLocked()
    and ((ns.db.searchLetterKeys and bags:IsShown()) or ns.BankIsOpen())
  if not want or not bags:IsShown() or not ns.db.searchLetterKeys then
    Close()
  end
  if want ~= catcher:IsShown() then
    catcher:SetShown(want)
  end
end

bags:HookScript("OnShow", Refresh)
bags:HookScript("OnHide", Refresh)
if BankFrame then
  BankFrame:HookScript("OnShow", Refresh)
  BankFrame:HookScript("OnHide", Refresh)
end
ns.On("BANKFRAME_OPENED", Refresh)
ns.On("BANKFRAME_CLOSED", Refresh)
-- A press can't be passed on in a fight: the search is the game's alone there.
ns.On("PLAYER_REGEN_DISABLED", function()
  Close()
  catcher:Hide()
end)
ns.On("PLAYER_REGEN_ENABLED", Refresh)
ns.OnInit(Refresh)
ns.BagsSearchRefresh = Refresh -- the layout went on or off

-- A click into the box: a real keyboard types there, ours steps aside.
-- (A post-hook that only hides our own popup.)
box:HookScript("OnEditFocusGained", Close)

function ns.BagsSearchKeyboardShown()
  return Up()
end

ns.RegisterSettingsSection(51.3, "", function(api)
  api.Checkbox(ns.db, "searchLetterKeys", Keyboard.DEFAULT_LETTER_KEYS, L["Show controller letter keys for searches"],
    L["Show a letter grid for bags, bank, character inventory and auction searches. Turn it off to type directly with your input method."], Refresh)
end, "bags")

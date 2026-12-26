if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- Searching the bags without a keyboard (docs/bags-window-plan.md, step 5).
--
-- The game has the search box and a button that puts the cursor into it
-- (GAMEPAD_MENU_LEFT, the touchpad / View button), but from there it wants a
-- real keyboard. Out of fights we take that press instead: our on-screen
-- keyboard (Keyboard.lua) stands beside the bags and writes into the box,
-- so the bags dim as you type. Square (or Cross on a last search, or the
-- search button again) ends it and puts the cursor on the first item
-- found; Circle ends it with the search as it was.
--
-- One search for bags and bank: the game keeps its search boxes in step
-- (BagSearch_OnTextChanged copies the text to the bank's box) and its
-- search is one for every container, so what is typed here dims the open
-- bank too. The search button opens the keyboard with the cursor in either
-- window.
--
-- The box never gets the focus from us, and we never take it away. Tried
-- first (2026-11-30): letting the game focus the box and calling
-- ClearFocus when done. The box's focus scripts switch the game's button
-- sets, and run from our code that left them tainted: the game's
-- SetPreferredGamepadInteractTarget() was blocked afterwards. Setting the
-- box's text is a plain widget call whose script only searches.
--
-- A click into the box with a mouse is the game's as ever (and closes our
-- keyboard); in a fight the search button is the game's too.
--
-- Quick filters (Usable, Junk, New) were offered and not wanted (user,
-- 2026-11-29).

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

local function On()
  return ns.db ~= nil and ns.db.bagKeyboard ~= false
end

local function Up()
  return Keyboard.Owner() == OWNER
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
-- The presses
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
  popup:SetClampedToScreen(true)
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

local function CanOpen()
  return On() and not InCombatLockdown() and bags:IsShown() and Layout.Usable()
    and ns.GamepadUI ~= nil and ns.GamepadUI() and ns.UIFocused()
    and not (box.HasFocus and box:HasFocus())
end

local function Open()
  local tweak = _G.TradeCatBagsTweak
  if tweak and tweak:IsShown() then
    tweak:Hide() -- the same place, and one thing at a time takes the controller
  end
  local before = box:GetText() or ""
  local current = ns.NavButton()
  local fromBank = current ~= nil and current.GetBankTabID ~= nil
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

local catcher = ns.CreateButtonCatcher(function(button)
  if InCombatLockdown() then
    return false
  end
  if not Up() then
    if button == SEARCH_BUTTON and CanOpen() then
      Open()
      return Up()
    end
    return false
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
  local want = bags:IsShown() and Layout.Usable() and not InCombatLockdown()
  if not want then
    Close()
  end
  if want ~= catcher:IsShown() then
    catcher:SetShown(want)
  end
end

bags:HookScript("OnShow", Refresh)
bags:HookScript("OnHide", Refresh)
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
  api.Checkbox(ns.db, "bagKeyboard", true, L["On-screen keyboard for the bag search"],
    L["When the cursor goes into the bags' search box, a keyboard for the controller opens beside the bags, with your last searches. The bags filter as you type."])
end, "bags")

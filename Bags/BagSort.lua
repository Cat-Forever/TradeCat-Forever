if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- A "Clean Up Bags" button on the bags that the controller cursor can reach,
-- like the one the bank window has.
--
-- With the gamepad UI on, Blizzard hides the bags' sort button
-- (BagItemAutoSortButton, ContainerFrameMixin:UpdateSearchBox) and stretches
-- the search box over its place; cleaning up is only in the portrait menu.
-- This puts our own button back, with the same art, in the header left of
-- the search box: right next to BagBar.lua's fold button, or in its place
-- when that is off. The search box starts further right to make room.
--
-- Holding R3 anywhere in the bags cleans up too, without going to the
-- button. Blizzard's bag footer has no binding on R3, and its own Square and
-- Triangle actions run on the press (PromptedBinding.lua, ANY_DOWN), so a
-- hold on those would first sell, use or open the menu, and an addon can't
-- run them later on a short tap: using an item is protected.
--
-- The same hold in the bank window cleans up the bank tab shown (Character
-- or Warband), what the bank's own Clean Up button right of its search box
-- does (BankAutoSortButtonMixin:AutoSortBank), minus its confirmation popup:
-- the half-second hold is the confirmation. That button gets the same R3
-- badge, on a frame of ours drawn over it (not a child: see below).
--
-- The button is NOT a child of the bags: Blizzard's controller cursor builds
-- the bags' item grid from every button inside the bag window, and reading
-- an addon button's fields there taints the navigation code, which then
-- refuses to move (the D-pad stopped working in the bags). So the button
-- lives on UIParent, drawn over the bags, and is reached only through jump
-- overrides (Blizzard reaches the portrait button the same way): Up from the
-- item under the button goes to it, Down from the button goes back, Left
-- goes to BagBar.lua's fold button (or to the portrait when that's off).
-- Overrides may be set by addons out of combat.

-- As big as BagBar.lua's fold button and placed from where that one sits
-- (ns.BagHeader): right of the portrait, 34 down, 4 between buttons.
local HEADER = ns.BagHeader
local BUTTON_WIDTH, BUTTON_HEIGHT = HEADER.width, HEADER.height
local HEADER_LEFT, HEADER_TOP, HEADER_SPACING = HEADER.left, HEADER.top, HEADER.spacing

local GamepadUI = ns.GamepadUI

local bags = ContainerFrameCombinedBags
if not bags then
  return
end

local button = CreateFrame("Button", "TradeCatBagSortButton", UIParent)
button:SetSize(BUTTON_WIDTH, BUTTON_HEIGHT)
button:SetNormalAtlas("bags-button-autosort-up")
button:SetPushedAtlas("bags-button-autosort-down")
button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
button:GetHighlightTexture():SetSize(24, 23)
button:GetHighlightTexture():ClearAllPoints()
button:GetHighlightTexture():SetPoint("CENTER")
button:Hide()

local HOLD_KEY = "PADRSTICK"
local HOLD_TIME = 0.5 -- Blizzard's hold actions use the same

local function HoldEnabled()
  return ns.db and ns.db.bagSortHold ~= false
end

local function Sort()
  PlaySound(SOUNDKIT.UI_BAG_SORTING_01)
  C_Container.SortBags()
end

local bank = BankFrame
local bankButton = bank and bank.BankPanel and bank.BankPanel.AutoSortButton

local function BankShown()
  return bank ~= nil and bank:IsShown()
end

-- Whether a bank hold can do anything: the bank tab shown has bought tabs
-- to sort, as Blizzard's button checks.
local function BankSortable()
  if not (BankShown() and C_Container.SortBank and C_Bank and C_Bank.FetchNumPurchasedBankTabs) then
    return false
  end
  local bankType = bank.GetActiveBankType and bank:GetActiveBankType()
  return bankType ~= nil and (C_Bank.FetchNumPurchasedBankTabs(bankType) or 0) > 0, bankType
end

local function SortBank()
  local sortable, bankType = BankSortable()
  if sortable then
    PlaySound(SOUNDKIT.UI_BAG_SORTING_01)
    C_Container.SortBank(bankType)
  end
end

button:SetScript("OnClick", Sort)

button:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip_SetTitle(GameTooltip, BAG_CLEANUP_BAGS, HIGHLIGHT_FONT_COLOR)
  GameTooltip_AddNormalLine(GameTooltip, BAG_CLEANUP_BAGS_DESCRIPTION)
  if HoldEnabled() then
    GameTooltip_AddHighlightLine(GameTooltip, ns.L["Hold %s anywhere in the bags to clean up."]:format(ns.KeyGlyph(HOLD_KEY, 28)))
  end
  GameTooltip:Show()
end)
button:SetScript("OnLeave", GameTooltip_Hide)

---------------------------------------------------------------------------
-- Cross on the button, R3 held anywhere in the bags
---------------------------------------------------------------------------

-- Blizzard's bag footer binds Cross to its own "Select", which only works on
-- items and bags: on this button it shows greyed out and eats the press.
-- While the bags are open, a frame with controller input enabled sees
-- presses first. It keeps Cross while the cursor is on the button, and R3
-- while the cursor is anywhere in the bags, and passes everything else on to
-- the game's bindings, like BankTransfer.lua does with Square.

local CROSS = "PAD1"

local function Selected()
  return ns.UIFocused() and ns.NavButton() == button
end

-- Which window the controller cursor is in: "bags" (an item, a bag button
-- or one of our two header buttons) or "bank" (anything in the bank
-- window). With the cursor in another window (the character window resets
-- its model on R3) the press is not ours.
local function CursorWindow()
  -- The cursor's last button stays selected when the focus leaves the
  -- windows (ns.UIFocused).
  if not ns.UIFocused() then
    return
  end
  local current = ns.NavButton()
  if not current or not current.IsVisible or not current:IsVisible() then
    return
  end
  if ns.AnyWheelShown and ns.AnyWheelShown() then
    return
  end
  if current == button or (ns.BagFoldButton and current == ns.BagFoldButton())
    or current == _G.TradeCatBagLayoutButton or current == _G.TradeCatBagItemsButton then
    return "bags"
  end
  local frame = current
  for _ = 1, 10 do
    if frame == bags or (GamepadBagBar and frame == GamepadBagBar) then
      return "bags"
    elseif bank and frame == bank then
      return "bank"
    end
    frame = frame.GetParent and frame:GetParent()
    if not frame then
      break
    end
  end
end

-- R3 on the button's top right corner, where the fold button has its arrow,
-- drawn the way Blizzard's footer draws a hold action: its input icon
-- template (InputIconTexture.xml) with the hold ring around the glyph, which
-- turns into a circle that fills while the button is held. The icon follows
-- the controller's icon set by itself. It reaches past the corner, up into
-- the free strip under the window's title and a little to the right, so it
-- can be bigger than the corner and covers less of the brush; the top item
-- row, 3 below the button, stays clear. The search box starts BADGE_ROOM
-- further right for it.
local BADGE_SCALE, BADGE_ROOM = 0.75, 4

-- The R3 glyph with its hold ring, a child of parent, on corner's top right.
local function CreateHoldIcon(parent, corner)
  local ok, icon = pcall(CreateFrame, "Frame", nil, parent, "InputIconTextureFrameTemplate")
  if ok and icon and icon.SetInputKey and icon.SetIsHoldAction and icon.BeginHold and icon.EndHold then
    icon:SetScale(BADGE_SCALE)
    icon:SetPoint("CENTER", corner, "TOPRIGHT", -5 / BADGE_SCALE, -3 / BADGE_SCALE)
    icon:SetFrameLevel(parent:GetFrameLevel() + 2)
    icon:Hide()
    if pcall(function()
      icon:SetInputKey(HOLD_KEY)
      icon:SetIsHoldAction(true)
    end) then
      return icon
    end
  end
end

local holdIcon = CreateHoldIcon(button, button)

local function BadgeShown()
  return holdIcon ~= nil and HoldEnabled()
end

-- How much of the header this button takes while it shows.
function ns.BagSortWidth()
  if not button:IsShown() then
    return 0
  end
  return BUTTON_WIDTH + HEADER_SPACING + (BadgeShown() and BADGE_ROOM or 0)
end

-- The bank's Clean Up button gets its badge on a frame of ours on UIParent,
-- raised over the bank window like our bag button over the bags.
local bankBadge, bankHoldIcon
if bankButton and C_Container.SortBank then
  bankBadge = CreateFrame("Frame", nil, UIParent)
  bankBadge:SetSize(1, 1)
  bankBadge:SetPoint("CENTER", bankButton)
  bankBadge:Hide()
  bankHoldIcon = CreateHoldIcon(bankBadge, bankButton)
  if bankHoldIcon then
    bankHoldIcon:Show()
  end
  -- Blizzard sets OnEnter on it (BankAutoSortButtonTemplate), so this hooks
  -- after it instead of becoming the handler.
  if bankButton:GetScript("OnEnter") then
    bankButton:HookScript("OnEnter", function(self)
      if HoldEnabled() and GameTooltip:IsOwned(self) then
        GameTooltip_AddHighlightLine(GameTooltip, ns.L["Hold %s anywhere in the bank to clean up."]:format(ns.KeyGlyph(HOLD_KEY, 28)))
        GameTooltip:Show()
      end
    end)
  end
end

-- The icon whose ring fills while R3 is held for window.
local function HoldIconFor(window)
  if window == "bank" then
    return bankHoldIcon
  end
  return holdIcon
end

local catcher = CreateFrame("Frame", nil, UIParent)
catcher:SetFrameStrata("DIALOG")
catcher:SetSize(1, 1)
catcher:SetPoint("TOPLEFT")
catcher:Hide()

-- The button whose press was kept; its release is kept too.
local kept
-- When the R3 hold began, while it is still running, and for which window
-- ("bags" or "bank").
local holdStart, holdWindow
-- R3 down with no hold to come (turned off, a bank with nothing to sort):
-- only a tap can come of it.
local tapOnly

local function StopHold()
  local icon = HoldIconFor(holdWindow)
  if holdStart and icon then
    icon:EndHold()
  end
  holdStart, holdWindow = nil, nil
  button:SetButtonState("NORMAL")
end

catcher:SetScript("OnGamePadButtonDown", function(self, pressed)
  local used = false
  if not InCombatLockdown() then
    -- A short R3 on a bag item opens BagsMenu.lua's menu.
    local tap = ns.BagR3TapOn ~= nil and ns.BagR3TapOn()
    local window = pressed == HOLD_KEY and (HoldEnabled() or tap) and CursorWindow()
    if pressed == CROSS and Selected() then
      used = true
      button:Click()
    elseif window and tap and (not HoldEnabled() or (window == "bank" and not BankSortable())) then
      -- No hold to come (turned off, or a bank with nothing to sort): only
      -- a tap can come of it, on a bag item or a bank item.
      used = true
      tapOnly = true
    elseif window and not HoldEnabled() then -- luacheck: ignore 542
      -- no tap either: the press is the game's
    elseif window == "bags" or (window == "bank" and BankSortable()) then
      used = true
      holdStart, holdWindow = GetTime(), window
      if window == "bags" then
        button:SetButtonState("PUSHED", true)
      end
      local icon = HoldIconFor(window)
      if icon then
        icon:BeginHold(HOLD_TIME)
      end
    end
  end
  if used then
    kept = pressed
  end
  if not ns.PassButtonThrough(self, not used) then
    self:Hide()
  end
end)

-- A D-pad press that went through must have its release go through too.
catcher:SetScript("OnGamePadButtonUp", function(self, released)
  if released == kept then
    kept = nil
    -- Let go before the hold was through: a tap.
    local tapped = tapOnly or holdStart ~= nil
    tapOnly = nil
    StopHold()
    if tapped and released == HOLD_KEY and ns.BagR3Tap and not InCombatLockdown() then
      ns.BagR3Tap()
    end
    ns.PassButtonThrough(self, false)
  else
    ns.PassButtonThrough(self, true)
  end
end)

catcher:SetScript("OnUpdate", function()
  if holdStart and GetTime() - holdStart >= HOLD_TIME then
    local window = holdWindow
    StopHold()
    if window == "bank" then
      SortBank()
    else
      Sort()
    end
  end
end)

catcher:SetScript("OnHide", function(self)
  kept = nil
  StopHold()
  ns.PassButtonThrough(self, false)
end)

-- Enabled once, out of combat (at load); a hidden frame gets no input.
pcall(catcher.EnableGamePadButton, catcher, true)

---------------------------------------------------------------------------
-- Placement and navigation
---------------------------------------------------------------------------

-- The button's left edge, from the bag window's: right of the fold button
-- when that shows, else where the fold button would be.
local function ButtonLeft()
  return HEADER_LEFT + (ns.BagFoldWidth and ns.BagFoldWidth() or 0)
end

local function PlaceButton()
  button:ClearAllPoints()
  button:SetPoint("TOPLEFT", bags, "TOPLEFT", ButtonLeft(), -HEADER_TOP)
end

-- Start the search box right of the buttons that show: BagBar.lua's fold
-- button, then this one (the search box's controller glyph is anchored to
-- its left edge and moves along). Checked by parent: Blizzard sets the
-- search box's anchorBag only after positioning it. Once neither button
-- shows, Blizzard's own placement comes back. Blizzard's gamepad placement:
-- 62 in on the left, 12 on the right, 37 down
-- (ContainerFrameCombinedBagsMixin:SetSearchBoxPoint).
local SEARCH_LEFT, SEARCH_RIGHT, SEARCH_TOP = 62, 12, 37
local narrowed

local function PlaceSearchBox()
  if not BagItemSearchBox or BagItemSearchBox:GetParent() ~= bags then
    return
  end
  local left = ns.BagFoldWidth and ns.BagFoldWidth() or 0
  left = left + ns.BagSortWidth()
  if left > 0 then
    narrowed = true
    BagItemSearchBox:SetPoint("TOPLEFT", bags, "TOPLEFT", SEARCH_LEFT + left, -SEARCH_TOP)
    -- BagsTweak.lua's layout button sits right of the search box.
    local right = SEARCH_RIGHT + (ns.BagLayoutWidth and ns.BagLayoutWidth() or 0)
      + (ns.BagItemsWidth and ns.BagItemsWidth() or 0) -- BagsViewer.lua's, left of it
    BagItemSearchBox:SetPoint("TOPRIGHT", bags, "TOPRIGHT", -right, -SEARCH_TOP)
  elseif narrowed and bags.SetSearchBoxPoint then
    narrowed = false
    bags:SetSearchBoxPoint(BagItemSearchBox)
  end
end

local function Refresh()
  local show = bags:IsShown() and GamepadUI() and ns.db and ns.db.bagSortButton ~= false
  if show then
    ns.RaiseAboveBags(button) -- same scale as the bags, drawn above them
    PlaceButton()
  end
  button:SetShown(show)
  if holdIcon then
    holdIcon:SetShown(BadgeShown())
  end
  local bankHold = BankShown() and GamepadUI() and HoldEnabled()
  if bankBadge then
    local badge = bankHold and bankHoldIcon ~= nil and bankButton:IsVisible()
    if badge then
      ns.RaiseAboveBags(bankBadge, bank)
    end
    bankBadge:SetShown(badge)
  end
  -- Can't pass presses on in combat (see ns.PassButtonThrough): step aside.
  local wanted = (bags:IsShown() and GamepadUI() and (show or HoldEnabled())) or bankHold
  catcher:SetShown(wanted and not InCombatLockdown() or false)
  PlaceSearchBox()
  if ns.UpdateBagFold then
    ns.UpdateBagFold() -- sits left of this button, its Right comes here
  end
  if ns.UpdateBagLayoutButton then
    ns.UpdateBagLayoutButton() -- right of the search box; it links the whole header (BagsTweak.lua)
  end
end

-- For BagBar.lua, when its fold button turns on or off.
ns.RefreshBagHeader = Refresh

-- Blizzard re-anchors the search box and re-lays out the items on every
-- update; follow it.
if bags.SetSearchBoxPoint then
  hooksecurefunc(bags, "SetSearchBoxPoint", PlaceSearchBox)
end
if bags.UpdateItemLayout then
  -- The items moved: the header's links to the top and bottom rows follow.
  hooksecurefunc(bags, "UpdateItemLayout", function()
    if ns.LinkBagHeader then
      ns.LinkBagHeader()
    end
  end)
end
bags:HookScript("OnShow", Refresh)
bags:HookScript("OnHide", Refresh)
if bank then
  bank:HookScript("OnShow", Refresh)
  bank:HookScript("OnHide", Refresh)
end
-- The catcher can't pass presses on in a fight; Refresh puts it back after.
ns.On("PLAYER_REGEN_DISABLED", function()
  catcher:Hide()
end)
ns.On("PLAYER_REGEN_ENABLED", Refresh)
ns.OnInit(Refresh)

ns.RegisterCommand("bagsort", "the Clean Up Bags button on the bags for the controller cursor (on|off)", function(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "off" then
    ns.db.bagSortButton = arg == "on"
    Refresh()
  end
  ns.Print(("Bag sort button is %s. /tradecat bagsort on|off"):format(ns.db.bagSortButton ~= false and "on" or "off"))
end)

ns.RegisterSettingsSection(51.2, "", function(api)
  api.Checkbox(ns.db, "bagSortButton", true, L["Clean Up Bags button"],
    L["A sort button on the bags, left of the search box next to the bag button. Press Up from the item under it to reach it."],
    function()
      Refresh()
    end)
  api.Checkbox(ns.db, "bagSortHold", true, L["Hold R3 to clean up bags and bank"],
    L["With the cursor anywhere in the bags, hold the right stick button for half a second to clean up the bags; in the bank window, the bank tab you are on."],
    function()
      Refresh()
    end)
end, "bags")

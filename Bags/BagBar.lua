if select(2, ...).inactive then return end
local _, ns = ...

-- The bags' own bag buttons in a column on the left of the bag window,
-- instead of mixed in with the items, with a button in the window's header
-- that folds the column away.
--
-- With the controller UI on, Blizzard's combined bags put one button per
-- equipped bag (GamepadBagBar: backpack, the four bags, the reagent bag and
-- the key ring) into the item grid, each right before that bag's items, and
-- size the window with one extra cell per bag (ContainerFrameMixin:GetRows).
-- From the cursor alone a bag looks like any other square.
--
-- BagsLayout.lua places the items (its layouts have no bag buttons between
-- them) and then calls here (ns.UpdateBagColumn): this anchors Blizzard's
-- own bag buttons in a column left of the window, as big as the layout's
-- slots. They stay Blizzard's buttons, inside the bag window: Square still
-- collapses a bag, Triangle opens its menu, Cross puts a held item in it,
-- L1/R1 still jump between bags, and the cursor still reaches them. With
-- the layout set to "The game's own" there is no column.
--
-- The fold button sits in the header left of the search box and its
-- controller glyph (BagSort.lua moves the search box over for it). Cross or
-- a click hides the bag buttons and shows them again. The column starts
-- folded and keeps whatever the player last chose. L1/R1 jump to a bag even
-- while the column is folded (the cursor selects hidden buttons), so a
-- folded column opens while the cursor is on a bag, and picking up a bag
-- opens it while the bag is held (to drop it into a bag slot). Neither
-- changes the kept choice; the column folds again afterwards.
--
-- The column's background and the fold button's input target live on
-- UIParent: an addon Button inside the bag window gets collected by the
-- controller cursor and taints its navigation (see BagSort.lua). The fold
-- button is reached through jump overrides only, and Blizzard's bag footer
-- would swallow Cross on it, so a frame with controller input catches Cross
-- while it's selected (as BagSort.lua does for its button).
--
-- Navigation: the cursor's grid sorts buttons into columns by x, so the bag
-- portrait (which overhangs the window's left edge) would sit between the
-- column and the items. Jump overrides link each row's leftmost item with
-- the bag button nearest its height and back (Left / Right), and the fold
-- button with the item under it (Up / Down), the portrait (Left and back)
-- and the sort button (Right). Overrides set by an addon are refused in combat, so
-- they're cleared when combat starts and set again after it.
--
-- Measured with /tradecat uidump ContainerFrameCombinedBags (2026-11-12):
-- items 37x37 on a 42 pitch, 10 columns from 7 in on the left, the top
-- item row 63 below the window's top, the search box from 62 in on the left
-- with its glyph (18 wide) 7 left of it, the bag window at 0.6 effective
-- scale.

local ITEM_SIZE = 37 -- a bag button, unscaled
local TOP_OFFSET = 63 -- window top to the first bag button
local BUTTON_GAP = 16 -- window's left edge to the bag buttons' right edge, clear of the metal border
local PADDING = 7 -- background around the buttons

-- The fold button: as big as BagSort.lua's, 34 down like it, right of the
-- portrait. BagSort.lua's button follows 4 to its right (it takes these
-- numbers from ns.BagHeader), then the search box's glyph, which moves over
-- with the search box by each button's width and the spacing.
local HEADER_WIDTH, HEADER_HEIGHT = 28, 26
local HEADER_TOP, HEADER_SPACING = 34, 4
local FOLD_LEFT = 37
local ARROW_OPEN, ARROW_FOLDED = math.pi, 0 -- "bag-arrow" points left unrotated

local GamepadUI = ns.GamepadUI

local bags = ContainerFrameCombinedBags
local Layout = ns.BagsLayout

-- For BagSort.lua, which works without the bag column too, so these are set
-- before this file may stop below.
ns.BagHeader = { width = HEADER_WIDTH, height = HEADER_HEIGHT, top = HEADER_TOP, spacing = HEADER_SPACING, left = FOLD_LEFT }

local function SetLayer(frame, strata, level)
  if frame:GetFrameStrata() ~= strata then
    frame:SetFrameStrata(strata)
  end
  if frame:GetFrameLevel() ~= level then
    frame:SetFrameLevel(level)
  end
end

-- The legend extension and bank badge sit just over their native controls.
-- A header's transparent input target sits exactly on its own artwork.
function ns.MatchBagOverlay(frame, owner, offset)
  local scale = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
  if math.abs(frame:GetScale() - scale) > 0.0005 then
    frame:SetScale(scale)
  end
  SetLayer(frame, owner:GetFrameStrata(), owner:GetFrameLevel() + (offset or 1))
end

-- A UIParent button can render behind the bags even at the same level as
-- their search box. Draw everything on a non-interactive child of the bags,
-- like BagsLayout's labels. Only the mouse/controller target lives outside.
function ns.CreateBagHeaderButton(name, iconPath, up, down)
  local face = CreateFrame("Frame", nil, bags)
  face:SetSize(HEADER_WIDTH, HEADER_HEIGHT)
  face:SetFrameLevel(bags:GetFrameLevel() + 20)
  face:EnableMouse(false)
  face:Hide()

  local button = CreateFrame("Button", name, UIParent)
  button:RegisterForClicks("LeftButtonUp")
  button:SetAllPoints(face)
  button:Hide()

  if iconPath then
    up, down = "common-button-square-gray-up", "common-button-square-gray-down"
    local icon = face:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("CENTER")
    icon:SetSize(HEADER_HEIGHT - 10, HEADER_HEIGHT - 10)
    icon:SetTexture(iconPath)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  end
  local art = face:CreateTexture(nil, "BACKGROUND")
  art:SetAllPoints()
  local hasArt = ns.AtlasExists(up)
  art:SetShown(hasArt)
  if not ns.AtlasExists(down) then
    down = up
  end

  local highlight = face:CreateTexture(nil, "OVERLAY")
  highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
  highlight:SetBlendMode("ADD")
  highlight:SetSize(24, 23)
  highlight:SetPoint("CENTER")
  highlight:Hide()

  local pressed
  local function Sync(self)
    ns.MatchBagOverlay(self, face, 0)
    local pushed = self:GetButtonState() == "PUSHED" -- mouse or R3 hold
    if hasArt and pushed ~= pressed then
      pressed = pushed
      art:SetAtlas(pushed and down or up)
    end
  end
  button:SetScript("OnShow", function(self)
    face:Show()
    Sync(self)
  end)
  button:SetScript("OnUpdate", Sync)
  button:SetScript("OnHide", function()
    highlight:Hide()
    face:Hide()
  end)
  button:SetScript("OnEnter", function() highlight:Show() end)
  button:SetScript("OnLeave", function(self, ...)
    highlight:Hide()
    GameTooltip_Hide(self, ...)
  end)
  return button, face
end

-- The panels beside the bags (the bag column, BagsTweak.lua's options) sit
-- on the bags' own layer: whatever is over or under the bags is over or
-- under them too. The level is the one right under the game's bag buttons
-- (the bags' children, a few levels above the bags themselves): a frame of
-- another addon whose level lies between the bags' and those buttons' was
-- drawn over a panel at the bags' level, but under the bag icons. The bags
-- raise themselves when clicked or opened, so a shown panel keeps following
-- (its OnUpdate).
function ns.MatchBagsLayer(frame)
  if not bags then
    return
  end
  local strata, level = bags:GetFrameStrata(), bags:GetFrameLevel()
  local bar = GamepadBagBar
  local first = bar and bar.GetBagButton and bar:GetBagButton(0)
  if first and first.GetFrameLevel then
    level = math.max(level, first:GetFrameLevel() - 1)
  end
  SetLayer(frame, strata, level)
end

if not bags or not GamepadBagBar or not Layout then
  return
end

-- The column shows with every layout of ours (BagsLayout.lua).
local function Active()
  return Layout.Active() and GamepadBagBar.GetBagButton ~= nil
end

-- A slot's scale and the distance from one bag button to the next, as the
-- layout's items, in the bag window's units.
local function Metrics()
  local scale = Layout.slotScale or 1
  return scale, Layout.pitch or (ITEM_SIZE * scale + 5)
end

-- Open for now, without changing the kept state: while a bag is held
-- (peekHeld), and while the cursor is on a bag button (peekCursor, after an
-- L1/R1 jump into the folded column).
local peekHeld, peekCursor, heldBag = false, false, false

-- In combat the column stays folded, whatever the player chose and wherever
-- the cursor is: the bags opening in combat start the cursor on the
-- backpack's bag button and it can't be moved to an item then (StartOnItem
-- below), which would bring the column out. Set from the combat events, as
-- InCombatLockdown is still false while PLAYER_REGEN_DISABLED runs.
local inCombat = InCombatLockdown() or UnitAffectingCombat("player") or false

-- Folded unless the player opened it (bagBarCollapsed false); the
-- player's choice is kept either way.
local function SavedFolded()
  return ns.db and ns.db.bagBarCollapsed ~= false
end

local function Folded()
  return inCombat or (SavedFolded() and not peekHeld and not peekCursor)
end

-- A bag or quiver on the cursor (picked up from the bags or a bag slot).
local BAG_SLOTS = { INVTYPE_BAG = true, INVTYPE_QUIVER = true }

local function HoldingBag()
  local kind, itemID = GetCursorInfo()
  if kind ~= "item" or not itemID or not C_Item or not C_Item.GetItemInfoInstant then
    return false
  end
  local _, _, _, equipLoc = C_Item.GetItemInfoInstant(itemID)
  return BAG_SLOTS[equipLoc] == true
end

---------------------------------------------------------------------------
-- Column background
---------------------------------------------------------------------------

local panel = ns.CreateSkinnedFrame("tooltip", "TradeCatBagBar", UIParent)
panel:EnableMouse(false)
panel:Hide()
panel:SetScript("OnUpdate", ns.MatchBagsLayer)

---------------------------------------------------------------------------
-- Fold button
---------------------------------------------------------------------------

-- The backpack's icon (as on Blizzard's backpack button) on the square
-- gray button frame, with Blizzard's bag arrow in the corner: pointing right
-- (into the window) folds the column, pointing left brings it out.
local fold, foldFace = ns.CreateBagHeaderButton("TradeCatBagFoldButton", "Interface\\Icons\\ui-hud-actionbar-bag")
local arrow = foldFace:CreateTexture(nil, "OVERLAY")
-- A little smaller than the R3 glyph on BagSort.lua's button (18) and
-- centred on the same spot as it, just inside the top right corner, so the
-- two line up across the header.
arrow:SetSize(15, 15)
arrow:SetPoint("CENTER", foldFace, "TOPRIGHT", -5, -3)
local hasArrow = ns.AtlasExists("bag-arrow")
if hasArrow then
  arrow:SetAtlas("bag-arrow")
end
arrow:SetShown(hasArrow)

local function UpdateIcon()
  if hasArrow then
    arrow:SetRotation(Folded() and ARROW_FOLDED or ARROW_OPEN)
  end
end

local function MatchBags()
  panel:SetScale(bags:GetEffectiveScale() / UIParent:GetEffectiveScale())
  ns.MatchBagsLayer(panel)
end

local function PlaceFold()
  foldFace:ClearAllPoints()
  foldFace:SetPoint("TOPLEFT", bags, "TOPLEFT", FOLD_LEFT, -HEADER_TOP)
end

-- For BagSort.lua: the fold button when it shows, and how far the search
-- box moves right for it.
function ns.BagFoldButton()
  return Active() and fold or nil
end

function ns.BagFoldWidth()
  return Active() and (HEADER_WIDTH + HEADER_SPACING) or 0
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

-- The bag buttons in the column, top to bottom: backpack, bags, reagent
-- bag, then the key ring when the game shows it.
local function BagButtons()
  local list = {}
  for bagID = 0, ENDING_BAG_INDEX or NUM_TOTAL_BAG_FRAMES or 5 do
    local button = GamepadBagBar:GetBagButton(bagID)
    if button then
      table.insert(list, button)
    end
  end
  local keyring = KEYRING_CONTAINER and GamepadBagBar:GetBagButton(KEYRING_CONTAINER)
  if keyring then
    table.insert(list, keyring)
  end
  return list
end

-- Bag buttons this file hid while the column is folded.
local hidden = {}

local function ShowHidden()
  for button in pairs(hidden) do
    if GamepadUI() then
      button:Show()
    end
  end
  wipe(hidden)
end

---------------------------------------------------------------------------
-- Navigation
---------------------------------------------------------------------------

local DIR = SMART_NAV_INPUT_DIRECTION
local linked = {} -- button -> { direction = true }
local lastButtons

local function CanLink()
  return DIR and SmartNavigation_AddJumpNavigationOverride
    and SmartNavigation_ClearJumpNavigationOverridesInDirection and not InCombatLockdown()
end

local function Unlink()
  if not CanLink() then
    return
  end
  for button, directions in pairs(linked) do
    for direction in pairs(directions) do
      SmartNavigation_ClearJumpNavigationOverridesInDirection(button, direction)
    end
  end
  wipe(linked)
end

-- target true: the cursor stays put in that direction.
local function Link(button, direction, target)
  if not button or not target then
    return
  end
  SmartNavigation_AddJumpNavigationOverride(button, direction, target)
  linked[button] = linked[button] or {}
  linked[button][direction] = true
end

-- How many buttons the column starts above the top item row. A window with
-- fewer item rows than bag buttons (few or no bags equipped) is shorter
-- than the column, and the bags sit at the bottom of the screen, so a
-- column hanging from the top row would run off the screen. Its last button
-- lines up with the items' bottom edge instead and the column grows upwards.
local function ColumnLift()
  local _, pitch = Metrics()
  local count = #(lastButtons or {})
  local room = (Layout.bottom or TOP_OFFSET) - TOP_OFFSET -- the items' height
  return math.max(0, count - math.max(1, math.floor(room / pitch + 0.5)))
end

-- A bag button's top edge from the window's top.
local function ColumnY(index, lift)
  local _, pitch = Metrics()
  return TOP_OFFSET + (index - 1 - lift) * pitch
end

local function LinkNavigation()
  Unlink()
  if not CanLink() or not lastButtons or not Active() or not bags:IsShown() then
    return
  end
  local rows = Layout.rows or {}

  -- The column next to the items: each row's leftmost button <-> the bag
  -- button nearest its height (sections and their labels put the rows at
  -- uneven heights).
  local column = Folded() and {} or lastButtons
  local lift = ColumnLift()
  if #column > 0 and #rows > 0 then
    for _, row in ipairs(rows) do
      local best, bestDistance
      for index, button in ipairs(column) do
        local distance = math.abs(ColumnY(index, lift) - row.y)
        if not best or distance < bestDistance then
          best, bestDistance = button, distance
        end
      end
      Link(row.buttons[1], DIR.LEFT, best)
    end
    for index, button in ipairs(column) do
      local best, bestDistance
      for _, row in ipairs(rows) do
        local distance = math.abs(ColumnY(index, lift) - row.y)
        if not best or distance < bestDistance then
          best, bestDistance = row, distance
        end
      end
      Link(button, DIR.RIGHT, best.buttons[1])
    end
  end

  -- Up from the column's top button goes to the bags' portrait above it
  -- (the game's button in the top left corner); the portrait's Down comes
  -- back and Left from the fold button comes here while the column shows.
  -- The header's own links are BagsTweak.lua's (ns.LinkBagHeader).
  local first = column[1]
  if first then
    Link(first, DIR.UP, bags.PortraitButton or (ns.BagHeaderAbove and ns.BagHeaderAbove(first)) or true)
  end
end

-- For BagsTweak.lua's header links: the column's top bag button while the
-- column shows (anyway: also while it is folded, for the tests).
function ns.BagColumnTop(anyway)
  local first = lastButtons and lastButtons[1]
  if not first or not Active() or not bags:IsShown() then
    return nil
  end
  if anyway or (not Folded() and first:IsShown()) then
    return first
  end
end

-- The cursor's grid is built from the shown buttons; after showing or
-- hiding bag buttons it has to be built again.
local function RefreshCursor()
  if GamepadUI() and not InCombatLockdown() and bags:IsShown()
    and ns.Nav() and SmartNavigation.RefreshButtonGroups then
    SmartNavigation:RefreshButtonGroups(bags)
  end
end

---------------------------------------------------------------------------
-- Placing the column
---------------------------------------------------------------------------

local function PlaceColumn()
  local buttons = lastButtons or {}
  local folded = Folded()
  local lift = ColumnLift()
  local scale = Metrics()
  for index, button in ipairs(buttons) do
    -- As big as the layout's slots; a frame's anchor offsets are in its own
    -- scale.
    if math.abs(button:GetScale() - scale) > 0.0005 then
      button:SetScale(scale)
    end
    button:ClearAllPoints()
    button:SetPoint("TOPRIGHT", bags, "TOPLEFT", -BUTTON_GAP / scale, -ColumnY(index, lift) / scale)
    if folded then
      if button:IsShown() then
        button:Hide()
        hidden[button] = true
      end
    elseif hidden[button] then
      hidden[button] = nil
      button:Show()
    end
  end

  MatchBags()
  if #buttons > 0 then
    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", buttons[1], "TOPLEFT", -PADDING, PADDING)
    panel:SetPoint("BOTTOMRIGHT", buttons[#buttons], "BOTTOMRIGHT", PADDING, -PADDING)
  end
  panel:SetShown(#buttons > 0 and not folded and bags:IsShown())
  PlaceFold()
  fold:SetShown(bags:IsShown())
  UpdateIcon()
  LinkNavigation()
  if ns.LinkBagHeader then
    ns.LinkBagHeader() -- Left from the fold button: the column or the portrait
  end
end

local function SetFolded(folded)
  if folded == Folded() or not ns.db or inCombat then
    return
  end
  ns.db.bagBarCollapsed = folded
  peekHeld, peekCursor = false, false -- folding by hand wins
  if Active() and lastButtons then
    PlaceColumn()
    RefreshCursor()
  end
end

-- For BagsTweak.lua's panel, which sits left of the column: how far the
-- column's left edge is from the bags' (0 while the column is away), and
-- the gap between the column and the bags, both in the bags' units.
function ns.BagColumnRoom()
  local gap = BUTTON_GAP - PADDING
  if not panel:IsShown() then
    return 0, gap
  end
  local scale = Metrics()
  return BUTTON_GAP + ITEM_SIZE * scale + PADDING, gap
end

-- For BagSort.lua, when its button turns on or off: Right from the fold
-- button goes there or nowhere.
function ns.UpdateBagFold()
  if Active() and bags:IsShown() then
    PlaceFold()
    LinkNavigation()
  end
end

---------------------------------------------------------------------------
-- Hooks
---------------------------------------------------------------------------

local function HideAll()
  if lastButtons then
    for _, button in ipairs(lastButtons) do
      if math.abs(button:GetScale() - 1) > 0.0005 then
        button:SetScale(1) -- Blizzard places them between the items again
      end
    end
  end
  lastButtons = nil
  Unlink()
  ShowHidden()
  panel:Hide()
  fold:Hide()
end

-- From BagsLayout.lua, after it placed the items (and when it stops).
function ns.UpdateBagColumn()
  if not Active() then
    HideAll()
    return
  end
  lastButtons = BagButtons()
  PlaceColumn()
end

-- UpdateContainerFrameAnchors (after the layout) may rescale the bags.
bags:HookScript("OnShow", function()
  local show = Active() and lastButtons ~= nil
  if show then
    MatchBags()
  end
  panel:SetShown(show and #lastButtons > 0 and not Folded())
  fold:SetShown(show)
end)
bags:HookScript("OnHide", function()
  panel:Hide()
  fold:Hide()
  Unlink()
end)

-- Overrides set by addon code are refused in combat (the cursor shows
-- "Interface action blocked" instead of moving), so drop them while combat
-- lasts. PLAYER_REGEN_DISABLED comes just before the lockdown starts.
-- The column folds away for the fight (see inCombat): the bag buttons and
-- the background go, without rebuilding the cursor's grid (that waits for
-- the fight's end, as for an L1/R1 peek in combat).
local function FoldForCombat()
  for _, button in ipairs(lastButtons or {}) do
    if button:IsShown() then
      button:Hide()
      hidden[button] = true
    end
  end
  panel:Hide()
  UpdateIcon()
end

ns.On("PLAYER_REGEN_DISABLED", function()
  inCombat = true
  Unlink()
  FoldForCombat()
end)
ns.On("PLAYER_REGEN_ENABLED", function()
  inCombat = false
  if Active() and lastButtons and bags:IsShown() then
    PlaceColumn() -- back as the player left it; links the navigation too
  else
    LinkNavigation()
  end
  RefreshCursor()
end)

---------------------------------------------------------------------------
-- The fold button: click, Cross, tooltip
---------------------------------------------------------------------------

local function Current()
  return ns.NavButton()
end

local function ShowFoldTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip_SetTitle(GameTooltip, ns.L[Folded() and "Show bags" or "Hide bags"], HIGHLIGHT_FONT_COLOR)
  GameTooltip:Show()
end
fold:HookScript("OnEnter", ShowFoldTooltip)

fold:SetScript("OnClick", function(self)
  PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
  SetFolded(not Folded())
  if self:IsMouseOver() or Current() == self then
    ShowFoldTooltip(self)
  end
end)

local CROSS = "PAD1"

local catcher = ns.CreateButtonCatcher(function(button)
  if button == CROSS and not InCombatLockdown() and Current() == fold then
    fold:Click()
    return true
  end
  return false
end)

-- While the bags are open: the catcher is up only while the fold button is
-- selected, and a folded column opens for now while the cursor is on one of
-- its bags (L1/R1 jump there) or a bag is held.
local function IsBagButton(button)
  if lastButtons then
    for _, bagButton in ipairs(lastButtons) do
      if bagButton == button then
        return true
      end
    end
  end
  return false
end

-- A button of the bag window (its items, portrait, bags) or of its header.
local function InBags(button)
  if not button then
    return false
  end
  if button == fold or button == _G.TradeCatBagSortButton or button == _G.TradeCatBagLayoutButton
    or button == _G.TradeCatBagItemsButton
    or IsBagButton(button) then
    return true
  end
  local ok, parent = pcall(button.GetParent, button)
  return ok and parent == bags
end

-- Blizzard starts the cursor on the backpack's bag button whenever the bag
-- window gets the controller (ContainerFrameCombinedBagsMixin:
-- SmartNavPanelInfoAdded sets it as the window's target button), hidden or
-- not. Arriving on a bag button from outside the bags (the bags opening,
-- the triggers coming back from another window) goes to the first item
-- instead, folded or not. A move from inside the bags (L1/R1) still goes to
-- the bag and opens a folded column. SetTargetButtonForFrame selects the
-- button too; out of combat.
local lastSeen

local function StartOnItem(current)
  if not (current and IsBagButton(current) and not InBags(lastSeen)) then
    return current
  end
  local top = Layout.rows and Layout.rows[1]
  local first = top and top.buttons[1] -- top left
  if not first or InCombatLockdown() or not (ns.Nav() and SmartNavigation.SetTargetButtonForFrame) then
    return current
  end
  SmartNavigation:SetTargetButtonForFrame(bags, first)
  return Current()
end

fold:HookScript("OnUpdate", function(self)
  local current = Current()
  if current ~= lastSeen then
    current = StartOnItem(current)
    lastSeen = current
  end

  local want = current == self and not InCombatLockdown()
  if want ~= catcher:IsShown() and not catcher.kept then
    catcher:SetShown(want)
  end

  local changed = false
  local onBag = current ~= nil and IsBagButton(current)
  if onBag ~= peekCursor then
    peekCursor = onBag
    changed = true
  end
  -- Only on picking a bag up and putting it down, so folding by hand while
  -- one is held stays folded.
  local holding = HoldingBag()
  if holding ~= heldBag then
    heldBag = holding
    peekHeld = holding
    changed = true
  end
  if changed and SavedFolded() and Active() and lastButtons then
    PlaceColumn()
    RefreshCursor()
  end
end)

fold:HookScript("OnHide", function()
  catcher:Hide()
  lastSeen = nil -- the next opening comes from outside the bags
  -- The peeks are only checked while the bags are open (above): left set,
  -- the bags closed on a bag button (after L1/R1) or with a bag held would
  -- open the column again on the next opening, for good when that is in
  -- combat, where the cursor can't be moved off the backpack's bag.
  peekCursor, peekHeld, heldBag = false, false, false
end)

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

-- Snapshot the actual client levels and opacity when checking a screenshot.
ns.RegisterCommand("layer", "show bag header layers and alpha", function()
  local function Describe(frame)
    if not frame or not frame:IsVisible() then
      return "-"
    end
    return ("%s:%d alpha=%.2f"):format(frame:GetFrameStrata(), frame:GetFrameLevel(), frame:GetEffectiveAlpha())
  end
  local row = Layout.rows[1]
  ns.Print(("v%s bags=%s  header=%s"):format(ns.version, Describe(bags), Describe(foldFace)))
  ns.Print(("search=%s  slot=%s"):format(Describe(BagItemSearchBox), Describe(row and row.buttons[1])))
end, true)

ns.RegisterCommand("bagbar", "the bag buttons' column left of the bags (fold|unfold; on|off turns the bags' layout on or off)", function(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "off" then
    if arg == "off" then
      Layout.Set("layout", "off")
    elseif Layout.Get("layout") == "off" then
      Layout.Set("layout", Layout.Default("layout"))
    end
  elseif arg == "fold" or arg == "unfold" then
    SetFolded(arg == "fold")
  end
  ns.Print(("Bag column is %s%s. /tradecat bagbar on|off|fold|unfold"):format(Layout.Get("layout") ~= "off" and "on" or "off",
    Folded() and ", folded" or ""))
end)

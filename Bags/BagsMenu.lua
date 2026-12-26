if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- A short menu of our own on a bag item, on a tap of R3, out of fights
-- (docs/bags-window-plan.md, step 4). The game's menu on Triangle stays as
-- it is, in and out of fights (feed pet, bind, destroy, link, split): this
-- one only holds what the game lacks.
--
--   Mark as junk / Not junk   on what Vendor.lua wouldn't sell by itself:
--                             sold with the gray items from then on
--   Lock / Unlock             only on what Vendor.lua would sell, the gray
--                             items: kept from then on. Offered on every
--                             item, a lock would read as if everything
--                             were at risk (user, 2026-11-29).
--   Move all to the bank      every stack of this item, with the bank open
--   Attach all to the mail    the same on the Send Mail tab, while slots last
--   Put on the wheel          a usable item: the wheel opens with it
--                             carried, the player picks the slot (empty
--                             or not) with Cross (Wheel.lua, ns.WheelPlace)
--
-- Only the entries that apply show; with none, the tap does nothing.
--   D-pad up/down  pick      Cross  do it      Circle or R3  close
-- Any other button closes the menu and goes on to the game.
--
-- It looks and sits like the game's own menu on Triangle (a context menu,
-- Blizzard_Menu): the same background, rows and highlight, no heading,
-- placed against the item by the quarter of the screen it is in, and under
-- it the game's two prompts, Select and Close.
--
-- BagSort.lua has the R3 press (held, it cleans up) and calls ns.BagR3Tap
-- when it is let go early. The menu is a frame of ours on UIParent, made at
-- load; it takes the controller's presses first while it is up.

local Layout = ns.BagsLayout
local Data = ns.BagsData
local bags = ContainerFrameCombinedBags
if not (Layout and Data and bags) then
  return
end

local ROW_HEIGHT = 20 -- the game's menu rows
local MIN_WIDTH = 120
local MOVE_GAP = 0.2 -- seconds between moves: the server takes them in turn

local function On()
  return ns.db ~= nil and ns.db.bagMenu ~= false
end

local function Sound(kit)
  if SOUNDKIT and SOUNDKIT[kit] then
    PlaySound(SOUNDKIT[kit])
  end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------

local menu, inset = ns.CreateSkinnedFrame("menu", "TradeCatBagsMenu", UIParent)
menu:SetFrameStrata("FULLSCREEN_DIALOG") -- above the bags' catchers: its presses come first
menu:SetClampedToScreen(true)
menu:EnableMouse(true)
menu:Hide()

-- The game's two prompts under its menus (MenuProxyMixin:SetupGamepad).
local footer = ns.CreatePromptBar(menu)
footer:SetPoint("TOP", menu, "BOTTOM", 0, 0)
footer:SetPrompts({
  { "PAD1", _G.ACTION_LABEL_SELECT or "Select" }, { "PAD2", _G.FRAME_ACTION_CLOSE or _G.CLOSE or "Close" },
})

local selection = menu:CreateTexture(nil, "BACKGROUND")
ns.SkinHighlight(selection)

local rows = {}
local entries, selected = {}, 1
local Pick

local function Row(index)
  local row = rows[index]
  if not row then
    row = CreateFrame("Button", nil, menu)
    row:SetHeight(ROW_HEIGHT)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("LEFT", 0, 0)
    row:SetScript("OnEnter", function()
      selected = index
      menu:Render()
    end)
    row:SetScript("OnClick", function()
      selected = index
      Pick()
    end)
    rows[index] = row
  end
  return row
end
-- Made now, at load: no frames while the bags are open.
for index = 1, 5 do
  Row(index):Hide()
end

function menu:Render()
  local width = MIN_WIDTH
  for index, entry in ipairs(entries) do
    local row = Row(index)
    row.text:SetText(entry.label)
    width = math.max(width, row.text:GetStringWidth() + 8)
  end
  for index, row in ipairs(rows) do
    if entries[index] then
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", inset.left, -(inset.top + (index - 1) * ROW_HEIGHT))
      row:SetWidth(width)
      row:Show()
    else
      row:Hide()
    end
  end
  selection:ClearAllPoints()
  selection:SetAllPoints(rows[selected])
  self:SetSize(inset.left + width + inset.right, inset.top + #entries * ROW_HEIGHT + inset.bottom)
end

-- Against the item, by the quarter of the screen the item is in, as the
-- game places its context menus with a controller
-- (MenuManagerMixin:OpenContextMenu).
local function Place(owner)
  local x, y = owner:GetCenter()
  local scale = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local right = x ~= nil and x * scale > UIParent:GetWidth() / 2
  local bottom = y ~= nil and y * scale < UIParent:GetHeight() / 2
  menu:ClearAllPoints()
  if bottom and right then
    menu:SetPoint("BOTTOMRIGHT", owner, "BOTTOMLEFT")
  elseif bottom then
    menu:SetPoint("BOTTOMLEFT", owner, "BOTTOMRIGHT")
  elseif right then
    menu:SetPoint("TOPRIGHT", owner, "TOPLEFT")
  else
    menu:SetPoint("TOPLEFT", owner, "TOPRIGHT")
  end
end

---------------------------------------------------------------------------
-- Entries
---------------------------------------------------------------------------

-- Every bag slot holding itemID that can be moved, the one asked for first.
-- Every stack of an item in the bags, the selected one first: { bag, slot,
-- itemID }.
local function Stacks(itemID, firstBag, firstSlot)
  local list = { { firstBag, firstSlot, itemID } }
  ns.EachBagItem(function(bag, slot, info)
    if info.itemID == itemID and not info.isLocked and not (bag == firstBag and slot == firstSlot) then
      list[#list + 1] = { bag, slot, itemID }
    end
  end)
  return list
end

-- The same in the open bank, all its bags.
local function BankStacks(itemID, firstBag, firstSlot)
  local list = { { firstBag, firstSlot, itemID } }
  if ns.EachBankItem then
    ns.EachBankItem(function(bag, slot, info)
      if info.itemID == itemID and not info.isLocked and not (bag == firstBag and slot == firstSlot) then
        list[#list + 1] = { bag, slot, itemID }
      end
    end)
  end
  return list
end

-- Every item in the section of the layout the button is in (a category, a
-- bag), in the layout's order. Nil in One bag and in the game's own layout:
-- there are no sections.
local function SectionItems(button)
  local sectionOf, sections = Layout.sectionOf, Layout.sections
  local index = button and sectionOf and sectionOf[button]
  if not index or not sections or #sections < 2 then
    return
  end
  local list = {}
  for _, row in ipairs(Layout.rows or {}) do
    for _, other in ipairs(row.buttons) do
      if sectionOf[other] == index and other.GetBagID then
        local bag, slot = other:GetBagID(), other:GetID()
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info and info.itemID and not info.isLocked then
          list[#list + 1] = { bag, slot, info.itemID }
        end
      end
    end
  end
  return #list > 1 and list or nil
end

-- One slot after the other through move(bag, slot), until it says no. A
-- slot that no longer holds what it held is skipped.
local moving = false
local function MoveList(list, move)
  if moving then
    return
  end
  local index = 0
  moving = true
  local function Step()
    index = index + 1
    local entry = list[index]
    if not entry or InCombatLockdown() then
      moving = false
      return
    end
    local info = C_Container.GetContainerItemInfo(entry[1], entry[2])
    if info and info.itemID == entry[3] and not info.isLocked then
      local ok, moved = pcall(move, entry[1], entry[2])
      if not ok or not moved then
        moving = false
        return
      end
    end
    C_Timer.After(MOVE_GAP, Step)
  end
  Step()
end

local function Build(bag, slot, info, button, inBank)
  wipe(entries)
  local itemID = info.itemID
  local locked = Data.IsLocked(itemID)
  local sells = not info.hasNoValue
  local gray = info.quality == 0
  -- What Vendor.lua sells by itself (the gray items) can be locked; what it
  -- doesn't can be marked as junk. An item that is locked can always be
  -- unlocked.
  if locked or (gray and sells) then
    entries[#entries + 1] = {
      label = locked and L["Unlock"] or L["Lock"],
      run = function()
        Data.SetLocked(itemID, not locked)
      end,
    }
  elseif sells then
    local junk = Data.IsJunk(itemID)
    entries[#entries + 1] = {
      label = junk and L["Not junk"] or L["Mark as junk"],
      run = function()
        Data.SetJunk(itemID, not junk)
      end,
    }
  end
  if inBank then
    entries[#entries + 1] = {
      label = L["Move all to the bags"],
      run = function()
        MoveList(BankStacks(itemID, bag, slot), ns.BankWithdraw)
      end,
    }
  elseif ns.BankIsOpen and ns.BankIsOpen() then
    entries[#entries + 1] = {
      label = L["Move all to the bank"],
      run = function()
        MoveList(Stacks(itemID, bag, slot), ns.BankDeposit)
      end,
    }
    local section = SectionItems(button)
    if section then
      entries[#entries + 1] = {
        label = L["Move this section to the bank"],
        run = function()
          MoveList(section, ns.BankDeposit)
        end,
      }
    end
  elseif ns.MailCanAttach and ns.MailCanAttach() then
    entries[#entries + 1] = {
      label = L["Attach all to the mail"],
      run = function()
        MoveList(Stacks(itemID, bag, slot), ns.MailAttachSlot)
      end,
    }
  end
  if ns.WheelPlace and C_Item.GetItemSpell and C_Item.GetItemSpell(itemID) then
    entries[#entries + 1] = {
      label = L["Put on the wheel"],
      run = function()
        -- The wheel opens with the item carried: the player picks the slot.
        ns.WheelPlace({ kind = "item", id = itemID })
      end,
    }
  end
  return #entries > 0
end

Pick = function()
  local entry = entries[selected]
  menu:Hide()
  if entry and not InCombatLockdown() then
    Sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
    local ok, err = pcall(entry.run)
    if not ok then
      ns.RecordError("bags menu: " .. tostring(err))
    end
  end
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------

local KEPT = { PADDUP = true, PADDDOWN = true, PAD1 = true, PAD2 = true, PADRSTICK = true }
local kept

menu:SetScript("OnGamePadButtonDown", function(self, button)
  if InCombatLockdown() then
    self:Hide() -- a press can't be passed on from here in a fight
    return
  end
  if not KEPT[button] then
    -- Not ours: on to the game, and the menu goes a frame later (hiding it
    -- now would take the pass-through back before the press went on).
    ns.PassButtonThrough(self, true)
    C_Timer.After(0, function()
      self:Hide()
    end)
    return
  end
  kept = button
  ns.PassButtonThrough(self, false)
  if button == "PADDUP" or button == "PADDDOWN" then
    local index = selected + (button == "PADDUP" and -1 or 1)
    if index < 1 then
      index = #entries
    elseif index > #entries then
      index = 1
    end
    selected = index
    Sound("U_CHAT_SCROLL_BUTTON")
    self:Render()
  elseif button == "PAD1" then
    Pick()
  else
    self:Hide()
  end
end)

menu:SetScript("OnGamePadButtonUp", function(self, button)
  if button == kept then
    kept = nil
    ns.PassButtonThrough(self, false)
  else
    ns.PassButtonThrough(self, true)
  end
end)

menu:SetScript("OnHide", function(self)
  kept = nil
  ns.PassButtonThrough(self, false)
end)

-- Enabled once, out of combat (at load); a hidden frame gets no input.
pcall(menu.EnableGamePadButton, menu, true)

ns.On("PLAYER_REGEN_DISABLED", function()
  menu:Hide()
end)
bags:HookScript("OnHide", function()
  menu:Hide()
end)

---------------------------------------------------------------------------
-- Opening
---------------------------------------------------------------------------

-- From BagSort.lua: R3 let go before its hold was through. True when the
-- menu opened.
function ns.BagR3Tap()
  if menu:IsShown() then
    menu:Hide()
    return true
  end
  if not On() or InCombatLockdown() or not Layout.Usable() or ns.OwnWindowHasController() then
    return false
  end
  -- On a bag item, or on an item in the bank window.
  local inBank = false
  local button, bag, slot = ns.SelectedBagItem()
  if not bag and ns.SelectedBankItem then
    button, bag, slot = ns.SelectedBankItem()
    inBank = bag ~= nil
  end
  local info = bag and C_Container.GetContainerItemInfo(bag, slot)
  if not info or not info.itemID or not Build(bag, slot, info, button, inBank) then
    return false
  end
  selected = 1
  menu:Render()
  Place(button)
  if GameTooltip and GameTooltip:IsShown() then
    GameTooltip:Hide() -- it would lie under or over the menu
  end
  menu:Show()
  Sound("IG_MAINMENU_OPEN")
  return true
end

function ns.BagR3TapOn()
  return On() and Layout.Usable()
end

---------------------------------------------------------------------------
-- The prompt: R3 in the game's legend
---------------------------------------------------------------------------

-- Under the bags the game shows what its buttons do on the selected item
-- (its footer's legend). An addon can't add a prompt to it, so ours is a
-- piece of its own at the legend's end, made to read as the legend going
-- on: no edge between the two, and no rounded corner showing at the join.
-- For that the legend's own background and frame art are faded (SetAlpha,
-- the one thing done to the game's legend here) and ours are drawn once
-- across both, the legend and our piece, in the same art and in the
-- legend's current style: the frame on top, the background on a frame of
-- ours under the legend, so the legend's own prompts stay in front of it. When our piece goes (a fight, a slot with nothing for the
-- menu), the legend's frame comes back. It shows like the game's prompts
-- do: only while the press would do something.
local BORDER_MERGE = 6 -- how far our piece reaches into the legend's end

local prompt = ns.CreatePromptBar(UIParent)
prompt:SetPrompts({ { "PADRSTICK", L["Options"] } })
prompt:Hide()

-- The background across both, under the legend (which lies below the bag
-- window, so nothing of the game's is between).
local back = CreateFrame("Frame", nil, UIParent)
back:Hide()
local backSlot = back:CreateTexture(nil, "BACKGROUND")
backSlot:SetAllPoints()
if not pcall(backSlot.SetAtlas, backSlot, "gamepad-footer-slot-bg") then
  backSlot:SetColorTexture(0, 0, 0, 0.75)
end
if prompt.slot then
  prompt.slot:Hide() -- the piece's own background: the one across both replaces it
end

-- The legend's art while ours stands in for it: region -> the alpha it had.
local faded = {}
local function Fade(region)
  if region and region.SetAlpha then
    if faded[region] == nil then
      faded[region] = region:GetAlpha()
    end
    if region:GetAlpha() ~= 0 then
      region:SetAlpha(0)
    end
  end
end
local function GiveArtBack()
  for region, alpha in pairs(faded) do
    region:SetAlpha(alpha > 0 and alpha or 1)
  end
  wipe(faded)
  back:Hide()
end
prompt:SetScript("OnHide", GiveArtBack)

local function Legend()
  local gameFooter = bags.gamepadFooter
  local legend = gameFooter and gameFooter.inputLegend
  if legend and legend.IsShown and legend:IsShown() and legend:GetLeft() then
    return legend
  end
end

-- Whether the menu would have an entry for what the cursor is on.
local function HasEntries()
  local _, bag, slot = ns.SelectedBagItem()
  local info = bag and C_Container.GetContainerItemInfo(bag, slot)
  if not info or not info.itemID then
    return false
  end
  return not info.hasNoValue or Data.IsLocked(info.itemID)
    or (ns.BankIsOpen ~= nil and ns.BankIsOpen()) or (ns.MailCanAttach ~= nil and ns.MailCanAttach())
    or (ns.WheelPlace ~= nil and C_Item.GetItemSpell ~= nil and C_Item.GetItemSpell(info.itemID) ~= nil)
end

local function UpdatePrompt()
  local legend = bags:IsShown() and On() and Layout.Usable() and not InCombatLockdown()
    and not menu:IsShown() and HasEntries() and Legend()
  if not legend then
    prompt:Hide()
    return
  end
  local container = legend.promptContainerFrame or legend
  -- The legend's scale, and one strata above it: the legend belongs to the
  -- bags, which raise themselves and their children over time, so a frame
  -- level in the same strata ends up under it (as BagBar.lua's header
  -- buttons found). On top, our section's edge lies over the legend's end
  -- and the two read as one bar.
  ns.RaiseAboveBags(prompt, container)
  prompt:SetHeight(container:GetHeight())
  -- At the legend's right end; at its left end where the screen ends.
  local right = container:GetRight() * container:GetEffectiveScale()
  local room = UIParent:GetRight() * UIParent:GetEffectiveScale() - right
  local onRight = room >= (prompt:GetWidth() - BORDER_MERGE) * prompt:GetEffectiveScale()
  prompt:ClearAllPoints()
  if onRight then
    prompt:SetPoint("TOPLEFT", container, "TOPRIGHT", -BORDER_MERGE, 0)
  else
    prompt:SetPoint("TOPRIGHT", container, "TOPLEFT", BORDER_MERGE, 0)
  end
  -- One background and one frame across both, the legend's own faded
  -- meanwhile; the frame in the legend's style (it turns golden with the
  -- focus).
  local border, slot = container.backgroundBorder, container.backgroundSlot
  if border and slot and border.SetAlpha and slot.SetAlpha and prompt.frame and prompt.frame:IsShown() then
    local atlas = border.GetAtlas and border:GetAtlas()
    if atlas then
      pcall(prompt.frame.SetAtlas, prompt.frame, atlas)
    end
    local first, last = container, prompt
    if not onRight then
      first, last = prompt, container
    end
    prompt.frame:ClearAllPoints()
    prompt.frame:SetPoint("TOPLEFT", first, "TOPLEFT")
    prompt.frame:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT")
    back:SetFrameStrata(container:GetFrameStrata())
    back:SetFrameLevel(math.max(0, container:GetFrameLevel() - 1))
    back:ClearAllPoints()
    back:SetPoint("TOPLEFT", first, "TOPLEFT")
    back:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT")
    back:Show()
    Fade(border)
    Fade(slot)
  end
  prompt:Show()
end

-- For TestRun.lua.
function ns.BagsMenuPromptShown()
  return prompt:IsShown()
end

local promptDriver = CreateFrame("Frame", nil, UIParent)
promptDriver:Hide()
local sincePrompt = 0
promptDriver:SetScript("OnUpdate", function(_, elapsed)
  sincePrompt = sincePrompt + elapsed
  if sincePrompt >= 0.1 then
    sincePrompt = 0
    local ok, err = pcall(UpdatePrompt)
    if not ok then
      ns.RecordError("bags menu prompt: " .. tostring(err))
      promptDriver:Hide()
    end
  end
end)
bags:HookScript("OnShow", function()
  promptDriver:Show()
end)
bags:HookScript("OnHide", function()
  promptDriver:Hide()
  prompt:Hide()
end)

ns.RegisterSettingsSection(51.1, "", function(api)
  api.Checkbox(ns.db, "bagMenu", true, L["R3 opens the item menu"],
    L["A short press of the right stick on a bag item opens a small menu: mark it as junk, lock it, move all of its kind to the open bank or mail, or put it on the wheel. Holding R3 still cleans up."])
end, "bags")

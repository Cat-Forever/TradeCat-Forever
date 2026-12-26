if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- The auction house as a window of our own, used with the controller
-- (docs/auction-window-plan.md). This file is the shell: the window in
-- Blizzard's place, its tabs and legend, the controller input, showing and
-- hiding with the auction house. The pages come in the files after it.
--
-- Why a window of our own: buttons added to Blizzard's auction house window
-- while it has the controller's focus (override bindings, catchers passing
-- presses on, its frames changed) taint Blizzard's controller code, and
-- SetPreferredGamepadInteractTarget is then blocked when a window closes
-- (taint log, 2026-11-20; Improved Forever documents the same).
--
-- So here:
--   * Blizzard's window stays open underneath, unseen: closing it would
--     end the auction house session. Nothing of it is called.
--   * The window takes the controller while it has the focus: its own
--     OnGamePadButtonDown keeps the presses (no override bindings), and
--     the sticks, so the character stands still.
--   * Focus is Blizzard's: its hidden window stands for ours in Blizzard's
--     row of windows. Ours has the controller exactly while Blizzard's
--     focus manager (only read) says the UI is focused on its auction
--     house window. L2, R2 and the touchpad are the three presses passed
--     on, so Blizzard moves its focus to the bags or back to the character
--     as for any window; ours then lets the controller go, and takes it
--     again when Blizzard's focus comes back. The shared row of our windows
--     (WindowRow.lua) decides this, and hands the controller to a free
--     window of ours beside it (Chat Links) and back.
--   * Everything it does goes through C_AuctionHouse (proved from addon
--     code with /tradecat ahtest, 2026-11-20).
--
-- Controls, the same on every page: L1/R1 switch the tab, Circle goes back
-- and, on the top level, closes the auction house. Holding R3 shows
-- Blizzard's window for the rest of the visit; opening the auction house
-- again brings ours back. A short press stays the page's (the tooltip), on
-- the release. Not L3: the game starts auto-run on it whoever takes the press
-- (2026-11-25).
--
-- An addon of its own (TradeCat_Auction), loaded when Blizzard's
-- auction house UI loads; it uses the main addon's table
-- (TradeCatNS). Turning it off in the addon list leaves
-- Blizzard's window as it is.
--
-- On unless turned off (Settings > Auction House, /tradecat auction on|off;
-- both in the main addon's AuctionAddon.lua);
-- off shows Blizzard's window untouched. /tradecat auction hide
-- anim|alpha|none picks how Blizzard's window is hidden, to compare under
-- /tradecat record.

-- Blizzard's own labels where it has them, below. Options, the last tab:
-- the window's size (the page is at the end of this file).
local TABS = { "Buy", "Sell", "Auctions", "Market", "Options" }
local TAB_LABELS = {
  Buy = _G.AUCTION_HOUSE_BUY_TAB or _G.BUY or "Buy",
  Sell = _G.AUCTION_HOUSE_SELL_TAB or "Sell",
  Auctions = _G.AUCTION_HOUSE_AUCTIONS_SUB_TAB or _G.AUCTIONS or "Auctions",
  Market = "扫描价格",
  Options = L["Options"],
}
local TITLE = _G.BUTTON_LAG_AUCTIONHOUSE or "Auction House"
local FALLBACK_WIDTH, FALLBACK_HEIGHT = 800, 538 -- Blizzard's window, when it can't be measured
local TABS_HEIGHT = 36
local STATUS_HEIGHT = 26
local TAB_PADDING = 16
local GLYPH_SIZE = ns.PAGE_GLYPH -- the L1/R1 glyphs: one size in every window (Core.lua)
local DIMMED = 0.35
local SHOW_TRIES = 30 -- frames to wait for Blizzard's window to have its place

local function Enabled()
  return ns.db and ns.db.auctionWindow ~= false
end

local function HideMethod()
  local method = ns.db and ns.db.auctionWindowHide
  return (method == "alpha" or method == "none") and method or "anim"
end

local function Note(message)
  if ns.RecordNote then
    ns.RecordNote("ahwindow: " .. message)
  end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------

local window, inset = ns.CreateWindow("TradeCatAuctionWindow", UIParent, TITLE)
window:SetSize(FALLBACK_WIDTH, FALLBACK_HEIGHT)
window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
window:SetFrameStrata("HIGH")
window:SetToplevel(true)
window:SetClampedToScreen(true)
window:EnableMouse(true) -- clicks don't fall through to Blizzard's window
window:Hide()

-- Tabs in a row right of the portrait, the selected one in a pill, the L1
-- and R1 glyphs at either end (as Chat Links, LinksMenu.lua).
local tabs = {}
local tabsWidth = 0
for i, key in ipairs(TABS) do
  local tab = CreateFrame("Button", nil, window)
  local target = key
  tab:SetScript("OnClick", function()
    if not InCombatLockdown() then ns.AuctionWindow.ShowTab(target) end
  end)
  tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  tab.text:SetPoint("CENTER", -2, 0)
  tab.text:SetText(TAB_LABELS[key])
  local width = math.max(tab.text:GetStringWidth(), strlenutf8(TAB_LABELS[key]) * 9) + TAB_PADDING
  tab:SetSize(width, 20)
  tab.x = tabsWidth
  tabsWidth = tabsWidth + width + 8
  tab.pill = ns.CreatePill(tab)
  tabs[i] = tab
end
for _, tab in ipairs(tabs) do
  tab:SetPoint("TOPLEFT", inset.portrait + GLYPH_SIZE + 8 + tab.x, -(inset.top + 6))
end

-- What holding R3 does: a line of text with the button before it, drawn
-- the way Blizzard's footer draws a hold action: its input icon template
-- with the hold ring, which fills while the button is held (as the bags'
-- clean up, BagSort.lua). Without the template, the plain glyph in the text.
--   hint:SetHint(text, key)   key: the button to hold (SWAP_KEY when left
--                             out); false: text alone
--   hint:BeginHold(seconds)   hint:EndHold()
local SWAP_KEY, SWAP_HOLD = "PADRSTICK", 0.5
local HOLD_ICON_SCALE = 0.75

local function CreateHoldHint(parent, font)
  local hint = CreateFrame("Frame", nil, parent)
  hint:SetSize(10, 20)
  local label = hint:CreateFontString(nil, "OVERLAY", font)
  label:SetPoint("RIGHT")
  local ok, icon = pcall(CreateFrame, "Frame", nil, hint, "InputIconTextureFrameTemplate")
  if ok and icon and icon.SetInputKey and icon.SetIsHoldAction and icon.BeginHold and icon.EndHold
    and pcall(function()
      icon:SetInputKey(SWAP_KEY)
      icon:SetIsHoldAction(true)
    end) then
    icon:SetScale(HOLD_ICON_SCALE)
    icon:SetPoint("RIGHT", label, "LEFT", -4 / HOLD_ICON_SCALE, 0)
  else
    if ok and icon then
      icon:Hide()
    end
    icon = nil
  end
  local holding = false
  -- Blizzard's ring goes back to the start the moment its turn is done.
  -- Ours stays at the end of the turn until the button is let go (EndHold),
  -- since the release is what acts: the animation is paused a frame before
  -- it would finish, which keeps everything where it is. The icon is a
  -- frame of our own, made from Blizzard's template.
  local HOLD_STOP_BEFORE = 0.02 -- seconds before the end
  local holdUntil
  hint:SetScript("OnUpdate", function()
    if holdUntil and GetTime() >= holdUntil then
      holdUntil = nil
      if holding and icon and icon.HoldAnim and icon.HoldAnim.Pause then
        pcall(icon.HoldAnim.Pause, icon.HoldAnim)
      end
    end
  end)
  function hint:SetHint(text, key)
    if key == nil then
      key = SWAP_KEY
    end
    local drawn = icon and key and pcall(icon.SetInputKey, icon, key)
    if icon then
      icon:SetShown(drawn and true or false)
    end
    label:SetText((drawn or not key) and text or ("%s %s"):format(ns.KeyGlyph(key, 20), text))
    -- As wide as what it shows, so it can be centered too.
    hint:SetWidth(label:GetStringWidth() + (drawn and (icon:GetWidth() * HOLD_ICON_SCALE + 4) or 0))
  end
  function hint:BeginHold(seconds)
    if icon and not holding then
      holding = true
      icon:BeginHold(seconds)
      holdUntil = GetTime() + math.max(0, seconds - HOLD_STOP_BEFORE)
    end
  end
  function hint:EndHold()
    if icon and holding then
      holding = false
      holdUntil = nil
      icon:EndHold()
      if icon.SetHoldState then -- (also when the turn was kept at its end)
        pcall(icon.SetHoldState, icon, false)
      end
    end
  end
  return hint
end

-- Top right, in the tabs' row.
local holdHint = CreateHoldHint(window, "GameFontDisableSmall")
holdHint:SetPoint("TOPRIGHT", -(inset.right + 8), -(inset.top + 8))

local shoulders = {}
for side, key in pairs({ prev = "PADLSHOULDER", next = "PADRSHOULDER" }) do
  local glyph = window:CreateTexture(nil, "OVERLAY")
  glyph:SetSize(GLYPH_SIZE, GLYPH_SIZE)
  glyph.key = key
  shoulders[side] = glyph
end
shoulders.prev:SetPoint("RIGHT", tabs[1], "LEFT", -4, 0)
shoulders.next:SetPoint("LEFT", tabs[#tabs], "RIGHT", 4, 0)

-- The page area. A page (AuctionBuy.lua and the others) builds its panels
-- inside it; a tab without a page yet shows one empty panel.
local content = CreateFrame("Frame", nil, window)
content:SetPoint("TOPLEFT", inset.left, -(inset.top + TABS_HEIGHT))
content:SetPoint("BOTTOMRIGHT", -inset.right, inset.bottom + STATUS_HEIGHT)

local body = ns.CreateQuestPanel(content)
body:SetAllPoints()
local placeholder = body:CreateFontString(nil, "OVERLAY", "GameFontDisable")
placeholder:SetPoint("CENTER")

-- A line bottom right: what the page has to say ("214 results").
local status = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
status:SetPoint("BOTTOMRIGHT", -(inset.right + 4), inset.bottom + 6)

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

-- ns.AuctionWindow.AddPage(key, page): key is one of TABS. A page is a table:
--   page.Build(parent)        once, the first time it shows: its frames
--                             inside parent (the page area)
--   page.Show() / page.Hide() as its tab is picked and left, and with the
--                             window
--   page.Press(button, held)  a press while the window has the focus (held:
--                             a repeat of a held D-pad direction); true
--                             when it used it. Circle unused closes the
--                             auction house.
--   page.Update()             every frame while the window has the focus
--   page.Hold(button)         optional: seconds when this button is, right
--                             now, to be held and not pressed (nil: an
--                             ordinary press). Then, in place of Press:
--   page.Holding(button, seconds)   the hold began (seconds) or ended
--                             (nil), for the page's hold ring
--   page.Held(button)         let go after the full time. Called in the
--                             release, a button event like the press, so
--                             what the game only allows from one works.
--   page.Prompts()            the legend: { { key, text }, ... }
--   page.Focus(has)           the window got or lost the controller's focus
local pages = {}
local built = {}
ns.AuctionWindow = { content = content }
ns.AuctionWindow.CreateHoldHint = CreateHoldHint -- for a page's own hold (page.Hold)

function ns.AuctionWindow.AddPage(key, page)
  pages[key] = page
end

function ns.AuctionWindow.SetStatus(text)
  status:SetText(text or "")
end

-- The player's money bottom left, as in Blizzard's window, at the size the
-- backpack shows it: the same money frame the bags use
-- (SmallMoneyFrameTemplate, 13 high coins), a frame of our own that keeps
-- itself up to date. Its coins are laid out from its right edge, so its
-- right edge is what is anchored. Without the template, plain text.
local moneyOk, moneyFrame = pcall(CreateFrame, "Frame", "TradeCatAuctionMoney", window, "SmallMoneyFrameTemplate")
local money
if moneyOk and moneyFrame then
  moneyFrame:SetPoint("BOTTOMRIGHT", window, "BOTTOMLEFT", inset.left + 150, inset.bottom + 5)
else
  money = window:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  money:SetPoint("BOTTOMLEFT", inset.left + 4, inset.bottom + 6)
end

local footer = ns.CreatePromptBar(window)
footer:SetPoint("TOPRIGHT", window, "BOTTOMRIGHT", 0, 0)

---------------------------------------------------------------------------
-- Item tooltip
---------------------------------------------------------------------------

-- The tooltip of the item under a page's cursor, beside the window, on the
-- side with more room. R3 on a page turns it off and on (kept).
--
-- Blizzard's shared GameTooltip, as the user asked (2026-11-20). Its
-- controller code uses that tooltip too, and Chat Links got
-- SetPreferredGamepadInteractTarget blocked by touching it (LinksMenu.lua),
-- so a tooltip of our own from the same template is kept as the way back:
-- /tradecat auction tooltip own|blizzard. Watch TAINTED in /tradecat record.
--   ns.AuctionWindow.ShowTooltip(itemKey, link, note)   link: one auction's
--       exact item (gear with its stats); note: a grey line under it
--   ns.AuctionWindow.HideTooltip()
--   ns.AuctionWindow.TooltipOn() / ToggleTooltip()
local ownTooltip = CreateFrame("GameTooltip", "TradeCatAuctionTooltip", UIParent, "GameTooltipTemplate")
ownTooltip:SetFrameStrata("TOOLTIP")
local tooltip = ownTooltip -- the one in use, picked as it is shown
local tooltipFor -- what it shows (the link or the item key), nil while hidden

function ns.AuctionWindow.TooltipOn()
  return ns.db and ns.db.auctionTooltip ~= false
end

function ns.AuctionWindow.ToggleTooltip()
  ns.db.auctionTooltip = not ns.AuctionWindow.TooltipOn()
end

function ns.AuctionWindow.HideTooltip()
  if not tooltipFor then
    return -- not ours to hide: Blizzard's tooltip may be showing something else
  end
  tooltipFor = nil
  if tooltip:GetOwner() == window then
    tooltip:Hide()
  end
end

function ns.AuctionWindow.ShowTooltip(itemKey, link, note)
  local what = (link or "") .. (note or "")
  if what == "" then
    what = itemKey
  end
  -- (still ours: the shared tooltip may have been given to something else)
  if what == tooltipFor and tooltip:IsShown() and tooltip:GetOwner() == window then
    return
  end
  local wanted = (ns.db and ns.db.auctionOwnTooltip) and ownTooltip or GameTooltip
  if wanted ~= tooltip then
    ns.AuctionWindow.HideTooltip()
    tooltip = wanted
  end
  local scale = window:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local roomRight = UIParent:GetRight() - (window:GetRight() or 0) * scale
  local roomLeft = (window:GetLeft() or 0) * scale
  tooltip:SetOwner(window, "ANCHOR_NONE")
  tooltip:ClearAllPoints()
  if roomRight >= roomLeft then
    tooltip:SetPoint("TOPLEFT", window, "TOPRIGHT", 4, 0)
  else
    tooltip:SetPoint("TOPRIGHT", window, "TOPLEFT", -4, 0)
  end
  local ok = link and pcall(tooltip.SetHyperlink, tooltip, link)
  if (not ok or tooltip:NumLines() == 0) and itemKey and tooltip.SetItemKey then
    -- With the level needed to use it, as Blizzard's auction house passes
    -- it: without it the tooltip leaves the "Requires Level" line out.
    local okLevel, level = pcall(C_AuctionHouse.GetItemKeyRequiredLevel, itemKey)
    ok = pcall(tooltip.SetItemKey, tooltip, itemKey.itemID, itemKey.itemLevel or 0, itemKey.itemSuffix or 0,
      okLevel and level or nil)
  end
  if (not ok or tooltip:NumLines() == 0) and itemKey then
    ok = pcall(tooltip.SetItemByID, tooltip, itemKey.itemID)
  end
  if not ok or tooltip:NumLines() == 0 then
    tooltip:Hide()
    tooltipFor = nil
    return
  end
  if note then
    tooltip:AddLine(" ")
    tooltip:AddLine(note, 0.6, 0.6, 0.6, true)
  end
  tooltip:Show()
  tooltipFor = what
end

---------------------------------------------------------------------------
-- State and drawing
---------------------------------------------------------------------------

local tabIndex = 1
local shownPage -- the page showing now
local focused -- the window has the controller (UpdateFocus, below)

local function CurrentPage()
  return pages[TABS[tabIndex]]
end

-- The page of the picked tab, in view; the one before it put away.
local function SyncPage()
  local page = window:IsShown() and CurrentPage() or nil
  if page == shownPage then
    return
  end
  if shownPage then
    shownPage.Hide()
  end
  shownPage = page
  status:SetText("")
  body:SetShown(page == nil)
  if page then
    if not built[page] then
      built[page] = true
      page.Build(content)
    end
    -- The focus as it is now: a page switched to while the bags have the
    -- controller (Square on a bag item) must not show its cursor.
    if page.Focus then
      page.Focus(focused == true)
    end
    page.Show()
  end
end

local function Render()
  for i, tab in ipairs(tabs) do
    local selected = i == tabIndex
    for _, texture in ipairs(tab.pill) do
      texture:SetShown(selected)
    end
    tab.text:SetFontObject(selected and "GameFontHighlight" or "GameFontNormal")
  end
  for side, glyph in pairs(shoulders) do
    local atlas = ns.KeyGlyphAtlas(glyph.key)
    glyph:SetShown(atlas ~= nil)
    if atlas then
      glyph:SetAtlas(atlas)
    end
    local usable = (side == "prev" and tabIndex > 1) or (side == "next" and tabIndex < #tabs)
    glyph:SetAlpha(usable and 1 or DIMMED)
  end
  placeholder:SetText(TAB_LABELS[TABS[tabIndex]])
  holdHint:SetHint(L["Hold: default window"])
  if money then
    money:SetText(GetMoneyString(GetMoney() or 0))
  end
  local prompts = shownPage and shownPage.Prompts and shownPage.Prompts()
  footer:SetPrompts(prompts or { { "PAD2", _G.CLOSE or "Close" } })
end

-- For pages: the legend and money again after something changed.
ns.AuctionWindow.Render = function()
  if window:IsShown() then
    Render()
  end
end

local function SwitchTab(delta)
  local index = tabIndex + delta
  if index < 1 or index > #tabs then
    return -- no wrap-around, as Blizzard's tabs
  end
  tabIndex = index
  PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
  Note("tab " .. TABS[tabIndex])
  SyncPage()
  Render()
end

-- For pages: go to a tab by its key ("Sell"). False while the window is away.
function ns.AuctionWindow.ShowTab(key)
  if not window:IsShown() then
    return false
  end
  for index, tab in ipairs(TABS) do
    if tab == key then
      if index ~= tabIndex then
        tabIndex = index
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
        Note("tab " .. TABS[tabIndex])
        SyncPage()
      end
      Render()
      return true
    end
  end
  return false
end

---------------------------------------------------------------------------
-- Blizzard's window and cursor, unseen while ours is up
---------------------------------------------------------------------------

local hidden = {} -- the frames hidden now

-- hide: from the moment the auction house opens, before ours is up, so
-- Blizzard's window never shows for a moment (it did, 2026-11-20).
-- Blizzard's cursor only until ours is up: from then on the row fades it
-- while one of our windows has the controller (WindowRow.lua), and it shows
-- on the bags when they have it.
local function SyncBlizzard(hide)
  local method = HideMethod()
  local nav = SmartNavigation
  local pointer = nav and nav.Pointer
  for _, frame in ipairs({ AuctionHouseFrame, pointer }) do
    if hide and method ~= "none" and (frame ~= pointer or not window:IsShown()) then
      ns.FadeGameFrame(frame, true, method, "auction")
      hidden[frame] = true
    elseif hidden[frame] then
      ns.FadeGameFrame(frame, false, nil, "auction")
      hidden[frame] = nil
    end
  end
  local state = (hide and "hidden" or "shown") .. " (" .. method .. ")"
  if state ~= hidden.noted then
    hidden.noted = state
    Note("blizzard window " .. state)
  end
end

---------------------------------------------------------------------------
-- Controller input: every press is kept
---------------------------------------------------------------------------

-- Turned on only while the window is up: a frame taking controller buttons
-- takes them from the whole game. Setting the handler turns input on, so
-- it is turned off again right after (Improved Forever's finding).
local taken = false

local function TakeController(on)
  if on == taken or InCombatLockdown() then
    return
  end
  taken = on
  if not on then
    ns.PassButtonThrough(window, false)
  end
  pcall(window.EnableGamePadButton, window, on)
  pcall(window.EnableGamePadStick, window, on)
  Note(on and "controller taken" or "controller let go")
end

-- A held D-pad direction repeats, faster after a while (the timing of the
-- amount picker of the first auction house helpers).
-- R3 (SWAP_KEY) held for SWAP_HOLD swaps our window for Blizzard's, or
-- back (the hold time of the bags' clean up).
local swapSince -- the press of R3 that is still down
local swapReady = false -- it was held long enough
local stoodDown = false -- this visit, Blizzard's window is the one in use

-- R3 came up. Held long enough: Blizzard's window for the rest of the
-- visit (OnHide brings it back into view and lets the controller go); true
-- then. Only on the release, with the button up and the release kept: our
-- window must not go away with the button still down, or the game gets a
-- held button.
local function SwapOnRelease()
  local swap = swapSince ~= nil and (swapReady or GetTime() - swapSince >= SWAP_HOLD)
  swapSince, swapReady = nil, false
  if swap then
    stoodDown = true
    if ns.RecordNote then
      ns.RecordNote("ahwindow: stood down for blizzard's window")
    end
    C_Timer.After(0, function()
      ns.AuctionWindow.StandDown()
    end)
  end
  return swap
end

local REPEATS = { PADDUP = true, PADDDOWN = true, PADDLEFT = true, PADDRIGHT = true }
local REPEAT_DELAY, REPEAT_SLOW, REPEAT_FAST, FAST_AFTER = 0.4, 0.1, 0.05, 1
local heldKey, heldSince, nextRepeat

-- A page's own hold (page.Hold): the button that is down for it.
local pageHold -- { page, button, since, seconds, ready }

local function EndPageHold()
  local hold = pageHold
  pageHold = nil
  if hold and hold.page.Holding then
    hold.page.Holding(hold.button, nil)
  end
  return hold
end

-- Passed on to the game: Blizzard's focus keys (next and previous window,
-- UI focus on / off) and the buttons that open the wheels (Options: the
-- main menu wheel; Create: this addon's feature wheel; the system button).
local PASSED = {
  PADLTRIGGER = true, PADRTRIGGER = true, PADBACK = true,
  PADFORWARD = true, PADSOCIAL = true, PADSYSTEM = true,
}

-- L2/R2 to one of our free windows next in the row (Chat Links): the game's
-- row doesn't have it, so the press is kept and that window takes the
-- controller (WindowRow.lua). To the game's windows they go on to the game.
local keptTrigger

window:SetScript("OnGamePadButtonDown", function(self, button)
  Note("press " .. tostring(button))
  local keep = false
  if button == "PADLTRIGGER" or button == "PADRTRIGGER" then
    keep = ns.WindowRow.Trigger(self, button)
    keptTrigger = keep and button or nil
  end
  if not ns.PassButtonThrough(self, PASSED[button] == true and not keep) then
    return
  end
  if keep then
    return
  elseif button == SWAP_KEY then
    swapSince, swapReady = GetTime(), false -- (UpdateFocus sees the hold through)
    holdHint:BeginHold(SWAP_HOLD)
  elseif button == "PADLSHOULDER" then
    SwitchTab(-1)
  elseif button == "PADRSHOULDER" then
    SwitchTab(1)
  elseif shownPage and shownPage.Hold and shownPage.Hold(button) then
    EndPageHold()
    local seconds = shownPage.Hold(button)
    pageHold = { page = shownPage, button = button, since = GetTime(), seconds = seconds, ready = false }
    if shownPage.Holding then
      shownPage.Holding(button, seconds)
    end
  elseif shownPage and shownPage.Press(button, false) then
    if REPEATS[button] then
      heldKey, heldSince, nextRepeat = button, GetTime(), GetTime() + REPEAT_DELAY
    end
    Render()
  elseif button == "PAD2" then
    -- Ends the session; Blizzard's window and ours close on the event.
    PlaySound(SOUNDKIT.AUCTION_WINDOW_CLOSE)
    C_AuctionHouse.CloseAuctionHouse()
  end
end)
-- A passed press has its release passed too, a kept one kept.
window:SetScript("OnGamePadButtonUp", function(self, button)
  if button == heldKey then
    heldKey = nil
  end
  if pageHold and button == pageHold.button then
    local hold = EndPageHold()
    if hold.page == shownPage and (hold.ready or GetTime() - hold.since >= hold.seconds) then
      shownPage.Held(button)
    end
    Render()
  end
  if button == SWAP_KEY then
    local pressed = swapSince ~= nil
    holdHint:EndHold()
    -- Let go early: a short press, which is the page's (the tooltip).
    if not SwapOnRelease() and pressed and shownPage and shownPage.Press(button, false) then
      Render()
    end
  end
  local kept = button == keptTrigger
  if kept then
    keptTrigger = nil
  end
  ns.PassButtonThrough(self, PASSED[button] == true and not kept)
end)
window:SetScript("OnGamePadStick", function() end)
pcall(window.EnableGamePadButton, window, false)
pcall(window.EnableGamePadStick, window, false)

---------------------------------------------------------------------------
-- A real keyboard, while something of ours is typed into
---------------------------------------------------------------------------

-- The window's own frame takes the keys (no edit box, no keyboard focus
-- taken from the game): typed letters and the keys pressed go to the
-- handler, nothing gets through to the game's bindings meanwhile.
--   ns.AuctionWindow.SetKeyboard(handler)   handler = { Char = fn(text),
--       Key = fn(key) }; nil: the keys are the game's again
local typing

function ns.AuctionWindow.SetKeyboard(handler)
  typing = handler
  window:EnableKeyboard(handler ~= nil)
end

window:SetScript("OnChar", function(_, text)
  if typing and typing.Char then
    typing.Char(text)
    Render()
  end
end)
window:SetScript("OnKeyDown", function(_, key)
  -- (controller buttons have their own handler above)
  if typing and typing.Key and not key:find("^PAD") then
    typing.Key(key)
    Render()
  end
end)
window:EnableKeyboard(false)

---------------------------------------------------------------------------
-- Showing and hiding
---------------------------------------------------------------------------

local open = false -- the auction house session

-- A stand-in in the game's row of windows (WindowRow.lua): ours has the
-- controller while Blizzard's focus is on its own auction house window,
-- which ours stands in for, and none of our free windows (Chat Links)
-- holds it. The row also shows the golden border and the trigger glyph at
-- the bottom edge, as Blizzard's windows show them.
ns.WindowRow.Register(window, {
  standsFor = function()
    return AuctionHouseFrame
  end,
})

local function Focused()
  return ns.WindowRow.Has(window)
end

local function UpdateFocus()
  local now = Focused() and not InCombatLockdown()
  TakeController(now)
  if swapSince then
    if not now then
      swapSince = nil -- the focus went
      holdHint:EndHold()
    elseif ns.IsKeyHeld(SWAP_KEY) == false then
      -- Let go without the release reaching us.
      holdHint:EndHold()
      if SwapOnRelease() then
        return
      end
    elseif not swapReady and GetTime() - swapSince >= SWAP_HOLD then
      swapReady = true -- held long enough: the release swaps
      PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
    end
  end
  if pageHold then
    if not now or pageHold.page ~= shownPage or ns.IsKeyHeld(pageHold.button) == false then
      EndPageHold() -- the focus went, or let go without the release reaching us
    elseif not pageHold.ready and GetTime() - pageHold.since >= pageHold.seconds then
      pageHold.ready = true -- held long enough: the release does it
      PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
    end
  end
  if now and shownPage then
    if heldKey then
      -- A missed release must not keep repeating.
      if ns.IsKeyHeld(heldKey) == false then
        heldKey = nil
      elseif GetTime() >= nextRepeat then
        local held = GetTime() - heldSince
        nextRepeat = GetTime() + (held >= FAST_AFTER and REPEAT_FAST or REPEAT_SLOW)
        if shownPage.Press(heldKey, true) then
          Render()
        end
      end
    end
    if shownPage.Update then
      shownPage.Update()
    end
  else
    heldKey = nil
  end
  if now == focused then
    return
  end
  focused = now
  Note(now and "focused" or "unfocused")
  -- As Blizzard's windows: the legend only with the focus.
  footer:SetShown(now)
  if shownPage and shownPage.Focus then
    shownPage.Focus(now)
  end
end

-- Where Blizzard's window is, its top left corner on that one's, at its
-- size times the one picked for this window (WindowScale.lua, 1 unless
-- changed: then the two cover each other exactly). Bigger than the room
-- under Blizzard's top edge, it moves up as far as a window goes, and it
-- never grows past the screen.
local function Place()
  local blizzard = AuctionHouseFrame
  local Scale = ns.WindowScale
  local factor = Scale and Scale.Factor("auction") or 1
  window:ClearAllPoints()
  if blizzard and blizzard:GetLeft() then
    local base = blizzard:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local up = 0
    window:SetSize(blizzard:GetWidth(), blizzard:GetHeight())
    if Scale then
      factor = Scale.Fit(factor, Scale.MaxFromTop(window) / base)
      -- (all in UIParent's units: the screen's height, Blizzard's top
      -- edge under the screen's, this window's height with its prompts)
      local screen = UIParent:GetHeight()
      local top = screen - blizzard:GetTop() * base
      local over = (window:GetHeight() + Scale.BELOW) * base * factor - (screen - top)
      up = math.max(0, math.min(over, top - Scale.TOP_MIN))
    end
    window:SetScale(base * factor)
    window:SetPoint("TOPLEFT", blizzard, "TOPLEFT", 0, up / (base * factor))
  else
    window:SetSize(FALLBACK_WIDTH, FALLBACK_HEIGHT)
    if Scale then
      factor = Scale.Fit(factor, Scale.MaxFromTop(window, 116))
    end
    window:SetScale(factor)
    window:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16 / factor, -116 / factor)
  end
end

if ns.WindowScale then
  ns.WindowScale.OnChange("auction", function()
    if window:IsShown() and not InCombatLockdown() then
      Place()
    end
  end)
end

local function Show(triesLeft)
  if not open or not Enabled() or stoodDown or InCombatLockdown() or window:IsShown() then
    return
  end
  SyncBlizzard(true)
  -- Where Blizzard's window is, at its size, so the bags sit as always.
  -- It has no place yet in the frame the auction house opens: wait for it.
  local blizzard = AuctionHouseFrame
  triesLeft = triesLeft or SHOW_TRIES
  if not (blizzard and blizzard:GetLeft()) and triesLeft > 0 then
    C_Timer.After(0, function()
      Show(triesLeft - 1)
    end)
    return
  end
  Place()
  -- The auctioneer's face, as Blizzard's window shows it.
  local portrait = window.PortraitContainer and window.PortraitContainer.portrait
  if portrait then
    pcall(SetPortraitTexture, portrait, "npc")
  end
  tabIndex = 1
  window:Show()
end

window:SetScript("OnShow", function()
  Note("shown")
  focused = nil
  SyncBlizzard(true)
  SyncPage()
  Render()
  UpdateFocus()
end)

window:SetScript("OnUpdate", UpdateFocus)

-- (a frame after the release, so the release is done with before the
-- controller is let go)
function ns.AuctionWindow.StandDown()
  if stoodDown then
    window:Hide()
  end
end

window:SetScript("OnHide", function()
  Note("hidden")
  TakeController(false)
  footer:Hide()
  heldKey, swapSince, swapReady, keptTrigger = nil, nil, false, nil
  EndPageHold()
  holdHint:EndHold()
  ns.AuctionWindow.SetKeyboard(nil)
  ns.AuctionWindow.HideTooltip()
  SyncPage()
  SyncBlizzard(false)
end)

-- The auction house opened. Blizzard's auction house UI may only be loading
-- in this event (the first visit), so Show waits for its window.
function ns.AuctionWindow.Opened()
  open = true
  Show()
end
ns.On("AUCTION_HOUSE_SHOW", ns.AuctionWindow.Opened)
ns.On("AUCTION_HOUSE_CLOSED", function()
  open, stoodDown = false, false
  window:Hide()
  SyncBlizzard(false) -- also when ours never got to show
end)
-- While Blizzard's window is the one in use (R3 was held): a line of our
-- own above it says how to get ours back, by opening the auction house
-- again. No button there: one its cursor can reach would need jump
-- overrides and a catcher passing presses on (what tainted its controller
-- code in 1.1), and a button only read (ns.IsKeyHeld) still reaches the
-- game: L3 starts auto-run, R3 pings ("can't ping this"), neither through
-- a binding (2026-11-25).
local back = CreateHoldHint(UIParent, "GameFontHighlightSmall")
back:SetFrameStrata("HIGH")
back:Hide()

back:SetScript("OnShow", function()
  back:SetHint(L["Open the auction house again for the controller window"], false)
  back:ClearAllPoints()
  if AuctionHouseFrame and AuctionHouseFrame:GetLeft() then
    back:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", -6, 4)
  else
    back:SetPoint("TOP", UIParent, "TOP", 0, -80)
  end
end)
-- (shown exactly while Blizzard's window stands in for ours)
window:HookScript("OnShow", function()
  back:Hide()
end)
local function SyncBack()
  back:SetShown(open and stoodDown and Enabled() and not window:IsShown())
end
window:HookScript("OnHide", SyncBack)
ns.On("AUCTION_HOUSE_CLOSED", SyncBack)

-- Controller input can't be switched in combat: step aside before it
-- starts (still allowed then), Blizzard's window back in view.
ns.On("PLAYER_REGEN_DISABLED", function()
  if window:IsShown() then
    TakeController(false)
    window:Hide()
  end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
  Show()
end)
ns.On("PLAYER_MONEY", function()
  if window:IsShown() then
    Render()
  end
end)

-- The setting and the command (in the main addon, AuctionAddon.lua, so
-- they are there before this addon loads): on or off, also while the
-- auction house is open.
function ns.AuctionWindow.SetEnabled(on)
  if on then
    Show()
  else
    window:Hide()
    SyncBlizzard(false)
  end
  SyncBack()
end

-- /tradecat auction hide ...: how Blizzard's window is hidden has changed.
function ns.AuctionWindow.HideChanged()
  if window:IsShown() then
    SyncBlizzard(true)
  end
end

---------------------------------------------------------------------------
-- The Options tab
---------------------------------------------------------------------------

-- The last tab: the window's size, on the page all our windows with tabs
-- share (WindowScale.lua). The window follows every change at once.
do
  local panel, options
  ns.AuctionWindow.AddPage("Options", {
    Build = function(parent)
      panel = ns.CreateQuestPanel(parent)
      panel:SetAllPoints()
      options = ns.WindowScale.Page(panel, "auction")
      options:SetAllPoints()
      panel:Hide()
    end,
    Show = function()
      panel:Show()
      options:Show()
    end,
    Hide = function()
      panel:Hide()
      options:Hide()
    end,
    Press = function(button)
      return options.Press(button)
    end,
    Prompts = function()
      local prompts = options.Prompts()
      table.insert(prompts, { "PAD2", _G.CLOSE or "Close" })
      return prompts
    end,
    Focus = function(has)
      options.SetActive(has)
    end,
  })
end

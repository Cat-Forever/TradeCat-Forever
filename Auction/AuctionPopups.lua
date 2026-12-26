if select(2, ...).inactive then return end
local _, ns = ...

-- The confirm popup of the auction house window (AuctionWindow.lua): a
-- frame of our own in the look of the game's popups, answered like a
-- summon request: Cross presses the first button, Circle the second, their
-- glyphs on the buttons (hidden while a button can't be pressed).
--
-- Not Blizzard's StaticPopup: showing one from addon code runs its
-- controller focus code as ours, one of the causes of the taint error
-- (docs/auction-window-plan.md).
--
-- It takes no input itself. The page showing it hands it its presses first
-- (ns.AuctionPopup.Press), so buying and posting happen inside the press
-- that asks for them, which the game wants a hardware event for.
--
--   ns.AuctionPopup.Show(o)     o = {
--       over = frame,           dimmed behind the popup, the popup centered on it
--       title = text,           the item line
--       text = text,            under it (the price, a notice)
--       note = text,            small, under that (may be nil)
--       accept = label or nil,  the first button; nil: none
--       acceptEnabled = bool,
--       cancel = label,         the second button
--       cancelEnabled = bool,
--       extra = label or nil,   a button on Triangle, left of the second
--                               one, for a popup without a first button
--                               (an error with "Refresh" next to Okay)
--       onAccept = fn, onCancel = fn, onExtra = fn,
--       onAdjust = fn(button, held) } a D-pad press while it is up (a
--                               bid's amount; held: a repeat of a held
--                               direction); nil: the D-pad does nothing
--   ns.AuctionPopup.Update(o)   the same fields, those given replace
--   ns.AuctionPopup.Hide()
--   ns.AuctionPopup.IsShown()
--   ns.AuctionPopup.Press(button, held)   true: the popup is up and took it

local WIDTH = 360
local BUTTON_WIDTH, BUTTON_HEIGHT = 130, 24

local P = {}
ns.AuctionPopup = P

local popup, insets = ns.CreateSkinnedFrame("dialog", "TradeCatAuctionPopup", UIParent)
popup:SetFrameStrata("FULLSCREEN_DIALOG")
popup:SetToplevel(true)
popup:EnableMouse(true)
popup:Hide()

local dim = CreateFrame("Frame", nil, UIParent)
dim:SetFrameStrata("DIALOG")
dim:EnableMouse(true)
dim:Hide()
local dimTexture = dim:CreateTexture(nil, "BACKGROUND")
dimTexture:SetAllPoints()
dimTexture:SetColorTexture(0, 0, 0, 0.6)

local title = popup:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
title:SetPoint("TOP", 0, -(insets.top + 4))
title:SetWidth(WIDTH - insets.left - insets.right - 8)

local text = popup:CreateFontString(nil, "OVERLAY", "GameFontNormal")
text:SetPoint("TOP", title, "BOTTOM", 0, -10)
text:SetWidth(WIDTH - insets.left - insets.right - 8)

local note = popup:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
note:SetPoint("TOP", text, "BOTTOM", 0, -8)
note:SetWidth(WIDTH - insets.left - insets.right - 8)

local function CreateButton(key)
  local button = CreateFrame("Button", nil, popup, "UIPanelButtonTemplate")
  button:SetSize(BUTTON_WIDTH, BUTTON_HEIGHT)
  button.glyph = ns.CreateButtonGlyph(key)
  return button
end

local acceptButton = CreateButton("PAD1")
local cancelButton = CreateButton("PAD2")
local extraButton = CreateButton("PAD4")

local state = {}

local function Layout()
  title:SetText(state.title or "")
  text:SetText(state.text or "")
  note:SetText(state.note or "")
  note:SetShown(state.note ~= nil and state.note ~= "")

  local hasAccept = state.accept ~= nil
  acceptButton:SetShown(hasAccept)
  acceptButton:SetText(state.accept or "")
  acceptButton:SetEnabled(state.acceptEnabled ~= false)
  cancelButton:SetText(state.cancel or _G.CANCEL or "Cancel")
  cancelButton:SetEnabled(state.cancelEnabled ~= false)
  -- (the Triangle button takes the first button's place)
  local hasExtra = not hasAccept and state.extra ~= nil
  extraButton:SetShown(hasExtra)
  extraButton:SetText(state.extra or "")
  acceptButton:ClearAllPoints()
  cancelButton:ClearAllPoints()
  extraButton:ClearAllPoints()
  if hasAccept then
    acceptButton:SetPoint("BOTTOMRIGHT", popup, "BOTTOM", -6, insets.bottom + 4)
    cancelButton:SetPoint("BOTTOMLEFT", popup, "BOTTOM", 6, insets.bottom + 4)
  elseif hasExtra then
    extraButton:SetPoint("BOTTOMRIGHT", popup, "BOTTOM", -6, insets.bottom + 4)
    cancelButton:SetPoint("BOTTOMLEFT", popup, "BOTTOM", 6, insets.bottom + 4)
  else
    cancelButton:SetPoint("BOTTOM", 0, insets.bottom + 4)
  end

  local height = insets.top + 4 + title:GetStringHeight() + 10 + text:GetStringHeight()
  if note:IsShown() then
    height = height + 8 + note:GetStringHeight()
  end
  popup:SetSize(WIDTH, height + 16 + BUTTON_HEIGHT + insets.bottom + 4)

  -- The glyphs after the buttons have their place.
  if hasAccept then
    acceptButton.glyph:ShowOn(acceptButton, popup)
  else
    acceptButton.glyph:Hide()
  end
  cancelButton.glyph:ShowOn(cancelButton, popup)
  if hasExtra then
    extraButton.glyph:ShowOn(extraButton, popup)
  else
    extraButton.glyph:Hide()
  end
end

function P.Show(o)
  wipe(state)
  for key, value in pairs(o) do
    state[key] = value
  end
  local over = state.over or UIParent
  popup:SetScale(over:GetEffectiveScale() / UIParent:GetEffectiveScale())
  popup:ClearAllPoints()
  popup:SetPoint("CENTER", over, "CENTER", 0, 20)
  dim:ClearAllPoints()
  dim:SetAllPoints(over)
  dim:SetShown(over ~= UIParent)
  popup:Show()
  Layout()
end

function P.Update(o)
  if not popup:IsShown() then
    return
  end
  for key, value in pairs(o) do
    state[key] = value
  end
  -- (a field set to false clears it: pairs skips nil)
  for key, value in pairs(state) do
    if value == false and key ~= "acceptEnabled" and key ~= "cancelEnabled" then
      state[key] = nil
    end
  end
  Layout()
end

function P.Hide()
  popup:Hide()
end

function P.IsShown()
  return popup:IsShown()
end

popup:SetScript("OnHide", function()
  dim:Hide()
  acceptButton.glyph:Hide()
  cancelButton.glyph:Hide()
  extraButton.glyph:Hide()
end)

function P.Press(button, held)
  if not popup:IsShown() then
    return false
  end
  if held and not button:find("^PADD") then
    return true
  end
  if button == "PAD1" then
    if state.accept and state.acceptEnabled ~= false and state.onAccept then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      state.onAccept()
    elseif not state.accept and state.cancelEnabled ~= false and state.onCancel then
      -- One button (Okay): Cross presses it too, as in the game's popups.
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      state.onCancel()
    end
  elseif button == "PAD2" then
    if state.cancelEnabled ~= false and state.onCancel then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      state.onCancel()
    end
  elseif button == "PAD4" then
    if not state.accept and state.extra and state.onExtra then
      PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
      state.onExtra()
    end
  elseif state.onAdjust and button:find("^PADD") then
    state.onAdjust(button, held)
  end
  return true -- while it is up, every press is the popup's
end

-- With the mouse, the buttons work as buttons.
acceptButton:SetScript("OnClick", function()
  P.Press("PAD1")
end)
cancelButton:SetScript("OnClick", function()
  P.Press("PAD2")
end)
extraButton:SetScript("OnClick", function()
  P.Press("PAD4")
end)

ns.On("AUCTION_HOUSE_CLOSED", P.Hide)

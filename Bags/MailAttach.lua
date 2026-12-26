if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- Square attaches the selected bag item to the mail while the mailbox is
-- open, the way Square moves items at the bank (BankTransfer.lua). On an
-- item already attached, Square takes it back into the bags.
--
-- Blizzard's Send Mail tab puts Send on Square, so Square is only kept while
-- Blizzard's selection (SmartNavigation) is on an item in your bags or on a
-- filled attachment slot; anywhere else it still sends. The press is caught
-- by the mailbox's catcher frame in Mail.lua, which also keeps Triangle for
-- the recipients; this file says what Square does and shows the hint.
--
-- Attaching is what dragging does: pick the item up
-- (C_Container.PickupContainerItem) and drop it on the first free
-- attachment slot (ClickSendMailItemButton). Neither is protected. Only
-- on the Send Mail tab: switching tabs from here would mean clicking
-- Blizzard's tab from addon code, and addon code inside Blizzard's panels
-- has broken its controller navigation before (see BagSort.lua).

local SQUARE = "PAD3"

local function Enabled()
  local options = ns.db and ns.db.mail
  return options and options.attach ~= false
end

local function MaxAttachments()
  return ATTACHMENTS_MAX_SEND or 12
end

-- Blizzard's attachment slots, kept once found: Target asks for all of
-- them every frame.
local attachmentButtons = {}

local function AttachmentButton(i)
  local button = attachmentButtons[i]
  if not button then
    button = _G["SendMailAttachment" .. i] or (SendMailFrame and SendMailFrame.SendMailAttachments and SendMailFrame.SendMailAttachments[i])
    attachmentButtons[i] = button
  end
  return button
end

local function FreeAttachment()
  for i = 1, MaxAttachments() do
    if not HasSendMailItem(i) then
      return i
    end
  end
end

-- What Square would do with Blizzard's selection: "attach", bag, slot or
-- "detach", attachment index; nil when it isn't on either.
local function Target()
  if not (SendMailFrame and SendMailFrame:IsShown()) or not Enabled() or InCombatLockdown()
    or not ns.UIFocused() then
    return
  end
  local button = ns.NavButton()
  if not button or not button:IsVisible() then
    return
  end
  for i = 1, MaxAttachments() do
    if AttachmentButton(i) == button then
      local index = button.GetID and button:GetID() or 0
      index = index > 0 and index or i
      if HasSendMailItem(index) then
        return "detach", index
      end
      return
    end
  end
  local _, bag, slot = ns.SelectedBagItem()
  if bag then
    return "attach", bag, slot
  end
end

local function Attach(bag, slot)
  local index = FreeAttachment()
  if not index then
    UIErrorsFrame:AddMessage(L["No free attachment slot."], 1, 0.1, 0.1)
    return
  end
  C_Container.PickupContainerItem(bag, slot)
  ClickSendMailItemButton(index)
  if CursorHasItem() then
    ClearCursor() -- the game refused it (soulbound, quest item...): back in the bag
  end
end

-- For BagsMenu.lua ("Attach all"): one bag slot onto the mail being
-- written. False when the Send Mail tab isn't up or no slot is free.
function ns.MailAttachSlot(bag, slot)
  if not (SendMailFrame and SendMailFrame:IsShown()) or InCombatLockdown() or not FreeAttachment() then
    return false
  end
  Attach(bag, slot)
  return true
end

function ns.MailCanAttach()
  return SendMailFrame ~= nil and SendMailFrame:IsShown() and FreeAttachment() ~= nil
end

-- Called by the mailbox catcher on Square. True when Square was ours.
function ns.MailAttachSquare()
  local action, a, b = Target()
  if action == "attach" then
    Attach(a, b)
  elseif action == "detach" then
    ClickSendMailItemButton(a, true) -- what a right-click on the slot does
  else
    return false
  end
  return true
end

---------------------------------------------------------------------------
-- Hint under the selected item: "[Square] Attach" / "[Square] Remove"
---------------------------------------------------------------------------

local hint = ns.CreateButtonHint("TOP", "BOTTOM", 0, -2)

local HINT_TEXTS = { attach = "Attach", detach = "Remove" }

-- Called every frame by the mailbox catcher while it is shown.
function ns.UpdateMailAttachHint()
  local action = Target()
  local button = action and ns.NavButton()
  if not button then
    hint:Hide()
    return
  end
  hint:ShowFor(button, SQUARE, L[HINT_TEXTS[action]])
end

function ns.HideMailAttachHint()
  hint:Hide()
end

function ns.MailAttachEnabled()
  return Enabled()
end

-- With the bags' settings: it acts on the selected bag item. The value
-- stays where 1.x kept it, with the mail's (ns.db.mail.attach).
ns.RegisterSettingsSection(56, ns.L["Mail"], function(api)
  if type(ns.db.mail) ~= "table" then
    ns.db.mail = {}
  end
  api.Checkbox(ns.db.mail, "attach", true, ns.L["Square attaches items at the mailbox"],
    ns.L["On the Send Mail tab, Square attaches the selected bag item to the mail, and takes an attached item back. Anywhere else Square still sends."],
    function()
      if ns.MailRefresh then
        ns.MailRefresh()
      end
    end)
end, "bags")

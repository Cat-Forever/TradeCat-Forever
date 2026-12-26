if select(2, ...).inactive then return end
local _, ns = ...

-- The bank's slots in the bags' slot size and spacing, so the two windows
-- read as one (docs/bags-window-plan.md, step 6).
--
-- The bank stays the game's window. Its slots stay in the game's order, 8
-- to a row, page by page: bank slots are kept in place, people remember
-- where things are, so there are no sections here. What changes with a
-- layout of ours on the bags: each slot's size (the bags' "Slot size") and
-- the distance between slots (the bags' "Spacing"), and the window's height
-- (and width, for big slots) to fit them. With "The game's own" layout the
-- bank is as the game shows it.
--
-- How: a post-hook on the one method that places the bank's slots
-- (BankPanel:GenerateItemSlotsForSelectedTab) anchors them again, plain
-- widget calls on the game's buttons (SetScale, SetPoint) and SetSize on
-- its two frames, as the game does there itself. Nothing of the game's is
-- called and no field of its is written. The grid keeps its rows and
-- columns, so the cursor moves as before.
--
-- The window's size (the bags' "Bank window size") is a plain SetScale on
-- the bank's frame. The game places its panels by their scale
-- (UIParentPanelManager: an anchor's offsets divided by it, a panel's
-- width times it), so the bank keeps its spot and the window beside it
-- follows. The game never scales the bank itself (no checkFit on it).
-- With "The game's own" layout the bank is at the game's size.
--
-- Not done: the game's other bank layout (14 columns, a tab at a time),
-- which Forever doesn't use.

local Layout = ns.BagsLayout
local panel, frame = _G.BankPanel, _G.BankFrame
if not (Layout and panel and frame and panel.GenerateItemSlotsForSelectedTab and panel.EnumerateValidItems) then
  return
end

local CELL = 37
local COLUMNS = 8 -- the game's, with the bank's bags in one grid
-- The game's own places (BankFrameTemplates.lua): the first slot, the
-- distance between slots, the height for six rows or fewer.
local GAME = { left = 47, top = 63, pitchX = 50, pitchY = 47, minRows = 6, height = 460 }
local BELOW = GAME.height - GAME.top - GAME.minRows * GAME.pitchY + (GAME.pitchY - CELL) -- under the last row: 125
local MARGIN = 30 -- at least this much beside the grid

local baseWidth = panel:GetWidth() -- before anything of ours
local styled = false

local function Ours()
  return Layout.Active() and C_Bank ~= nil and C_Bank.ShouldUsePlayerBagsInBank ~= nil
    and C_Bank.ShouldUsePlayerBagsInBank()
end

-- The slots in view, in the game's order: bank bag by bank bag, slot by slot.
local function Slots()
  local order = {}
  for index, tab in ipairs(panel.purchasedBankTabData or {}) do
    order[tab.ID] = index
  end
  local list = {}
  for button in panel:EnumerateValidItems() do
    if button.GetBankTabID and button.GetContainerSlotID and button:IsShown() then
      list[#list + 1] = button
    end
  end
  table.sort(list, function(a, b)
    local bagA, bagB = a:GetBankTabID(), b:GetBankTabID()
    if bagA ~= bagB then
      return (order[bagA] or bagA or 0) < (order[bagB] or bagB or 0)
    end
    return (a:GetContainerSlotID() or 0) < (b:GetContainerSlotID() or 0)
  end)
  return list
end

-- Every slot at scale, the first at left / top from the panel's corner,
-- pitchX / pitchY apart (all in the panel's units). A frame's anchor
-- offsets are in its own scale.
local function Place(list, scale, left, top, pitchX, pitchY)
  for index, button in ipairs(list) do
    local row, column = math.floor((index - 1) / COLUMNS), (index - 1) % COLUMNS
    if math.abs(button:GetScale() - scale) > 0.0005 then
      button:SetScale(scale)
    end
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", panel, "TOPLEFT", (left + column * pitchX) / scale, -(top + row * pitchY) / scale)
  end
end

local function Resize(width, height)
  frame:SetSize(width, height)
  panel:SetSize(width, height)
end

local function Style()
  local list = Slots()
  if Ours() then
    if #list == 0 then
      return
    end
    local scale = (Layout.Get("slot") or 100) / 100
    local spacing = Layout.Get("spacing") or 5
    local pitch = CELL * scale + spacing
    local rows = math.max(GAME.minRows, math.ceil(#list / COLUMNS))
    local grid = COLUMNS * pitch - spacing
    local width = math.max(baseWidth, grid + 2 * MARGIN)
    Place(list, scale, (width - grid) / 2, GAME.top, pitch, pitch)
    Resize(width, GAME.top + rows * pitch - spacing + BELOW)
    styled = true
  elseif styled then
    -- Back to the game's own: where it puts them itself.
    styled = false
    local rows = math.max(GAME.minRows, math.ceil(#list / COLUMNS))
    Place(list, 1, GAME.left, GAME.top, GAME.pitchX, GAME.pitchY)
    Resize(baseWidth, GAME.height + (rows - GAME.minRows) * GAME.pitchY)
  else
    -- Never ours, but a slot from the pool may still have our size.
    for _, button in ipairs(list) do
      if math.abs(button:GetScale() - 1) > 0.0005 then
        button:SetScale(1)
      end
    end
  end
  if ns.UpdateBankMarks then
    ns.UpdateBankMarks()
  end
end

-- The bank's frame at the size picked for it, with a layout of ours; at
-- the game's with "The game's own". While it is open, the corner it hangs
-- from stays where it is: an anchor's offsets are in the frame's own
-- scale. In a fight a protected frame is left alone; the next time the
-- bank opens it gets its size.
local function Rescale()
  if InCombatLockdown() and frame:IsProtected() then
    return
  end
  local wanted = Layout.Active() and math.max(0.3, (Layout.Get("bankScale") or 100) / 100) or 1
  local current = frame:GetScale()
  if math.abs(current - wanted) < 0.0005 then
    return
  end
  local point, relativeTo, relativePoint, x, y = frame:GetPoint(1)
  frame:SetScale(wanted)
  if frame:IsShown() and point and frame:GetNumPoints() == 1 then
    local ratio = current / wanted
    frame:ClearAllPoints()
    frame:SetPoint(point, relativeTo, relativePoint, (x or 0) * ratio, (y or 0) * ratio)
  end
end

-- (the frame's OnShow runs inside its Show, before the game places it)
frame:HookScript("OnShow", Rescale)
ns.OnInit(Rescale)

-- From the game's placing (the hook below) and from BagsLayout.lua when a
-- setting changes.
function ns.UpdateBankLayout()
  Rescale() -- the size, or the layout going to "The game's own" and back
  if not panel:IsVisible() then
    return
  end
  local ok, err = pcall(Style)
  if not ok then
    ns.RecordError("bank layout: " .. tostring(err))
  end
end

hooksecurefunc(panel, "GenerateItemSlotsForSelectedTab", ns.UpdateBankLayout)

-- For the tests: whether the bank's slots are ours now, and how many.
function ns.BankLayoutState()
  local list = Slots()
  return styled, #list, list[1] and list[1]:GetScale() or nil, frame:GetScale()
end

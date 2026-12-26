if select(2, ...).inactive then return end
local _, ns = ...

-- Our own windows in the game's row of windows.
--
-- The game keeps its open windows in a row, left to right by their centers
-- (GamepadMode.FrameControlsManager: shownFrames, FocusPreviousFrame,
-- FocusNextFrame). L2/R2 step along it, stopping at the ends, and the
-- window with the focus has the controller, the golden border and the
-- cursor. That manager is only read here, never called or changed:
-- changing it from addon code taints it, and SetPreferredGamepadInteractTarget
-- is then blocked when a window closes (1.2.0, 1.2.1).
--
-- Our windows come in two kinds:
--   * A stand-in (the auction house window) covers a window of the game's
--     that stays open underneath, unseen. That one keeps its place in the
--     game's row, and the stand-in has the controller exactly while the
--     game's focus is on it.
--   * A free window (Chat Links) has no window of the game's behind it. It
--     isn't in the game's row, so it is placed and focused here: it opens
--     in the first free spot beside the open windows and keeps to it as
--     they open and close; it takes the controller when it opens, L2/R2
--     come to it and go from it as between the game's windows, a window of
--     the game's opening meanwhile takes the controller, and when the last
--     of those closes, it comes back.
--
-- One of our windows has the controller at a time: the free window that
-- holds it, or else the stand-in the game's focus is on. Nothing has it in
-- a fight or under a wheel (the game's main menu, ours).
--
-- What this does for every registered window: the golden border (its
-- FrameGlow) while it has the controller, raised above the others then so
-- its presses reach it first, the game's cursor and the game's border
-- faded meanwhile (ns.FadeGameFrame), and the trigger glyph at its bottom
-- edge while L2 or R2 would bring the controller to it. The window does
-- the rest: its own cursor, prompts and input, from ns.WindowRow.Has.
--
--   ns.WindowRow.Register(frame, opts)
--       opts.standsFor = function returning the game's window it covers
--       (a stand-in); without it a free window. opts.place = false: a free
--       window that places itself.
--   ns.WindowRow.Opened(frame, take) / ns.WindowRow.Closed(frame)
--   ns.WindowRow.Release(frame)   a free window gives the controller back
--                             to the game's focus
--       a free window, from its OnShow and OnHide
--   ns.WindowRow.Has(frame)   whether it has the controller now
--   ns.WindowRow.Trigger(frame, button)   an L2/R2 press that reached one
--       of our windows (the one holding the controller, or a free window
--       taking presses while the game has it): true when the press is kept,
--       false when it goes on to the game, which moves its focus. Every one
--       of our windows that gets the same press gets the same answer.
--   ns.WindowRow.Neighbour(frame, trigger)   whether a window is next to
--       frame on trigger's side (for prompts)
--   ns.WindowRow.Resized(frame)   its size changed (WindowScale.lua): an
--       open free window goes to its spot again
--   ns.WindowRow.Take(frame)   an open free window takes the controller
--       (back from the size panel that was opened on it)

local Row = {}
ns.WindowRow = Row

local SPOT_TOP = -116 -- as the game's windows (the map, the character window)
local SPOT_EDGE, SPOT_GAP = 16, 8
local PLACE_EVERY = 0.2
-- How far a window's own parts may stick out past its edges and still
-- count as the window: the character window's side tabs (its ModeTabs,
-- Reputation, Skills, PvP, ...) sit outside its right edge. Anything
-- further out (a helper frame spanning the screen) is not counted.
local OVERHANG = 150

local entries = {} -- frame -> { frame, standsFor, place, glow, hint, has }
local opened = {} -- the free windows that are open, in the order they opened
local holder -- the free window's entry that has the controller; nil: the game's focus decides

---------------------------------------------------------------------------
-- The game's side, only read
---------------------------------------------------------------------------

local function Manager()
  local controls = GamepadMode and GamepadMode.FrameControlsManager
  return type(controls) == "table" and controls or nil
end

-- The game's window that has its focus, while the game's UI is focused.
local function FocusedGameFrame()
  local controls = Manager()
  return controls and controls.isUIFocused and rawget(controls, "focusedFrame") or nil
end

-- A fight, or a wheel up (the game's main menu, ours): the controller is
-- none of our windows' then.
local function Suspended()
  if InCombatLockdown() then
    return true
  end
  local radial = GamepadRadial
  local wheel = _G.TradeCatMailWheel
  return (radial and radial:IsShown()) or (wheel and wheel:IsShown()) or false
end

-- The parts of a window of the game's that show only while it has the
-- focus: its golden border (FrameGlowTemplate, a few units past its edges)
-- and its trigger hints. Not counted as the window, or a window beside it
-- would move by a few units each time the focus comes and goes.
local FOCUS_PARTS = { "FrameGlow", "LeftJumpHint", "RightJumpHint", "FocusJumpHint" }

local function IsFocusPart(parent, child)
  for _, key in ipairs(FOCUS_PARTS) do
    if rawget(parent, key) == child then
      return true
    end
  end
  return false
end

-- Widens left and right by frame's visible children and theirs that stick
-- out past them, up to OVERHANG.
local function WithOverhang(frame, left, right)
  local scale = frame:GetEffectiveScale()
  local function Visit(parent, depth)
    for _, child in ipairs({ parent:GetChildren() }) do
      if child:IsVisible() and not IsFocusPart(parent, child) then
        local childLeft, childRight = child:GetLeft(), child:GetRight()
        if childLeft and childRight and childRight - childLeft > 1 then
          local ratio = child:GetEffectiveScale() / scale -- in the window's scale
          childLeft, childRight = childLeft * ratio, childRight * ratio
          if childRight > right and childRight - right <= OVERHANG then
            right = childRight
          end
          if childLeft < left and left - childLeft <= OVERHANG then
            left = childLeft
          end
        end
        if depth < 2 then
          Visit(child, depth + 1)
        end
      end
    end
  end
  pcall(Visit, frame, 1)
  return left, right
end

-- frame's left and right edge in UIParent coordinates.
local function Edges(frame, overhang)
  local left, right = frame:GetLeft(), frame:GetRight()
  if not (left and right) then
    return nil
  end
  if overhang then
    left, right = WithOverhang(frame, left, right)
  end
  local ratio = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
  return left * ratio, right * ratio
end

-- The stand-in covering the game's window frame, while it is up.
local function StandInFor(frame)
  for _, entry in pairs(entries) do
    if entry.standsFor and entry.frame:IsShown() and entry.standsFor() == frame then
      return entry
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- The row
---------------------------------------------------------------------------

-- The open windows, the game's and our free ones, each { frame, entry (ours,
-- or the stand-in covering it), left, right } in UIParent coordinates, the
-- game's with their overhanging parts. Built once a frame.
local cachedRow, cachedAt

local function GameFrameCount()
  local count = 0
  local controls = Manager()
  local shown = controls and rawget(controls, "shownFrames")
  if type(shown) == "table" then
    for _, frame in ipairs(shown) do
      if type(frame) == "table" and frame.IsVisible and not entries[frame] and frame:IsVisible() then
        count = count + 1
      end
    end
  end
  return count
end

local function BuildRow()
  local now = GetTime()
  if cachedRow and cachedAt == now then
    return cachedRow
  end
  local row = {}
  local controls = Manager()
  local shown = controls and rawget(controls, "shownFrames")
  if type(shown) == "table" then
    for _, frame in ipairs(shown) do
      if type(frame) == "table" and frame.IsVisible and not entries[frame] and frame:IsVisible() then
        local left, right = Edges(frame, true)
        local standIn = StandInFor(frame)
        -- A stand-in at a size of its own (WindowScale.lua) is wider or
        -- narrower than the window it covers: its edges are the ones seen.
        if standIn then
          local ownLeft, ownRight = Edges(standIn.frame, false)
          if ownLeft then
            left, right = ownLeft, ownRight
          end
        end
        if left then
          table.insert(row, { frame = frame, entry = standIn, left = left, right = right })
        end
      end
    end
  end
  for _, entry in ipairs(opened) do
    if entry.frame:IsShown() then
      local left, right = Edges(entry.frame, false)
      if left then
        table.insert(row, { frame = entry.frame, entry = entry, left = left, right = right })
      end
    end
  end
  cachedRow, cachedAt = row, now
  return row
end

local function Forget()
  cachedRow = nil
end

local function Center(window)
  return (window.left + window.right) / 2
end

local function IsFree(entry)
  return entry ~= nil and not entry.standsFor
end

local function Find(row, frame)
  for _, window in ipairs(row) do
    if window.frame == frame then
      return window
    end
  end
  return nil
end

-- Where the controller is in the row: the free window holding it, or the
-- game's focused window.
local function Position(row)
  if holder then
    return Find(row, holder.frame)
  end
  local focused = FocusedGameFrame()
  return focused and Find(row, focused) or nil
end

-- The window next to from on trigger's side, or nil at that end.
local function NextFrom(row, from, trigger)
  local own = Center(from)
  local best
  for _, window in ipairs(row) do
    if window ~= from then
      local center = Center(window)
      if trigger == "PADLTRIGGER" and center < own and (not best or center > Center(best)) then
        best = window
      elseif trigger == "PADRTRIGGER" and center > own and (not best or center < Center(best)) then
        best = window
      end
    end
  end
  return best
end

---------------------------------------------------------------------------
-- Who has the controller
---------------------------------------------------------------------------

local function SetHolder(entry, sound)
  if holder == entry then
    return
  end
  holder = entry
  if entry then
    entry.frame:Raise()
  end
  if sound then
    PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
  end
end

-- Whether a free window of ours (Chat Links, the bags' options panel) has
-- the controller now: the game's windows under it get no presses of ours.
function Row.FreeHolds()
  return holder ~= nil and holder.frame:IsShown() and not Suspended()
end

function Row.Has(frame)
  local entry = entries[frame]
  if not (entry and frame:IsShown()) or Suspended() then
    return false
  end
  if IsFree(entry) then
    return holder == entry
  end
  if holder then
    return false
  end
  local controls = Manager()
  if not controls then
    return true -- no controller UI: the stand-in just has it
  end
  return controls.isUIFocused == true and controls.focusedFrame == entry.standsFor()
end

-- What an L2/R2 press does (see ns.WindowRow.Trigger).
local function Decide(trigger)
  if Suspended() then
    return false
  end
  local row = BuildRow()
  local from = Position(row)
  if not from then
    return false
  end
  local nextWindow = NextFrom(row, from, trigger)
  if not holder then
    -- The game's focus has it (a window of the game's or a stand-in): a
    -- free window next in the row takes it, else the game moves its focus.
    if nextWindow and IsFree(nextWindow.entry) then
      SetHolder(nextWindow.entry, true)
      return true
    end
    return false
  end
  -- A free window has it.
  if not nextWindow then
    return true -- the end of the row: nothing, as in the game
  end
  if IsFree(nextWindow.entry) then
    SetHolder(nextWindow.entry, true)
    return true
  end
  -- To a window in the game's row: the controller goes back to the game's
  -- focus, which has to be on that window. When the game's focus is on a
  -- window on the other side of the free one, the press, passed on, steps
  -- it across (the game's row has no place for the free window); otherwise
  -- the press is kept, the game's focus being there already (it came from
  -- there). Known gap: with more windows between, the game's step lands
  -- short (its focus can't be set from addon code without tainting it).
  SetHolder(nil, true)
  local focused = FocusedGameFrame()
  local window = focused and focused ~= nextWindow.frame and Find(row, focused)
  if not window then
    return true
  end
  local across = (trigger == "PADLTRIGGER" and Center(window) > Center(from))
    or (trigger == "PADRTRIGGER" and Center(window) < Center(from))
  return not across
end

local decided = {} -- button -> { at = GetTime(), keep }

function Row.Trigger(frame, button)
  if not entries[frame] then
    return false
  end
  local now = GetTime()
  local last = decided[button]
  if last and last.at == now then
    return last.keep -- the same press, passed on to another of our windows
  end
  local keep = Decide(button)
  decided[button] = { at = now, keep = keep }
  return keep
end

function Row.Neighbour(frame, trigger)
  local row = BuildRow()
  local own = Find(row, frame)
  return own ~= nil and NextFrom(row, own, trigger) ~= nil
end

---------------------------------------------------------------------------
-- Placing free windows
---------------------------------------------------------------------------

local function Overlaps(windows, left, right)
  for _, window in ipairs(windows) do
    if left < window.right and right > window.left then
      return true
    end
  end
  return false
end

local function OpenedBefore(entry, other)
  for _, open in ipairs(opened) do
    if open == entry then
      return true
    elseif open == other then
      return false
    end
  end
  return false
end

-- The first free spot from the left (left edge, UIParent coordinates) for
-- entry: after the game's open windows and the free windows opened before
-- it (those keep their places), the left spot when there are none. With no
-- room left, the right edge, overlapping.
local function FreeSpot(entry)
  local windows = {}
  for _, window in ipairs(BuildRow()) do
    if window.entry ~= entry and (not IsFree(window.entry) or OpenedBefore(window.entry, entry)) then
      table.insert(windows, window)
    end
  end
  local ratio = entry.frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local width = entry.frame:GetWidth() * ratio
  local screen = UIParent:GetWidth()
  local candidates = { SPOT_EDGE }
  for _, window in ipairs(windows) do
    table.insert(candidates, window.right + SPOT_GAP)
  end
  table.sort(candidates)
  for _, left in ipairs(candidates) do
    if left + width <= screen - SPOT_EDGE and not Overlaps(windows, left, left + width) then
      return left
    end
  end
  return math.max(SPOT_EDGE, screen - width - SPOT_EDGE)
end

-- A window's top edge (UIParent coordinates): where the game's windows
-- have theirs, or higher for a window that is too tall for the room under
-- that with its prompt bar (at a size above 100%, WindowScale.lua), as far
-- up as a window goes.
local function SpotTop(entry)
  local Scale = ns.WindowScale
  if not Scale then
    return SPOT_TOP
  end
  local ratio = entry.frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local over = (entry.frame:GetHeight() + Scale.BELOW) * ratio - (UIParent:GetHeight() + SPOT_TOP)
  if over <= 0 then
    return SPOT_TOP
  end
  return math.min(-Scale.TOP_MIN, SPOT_TOP + over)
end

-- To the free spot when that changed (a window opened over it, or one
-- before it closed), or always (force: it just opened, or changed its
-- size).
local function Place(entry, force)
  local spot = FreeSpot(entry)
  local left = Edges(entry.frame, false)
  if force or not left or math.abs(spot - left) > 1 then
    local ratio = UIParent:GetEffectiveScale() / entry.frame:GetEffectiveScale()
    entry.frame:ClearAllPoints()
    entry.frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", spot * ratio, SpotTop(entry) * ratio)
    Forget()
  end
end

function Row.Resized(frame)
  local entry = entries[frame]
  Forget()
  if IsFree(entry) and entry.place and frame:IsShown() and not InCombatLockdown() then
    Place(entry, true)
  end
end

---------------------------------------------------------------------------
-- Opening and closing free windows
---------------------------------------------------------------------------

local gameCount = 0

local function Unlist(entry)
  for i, open in ipairs(opened) do
    if open == entry then
      table.remove(opened, i)
      return
    end
  end
end

-- take = false: placed, but the controller stays where it is (the Trader,
-- opening beside the auction house window, which keeps it).
function Row.Opened(frame, take)
  local entry = entries[frame]
  if not IsFree(entry) then
    return
  end
  Unlist(entry)
  table.insert(opened, entry)
  Forget()
  gameCount = GameFrameCount() -- those open now don't take it back
  if entry.place then
    Place(entry, true)
  end
  if take ~= false then
    SetHolder(entry)
  end
end

-- An open free window takes the controller: true when it did.
function Row.Take(frame)
  local entry = entries[frame]
  if IsFree(entry) and frame:IsShown() then
    SetHolder(entry)
    return true
  end
  return false
end

-- A free window hands the controller back to the game's focus: the window
-- of the game's it came from (the Trader opening an item on the auction
-- window's Buy tab).
function Row.Release(frame)
  local entry = entries[frame]
  if entry and holder == entry then
    SetHolder(nil, true)
    return true
  end
  return false
end

function Row.Closed(frame)
  local entry = entries[frame]
  if not IsFree(entry) then
    return
  end
  Unlist(entry)
  Forget()
  if holder == entry then
    SetHolder(nil)
    if GameFrameCount() == 0 and #opened > 0 then
      SetHolder(opened[#opened])
    end
  end
end

-- A window of the game's opened: it gets the controller, as in the game.
-- None left: back to the free window opened last.
local function FollowGameWindows()
  local count = GameFrameCount()
  if count > gameCount and holder then
    SetHolder(nil)
  elseif count == 0 and not holder and #opened > 0 then
    SetHolder(opened[#opened])
  end
  gameCount = count
end

---------------------------------------------------------------------------
-- The looks
---------------------------------------------------------------------------

-- The trigger glyph at a window's bottom edge, as the game shows it on its
-- windows next to the focused one (FrameLeftJumpHintTemplate and the
-- others: 32 units, centered 4 above the bottom edge).
local JUMP_HINTS = {
  { field = "LeftJumpHint", key = "PADLTRIGGER" },
  { field = "RightJumpHint", key = "PADRTRIGGER" },
  { field = "FocusJumpHint", key = "PADBACK" },
}

local function CreateHint(frame)
  local holderFrame = CreateFrame("Frame", nil, frame)
  holderFrame:SetSize(32, 32)
  holderFrame:SetPoint("CENTER", frame, "BOTTOM", 0, 4)
  holderFrame:SetFrameLevel(frame:GetFrameLevel() + 515) -- as the game's
  local texture = holderFrame:CreateTexture(nil, "OVERLAY")
  texture:SetAllPoints()
  texture:Hide()
  return { texture = texture, key = false }
end

local function ShowHint(hint, key)
  if key == hint.key then
    return
  end
  hint.key = key
  local atlas = key and ns.KeyGlyphAtlas(key)
  local texture = hint.texture
  texture:SetShown(atlas ~= nil)
  if atlas then
    texture:SetAtlas(atlas)
    -- The 76x75 glyph art has padding the game draws past the frame
    -- (see ns.CreateButtonGlyph).
    local info = C_Texture.GetAtlasInfo(atlas)
    texture:ClearAllPoints()
    if info and info.width == 76 and info.height == 75 then
      texture:SetPoint("TOPLEFT", -5, 5)
      texture:SetPoint("BOTTOMRIGHT", 5, -5)
    else
      texture:SetAllPoints()
    end
  end
end

-- The trigger that brings the controller to entry now, or nil.
local function HintFor(entry, row, has)
  if has or Suspended() then
    return nil
  end
  if entry.standsFor and not holder then
    -- The game's focus decides: the game's covered window shows the hint
    -- (unseen), the stand-in shows the same.
    local covered = entry.standsFor()
    for _, hint in ipairs(JUMP_HINTS) do
      local frame = covered and covered[hint.field]
      if frame and frame:IsShown() then
        return hint.key
      end
    end
    return nil
  end
  local from = Position(row)
  if not from then
    return nil
  end
  -- (a stand-in is in the row as the game's window it covers, with its entry)
  for _, trigger in ipairs({ "PADLTRIGGER", "PADRTRIGGER" }) do
    local nextWindow = NextFrom(row, from, trigger)
    if nextWindow and nextWindow.entry == entry then
      return trigger
    end
  end
  return nil
end

local fadedGlow -- the game's border faded now

local function GameGlow()
  local focused = FocusedGameFrame()
  if not (focused and focused.GetFocusFrameGlow) then
    return nil
  end
  local ok, glow = pcall(focused.GetFocusFrameGlow, focused)
  return ok and glow or nil
end

local function FadeGameCursor(hide)
  local nav = SmartNavigation
  if nav and nav.Pointer then
    ns.FadeGameFrame(nav.Pointer, hide, "anim", "row")
  end
end

-- Every frame: the controller can move by the game's focus alone (a window
-- of the game's opening, L2/R2 between the game's windows).
local function UpdateLooks()
  local row = BuildRow()
  local anyHas = false
  for frame, entry in pairs(entries) do
    local shown = frame:IsShown()
    local has = shown and Row.Has(frame)
    anyHas = anyHas or has
    if has ~= entry.has then
      entry.has = has
      if entry.glow then
        entry.glow:SetShown(has)
      end
      if has then
        frame:Raise() -- its presses reach it first
      end
    end
    ShowHint(entry.hint, shown and HintFor(entry, row, has) or nil)
  end
  FadeGameCursor(anyHas)
  -- While a free window has it, the game's focused window loses its border.
  local glow = holder and holder.has and GameGlow() or nil
  if glow ~= fadedGlow then
    if fadedGlow then
      ns.FadeGameFrame(fadedGlow, false, "anim", "row")
    end
    if glow then
      ns.FadeGameFrame(glow, true, "anim", "row")
    end
    fadedGlow = glow
  end
end

local driver = CreateFrame("Frame")
local sincePlaced = 0
local looked = false -- the looks are on: something of ours is shown

driver:SetScript("OnUpdate", function(_, elapsed)
  local any = false
  for frame in pairs(entries) do
    if frame:IsShown() then
      any = true
      break
    end
  end
  if not any then
    if looked then
      looked = false
      UpdateLooks() -- everything off
    end
    return
  end
  looked = true
  if not InCombatLockdown() then
    FollowGameWindows()
    sincePlaced = sincePlaced + elapsed
    if sincePlaced >= PLACE_EVERY then
      sincePlaced = 0
      for _, entry in ipairs(opened) do
        if entry.place and entry.frame:IsShown() then
          Place(entry)
        end
      end
    end
  end
  UpdateLooks()
end)

function Row.Register(frame, opts)
  opts = opts or {}
  local entry = {
    frame = frame,
    standsFor = opts.standsFor,
    place = opts.place ~= false,
    glow = frame.FrameGlow or (frame.GetFocusFrameGlow and frame:GetFocusFrameGlow()) or nil,
    hint = CreateHint(frame),
    has = false,
  }
  if entry.glow then
    entry.glow:Hide()
  end
  entries[frame] = entry
end

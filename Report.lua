if select(2, ...).inactive then return end
local addonName, ns = ...
local L = ns.L

-- /tradecat report: what the game blocked this session, as text to copy into
-- a bug report. Every blocked action is listed with the addon the game
-- blamed (Core.lua notes them, ours and everyone else's), so a player sees
-- at once whether a fault is ours or came from another addon. Under them
-- this addon's own Lua errors, and above them what a report needs anyway:
-- our version, the game's build and the addons loaded.
--
-- The report's text is English whatever the game's language: it is read by
-- whoever gets the bug report. Only the window around it is translated.
--
-- The text sits in an edit box of our own, so it can be marked and copied.
-- Our code never gives that box the focus: the player clicks into it, and
-- it then marks all of its text. (Giving an edit box the focus from addon
-- code is what got the game's button sets blocked elsewhere.)

local WIDTH, HEIGHT = 620, 440
local PADDING = 18
local SCROLL_STEP = 40 -- the mouse wheel and the D-pad, a step
local STICK_DEADZONE = 0.3 -- the right stick's scrolling, as in Chat Links
local STICK_MIN_RATE, STICK_MAX_RATE = 80, 600 -- per second, by how far it is pushed
local BAR_WIDTH = 26 -- room for the scrollbar right of the text

local startedAt = date("%H:%M:%S") -- this session: since login or /reload

---------------------------------------------------------------------------
-- The text
---------------------------------------------------------------------------

local function Call(fn, ...)
  if not fn then
    return nil
  end
  local ok, a, b, c = pcall(fn, ...)
  if ok then
    return a, b, c
  end
end

-- The addons loaded right now, by name: { "Name version", ... }.
local function LoadedAddons()
  local api = C_AddOns
  local list = {}
  for index = 1, Call(api and api.GetNumAddOns) or 0 do
    local name = Call(api.GetAddOnInfo, index)
    if name and Call(api.IsAddOnLoaded, index) then
      local version = Call(api.GetAddOnMetadata, index, "Version")
      if not version or version == "" or version:find("^@") then
        version = name:find("^" .. addonName) and ns.version or nil
      end
      list[#list + 1] = version and (name .. " " .. version) or name
    end
  end
  table.sort(list, function(a, b)
    return a:lower() < b:lower()
  end)
  return list
end

local function Times(entry)
  if entry.last and entry.last ~= entry.time then
    return entry.time .. " to " .. entry.last
  end
  return entry.time or "?"
end

-- The report as lines of text.
function ns.ReportLines()
  local lines = {}
  local function Add(text)
    lines[#lines + 1] = text
  end
  local gameVersion, build = GetBuildInfo()
  Add("TradeCat report")
  Add(("Version: %s"):format(ns.version))
  Add(("Game: %s (build %s, interface %s)"):format(tostring(gameVersion), tostring(build), tostring(ns.GetInterface())))
  Add(("Session: since %s, report at %s"):format(startedAt, date("%H:%M:%S")))
  Add("")

  local blocked = ns.BlockedActions()
  if #blocked == 0 then
    Add("Blocked actions this session: none")
  else
    Add(("Blocked actions this session: %d"):format(#blocked))
    for _, entry in ipairs(blocked) do
      Add(("  %dx  %s: %s  (%s%s, %s)"):format(
        entry.count, entry.addon, entry.action,
        entry.event == "ADDON_ACTION_FORBIDDEN" and "forbidden" or "blocked",
        entry.fight and ", in a fight" or "", Times(entry)))
    end
  end
  Add("")

  local errors = ns.db and ns.db.errors or {}
  if #errors == 0 then
    Add("Errors of TradeCat this session: none")
  else
    Add(("Errors of TradeCat this session: %d"):format(#errors))
    for _, entry in ipairs(errors) do
      Add(("  %dx  %s  (%s)"):format(entry.count or 1, tostring(entry.message), tostring(entry.time)))
    end
  end
  Add("")

  local addons = LoadedAddons()
  Add(("Addons loaded: %d"):format(#addons))
  for _, name in ipairs(addons) do
    Add("  " .. name)
  end
  return lines
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local frame = ns.CreateSkinnedFrame("dialog", "TradeCatReport", UIParent)
frame:SetSize(WIDTH, HEIGHT)
frame:SetPoint("CENTER")
ns.WindowScale.Attach("boxes", frame)
frame:SetFrameStrata("DIALOG")
frame:SetClampedToScreen(true)
frame:EnableMouse(true)
frame:SetMovable(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:Hide()
table.insert(UISpecialFrames, frame:GetName()) -- Escape closes it

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", PADDING, -18)
title:SetText(L["Report"])

local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -4, -4)

local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
hint:SetPoint("RIGHT", frame, "RIGHT", -PADDING, 0)
hint:SetJustifyH("LEFT")
hint:SetText(L["Click into the text, copy it with Ctrl+C (Cmd+C on a Mac) and paste it into your bug report."])

local scroll = CreateFrame("ScrollFrame", nil, frame)
scroll:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -12)
scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PADDING - BAR_WIDTH, PADDING)
scroll:EnableMouseWheel(true)

local box = CreateFrame("EditBox", nil, scroll)
box:SetMultiLine(true)
box:SetAutoFocus(false)
box:SetFontObject("ChatFontNormal")
box:SetWidth(WIDTH - 2 * PADDING - BAR_WIDTH)
scroll:SetScrollChild(box)

-- The scrollbar of all our windows, with the right stick's glyph on its
-- thumb: the right stick scrolls, as everywhere.
local scrollBar = ns.CreateScrollIndicator(frame)
scrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 8, 2)
scrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 8, -4)

-- The buttons under the window, as under every window of ours.
local footer = ns.CreatePromptBar(frame)
footer:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", 0, 0)

local text = ""

local function ScrollBy(delta)
  local range = scroll:GetVerticalScrollRange() or 0
  scroll:SetVerticalScroll(math.max(0, math.min(range, (scroll:GetVerticalScroll() or 0) + delta)))
end

scroll:SetScript("OnMouseWheel", function(_, delta)
  ScrollBy(-delta * SCROLL_STEP)
end)

-- The text is for reading and copying: whatever is typed is put back.
box:SetScript("OnTextChanged", function(self, userInput)
  if userInput then
    self:SetText(text)
    self:HighlightText()
  end
end)
box:SetScript("OnEditFocusGained", function(self)
  self:HighlightText()
end)
box:SetScript("OnEscapePressed", function()
  frame:Hide()
end)

-- The right stick scrolls, faster the further it is pushed. Read from the
-- controller every frame, not taken from the game's stick events.
local function ScrollWithStick(elapsed)
  local _, y = ns.RightStick()
  if not y or math.abs(y) < STICK_DEADZONE then
    return
  end
  local push = math.min(1, (math.abs(y) - STICK_DEADZONE) / (1 - STICK_DEADZONE))
  local rate = STICK_MIN_RATE + (STICK_MAX_RATE - STICK_MIN_RATE) * push
  ScrollBy((y > 0 and -1 or 1) * rate * elapsed) -- pushed up: toward the top
end

frame:SetScript("OnUpdate", function(_, elapsed)
  ScrollWithStick(elapsed)
  local visible = scroll:GetHeight() or 0
  local range = scroll:GetVerticalScrollRange() or 0
  scrollBar:Update(scroll:GetVerticalScroll() or 0, visible, visible + range)
  scrollBar:SetStickHint(range > 0)
end)

-- While the window is up the right stick is its own, so scrolling doesn't
-- turn the camera; the left stick goes on to the game (walking), decided
-- per stick event. In a fight that can't be switched: from the moment a
-- fight starts every stick goes on to the game, and the stick still
-- scrolls (it is read, not taken).
local SCROLL_STICKS = { Right = true, Camera = true, Look = true }
frame:SetScript("OnGamePadStick", function(self, stick)
  ns.PassButtonThrough(self, not SCROLL_STICKS[stick])
end)
pcall(frame.EnableGamePadStick, frame, false) -- on only while it shows, out of a fight
ns.On("PLAYER_REGEN_DISABLED", function()
  if frame:IsShown() then
    frame:SetPropagateKeyboardInput(true)
  end
end)

-- Circle closes, as on the game's windows; the D-pad scrolls too.
local catcher = ns.CreateButtonCatcher(function(button)
  if button == "PAD2" then
    frame:Hide()
    return true
  elseif button == "PADDUP" then
    ScrollBy(-SCROLL_STEP)
    return true
  elseif button == "PADDDOWN" then
    ScrollBy(SCROLL_STEP)
    return true
  end
  return false
end)

frame:SetScript("OnShow", function()
  text = table.concat(ns.ReportLines(), "\n")
  box:SetText(text)
  box:SetCursorPosition(0)
  scroll:SetVerticalScroll(0)
  footer:SetPrompts({ { "RSTICK_UPDOWN", L["Scroll"] }, { "PAD2", L["Close"] } })
  if not InCombatLockdown() then
    pcall(frame.EnableGamePadStick, frame, true)
  end
  ns.ReportSeen() -- the wheel's hint has done its job
  catcher:Show()
end)
frame:SetScript("OnHide", function()
  if not InCombatLockdown() then
    pcall(frame.EnableGamePadStick, frame, false)
  end
  catcher:Hide()
end)

function ns.ReportShown()
  return frame:IsShown()
end

-- keep: open it, or leave it open (the wheel's hint); without, a toggle.
function ns.OpenReport(keep)
  if frame:IsShown() then
    if not keep then
      frame:Hide()
    end
    return
  end
  frame:Show()
end

ns.RegisterCommand("report", "what the game blocked this session, as text to copy into a bug report", function()
  ns.OpenReport()
end)

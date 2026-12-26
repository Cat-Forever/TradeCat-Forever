if select(2, ...).inactive then return end
local addonName, ns = ...

ns.name = addonName
-- The addon's table, for the parts that are addons of their own
-- (TradeCat_Auction, loaded with the auction house).
-- Private namespace supplied by the game.
ns.version = C_AddOns.GetAddOnMetadata(addonName, "Version") or "dev"
if ns.version:find("^@") then -- the packager's placeholder, in a checkout
  ns.version = "dev"
end

-- ns.db is TradeCatDB, account-wide. Every feature keeps its
-- settings in its own table there (ns.db.wheel, ns.db.rumble, ...); errors
-- holds this session's errors from this addon (see RecordError), blocked
-- the actions the game blocked this session, of any addon.

---------------------------------------------------------------------------
-- Output
---------------------------------------------------------------------------

function ns.Print(...)
  print("|cff33ff99TradeCat:|r", ...)
end

---------------------------------------------------------------------------
-- Error capture
---------------------------------------------------------------------------

-- Lua errors are not written to disk by the game, so errors from this addon
-- are kept in SavedVariables (errors), deduplicated, for reading after
-- /reload. Errors before SavedVariables load wait in a buffer.

local MAX_ERRORS = 30
local errorBuffer = {}
-- This session's blocked actions of every addon (NoteBlocked, below).
local MAX_BLOCKED = 50
local blockedActions = {}

local function ErrorList()
  return ns.db and ns.db.errors or errorBuffer
end

function ns.RecordError(message, stack)
  message = tostring(message)
  local list = ErrorList()
  for _, entry in ipairs(list) do
    if entry.message == message then
      entry.count = entry.count + 1
      return
    end
  end
  if #list < MAX_ERRORS then
    table.insert(list, {
      message = message,
      stack = stack,
      count = 1,
      time = date("%H:%M:%S"),
    })
  end
end

-- The wheel's hint to the report (Wheel.lua): due while this session has an
-- error of ours that the report has not shown yet. Errors of ours only, a
-- blocked action of ours among them (noted as an error below): for another
-- addon's the hint would send players to us for something we can't fix.
-- Counted by entry, so an error that repeats doesn't bring the hint back.
local troubleSeen = 0

function ns.ReportHintDue()
  return #ErrorList() > troubleSeen
end

function ns.ReportSeen()
  troubleSeen = #ErrorList()
end

do
  local previousHandler = geterrorhandler()
  pcall(seterrorhandler, function(message, ...)
    if type(message) == "string" and message:find(addonName, 1, true) then
      pcall(ns.RecordError, message, debugstack(2))
    end
    return previousHandler(message, ...)
  end)
end

---------------------------------------------------------------------------
-- Client detection
---------------------------------------------------------------------------

-- Forever is interface 16xxx (Classic Era is 11xxx, Retail is 6 digits).
-- WOW_PROJECT_ID is 18 on Forever 1.60.1, but community docs claimed it
-- reports Mainline, so the interface number is the safer check.
function ns.GetInterface()
  return (select(4, GetBuildInfo()))
end

function ns.IsForever()
  local interface = ns.GetInterface()
  return interface >= 16000 and interface < 17000
end

-- Forever hides some values from addons in combat or instances ("secret
-- values"). They can be displayed but not compared or inspected.
function ns.IsSecret(value)
  return issecretvalue ~= nil and issecretvalue(value)
end

-- A unit's whole name, "Muro Donnerbier". In Forever UnitName returns the
-- first name and the surname as two values (where retail returns name and
-- realm), and Blizzard's Camelot NameUtil joins them with the surname
-- separator, a space. A secret name comes back as it is.
function ns.UnitFullName(unit)
  local name, surname = UnitName(unit)
  if not name or ns.IsSecret(name) or ns.IsSecret(surname) or type(surname) ~= "string" or surname == "" then
    return name
  end
  local consts = Constants and Constants.CharacterNameSeparatorConsts
  return name .. (consts and consts.CHARACTERNAME_SURNAME_SEPARATOR or " ") .. surname
end

---------------------------------------------------------------------------
-- Shared helpers
---------------------------------------------------------------------------

ns.FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local function Results(ok, ...)
  if ok then
    return ...
  end
end

-- fn(...)'s results, or nothing when fn is missing or throws: for game
-- functions that differ between clients or refuse secret values.
function ns.Call(fn, ...)
  if fn then
    return Results(pcall(fn, ...))
  end
end

-- True from the moment a fight starts. InCombatLockdown() is still false
-- inside PLAYER_REGEN_DISABLED, the last moment protected changes are
-- allowed, so what must already count as "in combat" there asks this.
local inCombat = false

function ns.CombatLocked()
  return inCombat or InCombatLockdown()
end

-- Blizzard's cursor (SmartNavigation), or nil while addon code may not
-- touch it. The game can forbid the frame for a whole session (seen
-- 2026-11-20 and 2026-12-14): every widget call on it then throws
-- "Attempt to access forbidden object", also IsShown. Its table can still
-- be read, so ask ns.NavButton for the selected button.
local function Forbidden(object)
  return object and object.IsForbidden and object:IsForbidden() or false
end
ns.Forbidden = Forbidden

function ns.Nav()
  local nav = SmartNavigation
  if nav and not Forbidden(nav) then
    return nav
  end
end

-- The button Blizzard's cursor is on, or nil; never a forbidden one (the
-- shop's), which no call of ours may touch.
function ns.NavButton()
  local nav = SmartNavigation
  local button = nav and nav.GetCurrentButton and nav:GetCurrentButton()
  if button and not Forbidden(button) then
    return button
  end
end

-- Whether Blizzard's controller UI has the focus (the cursor is in the
-- windows, not back on the character), and with frame given, whether the
-- focused window is frame or inside it. Blizzard's FrameControlsManager
-- keeps this; its cursor's last button can stay selected after the focus
-- leaves, so asking SmartNavigation alone is not enough.
function ns.UIFocused(frame)
  local manager = GamepadMode and GamepadMode.FrameControlsManager
  if not manager or not manager.isUIFocused then
    return false
  end
  if not frame then
    return true
  end
  local active = manager.GetActiveFrame and manager:GetActiveFrame()
  for _ = 1, 30 do
    if not active then
      return false
    elseif active == frame then
      return true
    end
    active = active:GetParent()
  end
  return false
end

-- fn(bag, slot, info) for every filled slot of the carried bags.
function ns.EachBagItem(fn)
  for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
    for slot = 1, C_Container.GetContainerNumSlots(bag) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info then
        fn(bag, slot, info)
      end
    end
  end
end

---------------------------------------------------------------------------
-- Controller button labels
---------------------------------------------------------------------------

-- Verified on a DualSense: Cross = PAD1, L3/R3 = PADLSTICK/PADRSTICK,
-- PS = PADSYSTEM, Create = PADSOCIAL. The rest follow SDL conventions.
local KEY_LABELS = {
  playstation = {
    PAD1 = "Cross", PAD2 = "Circle", PAD3 = "Square", PAD4 = "Triangle",
    PADLSHOULDER = "L1", PADRSHOULDER = "R1", PADLTRIGGER = "L2", PADRTRIGGER = "R2",
    PADLSTICK = "L3", PADRSTICK = "R3", PADSOCIAL = "Create", PADFORWARD = "Options",
    PADSYSTEM = "PS", PADDUP = "Up", PADDDOWN = "Down", PADDLEFT = "Left", PADDRIGHT = "Right",
  },
  xbox = {
    PAD1 = "A", PAD2 = "B", PAD3 = "X", PAD4 = "Y",
    PADLSHOULDER = "LB", PADRSHOULDER = "RB", PADLTRIGGER = "LT", PADRTRIGGER = "RT",
    PADLSTICK = "LS", PADRSTICK = "RS", PADBACK = "View", PADFORWARD = "Menu",
    PADSOCIAL = "Share", PADSYSTEM = "Guide", PADDUP = "Up", PADDDOWN = "Down", PADDLEFT = "Left", PADDRIGHT = "Right",
  },
  switch = { -- Nintendo's letters sit the other way round: the bottom button is B
    PAD1 = "B", PAD2 = "A", PAD3 = "Y", PAD4 = "X",
    PADLSHOULDER = "L", PADRSHOULDER = "R", PADLTRIGGER = "ZL", PADRTRIGGER = "ZR",
    PADLSTICK = "LS", PADRSTICK = "RS", PADBACK = "Minus", PADFORWARD = "Plus",
    PADSOCIAL = "Capture", PADSYSTEM = "Home", PADDUP = "Up", PADDDOWN = "Down", PADDLEFT = "Left", PADDRIGHT = "Right",
  },
}

local function ControllerName()
  local api = C_GamePad
  if not api then
    return nil
  end
  local id = api.GetActiveDeviceID()
  if not id then
    local all = api.GetAllDeviceIDs()
    id = all and all[1]
  end
  local state = id and api.GetDeviceMappedState(id)
  return state and state.name
end

-- "playstation", "xbox" or "switch". Blizzard's own prompt system knows
-- which icon set is active (Shapes, Letters, Reverse, Generic); the
-- controller's name is the fallback.
function ns.ControllerStyle()
  local manager = InputDeviceIconSetManager
  if manager and manager.GetActiveInputDeviceIconSet then
    local ok, set = pcall(manager.GetActiveInputDeviceIconSet, manager)
    if ok then
      if set == "Shapes" then
        return "playstation"
      elseif set == "Reverse" then
        return "switch"
      elseif set == "Letters" then
        return "xbox"
      end
    end
  end
  local ok, name = pcall(ControllerName)
  if ok and type(name) == "string" then
    if name:find("DualSense") or name:find("DualShock") or name:find("PlayStation") or name:find("PS%d") then
      return "playstation"
    elseif name:find("Switch") or name:find("Nintendo") or name:find("Pro Controller") then
      return "switch"
    end
  end
  return "xbox"
end

-- Name of a PAD* key as printed on the player's controller ("Cross", "A").
local PSEUDO_KEY_LABELS = {
  DPAD = "D-pad", DPAD_UPDOWN = "Up/Down", DPAD_LEFTRIGHT = "Left/Right", RSTICK = "Right stick",
  RSTICK_UPDOWN = "Right stick",
}

function ns.KeyLabel(key)
  if PSEUDO_KEY_LABELS[key] then
    return PSEUDO_KEY_LABELS[key]
  end
  return KEY_LABELS[ns.ControllerStyle()][key] or key
end

-- Button glyphs come from Blizzard's own prompt tables
-- (InputIconTextureSetUtility, Blizzard_SharedXML/InputIcons), which hold
-- the atlas per key for the active icon set: PlayStation, Xbox, Switch or
-- generic, chosen by the game from the connected controller. The keys there
-- are the PAD* names (GamepadConstants.lua), plus DIRPAD* for the D-pad as a
-- whole. Buttons Blizzard has no prompt for (Create/Share, the PS/Xbox
-- button) use the atlas names below, verified against the client's atlas
-- list before use; the printed name is the last resort.
local PSEUDO_KEYS = {
  DPAD = "DIRPAD", DPAD_UPDOWN = "DIRPADVERTICAL", DPAD_LEFTRIGHT = "DIRPADHORIZONTAL",
  RSTICK = "PADRSTICKAXIS", LSTICK = "PADLSTICKAXIS",
}
local EXTRA_GLYPHS = {
  playstation = {
    PADSOCIAL = { "gamepad-ps-create-normal", "gamepad-ps-share-normal" },
    PADSYSTEM = { "gamepad-ps-pslogo-normal" }, PADBACK = { "gamepad-ps-touchpad-normal" },
    PADFORWARD = { "gamepad-ps-options-normal", "gamepad-ps-menu-normal" },
    RSTICK = { "gamepad-ps-stickr-normal" }, LSTICK = { "gamepad-ps-stickl-normal" },
    RSTICK_UPDOWN = { "Gamepad-PS-StickR-UpDown-Normal", "gamepad-ps-stickr-normal" },
  },
  xbox = {
    PADSOCIAL = { "gamepad-xbox1-share-normal" }, PADSYSTEM = { "gamepad-xbox1-xblogo-normal" },
    PADBACK = { "gamepad-xbox1-view-normal" }, PADFORWARD = { "gamepad-xbox1-menu-normal" },
    RSTICK = { "gamepad-xbox1-stick-r-normal" }, LSTICK = { "gamepad-xbox1-stick-l-normal" },
    RSTICK_UPDOWN = { "Gamepad-Xbox1-StickR-UpDown-Normal", "gamepad-xbox1-stick-r-normal" },
  },
  switch = {
    PADSOCIAL = { "gamepad-switch-128x-capture-normal" }, PADSYSTEM = { "gamepad-switch-128x-home-normal" },
    PADBACK = { "gamepad-switch-128x-minus-normal" }, PADFORWARD = { "gamepad-switch-128x-plus-normal" },
    RSTICK = { "gamepad-switch-128x-stick-r-normal" }, LSTICK = { "gamepad-switch-128x-stick-l-normal" },
    RSTICK_UPDOWN = { "gamepad-switch-128x-stick-r-normal" },
  },
}

local function AtlasExists(atlas)
  return type(atlas) == "string" and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) ~= nil
end
ns.AtlasExists = AtlasExists

-- The atlas for a PAD* key (or "DPAD", "RSTICK"), or nil. Footers and
-- hints ask for the same few keys on every redraw, so answers are kept for
-- a second: long enough for a burst of redraws, short enough that another
-- controller's glyphs show up by themselves.
local GLYPH_CACHE_TIME = 1
local glyphCache, glyphCacheAt = {}, 0

local function FindKeyGlyphAtlas(key)
  local util = InputIconTextureSetUtility
  if util and util.GetActiveInputIconButtonTextures then
    local ok, textures = pcall(util.GetActiveInputIconButtonTextures, PSEUDO_KEYS[key] or key)
    local atlas = ok and type(textures) == "table" and textures[1] -- [1] = Normal state
    if AtlasExists(atlas) then
      return atlas
    end
  end
  local extra = EXTRA_GLYPHS[ns.ControllerStyle()]
  for _, atlas in ipairs(extra and extra[key] or {}) do
    if AtlasExists(atlas) then
      return atlas
    end
  end
end

function ns.KeyGlyphAtlas(key)
  local now = GetTime()
  if now - glyphCacheAt > GLYPH_CACHE_TIME then
    wipe(glyphCache)
    glyphCacheAt = now
  end
  local atlas = glyphCache[key]
  if atlas == nil then
    atlas = FindKeyGlyphAtlas(key) or false
    glyphCache[key] = atlas
  end
  return atlas or nil
end

-- Inline glyph for a PAD* key (or "DPAD"), or its printed name when the
-- client has no matching atlas.
function ns.KeyGlyph(key, size)
  local atlas = ns.KeyGlyphAtlas(key)
  if atlas then
    size = size or 22
    return ("|A:%s:%d:%d|a"):format(atlas, size, size)
  end
  return ns.KeyLabel(key)
end

function ns.WheelGlyph(key)
  return ns.KeyGlyph(key, ns.WHEEL_GLYPH)
end

-- The L1/R1 glyphs at the ends of a window's tab row or page name: one
-- size for every window that pages with the shoulder buttons (user,
-- 2026-12-01: they came out too small in one new window after another).
-- A prompt's glyph is 22; these are bigger. Never give such a glyph a size
-- of its own: use ns.PageGlyph(key) for text, ns.PAGE_GLYPH for a texture.
ns.PAGE_GLYPH = 35
-- The button glyphs in the bar under a wheel: ours, and our Triangle on the
-- game's wheel. The game's own glyph there (GamepadRadial's
-- ContextActionSelector.InputIndicator) is 30x30; ours were at a prompt's
-- 22, then at the game's 30, and the user wanted a fifth more on top
-- (2026-12-13). Never give a glyph under a wheel a size of its own:
-- ns.WheelGlyph(key).
ns.WHEEL_GLYPH = 36
-- The right stick's glyph on a scrollbar's thumb (ns.CreateScrollIndicator,
-- Skin.lua), the one scrollbar of all our windows: one size too (user,
-- 2026-12-01: the prompt size, 34, was way too small there).
ns.SCROLL_GLYPH = 48
function ns.PageGlyph(key)
  return ns.KeyGlyph(key, ns.PAGE_GLYPH)
end

-- Whether a key is a controller button (not a keyboard key or mouse
-- button, which the wheel button can be as well: paddles often send keys).
function ns.IsPadKey(key)
  return type(key) == "string" and key:find("PAD", 1, true) ~= nil
end

-- A key as the player reads it: a controller button with its glyph and
-- printed name, a keyboard key or mouse button with the game's name for it
-- ("F7", "CTRL-F7", "Mouse Button 4").
function ns.KeyText(key, size)
  if ns.IsPadKey(key) then
    return ns.KeyGlyph(key, size or 22) .. " " .. ns.KeyLabel(key)
  end
  local ok, text = pcall(GetBindingText, key)
  return ok and type(text) == "string" and text ~= "" and text or key
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local handlers = {}

-- Registering an unknown event throws and aborts the calling file, so every
-- registration goes through this check.
function ns.IsEventValid(event)
  if C_EventUtils and C_EventUtils.IsEventValid then
    return C_EventUtils.IsEventValid(event)
  end
  if eventFrame:IsEventRegistered(event) then
    return true
  end
  local ok = pcall(eventFrame.RegisterEvent, eventFrame, event)
  if ok then
    eventFrame:UnregisterEvent(event)
  end
  return ok
end

-- Subscribe fn(event, ...) to an event. Returns false if the client does not
-- know the event.
function ns.On(event, fn)
  if not ns.IsEventValid(event) then
    return false
  end
  if not handlers[event] then
    handlers[event] = {}
    eventFrame:RegisterEvent(event)
  end
  table.insert(handlers[event], fn)
  return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then
    return
  end
  -- securecallfunction reports an error but carries on, so one broken
  -- handler can't silence the others for the same event.
  for i = 1, #list do
    if securecallfunction then
      securecallfunction(list[i], event, ...)
    else
      list[i](event, ...)
    end
  end
end)

-- First on these events, so every later handler sees the new state.
ns.On("PLAYER_REGEN_DISABLED", function()
  inCombat = true
end)
ns.On("PLAYER_REGEN_ENABLED", function()
  inCombat = false
end)

---------------------------------------------------------------------------
-- Controller buttons a menu doesn't use
---------------------------------------------------------------------------

-- A shown frame with controller buttons enabled gets every button press and
-- the game's bindings get none, so e.g. Blizzard's wheel button did nothing
-- while one of our menus was open. Menus call this on each press: buttons
-- they use stay theirs, the rest go on to the game's bindings.
-- SetPropagateKeyboardInput is restricted in combat. There the press can't
-- go through and this returns false; the menu then closes itself, so the
-- next press reaches the game.
local passingThrough = {}

function ns.PassButtonThrough(frame, pass)
  if InCombatLockdown() then
    return not pass
  end
  if frame:GetPropagateKeyboardInput() ~= pass then
    frame:SetPropagateKeyboardInput(pass)
  end
  passingThrough[frame] = pass or nil
  return true
end

-- Never carry "pass through" into combat, where it can't be switched back:
-- Cross would then also jump while picking in a menu. Combat starting still
-- allows the change.
ns.On("PLAYER_REGEN_DISABLED", function()
  for frame in pairs(passingThrough) do
    frame:SetPropagateKeyboardInput(false)
    passingThrough[frame] = nil
  end
end)

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

local initCallbacks = {}

-- Run fn once SavedVariables are available (ns.db is set).
-- fn runs once the saved settings are there (ns.db). For an addon of ours
-- that loads after this one (TradeCat_Bags) that is at once.
function ns.OnInit(fn)
  if ns.db then
    fn()
    return
  end
  table.insert(initCallbacks, fn)
end

ns.On("ADDON_LOADED", function(_, loadedName)
  if loadedName ~= addonName or ns.db then
    return
  end
  TradeCatDB = TradeCatDB or {}
  ns.db = TradeCatDB
  ns.db.errors = errorBuffer -- start each session fresh, keeping early errors
  ns.db.blocked = blockedActions -- the same: this session's, for reading after /reload
  for i = 1, #initCallbacks do
    initCallbacks[i]()
  end
end)

-- The game blocks some actions from addons (e.g. chat not sent from a button
-- press). It reports that through events, not Lua errors. Every one of
-- this session is noted, whichever addon the game blamed, for /tradecat
-- report (Report.lua): a player sees whether a fault is ours or another
-- addon's. Ours also go to the errors, as before.
local function NoteBlocked(event, blamed, action)
  blamed, action = tostring(blamed), tostring(action)
  for _, entry in ipairs(blockedActions) do
    if entry.addon == blamed and entry.action == action and entry.event == event then
      entry.count = entry.count + 1
      entry.last = date("%H:%M:%S")
      return
    end
  end
  if #blockedActions < MAX_BLOCKED then
    local now = date("%H:%M:%S")
    table.insert(blockedActions, {
      addon = blamed, action = action, event = event, count = 1, time = now, last = now,
      fight = InCombatLockdown() and true or false,
    })
  end
end

function ns.BlockedActions()
  return blockedActions
end

for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
  ns.On(event, function(name, blockedAddon, action)
    NoteBlocked(name, blockedAddon, action)
    if blockedAddon == addonName then
      ns.RecordError(("%s: %s"):format(name, tostring(action)))
      ns.Print(ns.L["the game blocked %s. Type /tradecat report for a text to copy into a bug report."]:format(tostring(action)))
    end
  end)
end

ns.On("PLAYER_LOGIN", function()
  if ns.IsForever() then
    ns.Print(("v%s 已加载。输入 /tcat 打开设置，/tcat scan 扫描拍卖行。"):format(ns.version))
  else
    ns.Print(("v%s loaded on an unsupported client (interface %d); made for WoW: Forever."):format(
      ns.version, ns.GetInterface()))
  end
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

local commands = {}

-- dev = true keeps a command out of /tradecat's list: the probes and logs that
-- are for working on the addon, not for playing. /tradecat dev lists them.
local DEV_COMMANDS = {
  probe = true, gyro = true, uidiff = true, uidump = true, focus = true, glyphs = true, taint = true, watch = true, icons = true, radial = true,
}

function ns.RegisterCommand(name, help, fn, dev)
  commands[name] = { help = help, fn = fn, dev = dev or DEV_COMMANDS[name] or false }
end

local function PrintHelp(dev)
  ns.Print(dev and "developer commands:" or "commands (/tradecat dev lists the developer ones):")
  local names = {}
  for name, command in pairs(commands) do
    if (command.dev or false) == dev then
      table.insert(names, name)
    end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    print(("  /tradecat %s - %s"):format(name, commands[name].help))
  end
end

ns.RegisterCommand("dev", "list the developer commands (probes, logs, tests)", function()
  PrintHelp(true)
end, true)

SLASH_TRADECAT1 = "/tradecat"
SLASH_TRADECAT2 = "/tcat"
SlashCmdList.TRADECAT = function(msg)
  local name, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  if name == "" then ns.OpenSettings(); return end
  local command = commands[name:lower()]
  if command then
    command.fn(rest)
  else
    PrintHelp(false)
  end
end

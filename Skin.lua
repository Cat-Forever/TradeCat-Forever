if select(2, ...).inactive then return end
local _, ns = ...

-- The look of the addon's own windows, taken from the game's own frames so
-- they read as part of Forever's UI instead of an addon on top:
--   "dialog"   the game's popups (StaticPopup): bigger windows and cards
--   "tooltip"  the game's tooltips: small boxes and button hints
--   "menu"     the game's dropdown menus (Blizzard_Menu)
-- The art comes from Blizzard's templates and atlases, looked up at runtime,
-- so whatever this client draws for its own popups and tooltips, ours match.
-- Where a template is missing, the matching backdrop stands in.
--
-- Built the way Blizzard builds its own frames: a tooltip-style frame
-- inherits TooltipBackdropTemplate, a dialog gets a DialogBorder child that
-- shares its frame level (useParentLevel), so the frame's own text and
-- buttons stay on top of the art.
--
-- ns.CreateSkinnedFrame(style, name, parent) returns the frame and the
-- insets of its content: how far in from each edge content can start
-- without touching the border.

local TOOLTIP_INSETS = { left = 10, top = 10, right = 10, bottom = 10 }
local DIALOG_INSETS = { left = 18, top = 16, right = 18, bottom = 16 }

local TOOLTIP_BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true,
  tileSize = 16,
  edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

local DIALOG_BACKDROP = {
  bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true,
  tileSize = 32,
  edgeSize = 24,
  insets = { left = 6, right = 6, top = 6, bottom = 6 },
}

local function HasTemplate(name)
  return C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo(name) ~= nil
end

local function TryCreate(name, parent, template)
  if not HasTemplate(template) then
    return
  end
  local ok, frame = pcall(CreateFrame, "Frame", name, parent, template)
  if ok then
    return frame
  end
  ns.RecordError("skin " .. template .. ": " .. tostring(frame))
end

-- A tooltip's backdrop on a BackdropTemplate frame (the look before
-- Skin.lua, in the game's tooltip colors when it has them).
local function TooltipBackdrop(frame, border)
  frame:SetBackdrop(TOOLTIP_BACKDROP)
  if border then
    frame:SetBackdropColor(0, 0, 0, 0.92)
    frame:SetBackdropBorderColor(unpack(border))
  elseif TOOLTIP_DEFAULT_BACKGROUND_COLOR and TOOLTIP_DEFAULT_COLOR then
    frame:SetBackdropColor(TOOLTIP_DEFAULT_BACKGROUND_COLOR:GetRGB())
    frame:SetBackdropBorderColor(TOOLTIP_DEFAULT_COLOR:GetRGB())
  else
    frame:SetBackdropColor(0, 0, 0, 0.92)
    frame:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  end
end

local function Dialog(frame)
  for _, template in ipairs({ "DialogBorderDarkTemplate", "DialogBorderTemplate" }) do
    if TryCreate(nil, frame, template) then
      return
    end
  end
  frame:SetBackdrop(DIALOG_BACKDROP)
end

-- Blizzard's menu style (MenuStyle1Mixin and MenuVariants): the classic
-- gold-bordered background where the client has it, the retail one
-- otherwise, a gold-edged tooltip as the last resort.
local function Menu(frame)
  if ns.AtlasExists("common-dropdown-classic-bg") then
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    bg:SetAtlas("common-dropdown-classic-bg")
    bg:SetPoint("TOPLEFT", -3, 3)
    bg:SetPoint("BOTTOMRIGHT", 3, -4)
    local fill = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
    fill:SetColorTexture(0, 0, 0, 0.8)
    fill:SetPoint("TOPLEFT", bg, "TOPLEFT", 6, -6)
    fill:SetPoint("BOTTOMRIGHT", bg, "BOTTOMRIGHT", -6, 6)
    return { left = 16, top = 10, right = 16, bottom = 10 }
  elseif ns.AtlasExists("common-dropdown-bg") then
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("common-dropdown-bg")
    bg:SetPoint("TOPLEFT", -10, 3)
    bg:SetPoint("BOTTOMRIGHT", 10, -3)
    bg:SetAlpha(0.925)
    return { left = 8, top = 8, right = 8, bottom = 15 }
  end
  TooltipBackdrop(frame, { 1, 0.82, 0, 1 })
  return { left = 12, top = 10, right = 12, bottom = 10 }
end

function ns.CreateSkinnedFrame(style, name, parent)
  if style == "tooltip" then
    local frame = TryCreate(name, parent, "TooltipBackdropTemplate")
    if frame then
      return frame, TOOLTIP_INSETS
    end
  end
  local frame = CreateFrame("Frame", name, parent, "BackdropTemplate")
  local ok, insets = pcall(function()
    if style == "menu" then
      return Menu(frame)
    elseif style == "tooltip" then
      TooltipBackdrop(frame)
      return TOOLTIP_INSETS
    end
    Dialog(frame)
    return DIALOG_INSETS
  end)
  if not ok then
    ns.RecordError("skin " .. tostring(style) .. ": " .. tostring(insets))
    insets = DIALOG_INSETS
  end
  return frame, insets
end

-- The highlight of a selected row in a list, as on the game's quest log
-- and menus.
function ns.SkinHighlight(texture)
  texture:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
  texture:SetBlendMode("ADD")
end

---------------------------------------------------------------------------
-- The Map & Quest Log's look
---------------------------------------------------------------------------

-- Copied from Forever's WorldMapFrame (/tradecat uidump, 2026-11-11): a metal
-- portrait window (PortraitFrameTemplate: title in the top bar, round
-- portrait in the top left corner, rock background), the quest list as a
-- panel (QuestLog-main-background, the gold QuestLog-frame border with its
-- filigree on top, a shadow at the bottom, a slim scrollbar), search and
-- count fields as pills (common-search-border), and under the window a
-- footer strip with button prompts (gamepad-footer-slot-*: 44 high, prompts
-- 24 high at 10 in, 15 apart, glyph drawn 34 wide around them, gold
-- GameFontNormal labels).

local function GamepadUI()
  return InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled()
end
ns.GamepadUI = GamepadUI

-- A window like the Map & Quest Log. Returns the frame and where content can
-- start: insets.top is below the title bar, insets.portrait how far right
-- of the portrait the top row has to start.
function ns.CreateWindow(name, parent, title, portrait)
  local frame = TryCreate(name, parent, "PortraitFrameTemplate")
  if not frame then
    local insets
    frame, insets = ns.CreateSkinnedFrame("dialog", name, parent)
    local text = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    text:SetPoint("TOP", 0, -14)
    text:SetText(title)
    return frame, { left = insets.left, top = 36, right = insets.right, bottom = insets.bottom, portrait = insets.left }
  end
  pcall(function()
    if frame.SetTitle then
      frame:SetTitle(title)
    elseif frame.TitleContainer and frame.TitleContainer.TitleText then
      frame.TitleContainer.TitleText:SetText(title)
    end
    if portrait then
      if frame.SetPortraitToAsset then
        frame:SetPortraitToAsset(portrait)
      elseif frame.PortraitContainer and frame.PortraitContainer.portrait then
        SetPortraitToTexture(frame.PortraitContainer.portrait, portrait)
      end
    end
  end)
  -- The game hides its windows' close buttons in the controller UI. A child
  -- frame watches for the window showing, so the window's own OnShow stays
  -- free for its file to set.
  local close = frame.CloseButton
  if close then
    local watcher = CreateFrame("Frame", nil, frame)
    watcher:SetScript("OnShow", function()
      close:SetShown(not GamepadUI())
    end)
  end
  return frame, { left = 12, top = 26, right = 12, bottom = 10, portrait = 64 }
end

local function Atlas(texture, atlas)
  if ns.AtlasExists(atlas) then
    texture:SetAtlas(atlas)
    return true
  end
end

-- A list panel like the quest log's. The frame returned is the content
-- area; rows go inside it, the border is drawn over their edges.
function ns.CreateQuestPanel(parent)
  local panel = CreateFrame("Frame", nil, parent)

  local bg = panel:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  if not Atlas(bg, "QuestLog-main-background") then
    bg:SetColorTexture(0, 0, 0, 0.5)
  end

  local shadow = panel:CreateTexture(nil, "BACKGROUND", nil, 1)
  if Atlas(shadow, "QuestLog-Frame-Gradient-bottom") then
    shadow:SetPoint("BOTTOMLEFT", 0, -2)
    shadow:SetPoint("BOTTOMRIGHT", 0, -2)
    shadow:SetHeight(66)
  else
    shadow:Hide()
  end

  local border = CreateFrame("Frame", nil, panel)
  border:SetPoint("TOPLEFT", -3, 7)
  border:SetPoint("BOTTOMRIGHT", 4, -6)
  border:SetFrameLevel(panel:GetFrameLevel() + 20)
  local edge = border:CreateTexture(nil, "BORDER")
  edge:SetAllPoints()
  if Atlas(edge, "QuestLog-frame") then
    local filigree = border:CreateTexture(nil, "ARTWORK")
    if Atlas(filigree, "QuestLog-frame-filigree") then
      filigree:SetSize(48, 19)
      filigree:SetPoint("TOP", 0, 1)
    end
  else
    edge:Hide()
  end
  return panel
end

-- A slim scrollbar beside a panel, as the quest log's (QuestScrollFrame
-- .ScrollBar in the map dump): 8 wide, an arrow at each end (17x11,
-- minimal-scrollbar-arrow-*), the track 19 in from both ends, the thumb
-- sized by how much of the list shows. Blizzard anchors it 8 right of the
-- list, 2 above its top and 4 below its bottom.
-- bar:Update(offset, visible, total) moves the thumb; hidden while
-- everything fits. bar:SetStickHint(shown) shows the quest log's line
-- beside the bar (questlog_line_scrollbar, the list's Edge texture, hidden
-- in the dump while the quest log wasn't focused) and the right stick's
-- glyph riding on the thumb, here while the right stick scrolls the list. Arrows and thumb are textures and plain frames,
-- not buttons, so the game's cursor never stops on them.
local ARROW_INSET = 19

function ns.CreateScrollIndicator(parent)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetWidth(8)
  local function Piece(owner, atlas, layer)
    local texture = owner:CreateTexture(nil, layer or "ARTWORK")
    if not Atlas(texture, atlas) then
      texture:SetColorTexture(1, 1, 1, owner == bar and 0.15 or 0.5)
    end
    return texture
  end
  local function Vertical(owner, prefix, middle)
    local top = Piece(owner, prefix .. "top")
    top:SetSize(8, 8)
    top:SetPoint("TOPLEFT")
    local bottom = Piece(owner, prefix .. "bottom")
    bottom:SetSize(8, 8)
    bottom:SetPoint("BOTTOMLEFT")
    local mid = Piece(owner, middle)
    mid:SetPoint("TOPLEFT", top, "BOTTOMLEFT")
    mid:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT")
  end

  local back = bar:CreateTexture(nil, "ARTWORK")
  back:SetSize(17, 11)
  back:SetPoint("TOP")
  local forward = bar:CreateTexture(nil, "ARTWORK")
  forward:SetSize(17, 11)
  forward:SetPoint("BOTTOM")
  if not (Atlas(back, "minimal-scrollbar-arrow-top") and Atlas(forward, "minimal-scrollbar-arrow-bottom")) then
    back:Hide()
    forward:Hide()
  end

  local track = CreateFrame("Frame", nil, bar)
  track:SetPoint("TOPLEFT", 0, -ARROW_INSET)
  track:SetPoint("BOTTOMRIGHT", 0, ARROW_INSET)
  Vertical(track, "minimal-scrollbar-track-", "!minimal-scrollbar-track-middle")
  local thumb = CreateFrame("Frame", nil, track)
  thumb:SetWidth(8)
  thumb:SetFrameLevel(track:GetFrameLevel() + 1)
  Vertical(thumb, "minimal-scrollbar-small-thumb-", "minimal-scrollbar-small-thumb-middle")

  local edge = bar:CreateTexture(nil, "BACKGROUND")
  edge:SetPoint("TOPLEFT", -10, -2)
  edge:SetPoint("BOTTOMRIGHT", 9, 7)
  if not Atlas(edge, "questlog_line_scrollbar") then
    edge:SetColorTexture(1, 0.82, 0, 0.15)
  end
  edge:Hide()

  -- The right stick's glyph on the thumb, over the thumb's edges, at the
  -- one size all our scrollbars share (ns.SCROLL_GLYPH, Core.lua).
  local glyphFrame = CreateFrame("Frame", nil, thumb)
  glyphFrame:SetSize(24, 24)
  glyphFrame:SetPoint("CENTER")
  glyphFrame:SetFrameLevel(thumb:GetFrameLevel() + 5)
  local glyph = glyphFrame:CreateTexture(nil, "OVERLAY")
  glyph:SetSize(ns.SCROLL_GLYPH, ns.SCROLL_GLYPH)
  glyph:SetPoint("CENTER")
  glyphFrame:Hide()

  function bar:SetStickHint(shown)
    edge:SetShown(shown and true or false)
    local atlas = shown and (ns.KeyGlyphAtlas("RSTICK_UPDOWN") or ns.KeyGlyphAtlas("RSTICK"))
    if atlas then
      glyph:SetAtlas(atlas)
    end
    glyphFrame:SetShown(atlas and true or false)
  end

  function bar:Update(offset, visible, total)
    if total <= visible then
      self:Hide()
      return
    end
    self:Show()
    local height = track:GetHeight()
    local size = math.max(16, height * visible / total)
    local position = (height - size) * offset / (total - visible)
    thumb:SetHeight(size)
    thumb:ClearAllPoints()
    thumb:SetPoint("TOPLEFT", 0, -position)
  end
  bar:Hide()
  return bar
end

-- The rounded field behind the quest log's search box and quest count.
function ns.CreatePill(parent)
  local left = parent:CreateTexture(nil, "BACKGROUND")
  local right = parent:CreateTexture(nil, "BACKGROUND")
  local middle = parent:CreateTexture(nil, "BACKGROUND")
  if not (Atlas(left, "common-search-border-left") and Atlas(right, "common-search-border-right")
      and Atlas(middle, "common-search-border-middle")) then
    left:Hide()
    right:Hide()
    middle:SetColorTexture(1, 1, 1, 0.08)
    middle:SetAllPoints()
    return { middle }
  end
  left:SetSize(8, 20)
  left:SetPoint("LEFT", -5, 0)
  right:SetSize(8, 20)
  right:SetPoint("RIGHT")
  middle:SetHeight(20)
  middle:SetPoint("LEFT", left, "RIGHT")
  middle:SetPoint("RIGHT", right, "LEFT")
  return { left, middle, right }
end

-- The strip of button prompts under a window, as under the Map & Quest Log.
-- bar:SetPrompts({ { "PAD1", "Link in chat" }, ... }) lays it out (an entry
-- { { "PAD3", "PAD2" }, text } shows both glyphs, for two buttons that do
-- the same); anchor
-- it with bar:SetPoint (Blizzard: TOPRIGHT to the window's BOTTOMRIGHT).
local PROMPT_HEIGHT, PROMPT_INSET, PROMPT_GAP, GLYPH_SIZE = 24, 10, 15, 34

function ns.CreatePromptBar(parent)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(PROMPT_HEIGHT + 2 * PROMPT_INSET)
  bar:SetFrameLevel(parent:GetFrameLevel() + 520) -- over the window's metal edge

  local slot = bar:CreateTexture(nil, "BACKGROUND")
  slot:SetAllPoints()
  local frame = bar:CreateTexture(nil, "BORDER")
  frame:SetAllPoints()
  if not (Atlas(slot, "gamepad-footer-slot-bg") and Atlas(frame, "gamepad-footer-slot-frameneutral")) then
    slot:SetColorTexture(0, 0, 0, 0.75)
    frame:Hide()
  end
  bar.slot, bar.frame = slot, frame -- for a bar that extends another (BagsMenu.lua)

  local prompts = {}
  local function Prompt(i)
    local prompt = prompts[i]
    if not prompt then
      prompt = CreateFrame("Frame", nil, bar)
      prompt:SetHeight(PROMPT_HEIGHT)
      prompt.glyph = prompt:CreateTexture(nil, "ARTWORK")
      prompt.glyph:SetSize(GLYPH_SIZE, GLYPH_SIZE)
      prompt.glyph:SetPoint("TOPLEFT", -5, 5)
      prompt.text = prompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      prompts[i] = prompt
    end
    return prompt
  end

  function bar:SetPrompts(list)
    local x = PROMPT_INSET
    for i, entry in ipairs(list) do
      local prompt = Prompt(i)
      -- Two keys that do the same: both glyphs, a slash between them.
      local key, second = entry[1], nil
      if type(key) == "table" then
        key, second = key[1], key[2]
      end
      local atlas = ns.KeyGlyphAtlas(key)
      local secondAtlas = atlas and second and ns.KeyGlyphAtlas(second)
      prompt.text:ClearAllPoints()
      if prompt.second then
        prompt.second:Hide()
        prompt.slash:Hide()
      end
      if secondAtlas then
        if not prompt.second then
          prompt.slash = prompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
          prompt.slash:SetText("/")
          prompt.slash:SetPoint("LEFT", PROMPT_HEIGHT + 2, 0)
          prompt.second = prompt:CreateTexture(nil, "ARTWORK")
          prompt.second:SetSize(GLYPH_SIZE, GLYPH_SIZE)
        end
        local offset = PROMPT_HEIGHT + 2 + prompt.slash:GetStringWidth() + 2
        prompt.glyph:SetAtlas(atlas)
        prompt.glyph:Show()
        prompt.slash:Show()
        prompt.second:SetAtlas(secondAtlas)
        prompt.second:ClearAllPoints()
        prompt.second:SetPoint("TOPLEFT", offset - 5, 5)
        prompt.second:Show()
        prompt.text:SetPoint("LEFT", offset + PROMPT_HEIGHT + 4, 0)
        prompt.text:SetText(entry[2])
        atlas = nil
      elseif atlas then
        prompt.glyph:SetAtlas(atlas)
        prompt.glyph:Show()
        prompt.text:SetPoint("LEFT", PROMPT_HEIGHT + 4, 0)
        prompt.text:SetText(entry[2])
      else
        prompt.glyph:Hide()
        prompt.text:SetPoint("LEFT")
        prompt.text:SetText(ns.KeyLabel(key) .. " " .. entry[2])
      end
      local width = prompt.text:GetStringWidth()
      if secondAtlas then
        width = width + select(4, prompt.text:GetPoint(1))
      elseif atlas then
        width = width + PROMPT_HEIGHT + 4
      end
      prompt:SetWidth(width)
      prompt:ClearAllPoints()
      prompt:SetPoint("TOPLEFT", x, -PROMPT_INSET)
      prompt:Show()
      x = x + width + PROMPT_GAP
    end
    for i = #list + 1, #prompts do
      prompts[i]:Hide()
    end
    self:SetWidth(x - PROMPT_GAP + PROMPT_INSET)
  end
  return bar
end

---------------------------------------------------------------------------
-- Button hints and button catchers
---------------------------------------------------------------------------

-- A small box that names a controller button next to what it acts on, like
-- "[Square] To bank" under the selected item. point, relativePoint, x and y
-- say where it sits on its anchor. hint:ShowFor(anchor, key, text) is cheap
-- enough to call every frame: the glyph, width and anchor are only worked
-- out again when the hint was hidden or one of the three changed.
function ns.CreateButtonHint(point, relativePoint, x, y)
  local hint = ns.CreateSkinnedFrame("tooltip", nil, UIParent)
  hint:SetFrameStrata("DIALOG")
  hint:SetSize(10, 32)
  hint:SetScale(0.65)
  hint:Hide()

  local label = hint:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  label:SetPoint("CENTER")

  local shownAnchor, shownKey, shownText

  function hint:ShowFor(anchor, key, text)
    if self:IsShown() and anchor == shownAnchor and key == shownKey and text == shownText then
      return
    end
    shownAnchor, shownKey, shownText = anchor, key, text
    -- key nil: text is the whole line, glyphs and all (ns.KeyGlyph(key, 24)).
    label:SetText(key and (ns.KeyGlyph(key, 24) .. " " .. text) or text)
    self:SetWidth(label:GetStringWidth() + 24)
    self:ClearAllPoints()
    self:SetPoint(point, anchor, relativePoint, x, y)
    self:Show()
  end
  return hint
end

-- An invisible frame that takes controller presses while it is shown, keeps
-- the ones onDown(button) returns true for and passes the rest on to the
-- game's bindings. It sits here with the frame builders but relies on
-- ns.PassButtonThrough from Core.lua. catcher.kept is the button whose press
-- was kept, until its release. While a wheel is up (the game's main menu,
-- ours) or a window of ours has the controller, it keeps nothing.
function ns.OwnWindowHasController()
  return (ns.SettingsWindowHasController ~= nil and ns.SettingsWindowHasController())
    or (ns.WindowRow ~= nil and ns.WindowRow.FreeHolds ~= nil and ns.WindowRow.FreeHolds())
    or false
end

function ns.CreateButtonCatcher(onDown)
  local catcher = CreateFrame("Frame", nil, UIParent)
  catcher:SetFrameStrata("DIALOG")
  catcher:SetSize(1, 1)
  catcher:SetPoint("TOPLEFT")
  catcher:Hide()

  -- Which file made it, for /tradecat record (Record.lua).
  catcher.origin = "?"
  for file, line in (debugstack(2, 4, 0) or ""):gmatch("([%w_]+%.lua)%]?:(%d+)") do
    if file ~= "Skin.lua" then
      catcher.origin = file .. ":" .. line
      break
    end
  end
  ns.catchers = ns.catchers or {}
  table.insert(ns.catchers, catcher)

  catcher:SetScript("OnGamePadButtonDown", function(self, button)
    -- A wheel over the windows owns the controller: every press is its
    -- own (L1/R1 turn its pages, Cross and Square act on its slots), and a
    -- catcher above it would take them first.
    -- So does a window of ours that has it (the settings window, Chat
    -- Links): the catchers sit above it, and the bags' L1/R1 would never
    -- reach its tabs.
    local wheel = ns.AnyWheelShown ~= nil and ns.AnyWheelShown()
    local used = not wheel and not ns.OwnWindowHasController() and onDown(button) and true or false
    if ns.RecordNote then
      ns.RecordNote(("catcher %s %s %s"):format(self.origin, button, used and "KEPT" or "passed"))
    end
    -- Not when onDown hid the catcher: OnHide has already let go of
    -- everything, and no release will come to clear this again.
    if used and self:IsShown() then
      self.kept = button
    end
    -- In combat the press can't be passed on: step aside.
    if not ns.PassButtonThrough(self, not used) then
      self:Hide()
    end
  end)

  -- The release of a kept press is kept too. A press that went through must
  -- have its release go through as well, or Blizzard's navigation would
  -- think a D-pad button is still held and keep moving.
  catcher:SetScript("OnGamePadButtonUp", function(self, button)
    if ns.RecordNote then
      ns.RecordNote(("catcher %s %s up %s"):format(self.origin, button, button == self.kept and "KEPT" or "passed"))
    end
    if button == self.kept then
      self.kept = nil
      ns.PassButtonThrough(self, false)
    else
      ns.PassButtonThrough(self, true)
    end
  end)

  catcher:SetScript("OnHide", function(self)
    self.kept = nil
    ns.PassButtonThrough(self, false)
  end)

  -- Enabled once, out of combat (at load); a hidden frame gets no input.
  pcall(catcher.EnableGamePadButton, catcher, true)
  return catcher
end

---------------------------------------------------------------------------
-- Button glyphs
---------------------------------------------------------------------------

-- A controller glyph left of a Blizzard button's text, as Blizzard's
-- GamepadMode.AddGamepadIconToButton draws it on the professions window's
-- Create and on its own popups' buttons: 0.8 of the button's height, the
-- text moved right by half the glyph's width, hidden while the button is
-- disabled (FrameReformUtility.lua). Blizzard's function replaces the
-- button's OnEnable and OnDisable scripts, which from addon code would taint
-- the button, so this is our own texture above the auction window or
-- popup, anchored to the button's text.
-- glyph:ShowOn(button, over) is cheap enough to call every frame;
-- glyph:Hide() puts the text back.
local GLYPH_HEIGHT_RATIO = 0.8
local GLYPH_GAP = 3
local LARGE_ATLAS_WIDTH, LARGE_ATLAS_HEIGHT, LARGE_PADDING = 76, 75, 5 -- as Blizzard's
local STRATA_ABOVE = {
  BACKGROUND = "LOW", LOW = "MEDIUM", MEDIUM = "HIGH", HIGH = "DIALOG",
  DIALOG = "FULLSCREEN", FULLSCREEN = "FULLSCREEN_DIALOG", FULLSCREEN_DIALOG = "TOOLTIP",
}

function ns.CreateButtonGlyph(key)
  local glyph = CreateFrame("Frame", nil, UIParent)
  glyph:Hide()
  glyph.texture = glyph:CreateTexture(nil, "OVERLAY")
  glyph.texture:SetAllPoints()

  local shiftedText -- the font string moved right for the glyph, or nil
  local textPoint -- its own anchor before that, to put back

  local function PutTextBack()
    if shiftedText then
      shiftedText:ClearAllPoints()
      shiftedText:SetPoint(unpack(textPoint))
      shiftedText, textPoint = nil, nil
    end
  end

  glyph:SetScript("OnHide", PutTextBack)

  function glyph:ShowOn(button, over)
    local atlas = ns.KeyGlyphAtlas(key)
    if not atlas or not button or not button:IsVisible() or not button:IsEnabled() then
      self:Hide()
      return
    end
    local text = button:GetFontString()
    if shiftedText and shiftedText ~= text then
      PutTextBack()
    end
    if over then
      self:SetScale(over:GetEffectiveScale() / UIParent:GetEffectiveScale())
      self:SetFrameStrata(STRATA_ABOVE[over:GetFrameStrata()] or "HIGH")
    end
    local size = math.floor(button:GetHeight() * GLYPH_HEIGHT_RATIO)
    self:SetSize(size, size)
    self.texture:SetAtlas(atlas)
    -- Forever's newer glyph art sits on a 76x75 canvas with padding around
    -- it; Blizzard draws those LARGE_PADDING past the icon frame on every
    -- side (InputIconTextureMixin:ApplyTextureLayout), so the glyph itself
    -- matches the older art.
    local info = C_Texture.GetAtlasInfo(atlas)
    self.texture:ClearAllPoints()
    if info and info.width == LARGE_ATLAS_WIDTH and info.height == LARGE_ATLAS_HEIGHT then
      self.texture:SetPoint("TOPLEFT", -LARGE_PADDING, LARGE_PADDING)
      self.texture:SetPoint("BOTTOMRIGHT", LARGE_PADDING, -LARGE_PADDING)
    else
      self.texture:SetAllPoints()
    end
    self:ClearAllPoints()
    if text then
      if shiftedText ~= text then
        local point, relativeTo, relativePoint, x, y = text:GetPoint(1)
        textPoint = { point or "CENTER", relativeTo or button, relativePoint or "CENTER", x or 0, y or 0 }
        text:ClearAllPoints()
        text:SetPoint("CENTER", button, "CENTER", (size + GLYPH_GAP) / 2, 0)
        shiftedText = text
      end
      self:SetPoint("RIGHT", text, "LEFT", -GLYPH_GAP, 0)
    else
      self:SetPoint("CENTER", button, "CENTER")
    end
    self:Show()
  end

  return glyph
end

---------------------------------------------------------------------------
-- Hiding one of the game's frames without closing it
---------------------------------------------------------------------------

-- ns.FadeGameFrame(region, hide, method, owner): draws one of the game's
-- frames at alpha 0 while one of our windows stands in for it (the auction
-- house window, AuctionWindow.lua), and puts it back.
--   "anim"   an alpha animation of ours aimed at the frame (SetTarget),
--            looping at 0: the frame's own alpha is never written. Improved
--            Forever's way (its Focus.lua): a property of the game's frames
--            set from addon code is said to taint them.
--   "alpha"  the frame's own alpha set to 0 and back to 1.
-- Both are kept to compare with /tradecat record (docs/auction-window-plan.md,
-- open questions). A frame is put back the way it was hidden.
-- owner: who wants it hidden (a name). Several can hide the same frame (the
-- game's cursor: the auction house window and Chat Links); it shows again
-- only when the last of them puts it back.
local fader = CreateFrame("Frame")
local fades = {} -- region -> { group = our animation group, method = how it is hidden now, owners = owner -> method }

local function ApplyFade(region, state, method)
  if state.method == method then
    return
  end
  -- Put back what the last method did.
  if state.method == "anim" and state.group then
    state.group:Stop()
  elseif state.method == "alpha" then
    region:SetAlpha(1)
  end
  state.method = nil
  if method == "anim" then
    if not state.group then
      local ok, group = pcall(function()
        local g = fader:CreateAnimationGroup()
        local alpha = g:CreateAnimation("Alpha")
        alpha:SetTarget(region)
        alpha:SetFromAlpha(0)
        alpha:SetToAlpha(0)
        alpha:SetDuration(3600)
        g:SetLooping("REPEAT")
        return g
      end)
      state.group = ok and group or nil
    end
    if state.group then
      state.group:Play()
      state.method = "anim"
    end
  elseif method == "alpha" then
    region:SetAlpha(0)
    state.method = "alpha"
  end
end

function ns.FadeGameFrame(region, hide, method, owner)
  -- Not a frame the game has forbidden to addons (ns.Nav, Core.lua).
  if not (region and region.GetObjectType) or ns.Forbidden(region) then
    return
  end
  local state = fades[region]
  if not state then
    if not hide then
      return
    end
    state = { owners = {} }
    fades[region] = state
  end
  owner = owner or "default"
  state.owners[owner] = hide and method or nil
  -- Hidden while anyone wants it hidden, the way the latest asked for.
  if not hide then
    local _, other = next(state.owners)
    method = other
  end
  ApplyFade(region, state, method)
end

---------------------------------------------------------------------------
-- The cursor arrow of our own lists
---------------------------------------------------------------------------

-- For windows that take the controller themselves (the auction house
-- window): anchor it with its RIGHT to a row's LEFT, 2 out
-- (ns.LIST_CURSOR_GAP): bobbing 4, the tip gets 2 onto the row at most,
-- short of where a row's text or icon starts.
ns.LIST_CURSOR_GAP = -2
function ns.CreateListCursor(parent)
  -- Blizzard's cursor arrow (SmartNavigationPointerTemplate): its atlas at
  -- 0.8, its colour, bobbing 4 to the right and back, left of the row.
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetSize(10, 10)
  holder:SetFrameLevel(parent:GetFrameLevel() + 600) -- over the window's metal edge
  local icon = holder:CreateTexture(nil, "OVERLAY")
  if ns.AtlasExists("gamepad-largecursor-white") then
    icon:SetAtlas("gamepad-largecursor-white", true)
    icon:SetScale(0.8)
  else
    icon:SetSize(16, 16)
    icon:SetColorTexture(1, 0.82, 0)
  end
  -- By its tip: the arrow is wider than the holder, and it is the tip that
  -- must stay clear of the row.
  icon:SetPoint("RIGHT")
  local color = _G.GAMEPAD_SMARTNAV_CURSOR_COLOR
  if color and color.GetRGBA then
    icon:SetVertexColor(color:GetRGBA())
  end
  local bob = holder:CreateAnimationGroup()
  bob:SetLooping("REPEAT")
  for step, offset in ipairs({ 4, -4 }) do
    local move = bob:CreateAnimation("Translation")
    move:SetTarget(icon)
    move:SetOffset(offset, 0)
    move:SetDuration(1)
    move:SetOrder(step)
    move:SetSmoothing("IN_OUT")
  end
  bob:Play()
  return holder
end

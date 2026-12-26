if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- One settings panel for the whole addon (Options > AddOns > Controller
-- Companion). Each feature registers a section with a builder; the panel is
-- built once at login, after every feature's saved variables exist.
--
-- The same controls show in a window of the addon's own
-- (SettingsWindow.lua), which the wheel's Settings slice and
-- /tradecat settings open. The addon never opens Blizzard's panel itself:
-- Settings.OpenToCategory fires SETTINGS_PANEL_OPEN as a synchronous event,
-- so Blizzard's whole open (ShowUIPanel, the controller focus manager
-- taking the window, its binding group on the stack) ran in the addon's
-- name, and closing the panel later got SetPreferredGamepadInteractTarget
-- forbidden (CurseForge report, 2026-11-26). Opened from the game's menu,
-- Blizzard's panel is untainted.
--
-- While the panel is built, every control is also kept as a row for the
-- window: its kind, name, tooltip, and get/set functions. set goes through
-- the Blizzard setting object, so the change callbacks run once and both
-- views show the same value.
--
-- Pages: the main addon's sections are one page, "TradeCat".
-- Each extension (an addon of its own in the same download, such as
-- TradeCat_Auction) gets a page of its own: a child node under
-- TradeCat in Blizzard's panel, a tab in the window. An
-- extension passes its page's id to ns.RegisterSettingsSection. The main
-- addon knows its extensions (EXTENSIONS), so one that is installed but
-- turned off still gets its tab in the window, grayed, with what it does
-- and a button that turns it on: its own code never runs to say so.

local CORE = "core"

-- The extensions, in tab order. id: the page id their sections pass.
local EXTENSIONS = {
  { id = "bags", addon = "TradeCat", label = L["Bags & Items"] },
  { id = "auction", addon = "TradeCat", label = L["Auction House"] },
}

local sections = {}
local category
local rowsOf = {} -- page id -> its rows, in panel order
local rowOf = {} -- initializer -> row, for api.Disable
local variableCount = 0

-- build(api) adds controls. api.Checkbox / Slider / Choice / Button, see
-- below. Every control reads and writes a key of a saved table. page: an
-- extension's page id (EXTENSIONS); nil for the main addon's page.
function ns.RegisterSettingsSection(order, title, build, page)
  table.insert(sections, { order = order, title = title, build = build, page = page or CORE })
end

local function Loaded(addon)
  return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(addon) and true or false
end

-- The window's pages, in tab order: { id, label, rows } for the main addon
-- and every loaded extension with settings, and { id, label, off = true,
-- addon, title, notes, reason } for an extension that is installed but not
-- loaded (turned off, or it could not load). A row is { kind = "header" |
-- "checkbox" | "slider" | "choice" | "button", name, tooltip, get(),
-- set(value), disabled, ... } (see Api).
function ns.SettingsPages()
  local pages = {}
  if rowsOf[CORE] then
    table.insert(pages, { id = CORE, label = L["TradeCat"], rows = rowsOf[CORE] })
  end
  for _, extension in ipairs(EXTENSIONS) do
    if rowsOf[extension.id] then
      table.insert(pages, { id = extension.id, label = extension.label, rows = rowsOf[extension.id] })
    elseif not Loaded(extension.addon) and C_AddOns and C_AddOns.GetAddOnInfo then
      local ok, _, title, notes, _, reason = pcall(C_AddOns.GetAddOnInfo, extension.addon)
      if ok and title and reason ~= "MISSING" then
        table.insert(pages, {
          id = extension.id, label = extension.label, off = true, addon = extension.addon,
          title = title, notes = notes, reason = reason,
        })
      end
    end
  end
  return pages
end

-- Turns an extension on for this character and reloads the UI, so it
-- loads (the window's button on a grayed tab). Out of combat only. Done
-- the way Blizzard's addon list does it in the game (AddonList.lua): the
-- character is UnitGUID("player"), not the name, and the change is saved
-- (C_AddOns.SaveAddOns) before the reload. With the name, or without the
-- save, the extension stayed off after the reload (2026-11-27).
function ns.TurnOnExtension(addon)
  if InCombatLockdown() then
    ns.Print(L["Not in combat"])
    return
  end
  local character = UnitGUID("player")
  C_AddOns.EnableAddOn(addon, character)
  local ok, state = pcall(C_AddOns.GetAddOnEnableState, addon, character)
  if not ok or (state or 0) == 0 then
    ns.Print(L["Could not turn it on. Turn it on in the addon list at character select."])
    return
  end
  C_AddOns.SaveAddOns()
  C_UI.Reload()
end

local function Api(S, cat, rows)
  local api = {}

  local function NextVariable(key)
    variableCount = variableCount + 1 -- the variable name only has to be unique
    return ("TradeCat_%d_%s"):format(variableCount, key)
  end

  local function Register(tbl, key, varType, name, default)
    local variable = NextVariable(key)
    return S.RegisterAddOnSetting(cat, variable, key, tbl, varType, name, default), variable
  end

  -- A row for the window. set(value) writes through the setting object;
  -- without one (never on Forever) it writes the table and calls onChange.
  local function AddRow(row, initializer)
    table.insert(rows, row)
    if initializer then
      rowOf[initializer] = row
    end
    return row
  end

  local function Writer(setting, fallback)
    return function(value)
      if setting and setting.SetValue then
        setting:SetValue(value)
      elseif fallback then
        fallback(value)
      end
    end
  end

  local function TableWriter(tbl, key, onChange)
    return function(value)
      tbl[key] = value
      if onChange then
        onChange(value)
      end
    end
  end

  local function Reader(tbl, key, default)
    return function()
      local value = tbl[key]
      if value == nil then
        return default
      end
      return value
    end
  end

  local function OnChange(variable, setting, fn)
    if not fn then
      return
    end
    if S.SetOnValueChangedCallback then
      pcall(S.SetOnValueChangedCallback, variable, function(_, _, value)
        fn(value)
      end)
    elseif setting.SetValueChangedCallback then
      pcall(setting.SetValueChangedCallback, setting, function(_, value)
        fn(value)
      end)
    end
  end

  function api.Checkbox(tbl, key, default, name, tooltip, onChange)
    local setting, variable = Register(tbl, key, S.VarType.Boolean, name, default)
    local initializer = S.CreateCheckbox(cat, setting, tooltip)
    OnChange(variable, setting, onChange)
    AddRow({
      kind = "checkbox", name = name, tooltip = tooltip, get = Reader(tbl, key, default),
      set = Writer(setting, TableWriter(tbl, key, onChange)),
    }, initializer)
    return setting, initializer
  end

  -- A line of plain words in our settings window, e.g. under a section's
  -- header: where to find what is not in this section. No control, and
  -- the selection skips it. (Not in Blizzard's panel, whose list has no
  -- row for plain text.)
  function api.Note(text)
    return AddRow({ kind = "note", name = text })
  end

  -- Greys a control out for good (Blizzard's modify predicate); the row
  -- stays visible with its name and tooltip.
  function api.Disable(initializer)
    if rowOf[initializer] then
      rowOf[initializer].disabled = true
    end
    if initializer and initializer.AddModifyPredicate then
      pcall(initializer.AddModifyPredicate, initializer, function()
        return false
      end)
    end
  end

  function api.Slider(tbl, key, default, name, tooltip, min, max, step, format, onChange)
    local setting, variable = Register(tbl, key, S.VarType.Number, name, default)
    local options = S.CreateSliderOptions(min, max, step)
    if format then
      options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, format)
    end
    local initializer = S.CreateSlider(cat, setting, options, tooltip)
    OnChange(variable, setting, onChange)
    AddRow({
      kind = "slider", name = name, tooltip = tooltip, get = Reader(tbl, key, default),
      set = Writer(setting, TableWriter(tbl, key, onChange)), min = min, max = max, step = step,
      format = format,
    }, initializer)
    return setting, initializer
  end

  -- One of a few named choices. choices: { { value, label }, ... }
  --
  -- This is a slider with one step per choice and the choice's label next
  -- to it, not Blizzard's dropdown. With the controller UI on, opening a
  -- dropdown that an addon registered runs Blizzard's menu code tainted
  -- (the menu generator holds our options function), and the controller
  -- code that reacts to an opening menu refuses to run tainted: the game
  -- prints "Interface action failed because of an AddOn" and its focus
  -- handling stays tainted, so later actions get blocked in the addon's
  -- name. A slider never opens a menu; D-pad left and right step through
  -- the choices, and the mouse can drag it or click the arrows.
  --
  -- The saved value stays choice[1] (a string or number), so a proxy
  -- setting translates between it and the slider's position.
  function api.Choice(tbl, key, default, name, tooltip, choices, onChange)
    local function IndexOf(value)
      for index, choice in ipairs(choices) do
        if choice[1] == value then
          return index
        end
      end
    end
    local function Clamp(position)
      return math.max(1, math.min(#choices, math.floor((tonumber(position) or 1) + 0.5)))
    end
    local variable = NextVariable(key)
    local setting = S.RegisterProxySetting(cat, variable, S.VarType.Number, name, IndexOf(default) or 1, function()
      return IndexOf(tbl[key]) or IndexOf(default) or 1
    end, function(position)
      local value = choices[Clamp(position)][1]
      if tbl[key] ~= value then
        tbl[key] = value
        if onChange then
          onChange(value)
        end
      end
    end)
    local options = S.CreateSliderOptions(1, #choices, 1)
    options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(position)
      return choices[Clamp(position)][2]
    end)
    local initializer = S.CreateSlider(cat, setting, options, tooltip)
    AddRow({
      kind = "choice", name = name, tooltip = tooltip, choices = choices,
      get = function()
        return IndexOf(tbl[key]) or IndexOf(default) or 1
      end,
      set = Writer(setting),
    }, initializer)
    return setting, initializer
  end

  -- A checkbox whose value is kept elsewhere: get() returns it, set(value)
  -- stores it. setting:NotifyUpdate() redraws it after a change from outside.
  function api.Toggle(name, default, tooltip, get, set)
    local setting = S.RegisterProxySetting(cat, NextVariable("toggle"), S.VarType.Boolean, name, default, get, set)
    local initializer = S.CreateCheckbox(cat, setting, tooltip)
    AddRow({ kind = "checkbox", name = name, tooltip = tooltip, get = get, set = Writer(setting, set) }, initializer)
    return setting, initializer
  end

  -- buttonText may be a function; ns.RefreshSettingsButton(initializer)
  -- reads it again.
  --
  -- Not in the panel's search (addSearchTags false). With search tags,
  -- Blizzard's code adds them to the button from our code, so the
  -- initializer's searchTags table is ours. The panel's search reads every
  -- initializer's tags, and with ours the whole search ran tainted: showing
  -- the results then called C_Discord.IsUserOAuthed (the Discord button
  -- in Social) in the addon's name, ADDON_ACTION_FORBIDDEN (2026-12-02).
  -- Checkboxes and sliders get their tags in Blizzard's secure handler and
  -- stay searchable.
  function api.Button(name, buttonText, fn, tooltip)
    local initializer = CreateSettingsButtonInitializer(name, buttonText, fn, tooltip, false)
    api.layout:AddInitializer(initializer)
    AddRow({ kind = "button", name = name, tooltip = tooltip, buttonText = buttonText, run = fn }, initializer)
    return initializer
  end

  return api
end

local function Build()
  local S = _G.Settings
  if category or not (S and S.RegisterVerticalLayoutCategory and S.RegisterAddOnSetting) then
    return
  end
  local cat, layout = S.RegisterVerticalLayoutCategory(L["TradeCat"])
  category = cat
  table.sort(sections, function(a, b)
    return a.order < b.order
  end)

  -- One page: its category in Blizzard's panel and its rows.
  local function BuildPage(id, pageCat, pageLayout)
    local rows = {}
    rowsOf[id] = rows
    local api = Api(S, pageCat, rows)
    api.layout = pageLayout
    for _, section in ipairs(sections) do
      if section.page == id then
        if section.title ~= "" then -- "" continues the section before it
          pageLayout:AddInitializer(CreateSettingsListSectionHeaderInitializer(section.title))
          table.insert(rows, { kind = "header", name = section.title })
        end
        local ok, err = pcall(section.build, api)
        if not ok then
          ns.RecordError("settings section " .. tostring(section.title) .. ": " .. tostring(err))
        end
      end
    end
  end

  BuildPage(CORE, cat, layout)
  -- Each loaded extension with settings: a child node under ours.
  if S.RegisterVerticalLayoutSubcategory then
    for _, extension in ipairs(EXTENSIONS) do
      local has = false
      for _, section in ipairs(sections) do
        has = has or section.page == extension.id
      end
      if has then
        local subcategory, subLayout = S.RegisterVerticalLayoutSubcategory(cat, extension.label)
        BuildPage(extension.id, subcategory, subLayout)
      end
    end
  end
  S.RegisterAddOnCategory(cat)
end

-- A row reads its button's text only when it scrolls into view, so a change
-- while the panel is open redraws the row on screen here. UPDATE_BINDINGS
-- (as gameDataEvent) did not do it for an override binding: the wheel
-- button kept showing the old key after unbinding (2026-11-15). The own
-- window needs nothing: it reads every row again while it is open.
function ns.RefreshSettingsButton(initializer)
  local panel = _G.SettingsPanel
  local list = initializer and panel and panel:IsShown() and panel.GetSettingsList and panel:GetSettingsList()
  local scrollBox = list and list.ScrollBox
  if not (scrollBox and scrollBox.ForEachFrame) then
    return
  end
  local text = initializer.data.buttonText
  scrollBox:ForEachFrame(function(frame)
    if frame.data == initializer.data and frame.Button then
      frame.Button:SetText(type(text) == "function" and text() or text)
    end
  end)
end

-- The addon's own settings window (SettingsWindow.lua), never Blizzard's
-- panel: see the top of this file.
function ns.OpenSettings()
  Build()
  if not rowsOf[CORE] then
    ns.Print("the settings aren't available on this client.")
  elseif ns.ShowSettingsWindow then
    ns.ShowSettingsWindow()
  end
end

ns.On("PLAYER_LOGIN", Build)

ns.RegisterCommand("settings", "open the settings window", ns.OpenSettings)

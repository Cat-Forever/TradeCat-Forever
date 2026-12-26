if select(2, ...).inactive then return end
local _, ns = ...
local L = ns.L

-- Mail recipients on a wheel: on the Send Mail tab, Triangle opens a wheel
-- with your own characters, your friends, the people you whispered with,
-- your guild and the people you mailed last. Point, press Cross, and the
-- name lands in the recipient box. With options.style = "list" Triangle
-- opens a menu with flyouts under the box instead (MailTree.lua), fed from here
-- through ns.MailRecipients.
--
-- Blizzard's Send Mail tab binds Cross (select), Square (send) and Circle
-- (back) and leaves Triangle free. While the tab is shown, a frame with
-- controller input enabled sees every press first; it keeps Triangle while
-- the recipient box is the active one and passes everything else on
-- (ns.PassButtonThrough), as the bank's Square catcher does. A hint beside
-- the recipient box names the button while it applies.
--
-- Names come from two places:
-- - The game's autocomplete (C_AutoComplete.GetAutoCompleteResults, the
--   same list Blizzard's recipient box completes from), asked for every
--   starting letter. It knows the account's characters on this realm, the
--   friends list and the guild, each with a priority that says which. Own
--   characters come from here only, so a deleted one drops off with the
--   game's list.
-- - The friends list and the Battle.net friends who are playing a WoW
--   character on a connected realm (C_FriendList, C_BattleNet), which also
--   say who is online. A Battle.net friend's character is only known while
--   they are online, so the ones seen are remembered (ns.db.mail.bnet) and
--   offered offline too, with the account name under the character.
-- Filling the box is a plain SetText; nothing here is protected.

local TRIANGLE = "PAD4"
local RememberBnetCharacters -- defined with the friends below
local Refresh -- defined with the Triangle catcher below
local LETTERS = "abcdefghijklmnopqrstuvwxyz"
local MAX_PER_LETTER = 40
local MAX_RECENT = 16
local FORGET_AFTER = 90 * 24 * 60 * 60 -- a friend's character not seen for this long drops off
local WHISPER_AFTER = 2 * 60 * 60 -- a whisper partner stays this long after the last whisper
local PER_PAGE = #ns.DIRECTIONS

local function Options()
  return ns.db and ns.db.mail
end

local function Enabled()
  local options = Options()
  return options and options.enabled ~= false
end

local function SendMailShown()
  return MailFrame and MailFrame:IsShown() and SendMailFrame and SendMailFrame:IsShown()
end

-- The recipient box is the active one: Blizzard's controller cursor
-- (SmartNavigation) is on it while a window has the controller's focus, or
-- it has keyboard focus otherwise (mouse and keyboard users). The cursor's
-- last button stays selected when the focus leaves the windows, so the
-- cursor only counts with the focus (ns.UIFocused).
local function RecipientActive()
  local box = SendMailNameEditBox
  if not box or not SendMailShown() then
    return false
  end
  local current = ns.UIFocused() and ns.NavButton()
  if current then
    return current == box
  end
  return box:HasFocus()
end

---------------------------------------------------------------------------
-- Realms: the player's and the ones connected to it (mail reaches them)
---------------------------------------------------------------------------

local function NormalizeRealm(realm)
  return (realm or ""):gsub("[%s%-']", ""):lower()
end

-- Kept between calls, since MailName asks for every name; Collect drops it,
-- so each opening of the wheel or list asks the game once.
local connectedRealms

local function ConnectedRealms()
  if connectedRealms then
    return connectedRealms
  end
  local realms = { [NormalizeRealm(GetRealmName())] = true }
  local ok, list = pcall(C_AutoComplete.GetAutoCompleteRealms)
  if ok and type(list) == "table" then
    for _, realm in ipairs(list) do
      realms[NormalizeRealm(realm)] = true
    end
  end
  connectedRealms = realms
  return realms
end

-- What the recipient box wants for a character: the bare name on the
-- player's realm, "Name-Realm" on a connected realm unless the game
-- recognizes the bare name, and the bare name for a realm that isn't
-- connected. "Name-Realm" only reaches a connected realm, so for any other
-- the bare name is the only one with a chance. Forever has no connected
-- realms (GetAutoCompleteRealms is empty) while its realms share one name
-- space for mail: the game's own recipient autocomplete offers a friend on
-- "Realm 3" by bare name to a player on "Realm 7" (verified 2026-11-09).
local function MailName(name, realm)
  if not realm or NormalizeRealm(realm) == NormalizeRealm(GetRealmName()) then
    return name
  end
  if not ConnectedRealms()[NormalizeRealm(realm)] then
    return name
  end
  if C_AutoComplete and C_AutoComplete.IsRecognizedName then
    local exclude = Enum.AutoCompleteEntryFlag and Enum.AutoCompleteEntryFlag.Bnet or 8
    local ok, known = pcall(C_AutoComplete.IsRecognizedName, name, AUTOCOMPLETE_FLAG_ALL or 0xffffffff, exclude)
    if ok and known then
      return name
    end
  end
  return name .. "-" .. (realm:gsub("[%s%-']", ""))
end

---------------------------------------------------------------------------
-- At login
---------------------------------------------------------------------------

ns.On("PLAYER_LOGIN", function()
  -- Up to 1.0.0 the characters seen at login were kept here and listed
  -- beside the autocomplete, which kept deleted ones forever.
  if ns.db then
    ns.db.characters = nil
  end
  -- The character friends list comes from the server on request (Blizzard's
  -- friends frame asks when it opens); ask now so offline friends are known.
  if C_FriendList and C_FriendList.ShowFriends then
    pcall(C_FriendList.ShowFriends)
  end
  C_Timer.After(5, RememberBnetCharacters)
end)
-- BN_FRIEND_INFO_CHANGED comes in bursts; look once they've settled.
local bnetPending = false
ns.On("BN_FRIEND_INFO_CHANGED", function()
  if not bnetPending then
    bnetPending = true
    C_Timer.After(2, function()
      bnetPending = false
      RememberBnetCharacters()
    end)
  end
end)

---------------------------------------------------------------------------
-- Recent recipients: the ones a mail actually went to
---------------------------------------------------------------------------

local pendingRecipient

if SendMail then
  hooksecurefunc("SendMail", function(recipient)
    pendingRecipient = type(recipient) == "string" and recipient:match("^%s*(.-)%s*$") or nil
  end)
end

-- Puts name at the front of the remembered list options[key], newest first.
local function Remember(key, name)
  local options = Options()
  if not options or type(name) ~= "string" or name == "" or ns.IsSecret(name) then
    return
  end
  local list = options[key] or {}
  options[key] = list
  for i = #list, 1, -1 do
    if list[i]:lower() == name:lower() then
      table.remove(list, i)
    end
  end
  table.insert(list, 1, name)
  while #list > MAX_RECENT do
    table.remove(list)
  end
end

ns.On("MAIL_SEND_SUCCESS", function()
  Remember("recent", pendingRecipient)
  pendingRecipient = nil
end)

---------------------------------------------------------------------------
-- Whisper partners: who whispered you and whom you whispered
---------------------------------------------------------------------------

-- options.whispers = { { name, time }, ... }, newest first; a partner drops
-- off WHISPER_AFTER seconds after the last whisper either way.
local function PruneWhispers()
  local list = Options() and Options().whispers
  if not list then
    return
  end
  local now = time()
  for i = #list, 1, -1 do
    local entry = list[i]
    if type(entry) ~= "table" or type(entry.time) ~= "number" or now - entry.time > WHISPER_AFTER then
      table.remove(list, i)
    end
  end
end

-- Chat gives "Name-Realm"; for mail it becomes what MailName says (the
-- bare name for the player's own realm and for other Forever realms).
local function RememberWhisper(_, _, name)
  if type(name) ~= "string" or name == "" or ns.IsSecret(name) then
    return
  end
  local bare, realm = name:match("^([^%-]+)%-(.+)$")
  bare = bare or name
  if bare == ns.UnitFullName("player") and (not realm or NormalizeRealm(realm) == NormalizeRealm(GetRealmName())) then
    return
  end
  local options = Options()
  if not options then
    return
  end
  name = MailName(bare, realm)
  local list = options.whispers or {}
  options.whispers = list
  for i = #list, 1, -1 do
    if type(list[i]) ~= "table" or list[i].name:lower() == name:lower() then
      table.remove(list, i)
    end
  end
  table.insert(list, 1, { name = name, time = time() })
  PruneWhispers()
  while #list > MAX_RECENT do
    table.remove(list)
  end
end

ns.On("CHAT_MSG_WHISPER", RememberWhisper)
ns.On("CHAT_MSG_WHISPER_INFORM", RememberWhisper)

---------------------------------------------------------------------------
-- Collecting the names
---------------------------------------------------------------------------

-- entry: { name = mail name, display = shown name (the mail name without
-- a realm suffix), detail = second line or nil, online = bool, remove =
-- function that takes it off its remembered list, or nil }
local function AddEntry(list, seen, name, detail, online, display, remove)
  if not name or name == "" or ns.IsSecret(name) then
    return
  end
  local key = (display or name):lower() -- by character name: one line per person
  local entry = seen[key]
  if entry then
    entry.detail = entry.detail or detail
    entry.online = entry.online or online
    entry.remove = entry.remove or remove
    if name == entry.display and entry.name ~= entry.display then
      entry.name = name -- the game's own list knows the bare name: use it
    end
    return
  end
  entry = { name = name, display = display or name, detail = detail, online = online, remove = remove }
  seen[key] = entry
  table.insert(list, entry)
end

-- What the game's autocomplete knows, sorted into our groups by priority.
local function Autocomplete(groups, seen)
  if not (C_AutoComplete and C_AutoComplete.GetAutoCompleteResults and Enum.AutoCompletePriority) then
    return
  end
  local P = Enum.AutoCompletePriority
  local exclude = Enum.AutoCompleteEntryFlag and Enum.AutoCompleteEntryFlag.Bnet or 8
  local player = ns.UnitFullName("player")
  for i = 0, #LETTERS do
    local prefix = i == 0 and "" or LETTERS:sub(i, i)
    local ok, results = pcall(C_AutoComplete.GetAutoCompleteResults, prefix, MAX_PER_LETTER, 1, true, AUTOCOMPLETE_FLAG_ALL or 0xffffffff, exclude)
    if ok and type(results) == "table" then
      for _, result in ipairs(results) do
        local name, priority = result.name, result.priority
        if type(name) == "string" and not ns.IsSecret(name) and name ~= player then
          if priority == P.AccountCharacter or priority == P.AccountCharacterSameRealm then
            AddEntry(groups.characters, seen.characters, name)
          elseif priority == P.Friend then
            AddEntry(groups.friends, seen.friends, name)
          elseif priority == P.Guild then
            AddEntry(groups.guild, seen.guild, name)
          end
        end
      end
    end
  end
end

-- Battle.net friends' WoW characters: the ones online now, and the
-- remembered ones from earlier.
--
-- Verified in Forever (/tradecat mail probe): the friend's realmName is the
-- normalized one ("CAMWOWEU5Realm3PvE" for "CAMWOW EU5 Realm 3 PvE"), so
-- realms compare after NormalizeRealm. Friends on another realm of this
-- game are kept, as "Name-Realm", the form the recipient box takes for a
-- connected realm; whether the mail gets there is the game's call.
-- Character names may have a space ("Clicc Me"). accountName is a |K
-- string: the client shows the real name or BattleTag, addon code only sees
-- "|Ks4|k", and it changes between sessions, so the BattleTag is what gets
-- remembered and the live accountName is looked up by it when the wheel
-- opens.

-- The Battle.net friends playing a mailable WoW character right now, by
-- BattleTag, plus every friend's live accountName.
local function BnetFriends()
  local playing, accountNames = {}, {}
  if not (BNGetNumFriends and C_BattleNet and C_BattleNet.GetFriendAccountInfo) then
    return playing, accountNames
  end
  local wow = BNET_CLIENT_WOW or "WoW"
  local project = WOW_PROJECT_ID
  for i = 1, (BNGetNumFriends()) do
    local ok, account = pcall(C_BattleNet.GetFriendAccountInfo, i)
    local tag = ok and account and account.battleTag
    if tag and tag ~= "" then
      accountNames[tag] = account.accountName
      local game = account.gameAccountInfo
      if game and game.isOnline and game.clientProgram == wow and type(game.characterName) == "string"
        and game.characterName ~= "" and not ns.IsSecret(game.characterName)
        and (project == nil or game.wowProjectID == nil or game.wowProjectID == project) then
        playing[tag] = { name = game.characterName, realm = game.realmName, class = game.className, level = game.characterLevel }
      end
    end
  end
  return playing, accountNames
end

local function CharKey(name, realm)
  return (name .. "-" .. (realm or "")):lower()
end

-- options.bnet[battleTag] = { [charKey] = { name, realm, class, level, seen } }:
-- every character a friend has been seen on. Square on the wheel removes
-- one until it is seen again; FORGET_AFTER removes it by itself. Returns
-- what BnetFriends gave it, for Friends below.
function RememberBnetCharacters()
  local playing, accountNames = BnetFriends()
  local options = Options()
  if not options then
    return playing, accountNames
  end
  local remembered = options.bnet or {}
  options.bnet = remembered
  local now = time()
  for tag, char in pairs(playing) do
    remembered[tag] = remembered[tag] or {}
    remembered[tag][CharKey(char.name, char.realm)] = { name = char.name, realm = char.realm, class = char.class, level = char.level, seen = now }
  end
  for tag, chars in pairs(remembered) do
    for key, char in pairs(chars) do
      if type(char.seen) ~= "number" or now - char.seen > FORGET_AFTER then
        chars[key] = nil
      end
    end
    if next(chars) == nil then
      remembered[tag] = nil
    end
  end
  return playing, accountNames
end

local function Friends(groups, seen)
  if C_FriendList and C_FriendList.GetNumFriends then
    for i = 1, C_FriendList.GetNumFriends() do
      local info = C_FriendList.GetFriendInfoByIndex(i)
      if info and info.name and not ns.IsSecret(info.name) then
        local detail
        if info.connected and info.className and info.className ~= "" then
          detail = (info.level and info.level > 0 and (info.level .. " ") or "") .. info.className
        end
        AddEntry(groups.friends, seen.friends, info.name, detail, info.connected)
      end
    end
  end
  local playing, accountNames = RememberBnetCharacters()
  -- The account name under the character: the real name for Real ID
  -- friends, the BattleTag for the others. That is who you know.
  local function Account(tag)
    local name = accountNames[tag]
    if type(name) == "string" and name ~= "" then
      return name
    end
    return tag
  end
  for tag, char in pairs(playing) do
    AddEntry(groups.friends, seen.friends, MailName(char.name, char.realm), Account(tag), true, char.name)
  end
  -- Their other characters, and everything of the friends offline now.
  for tag, chars in pairs(Options() and Options().bnet or {}) do
    for key, char in pairs(chars) do
      local current = playing[tag]
      if not (current and CharKey(current.name, current.realm) == key) and char.name then
        AddEntry(groups.friends, seen.friends, MailName(char.name, char.realm), Account(tag), false, char.name, function()
          chars[key] = nil
        end)
      end
    end
  end
end

-- Removes name from the remembered list options[key].
local function Forget(key, name)
  local list = Options() and Options()[key]
  for i = #(list or {}), 1, -1 do
    if list[i] == name then
      table.remove(list, i)
    end
  end
end

local function Recent(groups, seen)
  for _, name in ipairs(Options() and Options().recent or {}) do
    AddEntry(groups.recent, seen.recent, name, nil, nil, nil, function()
      Forget("recent", name)
    end)
  end
  PruneWhispers()
  for _, whisper in ipairs(Options() and Options().whispers or {}) do
    local name = whisper.name
    AddEntry(groups.whispers, seen.whispers, name, nil, nil, nil, function()
      local list = Options().whispers
      for i = #list, 1, -1 do
        if list[i].name == name then
          table.remove(list, i)
        end
      end
    end)
  end
end

local function Collect()
  connectedRealms = nil
  local groups = { characters = {}, friends = {}, guild = {}, whispers = {}, recent = {} }
  local seen = { characters = {}, friends = {}, guild = {}, whispers = {}, recent = {} }
  pcall(Friends, groups, seen)
  pcall(Autocomplete, groups, seen)
  pcall(Recent, groups, seen)
  local byName = function(a, b)
    return a.name:lower() < b.name:lower()
  end
  table.sort(groups.characters, byName)
  table.sort(groups.guild, byName)
  table.sort(groups.friends, function(a, b)
    if (a.online or false) ~= (b.online or false) then
      return a.online == true
    end
    return a.name:lower() < b.name:lower()
  end)
  return groups
end

---------------------------------------------------------------------------
-- The wheel
---------------------------------------------------------------------------

-- A list on the feature wheel (feature.pages, see ns.RegisterWheelFeature),
-- like every wheel the addon shows: this file says who is on its pages and
-- what its buttons do. Hidden: it is no slice for the wheel's pages, the
-- mailbox opens it.
local RECIPIENTS = "recipients"

local GROUPS = {
  { key = "characters", label = L["Characters"] },
  { key = "friends", label = L["Friends"] },
  { key = "whispers", label = L["Whispers"] },
  { key = "guild", label = L["Guild"] },
  { key = "recent", label = L["Recent"] },
}

local function Label(entry)
  local name = entry.display or entry.name
  if entry.online then
    name = "|cff80ff80" .. name .. "|r"
  end
  if entry.detail then
    return name .. "\n|cffaaaaaa" .. entry.detail .. "|r"
  end
  return name
end

-- A remembered name that isn't being seen right now can be taken off with
-- Square (until it is seen again); the hint says so while one is selected.
local function Removable(entry)
  return entry and entry.remove ~= nil and not entry.online
end

-- Puts the entry's name into the recipient box.
local function Fill(entry)
  if not entry or not SendMailShown() then
    return
  end
  local box = SendMailNameEditBox
  if box then
    box:SetText(entry.name)
    box:SetCursorPosition(#entry.name)
    -- On to the subject, for whoever has a keyboard.
    if SendMailSubjectEditBox and SendMailSubjectEditBox:GetText() == "" then
      SendMailSubjectEditBox:SetFocus()
    end
  end
end

-- Cross on a name. The wheel goes first, as it always did here.
local function Pick(slot)
  ns.HideAllWheels()
  Fill(slot.who)
end

-- One page per group, more when a group has over eight names. Nothing in
-- a fight: the mailbox is closed there.
local function Pages(inFight)
  local pages = {}
  if inFight then
    return pages
  end
  local groups = Collect()
  for _, group in ipairs(GROUPS) do
    local list = groups[group.key]
    local count = math.ceil(#list / PER_PAGE)
    for i = 1, count do
      local label = group.label
      if count > 1 then
        label = ("%s %d/%d"):format(group.label, i, count)
      end
      local slots = {}
      for slot = 1, PER_PAGE do
        local who = list[(i - 1) * PER_PAGE + slot]
        if who then
          slots[slot] = { label = Label(who), run = Pick, who = who }
        end
      end
      table.insert(pages, { label = label, slots = slots })
    end
  end
  return pages
end

local function Style()
  local options = Options()
  return options and options.style == "list" and ns.OpenRecipientList and "list" or "wheel"
end

function ns.OpenRecipients()
  if not SendMailShown() then
    ns.Print(L["Open the mailbox's Send Mail tab first."])
    return
  end
  if Style() == "list" then
    ns.OpenRecipientList()
    return
  end
  ns.OpenWheelPages(RECIPIENTS)
end

-- Triangle in the open wheel or list switches to the other one, and the
-- choice is kept as the setting (Recipient picker).
function ns.SwitchRecipientPicker()
  local options = Options()
  if not options or not ns.OpenRecipientList then
    return
  end
  if Style() == "list" then
    options.style = "wheel"
    ns.HideRecipientList()
  else
    options.style = "list"
    ns.HideAllWheels()
  end
  ns.OpenRecipients()
end

-- For the menu (MailTree.lua); Refresh is added further down.
ns.MailRecipients = { Collect = Collect, GROUPS = GROUPS, Fill = Fill }

---------------------------------------------------------------------------
-- The mailbox catcher: Triangle for the recipients, Square for the
-- attachments (MailAttach.lua), and the hint in the recipient box
---------------------------------------------------------------------------

local hint = ns.CreateButtonHint("LEFT", "RIGHT", 8, 0) -- beside the box, not over the name

local function UpdateHint()
  if ns.UpdateMailAttachHint then
    ns.UpdateMailAttachHint()
  end
  if not Enabled() or not RecipientActive() then
    hint:Hide()
    return
  end
  hint:ShowFor(SendMailNameEditBox, TRIANGLE, L["Recipients"])
end

local catcher = ns.CreateButtonCatcher(function(button)
  if button == TRIANGLE and Enabled() and not InCombatLockdown() and RecipientActive() then
    ns.OpenRecipients()
    return true
  end
  -- Kept from Blizzard's Send, which is on Square too.
  return button == "PAD3" and ns.MailAttachSquare ~= nil and ns.MailAttachSquare()
end)

catcher:SetScript("OnUpdate", UpdateHint) -- the cursor moves; follow it

catcher:HookScript("OnHide", function()
  hint:Hide()
  if ns.HideMailAttachHint then
    ns.HideMailAttachHint()
  end
end)

local function PickerShown()
  return ns.WheelPagesShown(RECIPIENTS) or (ns.RecipientListShown and ns.RecipientListShown())
end

-- Up on the Send Mail tab while one of the two is on.
function Refresh()
  local wanted = Enabled() or (ns.MailAttachEnabled and ns.MailAttachEnabled())
  if SendMailShown() and wanted and not InCombatLockdown() and not PickerShown() then
    catcher:Show()
    UpdateHint()
  else
    catcher:Hide()
  end
end

-- While the wheel or the list is up it takes the buttons; the catcher
-- steps aside (onOpen, onClose: the wheel says when).
ns.RegisterWheelFeature(RECIPIENTS, {
  label = L["Recipients"],
  hidden = true,
  pages = Pages,
  empty = L["No other characters, friends or recent recipients known yet."],
  verb = L["Pick"],
  -- The stick only selects unless the player wants it to pick (Settings >
  -- Mail): Square may then remove what is selected.
  stick = "cross",
  onOpen = function()
    Refresh()
  end,
  onClose = function()
    Refresh()
  end,
  -- Square: take the selected remembered name off the wheel until it is
  -- seen again (a friend's character, a whisper partner, a mail recipient).
  square = function(slot)
    if slot and Removable(slot.who) then
      return L["Remove"], function(selected)
        selected.who.remove()
      end
    end
  end,
  -- Triangle switches to the list, and the choice is kept as the setting.
  triangle = function()
    if ns.OpenRecipientList then
      return L["List"], ns.SwitchRecipientPicker
    end
  end,
})
ns.MailRecipients.Refresh = Refresh

local hooked
local function HookMailFrame()
  if hooked or not SendMailFrame then
    return
  end
  hooked = true
  SendMailFrame:HookScript("OnShow", Refresh)
  SendMailFrame:HookScript("OnHide", Refresh)
end

HookMailFrame()
ns.On("MAIL_SHOW", function()
  HookMailFrame()
  Refresh()
end)
ns.On("MAIL_CLOSED", function()
  if ns.WheelPagesShown(RECIPIENTS) then
    ns.HideAllWheels()
  end
  if ns.HideRecipientList then
    ns.HideRecipientList()
  end
  Refresh()
end)
ns.On("PLAYER_REGEN_DISABLED", function()
  catcher:Hide()
end)
ns.On("PLAYER_REGEN_ENABLED", Refresh)

---------------------------------------------------------------------------
-- Settings and command
---------------------------------------------------------------------------

ns.OnInit(function()
  ns.db.mail = ns.db.mail or {}
  -- Before 0.5.1 one character per Battle.net friend was stored flat.
  local remembered = ns.db.mail.bnet or {}
  for tag, chars in pairs(remembered) do
    if type(chars.name) == "string" then
      remembered[tag] = { [CharKey(chars.name, chars.realm)] = chars }
    end
  end
end)

ns.RegisterSettingsSection(55, L["Mail"], function(api)
  api.Checkbox(Options(), "enabled", true, "在邮箱中选择收件人",
    "焦点在收件人框时，按 Y / 三角键选择角色、好友、公会或近期收件人。",
    Refresh)
  api.Choice(Options(), "style", "wheel", "收件人选择方式",
    "轮盘可用右摇杆选择；列表适合查看较长的名字。用 Y / 三角键切换。",
    { { "wheel", L["Wheel"] }, { "list", L["List"] } })
  ns.WheelStickChoice(api, RECIPIENTS)
end)

-- For TradeCat_Bags/MailAttach.lua, whose Square the mailbox's
-- catcher keeps: its setting changed.
ns.MailRefresh = Refresh

ns.RegisterCommand("mail", "recipients at the mailbox (on|off|wheel|list), Square attaches (attach on|off)", function(arg)
  arg = (arg or ""):lower()
  if arg == "on" or arg == "off" then
    Options().enabled = arg == "on"
    Refresh()
    ns.Print(("Mail recipients wheel is %s. /tradecat mail on|off"):format(Enabled() and "on" or "off"))
    return
  end
  local attach = arg:match("^attach%s*(%a*)$")
  if attach then
    if attach == "on" or attach == "off" then
      Options().attach = attach == "on"
      Refresh()
    end
    ns.Print(("Square attaching at the mailbox is %s. /tradecat mail attach on|off"):format(Options().attach ~= false and "on" or "off"))
    return
  end
  if arg == "wheel" or arg == "list" then
    Options().style = arg
    ns.Print(("Mail recipients open as a %s. /tradecat mail wheel|list"):format(arg))
    return
  end
  ns.OpenRecipients()
end)

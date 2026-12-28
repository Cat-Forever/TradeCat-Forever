local function check(label, ok)
  assert(ok, label)
  print('PASS: ' .. label)
end

local bags, box = ContainerFrameCombinedBags, TradeCatSearchEditBox
local controls = {isUIFocused = true, focusedFrame = bags}
function controls:GetActiveFrame() return self.focusedFrame end
GamepadMode = {FrameControlsManager = controls}

-- A kept button doesn't reach the native game binding.
local function bagPress(button)
  for _, catcher in ipairs(NS.catchers) do
    if catcher:IsShown() then
      catcher.scripts.OnGamePadButtonDown(catcher, button)
      local kept = catcher.kept == button
      catcher.scripts.OnGamePadButtonUp(catcher, button)
      if kept then return true end
    end
  end
  return false
end

local function press(frame, button)
  frame.scripts.OnGamePadButtonDown(frame, button)
  frame.scripts.OnGamePadButtonUp(frame, button)
end

local function searchHint()
  for _, obj in ipairs(objects) do
    if obj.kind == 'font' and obj:GetParent() == box:GetParent() and obj:IsShown() then
      local text = obj:GetText()
      if text:find('搜索', 1, true) and text:find('取消', 1, true) then return text end
    end
  end
  return ''
end

check('Chinese client ignores former bag keyboard default', NS.db.searchLetterKeys == false)
check('View reaches the native bag binding without addon focus calls',
  not bagPress('PADBACK') and not GetCurrentKeyBoardFocus() and not NS.Keyboard.IsShown())

BankFrame = CreateFrame('Frame', 'BankFrame', UIParent)
BankItemSearchBox = CreateFrame('EditBox', 'BankItemSearchBox', BankFrame)
fire('BANKFRAME_OPENED')
check('Bank open does not take View away from bags', not bagPress('PADBACK'))
controls.focusedFrame = BankFrame
local chat = CreateFrame('EditBox', nil, UIParent)
chat:SetFocus()
check('Bank shortcut does not steal an existing edit focus', not bagPress('PADBACK') and chat:HasFocus())
chat:ClearFocus()
check('View focuses bank search', bagPress('PADBACK') and BankItemSearchBox:HasFocus() and not NS.Keyboard.IsShown())
BankItemSearchBox:Insert('铜矿石')
local slot = CreateFrame('Button', nil, BankFrame)
function slot:GetBankTabID() return 6 end
function slot:GetContainerSlotID() return 1 end
function CursorHasItem() return false end
SmartNavigation = {GetCurrentButton = function() return slot end}
Server.inventory = {{itemID = 31, hyperlink = '[铜矿石]'}, {itemID = 32, hyperlink = '[银矿石]'}}
check('Search prevents a stale bank selection from moving items', not NS.SelectedBankItem())
check('X clears search, not a bank transfer', bagPress('PAD3') and BankItemSearchBox:GetText() == '')
check('Second View releases bank input', bagPress('PADBACK') and not GetCurrentKeyBoardFocus() and NS.SelectedBankItem() == slot)
check('Switching windows releases bank input and passes the trigger',
  bagPress('PADBACK') and not bagPress('PADRTRIGGER') and not GetCurrentKeyBoardFocus())
fire('PLAYER_REGEN_DISABLED')
check('No bank shortcut in combat', not bagPress('PADBACK') and not GetCurrentKeyBoardFocus())
fire('PLAYER_REGEN_ENABLED')
SmartNavigation = nil
BankFrame:Hide()
fire('BANKFRAME_CLOSED')
controls.focusedFrame = bags

local setting
for _, page in ipairs(NS.SettingsPages()) do
  for _, row in ipairs(page.rows or {}) do
    if row.name == NS.L['Show controller letter keys for searches'] then setting = row end
  end
end
setting.set(true)
check('Optional letter grid still opens and filters bags', bagPress('PADBACK') and box:HasFocus()
  and bagPress('PAD1') and BagItemSearchBox:GetText() == 'q')
check('B restores the original bag filter', bagPress('PAD2') and BagItemSearchBox:GetText() == '' and not box:HasFocus())
setting.set(false)

local items = TradeCatItemsWindow
items:Show()
press(items, 'PADBACK')
check('Character inventory has a focused editor', box:HasFocus() and NS.BagsViewerState().typing)
check('Inventory hint uses controller buttons', searchHint():match('^A 搜索%s+Y 删除%s+B 取消$'))
box:Insert('铜矿')
check('Character inventory filters committed text live', NS.BagsViewerState().matches == 1)
box.scripts.OnEscapePressed(box)
check('Escape restores the viewer filter', NS.BagsViewerState().filter == '' and not box:HasFocus())
items:Hide()

AuctionHouseFrame = CreateFrame('Frame', 'AuctionHouseFrame', UIParent)
controls.focusedFrame = AuctionHouseFrame
fire('AUCTION_HOUSE_SHOW')
local window = TradeCatAuctionWindow
local function pad(button) press(window, button) end
local queries = Server.queries
local before = #queries
InputDeviceIconSetManager = {GetActiveInputDeviceIconSet = function() return 'Shapes' end}
pad('PAD1')
check('Reopening search picks up the active controller',
  searchHint():match('^Cross 搜索%s+Triangle 删除%s+Circle 取消$'))
InputDeviceIconSetManager = nil
box:Insert('取消测试')
pad('PAD2')
check('Controller cancel closes only the editor and sends no query',
  window:IsShown() and not box:HasFocus() and #queries == before)
pad('PAD1')
check('Buy search focuses a real edit box, not a raw keyboard listener', box:HasFocus() and box.maxBytes == 64
  and not window.scripts.OnChar and not window.scripts.OnKeyDown)
box.composing = true
box:SetText('tong')
box.scripts.OnEnterPressed(box)
pad('PAD1')
check('IME candidates do not trigger auction queries', box:HasFocus() and #queries == before)
box.composing = false
box:SetText('  铜矿石  ')
box.scripts.OnEnterPressed(box)
check('Enter searches once and saves the trimmed Chinese text', not box:HasFocus() and #queries == before + 1
  and queries[#queries] == '铜矿石' and NS.db.auctionSearches[1] == '铜矿石')

TradeCatAuctionSearchButton.scripts.OnClick()
check('Clicking search reopens the previous query', box:HasFocus() and box:GetText() == '铜矿石')
box:Insert('银矿石')
box.scripts.OnEscapePressed(box)
check('Escape cancels without searching', not box:HasFocus() and #queries == before + 1)
pad('PAD1')
check('Cancel keeps the prior query', box:GetText() == '铜矿石')
pad('PAD4')
pad('PAD1')
check('Y removes one whole character and A searches', queries[#queries] == '铜矿' and not box:HasFocus())
pad('PAD1')
pad('PADDDOWN')
pad('PADDDOWN')
pad('PAD1')
check('D-pad and A reuse recent searches', queries[#queries] == '铜矿石' and #NS.db.auctionSearches == 2)
local submitted = #queries
pad('PAD1')
box:Insert('不应提交')
chat:SetFocus()
check('Changing input focus closes the popup without submitting',
  chat:HasFocus() and not NS.Keyboard.IsShown() and #queries == submitted)
chat:ClearFocus()
pad('PAD1')
NS.AuctionWindow.ShowTab('Market')
check('Tab switch releases keyboard input', not box:HasFocus() and not NS.Keyboard.IsShown())
NS.AuctionWindow.ShowTab('Buy')
pad('PAD1')
fire('AUCTION_HOUSE_CLOSED')
check('Closing the auction house releases keyboard input', not box:HasFocus() and not NS.Keyboard.IsShown())

if select(2, ...).inactive then return end
local _, ns = ...
-- Keep only the mailbox wheel. No global bindings, combat wheel or input recorder.
local recipients, wheel, pages, index
function ns.RegisterWheelFeature(id, spec)
  if id == "recipients" then recipients = spec end
end
function ns.IsWheelKey() return false end
function ns.WheelPagesShown(id) return id == "recipients" and wheel and wheel:IsShown() end
function ns.RecordNote() end
function ns.WheelStickChoice(api)
  api.Checkbox(ns.db.mail, "release", false, "松开摇杆选中收件人", "关闭时需要按确认键选择，避免误填收件人。")
end
local function Draw()
  local p = pages[index]
  if not p then wheel:Hide(); return end
  wheel:Select(nil)
  wheel:SetTitle(p.label)
  wheel:SetCenter(nil, "收件人")
  wheel:SetPages(#pages, index)
  for i, direction in ipairs(ns.DIRECTIONS) do wheel:SetSlot(direction, p.slots[i]) end
  wheel:SetHintParts({ns.KeyGlyph("PADLSHOULDER",20).." / "..ns.KeyGlyph("PADRSHOULDER",20).." 翻页",
    ns.KeyGlyph("PAD1",20).." 选择",ns.KeyGlyph("PAD3",20).." 移除记录",ns.KeyGlyph("PAD4",20).." 列表",ns.KeyGlyph("PAD2",20).." 返回"})
end
function ns.OpenWheelPages(id)
  if InCombatLockdown() or id ~= "recipients" or not recipients then return end
  pages, index = recipients.pages(false), 1
  if #pages == 0 then ns.Print(recipients.empty); return end
  if not wheel then
    wheel = ns.CreateDirectionalMenu("TradeCatMailWheel")
    function wheel:OnShown() recipients.onOpen() end
    function wheel:OnHidden() recipients.onClose() end
    function wheel:OnShoulder(step) index = (index - 1 + step) % #pages + 1; Draw() end
    function wheel:OnActivate(direction, slot) slot.run(slot) end
    function wheel:OnStickRelease() if ns.db.mail.release then self:Activate() end end
    function wheel:OnTriangle() ns.SwitchRecipientPicker() end
    function wheel:OnSquare()
      local slot = self.selected and self.data[self.selected]
      local _, remove = recipients.square(slot)
      if remove then
        remove(slot); pages = recipients.pages(false); index = math.min(index, #pages); Draw()
      end
    end
  end
  Draw(); wheel:Show()
end
ns.On("PLAYER_REGEN_DISABLED", function() if wheel then wheel:Hide() end end)

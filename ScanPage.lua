if select(2, ...).inactive then return end
local _, ns = ...
local M, Window = ns.Market, ns.AuctionWindow
local L = ns.L
-- Same quest panels, stock button, fonts, row spacing, cursor and scroll thumb
-- as AuctionSellTab and AuctionOwn. Nothing is attached to Blizzard's auction frame.
local LEFT_WIDTH, GAP, PAD, HEADER, ROW = 256, 14, 10, 22, 24
local columns = {
  { key="total", title="整组估值", width=120 },
  { key="unit", title="拍卖行单价", width=116 },
  { key="count", title=_G.QUANTITY or "数量", width=54 },
}
local left, right, scroll, cursor, scanButton, notice, empty
local age, quotes, coverage, value
local items, rows = {}, {}
local eligible, total, selected, offset, visible = 0, 0, 0, 0, 1
local shown, focused, pending, lastScroll = false, false, false, 0
local function Money(amount) return GetMoneyString(math.floor(amount)) end
local function Number(n) return BreakUpLargeNumbers(n) end
local function Gather()
  local old = items[selected]
  local list, count, sum = {}, 0, 0
  if M.open and not InCombatLockdown() then
    local db = M.Snapshot()
    ns.EachBagItem(function(bag,slot,info)
      local sell, loc = ns.AuctionShade.Allowed(bag,slot,info)
      if sell~=true or ns.IsSecret(info.stackCount) then return end
      count=count+1
      if not db then return end
      local price,approximate=M.Lookup(info.itemID,loc)
      if not price or approximate then return end
      local qty=info.stackCount or 1
      local name=info.itemName or (info.hyperlink and info.hyperlink:match("%[(.-)%]")) or ("#"..info.itemID)
      list[#list+1]={id=info.itemID, name=name, icon=info.iconFileID, quality=info.quality,
        link=info.hyperlink, count=qty, unit=price, total=qty*price, pos=bag*1000+slot}
      sum=sum+qty*price
    end)
  end
  table.sort(list,function(a,b) if a.total==b.total then return a.pos<b.pos end return a.total>b.total end)
  items,eligible,total=list,count,sum
  if old then
    selected=math.min(selected,#items)
    for i,v in ipairs(items) do
      if v.pos==old.pos and v.id==old.id then selected=i; break end
    end
  end
end
local function Stat(text,y)
  local line=CreateFrame("Frame",nil,left)
  line:SetHeight(24)
  line:SetPoint("TOPLEFT",PAD,-y)
  line:SetPoint("TOPRIGHT",-PAD,-y)
  local label=line:CreateFontString(nil,"OVERLAY","GameFontNormal")
  label:SetPoint("LEFT",4,0); label:SetText(text)
  local amount=line:CreateFontString(nil,"OVERLAY","GameFontHighlight")
  amount:SetPoint("RIGHT",-4,0); amount:SetPoint("LEFT",label,"RIGHT",6,0)
  amount:SetJustifyH("RIGHT"); amount:SetWordWrap(false)
  return amount
end
local function EnsureRows()
  local top=PAD+HEADER
  visible=math.max(1,math.floor((right:GetHeight()-top-PAD)/ROW))
  for i=#rows+1,visible do
    local row=CreateFrame("Frame",nil,right)
    row:SetHeight(ROW)
    row:SetPoint("TOPLEFT",PAD,-top-(i-1)*ROW)
    row:SetPoint("TOPRIGHT",-PAD,-top-(i-1)*ROW)
    row.selection=row:CreateTexture(nil,"BACKGROUND")
    row.selection:SetAllPoints(); ns.SkinHighlight(row.selection)
    row.icon=row:CreateTexture(nil,"ARTWORK")
    row.icon:SetSize(ROW-4,ROW-4); row.icon:SetPoint("LEFT",2,0)
    for _,col in ipairs(columns) do
      local cell=row:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
      cell:SetPoint("RIGHT",-col.offset,0); cell:SetWidth(col.width-6)
      cell:SetJustifyH("RIGHT"); cell:SetWordWrap(false)
      row[col.key]=cell
    end
    row.name=row:CreateFontString(nil,"OVERLAY","GameFontHighlight")
    row.name:SetPoint("LEFT",row.icon,"RIGHT",6,0)
    row.name:SetPoint("RIGHT",row.count,"LEFT",-8,0)
    row.name:SetJustifyH("LEFT");row.name:SetWordWrap(false)
    rows[i]=row
  end
end
local function ActionText() return M.Busy() and "取消扫描" or "扫描价格" end
local function DrawSummary()
  local db=M.Snapshot()
  age:SetText(db and M.Age(db.at) or "尚未扫描")
  quotes:SetText(db and Number(db.count) or "—")
  coverage:SetText(db and (#items.." / "..eligible) or "—")
  value:SetText(db and Money(total) or "—")
  scanButton:SetText(ActionText())
  local status=M.status
  if M.Busy() then
    if M.phase=="waiting" then status="正在等待拍卖行响应…"
    elseif M.phase=="saving" then status="正在保存报价："..Number(M.count)
    else status="正在扫描："..Number(M.count).." 条报价" end
  end
  notice:SetText(status or "")
  empty:SetShown(#items==0)
  if #items==0 then
    empty:SetText(db and "背包中暂无匹配报价的可拍卖物品。" or (M.Busy() and "正在扫描…" or "扫描后显示背包物品的估值。"))
  end
  Window.SetStatus(M.ScopeLabel())
end
local function DrawRows()
  if not shown then return end
  EnsureRows()
  selected=math.min(selected,#items)
  if selected==0 then offset=0
  elseif selected<=offset then offset=selected-1
  elseif selected>offset+visible then offset=selected-visible end
  offset=math.max(0,math.min(offset,#items-visible))
  local target=scanButton
  for i,row in ipairs(rows) do
    local index=offset+i
    local entry=i<=visible and items[index]
    row:SetShown(entry and true or false)
    if entry then
      row.icon:SetTexture(entry.icon or ns.FALLBACK_ICON)
      row.name:SetText(entry.name)
      local c=ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[entry.quality]
      row.name:SetTextColor(c and c.r or 1,c and c.g or 1,c and c.b or 1)
      row.count:SetText(Number(entry.count))
      row.unit:SetText(Money(entry.unit)); row.total:SetText(Money(entry.total))
      row.selection:SetShown(index==selected)
      if index==selected then target=row end
    end
  end
  scroll:Update(offset,visible,#items)
  scroll:SetStickHint(focused and #items>visible)
  cursor:ClearAllPoints()
  cursor:SetPoint("RIGHT",target,"LEFT",ns.LIST_CURSOR_GAP,0)
  cursor:SetShown(focused)
  local current=items[selected]
  if focused and current and current.link and Window.TooltipOn() then
    Window.ShowTooltip(nil,current.link)
  else Window.HideTooltip() end
end
local function RefreshItems()
  if not shown then return end
  local ok,err=pcall(Gather)
  if not ok then ns.RecordError("bag value: "..tostring(err)) end
  DrawSummary(); DrawRows(); Window.Render()
end
local function Select(index)
  if not shown then return end
  local to=math.max(0,math.min(#items,index))
  if to==selected then return end
  selected=to
  DrawRows(); Window.Render()
end
local function Scroll(step)
  local to=math.max(0,math.min(#items-visible,offset+step))
  if not shown or to==offset then return end
  offset=to
  selected=math.max(offset+1,math.min(offset+visible,selected))
  DrawRows(); Window.Render()
end
local function Build(parent)
  left=ns.CreateQuestPanel(parent)
  left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(LEFT_WIDTH)
  local icon=left:CreateTexture(nil,"ARTWORK")
  icon:SetSize(40,40); icon:SetPoint("TOPLEFT",PAD+4,-PAD-4)
  icon:SetTexture("Interface\\AddOns\\TradeCat\\Cat.tga")
  local title=left:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
  title:SetPoint("LEFT",icon,"RIGHT",10,0); title:SetText("价格快照")
  age=Stat("上次扫描",72)
  quotes=Stat("市场报价",100)
  coverage=Stat("已匹配格数",136)
  value=Stat("背包估值",164)
  scanButton=CreateFrame("Button",nil,left,"UIPanelButtonTemplate")
  scanButton:SetSize(160,24); scanButton:SetPoint("TOP",0,-212)
  scanButton:SetScript("OnClick",function() if shown then M.Toggle() end end)
  notice=left:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
  notice:SetPoint("TOP",scanButton,"BOTTOM",0,-12); notice:SetWidth(LEFT_WIDTH-2*PAD-8)
  right=ns.CreateQuestPanel(parent)
  right:SetPoint("TOPLEFT",left,"TOPRIGHT",GAP,0);right:SetPoint("BOTTOMRIGHT",-22,0)
  local name=right:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
  name:SetPoint("TOPLEFT",PAD+4,-PAD-4);name:SetText(_G.AUCTION_HOUSE_HEADER_ITEM or _G.NAME or "物品")
  local x=4
  for _,col in ipairs(columns) do
    local header=right:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
    header:SetPoint("TOPRIGHT",-PAD-x,-PAD-4);header:SetText(col.title)
    col.offset=x; x=x+col.width
  end
  empty=right:CreateFontString(nil,"OVERLAY","GameFontDisable")
  empty:SetPoint("TOP",0,-80); empty:SetWidth(300)
  scroll=ns.CreateScrollIndicator(parent)
  scroll:SetPoint("TOPLEFT",right,"TOPRIGHT",8,2)
  scroll:SetPoint("BOTTOMLEFT",right,"BOTTOMRIGHT",8,-4)
  cursor=ns.CreateListCursor(parent)
  left:Hide(); right:Hide(); cursor:Hide(); scroll:Hide()
  right:EnableMouseWheel(true)
  right:SetScript("OnMouseWheel",function(_,delta) Scroll(-delta) end)
  right:SetScript("OnSizeChanged",function() if shown then DrawRows(); Window.Render() end end)
end
local function Press(button)
  if button=="PAD1" then M.Toggle()
  elseif button=="PAD2" and M.Busy() then M.Cancel()
  elseif button=="PADDUP" then Select(selected-1)
  elseif button=="PADDDOWN" then Select(selected+1)
  elseif button=="PADDLEFT" then Select(0)
  elseif button=="PADDRIGHT" then Select(math.max(1,selected))
  elseif button=="PADRSTICK" and items[selected] then Window.ToggleTooltip(); DrawRows()
  else return false end
  return true
end
local function Prompts()
  local list={{"PAD1",ActionText()}}
  if #items>0 then list[#list+1]={"DPAD_UPDOWN",L["Select"]} end
  if #items>visible then list[#list+1]={"RSTICK_UPDOWN",L["Scroll"]} end
  if items[selected] then list[#list+1]={"PADRSTICK",Window.TooltipOn() and L["Hide tooltip"] or L["Show tooltip"]} end
  list[#list+1]={"PAD2",M.Busy() and "停止" or (_G.CLOSE or L["Close"])}
  return list
end
M.Watch(function()
  if not shown then return end
  if M.Busy() then DrawSummary(); Window.Render() else RefreshItems() end
end)
ns.On("BAG_UPDATE_DELAYED",RefreshItems)
ns.On("ITEM_DATA_LOAD_RESULT",function()
  if not shown or pending or M.Busy() then return end
  pending=true
  C_Timer.After(.25,function() pending=false; RefreshItems() end)
end)
Window.AddPage("Market",{
  Build=Build,
  Show=function()
    selected,offset=0,0
    left:Show();right:Show();shown=true;RefreshItems()
  end,
  Hide=function()
    shown=false;left:Hide();right:Hide();scroll:Hide();cursor:Hide();Window.HideTooltip()
    if M.Busy() then M.Cancel() end
  end,
  Focus=function(has) focused=has; if shown then DrawRows() end end,
  Press=Press,
  Update=function()
    local _,y=ns.RightStick()
    local now=GetTime()
    if y and math.abs(y)>=.35 and now-lastScroll>=.05 then
      lastScroll=now;Scroll(y>0 and -1 or 1)
    end
  end,
  Prompts=Prompts,
})

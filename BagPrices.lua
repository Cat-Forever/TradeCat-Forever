if select(2, ...).inactive then return end
local _, ns = ...
local M, AH, bags = ns.Market, C_AuctionHouse, ContainerFrameCombinedBags
local Shade, pool, pending = {}, {}, {}
ns.AuctionShade = Shade
local holder
if bags then
  holder = CreateFrame("Frame",nil,bags)
  -- Above item buttons (level 10), below the separate marks and category labels.
  holder:SetAllPoints(); holder:SetFrameLevel(bags:GetFrameLevel()+12)
  holder:EnableMouse(false)
end
function Shade.Clear()
  for i=1,#pool do pool[i]:Hide() end
  wipe(pending)
end
-- Never infer auctionability from quality, vendor price, a missing quote or
-- itemID. Two copies of the same item can have different binding states.
local function Location(bag,slot,info)
  if not info or ns.IsSecret(info.itemID) or not info.itemID or ns.IsSecret(info.isLocked) or info.isLocked then return end
  if C_Item.IsItemDataCachedByID and not C_Item.IsItemDataCachedByID(info.itemID) then
    if not pending[info.itemID] then
      pending[info.itemID] = true
      C_Item.RequestLoadItemDataByID(info.itemID)
    end
    return
  end
  local loc = ItemLocation:CreateFromBagAndSlot(bag,slot)
  if not loc:IsValid() or not C_Item.DoesItemExist(loc) then return end
  return loc
end
function Shade.Allowed(bag,slot,info)
  local loc=Location(bag,slot,info)
  if not loc then return end
  local ok, yes = pcall(AH.IsSellItemValid,loc,false)
  if ok and not ns.IsSecret(yes) then return yes,loc end
end
-- The merchant can take many soulbound items that cannot be auctioned.
-- Refundable purchases stay visible even if they have no cash sell price.
local merchantOpen = false
local function VendorAllowed(bag,slot,info)
  if not info or ns.IsSecret(info.hasNoValue) then return end
  if not info.hasNoValue then return true end
  local loc=Location(bag,slot,info)
  if not loc then return end
  if not C_Item.CanBeRefunded then return false end
  local ok, refundable=pcall(C_Item.CanBeRefunded,loc)
  if ok and not ns.IsSecret(refundable) then return refundable end
end
local function ActiveRule()
  if not ns.db or InCombatLockdown() then return end
  if M.open then
    if ns.db.marketShade~=false then return Shade.Allowed end
  elseif merchantOpen and ns.db.vendorShade~=false then
    return VendorAllowed
  end
end
-- Anchor to the rendered slot, not the inset icon. Forever's normal quality
-- frame is 37x37; the top-aligned quest texture is 37x38. Use its own bottom
-- when visible. Never stretch a small quest badge or an oversized glow over a slot.
local function CoverSlot(cover,btn)
  local quest=btn.IconQuestTexture
  local edge=btn.IconBorder
  local target=btn
  if edge and edge:IsShown() and math.abs(edge:GetWidth()-btn:GetWidth())<.01
    and math.abs(edge:GetHeight()-btn:GetHeight())<.01 then
    target=edge
  end
  if quest and quest:IsShown() and math.abs(quest:GetWidth()-btn:GetWidth())<.01 then
    local extra=quest:GetHeight()-btn:GetHeight()
    if extra>0 and extra<=1.01 then
      local layout=ns.BagsLayout
      if not layout or not layout.Active() or layout.pitch-layout.cell+.01>=extra*layout.slotScale then
        target=quest
      end
    end
  end
  cover:ClearAllPoints()
  cover:SetAllPoints(target)
end
function Shade.Draw(list)
  local allowed=ActiveRule()
  if not holder or not allowed then
    Shade.Clear(); return
  end
  local count=0
  for _,cell in ipairs(list) do
    local btn,bag,slot = cell[1],cell[2],cell[3]
    local info = C_Container.GetContainerItemInfo(bag,slot)
    if btn:IsShown() and allowed(bag,slot,info) == false then
      count=count+1
      local cover=pool[count]
      if not cover then
        cover=holder:CreateTexture(nil,"OVERLAY")
        cover:SetColorTexture(.09,.105,.12,.73)
        pool[count]=cover
      end
      CoverSlot(cover,btn)
      cover:Show()
    end
  end
  for i=count+1,#pool do pool[i]:Hide() end
end
local queued=false
local function Refresh()
  if not bags or not ActiveRule() then Shade.Clear(); return end
  if queued then return end
  queued=true
  C_Timer.After(0,function()
    queued=false
    if not ActiveRule() or not bags:IsShown() then Shade.Clear(); return end
    if ns.BagsLayout and ns.BagsLayout.Usable() and ns.UpdateBagMarks then
      ns.UpdateBagMarks()
    elseif bags.EnumerateValidItems then
      local cells={}
      for _,b in bags:EnumerateValidItems() do
        if b.GetBagID and b.GetID then cells[#cells+1]={b,b:GetBagID(),b:GetID()} end
      end
      Shade.Draw(cells)
    end
  end)
end
if bags then bags:HookScript("OnShow",Refresh); bags:HookScript("OnHide",Shade.Clear) end
for _,event in ipairs({"AUCTION_HOUSE_SHOW","BAG_UPDATE_DELAYED","ITEM_LOCK_CHANGED","PLAYER_REGEN_ENABLED","QUEST_ACCEPTED","QUEST_TURNED_IN","QUEST_REMOVED"}) do ns.On(event,Refresh) end
local refundRefresh=false
local function VendorChanged()
  if not merchantOpen or M.open then return end
  Refresh()
  -- On a new purchase the refund flag may reach the client after the bag event.
  if not refundRefresh then
    refundRefresh=true
    C_Timer.After(.55,function()
      refundRefresh=false
      if merchantOpen and not M.open then Refresh() end
    end)
  end
end
local function SetMerchant(open)
  if merchantOpen==open then return end
  merchantOpen=open
  if open then VendorChanged() else Refresh() end
end
ns.On("MERCHANT_SHOW",function() SetMerchant(true) end)
ns.On("MERCHANT_CLOSED",function() SetMerchant(false) end)
ns.On("MERCHANT_UPDATE",VendorChanged)
ns.On("BAG_UPDATE_DELAYED",VendorChanged)
local merchantType=Enum.PlayerInteractionType and Enum.PlayerInteractionType.Merchant
if merchantType then
  ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",function(_,kind) if kind==merchantType then SetMerchant(true) end end)
  ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE",function(_,kind) if kind==merchantType then SetMerchant(false) end end)
end
ns.On("PLAYER_LEAVING_WORLD",function() merchantOpen=false; Shade.Clear() end)
ns.On("AUCTION_HOUSE_CLOSED",function() Shade.Clear(); if merchantOpen then Refresh() end end)
ns.On("PLAYER_REGEN_DISABLED",Shade.Clear)
ns.On("ITEM_DATA_LOAD_RESULT",function(_,id,success)
  if not ns.IsSecret(id) and pending[id] then
    pending[id]=nil
    if success then Refresh() end
  end
end)
local function FindBag(tooltip)
  local info = tooltip.GetProcessingTooltipInfo and tooltip:GetProcessingTooltipInfo()
  if info and info.getterName=="GetBagItem" and info.getterArgs then return info.getterArgs[1],info.getterArgs[2] end
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  if owner and not ns.Forbidden(owner) and owner.GetBagID and owner.GetID then return owner:GetBagID(),owner:GetID() end
end
-- Only replace the native sell line on item tooltips we actually decorate.
-- The client can show a stack total there. ItemInfo's 11th field is for ONE item.
local processor=TooltipDataProcessor
local itemType=Enum.TooltipDataType and Enum.TooltipDataType.Item
local sellType=Enum.TooltipDataLineType and Enum.TooltipDataLineType.SellPrice
local native=setmetatable({}, {__mode="k"})
local function Context(tip,data)
  if not ns.db or ns.db.marketTooltip==false or InCombatLockdown() then return end
  if not tip or not tip.AddDoubleLine or tip.isShopping or ns.Forbidden(tip) then return end
  if type(data)~="table" or ns.IsSecret(data.id) or type(data.id)~="number" then return end
  local request=tip.GetProcessingTooltipInfo and tip:GetProcessingTooltipInfo()
  if request and request.append then return end
  local bag,slot=FindBag(tip)
  if not ns.IsSecret(bag) and not ns.IsSecret(slot) and type(bag)=="number" and type(slot)=="number" then
    local info=C_Container.GetContainerItemInfo(bag,slot)
    if info and not ns.IsSecret(info.itemID) and info.itemID==data.id then
      return data.id, ItemLocation:CreateFromBagAndSlot(bag,slot), info
    end
  end
  if tip==GameTooltip or tip==_G.TradeCatItemsTooltip or tip==_G.TradeCatAuctionTooltip then
    return data.id
  end
end
local function MerchantUnit(id,info)
  if info and (ns.IsSecret(info.hasNoValue) or info.hasNoValue) then return end
  local link=info and info.hyperlink
  local token=not ns.IsSecret(link) and link or id
  local price=select(11,C_Item.GetItemInfo(token))
  if not ns.IsSecret(price) and type(price)=="number" and price>0 then return price end
end
local function BeforeSell(tip,line)
  local request=tip.GetProcessingTooltipInfo and tip:GetProcessingTooltipInfo()
  local data=request and request.tooltipData
  if not data or data.type~=itemType then return end
  local id,_,info=Context(tip,data)
  if not id then return end
  local unit=MerchantUnit(id,info)
  -- If the unit is not available, leave the native line in place. Never
  -- interpret its amount as a per-unit price or rewrite buy/repair costs.
  native[tip]={data=data,unit=unit}
  return unit~=nil
end
local function Append(tip,data)
  local seen=native[tip]
  native[tip]=nil
  local id,loc,info=Context(tip,data)
  if not id then return end
  local unit
  if seen and seen.data==data then
    unit=seen.unit
  else
    unit=MerchantUnit(id,info)
    -- Older clients without a line filter may already have drawn the vendor price.
    if unit and sellType and data.lines then
      for _,line in ipairs(data.lines) do
        if line.type==sellType then unit=nil; break end
      end
    end
  end
  if unit then tip:AddDoubleLine("商人单价",GetMoneyString(unit),1,.82,0,1,1,1) end
  local price,approximate=M.Lookup(id,loc)
  if price and price>0 then
    local text=GetMoneyString(price)
    tip:AddDoubleLine("拍卖行单价",approximate and ("≈ "..text) or text,1,.82,0,1,1,1)
  end
end
if processor and processor.AddTooltipPostCall and itemType then
  if processor.AddLinePreCall and sellType then
    processor.AddLinePreCall(sellType,function(tip,line)
      local ok,replace=pcall(BeforeSell,tip,line)
      return ok and replace==true
    end)
  end
  processor.AddTooltipPostCall(itemType,function(tip,data)
    local ok,err=pcall(Append,tip,data)
    if not ok then ns.RecordError("market tooltip: "..tostring(err)) end
  end)
end
ns.RegisterSettingsSection(2,"市场价格",function(api)
  api.Checkbox(ns.db,"marketShade",true,"标灰不可上拍的物品","只在拍卖行打开时显示，不会改动物品或手柄焦点。",Refresh)
  api.Checkbox(ns.db,"marketTooltip",true,"物品提示显示单价","显示商人收购单价及上一次扫描的拍卖行单价。没有价格的项目不显示。")
end,"auction")

ns.RegisterSettingsSection(60.1,"",function(api)
  api.Checkbox(ns.db,"vendorShade",true,"标灰商人不收的物品","只在商人窗口打开时标灰不可出售的物品。可退款的物品保持明亮。不会自动出售任何物品。",Refresh)
end,"bags")

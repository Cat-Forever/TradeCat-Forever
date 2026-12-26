local checks=0
local function check(k,c)assert(c,k);checks=checks+1;print('PASS',checks,k)end
local tip={}
function tip:GetProcessingTooltipInfo()return self.req end
function tip:NumLines()return #self.lines end
function tip:AddDoubleLine(k,v)self.lines[#self.lines+1]=k..' '..v end
function tip:AddLine(k) self.lines[#self.lines+1]=k end
function tip:AddLineDataText(line) if line.leftText then self:AddLine(line.leftText) end end
local info={itemID=42,itemName='布料',stackCount=20,sell=true,key={itemID=42},hyperlink='item:42'}
Server.inventory={info}
local function show(withVendor)
  tip.lines={}
  local data={type=Enum.TooltipDataType.Item,id=42,lines={{type=Enum.TooltipDataLineType.None,leftText='物品属性'}}}
  if withVendor then table.insert(data.lines,{type=Enum.TooltipDataLineType.SellPrice,price=200}) end
  tip.req={tooltipData=data,getterName='GetBagItem',getterArgs={0,1}}
  for _,line in ipairs(data.lines)do TooltipDataHandlerMixin.ProcessLineData(tip,line) end
  callbacks[#callbacks](tip,data)
  return table.concat(tip.lines,'|')
end
check('Before scan: native stack sell total replaced by one vendor unit',show(true)=='物品属性|商人单价 10c')
check('Vendor unit also shown when game has no sell line',show(false)=='物品属性|商人单价 10c')
local prices={[42]=1250}
local db={prices=prices,variants={},at=time()-89999,count=90}
TradeCatPrices['91:Horde']=db
local expected='物品属性|商人单价 10c|拍卖行单价 1250c'
NS.db.marketStack=true
check('Both unit rows, no extra price, branding or age even on an old scan',show(true)==expected)
check('Rebuild does not duplicate native or addon price',show(true)==expected)
info.stackCount=7; check('Changing quantity never changes unit prices',show(false)==expected)
info.hasNoValue=true;check('Unsellable still shows AH unit',show(false)=='物品属性|拍卖行单价 1250c')
prices[42]=nil;check('No price -> no fake zero or empty label',show(false)=='物品属性');info.hasNoValue=false;prices[42]=1250
NS.db.marketTooltip=false;check('Disabled preserves original sell line',show(true)=='物品属性|native sell 200');NS.db.marketTooltip=true
Server.combat=true;check('Combat preserves native processing',show(true)=='物品属性|native sell 200');Server.combat=false
tip.isShopping=true;check('Comparison untouched',show(true)=='物品属性|native sell 200');tip.isShopping=false
local get=C_Item.GetItemInfo;C_Item.GetItemInfo=function()end;check('Uncached API does not discard native data',show(true)=='物品属性|native sell 200|拍卖行单价 1250c');C_Item.GetItemInfo=get
AuctionHouseFrame=CreateFrame('Frame','AuctionHouseFrame',UIParent)
fire('AUCTION_HOUSE_SHOW');Server.complete=true;fire('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED')
local panels={};local cursor,scroll
local qp,sc,cu=NS.CreateQuestPanel,NS.CreateScrollIndicator,NS.CreateListCursor
NS.CreateQuestPanel=function(...) local p=qp(...);table.insert(panels,p);return p end
NS.CreateScrollIndicator=function(...)scroll=sc(...);return scroll end
NS.CreateListCursor=function(...)cursor=cu(...);return cursor end
for i=1,28 do Server.inventory[i]={itemID=i,quality=1,stackCount=2,itemName='材料'..i,hyperlink='item:'..i,sell=true,key={itemID=i}};prices[i]=i*10 end
NS.AuctionWindow.ShowTab('Market');marketPage.Focus(true)
NS.CreateQuestPanel,NS.CreateScrollIndicator,NS.CreateListCursor=qp,sc,cu
local btn
for _,o in ipairs(objects)do if o.template=='UIPanelButtonTemplate' and o.parent==panels[1] then btn=o end end
check('CC quest panels and stock button',#panels==2 and btn and btn.text=='扫描价格')
check('Controller cursor starts at native button; scroll indicator visible',cursor.shown and cursor.anchor[2]==btn and scroll.shown)
marketPage.Press('PADDDOWN');local first=cursor.anchor[2]
check('First row is highest value, 24px row, 20px item icon',first.name.text=='材料28' and first.height==24 and first.icon.height==20 and first.total.text=='560c' and first.unit.text=='280c')
check('Selection follows focus',first.selection.shown and GameTooltip.itemLink=='item:28')
marketPage.Press('PADRSTICK');check('R3 hides item tooltip',not GameTooltip.shown)
marketPage.Press('PADDLEFT'); check('Left goes to scan control',cursor.anchor[2]==btn)
local function shownRows() local n=0;for _,o in ipairs(objects) do if o.parent==panels[2] and o.count and o.shown then n=n+1 end end;return n end
panels[2]:SetHeight(210);panels[2].scripts.OnSizeChanged();check('Resize recycles and hides excess rows',shownRows()==7)
panels[2].scripts.OnMouseWheel(panels[2],-1);check('Mouse wheel changes page offset',first.name.text=='材料27')
NS.RightStick=function()return 0,-1 end;marketPage.Update();check('Right stick scrolls native list',first.name.text=='材料26')
marketPage.Focus(false);check('No cursor when controller on bags',not cursor.shown)
marketPage.Focus(true);btn.scripts.OnClick();check('Original scan action available from stock button',NS.Market.Busy() and btn.text=='取消扫描');marketPage.Press('PAD2');check('Back cancels and restores last snapshot',not NS.Market.Busy() and NS.Market.Snapshot()==db)
NS.AuctionWindow.ShowTab('Options');check('Other tab leaves no snapshot UI',not panels[1].shown and not panels[2].shown and not scroll.shown and not cursor.shown)
check('No recorded Lua errors',#NS.db.errors==0)

local function row(id,price,qty,suffix)
 return {itemKey={itemID=id,itemSuffix=suffix or 0,itemLevel=0,battlePetSpeciesID=0},minPrice=price,totalQuantity=qty}
end
local function deliver(rows,complete,first)
  Server.rows,Server.complete=rows,complete
  fire(first and 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED')
end
local n=0
local function check(label,cond) n=n+1; assert(cond,label);print('PASS',n,label) end
local function clean() for _,e in ipairs(NS.db.errors) do print('RECORDED ERROR',e.message) end; assert(#NS.db.errors==0,'errors recorded') end
local M, D, A=NS.Market, NS.AuctionData, NS.AuctionWindow
check('SavedVariables initialized',NS.db==TradeCatDB and TradeCatPrices~=nil)
check('Vendor automation opt-in',NS.db.vendor.sellJunk==false and NS.db.vendor.repair==false)
check('No scan outside AH',not M.Start() and #Server.queries==0)
local a,b,c=row(31,1250,200),row(32,100,1,1),row(32,230,1,2)
Server.inventory={{itemID=31,itemName='铜矿石',stackCount=20,sell=true,key=a.itemKey},{itemID=32,itemName='测试装备',stackCount=1,sell=true,key=c.itemKey},{itemID=32,itemName='绑定的装备',stackCount=1,sell=false,key=c.itemKey}}
local list={}
for i=1,3 do
 local b=CreateFrame('Button'); b.slot=i; b.bag=0; list[i]={b,0,i}; b.icon=CreateFrame('texture')
end
local function shadeCount()
 local n=0;for _,v in ipairs(objects) do if v.fill and v.fill[4]==.73 and v.shown then n=n+1 end end
 return n
end
local function hasText(x) for _,obj in ipairs(objects) do if type(obj.text)=='string' and obj.text:find(x,1,true) then return true end end end
ContainerFrameCombinedBags.cells={list[1][1],list[2][1],list[3][1]}
NS.BagsLayout.rows={{buttons=ContainerFrameCombinedBags.cells,real={true,true,true}}}
AuctionHouseFrame=CreateFrame('frame','AuctionHouseFrame',UIParent)
fire('AUCTION_HOUSE_SHOW')
check('Auction window displayed',TradeCatAuctionWindow:IsShown())
check('Sellability check uses slot',NS.AuctionShade.Allowed(0,2,Server.inventory[2]) and NS.AuctionShade.Allowed(0,3,Server.inventory[3])==false)
Server.missing=32; NS.AuctionShade.Draw(list)
check('Wait for uncached item', Server.requested==32 and shadeCount()==0)
Server.missing=nil;fire('ITEM_DATA_LOAD_RESULT',32,true); NS.UpdateBagMarks();check('Shade on real bag row',shadeCount()==1)
NS.db.marketShade=false;NS.UpdateBagMarks();check('Shade preference',shadeCount()==0);NS.db.marketShade=true
if D.searching then deliver({a},true,true) end
check('Switch to scan page',A.ShowTab('Market') and hasText('价格快照'))
local baseline=#Server.queries
Server.ready=false
TradeCatAuctionWindow.scripts.OnGamePadButtonDown(TradeCatAuctionWindow,'PAD1')
check('PAD1 initiates, throttled',M.Busy() and #Server.queries==baseline)
check('Blocked duplicate start',not M.Start())
Server.ready=true;tick(.45)
check('One unfiltered query',#Server.queries==baseline+1 and Server.queries[#Server.queries]=='')
deliver({a,b},false,true)
check('Next page requested',Server.more>=1 and not M.Snapshot())
local req=Server.more; deliver({a,b},false,true);check('Ignore repeated page',Server.more==req)
deliver({a,b,c,row(34,1,0),row(35,0,4)},true,false)
local db=M.Snapshot()
check('Commit full result, ignore zero quantity/price',db.count==3 and M.Lookup(31)==1250 and not M.Busy())
check('Suffixes separate',M.Lookup(32,{slot=2})==230 and M.Lookup(32)==100 and select(2,M.Lookup(32)))
check('Bag total excludes bound slot',hasText('25230c') and hasText('2 / 2'))
local tip={lines={}}
function tip:GetProcessingTooltipInfo() return {getterName='GetBagItem',getterArgs={0,1}} end
function tip:AddDoubleLine(k,v) self.lines[#self.lines+1]=k..' '..v end
function tip:AddLine(k) self.lines[#self.lines+1]=k end
local function tt() tip.lines={};callbacks[#callbacks](tip,{id=31}) end
tt(); check('Two unit prices, vendor first',#tip.lines==2 and tip.lines[1]=='商人单价 10c' and tip.lines[2]=='拍卖行单价 1250c')
NS.db.marketStack=true;tt();check('Legacy preference cannot add a stack value',#tip.lines==2 and tip.lines[2]=='拍卖行单价 1250c')
NS.db.marketTooltip=false;tt();check('Disable tip',#tip.lines==0);NS.db.marketTooltip=true
clock=clock+3;assert(M.Start());deliver({a},false,true);C_AuctionHouse.SendBrowseQuery({searchString='other-addon'});deliver({b},true,true)
check('Competing query does not overwrite snapshot',not M.Busy() and db==M.Snapshot())
clock=clock+3;assert(M.Start());deliver({a},false,true);D.Browse({text='other'});deliver({c},true,true)
check('Player search gets priority',D.results[1]==c and not M.Busy() and db==M.Snapshot())
clock=clock+3;assert(M.Start());deliver({a},false,true);fire('AUCTION_HOUSE_BROWSE_FAILURE');check('Failure safe',db==M.Snapshot() and not M.Busy())
clock=clock+3;assert(M.Start());deliver({},true,true);check('Empty reply safe',db==M.Snapshot() and not M.Busy())
clock=clock+3;assert(M.Start());deliver({a},false,true);fire('AUCTION_HOUSE_CLOSED');deliver({c},true,false)
check('Close clears masks + cancels + ignores late reply',not M.Busy() and db==M.Snapshot() and shadeCount()==0)
tt();check('Price persists outside auction house',#tip.lines==2 and tip.lines[2]=='拍卖行单价 1250c')
clean()

check('3 settings pages',#NS.SettingsPages()==3)
clock=clock+5;fire('AUCTION_HOUSE_SHOW');if D.searching then deliver({a},true,true) end
A.ShowTab('Market');assert(M.Start())
local bulk={}; for i=1,15000 do bulk[i]=row(100+i,11000+i,1) end
deliver(bulk,true,true)
check('Large result spread across frames',M.Busy() and M.phase=='saving' and M.Snapshot()==db)
M.Cancel();tick(.3);check('Cancel during merge',M.Snapshot()==db and not M.Busy())
clock=clock+5;assert(M.Start());deliver(bulk,true,true)
for i=1,60 do tick(.01) end
local saved=M.Snapshot();check('15k entries safely committed',not M.Busy() and saved.count==15000 and M.Lookup(15100)==26000)
clock=clock+5;assert(M.Start());deliver({a},true,true);check('Suspicious truncated scan rejected',M.Snapshot()==saved and not M.Busy())
clock=clock+5;assert(M.Start());tick(36);check('Timeout',not M.Busy() and M.Snapshot()==saved)
clock=clock+5;assert(M.Start()); A.ShowTab('Options');check('Tab leave ends scan',not M.Busy() and M.Snapshot()==saved)
fire('AUCTION_HOUSE_CLOSED')
UnitFactionGroup=function()return 'Alliance' end
fire('AUCTION_HOUSE_SHOW');check('Faction isolation',M.Snapshot()==nil);fire('AUCTION_HOUSE_CLOSED')
UnitFactionGroup=function()return 'Horde' end
MailFrame=CreateFrame('Frame','MailFrame');SendMailFrame=CreateFrame('Frame','SendMailFrame')
SendMailNameEditBox=CreateFrame('EditBox','SendMailNameEditBox')
NS.db.mail.recent={'测试收件人'}; NS.OpenRecipients();check('Mail wheel opens',NS.WheelPagesShown('recipients'))
local wheel=TradeCatMailWheel
wheel.scripts.OnGamePadButtonDown(wheel,'PADDUP');wheel.scripts.OnGamePadButtonDown(wheel,'PAD1')
check('Mail chooses recipient but does not send',SendMailNameEditBox.text=='测试收件人' and not NS.WheelPagesShown('recipients'))
NS.db.mail.style='list';NS.OpenRecipients(); check('Alternate mail list',NS.RecipientListShown());NS.HideRecipientList()
local vend=0; C_Container.UseContainerItem=function()vend=vend+1 end
for _,i in ipairs(Server.inventory) do i.quality=0;i.hyperlink='item:'..i.itemID end
fire('MERCHANT_SHOW');check('No auto sale by default',vend==0);fire('MERCHANT_CLOSED')
NS.db.vendor.sellJunk=true;NS.BagsData.SetLocked(32,true);fire('MERCHANT_SHOW'); tick(.2);tick(.2)
check('Vendor setting respects lock',vend==1); fire('MERCHANT_CLOSED')
clean()

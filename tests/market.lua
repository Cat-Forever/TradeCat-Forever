local checks,failed=0,0
local function check(case,cond)
  checks=checks+1
  if not cond then failed=failed+1 end
  print(cond and 'PASS' or 'FAIL',checks,case)
end
local AH,M,A,D=C_AuctionHouse,NS.Market,NS.AuctionWindow,NS.AuctionData
local realm,normalized,id,faction='','',0,'Horde'
function GetRealmID() return id end
function GetRealmName() return realm end
function GetNormalizedRealmName() return normalized end
function UnitFactionGroup()return faction end
local merchant=CreateFrame('Frame','MerchantFrame');merchant:Hide()
AuctionHouseFrame=CreateFrame('Frame','AuctionHouseFrame',UIParent)
ITEM_QUALITY_COLORS={}
function C_Item.CanBeRefunded(loc) return Server.inventory[loc.slot].refundable==true end
function C_Item.GetItemMaxStackCount(n) return n==33 and 1 or 20 end
local postcount=25
function AH.GetAvailablePostCount()return postcount end
function AH.GetItemCommodityStatus(loc) return Server.inventory[loc.slot].itemID==31 and Enum.ItemCommodityStatus.Commodity or Enum.ItemCommodityStatus.Item end
function AH.GetItemKeyInfo(key) return {itemName='test',isEquipment=false} end
function AH.SendSearchQuery()end
function AH.SendSellSearchQuery()end
local posted=0
AH.PostCommodity=function()posted=posted+1 end
AH.PostItem=AH.PostCommodity
AH.CalculateCommodityDeposit=function(itemID,duration,n) return 3*n end
AH.CalculateItemDeposit=function(loc,duration,n)return 2*n end
function ItemLocation:CreateFromBagAndSlot(bag,slot) return {bag=bag,slot=slot,IsValid=function()return true end,GetBagAndSlot=function(self)return self.bag,self.slot end} end
local function item(n,qty,sell,noValue,refundable)
 return {itemID=n,itemName='item'..n,stackCount=qty,sell=sell,hasNoValue=noValue,refundable=refundable,quality=1,key={itemID=n},hyperlink='item:'..n}
end
local function row(n,cost) return {itemKey={itemID=n},minPrice=cost,totalQuantity=5} end
local function reply(records,complete,first)
 Server.rows,Server.complete=records,complete
 fire(first and 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED')
end
local function enterAH()
 fire('AUCTION_HOUSE_SHOW'); if D.searching then reply({row(31,25)},true,true) end
end
function TradeCatAuctionTooltip:NumLines() return 0 end
function GameTooltip:NumLines() return 0 end
local function press(button)
 TradeCatAuctionWindow.scripts.OnGamePadButtonDown(TradeCatAuctionWindow,button)
 TradeCatAuctionWindow.scripts.OnGamePadButtonUp(TradeCatAuctionWindow,button)
end
local bags=ContainerFrameCombinedBags
local function fill(items)
 Server.inventory=items; bags.cells={};local real={}
 for i=1,#items do local b=CreateFrame('Button',nil,bags); b.slot=i;b.bag=0;b.icon=CreateFrame('texture');bags.cells[i]=b;real[i]=true end
 NS.BagsLayout.rows={{buttons=bags.cells,real=real}}
end
local function shaded()
 local result={}
 for _,o in ipairs(objects)do if o.fill and o.fill[4]==.73 and o.shown then for i,b in ipairs(bags.cells) do if o.fullAnchor==b or o.fullAnchor==b.IconBorder or o.fullAnchor==b.IconQuestTexture then result[#result+1]=tostring(i) end end end end
 table.sort(result);return table.concat(result,',')
end

fill({item(31,20,true,false),item(31,5,true,false),item(32,1,false,true),item(33,1,false,false),item(34,1,false,true,true)})
enterAH(); A.ShowTab('Sell');press('PAD1')
local function state()return NS.AuctionSellListing()end
check('Sell list defaults to all 25 across stacks',state() and state().quantity==25 and state().max==25)
press('PAD1');check('A selects 1',state().quantity==1)
press('PAD1');check('A repeated stays at 1',state().quantity==1)
press('PADDRIGHT');check('D-pad fine adjustment',state().quantity==2)
press('PAD1');check('A from intermediate amount goes to 1',state().quantity==1)
check('Bag shortcut defaults to maximum',NS.AuctionSellFromBags(0,2) and state().quantity==25)
postcount=12;NS.AuctionSellFromBags(0,1);check('Post limit respected',state().quantity==12 and state().max==12)
postcount=25;NS.AuctionSellFromBags(0,1,{quantity=7});check('Explicit lower plan preserved',state().quantity==7)
check('Quantity changes never post',posted==0)
A.ShowTab('Market');local before=#Server.queries;local success=M.Start()
check('Scan can start when every realm field is blank',success and #Server.queries==before+1 and Server.queries[#Server.queries]=='')
reply({row(31,332)},false,true);reply({row(31,332),row(998,454)},true,false)
check('Captures prices for items not yet owned',M.Lookup(998)==454)
fire('AUCTION_HOUSE_CLOSED');check('Price remains outside AH',M.Lookup(31)==332)
merchant:Show();fire('MERCHANT_SHOW');tick(.02)
check('Vendor dims only no-value and non-refundable',shaded()=='3')
merchant:Hide();fire('MERCHANT_CLOSED');check('Close restores all',shaded()=='')
check('Snapshot held per character, no global unknown bucket',TradeCatCharacterPrices==M.Snapshot() and next(TradeCatPrices)==nil and M.ScopeLabel()=='当前角色')
local fall=TradeCatCharacterPrices
TradeCatCharacterPrices=nil;check('Second character isolated when realm missing',M.Snapshot()==nil);TradeCatCharacterPrices=fall
local priceTip={lines={}}
function priceTip:GetProcessingTooltipInfo()return {getterName='GetBagItem',getterArgs={0,6}} end
function priceTip:AddDoubleLine(a,b)self.lines[#self.lines+1]=b end
function priceTip:AddLine(a)self.lines[#self.lines+1]=a end
Server.inventory[6]=item(998,4,true,false); callbacks[#callbacks](priceTip,{id=998});Server.inventory[6]=nil
check('New loot after scan shows two unit prices',#priceTip.lines==2 and priceTip.lines[1]=='10c' and priceTip.lines[2]=='454c')
NS.db.marketShade=false;fire('PLAYER_INTERACTION_MANAGER_FRAME_SHOW',Enum.PlayerInteractionType.Merchant); tick(.05)
check('Merchant does not depend on AH preference',shaded()=='3')
NS.db.vendorShade=false;NS.UpdateBagMarks();check('Merchant switch off clears shading',shaded()=='')
NS.db.vendorShade=true;Server.inventory[3].isLocked=true;fire('ITEM_LOCK_CHANGED');tick(.05)
check('No false shading while item locked',shaded()=='')
Server.inventory[3].isLocked=nil;Server.missing=32;fire('ITEM_LOCK_CHANGED');tick(.05)
check('Uncached item waits for data',shaded()=='' and Server.requested==32)
Server.missing=nil;fire('ITEM_DATA_LOAD_RESULT',32,true);tick(.03);check('Item data refresh shade',shaded()=='3')
Server.inventory[3].refundable=true; tick(.60);tick(.05);check('Delayed refund restores icon',shaded()=='')
Server.inventory[3].refundable=false; Server.inventory[3],Server.inventory[4]=Server.inventory[4],Server.inventory[3]
fire('BAG_UPDATE_DELAYED');tick(.01);check('Shading follows slot change',shaded()=='4')
Server.combat=true;fire('PLAYER_REGEN_DISABLED');check('Combat clears overlays',shaded()=='')
Server.combat=false;fire('PLAYER_REGEN_ENABLED');tick(.01);check('Leaving combat restores overlays',shaded()=='4')
fire('PLAYER_INTERACTION_MANAGER_FRAME_HIDE',Enum.PlayerInteractionType.Merchant); tick(.7);tick(.02);check('Late events cannot restore vendor shading after close',shaded()=='')
NS.db.marketShade=true;NS.db.vendorShade=false;clock=clock+3;enterAH();NS.UpdateBagMarks();check('AH still uses sellability, not vendor cash or refund',shaded()=='3,4,5')
A.ShowTab('Market');M.Start();reply({row(31,777)},false,true);fire('AUCTION_HOUSE_CLOSED');check('No metadata + interrupted scan preserves last good snapshot',M.Snapshot()==fall and not M.Busy())
clock=clock+3;enterAH();A.ShowTab('Market');M.Start();reply({row(31,777)},false,true);realm='Test Realm';reply({row(31,777),row(32,1)},true,false)
check('Metadata available mid-scan, raw realm still works when normalized is empty',TradeCatPrices['Test Realm:Horde']==M.Snapshot() and M.Lookup(31)==777 and TradeCatCharacterPrices==nil)
clock=clock+3;realm='';normalized='';id=91;M.Start();reply({row(31,99)},true,true)
check('Numeric legacy realm/faction key supported',TradeCatPrices['91:Horde']==M.Snapshot() and M.Lookup(31)==99)
clock=clock+3;M.Start();reply({row(31,11)},false,true);faction='Alliance';reply({row(31,11),row(998,301)},true,false)
check('Genuine market change aborts write',TradeCatPrices['91:Horde'].prices[31]==99 and TradeCatPrices['91:Alliance']==nil and not M.Busy())
fire('AUCTION_HOUSE_CLOSED');fire('PLAYER_LEAVING_WORLD');faction=nil;id=nil;realm=nil;normalized=nil
clock=clock+4;enterAH();A.ShowTab('Market');M.Start();reply({row(12345,12)},true,true);check('Nil metadata can still scan',M.Lookup(12345)==12 and M.ScopeLabel()=='当前角色')
fire('AUCTION_HOUSE_CLOSED');fire('PLAYER_LEAVING_WORLD');faction='Horde';id=91;clock=clock+4
fill({item(32,12,true,false),item(32,5,true,false),item(33,1,true,false)});postcount=12
enterAH();A.ShowTab('Sell');press('PAD1')
check('Grouped noncommodity total respects per-post limit',state() and state().quantity==17 and state().max==17 and state().perPost==12)
press('PAD1');check('Noncommodity minimum and no auto-post',state().quantity==1 and posted==0)
postcount=1;NS.AuctionSellFromBags(0,3);press('PAD1');check('Single item stays 1',state().quantity==1 and state().max==1)
fire('AUCTION_HOUSE_CLOSED');check('No errors',#NS.db.errors==0)

print('Total',checks,'failed',failed)
assert(failed==0,'Regression(s)')

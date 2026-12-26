local B=ContainerFrameCombinedBags
local list={}
local quality,quest
local function add(id,style)
 local btn=CreateFrame('Button',nil,B); btn.bag=0;btn.slot=id;btn:SetSize(37,37)
 btn.icon=btn:CreateTexture();btn.icon:SetSize(34,34)
 btn.IconBorder=btn:CreateTexture();btn.IconBorder:SetSize(37,37);btn.IconBorder:SetShown(style~='plain')
 btn.IconQuestTexture=btn:CreateTexture();btn.IconQuestTexture:SetSize(37,38);btn.IconQuestTexture:SetShown(style=='quest')
 Server.inventory[id]={itemID=id,sell=id==4,hasNoValue=id~=4,stackCount=1,quality=2}
 list[#list+1]={btn,0,id};return btn
end
local normal=add(1,'plain');quality=add(2,'quality');quest=add(3,'quest');local sellable=add(4,'quality')
local layout=NS.BagsLayout;B.cells={normal,quality,quest,sellable}
layout.rows={{buttons=B.cells,real={true,true,true,true}}}
local function marks()
 local out={};for _,v in ipairs(objects) do if v.fill and v.fill[4]==.73 and v.shown then out[#out+1]=v end end;return out
end
local n=0;local function check(k,c) assert(c,k); n=n+1;print('PASS',n,k) end
NS.Market.open=true;NS.UpdateBagMarks(); local out=marks()
check('Only unsellable slots shaded',#out==3)
check('Entire slot replaces inset icon, even when icon is smaller',out[1].fullAnchor==normal)
check('Exact quality border',out[2].fullAnchor==quality.IconBorder)
check('Gold quest border bottom, full 38 height',out[3].fullAnchor==quest.IconQuestTexture and out[3].fullAnchor:GetHeight()==38)
check('Overlay above buttons but below marks',out[1].parent.level>B:GetFrameLevel()+10 and out[1].parent.level<B:GetFrameLevel()+19)
for _,s in ipairs({.80,1,1.15,1.30}) do
 layout.slotScale=s;layout.cell=37*s;layout.pitch=layout.cell+5
 NS.UpdateBagMarks();local v=marks()
 check('Scale '..s..' follows stock textures',v[2].fullAnchor==quality.IconBorder and v[3].fullAnchor==quest.IconQuestTexture)
end
layout.pitch=layout.cell;NS.UpdateBagMarks();check('No overlap at zero spacing',marks()[3].fullAnchor==quest.IconBorder)
layout.pitch=layout.cell+5;quest.IconQuestTexture:SetSize(18,18);NS.UpdateBagMarks();check('Small badge does not shrink shade',marks()[3].fullAnchor==quest.IconBorder)
quest.IconQuestTexture:SetSize(37,38);quest.IconQuestTexture:Hide();fire('QUEST_ACCEPTED');tick(.1);check('Quest updated without opening the bag again',marks()[3].fullAnchor==quest.IconBorder)
quest.IconQuestTexture:Show();Server.inventory[1].sell=true;NS.UpdateBagMarks();out=marks();check('Reused shade reanchors after items move',#out==2 and out[1].fullAnchor==quality.IconBorder and out[2].fullAnchor==quest.IconQuestTexture)
fire('AUCTION_HOUSE_CLOSED');check('No stale covers',#marks()==0)
fire('MERCHANT_SHOW');tick(.1);check('Vendor matches same quest and quality extents',#marks()==3 and marks()[3].fullAnchor==quest.IconQuestTexture and marks()[2].fullAnchor==quality.IconBorder)
fire('MERCHANT_CLOSED');check('Merchant closes cleanly',#marks()==0 and #NS.db.errors==0)

local function nop() end
function wipe(t) for k in pairs(t) do t[k]=nil end return t end
function strtrim(x) return x:match('^%s*(.-)%s*$') end
function strlenutf8(s) return #s end
function time() return 1812345678 end
function date() return '12:20' end
function GetRealmID() return 91 end
function GetRealmName() return 'Test' end
function UnitFactionGroup() return 'Horde' end
function GetLocale() return 'zhCN' end
function UnitName() return 'Mock' end
function UnitClass() return 'Test','WARRIOR' end
function GetMoney() return 5566332 end
function GetMoneyString(n) return n..'c' end
function GetBuildInfo() return '1.60.1', '71619', '', 16001 end
function InCombatLockdown() return Server.combat end
function geterrorhandler() return nop end
seterrorhandler=nop; PlaySound=nop
clock=5; function GetTime() return clock end
local timers={}
C_Timer={After=function(dt,fn) timers[#timers+1]={t=clock+dt,f=fn} end}
function tick(dt)
  clock=clock+dt
  local old=timers; timers={}
  for _,t in ipairs(old) do if t.t<=clock then t.f() else timers[#timers+1]=t end end
end
C_AddOns={GetAddOnMetadata=function() return MockVersion end, IsAddOnLoaded=function() return false end}
C_EventUtils={IsEventValid=function() return true end}
C_Texture={GetAtlasInfo=function(atlas)
  if atlas:match('^bags%-button%-autosort%-') or atlas:match('^common%-button%-square%-gray%-') or atlas=='bag-arrow' then
    return {}
  end
end}
SlashCmdList={}; SOUNDKIT={}; UISpecialFrames={}; UIParentManagedFramePositions={}
local function constants() return setmetatable({},{__index=function(t,k) local id=#t+1; t[id]=true;t[k]=id;return id end}) end
Enum=setmetatable({},{__index=function(t,k) t[k]=constants();return t[k] end})
Enum.ItemQuality.Poor=0
local regs={}
function fire(ev,...) for _,f in ipairs(regs[ev] or {}) do if f.scripts.OnEvent then f.scripts.OnEvent(f,ev,...) end end end
local methods={}
function methods:RegisterEvent(ev) regs[ev]=regs[ev] or {}; table.insert(regs[ev],self) end
function methods:SetScript(k,f) self.scripts[k]=f end
function methods:HookScript(k,f) local old=self.scripts[k]; self.scripts[k]=function(...) if old then old(...) end; f(...) end end
function methods:GetScript(k) return self.scripts[k] end
function methods:CreateTexture(name) return CreateFrame('texture',name,self) end
function methods:CreateFontString(name) return CreateFrame('font',name,self) end
function methods:CreateMaskTexture(name) return CreateFrame('mask',name,self) end
function methods:CreateAnimationGroup() return CreateFrame('ag',nil,self) end
function methods:CreateAnimation() return CreateFrame('anim',nil,self) end
function methods:GetParent() return self.parent end
function methods:GetName() return self.name end
function methods:Hide() if self.shown then self.shown=false; if self.scripts.OnHide then self.scripts.OnHide(self) end end end
function methods:Show() if not self.shown then self.shown=true; if self.scripts.OnShow then self.scripts.OnShow(self) end end end
function methods:IsShown() return self.shown end
methods.IsVisible=methods.IsShown
function methods:SetShown(b) if b then self:Show() else self:Hide() end end
function methods:SetScale(scale) self.scale=scale end
function methods:GetScale() return self.scale or 1 end
function methods:GetEffectiveScale() return self:GetScale() * (self.parent and self.parent:GetEffectiveScale() or 1) end
function methods:GetEffectiveAlpha() return 1 end
function methods:GetWidth() return self.width or 760 end
function methods:GetHeight() return self.height or 420 end
function methods:GetSize() return self:GetWidth(),self:GetHeight() end
function methods:GetUnboundedStringWidth() return self:GetStringWidth() end
function methods:GetStringHeight() return 14 end
function methods:GetFont() return 'font',14 end
function methods:GetNumPoints() return 1 end
function methods:SetFrameStrata(strata) self.strata=strata end
function methods:GetFrameStrata() return self.strata or (self.parent and self.parent:GetFrameStrata()) or 'DIALOG' end
function methods:EnableMouse(enabled) self.mouse=enabled end
function methods:SetAtlas(atlas) self.atlas=atlas end
function methods:GetAtlas() return self.atlas end
function methods:SetButtonState(state) self.state=state end
function methods:GetButtonState() return self.state or 'NORMAL' end
function methods:GetText() return self.text or '' end
function methods:SetText(text)
  self.text=text
  if self.kind=='EditBox' then
    self.highlighted=false
    if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self,false) end
  end
end
local focus
function GetCurrentKeyBoardFocus() return focus end
function methods:HasFocus() return focus==self end
function methods:SetFocus()
  assert(self.kind=='EditBox')
  if focus==self then return end
  if focus then focus:ClearFocus() end
  focus=self
  if self.scripts.OnEditFocusGained then self.scripts.OnEditFocusGained(self) end
end
function methods:ClearFocus()
  if focus~=self then return end
  focus=nil
  if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
end
function methods:HighlightText() self.highlighted=true end
function methods:Insert(s) self:SetText((self.highlighted and '' or self:GetText())..s) end
function methods:IsInIMECompositionMode() return self.composing==true end
function methods:SetMaxBytes(n) self.maxBytes=n end
function methods:SetMaxLetters(n) self.maxLetters=n end
function methods:GetMaxLetters() return self.maxLetters or 0 end
function methods:SetColorTexture(r,g,b,a) self.fill={r,g,b,a} end
function methods:SetSize(w,h) self.width,self.height=w,h end
function methods:GetTop() return 780 end
function methods:GetLeft() return 20 end
function methods:GetBottom() return 150 end
function methods:GetRight() return 850 end
function methods:SetPoint(...) self.anchor={...} end
function methods:GetPoint() return 'CENTER',UIParent,'CENTER',0,0 end
function methods:EnumerateValidItems() return ipairs(self.cells or {}) end
function methods:GetBagID() return self.bag end
function methods:GetTextColor() return 1,1,1 end
local mt={__index=function(t,k) if methods[k] then return methods[k] end; if k:find('^[A-Z]') and (k:match('^Is') or k:match('^Set') or k:match('^Get') or k:match('^Enable') or k:match('^Register') or k:match('^Clear') or k:match('^Add') or k:match('^Disable') or k:match('^Update') or k:match('^Stop') or k:match('^Play') or k:match('^Start') or k:match('^Unregister') or k:match('^Raise')) then return nop end end}
objects={}
function CreateFrame(kind,name,parent,template)
 local f=setmetatable({kind=kind,name=name,parent=parent,template=template,shown=true,scripts={}},mt)
 if template=='InputIconTextureFrameTemplate' then f.BeginHold=nop;f.EndHold=nop end
 if name then _G[name]=f end
 objects[#objects+1]=f
 return f
end
UIParent=CreateFrame('Frame','UIParent');UIParent:SetSize(1920,1080)
GameTooltip=CreateFrame('GameTooltip','GameTooltip',UIParent)
ContainerFrameCombinedBags=CreateFrame('Frame','ContainerFrameCombinedBags',UIParent)
GamepadBagBar=CreateFrame('Frame','GamepadBagBar',UIParent)
BagItemSearchBox=CreateFrame('EditBox','BagItemSearchBox',ContainerFrameCombinedBags)
GamepadBagBar.GetBagButton=nop
InputUtil={IsGamepadUIEnabled=function() return true end}
function hooksecurefunc(tbl,fn,post)
 if type(tbl)=='string' then return end
 local orig=tbl[fn]; tbl[fn]=function(...) local v=orig(...);post(...);return v end
end
Server={ready=true, queries={}, more=0, rows={}, complete=false, inventory={}, combat=false}
C_AuctionHouse={
 IsThrottledMessageSystemReady=function() return Server.ready end,
 SendBrowseQuery=function(q) table.insert(Server.queries,q.searchString) end,
 RequestMoreBrowseResults=function() Server.more=Server.more+1 end,
 GetBrowseResults=function() return Server.rows end,
 HasFullBrowseResults=function() return Server.complete end,
 IsSellItemValid=function(loc,err) assert(err==false); return Server.inventory[loc.slot].sell end,
 GetItemKeyFromItem=function(loc) return Server.inventory[loc.slot].key end,
 SearchForFavorites=nop
}
C_Container={GetContainerNumSlots=function(bag) return bag==0 and #Server.inventory or 0 end,
 GetContainerItemInfo=function(bag,slot) return Server.inventory[slot] end}
C_Item={IsItemDataCachedByID=function(id)return id~=Server.missing end, DoesItemExist=function() return true end, RequestLoadItemDataByID=function(id) Server.requested=id end}
ItemLocation={CreateFromBagAndSlot=function(_,b,s) return {bag=b,slot=s,IsValid=function()return true end} end}
callbacks={};TooltipDataProcessor={AddTooltipPostCall=function(k,f) callbacks[#callbacks+1]=f end}
NS={}
function debugstack() return 'mock' end
GameFontHighlight=CreateFrame('Font');GameFontNormal=GameFontHighlight
function Mixin(target,...) for _,src in ipairs({...}) do for k,v in pairs(src) do target[k]=v end end return target end
function CreateFromMixins(...) return Mixin({},...) end
UnitAffectingCombat=InCombatLockdown
function GetCVarBool() return false end
function GetCVar() return '' end
function GetBindingKey() end
function GetBindingAction() return '' end
function IsGamePadFreelookEnabled()return false end
function strsplit() return '' end
_G.GetTimePreciseSec=GetTime
_G.GetScreenHeight=function()return 1080 end
_G.GetScreenWidth=function()return 1920 end
function methods:GetHighlightTexture() return CreateFrame('texture') end
function methods:GetNormalTexture() return CreateFrame('texture') end
function methods:GetRegions() return nil end
function methods:GetChildren()return nil end
function methods:GetID()return self.slot or 0 end
BreakUpLargeNumbers=tostring
function GetCoinTextureString(n) return n..'c' end
local function setting()return {SetLabelFormatter=nop} end
local function category() return {},{AddInitializer=nop} end
Settings={RegisterVerticalLayoutCategory=category,RegisterVerticalLayoutSubcategory=category,RegisterAddOnSetting=setting,RegisterProxySetting=setting,CreateSliderOptions=setting,CreateSlider=setting,VarType=constants(),RegisterAddOnCategory=nop,CreateCheckbox=setting}
MinimalSliderWithSteppersMixin={Label={Right=1}}
CreateSettingsListSectionHeaderInitializer=setting
CreateSettingsButtonInitializer=setting
function C_Item.GetItemInfo() return '模拟',nil,1,1,nil,'','',nil,nil,nil,10 end
function GetCursorInfo() end
function methods:GetStringWidth()return #tostring(self.text or "")*7 end
function methods:SetHeight(h) self.height=h end


lineFilters={}
function TooltipDataProcessor.AddLinePreCall(k,fn) lineFilters[k]=fn end
function methods:NumLines()return self.numLines or 0 end
function methods:SetOwner(owner)self.owner=owner end
function methods:GetOwner()return self.owner end
function methods:SetHyperlink(link) self.numLines=1;self.itemLink=link end

function methods:ClearAllPoints() self.anchor=nil;self.fullAnchor=nil end
function methods:SetAllPoints(target) self.fullAnchor=target or self.parent;self.anchor={'ALL',self.fullAnchor} end
-- A raised window takes the frames in its own subtree with it.
function methods:SetFrameLevel(n)
  self.level=n
  self.levelOffset=self.parent and n-self.parent:GetFrameLevel()
end
function methods:GetFrameLevel()
  return self.levelOffset and self.parent:GetFrameLevel()+self.levelOffset or self.level or 10
end


-- Model the tooltip price line: a filter may consume it before default rendering.
TooltipDataHandlerMixin={}
function TooltipDataHandlerMixin:ProcessLineData(line)
  local filter=lineFilters[line.type]
  if filter and filter(self,line) then return end
  self:AddLineDataText(line)
  if line.type==Enum.TooltipDataLineType.SellPrice then
    self:AddLine('native sell '..line.price)
  end
end

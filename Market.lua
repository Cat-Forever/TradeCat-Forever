if select(2, ...).inactive then return end
local _, ns = ...
local D, AH = ns.AuctionData, C_AuctionHouse
local M = { open = false, count = 0, status = "" }
ns.Market = M
local job, own, lastStop, scope, listeners = nil, nil, -10, nil, {}
local function Now() return GetServerTime and GetServerTime() or time() end
-- Realm APIs can return 0, nil or an empty string for the entire session on Forever.
-- Identity selects the storage bucket, never whether the client may browse.
local function Read(fn, ...)
  if type(fn) ~= "function" then return end
  local ok, value = pcall(fn, ...)
  if not ok or ns.IsSecret(value) then return end
  if type(value) == "number" and value > 0 then return tostring(value) end
  if type(value) == "string" and value ~= "0" and value:find("%S") then return value end
end
local function Identify()
  local id = Read(GetRealmID)
  local name = Read(GetNormalizedRealmName) or Read(GetRealmName)
  local faction = Read(UnitFactionGroup, "player")
  local realm = id or name
  -- Keep the original account-wide keys when the game provides a realm and faction.
  local key = realm and faction and (realm..":"..faction) or nil
  return { id=id, name=name, faction=faction, key=key }
end
local function Conflicts(a,b)
  if a.faction and b.faction and a.faction ~= b.faction then return true end
  if a.id and b.id then return a.id ~= b.id end
  if a.name and b.name then return a.name:gsub("%s+","") ~= b.name:gsub("%s+","") end
  return false
end
local function Resolve()
  local current = Identify()
  -- An initially missing value can become available while a scan is in flight.
  if scope and not Conflicts(scope,current) then
    current.id = current.id or scope.id
    current.name = current.name or scope.name
    current.faction = current.faction or scope.faction
    local realm = current.id or current.name
    current.key = realm and current.faction and (realm..":"..current.faction) or nil
  end
  scope = current
  return current
end
local function Changed()
  for _, f in ipairs(listeners) do
    local ok, err = pcall(f)
    if not ok then ns.RecordError("market view: "..tostring(err)) end
  end
end
function M.Watch(f) listeners[#listeners+1] = f end
function M.Snapshot()
  local here = scope or Resolve()
  local shared = here.key and TradeCatPrices and TradeCatPrices[here.key]
  local personal = TradeCatCharacterPrices
  if personal and not Conflicts(personal, here) and (not shared or personal.at > shared.at) then
    return personal
  end
  return shared
end
function M.ScopeLabel()
  local here = scope or Resolve()
  if not here.key or (TradeCatCharacterPrices and M.Snapshot() == TradeCatCharacterPrices) then
    return "当前角色"
  end
  return here.name or "本服市场"
end
function M.Busy() return job ~= nil end
function M.Age(t)
  local seconds = math.max(0, Now()-t)
  if seconds < 60 then return "刚刚" end
  if seconds < 3600 then return math.floor(seconds/60).." 分钟前" end
  if seconds < 86400 then return math.floor(seconds/3600).." 小时前" end
  return math.floor(seconds/86400).." 天前 · 已过期"
end
function M.Key(key)
  local id, lv, suffix, species = key.itemID, key.itemLevel or 0, key.itemSuffix or 0, key.battlePetSpeciesID or 0
  if lv == 0 and suffix == 0 and species == 0 then return id end
  return table.concat({id,lv,suffix,species}, ":")
end
function M.Lookup(itemID, loc)
  local db = M.Snapshot()
  if not (db and db.prices and itemID) then return end
  local fallback = db.variants and db.variants[itemID]
  if loc and AH.GetItemKeyFromItem then
    local ok, key = pcall(AH.GetItemKeyFromItem, loc)
    if ok and key and key.itemID == itemID then
      local exact = db.prices[M.Key(key)]
      if exact then return exact, false end
      return fallback or db.prices[itemID], true
    end
  end
  if fallback then return fallback, true end
  return db.prices[itemID], false
end
local function Stop(text, quiet)
  if not job then return end
  job, own, lastStop = nil, nil, GetTime()
  D.StopScan()
  M.status = text
  M.phase, M.count = nil, 0
  if not quiet then ns.Print(text) end
  Changed()
end
function M.Cancel() Stop("扫描已取消，原有报价不变。") end
function M.Interrupt() Stop("检测到其他查询，本次未保存。") end
local function Issue(text)
  M.status = text; ns.Print(text); Changed(); return false
end
local function Failed() Stop("没有收到完整报价，请稍后重试。") end
local function Protect(j, f)
  if job ~= j then return end
  local ok, err = pcall(f)
  if not ok then ns.RecordError("scan: "..tostring(err)); Failed() end
end
-- Only process the final cumulative list, in small slices. SavedVariables never
-- references a staging table until every slice is checked and the AH is still open.
local function Process(j, rows)
  local nextDB = { prices = {}, variants = {}, count = 0, at = Now() }
  local cursor, total = 1, #rows
  M.phase = "saving"
  local function batch()
    if job ~= j then return end
    Protect(j, function()
      local last = math.min(total, cursor + 349)
      for i=cursor,last do
        local r = rows[i]
        local key = r and r.itemKey
        if key and type(key.itemID)=="number" and key.itemID > 0 and (r.totalQuantity or 0)>0 and (r.minPrice or 0)>0 then
          local id, value = M.Key(key), r.minPrice
          local old = nextDB.prices[id]
          if not old then nextDB.count = nextDB.count+1 end
          if not old or old > value then nextDB.prices[id] = value end
          if id ~= key.itemID and (key.battlePetSpeciesID or 0)==0 then
            local cur = nextDB.variants[key.itemID]
            if not cur or cur > value then nextDB.variants[key.itemID] = value end
          end
        end
      end
      cursor = last+1; j.last = GetTime(); M.count = last
      if last < total then Changed(); C_Timer.After(0, batch); return end
      if not M.open or nextDB.count == 0 or not AH.HasFullBrowseResults() then Failed(); return end
      local here = Resolve()
      if Conflicts(j.scope,here) then Stop("市场已切换，本次扫描未保存。请重新扫描。"); return end
      local previous = M.Snapshot()
      if previous and previous.count > 100 and nextDB.count < previous.count*0.25 then
        Stop("本次数量异常，已保留上次报价。请检查其他拍卖插件。")
        return
      end
      if here.key then
        TradeCatPrices[here.key] = nextDB
        -- A later verified scan supersedes this character's previous fallback only.
        if TradeCatCharacterPrices and not Conflicts(TradeCatCharacterPrices,here) then
          TradeCatCharacterPrices = nil
        end
      else
        -- No global "unknown" bucket: the client persists this snapshot per character.
        nextDB.id, nextDB.name, nextDB.faction = here.id, here.name, here.faction
        TradeCatCharacterPrices = nextDB
      end
      Stop(("扫描完成，已保存 %d 条参考价。"):format(nextDB.count))
    end)
  end
  batch()
end
local function Results(j, results, full)
  if job ~= j or not j.sent or M.phase == "saving" then return end
  local size = #results
  if size < j.n then M.Interrupt(); return end
  if full then
    if size == 0 then Failed(); return end
    j.n = size; Process(j, results); return
  end
  -- Repeated UPDATED notifications may report the same cumulative list.
  if size == j.n and j.requested then return end
  j.n, j.last, j.requested = size, GetTime(), true
  M.phase, M.count = "reading", size
  Changed(); D.ScanMore()
end
local function StartQuery(j)
  local ok = D.ScanBrowse({
    Sent = function(query) j.sent=true; own=query; j.last=GetTime() end,
    Returned = function() own=nil end,
    Results = function(rows,full) Protect(j, function() Results(j,rows,full) end) end,
    Failed = Failed,
    Stopped = function() Stop("已中止扫描，未改动上次报价。",true) end,
  })
  if not ok then Failed() end
end
local function Watchdog(j)
  if job ~= j then return end
  if not M.open or InCombatLockdown() or GetTime()-j.last>35 or GetTime()-j.start>300 then
    Stop("扫描中断或超时，未改动上次报价。")
    return
  end
  if not j.queued and not D.searching and D.Ready() then
    j.queued=true
    Protect(j, function() StartQuery(j) end)
  end
  if job == j then C_Timer.After(0.4, function() Watchdog(j) end) end
end
function M.Start()
  if job then return false end
  if not M.open then return Issue("请先打开拍卖行。") end
  if InCombatLockdown() then return Issue("请在战斗结束后扫描。") end
  if GetTime() - lastStop < 2 then return Issue("请稍等两秒再试。") end
  if not (AH and AH.SendBrowseQuery and AH.GetBrowseResults and AH.HasFullBrowseResults and AH.RequestMoreBrowseResults) then
    return Issue("当前客户端不支持分页扫描。")
  end
  job = {scope=Resolve(), start=GetTime(), last=GetTime(), n=0}
  M.phase, M.count, M.status = "waiting", 0, ""
  Changed(); Watchdog(job); return true
end
function M.Toggle() if job then M.Cancel() else M.Start() end end
-- Post-hooks never replace Blizzard methods. A browse outside this queue can
-- replace the whole result list even while our scan is waiting for a new page.
if hooksecurefunc and AH then
  if AH.SendBrowseQuery then
    pcall(hooksecurefunc,AH,"SendBrowseQuery",function(query)
      if job and (not own or query ~= own) then M.Interrupt() end
    end)
  end
  for _,name in ipairs({"SearchForFavorites","SendBrowseQueryByKey","SendBrowseQueryByKeys"}) do
    if AH[name] then pcall(hooksecurefunc,AH,name,function() if job then M.Interrupt() end end) end
  end
end
ns.OnInit(function()
  if type(TradeCatPrices) ~= "table" then TradeCatPrices = {} end
  local v = TradeCatCharacterPrices
  if type(v) ~= "table" or type(v.prices) ~= "table" or type(v.count) ~= "number" or type(v.at) ~= "number" then
    TradeCatCharacterPrices = nil
  end
  scope = nil
end)
ns.On("PLAYER_ENTERING_WORLD", function() scope=nil; Resolve() end)
ns.On("PLAYER_LEAVING_WORLD", function() Stop("已离开当前市场。",true); M.open=false; scope=nil end)
ns.On("PLAYER_REGEN_DISABLED", M.Cancel)
ns.On("AUCTION_HOUSE_SHOW", function() M.open = true; Resolve(); M.status="" end)
ns.On("AUCTION_HOUSE_CLOSED", function() M.open=false; Stop("拍卖行已关闭。",true) end)
ns.RegisterCommand("scan","扫描当前市场；/tcat scan stop 取消",function(arg)
  if arg == "stop" then M.Cancel(); return end
  if M.Busy() then ns.Print("扫描中："..M.count.." 条。使用 /tcat scan stop 取消。")
  else
    if M.open and not InCombatLockdown() then ns.AuctionWindow.ShowTab("Market") end
    M.Start()
  end
end)
ns.RegisterCommand("price","显示本服报价时间和数量",function()
  local db=M.Snapshot()
  ns.Print(db and ("%s · 上次扫描：%s，%d 条参考价。"):format(M.ScopeLabel(),M.Age(db.at),db.count) or "尚未扫描。请在拍卖行按 /tcat scan。")
end)
ns.On("PLAYER_LOGIN",function()
  if ns.AddonLoaded("Baganator") or ns.AddonLoaded("Auctionator") then
    ns.Print("建议停用 Baganator 和 Auctionator，以免背包被替换或扫描被其他查询打断。")
  end
end)

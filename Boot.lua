local _, ns = ...
-- Do not attach a second set of hooks to the same controller windows.
local function Loaded(name)
  return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name)
end
if Loaded("ControllerCompanion") then
  ns.inactive = true
  local function warn() print("|cffffca72TradeCat|r：检测到 Controller Companion，已暂停 TradeCat。请停用原插件后重载界面。") end
  local event = CreateFrame("Frame")
  event:RegisterEvent("PLAYER_LOGIN")
  event:SetScript("OnEvent", warn)
  SLASH_TRADECAT1, SLASH_TRADECAT2 = "/tradecat", "/tcat"
  SlashCmdList.TRADECAT = warn
  return
end
ns.AddonLoaded = Loaded

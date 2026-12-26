if select(2, ...).inactive then return end
local _, ns = ...

-- This addon's settings and /tradecat auction. The addon loads with the main
-- one at login, before its settings are built (PLAYER_LOGIN), so its page
-- is there from the start, also before the first visit to an auction
-- house: the "auction" page (Settings.lua's EXTENSIONS), a child node
-- under TradeCat in Blizzard's panel and a tab of its own in
-- the settings window. Turned off in the addon list, the window shows the
-- tab grayed with a button to turn it back on. The saved values stay in
-- the main addon's table (ns.db), so turning the addon off and on keeps
-- them.

local function Enabled()
  return ns.db and ns.db.auctionWindow ~= false
end

-- On or off, also while the auction house is open.
local function SetEnabled(on)
  ns.db.auctionWindow = on and true or false
  if ns.AuctionWindow then
    ns.AuctionWindow.SetEnabled(on)
  end
end

-- The tab says "Auction House", so the page has no header of its own ("").
ns.RegisterSettingsSection(1, "", function(api)
  api.Checkbox(ns.db, "auctionWindow", true, "手柄拍卖行窗口",
    "关闭后使用游戏原生窗口。仍可输入 /tcat scan。",
    SetEnabled)
  if ns.WindowScale then
    ns.WindowScale.Row(api, "auction", ns.L["Window size"], ns.L["The size of the auction house window."])
  end
end, "auction")

ns.RegisterCommand("auction", "the controller auction house window (on|off)", function(arg)
  arg = strtrim(arg or ""):lower()
  local which = arg:match("^tooltip%s+(%a+)$")
  if which == "own" or which == "blizzard" then
    if ns.AuctionWindow then
      ns.AuctionWindow.HideTooltip()
    end
    ns.db.auctionOwnTooltip = which == "own"
    ns.Print(("The auction window's item tooltip is %s."):format(which == "own" and "our own" or "Blizzard's"))
    return
  end
  local method = arg:match("^hide%s+(%a+)$")
  if method == "anim" or method == "alpha" or method == "none" then
    ns.db.auctionWindowHide = method
    if ns.AuctionWindow then
      ns.AuctionWindow.HideChanged()
    end
    ns.Print(("Blizzard's auction house window is hidden by: %s."):format(method))
    return
  elseif arg == "on" or arg == "off" then
    SetEnabled(arg == "on")
  end
  ns.Print(("The controller auction house window is %s. /tradecat auction on|off"):format(Enabled() and "on" or "off"))
end)

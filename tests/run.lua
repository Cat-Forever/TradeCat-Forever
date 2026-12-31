-- Run from the repository root with Lua 5.1. No game installation or live data.
assert(_VERSION == 'Lua 5.1', 'Use Lua 5.1 or a compatible LuaJIT runtime')
local files, version = {}, nil
for line in io.lines('TradeCat.toc') do
  version = version or line:match('^## Version: (%S+)')
  local file = line:match('^([^#].-%.lua)%s*$')
  if file then files[#files+1] = file:gsub('\\', '/') end
end
assert(version and #files > 0, 'Invalid manifest')

local function run(environment, path, ...)
  local chunk = assert(loadfile(path))
  setfenv(chunk, environment)
  return chunk(...)
end

local function boot(disabled)
  local env = setmetatable({MockVersion = version}, {__index = _G})
  env._G = env
  run(env, 'tests/mock.lua')
  env.C_AddOns.IsAddOnLoaded = function(name)
    return disabled and name == 'ControllerCompanion'
  end
  for _, file in ipairs(files) do
    if not disabled and file == 'ScanPage.lua' then
      local addPage = env.NS.AuctionWindow.AddPage
      env.NS.AuctionWindow.AddPage = function(key, page)
        if key == 'Market' then env.marketPage = page end
        return addPage(key, page)
      end
    end
    run(env, file, 'TradeCat', env.NS)
  end
  return env
end

local paused = boot(true)
assert(paused.NS.inactive and not paused.NS.AuctionWindow and not paused.NS.Market)
print('PASS: no duplicate UI when Controller Companion is loaded')
for _, suite in ipairs({'trading', 'market', 'tooltips', 'shading', 'search', 'layers'}) do
  local env = boot(false)
  if suite == 'search' then env.TradeCatDB = {bagKeyboard = true} end -- pre-upgrade default
  env.fire('ADDON_LOADED', 'TradeCat')
  env.fire('PLAYER_LOGIN')
  run(env, 'tests/' .. suite .. '.lua')
  assert(#env.NS.db.errors == 0, suite .. ': recorded Lua error')
end
print('All offline tests passed for TradeCat ' .. version)

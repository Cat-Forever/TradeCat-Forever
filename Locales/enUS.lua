if select(2, ...).inactive then return end
local _, ns = ...

-- Texts the player sees. English is the base: a key with no translation
-- shows the key itself, so code can write L["Rumble"] and other languages
-- only need to list what differs (Locales/deDE.lua and so on, loaded after
-- this file; each returns early unless it is the client's language).
--
-- To add a language: copy Locales/deDE.lua to Locales/<locale>.lua, change
-- the locale check, translate the values (keep %s, %d and |c...|r codes),
-- and list the file in TradeCat.toc after enUS.lua.
ns.L = setmetatable({}, { __index = function(_, key) return key end })

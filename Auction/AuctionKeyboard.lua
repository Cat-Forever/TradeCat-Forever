if select(2, ...).inactive then return end
local _, ns = ...

-- Typing a search without a keyboard, for the auction house window's Buy
-- tab (AuctionBuy.lua): the main addon's on-screen keyboard (Keyboard.lua)
-- over the window, with the last auction searches.
--
-- A real keyboard types into it too: letters, Backspace, Enter searches,
-- Escape closes. The window's frame takes the keys while the popup is up
-- (ns.AuctionWindow.SetKeyboard), so there is no edit box.
--
--   ns.AuctionKeyboard.Show(o)   o = { over = frame, text = the text to
--                                start from, onSearch = fn(text),
--                                onClose = fn() }
--   ns.AuctionKeyboard.Hide() / IsShown()
--   ns.AuctionKeyboard.Press(button, held)   true: it is up and took it
--   ns.AuctionKeyboard.Remember(text)        adds text to the recent searches

local Keyboard = ns.Keyboard
local OWNER = "auction"

local K = {}
ns.AuctionKeyboard = K

local function Recents()
  ns.db.auctionSearches = ns.db.auctionSearches or {}
  return ns.db.auctionSearches
end

function K.Show(o)
  Keyboard.Show({
    owner = OWNER,
    over = o.over,
    text = o.text,
    recents = Recents(),
    setKeys = ns.AuctionWindow.SetKeyboard,
    onSearch = o.onSearch,
    onClose = o.onClose,
  })
end

function K.IsShown()
  return Keyboard.Owner() == OWNER
end

function K.Hide()
  if K.IsShown() then
    Keyboard.Hide()
  end
end

function K.Press(button, held)
  return K.IsShown() and Keyboard.Press(button, held)
end

function K.Remember(text)
  Keyboard.Remember(text, Recents())
end

ns.On("AUCTION_HOUSE_CLOSED", K.Hide)

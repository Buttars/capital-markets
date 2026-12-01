-- NPC trades at terminals and the starter post. Prices come from the live market curve
-- (scripts/markets.lua); terminals pay the broker fee and sales tax, the starter post its own fee.
local catalog = require("scripts.catalog")
local markets = require("scripts.markets")
local wallet = require("scripts.wallet")

local market = {}

local function terminal_fees()
  return (settings.global["cm-broker-fee"].value + settings.global["cm-sales-tax"].value) --[[@as integer]]
end

local function post_fee()
  return settings.global["cm-starter-fee"].value --[[@as integer]]
end

---@param gross number
---@param fee integer
---@return integer
local function after_fee(gross, fee)
  return math.floor(gross * math.max(0, 100 - fee) / 100)
end

---@param gross number
---@param fee integer
---@return integer
local function with_fee(gross, fee)
  return math.max(1, math.ceil(gross * (100 + fee) / 100))
end

---@param item string
---@return boolean
local function tradable(item)
  return markets.price(item) ~= nil
end

-- Unit quotes at the current price, for display and limits.
---@param item string
---@return integer?
function market.sell_price(item)
  return tradable(item) and after_fee(markets.quote_sell(item, 1), terminal_fees()) or nil
end

---@param item string
---@return integer?
function market.buy_price(item)
  return tradable(item) and with_fee(markets.quote_buy(item, 1), terminal_fees()) or nil
end

---@param item string
---@return integer?
function market.post_sell_price(item)
  return tradable(item) and after_fee(markets.quote_sell(item, 1), post_fee()) or nil
end

---@param item string
---@return integer?
function market.post_buy_price(item)
  return tradable(item) and with_fee(markets.quote_buy(item, 1), post_fee()) or nil
end

-- Batch quotes and trades. Each unit moves the price, so a batch costs more (or pays less) than
-- its first unit times its size.
---@param item string
---@param count integer
---@param at_post boolean
---@return integer?
function market.quote_buy(item, count, at_post)
  if not tradable(item) then
    return nil
  end
  return with_fee(markets.quote_buy(item, count), at_post and post_fee() or terminal_fees())
end

---@param item string
---@param count integer
---@param at_post boolean
---@return integer
function market.buy(item, count, at_post)
  return with_fee(markets.buy(item, count), at_post and post_fee() or terminal_fees())
end

---@param item string
---@param count integer
---@param at_post boolean
---@return integer
function market.sell(item, count, at_post)
  return after_fee(markets.sell(item, count), at_post and post_fee() or terminal_fees())
end

-- How many units a terminal can sell before its net unit price drops below `minimum`.
---@param item string
---@param minimum integer?
---@return integer
function market.units_above(item, minimum)
  if not minimum or minimum <= 0 then
    return math.huge --[[@as integer]]
  end
  local keep = math.max(1, 100 - terminal_fees()) / 100
  return markets.units_above(item, minimum / keep)
end

-- PROG-10: raw resources need extraction knowledge before any terminal will sell them.
---@param item string
---@return boolean allowed
---@return cm.Entry? required
function market.can_sell(w, item)
  local required = catalog.sale_knowledge(item)
  if required and not wallet.owns(w, required) then
    return false, required
  end
  return true, nil
end

return market

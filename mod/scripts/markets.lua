-- MKT-03 curve pricing for the local market. Each unit sold lowers an item's price and each unit
-- bought raises it; prices drift back toward equilibrium (the base price) over time. Items are
-- only tracked once traded or viewed; untracked items sit at equilibrium.
local prices = require("scripts.prices")

local markets = {}

local MARKET = "nauvis"
local FLOOR = 0.1
local CEILING = 10

---@class cm.Period
---@field name string
---@field ticks integer
---@field keep integer

---@type cm.Period[]
markets.PERIODS = {
  { name = "1m", ticks = 60 * 60, keep = 60 },
  { name = "10m", ticks = 10 * 60 * 60, keep = 72 },
  { name = "1h", ticks = 60 * 60 * 60, keep = 72 },
}

---@class cm.Candle
---@field start integer
---@field open number
---@field high number
---@field low number
---@field close number
---@field sold integer
---@field bought integer

---@class cm.MarketItem
---@field price number
---@field candles table<string, cm.Candle[]>

---@class cm.Market
---@field items table<string, cm.MarketItem>
---@field order string[]

---@return cm.Market
local function market()
  storage.cm.markets = storage.cm.markets or {}
  local current = storage.cm.markets[MARKET]
  if not current then
    current = { items = {}, order = {} }
    storage.cm.markets[MARKET] = current
  end
  return current
end

---@return table<string, cm.MarketItem>
local function items()
  return market().items
end

---@param entry cm.MarketItem
local function record(entry)
  for _, period in pairs(markets.PERIODS) do
    local list = entry.candles[period.name]
    local start = game.tick - game.tick % period.ticks
    local current = list[#list]
    if not current or current.start ~= start then
      current = {
        start = start,
        open = entry.price,
        high = entry.price,
        low = entry.price,
        close = entry.price,
        sold = 0,
        bought = 0,
      }
      table.insert(list, current)
      while #list > period.keep do
        table.remove(list, 1)
      end
    end
    current.high = math.max(current.high, entry.price)
    current.low = math.min(current.low, entry.price)
    current.close = entry.price
  end
end

-- Starts recording an item so the viewer has history for it.
---@param item string
---@return cm.MarketItem?
function markets.track(item)
  local list = items()
  local entry = list[item]
  if not entry then
    local base = prices.base(item)
    if not base or not prototypes.item[item] then
      return nil
    end
    entry = { price = base, candles = {} }
    for _, period in pairs(markets.PERIODS) do
      entry.candles[period.name] = {}
    end
    list[item] = entry
    table.insert(market().order, item)
    record(entry)
  end
  return entry
end

---@param item string
---@return cm.MarketItem?
function markets.entry(item)
  return items()[item]
end

---@param item string
---@return number?
function markets.price(item)
  local entry = items()[item]
  if entry then
    return entry.price
  end
  return prototypes.item[item] and prices.base(item)
end

-- MKT-04: deeper demand for more valuable goods, so raw items saturate fastest. Base price stands in
-- for refinement level until there's a better measure.
---@param item string
---@return number
local function step(item)
  local base = prices.base(item) or 1
  local depth = math.max(1, math.sqrt(base / 10))
  return settings.global["cm-saturation-rate"].value / 100 / depth --[[@as number]]
end

-- Total value of `count` units when the price moves by `factor` after each one.
local function batch(price, factor, count)
  if factor == 1 then
    return price * count
  end
  return price * (1 - factor ^ count) / (1 - factor)
end

---@param item string
---@param count integer
---@param selling boolean
---@return number gross
---@return number factor
local function quote(item, count, selling)
  local price = markets.price(item) or 0
  local factor = selling and (1 - step(item)) or (1 + step(item))
  return batch(price, factor, count), factor
end

---@param item string
---@param count integer
---@param selling boolean
---@return number gross
local function trade(item, count, selling)
  local gross, factor = quote(item, count, selling)
  local entry = markets.track(item)
  if entry and count > 0 then
    local base = prices.base(item) --[[@as number]]
    entry.price = math.min(base * CEILING, math.max(base * FLOOR, entry.price * factor ^ count))
    record(entry)
    for _, period in pairs(markets.PERIODS) do
      local list = entry.candles[period.name]
      local candle = list[#list]
      if selling then
        candle.sold = candle.sold + count
      else
        candle.bought = candle.bought + count
      end
    end
  end
  return gross
end

---@param item string
---@param count integer
---@return number gross
function markets.quote_sell(item, count)
  return (quote(item, count, true))
end

---@param item string
---@param count integer
---@return number gross
function markets.quote_buy(item, count)
  return (quote(item, count, false))
end

---@param item string
---@param count integer
---@return number gross
function markets.sell(item, count)
  return trade(item, count, true)
end

---@param item string
---@param count integer
---@return number gross
function markets.buy(item, count)
  return trade(item, count, false)
end

-- How many units can be sold before the unit price falls below `minimum`.
---@param item string
---@param minimum number
---@return integer
function markets.units_above(item, minimum)
  local price = markets.price(item) or 0
  if minimum <= 0 then
    return math.huge --[[@as integer]]
  end
  if price < minimum then
    return 0
  end
  return math.floor(math.log(minimum / price) / math.log(1 - step(item))) + 1
end

-- Called every tick. PERF-01: each tick updates a sixtieth of the tracked items, so every item
-- drifts toward equilibrium and extends its candles once a second without any one tick paying for
-- the whole market.
---@param tick integer
function markets.tick(tick)
  local recovery = settings.global["cm-recovery-rate"].value / 100 --[[@as number]]
  local closed = 1 - (1 - math.min(recovery, 1)) ^ (1 / 60)
  local list, order = items(), market().order
  for i = tick % 60 + 1, #order, 60 do
    local item = order[i]
    local entry = list[item]
    local base = prices.base(item)
    if entry and base then
      entry.price = entry.price + (base - entry.price) * closed
      record(entry)
    end
  end
end

return markets

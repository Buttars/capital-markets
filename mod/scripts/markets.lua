-- MKT-03 curve pricing for the local market. Each unit sold lowers an item's price and each unit
-- bought raises it; prices drift back toward equilibrium (the base price) over time. Items are
-- only tracked once traded or viewed; untracked items sit at equilibrium.
local catalog = require("scripts.catalog")
local events = require("scripts.events")
local overrides = require("shared.overrides")
local prices = require("scripts.prices")
local startup = require("scripts.startup")

local markets = {}

local MARKET = "nauvis"
local FLOOR = 0.1
local CEILING = 10
local NORMAL = "normal"
local HOME = "nauvis"

-- MKT-05, MKT-16: each quality tier on each market is its own entry. Functions here take a market
-- key: "item" or "item|quality", prefixed with "market::" for any market but Nauvis, so saves from
-- before quality and planet markets need no migration.
---@param item string
---@param quality? string
---@param market_id? string
---@return string
function markets.key(item, quality, market_id)
  local key = item
  if quality and quality ~= NORMAL then
    key = item .. "|" .. quality
  end
  if market_id and market_id ~= HOME then
    key = market_id .. "::" .. key
  end
  return key
end

---@param key string
---@return string
function markets.market_of(key)
  return key:match("^(.-)::") or HOME
end

---@param key string
---@return string item
---@return string quality
function markets.split(key)
  key = key:match("::(.+)$") or key
  local item, quality = key:match("^(.-)|(.+)$")
  if item then
    return item, --[[@as string]]
      quality --[[@as string]]
  end
  return key, NORMAL
end

-- Rich text for a market key, showing the quality badge when it isn't normal.
---@param key string
---@return string
function markets.icon(key)
  local item, quality = markets.split(key)
  if quality == NORMAL then
    return "[item=" .. item .. "]"
  end
  return "[item=" .. item .. ",quality=" .. quality .. "]"
end

-- Read for every tracked entry every second, so the prototype lookups are cached. Base prices only
-- change when prices.refresh replaces the price table, which resets the cache; it's derived from
-- synced state, so every client agrees (DATA-03).
---@type table<string, number|false>
local values = {}
local values_for = nil

-- An item's normal price at a quality tier, before market events.
---@param key string
---@return number?
function markets.normal_value(key)
  local base_prices = storage.cm.prices and storage.cm.prices.base
  if values_for ~= base_prices then
    values, values_for = {}, base_prices
  end
  local value = values[key]
  if value == nil then
    local item, quality = markets.split(key)
    local base = prototypes.item[item] and prices.base(item)
    local tier = prototypes.quality[quality]
    local premium = overrides.market_premium[markets.market_of(key)] or 1
    value = base and tier and base * (1 + overrides.quality_premium) ^ tier.level * premium or false
    values[key] = value
  end
  return value or nil
end

---@type table<string, boolean>?
local war_goods = nil

-- Ammo, turrets, walls, gates, repair packs and combat capsules: what a war economy bids up.
---@param item string
---@return boolean
local function is_war_good(item)
  if not war_goods then
    war_goods = {}
    local placed = overrides.war.placed_types
    for name, prototype in pairs(prototypes.item) do
      local result = prototype.place_result
      if
        overrides.war.item_types[prototype.type]
        or (result and placed[result.type])
        or overrides.war.items[name]
      then
        war_goods[name] = true
      end
    end
  end
  return war_goods[item] or false
end

-- Each market's war premium on war goods (scripts/war.lua), 1 in peacetime.
---@param key string
---@return number
local function war_factor(key)
  local war = storage.cm.war
  local factor = war and war[markets.market_of(key)]
  if not factor or factor == 1 then
    return 1
  end
  return is_war_good((markets.split(key))) and factor --[[@as number]] or 1
end

-- Where the price settles: normal value, shifted by events, supply-chain ripples and war.
---@param key string
---@return number?
function markets.equilibrium(key)
  local value = markets.normal_value(key)
  if not value then
    return nil
  end
  local state = storage.cm.markets and storage.cm.markets[MARKET]
  local entry = state and state.items[key]
  local ripple = entry and (entry.push or 1) * (entry.pull or 1) or 1
  return value * events.multiplier(key) * ripple * war_factor(key)
end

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
---@field npc_buying? number order-book model: units NPCs still buy this minute
---@field npc_selling? number order-book model: units NPCs still sell this minute
---@field refill? integer tick the NPC depth next refills
---@field npc? table abstract NPC rates in saves from before NPC factories; cleared on update
---@field flow? { start: integer, bought: integer, sold: integer, last_bought: integer, last_sold: integer } NPC trade this minute and last
---@field push? number cost push: how far the item's inputs' prices have moved its equilibrium
---@field pull? number demand pull: how far its consumers' prices have moved its equilibrium

---@class cm.Market
---@field items table<string, cm.MarketItem>
---@field order string[]
---@field rng LuaRandomGenerator

---@return cm.Market
local function market()
  storage.cm.markets = storage.cm.markets or {}
  local current = storage.cm.markets[MARKET]
  if not current then
    current = { items = {}, order = {} }
    storage.cm.markets[MARKET] = current
  end
  current.rng = current.rng or game.create_random_generator(11)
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
    local value = markets.normal_value(item)
    if not value then
      return nil
    end
    entry = { price = value, candles = {} }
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
  return markets.normal_value(item)
end

-- MKT-04: deeper demand for more valuable goods, so raw items saturate fastest. Base price stands in
-- for refinement level until there's a better measure.
---@param item string
---@param tier_depth? number a customer tier's deeper demand for this team's sales
---@return number
local function step(item, tier_depth)
  local base = markets.normal_value(item) or 1
  local depth = math.max(1, math.sqrt(base / 10))
  return settings.global["cm-saturation-rate"].value / 100 / depth / (tier_depth or 1) --[[@as number]]
end

-- MKT-09 order-book model: NPCs only take or supply so many units a minute, more for deeper
-- (more valuable) markets. Past that a sale waits and a buy rests until they refill. The other
-- models have unlimited NPC depth.
---@param item string
---@param selling boolean whether a player is selling (NPCs buying)
---@return number
function markets.available(item, selling)
  if startup.pricing_model() ~= "order-book" then
    return math.huge
  end
  local entry = markets.track(item)
  if not entry then
    return 0
  end
  if not entry.refill or game.tick >= entry.refill then
    local depth = overrides.npc_depth_per_minute
      * math.max(1, math.sqrt((markets.normal_value(item) or 1) / 10))
    entry.npc_buying, entry.npc_selling = depth, depth
    entry.refill = game.tick - game.tick % 3600 + 3600
  end
  return math.floor((selling and entry.npc_buying or entry.npc_selling) --[[@as number]])
end

---@param item string
---@param tier_depth? number
---@return number
function markets.step(item, tier_depth)
  return step(item, tier_depth)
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
local function quote(item, count, selling, depth)
  local price = markets.price(item) or 0
  local factor = selling and (1 - step(item, depth)) or (1 + step(item))
  return batch(price, factor, count), factor
end

---@param item string
---@param count integer
---@param selling boolean
---@return number gross
local function trade(item, count, selling, depth)
  local gross, factor = quote(item, count, selling, depth)
  local entry = markets.track(item)
  if entry and count > 0 then
    local base = markets.normal_value(item) --[[@as number]]
    entry.price = math.min(base * CEILING, math.max(base * FLOOR, entry.price * factor ^ count))
    if selling then
      if entry.npc_buying then
        entry.npc_buying = math.max(0, entry.npc_buying - count)
      end
    elseif entry.npc_selling then
      entry.npc_selling = math.max(0, entry.npc_selling - count)
    end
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
---@param depth? number a customer tier's deeper demand for this team's sales
---@return number gross
function markets.quote_sell(item, count, depth)
  return (quote(item, count, true, depth))
end

---@param item string
---@param count integer
---@return number gross
function markets.quote_buy(item, count)
  return (quote(item, count, false))
end

---@param item string
---@param count integer
---@param depth? number a customer tier's deeper demand for this team's sales
---@return number gross
function markets.sell(item, count, depth)
  return trade(item, count, true, depth)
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
---@param depth? number a customer tier's deeper demand for this team's sales
---@return integer
function markets.units_above(item, minimum, depth)
  local price = markets.price(item) or 0
  if minimum <= 0 then
    return math.huge --[[@as integer]]
  end
  if price < minimum then
    return 0
  end
  local units = math.floor(math.log(minimum / price) / math.log(1 - step(item, depth))) + 1
  return math.min(units, markets.available(item, true)) --[[@as integer]]
end

-- How many units can be bought before the unit price rises above `maximum`.
---@param item string
---@param maximum number
---@return integer
function markets.units_below(item, maximum)
  local price = markets.price(item)
  if not price or price > maximum then
    return 0
  end
  local units = math.floor(math.log(maximum / price) / math.log(1 + step(item))) + 1
  return math.min(units, markets.available(item, false)) --[[@as integer]]
end

-- Market keys tracked on one market.
---@param market_id string
---@return string[]
function markets.tracked_in(market_id)
  local list = {}
  for _, key in pairs(market().order) do
    if markets.market_of(key) == market_id then
      table.insert(list, key)
    end
  end
  return list
end

-- Items that have been traded or viewed, in the order they were first tracked.
---@return string[]
function markets.tracked()
  return market().order
end

-- MKT-12: NPC trade is real: NPC factories (scripts/npc) buy and sell through npc_buy and npc_sell,
-- which count it, so the rates below are measured over the last full minute.
---@param entry cm.MarketItem
local function roll_flow(entry)
  local minute = game.tick - game.tick % 3600
  local flow = entry.flow
  if not flow then
    flow = { start = minute, bought = 0, sold = 0, last_bought = 0, last_sold = 0 }
    entry.flow = flow
  elseif flow.start < minute then
    local fresh = flow.start == minute - 3600
    flow.last_bought = fresh and flow.bought or 0
    flow.last_sold = fresh and flow.sold or 0
    flow.bought, flow.sold, flow.start = 0, 0, minute
  end
  return flow
end

-- An NPC buying from the market: a trade like any other, counted as NPC demand.
---@param item string market key
---@param count integer
---@return number cost
function markets.npc_buy(item, count)
  local entry = markets.track(item)
  if not entry or count <= 0 then
    return 0
  end
  local flow = roll_flow(entry)
  flow.bought = flow.bought + count
  return markets.buy(item, count)
end

-- An NPC selling to the market, counted as NPC supply.
---@param item string market key
---@param count integer
---@return number proceeds
function markets.npc_sell(item, count)
  local entry = markets.track(item)
  if not entry or count <= 0 then
    return 0
  end
  local flow = roll_flow(entry)
  flow.sold = flow.sold + count
  return markets.sell(item, count)
end

-- How much NPC trade an item sees per minute, for order book depth and the cost of moving its
-- market: what NPCs actually traded last minute, but never less than a base for deeper (more
-- valuable) markets, so a quiet item still has some depth.
---@param item string
---@return number
function markets.npc_rate(item)
  local value = markets.normal_value(item) or 1
  local base = overrides.npc.rate_per_minute * math.max(1, math.sqrt(value / 10))
  local demand, supply = markets.npc_rates(item)
  return math.max(base, (demand + supply) / 2)
end

---@param item string
---@return number demand per minute
---@return number supply per minute
function markets.npc_rates(item)
  local entry = items()[item]
  if not entry then
    return 0, 0
  end
  local flow = roll_flow(entry)
  return flow.last_bought, flow.last_sold
end

-- Price deviation from normal of a tracked key, or 0 if it isn't tracked. `own` divides out the
-- key's own cost push, so demand pull reacts to demand and not to the push it caused.
---@param key string
---@param own? boolean
---@return number
local function deviation(key, own)
  local entry = items()[key]
  local normal = entry and markets.normal_value(key)
  if not entry or not normal or normal <= 0 then
    return 0
  end
  return entry.price / (normal * (own and entry.push or 1)) - 1
end

-- Supply-chain ripples: an item's equilibrium follows its inputs' prices (cost push) and, half as
-- strongly, its consumers' (demand pull), moving at the recovery rate.
---@param key string
---@param entry cm.MarketItem
---@param rate number
local function ripple(key, entry, rate)
  local strength = settings.global["cm-ripple-strength"].value --[[@as number]]
  local name, quality = markets.split(key)
  local market_id = markets.market_of(key)
  ---@type number
  local push = 0
  for _, input in pairs(catalog.inputs(name)) do
    push = push + input.share * deviation(markets.key(input.name, quality, market_id))
  end
  ---@type number
  local pull, count = 0, 0
  for _, product in pairs(catalog.consumers(name)) do
    local product_key = markets.key(product, quality, market_id)
    if items()[product_key] then
      pull = pull + deviation(product_key, true)
      count = count + 1
    end
  end
  pull = count > 0 and pull / count or 0
  local limit = overrides.ripple_limit
  local function toward(current, target)
    target = math.max(1 / limit, math.min(limit, target))
    return current + (target - current) * rate
  end
  entry.push = toward(entry.push or 1, 1 + strength * push)
  entry.pull = toward(entry.pull or 1, 1 + strength * 0.5 * pull)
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
    local target = markets.equilibrium(item)
    if entry and target then
      entry.price = entry.price + (target - entry.price) * closed
      -- Saves from before NPC factories kept abstract NPC rates here.
      entry.npc = nil
      ripple(item, entry, closed)
      record(entry)
    end
  end
end

return markets

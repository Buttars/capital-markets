-- NPC trades at terminals and the starter post. Prices come from the live market curve
-- (scripts/markets.lua); terminals pay the broker fee and sales tax, the starter post its own fee.
local catalog = require("scripts.catalog")
local markets = require("scripts.markets")
local prices = require("scripts.prices")
local standing = require("scripts.standing")
local licenses = require("scripts.licenses")
local wallet = require("scripts.wallet")

local market = {}

-- The trading wallet's customer tier on the market a key trades on, or the base tier when no
-- wallet is given (SCI-03).
---@param key? string
---@return cm.Tier
local function tier_of(w, key)
  local _, tier = standing.tier(w, key and markets.market_of(key))
  return tier
end

-- MKT-11: the broker fee and sales tax a terminal trade pays, as a percent, less the trading
-- wallet's standing discount.
---@param key? string the market key traded, whose market sets the standing discount
---@return integer
function market.terminal_fees(w, key)
  local base = settings.global["cm-broker-fee"].value + settings.global["cm-sales-tax"].value --[[@as integer]]
  return math.floor(base * (1 - tier_of(w, key).fee_discount) + 0.5)
end
local terminal_fees = market.terminal_fees

local function post_fee(w)
  local base = settings.global["cm-starter-fee"].value --[[@as integer]]
  return math.floor(base * (1 - tier_of(w).fee_discount) + 0.5)
end

---@param at_post boolean
---@param key string
---@return integer
local function fee(w, at_post, key)
  return at_post and post_fee(w) or terminal_fees(w, key)
end

-- What a team's sale grosses before fees: its tier pays more and saturates the market less.
---@param item string
---@param count integer
---@param trade boolean whether to actually sell (moving the price) or only quote
---@return number
local function sale_gross(w, item, count, trade)
  local tier = tier_of(w, item)
  local gross = trade and markets.sell(item, count, tier.depth)
    or markets.quote_sell(item, count, tier.depth)
  return gross * tier.price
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
function market.sell_price(item, w)
  return tradable(item) and after_fee(sale_gross(w, item, 1, false), terminal_fees(w, item)) or nil
end

---@param item string
---@return integer?
function market.buy_price(item, w)
  return tradable(item) and with_fee(markets.quote_buy(item, 1), terminal_fees(w, item)) or nil
end

---@param item string
---@return integer?
function market.post_sell_price(item, w)
  return tradable(item) and after_fee(sale_gross(w, item, 1, false), post_fee(w)) or nil
end

---@param item string
---@return integer?
function market.post_buy_price(item, w)
  return tradable(item) and with_fee(markets.quote_buy(item, 1), post_fee(w)) or nil
end

-- Batch quotes and trades. Each unit moves the price, so a batch costs more (or pays less) than
-- its first unit times its size.
---@param item string
---@param count integer
---@param at_post boolean
---@return integer?
function market.quote_buy(item, count, at_post, w)
  if not tradable(item) then
    return nil
  end
  return with_fee(markets.quote_buy(item, count), fee(w, at_post, item))
end

---@param item string
---@param count integer
---@param at_post boolean
---@return integer
function market.buy(item, count, at_post, w)
  return with_fee(markets.buy(item, count), fee(w, at_post, item))
end

---@param item string
---@param count integer
---@param at_post boolean
---@return integer
function market.sell(item, count, at_post, w)
  return after_fee(sale_gross(w, item, count, true), fee(w, at_post, item))
end

-- How many units a terminal can sell before its net unit price drops below `minimum`.
---@param item string
---@param minimum integer?
---@return integer
function market.units_above(item, minimum, w)
  if not minimum or minimum <= 0 then
    return math.huge --[[@as integer]]
  end
  local tier = tier_of(w, item)
  local keep = math.max(1, 100 - terminal_fees(w, item)) / 100
  return markets.units_above(item, minimum / keep / tier.price, tier.depth)
end

---@class cm.BuildCost
---@field recipe LuaRecipePrototype the cheapest recipe making the item
---@field per_unit number materials plus manufacturing per unit made
---@field materials number ingredients per unit made, at current import prices
---@field manufacturing number crafting time per unit made, at cm-time-value per second
---@field unlocked boolean whether the team can craft that recipe

-- Recipes that make each item, built on first use from prototypes (identical on every client).
---@type table<string, LuaRecipePrototype[]>?
local makers

local function expected_amount(product)
  local amount = product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2
  local shared = product.shared_probability
  return amount * (product.independent_probability or 1) * (shared and shared.max - shared.min or 1)
end

---@param recipe LuaRecipePrototype
---@return boolean
local function is_recycling(recipe)
  for _, category in pairs(recipe.categories) do
    if category == "recycling" then
      return true
    end
  end
  return false
end

-- Build vs buy: what an item's ingredients cost to import plus its crafting time, per unit made,
-- using the cheapest recipe the team can craft, or the cheapest of all when it can craft none. Fluids
-- don't trade yet, so they count at their normal value. Crafting time is valued as prices are derived
-- (cm-time-value); the machines themselves aren't included.
---@param item string
---@param force? LuaForce
---@return cm.BuildCost?
function market.build_cost(item, force)
  if not makers then
    makers = {}
    for _, recipe in pairs(prototypes.recipe) do
      if not recipe.hidden and not recipe.parameter and not is_recycling(recipe) then
        for _, product in pairs(recipe.products) do
          makers[product.name] = makers[product.name] or {}
          table.insert(makers[product.name], recipe)
        end
      end
    end
  end

  local time_value = settings.global["cm-time-value"].value --[[@as number]]
  ---@type cm.BuildCost?
  local best
  for _, recipe in pairs(makers[item] or {}) do
    local made = 0
    for _, product in pairs(recipe.products) do
      if product.name == item then
        made = made + expected_amount(product)
      end
    end
    ---@type number
    local cost = 0
    local priced = true
    for _, ingredient in pairs(recipe.ingredients) do
      local unit = ingredient.type == "fluid" and prices.base(ingredient.name)
        or market.buy_price(ingredient.name)
      if not unit then
        priced = false
        break
      end
      cost = cost + unit * ingredient.amount
    end
    local manufacturing = recipe.energy * time_value
    local unlocked = force ~= nil and force.recipes[recipe.name].enabled
    local better = not best
      or (unlocked and not best.unlocked)
      or (unlocked == best.unlocked and (cost + manufacturing) / made < best.per_unit)
    if priced and made > 0 and better then
      best = {
        recipe = recipe,
        per_unit = (cost + manufacturing) / made,
        materials = cost / made,
        manufacturing = manufacturing / made,
        unlocked = unlocked,
      }
    end
  end
  return best
end

-- How many units an import order can buy before its unit price, fees included, exceeds `limit`.
---@param item string
---@param limit integer
---@return integer
function market.units_below(item, limit, w)
  return markets.units_below(item, limit / ((100 + terminal_fees(w, item)) / 100))
end

---@class cm.BookLevel
---@field price integer per unit, fees included for this viewer
---@field quantity integer
---@field npc boolean NPC liquidity rather than a player's resting order

-- MKT-08: the order book for one market key, as a viewer would trade it. NPC liquidity is shown at
-- five price levels, each the size of about 15 seconds of NPC trade, priced off the curve; players'
-- resting buy orders and export stock held back by a minimum price sit alongside it.
---@param item string market key
---@return cm.BookLevel[] asks lowest first
---@return cm.BookLevel[] bids highest first
function market.book(item, w)
  local asks, bids = {}, {}
  local price = markets.price(item)
  if not price then
    return asks, bids
  end
  local tier = tier_of(w, item)
  local level = math.max(1, math.floor(markets.npc_rate(item) / 4))
  local fees = terminal_fees(w, item)
  for k = 0, 4 do
    local up = price * (1 + markets.step(item)) ^ (k * level)
    local down = price * (1 - markets.step(item, tier.depth)) ^ (k * level) * tier.price
    table.insert(asks, { price = with_fee(up, fees), quantity = level, npc = true })
    table.insert(bids, { price = after_fee(down, fees), quantity = level, npc = true })
  end

  for _, order in pairs(storage.cm.orders or {}) do
    if order.item == item and order.quantity > order.filled then
      table.insert(
        bids,
        { price = order.limit, quantity = order.quantity - order.filled, npc = false }
      )
    end
  end
  local name, quality = markets.split(item)
  for _, terminal in pairs(storage.cm.terminals) do
    if
      terminal.rules
      and terminal.entity.valid
      and terminal.market_id == markets.market_of(item)
    then
      local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
      for _, rule in pairs(terminal.rules) do
        if rule.item == name and (rule.quality or "normal") == quality and rule.min_price then
          local held = inventory.get_item_count({ name = name, quality = quality })
            - (rule.keep or 0)
          if held > 0 then
            table.insert(asks, { price = rule.min_price, quantity = held, npc = false })
          end
        end
      end
    end
  end

  table.sort(asks, function(a, b)
    return a.price < b.price
  end)
  table.sort(bids, function(a, b)
    return a.price > b.price
  end)
  return asks, bids
end

---@class cm.MarketStats
---@field change? number percent over the last hour
---@field volume integer units players traded in the last hour
---@field size number NPC trade per hour, in credits
---@field demand number NPC demand per minute
---@field supply number NPC supply per minute

---@param item string market key
---@return cm.MarketStats
function market.stats(item)
  local entry = markets.entry(item)
  local price = markets.price(item) or 0
  local demand, supply = markets.npc_rates(item)
  local candles = entry and entry.candles["1m"] or {}
  local volume = 0
  for _, candle in pairs(candles) do
    volume = volume + candle.sold + candle.bought
  end
  local first = candles[1]
  return {
    change = first and first.open > 0 and (price - first.open) / first.open * 100 or nil,
    volume = volume,
    size = (demand + supply) / 2 * 60 * price,
    demand = demand,
    supply = supply,
  }
end

-- PROG-10: raw resources need extraction knowledge before any terminal will sell them.
---@param item string
---@return boolean allowed
---@return cm.Entry? required
function market.can_sell(w, item)
  local required = catalog.sale_knowledge(item)
  if required and not licenses.can_use(w, required) then
    return false, required
  end
  return true, nil
end

return market

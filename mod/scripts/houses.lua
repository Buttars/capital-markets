-- NPC trading houses: three companies that trade on the same markets as the teams, through the same
-- price curve, so their volume shows in candles and their trades move prices.
-- - The arbitrageur buys an item on the planet where it's cheapest and sells it where it's dearest
--   (never the Global Exchange, whose premium is the reward for shipping to orbit).
-- - The hoarder buys what's well below normal and sells once it's well above.
-- - The industrialist "manufactures": when a product sells for more than its inputs, it buys the
--   inputs and sells the product. It also posts supply contracts, and a team owning most of its
--   shares gets first pick of them.
-- Each house has shares priced at book value. Teams can buy and sell them, and every ten minutes a
-- house pays half of its profit since the last payout as dividends.
local catalog = require("scripts.catalog")
local contracts = require("scripts.contracts")
local credits = require("scripts.credits")
local markets = require("scripts.markets")
local places = require("scripts.places")
local wallet = require("scripts.wallet")

local houses = {}

local SHARES = 1000
local START_CASH = 1000000
local DIVIDEND_TICKS = 10 * 3600
local CONTRACT_TICKS = 5 * 3600
-- What a team pays over book value to buy a share, and the discount it takes to sell one.
local SPREAD = 0.05

---@alias cm.Personality "arbitrageur"|"hoarder"|"industrialist"

---@class cm.House
---@field id integer
---@field personality cm.Personality
---@field cash number
---@field holdings table<string, integer> units held, by market key (the hoarder's stock)
---@field owners table<string, integer> shares owned, by wallet id
---@field paid_from number value at the last dividend
---@field last_dividend integer credits per share paid last time
---@field last_product? string the industrialist's most recent product

---@return cm.House[]
local function list()
  local current = storage.cm.houses
  if not current then
    current = {}
    for id, personality in ipairs({ "arbitrageur", "hoarder", "industrialist" }) do
      current[id] = {
        id = id,
        personality = personality,
        cash = START_CASH,
        holdings = {},
        owners = {},
        paid_from = START_CASH,
        last_dividend = 0,
      }
    end
    storage.cm.houses = current
  end
  return current
end

---@return cm.House[]
function houses.list()
  return list()
end

---@param id integer
---@return cm.House?
function houses.get(id)
  return list()[id]
end

-- Cash plus stock at today's prices.
---@param house cm.House
---@return number
function houses.value(house)
  local total = house.cash
  for key, count in pairs(house.holdings) do
    total = total + (markets.price(key) or 0) * count
  end
  return total
end

---@param house cm.House
---@return number book value per share
function houses.share_price(house)
  return math.max(1, houses.value(house) / SHARES)
end

---@param house cm.House
---@return integer shares not owned by any team
function houses.float(house)
  local owned = 0
  for _, count in pairs(house.owners) do
    owned = owned + count
  end
  return SHARES - owned
end

-- The team owning more than half the shares, if any.
---@param house cm.House
---@return string?
function houses.majority(house)
  for wallet_id, count in pairs(house.owners) do
    if count * 2 > SHARES then
      return wallet_id
    end
  end
  return nil
end

---@param house cm.House
---@param count number
---@return boolean ok
---@return LocalisedString? refusal
function houses.buy_shares(w, wallet_id, house, count)
  count = math.min(math.floor(count), houses.float(house))
  if count <= 0 then
    return false, { "cm.house-no-float" }
  end
  local cost = math.ceil(houses.share_price(house) * (1 + SPREAD) * count)
  if not wallet.debit(w, cost) then
    return false, { "cm.cannot-afford" }
  end
  house.cash = house.cash + cost
  house.owners[wallet_id] = (house.owners[wallet_id] or 0) + count
  return true, nil
end

---@param house cm.House
---@param count number
---@return integer proceeds
function houses.sell_shares(w, wallet_id, house, count)
  count = math.min(math.floor(count), house.owners[wallet_id] or 0)
  if count <= 0 then
    return 0
  end
  local proceeds = math.floor(houses.share_price(house) * (1 - SPREAD) * count)
  house.cash = house.cash - proceeds
  house.owners[wallet_id] = (house.owners[wallet_id] or 0) - count
  if house.owners[wallet_id] <= 0 then
    house.owners[wallet_id] = nil
  end
  wallet.credit(w, proceeds)
  return proceeds
end

-- How many units a house can trade of a key: a small lot, within the NPC depth and its cash.
---@param house cm.House
---@param key string
---@param selling boolean
---@return integer
local function lot(house, key, selling)
  local price = markets.price(key) or 0
  if price <= 0 then
    return 0
  end
  local budget = math.floor(house.cash * 0.05 / price)
  return math.max(0, math.min(50, budget, markets.available(key, selling))) --[[@as integer]]
end

---@param house cm.House
local function arbitrage(house)
  local by_item = {}
  for _, key in pairs(markets.tracked()) do
    local market_id = markets.market_of(key)
    if market_id ~= places.GLOBAL then
      local name, quality = markets.split(key)
      local item = name .. "|" .. quality
      by_item[item] = by_item[item] or {}
      table.insert(by_item[item], key)
    end
  end
  local best, cheap, dear = 1.2, nil, nil
  for _, keys in pairs(by_item) do
    if #keys > 1 then
      for _, low in pairs(keys) do
        for _, high in pairs(keys) do
          local a, b = markets.price(low), markets.price(high)
          if a and b and a > 0 and b / a > best then
            best, cheap, dear = b / a, low, high
          end
        end
      end
    end
  end
  if not cheap or not dear then
    return
  end
  local count = math.min(lot(house, cheap, false), markets.available(dear, true)) --[[@as integer]]
  if count > 0 then
    house.cash = house.cash - markets.buy(cheap, count) + markets.sell(dear, count)
  end
end

---@param house cm.House
local function hoard(house)
  for key, count in pairs(house.holdings) do
    local normal = markets.normal_value(key)
    local price = markets.price(key)
    if normal and price and price > normal * 1.15 then
      local units = math.min(count, markets.available(key, true)) --[[@as integer]]
      house.cash = house.cash + markets.sell(key, units)
      house.holdings[key] = count - units > 0 and count - units or nil
    end
  end
  local cheapest, ratio = nil, 0.85
  for _, key in pairs(markets.tracked()) do
    local normal = markets.normal_value(key)
    local price = markets.price(key)
    if normal and price and normal > 0 and price / normal < ratio then
      cheapest, ratio = key, price / normal
    end
  end
  if cheapest then
    local units = lot(house, cheapest, false)
    if units > 0 then
      house.cash = house.cash - markets.buy(cheapest, units)
      house.holdings[cheapest] = (house.holdings[cheapest] or 0) + units
    end
  end
end

-- The tracked product with the widest gap between its price and its inputs' cost, if it pays.
---@return string? key
---@return number margin per unit
local function best_product()
  ---@type string?, number
  local best, margin = nil, 0
  for _, key in pairs(markets.tracked()) do
    local name, quality = markets.split(key)
    local inputs = catalog.inputs(name)
    local price = markets.price(key)
    if #inputs > 0 and price then
      local market_id = markets.market_of(key)
      ---@type number
      local cost = 0
      for _, input in pairs(inputs) do
        cost = cost
          + (markets.price(markets.key(input.name, quality, market_id)) or math.huge)
            * input.per_unit
      end
      if price - cost > margin then
        best, margin = key, price - cost
      end
    end
  end
  return best, margin
end

---@param house cm.House
local function manufacture(house)
  local key = best_product()
  if not key then
    return
  end
  house.last_product = key
  local name, quality = markets.split(key)
  local market_id = markets.market_of(key)
  local count = math.min(lot(house, key, true), 20)
  for _, input in pairs(catalog.inputs(name)) do
    local input_key = markets.key(input.name, quality, market_id)
    count = math.min(count, math.floor(markets.available(input_key, false) / input.per_unit))
  end
  if count <= 0 then
    return
  end
  for _, input in pairs(catalog.inputs(name)) do
    local units = math.max(1, math.floor(input.per_unit * count + 0.5))
    house.cash = house.cash - markets.buy(markets.key(input.name, quality, market_id), units)
  end
  house.cash = house.cash + markets.sell(key, count)
end

-- The industrialist's contract: supply of its last product, reserved for a while for its majority
-- owner.
---@param house cm.House
---@return cm.Contract?
local function post_contract(house)
  local contract = contracts.post_now(places.HOME, "supply")
  if not contract then
    return nil
  end
  contract.house = house.id
  local owner = houses.majority(house)
  if owner then
    contract.reserved = owner
    contract.reserved_until = game.tick + 2 * 3600
  end
  return contract
end

---@param house cm.House
local function pay_dividend(house)
  local value = houses.value(house)
  local profit = value - house.paid_from
  house.last_dividend = 0
  if profit > 0 then
    local per_share = math.floor(profit * 0.5 / SHARES)
    house.last_dividend = per_share
    for wallet_id, count in pairs(house.owners) do
      local w = storage.cm.wallets[wallet_id]
      if w and per_share > 0 then
        wallet.credit(w, per_share * count)
        house.cash = house.cash - per_share * count
        local force = wallet.force(w)
        if force then
          force.print({
            "cm.house-dividend",
            { "cm.house-" .. house.personality },
            credits.text(per_share * count),
          })
        end
      end
    end
  end
  house.paid_from = houses.value(house)
end

---@param house cm.House
local function act(house)
  if house.personality == "arbitrageur" then
    arbitrage(house)
  elseif house.personality == "hoarder" then
    hoard(house)
  else
    manufacture(house)
  end
end

-- For tests: trade, pay a dividend or post a contract now.
houses.debug_act = act
houses.debug_dividend = pay_dividend
houses.debug_contract = post_contract

-- Once a second. Every twenty seconds the next house trades, so each trades about once a minute;
-- dividends and the industrialist's contracts run on their own clocks.
function houses.tick()
  local all = list()
  local second = math.floor(game.tick / 60)
  if second % 20 == 0 then
    local house = all[(second / 20) % #all + 1]
    if house then
      act(house)
    end
  end
  for _, each in pairs(all) do
    if game.tick % DIVIDEND_TICKS == 0 then
      pay_dividend(each)
    end
    if each.personality == "industrialist" and game.tick % CONTRACT_TICKS == 0 then
      post_contract(each)
    end
  end
end

return houses

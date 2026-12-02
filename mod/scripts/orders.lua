-- MKT-06/07/10: limit buy orders. The limit times the quantity is held in escrow when an order is
-- placed; each second, open orders buy from the market for as long as the price, fees included,
-- stays at or under their limit. Fills ship to the order's import terminal, the buyer pays what the
-- fill cost, and the unused escrow for those units comes back. Sell-side limits are export rules.
local credits = require("scripts.credits")
local imports = require("scripts.imports")
local market = require("scripts.market")
local places = require("scripts.places")
local markets = require("scripts.markets")
local startup = require("scripts.startup")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local orders = {}

---@class cm.Order
---@field id integer
---@field wallet_id string
---@field item string
---@field quantity integer
---@field filled integer
---@field limit integer per unit, fees included
---@field escrow integer
---@field unit integer the import terminal to deliver to
---@field created_tick integer

---@return table<integer, cm.Order>
local function book()
  storage.cm.orders = storage.cm.orders or {}
  return storage.cm.orders
end

---@param order cm.Order
local function close(order)
  local w = storage.cm.wallets[order.wallet_id]
  if w and order.escrow > 0 then
    wallet.credit(w, order.escrow)
  end
  book()[order.id] = nil
end

---@param force LuaForce
---@param item string?
---@param count number?
---@param limit number?
---@param unit integer?
---@return cm.Order? order
---@return LocalisedString? message why it was refused
function orders.create(force, item, count, limit, unit)
  if startup.pricing_model() == "curve" then
    return nil, { "cm.limit-disabled" }
  end
  local w = wallet.get(force)
  local terminal = terminals.get(unit)
  if
    not terminal
    or not terminals.receives(terminal.kind)
    or terminal.wallet_id ~= wallet.id(force)
  then
    return nil, { "cm.order-no-terminal" }
  end
  if terminal.market_id == places.GLOBAL and not places.global_access(w) then
    return nil, { "cm.global-locked", places.global_threshold() }
  end
  -- The order rests on the market the destination terminal trades on.
  if item then
    local name, quality = markets.split(item)
    item = markets.key(name, quality, terminal.market_id)
  end
  if not item or not market.buy_price(item) then
    return nil, { "cm.order-not-for-sale" }
  end
  if not count or count < 1 or count > imports.MAX_QUANTITY then
    return nil, { "cm.order-bad-quantity", imports.MAX_QUANTITY }
  end
  if not limit or limit < 1 then
    return nil, { "cm.order-bad-limit" }
  end
  count = math.floor(count) --[[@as integer]]
  limit = math.floor(limit) --[[@as integer]]
  local escrow = count * limit
  if not wallet.debit(w, escrow) then
    return nil, { "cm.cannot-afford" }
  end
  local id = storage.cm.next_id.order or 1
  storage.cm.next_id.order = id + 1
  ---@type cm.Order
  local order = {
    id = id,
    wallet_id = terminal.wallet_id,
    item = item,
    quantity = count,
    filled = 0,
    limit = limit,
    escrow = escrow,
    unit = terminal.entity.unit_number --[[@as integer]],
    created_tick = game.tick,
  }
  book()[id] = order
  return order, nil
end

---@param player LuaPlayer
---@param item string?
---@param count number?
---@param limit number?
---@param unit integer?
---@return boolean ok
---@return LocalisedString? message
function orders.place(player, item, count, limit, unit)
  local order, refusal = orders.create(player.force --[[@as LuaForce]], item, count, limit, unit)
  if not order then
    return false, refusal
  end
  return true,
    {
      "cm.limit-placed",
      player.name,
      order.quantity,
      markets.icon(order.item),
      credits.text(order.limit),
      credits.text(order.escrow),
    }
end

-- MKT-07: cancelling returns the escrow for whatever hasn't filled.
---@param player LuaPlayer
---@param id integer
function orders.cancel(player, id)
  local order = book()[id]
  if
    order and order.wallet_id == wallet.id(player.force --[[@as LuaForce]])
  then
    close(order)
  end
end

-- Cancels an order on a wallet's behalf (circuit orders being replaced), returning its escrow.
---@param id integer
---@param wallet_id string
function orders.withdraw(id, wallet_id)
  local order = book()[id]
  if order and order.wallet_id == wallet_id then
    close(order)
  end
end

-- MKT-10: highest limit first, then oldest, so a better bid always fills ahead of a worse one.
---@return cm.Order[]
local function by_priority()
  local list = {}
  for _, order in pairs(book()) do
    table.insert(list, order)
  end
  table.sort(list, function(a, b)
    if a.limit ~= b.limit then
      return a.limit > b.limit
    end
    if a.created_tick ~= b.created_tick then
      return a.created_tick < b.created_tick
    end
    return a.id < b.id
  end)
  return list
end

-- MKT-08/10: a team selling at a terminal first fills other teams' resting buy orders for the same
-- item and quality, best limit first, whenever that pays at least `floor` per unit after fees. A
-- buy order only rests while the market asks more than its limit, so a match beats the market for
-- both sides. The trade happens at the order's limit; the buyer's escrow covers it and the goods
-- ship from the seller to the buyer's import terminal. Returns units sold and what the seller earns.
---@param key string
---@param seller string wallet id
---@param count integer
---@param floor number
---@return integer sold
---@return integer earned
function orders.match(key, seller, count, floor)
  if startup.pricing_model() == "curve" then
    return 0, 0
  end
  local keep = (100 - market.terminal_fees(storage.cm.wallets[seller])) / 100
  local sold, earned = 0, 0
  for _, order in pairs(by_priority()) do
    if sold >= count then
      break
    end
    local net = order.limit * keep
    if
      order.item == key
      and order.wallet_id ~= seller
      and net >= floor
      and terminals.get(order.unit)
    then
      local units = math.min(count - sold, order.quantity - order.filled)
      local paid = units * order.limit
      order.escrow = order.escrow - paid
      order.filled = order.filled + units
      imports.ship(order.wallet_id, order.unit, key, units, paid)
      sold = sold + units
      earned = earned + math.floor(units * net)
      if order.filled >= order.quantity then
        close(order)
      end
    end
  end
  return sold, earned
end

-- Once a second.
function orders.process()
  for _, order in pairs(by_priority()) do
    local w = storage.cm.wallets[order.wallet_id]
    if not w or not terminals.get(order.unit) then
      close(order)
    else
      local remaining = order.quantity - order.filled
      local count = math.min(remaining, market.units_below(order.item, order.limit, w))
      if count > 0 then
        local held = count * order.limit
        -- The limit bounds the price, but rounding the fees up could still land a credit over.
        local cost = math.min(market.buy(order.item, count, false, w), held)
        order.escrow = order.escrow - held
        order.filled = order.filled + count
        wallet.credit(w, held - cost)
        imports.ship(order.wallet_id, order.unit, order.item, count, cost)
      end
      if order.filled >= order.quantity then
        close(order)
      end
    end
  end
end

-- A wallet's open orders, oldest first.
---@param wallet_id string
---@return cm.Order[]
function orders.open(wallet_id)
  local list = {}
  for _, order in pairs(book()) do
    if order.wallet_id == wallet_id then
      table.insert(list, order)
    end
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

return orders

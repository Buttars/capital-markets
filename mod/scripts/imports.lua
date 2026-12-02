local credits = require("scripts.credits")
local events = require("scripts.events")
local market = require("scripts.market")
local markets = require("scripts.markets")
local places = require("scripts.places")
local overrides = require("shared.overrides")
local starter_post = require("scripts.starter_post")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local imports = {}

imports.MAX_QUANTITY = 10000
-- Destination meaning "into the buyer's inventory, bought by hand at the starter post".
imports.POST = 0

---@class cm.Delivery
---@field id integer
---@field wallet_id string
---@field unit integer
---@field item string
---@field remaining integer
---@field count integer
---@field paid integer
---@field unit_price? integer
---@field due_tick integer

---@return table<integer, cm.Delivery>
local function deliveries()
  storage.cm.deliveries = storage.cm.deliveries or {}
  return storage.cm.deliveries
end

---@param count integer
---@return integer
function imports.delay_ticks(count)
  local seconds = settings.global["cm-delivery-delay"].value
    + settings.global["cm-delivery-delay-per-unit"].value * count --[[@as number]]
  return math.ceil(seconds * 60)
end

-- Whether the player is close enough to their team's starter post to trade there by hand.
---@param player LuaPlayer
---@return boolean
function imports.at_post(player)
  local post = starter_post.find(wallet.id(player.force --[[@as LuaForce]]))
  return post ~= nil and player.can_reach_entity(post)
end

-- Instant, into the buyer's inventory; only what fits is bought and charged.
---@param player LuaPlayer
---@param item string?
---@param count number?
---@return boolean ok
---@return LocalisedString? message
function imports.buy_at_post(player, item, count)
  if not imports.at_post(player) then
    return false, { "cm.order-post-too-far" }
  end
  if not count or count < 1 or count > imports.MAX_QUANTITY then
    return false, { "cm.order-bad-quantity", imports.MAX_QUANTITY }
  end
  count = math.floor(count) --[[@as integer]]
  if item and events.embargoed(item) then
    return false, { "cm.embargoed", markets.icon(item) }
  end
  if item and markets.available(item, false) < count then
    return false, { "cm.market-short", markets.available(item, false) }
  end
  local w = wallet.get(player.force --[[@as LuaForce]])
  local quote = item and market.quote_buy(item, count, true, w)
  if not item or not quote then
    return false, { "cm.order-not-for-sale" }
  end
  if wallet.spendable(w) < quote then
    return false, { "cm.cannot-afford" }
  end
  local name, quality = markets.split(item)
  local inserted = player.insert({ name = name, count = count, quality = quality })
  if inserted == 0 then
    return false, { "cm.order-inventory-full" }
  end
  local cost = market.buy(item, inserted, true, w)
  wallet.debit(w, cost)
  return true,
    {
      "cm.post-bought",
      player.name,
      inserted,
      markets.icon(item),
      credits.text(cost),
    }
end

-- Sends goods already paid for to an import terminal, arriving after the delivery delay.
---@param wallet_id string
---@param unit integer
---@param item string
---@param count integer
---@param paid integer
function imports.ship(wallet_id, unit, item, count, paid)
  local destination = terminals.get(unit)
  local express = destination ~= nil and destination.kind == terminals.EXPRESS
  local id = storage.cm.next_id.delivery or 1
  storage.cm.next_id.delivery = id + 1
  deliveries()[id] = {
    id = id,
    wallet_id = wallet_id,
    unit = unit,
    item = item,
    remaining = count,
    count = count,
    paid = paid,
    due_tick = express and game.tick or game.tick + imports.delay_ticks(count),
  }
end

-- Paid in full when placed. Returns a message for the player on failure.
---@param player LuaPlayer
---@param item string?
---@param count number?
---@param unit integer?
---@return boolean ok
---@return LocalisedString? message
function imports.place(player, item, count, unit)
  if unit == imports.POST then
    return imports.buy_at_post(player, item, count)
  end
  return imports.order(player.force --[[@as LuaForce]], player.name, item, count, unit)
end

-- An order to an import terminal for `force`; `who` names the buyer in the message.
---@param force LuaForce
---@param who string
---@param item string?
---@param count number?
---@param unit integer?
---@return boolean ok
---@return LocalisedString? message
function imports.order(force, who, item, count, unit)
  local w = wallet.get(force)
  local terminal = terminals.get(unit)
  if
    not terminal
    or not terminals.receives(terminal.kind)
    or terminal.wallet_id ~= wallet.id(force)
  then
    return false, { "cm.order-no-terminal" }
  end
  if terminal.market_id == places.GLOBAL and not places.global_access(w) then
    return false, { "cm.global-locked", places.global_threshold() }
  end
  -- The goods are bought on the market the destination terminal trades on.
  if item then
    local name, quality = markets.split(item)
    item = markets.key(name, quality, terminal.market_id)
  end
  if not count or count < 1 or count > imports.MAX_QUANTITY then
    return false, { "cm.order-bad-quantity", imports.MAX_QUANTITY }
  end
  count = math.floor(count) --[[@as integer]]
  if item and events.embargoed(item) then
    return false, { "cm.embargoed", markets.icon(item) }
  end
  if item and markets.available(item, false) < count then
    return false, { "cm.market-short", markets.available(item, false) }
  end
  local quote = item and market.quote_buy(item, count, false, w)
  if not item or not quote then
    return false, { "cm.order-not-for-sale" }
  end
  -- The express terminal's surcharge, for skipping the delivery delay.
  local surcharge = terminal.kind == terminals.EXPRESS and overrides.experimental.express_surcharge
    or 0
  if wallet.spendable(w) < math.ceil(quote * (1 + surcharge)) then
    return false, { "cm.cannot-afford" }
  end
  local paid = market.buy(item, count, false, w)
  paid = paid + math.ceil(paid * surcharge)
  wallet.debit(w, paid)
  imports.ship(terminal.wallet_id, terminal.entity.unit_number --[[@as integer]], item, count, paid)
  return true, { "cm.order-placed", who, count, markets.icon(item), credits.text(paid) }
end

-- A terminal that's gone gets the undelivered part refunded; a full one keeps the rest waiting.
function imports.process()
  for id, delivery in pairs(deliveries()) do
    if game.tick >= delivery.due_tick then
      local w = storage.cm.wallets[delivery.wallet_id]
      local terminal = terminals.get(delivery.unit)
      if not terminal then
        local refund = delivery.paid
            and math.floor(delivery.paid * delivery.remaining / delivery.count)
          or delivery.remaining * (delivery.unit_price or 0)
        wallet.credit(w, refund)
        local force = wallet.force(w)
        if force then
          force.print({
            "cm.order-refunded",
            delivery.remaining,
            markets.icon(delivery.item),
            credits.text(refund),
          })
        end
        deliveries()[id] = nil
      else
        local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
        local name, quality = markets.split(delivery.item)
        local inserted =
          inventory.insert({ name = name, count = delivery.remaining, quality = quality })
        delivery.remaining = delivery.remaining - inserted
        if inserted > 0 then
          terminals.flying_text(terminal, { "", "+", inserted, " ", markets.icon(delivery.item) })
        end
        if delivery.remaining == 0 then
          deliveries()[id] = nil
        end
      end
    end
  end
end

-- Pending deliveries for a wallet, or for one terminal, soonest first.
---@param wallet_id string
---@param unit? integer
---@return cm.Delivery[]
function imports.pending(wallet_id, unit)
  local list = {}
  for _, delivery in pairs(deliveries()) do
    if delivery.wallet_id == wallet_id and (not unit or delivery.unit == unit) then
      table.insert(list, delivery)
    end
  end
  table.sort(list, function(a, b)
    if a.due_tick ~= b.due_tick then
      return a.due_tick < b.due_tick
    end
    return a.id < b.id
  end)
  return list
end

return imports

-- Phase 5: the market combinator. In a read mode it outputs market data as signals (CIRC-04); in
-- control mode it reads its input wires and turns item signals into orders on its linked terminals
-- (CIRC-01..03). Terminals can be wired too (scripts/terminal_circuits.lua), but a terminal on the
-- same network as a control-mode combinator adds its contents to the signals that set prices, so
-- keep them on separate wires.
local exports = require("scripts.exports")
local loan = require("scripts.loan")
local market = require("scripts.market")
local markets = require("scripts.markets")
local orders = require("scripts.orders")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local circuits = {}

circuits.MODES = { "prices", "saturation", "account", "orders", "control" }
circuits.CHANNELS = { "bid", "ask" }

local QUANTITY = "cm-quantity"
local INT_MAX = 2147483647

---@param value number
---@return integer
local function clamp(value)
  return math.max(-INT_MAX, math.min(INT_MAX, math.floor(value + 0.5))) --[[@as integer]]
end

---@param key string
---@param value number
---@return LogisticFilter
local function item_filter(key, value)
  local item, quality = markets.split(key)
  return { value = { type = "item", name = item, quality = quality }, min = clamp(value) }
end

---@param name string
---@param value number
---@return LogisticFilter
local function virtual_filter(name, value)
  return { value = { type = "virtual", name = name, quality = "normal" }, min = clamp(value) }
end

-- Signals for a read mode, refreshed once a second on the market cycle (CIRC-05).
---@param combinator cm.Terminal
---@return LogisticFilter[]
local function read(combinator, w)
  local config = combinator.circuit --[[@as cm.CircuitSettings]]
  local filters = {}
  if config.mode == "prices" then
    for _, key in pairs(markets.tracked_in(combinator.market_id)) do
      local price = config.channel == "bid" and market.sell_price(key, w)
        or market.buy_price(key, w)
      if price and price > 0 then
        table.insert(filters, item_filter(key, price))
      end
    end
  elseif config.mode == "saturation" then
    -- 0 at or above the normal price, 100 at the floor a market can be pushed down to.
    for _, key in pairs(markets.tracked_in(combinator.market_id)) do
      local price, normal = markets.price(key), markets.equilibrium(key)
      if price and normal and normal > 0 then
        local saturation = math.max(0, math.min(100, (normal - price) / (normal * 0.9) * 100))
        if saturation >= 0.5 then
          table.insert(filters, item_filter(key, saturation))
        end
      end
    end
  elseif config.mode == "account" then
    table.insert(filters, virtual_filter("cm-balance", w.balance))
    local owed = loan.owed(w)
    if owed > 0 then
      table.insert(filters, virtual_filter("cm-loan", owed))
    end
  elseif config.mode == "orders" then
    local open = {}
    for _, order in pairs(orders.open(combinator.wallet_id)) do
      if not config.buy_unit or order.unit == config.buy_unit then
        open[order.item] = (open[order.item] or 0) + order.quantity - order.filled
      end
    end
    for key, count in pairs(open) do
      table.insert(filters, item_filter(key, count))
    end
  end
  return filters
end

---@param combinator cm.Terminal
---@return Signal[]
local function inputs(combinator)
  local entity = combinator.entity
  return entity.get_signals(
    defines.wire_connector_id.circuit_red,
    defines.wire_connector_id.circuit_green
  ) or {}
end

-- CIRC-01/02: positive item signals become sell rules at that minimum price on the linked export
-- terminal; negative ones become limit buy orders at that maximum on the linked import terminal.
-- The quantity signal caps each; without it a buy is for one stack.
---@param combinator cm.Terminal
---@param signals Signal[]
local function apply(combinator, signals)
  local config = combinator.circuit --[[@as cm.CircuitSettings]]
  local force = combinator.entity.force --[[@as LuaForce]]
  local cap
  for _, signal in pairs(signals) do
    if signal.signal.type == "virtual" and signal.signal.name == QUANTITY and signal.count > 0 then
      cap = signal.count
    end
  end

  local seller = terminals.get(config.sell_unit)
  if seller and terminals.sells(seller.kind) and seller.wallet_id == combinator.wallet_id then
    local kept = {}
    for _, rule in pairs(seller.rules or {}) do
      if not rule.circuit then
        table.insert(kept, rule)
      end
    end
    seller.rules = kept
    for _, signal in pairs(signals) do
      local id = signal.signal
      if (id.type == nil or id.type == "item") and id.name and signal.count > 0 then
        exports.add_rule(seller)
        local rule = seller.rules[#seller.rules]
        rule.item = id.name
        rule.quality = id.quality ~= "normal" and id.quality or nil
        rule.min_price = signal.count
        rule.limit = cap
        rule.circuit = true
      end
    end
  end

  for _, id in pairs(config.buys or {}) do
    orders.withdraw(id, combinator.wallet_id)
  end
  config.buys = {}
  local buyer = terminals.get(config.buy_unit)
  if buyer and terminals.receives(buyer.kind) and buyer.wallet_id == combinator.wallet_id then
    for _, signal in pairs(signals) do
      local id = signal.signal
      if (id.type == nil or id.type == "item") and id.name and signal.count < 0 then
        local key = markets.key(id.name, id.quality --[[@as string?]])
        local count = cap or prototypes.item[id.name].stack_size
        local order = orders.create(force, key, count, -signal.count, config.buy_unit)
        if order then
          table.insert(config.buys, order.id)
        end
      end
    end
  end
end

---@param signals Signal[]
---@return string
local function signature(signals)
  local parts = {}
  for _, signal in pairs(signals) do
    local id = signal.signal
    table.insert(
      parts,
      (id.type or "item")
        .. ":"
        .. (id.name or "")
        .. ":"
        .. (id.quality or "")
        .. "="
        .. signal.count
    )
  end
  table.sort(parts)
  return table.concat(parts, ",")
end

-- CIRC-03's cooldown, in seconds.
---@return number
local function cooldown_seconds()
  return settings.global["cm-circuit-cooldown"].value --[[@as number]]
end

---@param combinator cm.Terminal
local function process(combinator)
  local config = combinator.circuit
  local w = storage.cm.wallets[combinator.wallet_id]
  if not config or not w then
    return
  end
  local behavior = combinator.entity.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior]]
  local section = behavior.get_section(1) or behavior.add_section()
  if not section then
    return
  end

  if config.mode ~= "control" then
    section.filters = read(combinator, w)
    return
  end

  -- Control mode outputs nothing, so the wires carry only what others put on them.
  section.filters = {}
  local signals = inputs(combinator)
  local current = signature(signals)
  -- CIRC-03: act only on a change, and no sooner than the cooldown after the last one.
  local cooldown = config.applied_tick and config.applied_tick + cooldown_seconds() * 60 or 0
  if current ~= config.signature and game.tick >= cooldown then
    apply(combinator, signals)
    config.signature = current
    config.applied_tick = game.tick
  end
end

-- Once a second.
function circuits.process()
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == terminals.COMBINATOR and terminal.entity.valid then
      process(terminal)
    end
  end
end

-- GUI edits; `value` is a dropdown index for the choice fields, or a terminal unit.
---@param combinator cm.Terminal
---@param field string
---@param value integer?
function circuits.set_field(combinator, field, value)
  local config = combinator.circuit
  if not config or not value then
    return
  end
  if field == "mode" then
    config.mode = circuits.MODES[value] or config.mode
    config.signature = nil
  elseif field == "channel" then
    config.channel = circuits.CHANNELS[value] or config.channel
  elseif field == "sell_unit" or field == "buy_unit" then
    config[field] = value > 0 and value or nil
    config.signature = nil
  end
end

return circuits

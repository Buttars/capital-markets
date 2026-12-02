-- Export terminals only sell what a rule allows. An item that arrives without a rule gets one that
-- holds it until a player turns selling on, so a terminal with no buyer backs up and stops its
-- inserters.
local coins = require("scripts.coins")
local contracts = require("scripts.contracts")
local credits = require("scripts.credits")
local finance = require("scripts.finance")
local loan = require("scripts.loan")
local market = require("scripts.market")
local orders = require("scripts.orders")
local places = require("scripts.places")
local overrides = require("shared.overrides")
local standing = require("scripts.standing")
local markets = require("scripts.markets")
local licenses = require("scripts.licenses")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local exports = {}

local SALE_COLOR = { 0.6, 1, 0.6 }

-- How fresh a spoilable science pack in the terminal is on average, 1 being just made; nil for
-- anything that isn't spoilable science.
---@param inventory LuaInventory
---@param item string
---@param quality string
---@return number?
local function freshness(inventory, item, quality)
  if
    not overrides.science_standing[item] or prototypes.item[item].get_spoil_ticks(quality) <= 0
  then
    return nil
  end
  ---@type number, number
  local total, count = 0, 0
  for i = 1, #inventory do
    local stack = inventory[i] --[[@as LuaItemStack]]
    if
      stack.valid_for_read
      and stack.name == item
      and (stack.quality --[[@as LuaQualityPrototype]]).name == quality
    then
      total = total + (1 - stack.spoil_percent) * stack.count
      count = count + stack.count
    end
  end
  return count > 0 and total / count or nil
end

-- Adds a rule for every item in the terminal that has none. It holds the item, unless
-- cm-export-sell-unruled is on: then it sells at market above a share of the normal price (TERM-03).
---@param terminal cm.Terminal
---@param inventory LuaInventory
---@return cm.ExportRule[]
local function adopt(terminal, inventory)
  terminal.rules = terminal.rules or {}
  local rules = terminal.rules
  local covered = {}
  for _, rule in pairs(rules) do
    if rule.item then
      covered[markets.key(rule.item, rule.quality)] = true
    end
  end
  local sell = settings.global["cm-export-sell-unruled"].value
  local share = settings.global["cm-export-default-minimum"].value / 100 --[[@as number]]
  for _, content in pairs(inventory.get_contents()) do
    local key = markets.key(content.name, content.quality)
    if not covered[key] then
      covered[key] = true
      local normal =
        markets.normal_value(markets.key(content.name, content.quality, terminal.market_id))
      table.insert(rules, {
        item = content.name,
        quality = content.quality ~= "normal" and content.quality or nil,
        min_price = sell and normal and math.floor(normal * share) or nil,
        held = not sell or nil,
        sold = 0,
      })
      if not sell then
        local icon = markets.icon(markets.key(content.name, content.quality))
        local entity = terminal.entity
        local gps =
          string.format("[gps=%d,%d,%s]", entity.position.x, entity.position.y, entity.surface.name)
        local force = entity.force --[[@as LuaForce]]
        terminals.flying_text(terminal, { "cm.export-held-short", icon })
        force.print({ "cm.export-held", icon, gps })
      end
    end
  end
  return rules
end

-- Sells up to `available` of an item from a terminal: other teams' buy orders first when they pay
-- at least the market and `min_price`, then the market down to `min_price`. Returns the units removed
-- and the proceeds after royalties, before the loan's autopay.
---@param terminal cm.Terminal
---@param inventory LuaInventory
---@param item string
---@param quality string
---@param available integer
---@param min_price? integer
---@return integer removed
---@return number proceeds
local function sell_from(terminal, w, inventory, item, quality, available, min_price)
  local key = markets.key(item, quality, terminal.market_id)
  local price = market.sell_price(key, w)
  if not price or price <= 0 or price < (min_price or 0) then
    return 0, 0
  end
  local matched, paid =
    orders.match(key, terminal.wallet_id, available, math.max(price, min_price or 0))
  local to_market = math.min(available - matched, market.units_above(key, min_price, w))
  local fresh = freshness(inventory, item, quality)
  local removed = inventory.remove({
    name = item,
    count = matched + to_market --[[@as integer]],
    quality = quality,
  })
  if removed == 0 then
    return 0, 0
  end
  local proceeds = paid
  if removed > matched then
    proceeds = proceeds + market.sell(key, removed - matched, false, w)
  end
  if terminal.kind == terminals.BULK then
    proceeds = math.floor(proceeds * (1 + overrides.experimental.bulk_bonus))
  end
  -- SCI-06: fresh spoilable science fetches a premium.
  if fresh then
    proceeds = math.floor(proceeds * (1 + overrides.freshness_premium * fresh))
  end
  standing.on_sale(w, item, removed, terminal.market_id)
  return removed, licenses.on_sale(w, item, removed, proceeds)
end

-- Credits sale proceeds after the starter loan's autopay; returns what reached the balance.
---@param terminal cm.Terminal
---@param earned number
---@return integer
local function pay(terminal, w, earned)
  if earned <= 0 then
    return 0
  end
  local received = loan.autopay(w, earned)
  wallet.credit(w, received)
  terminals.flying_text(terminal, { "cm.sold", credits.text(received) }, SALE_COLOR)
  return math.floor(received)
end

---@param terminal cm.Terminal
local function process(terminal)
  local w = storage.cm.wallets[terminal.wallet_id]
  -- SCI-05: the Global Exchange only deals with teams that have standing on some planet.
  if terminal.market_id == places.GLOBAL and not places.global_access(w) then
    if game.tick % 600 < 60 then
      terminals.flying_text(terminal, { "cm.global-locked", places.global_threshold() })
    end
    return
  end
  -- Pledged stock backs a collateral loan and stays put.
  if terminal.pledged then
    return
  end
  local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  ---@type number
  local earned = 0

  coins.deposit(w, inventory)

  -- CON-03: contracts on this market take what they need first, whether or not a rule sells it.
  for _, content in pairs(inventory.get_contents()) do
    local key = markets.key(content.name, content.quality, terminal.market_id)
    local taken = contracts.deliver(
      terminal.wallet_id,
      terminal.market_id,
      key,
      content.count,
      terminal.kind == terminals.DOCK
    )
    if taken > 0 then
      inventory.remove({ name = content.name, count = taken, quality = content.quality })
    end
  end
  -- Open shorts on this market are covered next.
  for _, content in pairs(inventory.get_contents()) do
    local key = markets.key(content.name, content.quality, terminal.market_id)
    local taken = finance.cover(w, key, content.count)
    if taken > 0 then
      inventory.remove({ name = content.name, count = taken, quality = content.quality })
    end
  end
  -- A contract dock only ever delivers to contracts.
  if terminal.kind == terminals.DOCK then
    return
  end

  for _, rule in pairs(adopt(terminal, inventory)) do
    local item = rule.item
    local quality = rule.quality or "normal"
    local key = item and markets.key(item, quality, terminal.market_id) or ""
    local price = item and market.sell_price(key, w)
    if
      item
      and (not rule.held or rule.circuit_keep)
      and price
      and price > 0
      and price >= (rule.min_price or 0)
      and market.can_sell(w, item)
    then
      local available = inventory.get_item_count({ name = item, quality = quality })
        - (rule.circuit_keep or rule.keep or 0)
      if rule.limit then
        available = math.min(available, rule.limit - rule.sold)
      end
      -- The bulk terminal waits until it has a full lot to sell.
      if terminal.kind == terminals.BULK and available < overrides.experimental.bulk_lot then
        available = 0
      end
      if available > 0 then
        local removed, proceeds = sell_from(
          terminal,
          w,
          inventory,
          item,
          quality,
          available --[[@as integer]],
          rule.min_price
        )
        rule.sold = rule.sold + removed
        earned = earned + proceeds
      end
    end
  end
  pay(terminal, w, earned)
end

-- One-off sale of what a terminal holds of an item, rule or not, down to a floor of
-- cm-export-default-minimum percent of normal. Returns how many sold and for how much.
---@param terminal cm.Terminal
---@param item string
---@param quality string
---@param forced? boolean a margin call selling pledged stock
---@return integer sold
---@return integer earned
function exports.sell_once(terminal, item, quality, forced)
  local w = storage.cm.wallets[terminal.wallet_id]
  if
    not terminal.entity.valid
    or (terminal.pledged and not forced)
    or not market.can_sell(w, item)
    or (terminal.market_id == places.GLOBAL and not places.global_access(w))
  then
    return 0, 0
  end
  local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  local held = inventory.get_item_count({ name = item, quality = quality })
  local normal = markets.normal_value(markets.key(item, quality, terminal.market_id)) or 0
  local share = settings.global["cm-export-default-minimum"].value / 100 --[[@as number]]
  -- A margin call sells at whatever the market pays.
  local floor = forced and 0 or math.floor(normal * share)
  if held == 0 then
    return 0, 0
  end
  local sold, proceeds = sell_from(terminal, w, inventory, item, quality, held, floor)
  return sold, pay(terminal, w, proceeds)
end

-- Every item held back by a held rule, sold once. Returns the units and credits.
---@param terminal cm.Terminal
---@return integer sold
---@return integer earned
function exports.sell_held(terminal)
  local sold, earned = 0, 0
  for _, rule in pairs(terminal.rules or {}) do
    if rule.held and rule.item then
      local units, credits_earned = exports.sell_once(terminal, rule.item, rule.quality or "normal")
      sold, earned = sold + units, earned + credits_earned
    end
  end
  return sold, earned
end

function exports.process()
  for _, terminal in pairs(storage.cm.terminals) do
    if
      (terminals.sells(terminal.kind) or terminal.kind == terminals.DOCK) and terminal.entity.valid
    then
      process(terminal)
    end
  end
end

---@param terminal cm.Terminal
function exports.add_rule(terminal)
  terminal.rules = terminal.rules or {}
  table.insert(terminal.rules, { sold = 0 })
end

---@param terminal cm.Terminal
---@param index integer
function exports.remove_rule(terminal, index)
  table.remove(terminal.rules or {}, index)
end

-- Blank or invalid numbers clear the field, which means "no constraint".
---@param terminal cm.Terminal
---@param index integer
---@param field string
---@param value string|PrototypeWithQuality|nil
function exports.set_field(terminal, index, field, value)
  local rule = terminal.rules and terminal.rules[index]
  if not rule then
    return
  end
  if field == "item" then
    -- A quality-aware picker gives { name, quality }; the plain one gives the item name.
    local item, quality = value, nil
    if type(value) == "table" then
      item, quality = value.name, value.quality
    end
    if rule.item ~= item or rule.quality ~= quality then
      rule.item = item
      rule.quality = quality
      rule.sold = 0
    end
  elseif field == "min_price" or field == "keep" or field == "limit" then
    local number = tonumber(value or "")
    rule[field] = number and math.max(0, math.floor(number)) or nil
  elseif field == "reset" then
    rule.sold = 0
  elseif field == "selling" then
    rule.held = value ~= "true" or nil
  end
end

return exports

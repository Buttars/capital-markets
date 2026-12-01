-- Export terminals only sell what a rule allows. Anything without a rule is held, so a terminal
-- with no buyer backs up and stops its inserters.
local credits = require("scripts.credits")
local loan = require("scripts.loan")
local market = require("scripts.market")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local exports = {}

local SALE_COLOR = { 0.6, 1, 0.6 }

---@param terminal cm.Terminal
local function process(terminal)
  local w = storage.cm.wallets[terminal.wallet_id]
  local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  local earned = 0

  for _, rule in pairs(terminal.rules or {}) do
    local item = rule.item
    local price = item and market.sell_price(item)
    if
      item
      and price
      and price > 0
      and price >= (rule.min_price or 0)
      and market.can_sell(w, item)
    then
      local available = inventory.get_item_count({ name = item, quality = "normal" })
        - (rule.keep or 0)
      if rule.limit then
        available = math.min(available, rule.limit - rule.sold)
      end
      available = math.min(available, market.units_above(item, rule.min_price))
      if available > 0 then
        local removed = inventory.remove({
          name = item,
          count = available --[[@as integer]],
          quality = "normal",
        })
        rule.sold = rule.sold + removed
        earned = earned + market.sell(item, removed, false)
      end
    end
  end

  if earned > 0 then
    local received = loan.autopay(w, earned)
    wallet.credit(w, received)
    terminals.flying_text(terminal, { "cm.sold", credits.text(received) }, SALE_COLOR)
  end
end

function exports.process()
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == terminals.EXPORT and terminal.entity.valid then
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
---@param value string|nil
function exports.set_field(terminal, index, field, value)
  local rule = terminal.rules and terminal.rules[index]
  if not rule then
    return
  end
  if field == "item" then
    if rule.item ~= value then
      rule.item = value
      rule.sold = 0
    end
  elseif field == "min_price" or field == "keep" or field == "limit" then
    local number = tonumber(value or "")
    rule[field] = number and math.max(0, math.floor(number)) or nil
  elseif field == "reset" then
    rule.sold = 0
  end
end

return exports

-- The fluid terminal sells what is in its tank above a level, or buys fluid to fill it up to one.
-- Fluids don't trade on the market curve yet, so they move at their normal price plus or minus the
-- terminal fees; a unit is worth a fraction of a credit, so fractions carry between seconds.
local credits = require("scripts.credits")
local licenses = require("scripts.licenses")
local loan = require("scripts.loan")
local market = require("scripts.market")
local prices = require("scripts.prices")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local fluids = {}

-- A storage tank has a single fluid box.
local TANK = 1
local SALE_COLOR = { 0.6, 1, 0.6 }

-- The same fees as item terminals, standing discount included (MKT-11).
local function fees(w)
  return market.terminal_fees(w) / 100
end

---@param fluid string
---@return number? sell
---@return number? buy
function fluids.unit_prices(fluid, w)
  local base = prototypes.fluid[fluid] and prices.base(fluid)
  if not base then
    return nil, nil
  end
  return base * math.max(0, 1 - fees(w)), base * (1 + fees(w))
end

---@param terminal cm.Terminal
local function sell(terminal, w, rule)
  local entity = terminal.entity
  local price = fluids.unit_prices(rule.fluid, w)
  local stored = entity.get_fluid(TANK)
  if not price or not stored or stored.name ~= rule.fluid or not market.can_sell(w, rule.fluid) then
    return
  end
  local excess = stored.amount - (rule.amount or 0)
  if excess <= 0 then
    return
  end
  local removed = entity.remove_fluid(TANK, excess)
  if not removed then
    return
  end
  local value = (terminal.carry or 0) + removed.amount * price
  local whole = math.floor(value)
  terminal.carry = value - whole
  if whole > 0 then
    local after_royalty = licenses.on_sale(w, rule.fluid, math.floor(removed.amount), whole)
    local received = loan.autopay(w, after_royalty)
    wallet.credit(w, received)
    terminals.flying_text(terminal, { "cm.sold", credits.text(math.floor(received)) }, SALE_COLOR)
  end
end

---@param terminal cm.Terminal
local function buy(terminal, w, rule)
  local entity = terminal.entity
  local _, price = fluids.unit_prices(rule.fluid, w)
  local stored = entity.get_fluid(TANK)
  if not price or price <= 0 or (stored and stored.name ~= rule.fluid) then
    return
  end
  local level = stored and stored.amount or 0
  local target =
    math.min(rule.amount or entity.get_fluid_capacity(TANK), entity.get_fluid_capacity(TANK))
  local wanted = math.min(target - level, (wallet.spendable(w) - (terminal.carry or 0)) / price)
  if wanted < 1 then
    return
  end
  local inserted = entity.insert_fluid({ name = rule.fluid, amount = wanted })
  local cost = (terminal.carry or 0) + inserted * price
  local whole = math.ceil(cost)
  terminal.carry = cost - whole
  wallet.debit(w, whole)
end

function fluids.process()
  for _, terminal in pairs(storage.cm.terminals) do
    local rule = terminal.fluid_rule
    if terminal.kind == terminals.FLUID and terminal.entity.valid and rule and rule.fluid then
      local w = storage.cm.wallets[terminal.wallet_id]
      if rule.mode == "buy" then
        buy(terminal, w, rule)
      else
        sell(terminal, w, rule)
      end
    end
  end
end

-- Edits from the market window; a blank amount means "no level".
---@param terminal cm.Terminal
---@param field string
---@param value string|integer|nil
function fluids.set_field(terminal, field, value)
  local rule = terminal.fluid_rule
  if not rule then
    return
  end
  if field == "fluid" then
    rule.fluid = value --[[@as string?]]
  elseif field == "mode" then
    rule.mode = value == 2 and "buy" or "sell"
  elseif field == "amount" then
    local number = tonumber(value or "")
    rule.amount = number and math.max(0, math.floor(number)) or nil
  end
end

return fluids

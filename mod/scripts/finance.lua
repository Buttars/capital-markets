-- Savings and bonds: a positive balance earns interest at the risk-free rate, and bonds lock credits
-- for a fixed term at a better rate, so idle money has a use.
local credits = require("scripts.credits")
local imports = require("scripts.imports")
local market = require("scripts.market")
local markets = require("scripts.markets")
local wallet = require("scripts.wallet")

local finance = {}

local SECONDS_PER_HOUR = 3600

-- Bond terms on offer, in minutes.
---@type integer[]
finance.BOND_TERMS = { 30, 60, 120, 240 }

-- The term at a position in BOND_TERMS, defaulting to the first.
---@param index integer
---@return integer
function finance.term(index)
  return finance.BOND_TERMS[index] or 30
end

---@class cm.Bond
---@field id integer
---@field principal integer
---@field payout integer
---@field bought integer tick
---@field matures integer tick

---@return number percent per hour
function finance.savings_rate()
  return settings.global["cm-savings-rate"].value --[[@as number]]
end

-- Percent per hour for a bond of this term: savings plus a premium that grows with the term.
---@param minutes integer
---@return number
function finance.bond_rate(minutes)
  local premium = settings.global["cm-bond-premium"].value --[[@as number]]
  return finance.savings_rate() + premium * minutes / 60
end

---@param amount integer
---@param minutes integer
---@return integer
function finance.bond_payout(amount, minutes)
  return math.floor(amount * (1 + finance.bond_rate(minutes) / 100 * minutes / 60))
end

---@return table<integer, cm.Bond>
local function bonds(w)
  w.bonds = w.bonds or {}
  return w.bonds
end

---@return cm.Bond[]
function finance.bonds(w)
  local list = {}
  for _, bond in pairs(bonds(w)) do
    table.insert(list, bond)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- Bonds are bought with cash, not credit, so borrowing to buy them can't pay.
---@param amount number
---@param minutes integer
---@return boolean ok
---@return LocalisedString? refusal
function finance.buy_bond(w, amount, minutes)
  amount = math.floor(amount)
  if amount <= 0 then
    return false, { "cm.bond-bad-amount" }
  end
  if w.balance < amount or w.frozen then
    return false, { "cm.bond-needs-cash" }
  end
  local id = storage.cm.next_id.bond or 1
  storage.cm.next_id.bond = id + 1
  w.balance = w.balance - amount
  bonds(w)[id] = {
    id = id,
    principal = amount,
    payout = finance.bond_payout(amount, minutes),
    bought = game.tick,
    matures = game.tick + minutes * 3600,
  }
  return true, nil
end

-- Cashing a bond early returns the principal less the penalty, and no interest.
---@param id integer
---@return integer returned
function finance.redeem(w, id)
  local bond = bonds(w)[id]
  if not bond then
    return 0
  end
  local penalty = settings.global["cm-bond-penalty"].value / 100 --[[@as number]]
  local returned = math.floor(bond.principal * (1 - penalty))
  bonds(w)[id] = nil
  wallet.credit(w, returned)
  return returned
end

-- Short selling: sell units you don't hold into the market now and buy them back later. The proceeds
-- and a margin on top are held as collateral. Delivering the item to an export terminal on that market
-- covers the short first. If buying back would cost more than the margin limit of the collateral, a
-- margin call gives the team time to close before it's bought back at market.

---@class cm.Short
---@field id integer
---@field key string market key
---@field quantity integer still owed to the market
---@field sold integer units sold short at the start
---@field collateral number credits held: proceeds plus margin, less what covering has returned
---@field call? integer tick a margin call runs out, while one is open

---@return table<integer, cm.Short>
local function shorts(w)
  w.shorts = w.shorts or {}
  return w.shorts
end

---@return cm.Short[]
function finance.shorts(w)
  local list = {}
  for _, short in pairs(shorts(w)) do
    table.insert(list, short)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

---@param short cm.Short
---@return integer? what buying back the rest would cost now
function finance.buyback_cost(w, short)
  return market.quote_buy(short.key, short.quantity, false, w)
end

---@param key string
---@param quantity number
---@return cm.Short? short
---@return LocalisedString? refusal
function finance.sell_short(w, key, quantity)
  quantity = math.floor(quantity)
  if quantity <= 0 or quantity > imports.MAX_QUANTITY then
    return nil, { "cm.order-bad-quantity", imports.MAX_QUANTITY }
  end
  local name = markets.split(key)
  if not market.sell_price(key, w) or not market.can_sell(w, name) then
    return nil, { "cm.order-not-for-sale" }
  end
  local margin = settings.global["cm-short-margin"].value / 100 --[[@as number]]
  local estimate = (market.sell_price(key, w) or 0) * quantity * margin
  if w.frozen or wallet.spendable(w) < estimate then
    return nil, { "cm.cannot-afford" }
  end
  local proceeds = market.sell(key, quantity, false, w)
  local held = math.ceil(proceeds * margin)
  wallet.debit(w, held)
  local id = storage.cm.next_id.short or 1
  storage.cm.next_id.short = id + 1
  ---@type cm.Short
  local short =
    { id = id, key = key, quantity = quantity, sold = quantity, collateral = proceeds + held }
  shorts(w)[id] = short
  return short, nil
end

-- Buys back what a short still owes at market and returns the rest of its collateral.
---@param id integer
---@return number result collateral returned less the buyback, which can be negative
function finance.close_short(w, id)
  local short = shorts(w)[id]
  if not short then
    return 0
  end
  local cost = short.quantity > 0 and market.buy(short.key, short.quantity, false, w) or 0
  shorts(w)[id] = nil
  local result = short.collateral - cost
  w.balance = w.balance + math.floor(result)
  return result
end

-- Real units delivered to an export terminal cover open shorts on that market first. Returns how
-- many of `count` were taken.
---@param key string market key
---@param count integer
---@return integer
function finance.cover(w, key, count)
  local taken = 0
  for id, short in pairs(shorts(w)) do
    if short.key == key and taken < count then
      local units = math.min(count - taken, short.quantity)
      local share = units / short.quantity
      local returned = short.collateral * share
      short.collateral = short.collateral - returned
      short.quantity = short.quantity - units
      w.balance = w.balance + math.floor(returned)
      taken = taken + units
      if short.quantity <= 0 then
        shorts(w)[id] = nil
      end
    end
  end
  return taken
end

---@param w table
---@param force LuaForce?
local function check_margins(w, force)
  local limit = settings.global["cm-margin-limit"].value / 100 --[[@as number]]
  local minutes = settings.global["cm-margin-minutes"].value --[[@as number]]
  for _, short in pairs(shorts(w)) do
    local cost = finance.buyback_cost(w, short) or 0
    local over = cost > short.collateral * limit
    if over and not short.call then
      short.call = game.tick + math.floor(minutes * 3600)
      if force then
        force.print({
          "cm.short-margin-call",
          short.quantity,
          markets.icon(short.key),
          credits.text(cost),
          minutes,
        })
      end
    elseif not over then
      short.call = nil
    elseif game.tick >= short.call then
      local result = finance.close_short(w, short.id)
      if force then
        force.print({
          "cm.short-bought-in",
          markets.icon(short.key),
          credits.text(math.floor(result)),
        })
      end
    end
  end
end

-- Once a second: savings interest and matured bonds.
function finance.tick()
  local rate = finance.savings_rate() / 100 / SECONDS_PER_HOUR
  for _, w in pairs(storage.cm.wallets) do
    if w.balance > 0 and rate > 0 then
      local interest = w.balance * rate + (w.savings_carry or 0)
      local whole = math.floor(interest)
      w.savings_carry = interest - whole
      w.balance = w.balance + whole
      w.savings_earned = (w.savings_earned or 0) + whole
    end
    check_margins(w, wallet.force(w))
    for id, bond in pairs(bonds(w)) do
      if game.tick >= bond.matures then
        bonds(w)[id] = nil
        wallet.credit(w, bond.payout)
        local force = wallet.force(w)
        if force then
          force.print({
            "cm.bond-matured",
            credits.text(bond.payout),
            credits.text(bond.payout - bond.principal),
          })
        end
      end
    end
  end
end

return finance

-- Collateral loans: a team pledges everything in one export terminal for a loan at half its credit
-- line rate, up to a share of the stock's market value. While pledged, the terminal sells nothing.
-- If the stock's value falls until the loan exceeds the margin limit, a margin call gives the team
-- time to pay down; after that the stock is sold at market to cover the loan. Pledging is opt-in, so
-- this doesn't break BANK-07 (nothing is seized that wasn't offered).
local bank = require("scripts.bank")
local credits = require("scripts.credits")
local exports = require("scripts.exports")
local market = require("scripts.market")
local markets = require("scripts.markets")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local collateral = {}

local SECONDS_PER_HOUR = 3600

---@class cm.CollateralLoan
---@field id integer
---@field unit integer the pledged export terminal
---@field principal integer
---@field owed number
---@field call? integer tick the margin call runs out, while one is open

---@return table<integer, cm.CollateralLoan>
local function loans(w)
  w.collateral_loans = w.collateral_loans or {}
  return w.collateral_loans
end

---@return cm.CollateralLoan[]
function collateral.loans(w)
  local list = {}
  for _, l in pairs(loans(w)) do
    table.insert(list, l)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- What the stock in a terminal would sell for now, one unit at a time at today's price.
---@param terminal cm.Terminal?
---@return integer
function collateral.value(terminal, w)
  if not terminal or not terminal.entity.valid then
    return 0
  end
  local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  local total = 0
  for _, content in pairs(inventory.get_contents()) do
    local key = markets.key(content.name, content.quality, terminal.market_id)
    total = total + (market.sell_price(key, w) or 0) * content.count
  end
  return total
end

---@return number share of value that can be borrowed
local function loan_to_value()
  return settings.global["cm-collateral-ltv"].value / 100 --[[@as number]]
end

---@return number share of value the loan may reach before a margin call
local function margin_limit()
  return settings.global["cm-margin-limit"].value / 100 --[[@as number]]
end

-- The most that a terminal's stock can back.
---@param terminal cm.Terminal?
---@return integer
function collateral.limit(terminal, w)
  return math.floor(collateral.value(terminal, w) * loan_to_value())
end

---@param unit integer
---@param amount number
---@return boolean ok
---@return LocalisedString? refusal
function collateral.borrow(w, wallet_id, unit, amount)
  local terminal = terminals.get(unit)
  if not terminal or terminal.wallet_id ~= wallet_id or not terminals.sells(terminal.kind) then
    return false, { "cm.collateral-no-terminal" }
  end
  if terminal.pledged then
    return false, { "cm.collateral-already" }
  end
  amount = math.floor(amount)
  local limit = collateral.limit(terminal, w)
  if amount <= 0 or amount > limit then
    return false, { "cm.collateral-too-big", credits.text(limit) }
  end
  if w.frozen then
    return false, { "cm.bank-frozen" }
  end
  local id = storage.cm.next_id.collateral or 1
  storage.cm.next_id.collateral = id + 1
  loans(w)[id] = { id = id, unit = unit, principal = amount, owed = amount }
  terminal.pledged = id
  wallet.credit(w, amount)
  return true, nil
end

---@param l cm.CollateralLoan
local function release(w, l)
  loans(w)[l.id] = nil
  local terminal = terminals.get(l.unit)
  if terminal and terminal.pledged == l.id then
    terminal.pledged = nil
  end
end

-- Pays toward a loan from cash; returns what was paid. Paying it off releases the stock.
---@param id integer
---@return integer
function collateral.repay(w, id)
  local l = loans(w)[id]
  if not l then
    return 0
  end
  local paid = math.max(0, math.min(math.ceil(l.owed), math.floor(w.balance)))
  w.balance = w.balance - paid
  l.owed = l.owed - paid
  if l.owed < 1 then
    release(w, l)
  end
  return paid
end

-- Sells the pledged stock at market and puts the proceeds toward the loan; any shortfall comes out
-- of the balance, into the credit line if need be.
---@param l cm.CollateralLoan
local function liquidate(w, l)
  local terminal = terminals.get(l.unit)
  terminal = terminal and terminal.entity.valid and terminal or nil
  if terminal then
    terminal.pledged = nil
    local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
    for _, content in pairs(inventory.get_contents()) do
      exports.sell_once(terminal, content.name, content.quality, true)
    end
  end
  w.balance = w.balance - math.ceil(l.owed)
  release(w, l)
end

-- Once a second: interest at half the credit line rate, and margin calls.
function collateral.tick()
  local minutes = settings.global["cm-margin-minutes"].value --[[@as number]]
  for _, w in pairs(storage.cm.wallets) do
    local force = wallet.force(w)
    for _, l in pairs(loans(w)) do
      l.owed = l.owed * (1 + bank.rate(w) / 2 / 100 / SECONDS_PER_HOUR)
      local value = collateral.value(terminals.get(l.unit), w)
      local over = l.owed > value * margin_limit()
      if over and not l.call then
        l.call = game.tick + math.floor(minutes * 3600)
        if force then
          force.print({
            "cm.margin-call",
            credits.text(math.ceil(l.owed)),
            credits.text(value),
            minutes,
          })
        end
      elseif not over and l.call then
        l.call = nil
      elseif over and l.call and game.tick >= l.call then
        if force then
          force.print({ "cm.margin-liquidated", credits.text(math.ceil(l.owed)) })
        end
        liquidate(w, l)
      end
    end
  end
end

return collateral

-- The starter loan has no schedule: interest compounds on whatever is owed until it is repaid in
-- full, and the team chooses how to repay, by paying directly and/or by sending a share of every
-- sale to the loan.
local bank = require("scripts.bank")
local wallet = require("scripts.wallet")

local loan = {}

local SECONDS_PER_HOUR = 3600

---@class cm.Loan
---@field principal integer
---@field balance number

local function setting(name)
  return settings.global[name].value --[[@as number]]
end

---@return integer
function loan.starter_amount()
  return setting("cm-starter-loan") --[[@as integer]]
end

function loan.hourly_rate()
  return setting("cm-loan-interest")
end

---@return cm.Loan?
function loan.active(w)
  local _, l = next(w.loans)
  if l then
    -- Phase 1 saves stored what was owed as `remaining`.
    l.balance = l.balance or l.remaining
  end
  return l
end

---@return integer
function loan.owed(w)
  local l = loan.active(w)
  return l and math.ceil(l.balance) or 0
end

---@return integer?
function loan.take_starter(w)
  if w.starter_loan_taken then
    return nil
  end
  local principal = loan.starter_amount()
  local id = storage.cm.next_id.loan
  storage.cm.next_id.loan = id + 1
  w.loans[id] = { principal = principal, balance = principal }
  w.starter_loan_taken = true
  w.autopay = w.autopay or 0
  wallet.credit(w, principal)
  return principal
end

local function close_if_repaid(w)
  for id, l in pairs(w.loans) do
    if (l.balance or l.remaining) < 0.5 then
      w.loans[id] = nil
      local force = wallet.force(w)
      if force then
        force.print({ "cm.loan-repaid" })
      end
    end
  end
end

-- Called once a second; compounds so that a full hour applies exactly the hourly rate.
function loan.accrue()
  local factor = (1 + loan.hourly_rate() / 100) ^ (1 / SECONDS_PER_HOUR)
  for _, w in pairs(storage.cm.wallets) do
    local l = loan.active(w)
    if l then
      l.balance = l.balance * factor
    end
  end
end

-- Pays up to `amount` from the balance; returns what was actually paid.
---@param amount number
---@return integer
function loan.repay(w, amount)
  local l = loan.active(w)
  if not l then
    return 0
  end
  local paid = math.max(0, math.min(math.floor(amount), math.ceil(l.balance), w.balance))
  if paid > 0 then
    w.balance = w.balance - paid
    l.balance = l.balance - paid
    close_if_repaid(w)
  end
  return paid
end

-- Sends the team's chosen share of sale proceeds to the loan; returns what is left to credit.
---@param amount number
---@return number
function loan.autopay(w, amount)
  -- Overdue term-loan installments are garnished first (BANK-05).
  amount = bank.garnish(w, amount)
  local l = loan.active(w)
  local share = w.autopay or 0
  if not l or share <= 0 or amount <= 0 then
    return amount
  end
  local take = math.min(math.ceil(l.balance), math.floor(amount * share / 100))
  l.balance = l.balance - take
  close_if_repaid(w)
  return amount - take
end

---@param percent number?
function loan.set_autopay(w, percent)
  w.autopay = math.max(0, math.min(100, math.floor(percent or 0)))
end

return loan

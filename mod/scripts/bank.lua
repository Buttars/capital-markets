-- BANK-01..07: credit score, credit line and term loans. The starter loan (scripts/loan.lua) is
-- separate and open-ended by design. Nothing here ever seizes entities or items (BANK-07); unpaid
-- debt is collected from sales and blocks spending instead.
local overrides = require("shared.overrides")
local wallet = require("scripts.wallet")

local bank = {}

local SECONDS_PER_HOUR = 3600

---@class cm.Credit
---@field on_time integer installments paid on time
---@field missed integer installments missed, ever
---@field contracts_done integer
---@field contracts_failed integer
---@field interest_carry number credit-line interest below one whole credit

---@class cm.TermLoan
---@field id integer
---@field principal integer
---@field remaining integer
---@field installment integer
---@field interval integer ticks between installments
---@field next_due integer
---@field overdue integer installments due but unpaid, in credits

---@return cm.Credit
function bank.credit(w)
  w.credit = w.credit
    or { on_time = 0, missed = 0, contracts_done = 0, contracts_failed = 0, interest_carry = 0 }
  return w.credit
end

---@return table<integer, cm.TermLoan>
local function term_loans(w)
  w.term_loans = w.term_loans or {}
  return w.term_loans
end

-- BANK-01: repayment history, net worth and contract reliability, on a 0-100 scale.
---@return integer
function bank.score(w)
  local tune, credit = overrides.bank, bank.credit(w)
  ---@type number
  local score = tune.score_start
    + math.min(tune.on_time_max, credit.on_time * tune.on_time)
    + credit.missed * tune.missed
    + math.min(tune.contract_done_max, credit.contracts_done * tune.contract_done)
    + credit.contracts_failed * tune.contract_failed
  -- Net worth on a log scale: 1,000 credits is worth nothing extra, 1,000,000 the full amount.
  local worth = math.max(1, w.balance)
  score = score + math.max(0, math.min(1, (math.log(worth, 10) - 3) / 3)) * tune.worth_points
  return math.max(0, math.min(100, math.floor(score + 0.5)))
end

-- BANK-02: the credit limit and the hourly interest rate both follow the score.
---@return integer
function bank.limit(w)
  local tune = overrides.bank
  return math.max(0, bank.score(w) - tune.score_floor) * tune.credit_per_point
end

-- Percent per hour: the base rate at a score of 50, half again more at 0, half less at 100.
---@return number
function bank.rate(w)
  local base = settings.global["cm-base-interest"].value --[[@as number]]
  return base * (1.5 - bank.score(w) / 100)
end

-- What the credit line has lent right now.
---@return integer
function bank.drawn(w)
  return math.max(0, -w.balance)
end

---@return integer
function bank.term_loan_max(w)
  return bank.limit(w) * overrides.bank.term_loan_multiple
end

---@return integer overdue credits across all term loans
local function overdue(w)
  local total = 0
  for _, l in pairs(term_loans(w)) do
    total = total + l.overdue
  end
  return total
end

---@return integer missed installments still unpaid
local function outstanding_misses(w)
  local count = 0
  for _, l in pairs(term_loans(w)) do
    if l.overdue > 0 then
      count = count + math.ceil(l.overdue / l.installment)
    end
  end
  return count
end

---@return cm.TermLoan[]
function bank.loans(w)
  local list = {}
  for _, l in pairs(term_loans(w)) do
    table.insert(list, l)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- BANK-04: a lump sum now, repaid in equal installments including interest at today's rate.
---@param amount integer
---@return boolean ok
---@return LocalisedString? refusal
function bank.take_loan(w, amount)
  amount = math.floor(amount)
  if amount <= 0 or amount > bank.term_loan_max(w) then
    return false, { "cm.term-loan-too-big", bank.term_loan_max(w) }
  end
  if w.frozen then
    return false, { "cm.bank-frozen" }
  end
  local count = settings.global["cm-term-loan-installments"].value --[[@as integer]]
  local minutes = settings.global["cm-term-loan-interval"].value --[[@as integer]]
  -- Interest for the loan's whole life, at the rate for its average outstanding balance.
  local hours = count * minutes / 60
  local total = math.ceil(amount * (1 + bank.rate(w) / 100 * hours / 2))
  local id = storage.cm.next_id.loan or 1
  storage.cm.next_id.loan = id + 1
  term_loans(w)[id] = {
    id = id,
    principal = amount,
    remaining = total,
    installment = math.ceil(total / count),
    interval = minutes * 3600,
    next_due = game.tick + minutes * 3600,
    overdue = 0,
  }
  wallet.credit(w, amount)
  return true, nil
end

-- BANK-05: while an installment is overdue, this share of every sale goes to it.
---@param amount number
---@return number left after garnishing
function bank.garnish(w, amount)
  local rate = settings.global["cm-garnish-rate"].value / 100 --[[@as number]]
  for id, l in pairs(term_loans(w)) do
    if l.overdue > 0 and amount > 0 then
      local take = math.min(l.overdue, math.floor(amount * rate))
      l.overdue = l.overdue - take
      l.remaining = l.remaining - take
      amount = amount - take
      if l.remaining <= 0 then
        term_loans(w)[id] = nil
      end
    end
  end
  return amount
end

-- Pays toward overdue installments from the balance, on request.
---@return integer paid
function bank.pay_overdue(w)
  local paid = 0
  for id, l in pairs(term_loans(w)) do
    local take = math.max(0, math.min(l.overdue, w.balance))
    if take > 0 then
      w.balance = w.balance - take
      l.overdue = l.overdue - take
      l.remaining = l.remaining - take
      paid = paid + take
      if l.remaining <= 0 then
        term_loans(w)[id] = nil
      end
    end
  end
  return paid
end

---@param force LuaForce?
---@param l cm.TermLoan
local function collect(w, force, l)
  local due = math.min(l.installment, l.remaining - l.overdue)
  if due > 0 then
    if w.balance >= due then
      w.balance = w.balance - due
      l.remaining = l.remaining - due
      bank.credit(w).on_time = bank.credit(w).on_time + 1
    else
      l.overdue = l.overdue + due
      bank.credit(w).missed = bank.credit(w).missed + 1
      if force then
        local rate = settings.global["cm-garnish-rate"].value --[[@as integer]]
        force.print({ "cm.term-loan-missed", due, rate })
      end
    end
  end
  l.next_due = l.next_due + l.interval
end

-- Once a second: installments, credit-line interest, and the cached limit and freeze that
-- wallet.spendable reads.
function bank.tick()
  for _, w in pairs(storage.cm.wallets) do
    local force = wallet.force(w)
    for id, l in pairs(term_loans(w)) do
      if game.tick >= l.next_due then
        collect(w, force, l)
      end
      if l.remaining <= 0 then
        term_loans(w)[id] = nil
      end
    end

    local drawn = bank.drawn(w)
    if drawn > 0 then
      local credit = bank.credit(w)
      local interest = drawn * bank.rate(w) / 100 / SECONDS_PER_HOUR + credit.interest_carry
      local whole = math.floor(interest)
      credit.interest_carry = interest - whole
      w.balance = w.balance - whole
    end

    w.credit_limit = bank.limit(w)
    -- BANK-06: repeated defaults freeze spending until they're paid off.
    w.frozen = outstanding_misses(w) >= overrides.bank.freeze_after or nil
    w.overdue = overdue(w)
  end
end

return bank

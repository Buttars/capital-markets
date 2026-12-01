local credits = require("scripts.credits")
local wallet = require("scripts.wallet")

local loan = {}

local function setting(name)
  return settings.global[name].value
end

function loan.starter_terms()
  local principal = setting("cm-starter-loan")
  local total = principal + math.floor(principal * setting("cm-starter-loan-interest") / 100)
  local count = setting("cm-starter-loan-installments")
  return {
    principal = principal,
    total = total,
    count = count,
    installment = math.ceil(total / count),
    interval_minutes = setting("cm-starter-loan-interval"),
  }
end

function loan.take_starter(w)
  if w.starter_loan_taken then
    return nil
  end
  local terms = loan.starter_terms()
  local interval = terms.interval_minutes * 60 * 60
  local id = storage.cm.next_id.loan
  storage.cm.next_id.loan = id + 1
  w.loans[id] = {
    principal = terms.principal,
    remaining = terms.total,
    installment = terms.installment,
    interval = interval,
    next_due_tick = game.tick + interval,
    overdue = 0,
    missed = 0,
  }
  w.starter_loan_taken = true
  wallet.credit(w, terms.principal)
  return terms.principal
end

local function close_if_repaid(w, id, l)
  if l.remaining <= 0 then
    w.loans[id] = nil
    wallet.force(w).print({ "cm.loan-repaid" })
  end
end

function loan.process_due()
  for _, w in pairs(storage.cm.wallets) do
    for id, l in pairs(w.loans) do
      if game.tick >= l.next_due_tick then
        local installment = math.min(l.installment, l.remaining - l.overdue)
        if installment > 0 or l.overdue > 0 then
          local due = installment + l.overdue
          if wallet.debit(w, due) then
            l.remaining = l.remaining - due
            l.overdue = 0
          elseif installment > 0 then
            l.overdue = l.overdue + installment
            l.missed = l.missed + 1
            wallet
              .force(w)
              .print({ "cm.loan-missed", credits.text(installment), setting("cm-garnish-rate") })
          end
        end
        l.next_due_tick = l.next_due_tick + l.interval
        close_if_repaid(w, id, l)
      end
    end
  end
end

-- Takes the garnished share of sale proceeds toward overdue installments; returns what is left.
function loan.garnish(w, amount)
  local rate = setting("cm-garnish-rate")
  for id, l in pairs(w.loans) do
    if l.overdue > 0 and amount > 0 then
      local take = math.min(l.overdue, math.floor(amount * rate / 100))
      l.overdue = l.overdue - take
      l.remaining = l.remaining - take
      amount = amount - take
      close_if_repaid(w, id, l)
    end
  end
  return amount
end

return loan

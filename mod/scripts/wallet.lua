local wallet = {}

function wallet.is_team(force)
  return force.name ~= "enemy" and force.name ~= "neutral"
end

function wallet.id(force)
  return "force:" .. force.name
end

function wallet.get(force)
  local id = wallet.id(force)
  local w = storage.cm.wallets[id]
  if not w then
    w = {
      force = force.name,
      balance = settings.global["cm-starting-balance"].value,
      owned = { knowledge = {}, recipes = {}, upgrades = {} },
      levels = {},
      loans = {},
      starter_loan_taken = false,
    }
    storage.cm.wallets[id] = w
  end
  return w
end

function wallet.force(w)
  return game.forces[w.force]
end

function wallet.credit(w, amount)
  w.balance = w.balance + amount
end

-- BANK-03: spending may draw on the credit line, taking the balance below zero down to the limit.
-- BANK-06: a wallet frozen for repeated defaults can't spend at all until it's current again.
-- scripts/bank.lua keeps `credit_limit` and `frozen` up to date.
---@return number
function wallet.spendable(w)
  if w.frozen then
    return 0
  end
  return w.balance + (w.credit_limit or 0)
end

function wallet.debit(w, amount)
  if amount > wallet.spendable(w) then
    return false
  end
  w.balance = w.balance - amount
  return true
end

-- Infinite upgrades are never owned; they can always be bought again.
function wallet.owns(w, entry)
  local owned = w.owned[entry.kind]
  return owned ~= nil and owned[entry.id] == true
end

return wallet

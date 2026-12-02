-- BANK-01..06 on a team of its own: the credit line lends past the balance up to the limit and
-- charges interest, a term loan pays out, missed installments lower the score and get garnished
-- from sales, and enough of them freeze spending.
local FORCE = "bank-test"

local function fail(message)
  log("CM-TEST FAIL bank: " .. message)
end

local function state()
  return remote.call("cm_debug", "bank_state", FORCE) or {}
end

local function balance()
  return remote.call("cm_debug", "balance", FORCE) or 0
end

local steps = {}

steps[130] = function()
  game.create_force(FORCE)
  remote.call("cm_debug", "set_balance", FORCE, 100000)
end

-- After a bank tick has cached the limit.
steps[190] = function()
  local start = state()
  storage.limit = start.limit
  storage.score = start.score
  if start.limit <= 0 then
    return fail("a fresh team with 100,000 should have some credit")
  end
  if remote.call("cm_debug", "spend", FORCE, 100000 + start.limit + 1) then
    fail("spending past balance plus credit limit should be refused")
  end
  if not remote.call("cm_debug", "spend", FORCE, 100000 + math.floor(start.limit / 2)) then
    fail("spending into the credit line should be allowed")
  end
  storage.drawn_balance = balance()
end

steps[310] = function()
  local now = state()
  log(
    ("CM-TEST bank: score %d, limit %d, balance %d after drawing, interest carry %.4f"):format(
      storage.score,
      storage.limit,
      storage.drawn_balance,
      now.carry
    )
  )
  if storage.drawn_balance >= 0 then
    fail("drawing on credit should take the balance below zero")
  end
  if now.carry <= 0 and balance() >= storage.drawn_balance then
    fail("drawn credit should accrue interest")
  end
  -- Clear the line, then borrow a term loan and miss an installment.
  remote.call("cm_debug", "set_balance", FORCE, 1000)
  storage.term_ok = remote.call("cm_debug", "take_term_loan", FORCE, 2000)
  remote.call("cm_debug", "set_balance", FORCE, 0)
  remote.call("cm_debug", "loans_due", FORCE)
end

steps[370] = function()
  local now = state()
  storage.after_miss = now
  if not storage.term_ok or now.loans ~= 1 then
    return fail("the term loan should have been granted")
  end
  if now.overdue <= 0 then
    fail("an unpaid installment should be overdue")
  end
  if now.score >= storage.score then
    fail("missing an installment should lower the credit score")
  end
  remote.call("cm_debug", "loans_due", FORCE)
end

steps[430] = function()
  remote.call("cm_debug", "loans_due", FORCE)
end

-- Three misses outstanding now; garnishing only after checking the freeze, since it pays them down.
steps[490] = function()
  local now = state()
  local left = remote.call("cm_debug", "sale_proceeds", FORCE, 1000) or 1000
  storage.garnished = 1000 - left
  log(
    ("CM-TEST bank: after a miss score %d overdue %d, garnished %d of a 1000 sale, frozen after three %s"):format(
      storage.after_miss.score,
      storage.after_miss.overdue,
      storage.garnished,
      tostring(now.frozen)
    )
  )
  if storage.garnished <= 0 then
    fail("sales should be garnished while an installment is overdue")
  end
  if not now.frozen then
    fail("three outstanding misses should freeze spending")
  end
  remote.call("cm_debug", "set_balance", FORCE, 50000)
  if remote.call("cm_debug", "spend", FORCE, 10) then
    fail("a frozen team should not be able to spend")
  end
  log("CM-TEST DONE bank")
end

for tick, step in pairs(steps) do
  script.on_nth_tick(tick, function(event)
    if event.tick == tick then
      step()
    end
  end)
end

-- SCI-01/03, MKT-11: selling science at an export terminal earns standing, and the higher tier it
-- reaches quotes better sale prices (a premium and lower fees) than a team without standing.
local SCIENCE = "standing-test"
local PACK = "automation-science-pack"

script.on_nth_tick(140, function(event)
  if event.tick ~= 140 then
    return
  end
  game.create_force(SCIENCE)
  local terminal = game.surfaces.nauvis.create_entity({
    name = "cm-export-terminal",
    position = { -30, 40 },
    force = SCIENCE,
    raise_built = true,
  })
  if not terminal then
    return fail("could not place the science export terminal")
  end
  remote.call("cm_debug", "export_rule", terminal.unit_number, PACK)
  terminal.insert({ name = PACK, count = 300 })
end)

script.on_nth_tick(260, function(event)
  if event.tick ~= 260 then
    return
  end
  local status = remote.call("cm_debug", "standing", SCIENCE) or {}
  local mine = remote.call("cm_debug", "sell_price", "iron-gear-wheel", SCIENCE) or 0
  local theirs = remote.call("cm_debug", "sell_price", "iron-gear-wheel", FORCE) or 0
  log(
    ("CM-TEST standing: %.1f after selling 300 red science, tier %d; gear sells for %d vs %d without standing"):format(
      status.value or 0,
      status.tier or 0,
      mine,
      theirs
    )
  )
  if (status.value or 0) < 299 then
    fail("selling 300 red science should earn about 300 standing")
  end
  if status.tier ~= 2 then
    fail("300 standing should reach the second customer tier")
  end
  if mine <= theirs then
    fail("a higher customer tier should get a better sale price")
  end
end)

-- CON-02..04: a delivered contract pays its reward and returns the deposit; a missed one forfeits
-- the deposit and counts against the team.
local CONTRACTS = "contract-test"

script.on_nth_tick(150, function(event)
  if event.tick ~= 150 then
    return
  end
  game.create_force(CONTRACTS)
  remote.call("cm_debug", "set_balance", CONTRACTS, 1000000)
  local kept = remote.call("cm_debug", "post_contract")
  local missed = remote.call("cm_debug", "post_contract")
  if not kept or not missed then
    return fail("no contract was posted")
  end
  local start = remote.call("cm_debug", "balance", CONTRACTS) or 0
  if not remote.call("cm_debug", "take_contract", CONTRACTS, kept.id) then
    return fail("could not take a contract")
  end
  remote.call("cm_debug", "take_contract", CONTRACTS, missed.id)
  storage.contract = { kept = kept, missed = missed, start = start }
  storage.contract.after_deposits = remote.call("cm_debug", "balance", CONTRACTS) or 0
  local terminal = game.surfaces.nauvis.create_entity({
    name = "cm-export-terminal",
    position = { -30, 50 },
    force = CONTRACTS,
    raise_built = true,
  })
  local item, quality = kept.item:match("^(.-)|(.+)$")
  if not terminal then
    return fail("could not place the contract export terminal")
  end
  terminal.insert({ name = item or kept.item, quality = quality or "normal", count = kept.quantity })
  remote.call("cm_debug", "expire_contract", missed.id)
end)

script.on_nth_tick(330, function(event)
  if event.tick ~= 330 or not storage.contract then
    return
  end
  local c = storage.contract
  local now = remote.call("cm_debug", "balance", CONTRACTS) or 0
  local record = remote.call("cm_debug", "credit_record", CONTRACTS) or {}
  local still_open = remote.call("cm_debug", "contract", c.kept.id)
  log(
    ("CM-TEST contracts: %d x %s for %d (deposit %d); deposits held %d; balance %d -> %d; done %d failed %d"):format(
      c.kept.quantity,
      c.kept.item,
      c.kept.reward,
      c.kept.deposit,
      c.start - c.after_deposits,
      c.after_deposits,
      now,
      record.done or -1,
      record.failed or -1
    )
  )
  if still_open then
    fail("the delivered contract should have completed")
  end
  if c.start - c.after_deposits ~= c.kept.deposit + c.missed.deposit then
    fail("taking contracts should hold their deposits")
  end
  if now - c.after_deposits ~= c.kept.reward + c.kept.deposit then
    fail("completion should pay the reward and return the deposit, and a miss return nothing")
  end
  if record.done ~= 1 or record.failed ~= 1 then
    fail("one contract should count as done and one as failed")
  end
end)

-- A contract delivered through a contract dock earns its bonus on top of the reward and deposit.
local DOCKED = "dock-test"

script.on_nth_tick(400, function(event)
  if event.tick ~= 400 then
    return
  end
  game.create_force(DOCKED)
  remote.call("cm_debug", "set_balance", DOCKED, 1000000)
  local contract = remote.call("cm_debug", "post_contract", "supply")
  if not contract or not remote.call("cm_debug", "take_contract", DOCKED, contract.id) then
    return fail("could not take a contract to dock")
  end
  local before = remote.call("cm_debug", "balance", DOCKED) or 0
  remote.call("cm_debug", "deliver_contract", DOCKED, contract.id, true)
  storage.docked = { contract = contract, before = before }
end)

script.on_nth_tick(470, function(event)
  if event.tick ~= 470 or not storage.docked then
    return
  end
  local c = storage.docked.contract
  local gained = (remote.call("cm_debug", "balance", DOCKED) or 0) - storage.docked.before
  local bonus = math.floor(c.reward * 0.1)
  log(
    ("CM-TEST docked contract: reward %d, deposit %d, bonus %d, paid %d"):format(
      c.reward,
      c.deposit,
      bonus,
      gained
    )
  )
  if gained ~= c.reward + c.deposit + bonus then
    fail("a docked contract should pay its reward, deposit and a 10% bonus")
  end
end)

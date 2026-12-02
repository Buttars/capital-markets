-- CON-01..05: an NPC contract board per market. A team takes a contract by putting down a deposit,
-- delivers through its export terminals on that market, and is paid the reward plus its deposit on
-- completion; a missed deadline forfeits the deposit and hurts its credit score.
local bank = require("scripts.bank")
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local markets = require("scripts.markets")
local overrides = require("shared.overrides")
local places = require("scripts.places")
local standing = require("scripts.standing")
local wallet = require("scripts.wallet")

local contracts = {}

---@class cm.Contract
---@field id integer
---@field market_id string
---@field kind "supply"|"bulk"|"interplanetary"
---@field origin? string for interplanetary contracts, the market the goods come from
---@field item string market key
---@field quantity integer
---@field delivered integer
---@field reward integer
---@field deposit integer
---@field duration integer ticks allowed once taken
---@field tier integer customer tier needed to take it
---@field expires integer tick an untaken contract leaves the board
---@field taker? string wallet id
---@field deadline? integer
---@field docked? integer units delivered through a contract dock
---@field warned? boolean the taker was told time is running out

---@class cm.ContractBoard
---@field list table<integer, cm.Contract>
---@field next_id integer
---@field next_post integer
---@field rng LuaRandomGenerator

---@return cm.ContractBoard
local function board()
  local current = storage.cm.contract_board
  if not current then
    current = { list = {}, next_id = 1, next_post = 0, rng = game.create_random_generator(7) }
    storage.cm.contract_board = current
  end
  return current
end

-- Items worth contracting for: those traded on a market, or the starter post's goods early on.
---@param market_id string
---@return string[]
local function candidates(market_id)
  local list = {}
  for _, key in pairs(markets.tracked_in(market_id)) do
    if (markets.normal_value(key) or 0) >= overrides.contracts.min_value then
      table.insert(list, key)
    end
  end
  if #list == 0 then
    for _, item in pairs(overrides.post_display) do
      if prototypes.item[item] then
        table.insert(list, markets.key(item, nil, market_id))
      end
    end
  end
  return list
end

-- CON-01/05: a supply or bulk contract, scaled up for the tier it requires.
---@param current cm.ContractBoard
---@param market_id string
---@param forced? "supply"|"bulk"|"interplanetary" for tests: the kind to post
---@return cm.Contract?
local function post(current, market_id, forced)
  local tune = overrides.contracts
  local rng = current.rng
  local items = candidates(market_id)
  if #items == 0 then
    return nil
  end
  local item = items[rng(#items)] --[[@as string]]
  local value = markets.normal_value(item) or 1
  ---@type "supply"|"bulk"|"interplanetary"
  local kind = rng() < tune.bulk_share and "bulk" or "supply"
  if forced == "supply" or forced == "bulk" then
    kind = forced --[[@as "supply"|"bulk"]]
  end
  -- Interplanetary: the same goods, wanted on another planet's market for a bigger premium.
  local origin
  local planets = {}
  for _, id in pairs(places.list()) do
    if id ~= places.GLOBAL and id ~= market_id then
      table.insert(planets, id)
    end
  end
  if
    #planets > 0
    and (forced == "interplanetary" or (not forced and rng() < tune.interplanetary_share))
  then
    kind = "interplanetary"
    origin = market_id
    market_id = planets[rng(#planets)] --[[@as string]]
    local name, quality = markets.split(item)
    item = markets.key(name, quality, market_id)
  end
  local spec = tune[kind]
  local tier = rng(1, #overrides.customer_tiers) --[[@as integer]]
  -- Aim for a contract worth a set budget at this tier, so cheap items come in big lots.
  local budget = spec.budget * spec.tier_scale ^ (tier - 1)
  -- Round cheap goods to tens; expensive ones (worth a big share of the budget) come singly.
  local units = budget / value
  local quantity = units >= 20 and math.floor(units / 10 + 0.5) * 10
    or math.max(1, math.floor(units))
  local reward = math.floor(quantity * value * spec.premium + 0.5)
  local minutes = rng(spec.min_minutes, spec.max_minutes) --[[@as integer]]
  ---@type cm.Contract
  local contract = {
    id = current.next_id,
    market_id = market_id,
    kind = kind,
    origin = origin,
    item = item,
    quantity = quantity,
    delivered = 0,
    reward = reward,
    deposit = math.ceil(reward * tune.deposit),
    duration = minutes * 3600,
    tier = tier,
    expires = game.tick + tune.board_minutes * 3600,
  }
  current.next_id = current.next_id + 1
  current.list[contract.id] = contract
  return contract
end

---@param market_id string
---@param wallet_id? string
---@return cm.Contract[] open contracts on offer
---@return cm.Contract[] mine those taken by `wallet_id`
function contracts.board(market_id, wallet_id)
  local open, mine = {}, {}
  for _, contract in pairs(board().list) do
    if contract.market_id == market_id then
      if not contract.taker then
        table.insert(open, contract)
      elseif contract.taker == wallet_id then
        table.insert(mine, contract)
      end
    end
  end
  local function by_id(a, b)
    return a.id < b.id
  end
  table.sort(open, by_id)
  table.sort(mine, by_id)
  return open, mine
end

-- CON-02: taking a contract holds its deposit until it completes or fails.
---@param id integer
---@return boolean ok
---@return LocalisedString? refusal
function contracts.take(w, wallet_id, id)
  local contract = board().list[id]
  if not contract or contract.taker then
    return false, { "cm.contract-gone" }
  end
  local tier = standing.tier(w, contract.market_id)
  if tier < contract.tier then
    return false, { "cm.contract-tier", contract.tier - 1 }
  end
  if not wallet.debit(w, contract.deposit) then
    return false, { "cm.cannot-afford" }
  end
  contract.taker = wallet_id
  contract.deadline = game.tick + contract.duration
  return true, nil
end

-- CON-03: items in a team's export terminal on the contract's market count toward it first.
-- Returns how many of `count` it took.
---@param wallet_id string
---@param market_id string
---@param key string
---@param count integer
---@param docked? boolean delivered through a contract dock, which earns a bonus
---@return integer
function contracts.deliver(wallet_id, market_id, key, count, docked)
  local taken = 0
  for _, contract in pairs(board().list) do
    if
      contract.taker == wallet_id
      and contract.market_id == market_id
      and contract.item == key
      and taken < count
    then
      local units = math.min(count - taken, contract.quantity - contract.delivered)
      contract.delivered = contract.delivered + units
      if docked then
        contract.docked = (contract.docked or 0) + units
      end
      taken = taken + units
    end
  end
  return taken
end

---@param contract cm.Contract
---@param done boolean
local function settle(contract, done)
  local w = contract.taker and storage.cm.wallets[contract.taker]
  board().list[contract.id] = nil
  if not w then
    return
  end
  local credit = bank.credit(w)
  local force = wallet.force(w)
  local icon = markets.icon(contract.item)
  if done then
    local bonus = math.floor(
      contract.reward
        * overrides.experimental.dock_bonus
        * (contract.docked or 0)
        / contract.quantity
    )
    wallet.credit(w, contract.reward + bonus + contract.deposit)
    credit.contracts_done = credit.contracts_done + 1
    if force then
      force.print({ "cm.contract-done", contract.quantity, icon, contract.reward })
    end
  else
    credit.contracts_failed = credit.contracts_failed + 1
    if force then
      force.print({ "cm.contract-failed", contract.quantity, icon, contract.deposit })
    end
  end
end

-- Once a second: settle finished and overdue contracts, drop stale offers, keep the board stocked.
---@param market_ids string[]
function contracts.tick(market_ids)
  local current = board()
  for _, contract in pairs(current.list) do
    if contract.taker then
      if contract.delivered >= contract.quantity then
        settle(contract, true)
      elseif game.tick >= (contract.deadline or 0) then
        settle(contract, false)
      elseif
        not contract.warned and (contract.deadline or 0) - game.tick <= contract.duration / 4
      then
        contract.warned = true
        local w = storage.cm.wallets[contract.taker]
        local force = w and wallet.force(w)
        if force then
          force.print({
            "cm.contract-warning",
            contract.quantity - contract.delivered,
            markets.icon(contract.item),
            places.label(contract.market_id),
            gui_util.duration((contract.deadline or 0) - game.tick),
          })
        end
      end
    elseif game.tick >= contract.expires then
      current.list[contract.id] = nil
    end
  end
  if game.tick < current.next_post then
    return
  end
  current.next_post = game.tick + overrides.contracts.post_seconds * 60
  for _, market_id in pairs(market_ids) do
    local open = contracts.board(market_id)
    if #open < overrides.contracts.board_size then
      post(current, market_id)
    end
  end
end

-- For tests: posts a contract on the board right away.
---@param market_id string
---@param kind? "supply"|"bulk"|"interplanetary"
---@return cm.Contract?
function contracts.post_now(market_id, kind)
  return post(board(), market_id, kind)
end

return contracts

-- CON-01..05: an NPC contract board per market. A team takes a contract by putting down a deposit,
-- delivers through its export terminals on that market, and is paid the reward plus its deposit on
-- completion; a missed deadline forfeits the deposit and hurts its credit score.
local bank = require("scripts.bank")
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local imports = require("scripts.imports")
local market = require("scripts.market")
local markets = require("scripts.markets")
local overrides = require("shared.overrides")
local npc = require("scripts.npc.init")
local places = require("scripts.places")
local standing = require("scripts.standing")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local contracts = {}

-- What a courier contract carries: a crate only Space Age defines, worthless outside the contract.
contracts.CARGO = "cm-sealed-cargo"

---@class cm.Contract
---@field id integer
---@field market_id string
---@field kind "supply"|"bulk"|"interplanetary"|"courier"|"forward-sell"|"forward-buy"
---@field price? integer for a forward, the locked price per unit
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
---@field house? integer the trading house that posted it
---@field npc_name? string the NPC factory whose shortage it fills
---@field reserved? string wallet id of the house's majority owner, who alone may take it until `reserved_until`
---@field reserved_until? integer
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
---@param forced? "supply"|"bulk"|"interplanetary"|"courier" for tests: the kind to post
---@param wanted? { key: string, units: number, factory: cm.NpcFactory } an NPC factory's shortage to post for
---@return cm.Contract?
local function post(current, market_id, forced, wanted)
  local tune = overrides.contracts
  local rng = current.rng
  if
    not wanted
    and prototypes.item[contracts.CARGO]
    and (forced == "courier" or (not forced and rng() < tune.courier_share))
  then
    local destinations = {}
    for _, id in pairs(places.list()) do
      if id ~= places.GLOBAL and id ~= market_id then
        table.insert(destinations, id)
      end
    end
    if #destinations > 0 then
      local spec = tune.courier
      local destination = destinations[rng(#destinations)] --[[@as string]]
      local minutes = rng(spec.min_minutes, spec.max_minutes) --[[@as integer]]
      ---@type cm.Contract
      local contract = {
        id = current.next_id,
        market_id = destination,
        kind = "courier",
        origin = market_id,
        item = markets.key(contracts.CARGO, nil, destination),
        quantity = rng(spec.min_units, spec.max_units) --[[@as integer]],
        delivered = 0,
        reward = math.floor(spec.value * spec.fee),
        deposit = spec.value,
        duration = minutes * 3600,
        tier = 1,
        expires = game.tick + tune.board_minutes * 3600,
      }
      current.next_id = current.next_id + 1
      current.list[contract.id] = contract
      return contract
    end
  end
  local item
  if wanted then
    item = wanted.key
  else
    local items = candidates(market_id)
    if #items == 0 then
      return nil
    end
    item = items[rng(#items)] --[[@as string]]
  end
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
    not wanted
    and #planets > 0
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
  -- A shortage contract asks for no more than the factory is short of.
  if wanted then
    local short = math.max(1, math.ceil(wanted.units))
    quantity = math.min(quantity, short >= 20 and math.ceil(short / 10) * 10 or short)
  end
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
    npc_name = wanted and wanted.factory.name or nil,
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
  if
    contract.reserved
    and contract.reserved ~= wallet_id
    and game.tick < (contract.reserved_until or 0)
  then
    return false, { "cm.contract-reserved" }
  end
  local tier = standing.tier(w, contract.market_id)
  if tier < contract.tier then
    return false, { "cm.contract-tier", contract.tier - 1 }
  end
  -- A courier picks up its sealed cargo at an import terminal on the origin market.
  local pickup
  if contract.kind == "courier" then
    for _, terminal in pairs(terminals.list_role(wallet_id, "receives")) do
      local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
      if
        terminal.market_id == contract.origin
        and inventory.can_insert({ name = contracts.CARGO, count = contract.quantity })
      then
        pickup = inventory
        break
      end
    end
    if not pickup then
      return false, { "cm.courier-need-terminal", places.label(contract.origin or places.HOME) }
    end
  end
  if not wallet.debit(w, contract.deposit) then
    return false, { "cm.cannot-afford" }
  end
  if pickup then
    pickup.insert({ name = contracts.CARGO, count = contract.quantity })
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
      and contract.kind ~= "forward-buy"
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

-- A forward at its deadline. A sell forward is paid the locked price for what was delivered and
-- settles the rest in cash at the gap between the locked and market price, so a team that sold
-- forward is covered against a fall. A buy forward ships the goods to an import terminal at the
-- locked price, or settles in cash without one. The margin deposit comes back either way, and a
-- loss can take the balance into the credit line.
---@param contract cm.Contract
local function settle_forward(contract)
  local taker = contract.taker
  local w = taker and storage.cm.wallets[taker]
  board().list[contract.id] = nil
  if not taker or not w then
    return
  end
  local price = contract.price or 0
  local now = (
    contract.kind == "forward-sell" and market.sell_price(contract.item, w)
    or market.buy_price(contract.item, w)
  ) or price
  local missing = contract.quantity - contract.delivered
  ---@type number
  local result
  if contract.kind == "forward-sell" then
    result = contract.delivered * price + missing * (price - now)
  else
    local destination
    for _, terminal in pairs(terminals.list_role(taker, "receives")) do
      if terminal.market_id == contract.market_id then
        destination = terminal
        break
      end
    end
    if destination then
      result = -contract.quantity * price
      imports.ship(
        taker,
        destination.entity.unit_number --[[@as integer]],
        contract.item,
        contract.quantity,
        contract.quantity * price
      )
    else
      result = contract.quantity * (now - price)
    end
  end
  w.balance = w.balance + contract.deposit + math.floor(result)
  local force = wallet.force(w)
  if force then
    force.print({
      "cm.forward-settled",
      contract.quantity,
      markets.icon(contract.item),
      credits.text(math.floor(result)),
    })
  end
end

-- Writes a forward for a team: sell or buy `quantity` of `key` at today's price, settling in
-- `minutes`, against a margin deposit.
---@param market_id string
---@param key string market key on that market
---@param side "sell"|"buy"
---@param quantity number
---@param minutes integer
---@return cm.Contract? contract
---@return LocalisedString? refusal
function contracts.write_forward(w, wallet_id, market_id, key, side, quantity, minutes)
  quantity = math.floor(quantity)
  if quantity <= 0 then
    return nil, { "cm.order-bad-quantity", imports.MAX_QUANTITY }
  end
  local price = side == "sell" and market.sell_price(key, w) or market.buy_price(key, w)
  if not price or price <= 0 then
    return nil, { "cm.order-not-for-sale" }
  end
  local margin = settings.global["cm-forward-margin"].value / 100 --[[@as number]]
  local deposit = math.ceil(quantity * price * margin)
  if not wallet.debit(w, deposit) then
    return nil, { "cm.cannot-afford" }
  end
  local current = board()
  ---@type cm.Contract
  local contract = {
    id = current.next_id,
    market_id = market_id,
    kind = side == "sell" and "forward-sell" or "forward-buy",
    item = key,
    quantity = quantity,
    delivered = 0,
    reward = quantity * price,
    price = price,
    deposit = deposit,
    duration = minutes * 3600,
    tier = 1,
    expires = game.tick,
    taker = wallet_id,
    deadline = game.tick + minutes * 3600,
  }
  current.next_id = current.next_id + 1
  current.list[contract.id] = contract
  return contract, nil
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
    local forward = contract.kind == "forward-sell" or contract.kind == "forward-buy"
    if forward then
      local delivered = contract.kind == "forward-sell" and contract.delivered >= contract.quantity
      if delivered or game.tick >= (contract.deadline or 0) then
        settle_forward(contract)
      end
    elseif contract.taker then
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
      -- NPC factories post what they're short of; with no shortages the board draws as before.
      local open_items = {}
      for _, contract in pairs(open) do
        open_items[contract.item] = true
      end
      local need
      for _, shortage in ipairs(npc.shortages(market_id)) do
        if not need and not open_items[shortage.key] then
          need = shortage
        end
      end
      post(current, market_id, nil, need)
    end
  end
end

-- For tests: posts a contract on the board right away.
---@param market_id string
---@param kind? "supply"|"bulk"|"interplanetary"|"courier"
---@param wanted? { key: string, units: number, factory: cm.NpcFactory }
---@return cm.Contract?
function contracts.post_now(market_id, kind, wanted)
  return post(board(), market_id, kind, wanted)
end

return contracts

-- Supply-chain ripples, boom-bust NPC producers and the war economy.

local function fail(message)
  log("CM-TEST FAIL economy: " .. message)
end

local function entry(key)
  return remote.call("cm_debug", "market_entry", key) or {}
end

-- Iron plates held at three times normal push gears up; full evolution on Nauvis raises ammo but not
-- iron plates.
script.on_init(function()
  remote.call("cm_debug", "set_setting", "cm-savings-rate", 0)
end)

script.on_nth_tick(60, function(event)
  local tick = event.tick
  if tick < 120 or tick > 1380 then
    return
  end
  if tick == 120 then
    remote.call(
      "cm_debug",
      "set_price",
      "global::iron-gear-wheel",
      entry("global::iron-gear-wheel").normal or 0
    )
    game.forces.enemy.set_evolution_factor(1, "nauvis")
    remote.call("cm_debug", "set_price", "firearm-magazine", entry("firearm-magazine").normal or 0)
  end
  local plate = entry("global::iron-plate")
  remote.call("cm_debug", "set_price", "global::iron-plate", (plate.normal or 0) * 3)
end)

script.on_nth_tick(1440, function(event)
  if event.tick ~= 1440 then
    return
  end
  local gear = entry("global::iron-gear-wheel")
  local ammo = entry("firearm-magazine")
  local plate = entry("global::iron-plate")
  log(
    ("CM-TEST ripples: gear push %.3f, equilibrium %.2f vs normal %.2f; plate pull %.3f"):format(
      gear.push or 0,
      gear.equilibrium or 0,
      gear.normal or 0,
      plate.pull or 0
    )
  )
  log(
    ("CM-TEST war economy: ammo equilibrium %.2f vs normal %.2f"):format(
      ammo.equilibrium or 0,
      ammo.normal or 0
    )
  )
  if (gear.push or 1) <= 1.01 then
    fail("expensive iron plates should push the gears' equilibrium up")
  end
  if (ammo.equilibrium or 0) <= (ammo.normal or 0) * 1.2 then
    fail("full evolution should raise the price of ammo")
  end
  log("CM-TEST DONE economy")
end)

-- Savings: cash earns interest. Bonds: a bond pays principal plus interest when it matures.
local SAVER = "savings-test"

script.on_nth_tick(200, function(event)
  if event.tick ~= 200 then
    return
  end
  game.create_force(SAVER)
  remote.call("cm_debug", "set_balance", SAVER, 1000000)
  if not remote.call("cm_debug", "buy_bond", SAVER, 100000, 30) then
    return fail("could not buy a bond")
  end
  storage.bond_start = remote.call("cm_debug", "balance", SAVER) or 0
end)

script.on_nth_tick(800, function(event)
  if event.tick ~= 800 or not storage.bond_start then
    return
  end
  storage.before_maturity = remote.call("cm_debug", "balance", SAVER) or 0
  remote.call("cm_debug", "mature_bonds", SAVER)
end)

script.on_nth_tick(900, function(event)
  if event.tick ~= 900 or not storage.before_maturity then
    return
  end
  local paid = (remote.call("cm_debug", "balance", SAVER) or 0) - storage.before_maturity
  log(("CM-TEST bonds: a 100,000 bond paid back %d at maturity"):format(paid))
  if paid <= 100000 then
    fail("a matured bond should pay back more than its principal")
  end
end)

-- Savings interest runs only in a window after the other test mods' exact balance checks.
script.on_nth_tick(1385, function(event)
  if event.tick ~= 1385 then
    return
  end
  remote.call("cm_debug", "set_setting", "cm-savings-rate", 50)
end)

script.on_nth_tick(1490, function(event)
  if event.tick ~= 1490 then
    return
  end
  local earned = remote.call("cm_debug", "savings_earned", SAVER) or 0
  log(("CM-TEST savings: %d interest earned at 50%% an hour"):format(earned))
  if earned <= 0 then
    fail("a positive balance should earn savings interest")
  end
end)

-- Collateral: borrow against a terminal's stock; when its price collapses, the margin call sells the
-- stock and closes the loan.
local PLEDGER = "collateral-test"
local PLEDGED = "small-electric-pole"

script.on_nth_tick(300, function(event)
  if event.tick ~= 300 then
    return
  end
  game.create_force(PLEDGER)
  local terminal = game.surfaces.nauvis.create_entity({
    name = "cm-export-terminal",
    position = { -60, 80 },
    force = PLEDGER,
    raise_built = true,
  })
  if not terminal then
    return fail("could not place the pledged terminal")
  end
  terminal.insert({ name = PLEDGED, count = 500 })
  storage.pledge = { terminal = terminal }
end)

script.on_nth_tick(360, function(event)
  if event.tick ~= 360 or not storage.pledge then
    return
  end
  local unit = storage.pledge.terminal.unit_number
  local limit = remote.call("cm_debug", "collateral_limit", PLEDGER, unit) or 0
  storage.pledge.limit = limit
  if
    limit <= 0
    or not remote.call("cm_debug", "collateral_borrow", PLEDGER, unit, math.floor(limit * 0.9))
  then
    return fail("could not borrow against a terminal's stock")
  end
  if remote.call("cm_debug", "collateral_borrow", PLEDGER, unit, 1) then
    fail("the same stock should not back two loans")
  end
end)

script.on_nth_tick(420, function(event)
  if event.tick ~= 420 or not storage.pledge then
    return
  end
  storage.pledge.held = storage.pledge.terminal.get_item_count(PLEDGED)
  remote.call("cm_debug", "set_setting", "cm-margin-minutes", 0)
  remote.call("cm_debug", "set_price", PLEDGED, 1)
end)

script.on_nth_tick(660, function(event)
  if event.tick ~= 660 or not storage.pledge then
    return
  end
  remote.call("cm_debug", "set_setting", "cm-margin-minutes", 5)
  local left = storage.pledge.terminal.get_item_count(PLEDGED)
  local open = remote.call("cm_debug", "collateral_loans", PLEDGER) or -1
  log(
    ("CM-TEST collateral: borrowed against stock worth up to %d; %d held while pledged; after the crash %d left, %d loans open"):format(
      storage.pledge.limit or 0,
      storage.pledge.held or 0,
      left,
      open
    )
  )
  if storage.pledge.held ~= 500 then
    fail("a pledged terminal should not sell its stock")
  end
  if open ~= 0 or left == 500 then
    fail("a margin call past its grace should sell the stock and close the loan")
  end
end)

-- Forwards: a sell forward pays out when the price falls below its locked price, and a buy forward
-- (with no import terminal, so settled in cash) pays out when the price rises above it.
local HEDGER = "forward-test"

script.on_nth_tick(700, function(event)
  if event.tick ~= 700 then
    return
  end
  game.create_force(HEDGER)
  remote.call("cm_debug", "set_balance", HEDGER, 1000000)
  local sell =
    remote.call("cm_debug", "write_forward", HEDGER, "medium-electric-pole", "sell", 100, 10)
  local buy = remote.call("cm_debug", "write_forward", HEDGER, "big-electric-pole", "buy", 100, 10)
  if not sell or not buy then
    return fail("could not write forwards")
  end
  storage.forwards = { sell = sell, buy = buy }
  remote.call("cm_debug", "set_price", "medium-electric-pole", 1)
  local big = entry("big-electric-pole")
  remote.call("cm_debug", "set_price", "big-electric-pole", (big.normal or 0) * 3)
end)

script.on_nth_tick(730, function(event)
  if event.tick ~= 730 or not storage.forwards then
    return
  end
  storage.forwards.before = remote.call("cm_debug", "balance", HEDGER) or 0
  remote.call("cm_debug", "expire_contract", storage.forwards.sell.id)
  remote.call("cm_debug", "expire_contract", storage.forwards.buy.id)
end)

script.on_nth_tick(830, function(event)
  if event.tick ~= 830 or not storage.forwards then
    return
  end
  local f = storage.forwards
  local gained = (remote.call("cm_debug", "balance", HEDGER) or 0) - f.before
  local deposits = f.sell.deposit + f.buy.deposit
  log(
    ("CM-TEST forwards: sold forward at %d, bought forward at %d; settling returned %d on %d of deposits"):format(
      f.sell.price,
      f.buy.price,
      gained,
      deposits
    )
  )
  if gained <= deposits then
    fail("forwards should pay out when the price moves in the hedger's favor")
  end
end)

-- Shorts: one is covered by delivering the item to an export terminal; another is bought back by a
-- margin call after its price spikes.
local SHORTER = "short-test"

script.on_nth_tick(900, function(event)
  if event.tick ~= 900 then
    return
  end
  game.create_force(SHORTER)
  remote.call("cm_debug", "set_balance", SHORTER, 1000000)
  local covered = remote.call("cm_debug", "sell_short", SHORTER, "small-lamp", 50)
  local spiked = remote.call("cm_debug", "sell_short", SHORTER, "rail-signal", 100)
  if not covered or not spiked then
    return fail("could not sell short")
  end
  local terminal = game.surfaces.nauvis.create_entity({
    name = "cm-export-terminal",
    position = { -60, 90 },
    force = SHORTER,
    raise_built = true,
  })
  if not terminal then
    return fail("could not place the covering terminal")
  end
  terminal.insert({ name = "small-lamp", count = 50 })
  storage.short_terminal = terminal
  remote.call("cm_debug", "set_setting", "cm-margin-minutes", 0)
  local signal = entry("rail-signal")
  remote.call("cm_debug", "set_price", "rail-signal", (signal.normal or 0) * 5)
end)

script.on_nth_tick(1080, function(event)
  if event.tick ~= 1080 or not storage.short_terminal then
    return
  end
  remote.call("cm_debug", "set_setting", "cm-margin-minutes", 5)
  local open = remote.call("cm_debug", "shorts_open", SHORTER) or -1
  local lamps = storage.short_terminal.get_item_count("small-lamp")
  log(
    ("CM-TEST shorts: %d open after one was covered by delivery (%d lamps left) and one bought in"):format(
      open,
      lamps
    )
  )
  if lamps ~= 0 then
    fail("delivering the item should cover a short")
  end
  if open ~= 0 then
    fail("a short past its margin call should be bought back")
  end
end)

-- Manipulation: a flood lowers the equilibrium, the cooldown refuses a second move, and with the
-- cooldown lifted an embargo blocks imports.
local MOVER = "manipulation-test"

script.on_nth_tick(1100, function(event)
  if event.tick ~= 1100 then
    return
  end
  game.create_force(MOVER)
  remote.call("cm_debug", "set_balance", MOVER, 100000000)
  local flooded = remote.call("cm_debug", "manipulate", MOVER, "global::pipe", "flood")
  local again = remote.call("cm_debug", "manipulate", MOVER, "global::pipe", "corner")
  remote.call("cm_debug", "set_setting", "cm-manipulation-cooldown", 0)
  local embargo = remote.call("cm_debug", "manipulate", MOVER, "global::steel-chest", "embargo")
  remote.call("cm_debug", "set_setting", "cm-manipulation-cooldown", 15)
  local pipe = entry("global::pipe")
  local blocked = remote.call("cm_debug", "embargoed", "global::steel-chest")
  log(
    ("CM-TEST manipulation: flood %s (equilibrium %.2f vs normal %.2f), second move %s, embargo %s, imports blocked %s"):format(
      tostring(flooded),
      pipe.equilibrium or 0,
      pipe.normal or 0,
      tostring(again),
      tostring(embargo),
      tostring(blocked)
    )
  )
  if not flooded or (pipe.equilibrium or 0) >= (pipe.normal or 0) then
    fail("a flood should lower the equilibrium")
  end
  if again then
    fail("a second move inside the cooldown should be refused")
  end
  if not embargo or not blocked then
    fail("an embargo should block imports")
  end
end)

-- Auctions: a team's bid wins a lot nobody else wants, and the lot ships to its import terminal.
local BIDDER = "auction-test"

script.on_nth_tick(1160, function(event)
  if event.tick ~= 1160 then
    return
  end
  game.create_force(BIDDER)
  remote.call("cm_debug", "set_balance", BIDDER, 10000000)
  local terminal = game.surfaces.nauvis.create_entity({
    name = "cm-import-terminal",
    position = { -60, 100 },
    force = BIDDER,
    raise_built = true,
  })
  local id = remote.call("cm_debug", "post_auction", { "solar-panel" })
  if not terminal or not id then
    return fail("could not set up an auction")
  end
  if not remote.call("cm_debug", "auction_bid", BIDDER, id) then
    return fail("could not bid at auction")
  end
  if remote.call("cm_debug", "auction_bid", BIDDER, id) then
    fail("a team already in the lead should not outbid itself")
  end
  remote.call("cm_debug", "end_auction", id)
  storage.auction_terminal = terminal
end)

script.on_nth_tick(1350, function(event)
  if event.tick ~= 1350 or not storage.auction_terminal then
    return
  end
  local coming = remote.call("cm_debug", "pending_units", storage.auction_terminal.unit_number) or 0
  log(
    ("CM-TEST auctions: %d units won at auction on their way to the import terminal"):format(coming)
  )
  if coming <= 0 then
    fail("a won lot should ship to the winner's import terminal")
  end
end)

-- Trading houses: the hoarder buys a crashed item, the industrialist manufactures something, a team
-- that buys most of a house's shares collects its dividend and gets first pick of its contracts.
local INVESTOR = "house-test"
local RIVAL = "house-rival"
local HOARDER, INDUSTRIALIST = 2, 3

script.on_nth_tick(1220, function(event)
  if event.tick ~= 1220 then
    return
  end
  game.create_force(INVESTOR)
  game.create_force(RIVAL)
  remote.call("cm_debug", "set_balance", INVESTOR, 100000000)
  remote.call("cm_debug", "set_balance", RIVAL, 100000000)
  local crashed = "global::copper-cable"
  local normal = entry(crashed).normal or 0
  remote.call("cm_debug", "set_price", crashed, normal * 0.3)
  remote.call("cm_debug", "house_act", HOARDER)
  remote.call("cm_debug", "house_act", INDUSTRIALIST)
  local hoarder = remote.call("cm_debug", "house_info", HOARDER) or {}
  local industrialist = remote.call("cm_debug", "house_info", INDUSTRIALIST) or {}
  local held = 0
  for _, count in pairs(hoarder.holdings or {}) do
    held = held + count
  end

  if not remote.call("cm_debug", "buy_house_shares", INVESTOR, INDUSTRIALIST, 600) then
    return fail("could not buy house shares")
  end
  local before = remote.call("cm_debug", "balance", INVESTOR) or 0
  remote.call("cm_debug", "house_dividend", INDUSTRIALIST, 1000000)
  local dividend = (remote.call("cm_debug", "balance", INVESTOR) or 0) - before
  local contract = remote.call("cm_debug", "house_contract", INDUSTRIALIST)
  local rival_took = contract and remote.call("cm_debug", "take_contract", RIVAL, contract)
  local owner_took = contract and remote.call("cm_debug", "take_contract", INVESTOR, contract)
  log(
    ("CM-TEST houses: hoarder holds %d units, industrialist made %s, dividend on 600 shares %d, rival took %s, owner took %s"):format(
      held,
      tostring(industrialist.last_product),
      dividend,
      tostring(rival_took),
      tostring(owner_took)
    )
  )
  if held <= 0 then
    fail("the hoarder should buy a crashed item")
  end
  if not industrialist.last_product then
    fail("the industrialist should manufacture something")
  end
  if dividend <= 0 then
    fail("a house's profit should pay its shareholders a dividend")
  end
  if rival_took or not owner_took then
    fail("a house's majority owner should get first pick of its contracts")
  end
end)

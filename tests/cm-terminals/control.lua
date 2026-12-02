-- The junker pays for junk (only scrap with Space Age) and the fluid terminal sells and buys by
-- rule. Runs on its own force so its money doesn't disturb other test mods.
local FORCE = "terminals-test"

local function fail(message)
  log("CM-TEST FAIL terminals: " .. message)
end

local function balance()
  return remote.call("cm_debug", "balance", FORCE) or 0
end

local function place(name, position)
  local entity = game.surfaces.nauvis.create_entity({
    name = name,
    position = position,
    force = FORCE,
    raise_built = true,
  })
  if not entity then
    fail("could not place " .. name)
  end
  return entity
end

script.on_nth_tick(180, function(event)
  if event.tick ~= 180 then
    return
  end
  game.create_force(FORCE)
  local surface = game.surfaces.nauvis
  surface.request_to_generate_chunks({ 60, -60 }, 2)
  surface.force_generate_chunk_requests()
  for _, entity in pairs(surface.find_entities_filtered({ area = { { 40, -80 }, { 80, -40 } } })) do
    entity.destroy()
  end
  local tiles = {}
  for x = 40, 79 do
    for y = -80, -41 do
      table.insert(tiles, { name = "refined-concrete", position = { x, y } })
    end
  end
  surface.set_tiles(tiles)
  remote.call("cm_debug", "set_balance", FORCE, 100000)

  storage.space_age = script.active_mods["space-age"] ~= nil
  local junker = place("cm-junker", { 50, -70 })
  local import = place("cm-import-terminal", { 50, -60 })
  local seller = place("cm-fluid-terminal", { 60, -70 })
  local buyer = place("cm-fluid-terminal", { 70, -70 })
  if not import then
    return
  end
  if not junker or not seller or not buyer then
    return
  end
  junker.insert({ name = "iron-gear-wheel", count = 50 })
  if storage.space_age then
    -- Scrap is mined on Fulgora, so selling it needs its extraction knowledge like any resource.
    remote.call("cm_debug", "buy", FORCE, "cm-knowledge-extract-scrap")
    junker.insert({ name = "scrap", count = 50 })
  end
  seller.insert_fluid({ name = "petroleum-gas", amount = 20000 })
  remote.call("cm_debug", "fluid_rule", seller.unit_number, "sell", "petroleum-gas", 5000)
  remote.call("cm_debug", "fluid_rule", buyer.unit_number, "buy", "water", 10000)
  storage.junker, storage.seller, storage.buyer = junker, seller, buyer
  storage.start = balance()

  -- Limit orders: a generous limit fills at once, a lowball one waits with its escrow held.
  local before = balance()
  storage.import = import
  storage.generous =
    remote.call("cm_debug", "limit_order", FORCE, "iron-gear-wheel", 20, 1000, import.unit_number)
  storage.lowball =
    remote.call("cm_debug", "limit_order", FORCE, "copper-cable", 10, 1, import.unit_number)
  storage.escrow_taken = before - balance()
  storage.start = balance()
end)

script.on_nth_tick(1080, function(event)
  if event.tick ~= 1080 then
    return
  end
  local junker, seller, buyer = storage.junker, storage.seller, storage.buyer
  if not (junker and seller and buyer) then
    return fail("setup did not complete")
  end
  local gears = junker.get_item_count("iron-gear-wheel")
  local scrap = storage.space_age and junker.get_item_count("scrap") or 0
  local gas = math.floor(seller.get_fluid_count("petroleum-gas"))
  local water = math.floor(buyer.get_fluid_count("water"))
  log(
    ("CM-TEST terminals: junker gears %d scrap %d, seller gas %d, buyer water %d, balance %d -> %d"):format(
      gears,
      scrap,
      gas,
      water,
      storage.start,
      balance()
    )
  )
  if storage.space_age then
    if gears ~= 50 then
      fail("with Space Age the junker should refuse gears")
    end
    if scrap ~= 0 then
      fail("the junker should take scrap")
    end
  elseif gears ~= 0 then
    fail("the junker should take gears in the base game")
  end
  if gas ~= 5000 then
    fail("the fluid terminal should sell down to its level")
  end
  if water < 9999 then
    fail("the fluid terminal should buy up to its level")
  end
  local generous = remote.call("cm_debug", "order", storage.generous)
  local lowball = remote.call("cm_debug", "order", storage.lowball)
  local gears = storage.import.get_item_count("iron-gear-wheel")
  log(
    ("CM-TEST limit orders: escrow %d, generous %s, lowball filled %s escrow %s, gears delivered %d"):format(
      storage.escrow_taken,
      generous and "open" or "closed",
      lowball and lowball.filled or "?",
      lowball and lowball.escrow or "?",
      gears
    )
  )
  if storage.escrow_taken ~= 20 * 1000 + 10 then
    fail("placing limit orders should hold limit x quantity")
  end
  if generous then
    fail("a limit far above the price should fill and close")
  end
  if not lowball or lowball.filled ~= 0 or lowball.escrow ~= 10 then
    fail("a limit far below the price should wait with its escrow held")
  end
  if gears ~= 20 then
    fail("the filled limit order should deliver to the import terminal")
  end
  log("CM-TEST DONE terminals")
end)

-- MKT-05: with the quality mod, a rare stack sold at the starter post trades on its own market at a
-- higher normal price, and leaves the normal-quality market alone.
script.on_nth_tick(240, function(event)
  if event.tick ~= 240 or not script.active_mods["quality"] then
    return
  end
  local post =
    game.surfaces.nauvis.find_entities_filtered({ name = "cm-starter-post", force = FORCE })[1]
  if not post then
    return fail("no starter post for " .. FORCE)
  end
  storage.normal_before = remote.call("cm_debug", "quality_price", "stone", "normal") or 0
  storage.rare_before = remote.call("cm_debug", "quality_price", "stone", "rare") or 0
  storage.ratio = (remote.call("cm_debug", "normal_value", "stone", "rare") or 0)
    / (remote.call("cm_debug", "normal_value", "stone", "normal") or 1)
  post.insert({ name = "stone", count = 200, quality = "rare" })
  storage.post = post
end)

script.on_nth_tick(420, function(event)
  if event.tick ~= 420 or not storage.post then
    return
  end
  local normal = remote.call("cm_debug", "quality_price", "stone", "normal") or 0
  local rare = remote.call("cm_debug", "quality_price", "stone", "rare") or 0
  local left = storage.post.get_item_count({ name = "stone", quality = "rare" })
  log(
    ("CM-TEST quality: rare/normal value x%.1f, rare stone %.2f -> %.2f, normal %.2f -> %.2f, %d left"):format(
      storage.ratio,
      storage.rare_before,
      rare,
      storage.normal_before,
      normal,
      left
    )
  )
  if math.abs(storage.ratio - 4) > 0.001 then
    fail("rare should be worth 4x normal at the default premium")
  end
  if left ~= 0 then
    fail("the starter post should buy rare stone")
  end
  if rare >= storage.rare_before then
    fail("selling rare stone should lower the rare price")
  end
  if math.abs(normal - storage.normal_before) > 0.01 then
    fail("selling rare stone should not move the normal price")
  end
end)

-- MKT-08/10: another team's resting buy order (limit between the market's bid and ask, so the
-- market won't fill it) is filled by this team's export terminal before the rest goes to market.
local BUYER = "terminals-buyer"

script.on_nth_tick(200, function(event)
  if event.tick ~= 200 then
    return
  end
  game.create_force(BUYER)
  remote.call("cm_debug", "set_balance", BUYER, 100000)
  local import = game.surfaces.nauvis.create_entity({
    name = "cm-import-terminal",
    position = { 70, -55 },
    force = BUYER,
    raise_built = true,
  })
  local seller = place("cm-export-terminal", { 60, -55 })
  if not import or not seller then
    return fail("could not place the matching terminals")
  end
  local price = remote.call("cm_debug", "price", "pipe") or 0
  storage.match_limit = math.floor(price * 1.02)
  storage.match_order = remote.call(
    "cm_debug",
    "limit_order",
    BUYER,
    "pipe",
    20,
    storage.match_limit,
    import.unit_number
  )
  remote.call("cm_debug", "export_rule", seller.unit_number, "pipe")
  storage.match_import, storage.match_seller = import, seller
end)

script.on_nth_tick(260, function(event)
  if event.tick ~= 260 or not storage.match_seller then
    return
  end
  storage.match_price = remote.call("cm_debug", "price", "pipe")
  storage.match_seller.insert({ name = "pipe", count = 30 })
end)

script.on_nth_tick(1140, function(event)
  if event.tick ~= 1140 or not storage.match_import then
    return
  end
  local order = remote.call("cm_debug", "order", storage.match_order)
  local delivered = storage.match_import.get_item_count("pipe")
  local left = storage.match_seller.get_item_count("pipe")
  log(
    ("CM-TEST matching: limit %d, order %s, %d pipes delivered to buyer, %d left at seller"):format(
      storage.match_limit or 0,
      order and "open" or "closed",
      delivered,
      left
    )
  )
  if order then
    fail("the resting buy order should have been filled by the other team's export")
  end
  -- A match trades at the limit, so the escrow is spent in full; a market fill would refund some.
  local spent = 100000 - (remote.call("cm_debug", "balance", BUYER) or 0)
  if spent ~= 20 * storage.match_limit then
    fail(
      ("the buyer paid %d, not the limit price %d: filled by the market, not the seller"):format(
        spent,
        20 * storage.match_limit
      )
    )
  end
  if delivered ~= 20 then
    fail("the matched pipes should ship to the buyer's import terminal")
  end
  if left ~= 0 then
    fail("the seller should sell the remainder to the market")
  end
end)

-- MKT-09 order-book model: NPCs only buy so much a minute, so a big hand sale at the starter post
-- is only partly taken. Terminals process on ticks divisible by 60, so this offers wood before the
-- 1140 pass and checks after it, once the other tests' trades are settled; it restores hybrid after.
script.on_nth_tick(1100, function(event)
  if event.tick ~= 1100 then
    return
  end
  remote.call("cm_debug", "set_pricing_model", "order-book")
  local post =
    game.surfaces.nauvis.find_entities_filtered({ name = "cm-starter-post", force = FORCE })[1]
  if not post then
    return fail("no starter post for the order-book check")
  end
  storage.depth = remote.call("cm_debug", "available", "wood", true) or 0
  post.insert({ name = "wood", count = 1000 })
  storage.book_post = post
end)

script.on_nth_tick(1170, function(event)
  if event.tick ~= 1170 or not storage.book_post then
    return
  end
  local left = storage.book_post.get_item_count("wood")
  local remaining = remote.call("cm_debug", "available", "wood", true) or -1
  log(
    ("CM-TEST order book: depth %d, 1000 wood offered, %d left, NPC demand left %d"):format(
      storage.depth,
      left,
      remaining
    )
  )
  if storage.depth <= 0 or storage.depth >= 1000 then
    fail("NPC depth should be positive and below the offer")
  end
  if left ~= 1000 - storage.depth then
    fail("the post should sell exactly the NPC depth and keep the rest")
  end
  if remaining ~= 0 then
    fail("NPC demand should be used up for the minute")
  end
  remote.call("cm_debug", "set_pricing_model", "hybrid")
end)

-- Phase 5: market combinators read account and prices, and turn wired signals into orders, with
-- changes waiting out the cooldown (5 s by default).
local function wire(from, to)
  from
    .get_wire_connector(defines.wire_connector_id.circuit_red, true)
    .connect_to(to.get_wire_connector(defines.wire_connector_id.circuit_red, true))
end

---@param combinator LuaEntity
---@param signals table<string, integer>
local function output(combinator, signals)
  local behavior = combinator.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior]]
  local section = (behavior.get_section(1) or behavior.add_section()) --[[@as LuaLogisticSection]]
  local filters = {}
  for name, count in pairs(signals) do
    local type = name == "cm-quantity" and "virtual" or "item"
    table.insert(filters, { value = { type = type, name = name, quality = "normal" }, min = count })
  end
  section.filters = filters
end

script.on_nth_tick(300, function(event)
  if event.tick ~= 300 or not storage.import then
    return
  end
  local account = place("cm-market-combinator", { 42, -48 })
  local quotes = place("cm-market-combinator", { 44, -48 })
  local control = place("cm-market-combinator", { 46, -48 })
  local export = place("cm-export-terminal", { 50, -50 })
  local source = game.surfaces.nauvis.create_entity({
    name = "constant-combinator",
    position = { 48, -48 },
    force = FORCE,
  })
  if not (account and quotes and control and export and source) then
    return fail("could not place the circuit test entities")
  end
  remote.call("cm_debug", "configure_combinator", account.unit_number, "account")
  remote.call("cm_debug", "configure_combinator", quotes.unit_number, "prices", nil, nil, "ask")
  remote.call(
    "cm_debug",
    "configure_combinator",
    control.unit_number,
    "control",
    export.unit_number,
    storage.import.unit_number
  )
  output(source, { ["copper-plate"] = -20, ["iron-gear-wheel"] = 40, ["cm-quantity"] = 7 })
  wire(source, control)
  storage.circuit =
    { account = account, quotes = quotes, control = control, export = export, source = source }
end)

script.on_nth_tick(390, function(event)
  if event.tick ~= 390 or not storage.circuit then
    return
  end
  local c = storage.circuit
  local account = remote.call("cm_debug", "combinator_output", c.account.unit_number) or {}
  local quotes = remote.call("cm_debug", "combinator_output", c.quotes.unit_number) or {}
  local ask = remote.call("cm_debug", "buy_price", "iron-plate")
  local buys = remote.call("cm_debug", "combinator_buys", c.control.unit_number) or {}
  local order = buys[1] and remote.call("cm_debug", "order", buys[1])
  local rules = remote.call("cm_debug", "export_rules", c.export.unit_number) or {}
  local rule = rules[1]
  log(
    ("CM-TEST circuits: balance signal %s (balance %d), iron plate ask signal %s vs %s, buy %s x%s at %s, sell rule %s >= %s cap %s"):format(
      tostring(account["cm-balance:normal"]),
      balance(),
      tostring(quotes["iron-plate:normal"]),
      tostring(ask),
      order and "open" or "none",
      order and order.quantity or "-",
      order and order.limit or "-",
      rule and rule.item or "none",
      rule and rule.min_price or "-",
      rule and rule.limit or "-"
    )
  )
  -- Reads refresh once a second (CIRC-05), and that same pass the control combinator held 7 x 20
  -- in escrow after the account one had written, so the signal may be one escrow behind.
  local behind = (account["cm-balance:normal"] or 0) - balance()
  if behind ~= 0 and behind ~= 7 * 20 then
    fail("account mode should output the team balance")
  end
  if quotes["iron-plate:normal"] ~= ask then
    fail("prices mode should output the ask")
  end
  if not order or order.quantity ~= 7 or order.limit ~= 20 then
    fail("a negative signal should place a capped limit buy order")
  end
  if
    not rule
    or rule.item ~= "iron-gear-wheel"
    or rule.min_price ~= 40
    or rule.limit ~= 7
    or not rule.circuit
  then
    fail("a positive signal should become a capped circuit sell rule")
  end
  -- Change the buy limit; the cooldown should hold it back for a while.
  output(c.source, { ["copper-plate"] = -21, ["iron-gear-wheel"] = 40, ["cm-quantity"] = 7 })
end)

script.on_nth_tick(450, function(event)
  if event.tick ~= 450 or not storage.circuit then
    return
  end
  local buys = remote.call("cm_debug", "combinator_buys", storage.circuit.control.unit_number) or {}
  local order = buys[1] and remote.call("cm_debug", "order", buys[1])
  storage.circuit_early_limit = order and order.limit
end)

script.on_nth_tick(780, function(event)
  if event.tick ~= 780 or not storage.circuit then
    return
  end
  local buys = remote.call("cm_debug", "combinator_buys", storage.circuit.control.unit_number) or {}
  local order = buys[1] and remote.call("cm_debug", "order", buys[1])
  log(
    ("CM-TEST circuits cooldown: limit %s during the cooldown, %s after"):format(
      tostring(storage.circuit_early_limit),
      tostring(order and order.limit)
    )
  )
  if storage.circuit_early_limit ~= 20 then
    fail("a signal change should wait out the cooldown")
  end
  if not order or order.limit ~= 21 then
    fail("the changed signal should apply once the cooldown passes")
  end
end)

-- MKT-08/12: the order book shows NPC levels with asks above bids, includes the lowball limit
-- order for copper cable as a player bid, and NPC demand and supply have drifted apart.
script.on_nth_tick(1010, function(event)
  if event.tick ~= 1010 then
    return
  end
  local book = remote.call("cm_debug", "book", "copper-cable") or {}
  log(
    ("CM-TEST book: %s asks, %s bids (%s from players), best ask %s, best bid %s, NPC demand %.1f supply %.1f"):format(
      tostring(book.asks),
      tostring(book.bids),
      tostring(book.player_bids),
      tostring(book.best_ask),
      tostring(book.best_bid),
      book.demand or 0,
      book.supply or 0
    )
  )
  if (book.asks or 0) < 5 or (book.bids or 0) < 5 then
    fail("the order book should show NPC levels on both sides")
  end
  if not book.best_ask or not book.best_bid or book.best_ask <= book.best_bid then
    fail("the best ask should be above the best bid")
  end
  if (book.player_bids or 0) < 1 then
    fail("a resting limit order should appear as a player bid")
  end
end)

-- TERM-03, opt-in: with unruled selling on, an export terminal with no rules sells what it holds.
-- Runs after the other checks and turns the setting back off.
script.on_nth_tick(1105, function(event)
  if event.tick ~= 1105 then
    return
  end
  remote.call("cm_debug", "set_setting", "cm-export-sell-unruled", true)
  storage.unruled = place("cm-export-terminal", { 60, -45 })
  if storage.unruled then
    storage.unruled.insert({ name = "stone-brick", count = 50 })
  end
end)

script.on_nth_tick(1175, function(event)
  if event.tick ~= 1175 or not storage.unruled then
    return
  end
  local left = storage.unruled.get_item_count("stone-brick")
  log(("CM-TEST unruled: %d of 50 stone bricks left with unruled selling on"):format(left))
  if left ~= 0 then
    fail("with unruled selling on, an export terminal should sell items that have no rule")
  end
  remote.call("cm_debug", "set_setting", "cm-export-sell-unruled", false)
end)

-- Only with cm-currency = coins and cm-experimental-terminals: coins deposit at an export terminal,
-- and an express terminal's order arrives with no delivery delay.
script.on_nth_tick(1020, function(event)
  if event.tick ~= 1020 then
    return
  end
  if prototypes.item["cm-coin"] then
    local bank = place("cm-export-terminal", { 70, -45 })
    if bank then
      storage.coin_balance = balance()
      bank.insert({ name = "cm-coin", count = 500 })
      storage.coin_bank = bank
    end
  end
  if prototypes.entity["cm-express-terminal"] then
    local express = place("cm-express-terminal", { 45, -42 })
    if express then
      remote.call("cm_debug", "order_now", FORCE, "iron-chest", 5, express.unit_number)
      storage.express = express
    end
  end
end)

script.on_nth_tick(1090, function(event)
  if event.tick ~= 1090 then
    return
  end
  if storage.coin_bank then
    local left = storage.coin_bank.get_item_count("cm-coin")
    log(
      ("CM-TEST coins: %d left in the terminal, balance up %d"):format(
        left,
        balance() - storage.coin_balance
      )
    )
    if left ~= 0 then
      fail("coins put into an export terminal should be deposited")
    end
  end
  if storage.express then
    local arrived = storage.express.get_item_count("iron-chest")
    log(("CM-TEST express: %d of 5 iron chests arrived within a second"):format(arrived))
    if arrived ~= 5 then
      fail("an express terminal's order should arrive without the delivery delay")
    end
  end
end)

-- An item put into an export terminal without a rule gets a held rule: nothing sells until Sell is
-- turned on.
script.on_nth_tick(1200, function(event)
  if event.tick ~= 1200 then
    return
  end
  storage.adopted = place("cm-export-terminal", { 60, -50 })
  if storage.adopted then
    storage.adopted.insert({ name = "copper-cable", count = 50 })
  end
end)

script.on_nth_tick(1270, function(event)
  if event.tick ~= 1270 or not storage.adopted then
    return
  end
  local unit = storage.adopted.unit_number
  local rules = remote.call("cm_debug", "export_rules", unit) or {}
  local rule = rules[1]
  local left = storage.adopted.get_item_count("copper-cable")
  log(
    ("CM-TEST adopted: %d rule(s), held %s, %d of 50 cables left"):format(
      #rules,
      tostring(rule and rule.held),
      left
    )
  )
  if #rules ~= 1 or rule.item ~= "copper-cable" or not rule.held then
    return fail("an unruled item should get one held rule")
  end
  if left ~= 50 then
    fail("a held rule should not sell")
  end
  remote.call("cm_debug", "export_field", unit, 1, "selling", "true")
end)

script.on_nth_tick(1340, function(event)
  if event.tick ~= 1340 or not storage.adopted then
    return
  end
  local left = storage.adopted.get_item_count("copper-cable")
  log(("CM-TEST adopted: %d of 50 cables left once Sell was turned on"):format(left))
  if left ~= 0 then
    fail("turning Sell on should sell the adopted item")
  end
end)

-- One-off sales: stock with no rule sells once from the terminal, but never below the floor.
script.on_nth_tick(1360, function(event)
  if event.tick ~= 1360 then
    return
  end
  storage.once = place("cm-export-terminal", { 60, -55 })
  if storage.once then
    storage.once.insert({ name = "iron-gear-wheel", count = 100 })
  end
end)

script.on_nth_tick(1430, function(event)
  if event.tick ~= 1430 or not storage.once then
    return
  end
  local unit = storage.once.unit_number
  remote.call("cm_debug", "set_setting", "cm-export-default-minimum", 1000)
  local blocked = remote.call("cm_debug", "sell_once", unit, "iron-gear-wheel") or 0
  remote.call("cm_debug", "set_setting", "cm-export-default-minimum", 50)
  local sold = remote.call("cm_debug", "sell_once", unit, "iron-gear-wheel") or 0
  local left = storage.once.get_item_count("iron-gear-wheel")
  log(
    ("CM-TEST one-off sale: %d sold above a 1000%% floor, %d at 50%%, %d left"):format(
      blocked,
      sold,
      left
    )
  )
  if blocked ~= 0 then
    fail("a one-off sale should not go below the floor")
  end
  if sold == 0 or left ~= 100 - sold then
    fail("a one-off sale should sell held stock without a rule")
  end
end)

-- Wired terminals: a target of 50 iron plates on an import terminal orders the shortfall, and a
-- target of 20 on an export terminal sells everything above 20.
---@param target LuaEntity
---@param position MapPosition
---@param count integer
local function wire_target(target, position, count)
  local combinator = game.surfaces.nauvis.create_entity({
    name = "constant-combinator",
    position = position,
    force = FORCE,
  })
  if not combinator then
    return fail("could not place a constant combinator")
  end
  local behavior = combinator.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior]]
  local section = behavior.get_section(1) or behavior.add_section()
  if section then
    section.filters =
      { { value = { type = "item", name = "iron-plate", quality = "normal" }, min = count } }
  end
  local from = combinator.get_wire_connector(defines.wire_connector_id.circuit_red, true)
  local to = target.get_wire_connector(defines.wire_connector_id.circuit_red, true)
  if not from or not to or not from.connect_to(to, false) then
    fail("could not wire the combinator to " .. target.name)
  end
end

script.on_nth_tick(1210, function(event)
  if event.tick ~= 1210 then
    return
  end
  local buyer = place("cm-import-terminal", { 90, -60 })
  local seller = place("cm-export-terminal", { 90, -66 })
  if not buyer or not seller then
    return
  end
  seller.insert({ name = "iron-plate", count = 100 })
  wire_target(buyer, { 92, -60 }, 50)
  wire_target(seller, { 92, -66 }, 20)
  storage.wired = { buyer = buyer, seller = seller }
end)

script.on_nth_tick(1330, function(event)
  if event.tick ~= 1330 or not storage.wired then
    return
  end
  local buyer, seller = storage.wired.buyer, storage.wired.seller
  local ordered = remote.call("cm_debug", "pending_units", buyer.unit_number) or 0
  local arrived = buyer.get_item_count("iron-plate")
  local left = seller.get_item_count("iron-plate")
  log(
    ("CM-TEST wired terminals: import ordered %d (%d arrived) for a target of 50; export kept %d of 100 for a target of 20"):format(
      ordered,
      arrived,
      left
    )
  )
  if ordered + arrived ~= 50 then
    fail("a wired import terminal should order up to its target")
  end
  if left ~= 20 then
    fail("a wired export terminal should sell everything above its target")
  end
end)

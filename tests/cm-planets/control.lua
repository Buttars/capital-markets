-- MKT-16, TERM-01, SCI-05: the Global Exchange pays a premium but needs standing, rocket cargo
-- sells there, and (with Space Age) a terminal on another planet trades on that planet's market.
local FORCE = "planets-test"

local function fail(message)
  log("CM-TEST FAIL planets: " .. message)
end

script.on_nth_tick(160, function(event)
  if event.tick ~= 160 then
    return
  end
  game.create_force(FORCE)
  local refused = remote.call("cm_debug", "rocket_cargo", FORCE, { ["iron-plate"] = 100 }) or {}
  remote.call("cm_debug", "set_standing", FORCE, "nauvis", 1000)
  local sold = remote.call("cm_debug", "rocket_cargo", FORCE, { ["iron-plate"] = 100 }) or {}
  local home = remote.call("cm_debug", "market_price", "copper-plate", "nauvis") or 0
  local global = remote.call("cm_debug", "market_price", "copper-plate", "global") or 0
  log(
    ("CM-TEST planets: rocket without standing got %d (%d left), with standing %d (%d left); copper %.2f on Nauvis, %.2f on the Global Exchange"):format(
      refused.received or -1,
      refused.left or -1,
      sold.received or -1,
      sold.left or -1,
      home,
      global
    )
  )
  if refused.received ~= 0 or refused.left ~= 100 then
    fail("the Global Exchange should refuse a team without standing")
  end
  if (sold.received or 0) <= 0 or sold.left ~= 0 then
    fail("rocket cargo should sell on the Global Exchange once the team has standing")
  end
  if global <= home then
    fail("the Global Exchange should pay a premium over a planet")
  end

  if not (script.active_mods["space-age"] and game.planets["vulcanus"]) then
    return
  end
  local surface = game.planets["vulcanus"].surface or game.planets["vulcanus"].create_surface()
  surface.request_to_generate_chunks({ 0, 0 }, 1)
  surface.force_generate_chunk_requests()
  local position = surface.find_non_colliding_position("cm-export-terminal", { 0, 0 }, 64, 1)
  local terminal = position
    and surface.create_entity({
      name = "cm-export-terminal",
      position = position,
      force = FORCE,
      raise_built = true,
    })
  if not terminal then
    return fail("could not place an export terminal on Vulcanus")
  end
  remote.call("cm_debug", "export_rule", terminal.unit_number, "iron-gear-wheel")
  storage.vulcanus = {
    terminal = terminal,
    market = remote.call("cm_debug", "terminal_market", terminal.unit_number),
    home = remote.call("cm_debug", "market_price", "iron-gear-wheel", "nauvis"),
    there = remote.call("cm_debug", "market_price", "iron-gear-wheel", "vulcanus"),
  }
  terminal.insert({ name = "iron-gear-wheel", count = 200 })
end)

script.on_nth_tick(400, function(event)
  if event.tick ~= 400 or not storage.vulcanus then
    return
  end
  local v = storage.vulcanus
  local home = remote.call("cm_debug", "market_price", "iron-gear-wheel", "nauvis") or 0
  local there = remote.call("cm_debug", "market_price", "iron-gear-wheel", "vulcanus") or 0
  log(
    ("CM-TEST planets: Vulcanus terminal on market %s; gears there %.2f -> %.2f, on Nauvis %.2f -> %.2f"):format(
      tostring(v.market),
      v.there or 0,
      there,
      v.home or 0,
      home
    )
  )
  if v.market ~= "vulcanus" then
    fail("a terminal on Vulcanus should trade on Vulcanus's market")
  end
  if there >= (v.there or 0) then
    fail("selling on Vulcanus should lower the Vulcanus price")
  end
end)

script.on_nth_tick(1080, function(event)
  if event.tick == 1080 then
    log("CM-TEST DONE planets")
  end
end)

-- CON-05: with several planets, an interplanetary contract asks for goods from one market on another.
script.on_nth_tick(1150, function(event)
  if event.tick ~= 1150 or not script.active_mods["space-age"] then
    return
  end
  local contract = remote.call("cm_debug", "post_contract", "interplanetary")
  if not contract then
    return fail("no interplanetary contract was posted")
  end
  log(
    ("CM-TEST interplanetary: %s from %s to %s, %d x %s for %d"):format(
      contract.kind,
      tostring(contract.origin),
      contract.market_id,
      contract.quantity,
      contract.item,
      contract.reward
    )
  )
  if
    contract.kind ~= "interplanetary"
    or contract.origin ~= "nauvis"
    or contract.market_id == "nauvis"
  then
    fail("an interplanetary contract should ship from Nauvis to another planet")
  end
  if not contract.item:find(contract.market_id .. "::", 1, true) then
    fail("an interplanetary contract's item should trade on its destination market")
  end
end)

-- Courier (Space Age): taking a courier contract puts its sealed cargo in the team's import terminal
-- on the origin planet; delivering it pays the fee and returns the deposit.
script.on_nth_tick(1200, function(event)
  if event.tick ~= 1200 or not script.active_mods["space-age"] then
    return
  end
  remote.call("cm_debug", "set_balance", FORCE, 1000000)
  local pickup = game.surfaces.nauvis.create_entity({
    name = "cm-import-terminal",
    position = { 120, 120 },
    force = FORCE,
    raise_built = true,
  })
  local contract = remote.call("cm_debug", "post_contract", "courier")
  if not pickup or not contract or contract.kind ~= "courier" then
    return fail("could not post a courier contract")
  end
  if not remote.call("cm_debug", "take_contract", FORCE, contract.id) then
    return fail("could not take a courier contract")
  end
  storage.courier = {
    contract = contract,
    cargo = pickup.get_item_count("cm-sealed-cargo"),
    before = remote.call("cm_debug", "balance", FORCE) or 0,
  }
  remote.call("cm_debug", "deliver_contract", FORCE, contract.id, false)
end)

script.on_nth_tick(1290, function(event)
  if event.tick ~= 1290 or not storage.courier then
    return
  end
  local c = storage.courier
  local paid = (remote.call("cm_debug", "balance", FORCE) or 0) - c.before
  log(
    ("CM-TEST courier: %d sealed cargo picked up for %s, delivery paid %d (fee %d + deposit %d)"):format(
      c.cargo,
      c.contract.market_id,
      paid,
      c.contract.reward,
      c.contract.deposit
    )
  )
  if c.cargo ~= c.contract.quantity then
    fail("taking a courier contract should load its sealed cargo at the origin")
  end
  if paid ~= c.contract.reward + c.contract.deposit then
    fail("delivering a courier contract should pay the fee and return the deposit")
  end
end)

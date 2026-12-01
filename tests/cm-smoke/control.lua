-- Drives the market headless, where no player exists to click anything: trades every item, then
-- checks that an export terminal with a rule sells its stock and pushes the price down.
local ITEM = "iron-plate"

local function fail(message)
  log("CM-TEST FAIL " .. message)
end

script.on_nth_tick(120, function(event)
  if event.tick ~= 120 then
    return
  end
  local tracked = remote.call("cm_debug", "stress")
  log("CM-TEST market items tracked: " .. tracked)
  remote.call("cm_debug", "profile_market")

  local surface = game.surfaces.nauvis
  local terminal = surface.create_entity({
    name = "cm-export-terminal",
    position = { 20, 20 },
    force = "player",
    raise_built = true,
  })
  if not terminal then
    return fail("could not create export terminal")
  end
  if not remote.call("cm_debug", "export_rule", terminal.unit_number, ITEM) then
    return fail("export terminal was not registered")
  end
  terminal.insert({ name = ITEM, count = 500 })
  storage.terminal = terminal
  storage.price = remote.call("cm_debug", "price", ITEM)
  storage.balance = remote.call("cm_debug", "balance", "player")
end)

script.on_nth_tick(1080, function(event)
  if event.tick ~= 1080 then
    return
  end
  local left = storage.terminal.get_item_count(ITEM)
  local price = remote.call("cm_debug", "price", ITEM)
  local balance = remote.call("cm_debug", "balance", "player")
  log(
    ("CM-TEST export: %d left, price %.2f -> %.2f, balance %d -> %d"):format(
      left,
      storage.price,
      price,
      storage.balance,
      balance
    )
  )
  if left ~= 0 then
    fail("export terminal did not sell its stock")
  end
  if price >= storage.price then
    fail("selling did not lower the price")
  end
  if balance <= storage.balance then
    fail("selling did not credit the team")
  end
  log("CM-TEST DONE")
end)

-- Upgrades: a finite damage level applies its modifier, and each infinite level is granted one at a
-- time at a rising price.
script.on_nth_tick(240, function(event)
  if event.tick ~= 240 then
    return
  end
  local force = game.forces.player
  local finite = "cm-upgrade-physical-projectile-damage-1-level"
  local infinite = "cm-upgrade-physical-projectile-damage-7"
  local before = force.get_ammo_damage_modifier("bullet")
  if not remote.call("cm_debug", "buy", "player", finite) then
    return fail("no catalog entry for " .. finite)
  end
  local after_finite = force.get_ammo_damage_modifier("bullet")
  local first = remote.call("cm_debug", "buy", "player", infinite)
  local second = remote.call("cm_debug", "buy", "player", infinite)
  if not first or not second then
    return fail("no catalog entry for " .. infinite)
  end
  local level = force.technologies[infinite].level
  local after_infinite = force.get_ammo_damage_modifier("bullet")
  log(
    ("CM-TEST upgrades: damage %.2f -> %.2f -> %.2f, infinite level %d, prices %d then %d"):format(
      before,
      after_finite,
      after_infinite,
      level,
      first,
      second
    )
  )
  if after_finite <= before then
    fail("finite upgrade did not raise damage")
  end
  if after_infinite <= after_finite then
    fail("infinite upgrade levels did not raise damage")
  end
  if level ~= 9 then
    fail("expected infinite upgrade at level 9 after two purchases, got " .. level)
  end
  if second <= first then
    fail("infinite upgrade price did not rise with level")
  end
end)

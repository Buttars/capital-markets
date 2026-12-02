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

-- Build vs buy: with the gear recipe bought, a gear's materials are two iron plates at the import
-- price. (Space Age's casting is cheaper, but the team can't craft it.)
script.on_nth_tick(300, function(event)
  if event.tick ~= 300 then
    return
  end
  remote.call("cm_debug", "buy", "player", "cm-recipe-iron-gear-wheel")
  local build = remote.call("cm_debug", "build_cost", "iron-gear-wheel", "player")
  local plate = remote.call("cm_debug", "buy_price", "iron-plate")
  if not build or not plate then
    return fail("no build cost for gears")
  end
  log(
    ("CM-TEST build vs buy: gear %.2f (materials %.2f + manufacturing %.2f) via %s, plate %d"):format(
      build.per_unit,
      build.materials,
      build.manufacturing,
      build.recipe,
      plate
    )
  )
  if build.recipe ~= "iron-gear-wheel" or math.abs(build.materials - 2 * plate) > 0.01 then
    fail("gear materials should be two iron plates")
  end
  -- A gear takes half a second to craft.
  local time_value = settings.global["cm-time-value"].value
  if math.abs(build.manufacturing - 0.5 * time_value) > 0.01 then
    fail("gear manufacturing should be half a second of crafting time")
  end
  if math.abs(build.per_unit - build.materials - build.manufacturing) > 0.01 then
    fail("the build cost should be materials plus manufacturing")
  end
end)

-- Events: a forced glut pulls the price toward a lower equilibrium. After the stress trade every
-- price sits a little below normal and would otherwise drift up, so falling shows the event works.
local EVENT_ITEM = "stone-brick"

script.on_nth_tick(360, function(event)
  if event.tick ~= 360 then
    return
  end
  storage.event_multiplier = remote.call("cm_debug", "start_event", EVENT_ITEM, "glut")
  storage.event_price = remote.call("cm_debug", "price", EVENT_ITEM)
end)

script.on_nth_tick(1020, function(event)
  if event.tick ~= 1020 then
    return
  end
  local price = remote.call("cm_debug", "price", EVENT_ITEM)
  log(
    ("CM-TEST events: glut x%.2f, %s %.3f -> %.3f"):format(
      storage.event_multiplier or 0,
      EVENT_ITEM,
      storage.event_price or 0,
      price
    )
  )
  if not storage.event_multiplier then
    return fail("could not start an event")
  end
  if price >= storage.event_price then
    fail("a glut should pull the price down")
  end
end)

-- Charts render onto a hidden surface through a camera; headless can't see them, but can check
-- that drawing iron plate's history creates objects and that the surface stays off the map.
script.on_nth_tick(480, function(event)
  if event.tick ~= 480 then
    return
  end
  local result = remote.call("cm_debug", "chart", "iron-plate", "player")
  log(
    ("CM-TEST chart: %s objects drawn, surface hidden %s"):format(
      result and result.drawn or "?",
      tostring(result and result.hidden)
    )
  )
  if not result or result.drawn < 10 then
    fail("drawing a chart should create its line, band, grid and labels")
  end
  if not result or not result.hidden then
    fail("the chart surface should be hidden from the player's force")
  end
end)

-- Production lines: the electronic circuit line holds its whole supply chain, and circuits are worth
-- more than the raw materials they use.
script.on_nth_tick(540, function(event)
  if event.tick ~= 540 then
    return
  end
  local line = remote.call("cm_debug", "production_line", "electronic-circuit")
  if not line then
    return fail("no electronic circuit production line")
  end
  local needed = {
    "cm-knowledge-extract-iron-ore",
    "cm-knowledge-extract-copper-ore",
    "cm-knowledge-process-iron-plate",
    "cm-knowledge-process-copper-plate",
    "cm-recipe-copper-cable",
    "cm-recipe-electronic-circuit",
  }
  log(
    ("CM-TEST production line: electronic circuits, %d parts, worth %.2f against %.2f of raw materials"):format(
      line.count,
      line.value or 0,
      line.raw or 0
    )
  )
  for _, tech in pairs(needed) do
    if not line.techs[tech] then
      fail("the electronic circuit line is missing " .. tech)
    end
  end
  if (line.value or 0) <= (line.raw or 0) then
    fail("circuits should be worth more than their raw materials")
  end
end)

-- Filling a barrel only repackages the fluid, so a barrel of water is worth about an empty barrel.
script.on_nth_tick(570, function(event)
  if event.tick ~= 570 then
    return
  end
  local barrel = remote.call("cm_debug", "normal_value", "barrel", "normal")
  local water = remote.call("cm_debug", "normal_value", "water-barrel", "normal")
  if not barrel or not water then
    return
  end
  log(("CM-TEST barrels: empty %.2f, water %.2f"):format(barrel, water))
  if water > barrel + 2 then
    fail("a barrel of water should be worth about an empty barrel")
  end
end)

-- Phase 2 risk spike (LIC-02): 200 licensed stone furnaces and a licensed cable assembler. Checks
-- that royalties match crafts, that machines pause when royalties can't be paid and resume once
-- they can, what products_finished counts, and what polling costs.
local FURNACES = 200
local SMELTING = "cm-knowledge-process-iron-plate"
local CABLE = "cm-recipe-copper-cable"
local ROYALTY = 0.1
-- Its own force, so pausing it for lack of money doesn't disturb other test mods.
local FORCE = "royalty-test"

local function fail(message)
  log("CM-TEST FAIL royalty: " .. message)
end

local function finished_total()
  local total = 0
  for _, furnace in pairs(storage.furnaces) do
    total = total + furnace.products_finished
  end
  return total
end

local function progress_total()
  local total = 0
  for _, furnace in pairs(storage.furnaces) do
    total = total + furnace.products_finished + furnace.crafting_progress
  end
  return total
end

local function paused_count()
  local count = 0
  for _, furnace in pairs(storage.furnaces) do
    if furnace.disabled_by_script then
      count = count + 1
    end
  end
  return count
end

local function clear(surface, area)
  local tiles = {}
  for x = area[1][1], area[2][1] - 1 do
    for y = area[1][2], area[2][2] - 1 do
      table.insert(tiles, { name = "refined-concrete", position = { x, y } })
    end
  end
  surface.set_tiles(tiles)
  for _, entity in pairs(surface.find_entities_filtered({ area = area })) do
    if entity.type ~= "character" then
      entity.destroy()
    end
  end
end

local steps = {}

steps[60] = function()
  local surface = game.surfaces.nauvis
  local area = { { -100, 60 }, { -20, 110 } }
  surface.request_to_generate_chunks({ -60, 85 }, 3)
  surface.force_generate_chunk_requests()
  clear(surface, area)

  game.create_force(FORCE)
  for _, tech in pairs({ SMELTING, CABLE }) do
    if not remote.call("cm_debug", "license", FORCE, tech) then
      return fail("no catalog entry " .. tech)
    end
  end
  remote.call("cm_debug", "set_balance", FORCE, 10000000)

  storage.furnaces = {}
  for i = 0, FURNACES - 1 do
    local furnace = surface.create_entity({
      name = "stone-furnace",
      position = { -98 + (i % 25) * 3, 62 + math.floor(i / 25) * 3 },
      force = FORCE,
      raise_built = true,
    })
    if not furnace then
      return fail("could not place furnace " .. i)
    end
    furnace.insert({ name = "coal", count = 50 })
    furnace.insert({ name = "iron-ore", count = 100 })
    table.insert(storage.furnaces, furnace)
  end

  local assembler = surface.create_entity({
    name = "assembling-machine-1",
    position = { -40, 100 },
    force = FORCE,
    raise_built = true,
  })
  surface.create_entity({
    name = "small-electric-pole",
    position = { -37.5, 100.5 },
    force = FORCE,
  })
  local power = surface.create_entity({
    name = "electric-energy-interface",
    position = { -35, 100 },
    force = FORCE,
  })
  if not assembler or not power then
    return fail("could not place the cable assembler")
  end
  power.power_production = 1000000
  power.electric_buffer_size = 1000000
  assembler.set_recipe("copper-cable")
  assembler.insert({ name = "copper-plate", count = 100 })
  storage.assembler = assembler
end

steps[660] = function()
  -- A full round of polls first, so every craft so far has been charged.
  remote.call("cm_debug", "profile_royalties")
  local crafts = finished_total()
  local paid = remote.call("cm_debug", "license_paid", FORCE, SMELTING) or 0
  local expected = crafts * (remote.call("cm_debug", "base_price", "iron-plate") or 0) * ROYALTY
  log(
    ("CM-TEST royalty: %d furnaces, %d plates, paid %d, expected about %.1f"):format(
      #storage.furnaces,
      crafts,
      paid,
      expected
    )
  )
  if crafts == 0 then
    return fail("furnaces made nothing")
  end
  -- Each machine carries less than one credit of unpaid fraction between polls.
  if paid > expected or paid < expected - #storage.furnaces then
    fail(("royalties %d don't match %.1f expected"):format(paid, expected))
  end

  local output = storage.assembler.get_output_inventory() --[[@as LuaInventory]]
  local cables = output.get_item_count("copper-cable")
  log(
    ("CM-TEST royalty: cable assembler products_finished %d, cables in output %d"):format(
      storage.assembler.products_finished,
      cables
    )
  )

  -- Royalties draw on credit too (LIC-04), so use up the whole credit line, not just the balance.
  local limit = (remote.call("cm_debug", "bank_state", FORCE) or {}).limit or 0
  remote.call("cm_debug", "set_balance", FORCE, -limit)
end

steps[900] = function()
  local paused = paused_count()
  storage.finished_paused = finished_total()
  log(("CM-TEST royalty: %d of %d furnaces paused with no money"):format(paused, #storage.furnaces))
  if paused < #storage.furnaces * 0.9 then
    fail("most furnaces should be paused once royalties can't be paid")
  end
end

steps[960] = function()
  local crafted = finished_total() - storage.finished_paused
  if crafted > #storage.furnaces * 0.1 then
    fail(("paused furnaces kept crafting (%d crafts)"):format(crafted))
  end
  remote.call("cm_debug", "set_balance", FORCE, 10000000)
  storage.progress_resumed = progress_total()
end

steps[1140] = function()
  local paused = paused_count()
  -- A machine pauses just after finishing a craft, so resuming shows up as progress before crafts.
  local progressed = progress_total() - storage.progress_resumed
  log(
    ("CM-TEST royalty: after paying, %d paused, %.1f crafts of progress"):format(paused, progressed)
  )
  if paused > 0 then
    fail("furnaces stayed paused after royalties could be paid")
  end
  if progressed < #storage.furnaces * 0.25 then
    fail("furnaces did not resume")
  end
  log("CM-TEST DONE royalty")
end

for tick, step in pairs(steps) do
  script.on_nth_tick(tick, function(event)
    if event.tick == tick then
      step()
    end
  end)
end

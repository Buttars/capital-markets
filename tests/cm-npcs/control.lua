-- NPC factories: they make and sell above cost, research by buying science, expand with profit,
-- defend by buying ammo, post contracts for shortages, go bankrupt, and (Space Age) open branches.

local function fail(message)
  log("CM-TEST FAIL npcs: " .. message)
end

---@param id integer
local function info(id)
  return remote.call("cm_debug", "npc_info", id) or {}
end

---@param key string
local function flow(key)
  return remote.call("cm_debug", "npc_flow", key) or { bought = 0, sold = 0 }
end

---@param id integer
---@param times integer
local function act(id, times)
  for _ = 1, times do
    remote.call("cm_debug", "npc_act", id)
  end
end

script.on_nth_tick(250, function(event)
  if event.tick ~= 250 then
    return
  end
  local id = remote.call("cm_debug", "npc_spawn") --[[@as integer]]
  storage.npc = id
  remote.call("cm_debug", "npc_set", id, "cash", 10000000)
  act(id, 3)
  local made = info(id)
  local product = made.sites and made.sites[1] and made.sites[1].product
  log(
    ("CM-TEST npc production: %s makes %s, sold %d, bought %d"):format(
      made.name or "?",
      tostring(product),
      made.sold or 0,
      made.bought or 0
    )
  )
  if not product or (made.sold or 0) <= 0 then
    return fail("a new factory should make and sell its product")
  end

  -- Below cost, it holds its output instead of selling.
  remote.call("cm_debug", "set_price", product, 0.01)
  act(id, 1)
  local held = info(id)
  if (held.sold or 0) ~= made.sold then
    fail("a factory should not sell below its cost")
  end

  -- Research buys science packs.
  local packs = flow("automation-science-pack").bought
  remote.call("cm_debug", "npc_set", id, "research", "automation")
  act(id, 1)
  local researched = flow("automation-science-pack").bought - packs
  log(("CM-TEST npc research: bought %d red science for Automation"):format(researched))
  if researched <= 0 then
    fail("researching should buy science packs")
  end

  -- With a profitable product and plenty of cash, it adds a line.
  local normal = remote.call("cm_debug", "normal_value", product, "normal") or 0
  remote.call("cm_debug", "set_price", product, normal * 5)
  local lines = held.sites[1].lines
  act(id, 1)
  local grown = info(id)
  local after = 0
  for _, site in ipairs(grown.sites or {}) do
    after = after + site.lines
  end
  log(("CM-TEST npc expansion: %d lines before, %d after"):format(lines, after))
  if after <= lines then
    fail("a profitable factory with cash should expand")
  end

  -- Defense buys ammo.
  remote.call("cm_debug", "npc_set", id, "researched", "military")
  remote.call("cm_debug", "npc_set", id, "goal", "defense")
  local ammo = flow("firearm-magazine").bought
  act(id, 1)
  local bought = flow("firearm-magazine").bought - ammo
  log(("CM-TEST npc defense: bought %d magazines"):format(bought))
  if bought <= 0 then
    fail("a factory with a defense goal should buy ammo")
  end

  -- Priced out of ammo, it's short, and the board posts a contract under its name.
  remote.call(
    "cm_debug",
    "set_price",
    "firearm-magazine",
    (remote.call("cm_debug", "normal_value", "firearm-magazine", "normal") or 0) * 5
  )
  remote.call("cm_debug", "npc_set", id, "cash", 50)
  act(id, 1)
  local poster = remote.call("cm_debug", "npc_contract", "nauvis")
  log(
    ("CM-TEST npc contract: %d shortages, posted for %s"):format(
      info(id).shortages or -1,
      tostring(poster)
    )
  )
  if not poster then
    fail("a factory's shortage should become a contract")
  end

  -- Space Age: discovering a planet with an expansion goal opens a branch there.
  if script.active_mods["space-age"] then
    remote.call("cm_debug", "npc_set", id, "cash", 10000000)
    remote.call("cm_debug", "npc_set", id, "researched", "planet-discovery-vulcanus")
    remote.call("cm_debug", "npc_set", id, "goal", "expand")
    act(id, 1)
    local branch = false
    for _, site in ipairs(info(id).sites or {}) do
      branch = branch or site.market_id == "vulcanus"
    end
    log(("CM-TEST npc branch: opened on Vulcanus %s"):format(tostring(branch)))
    if not branch then
      fail("an expanding factory should open a branch on a discovered planet")
    end
  end

  -- Broke for long enough, it goes bankrupt.
  remote.call("cm_debug", "npc_set", id, "cash", -1000000000)
  remote.call("cm_debug", "npc_set", id, "broke", 1000)
  if not remote.call("cm_debug", "npc_act", id) then
    fail("a factory out of money for long enough should go bankrupt")
  end
  log("CM-TEST DONE npcs")
end)

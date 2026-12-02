-- One NPC factory: a simulated player working through a game. It runs production sites, sells what
-- it makes while the price beats its cost, buys inputs while its product pays, researches the vanilla
-- technology tree toward a goal by consuming science packs it buys, expands with its profits, and can
-- pivot, shrink or go bankrupt. Every trade goes through the real market (markets.npc_buy/npc_sell),
-- so NPC supply and demand come from what factories actually need and make.
local catalog = require("scripts.catalog")
local events = require("scripts.events")
local markets = require("scripts.markets")
local npc_data = require("scripts.npc.data")
local overrides = require("shared.overrides")
local places = require("scripts.places")

local factory = {}

local tune = overrides.npc_sim

---@alias cm.NpcGoal "grow"|"defense"|"rocket"|"expand"

---@class cm.NpcSite
---@field market_id string
---@field product string
---@field lines integer
---@field stock table<string, number>
---@field losing number simulated minutes in a row its product hasn't covered its cost

---@class cm.NpcFactory
---@field id integer
---@field name string
---@field home string market id
---@field cash number
---@field researched table<string, boolean>
---@field recipes table<string, boolean>
---@field research? { tech: string, done: number }
---@field packs table<string, number> science packs on hand
---@field goal cm.NpcGoal
---@field rocket_parts number share of a rocket's parts bought toward the next launch
---@field launches integer
---@field sites cm.NpcSite[]
---@field broke number simulated minutes in a row with negative cash
---@field shortages table<string, number> units it wanted last act but couldn't get, by market key
---@field ledger { bought: table<string, number>, sold: table<string, number>, since: integer }
---@field worth number net worth at its last act
---@field worth_before number net worth an hour of acts earlier, for the trend
---@field worth_at? integer tick worth_before was taken

---@param f cm.NpcFactory
---@return integer research count, the factory's stage
function factory.stage(f)
  local count = 0
  for _ in pairs(f.researched) do
    count = count + 1
  end
  return count
end

---@param f cm.NpcFactory
---@return number
local function speed(f)
  for _, step in ipairs(tune.speeds) do
    if f.researched[step.tech] then
      return step.speed
    end
  end
  return tune.base_speed
end

---@param f cm.NpcFactory
---@param item string
---@return LuaRecipePrototype?
local function usable_recipe(f, item)
  local recipe = npc_data.recipe_for(item)
  return recipe and f.recipes[recipe.name] and recipe or nil
end

---@param f cm.NpcFactory
---@param item string
---@param count number
---@param selling boolean
local function log_trade(f, item, count, selling)
  if game.tick - f.ledger.since >= 3600 * 60 then
    f.ledger = { bought = {}, sold = {}, since = game.tick }
  end
  local book = selling and f.ledger.sold or f.ledger.bought
  book[item] = (book[item] or 0) + count
end

-- Buys up to `wanted` of an item on a market, limited by depth and `budget`. Records a shortage when
-- the market couldn't supply it all. Returns the units bought.
---@param f cm.NpcFactory
---@param item string
---@param market_id string
---@param wanted number
---@param budget number
---@return integer
local function buy(f, item, market_id, wanted, budget)
  local key = markets.key(item, nil, market_id)
  local price = markets.price(key)
  if not price or price <= 0 or wanted < 1 then
    return 0
  end
  -- It won't chase a price more than a fifth above where it found it.
  local depth = math.min(markets.available(key, false), markets.units_below(key, price * 1.2))
  local count = math.floor(math.min(wanted, depth, math.max(0, budget) / price))
  -- A shortage: what it wanted but couldn't get, or couldn't afford at a price well above normal.
  -- The contract board turns shortages into supply contracts.
  local normal = markets.normal_value(key) or price
  if count < wanted and (depth < wanted or price > normal * 1.25) then
    f.shortages[key] = (f.shortages[key] or 0) + math.floor(wanted - count)
  end
  if count <= 0 then
    return 0
  end
  f.cash = f.cash - markets.npc_buy(key, count)
  log_trade(f, item, count, false)
  return count
end

-- What one unit of an item costs this factory to make on a market: bought inputs at their price,
-- mined ones at a share of normal value, plus crafting time.
---@param item string
---@param market_id string
---@param pace number crafting speed
---@return number?
local function unit_cost(item, market_id, pace)
  local recipe = npc_data.recipe_for(item)
  local made = recipe and npc_data.made(recipe, item) or 0
  if not recipe or made <= 0 then
    return nil
  end
  local time_value = settings.global["cm-time-value"].value --[[@as number]]
  ---@type number
  local cost = recipe.energy / made / pace * time_value
  for _, input in pairs(npc_data.inputs(item)) do
    local key = markets.key(input.name, nil, market_id)
    local price = input.raw and (markets.normal_value(key) or 0) * tune.mining_cost
      or markets.price(key)
    if not price then
      return nil
    end
    cost = cost + price * input.per_unit
  end
  return cost
end

-- Units a site makes in a minute at full tilt.
---@param f cm.NpcFactory
---@param site cm.NpcSite
---@return number
local function site_rate(f, site)
  local recipe = npc_data.recipe_for(site.product)
  if not recipe then
    return 0
  end
  return site.lines
    * tune.line_output
    * 60
    / math.max(recipe.energy, 0.1)
    * speed(f)
    * npc_data.made(recipe, site.product)
end

-- The best product this factory can make on a market, by margin over cost, chosen among the top few
-- at random so factories don't all crowd into one.
---@param f cm.NpcFactory
---@param market_id string
---@param rng LuaRandomGenerator
---@param candidates string[]
---@return string?
local function pick_product(f, market_id, rng, candidates)
  local scored = {}
  for _, item in ipairs(candidates) do
    if prototypes.item[item] and usable_recipe(f, item) then
      local price = markets.price(markets.key(item, nil, market_id))
      local cost = unit_cost(item, market_id, speed(f))
      if price and cost and cost > 0 then
        table.insert(scored, { item = item, margin = price / cost })
      end
    end
  end
  table.sort(scored, function(a, b)
    if a.margin ~= b.margin then
      return a.margin > b.margin
    end
    return a.item < b.item
  end)
  if #scored == 0 then
    return nil
  end
  return scored[rng(math.min(3, #scored))].item
end

---@return string[]
local function products()
  local list = {}
  for _, item in ipairs(tune.starter_products) do
    table.insert(list, item)
  end
  for _, item in ipairs(overrides.product_lines) do
    table.insert(list, item)
  end
  return list
end

---@param f cm.NpcFactory
---@param market_id string
---@param product string
---@param lines integer
local function open_site(f, market_id, product, lines)
  table.insert(
    f.sites,
    { market_id = market_id, product = product, lines = lines, stock = {}, losing = 0 }
  )
end

---@param id integer
---@param name string
---@param home string
---@param rng LuaRandomGenerator
---@return cm.NpcFactory
function factory.new(id, name, home, rng)
  local recipes = {}
  for recipe in pairs(npc_data.starting_recipes()) do
    recipes[recipe] = true
  end
  ---@type cm.NpcFactory
  local f = {
    id = id,
    name = name,
    home = home,
    cash = tune.start_cash,
    researched = {},
    recipes = recipes,
    packs = {},
    goal = "grow",
    rocket_parts = 0,
    launches = 0,
    sites = {},
    broke = 0,
    shortages = {},
    ledger = { bought = {}, sold = {}, since = game.tick },
    worth = tune.start_cash,
    worth_before = tune.start_cash,
  }
  local product = pick_product(f, home, rng, tune.starter_products)
  if product then
    open_site(f, home, product, tune.start_lines)
  end
  return f
end

-- Runs a site for `minutes`: produce from stock, sell above cost, buy inputs while it pays.
---@param f cm.NpcFactory
---@param site cm.NpcSite
---@param minutes number
local function run_site(f, site, minutes)
  local recipe = usable_recipe(f, site.product)
  local cost = unit_cost(site.product, site.market_id, speed(f))
  if not recipe or not cost then
    site.losing = site.losing + minutes
    return
  end
  local rate = site_rate(f, site) * minutes
  local inputs = npc_data.inputs(site.product)
  local stock = site.stock
  local make = rate
  for _, input in pairs(inputs) do
    if not input.raw then
      make = math.min(make, (stock[input.name] or 0) / input.per_unit)
    end
  end
  local room = site_rate(f, site) * tune.stock_minutes - (stock[site.product] or 0)
  make = math.max(0, math.min(make, room))
  for _, input in pairs(inputs) do
    if not input.raw then
      stock[input.name] = (stock[input.name] or 0) - make * input.per_unit
    end
  end
  stock[site.product] = (stock[site.product] or 0) + make

  local key = markets.key(site.product, nil, site.market_id)
  local price = markets.price(key) or 0
  -- Short of cash with stock piling up, it sells at a loss to keep going.
  local floor = cost * tune.sell_margin
  if f.cash < tune.start_cash * tune.fire_sale_cash then
    floor = cost * tune.fire_sale_floor
  end
  if price >= floor then
    -- Only as many as keep the price above its floor, rather than crashing its own market.
    local count = math.floor(math.min(stock[site.product], markets.units_above(key, floor)))
    if count > 0 then
      f.cash = f.cash + markets.npc_sell(key, count)
      stock[site.product] = stock[site.product] - count
      log_trade(f, site.product, count, true)
    end
  end
  -- Losing: its product no longer sells at a profit, so it neither earns nor should keep making it.
  site.losing = price < cost * tune.sell_margin and site.losing + minutes or 0

  -- Restock inputs for the next stretch, but only while the product sells at a profit.
  if price >= cost * tune.sell_margin then
    for _, input in pairs(inputs) do
      if not input.raw then
        local wanted = rate * input.per_unit * 1.2 - (stock[input.name] or 0)
        stock[input.name] = (stock[input.name] or 0)
          + buy(f, input.name, site.market_id, wanted, f.cash * 0.5)
      end
    end
  end
end

-- The first unresearched technology on the way to `target`, prerequisites first.
---@param f cm.NpcFactory
---@param target string
---@param seen table<string, boolean>
---@return string?
local function path(f, target, seen)
  local tech = npc_data.techs()[target]
  if not tech or f.researched[target] or seen[target] then
    return nil
  end
  seen[target] = true
  for _, prerequisite in ipairs(tech.prerequisites) do
    if not f.researched[prerequisite] then
      return path(f, prerequisite, seen)
    end
  end
  return target
end

-- What the goal aims at, or nil when the goal is met or out of reach.
---@param f cm.NpcFactory
---@return string?
local function goal_target(f)
  local techs = npc_data.techs()
  local list
  if f.goal == "defense" then
    list = tune.goals.defense.techs
  elseif f.goal == "rocket" then
    list = { tune.goals.rocket.tech }
  elseif f.goal == "expand" then
    list = tune.goals.expand.techs
  end
  for _, name in ipairs(list or {}) do
    if techs[name] and not f.researched[name] then
      return name
    end
  end
  return nil
end

-- The next technology to research: toward the goal, or for growth the cheapest one available per
-- recipe it unlocks.
---@param f cm.NpcFactory
---@return string?
local function next_research(f)
  local target = goal_target(f)
  if target then
    return path(f, target, {})
  end
  ---@type string?, number
  local best, cheapest = nil, math.huge
  for name, tech in pairs(npc_data.techs()) do
    if not f.researched[name] then
      local ready = true
      for _, prerequisite in ipairs(tech.prerequisites) do
        ready = ready and f.researched[prerequisite] == true
      end
      local packs = 0
      for _ in pairs(tech.packs) do
        packs = packs + 1
      end
      -- Technologies that unlock recipes move a factory forward; pure upgrades can wait.
      local cost = tech.units * math.max(1, packs) / (1 + #tech.unlocks)
      if #tech.unlocks == 0 then
        cost = cost * 5
      end
      if ready and (cost < cheapest or (cost == cheapest and best and name < best)) then
        best, cheapest = name, cost
      end
    end
  end
  return best
end

---@param f cm.NpcFactory
---@param name string
local function complete(f, name)
  f.researched[name] = true
  for _, recipe in ipairs(npc_data.techs()[name].unlocks) do
    f.recipes[recipe] = true
  end
  f.research = nil
  if tune.milestones[name] then
    local tech = prototypes.technology[name]
    events.announce({ "cm.npc-researched", f.name, tech and tech.localised_name or name })
  end
end

---@param f cm.NpcFactory
---@return integer
local function total_lines(f)
  local lines = 0
  for _, site in pairs(f.sites) do
    lines = lines + site.lines
  end
  return lines
end

-- Research one technology with up to `capacity` research units: buy the science packs it needs, then
-- turn them into units. Returns the units used, so leftover lab time can go to the next technology.
---@param f cm.NpcFactory
---@param minutes number
---@param capacity number
---@return number
local function research_one(f, minutes, capacity)
  if not f.research then
    local name = next_research(f)
    if not name then
      return 0
    end
    f.research = { tech = name, done = 0 }
  end
  local current = f.research --[[@as { tech: string, done: number }]]
  local tech = npc_data.techs()[current.tech]
  if not tech then
    f.research = nil
    return 0
  end
  if tech.units == 0 then
    -- Trigger technologies (craft or mine something) complete once the factory has worked a while.
    current.done = current.done + minutes
    if current.done >= 2 then
      complete(f, current.tech)
    end
    return 1
  end
  local units = math.min(capacity, tech.units - current.done)
  local budget = f.cash * tune.research_budget
  -- Most science is made in-house from mined ore, at its raw-material cost; the rest is bought, which
  -- is what NPC demand for science packs on the market comes from.
  local bought_share = 1 - tune.research_inhouse
  ---@type number
  local inhouse_cost = 0
  for pack, amount in pairs(tech.packs) do
    inhouse_cost = inhouse_cost + catalog.raw_cost(pack) * tune.mining_cost * amount
  end
  if inhouse_cost > 0 then
    units = math.min(units, math.max(0, budget) / (inhouse_cost * tune.research_inhouse))
  end
  for pack, amount in pairs(tech.packs) do
    local wanted = math.ceil(units * amount * bought_share - (f.packs[pack] or 0))
    f.packs[pack] = (f.packs[pack] or 0) + buy(f, pack, f.home, wanted, budget)
  end
  for pack, amount in pairs(tech.packs) do
    units = math.min(units, (f.packs[pack] or 0) / (amount * bought_share))
  end
  f.cash = f.cash - units * inhouse_cost * tune.research_inhouse
  for pack, amount in pairs(tech.packs) do
    f.packs[pack] = f.packs[pack] - units * amount * bought_share
  end
  current.done = current.done + units
  if current.done >= tech.units then
    complete(f, current.tech)
  end
  return units
end

-- Research for `minutes`: lab time left over from one technology goes to the next, so cheap ones
-- don't waste a whole stretch.
---@param f cm.NpcFactory
---@param minutes number
local function research(f, minutes)
  local capacity = (tune.lab_base + tune.lab_per_line * total_lines(f)) * minutes
  for _ = 1, 10 do
    local used = research_one(f, minutes, capacity)
    capacity = capacity - used
    if used <= 0 or capacity <= 0 or f.research then
      return
    end
  end
end

---@param f cm.NpcFactory
---@param rng LuaRandomGenerator
local function choose_goal(f, rng)
  local stage = factory.stage(f)
  local evolution = game.forces.enemy.get_evolution_factor(game.surfaces.nauvis)
  local options = { { "grow", 3 }, { "defense", 1 + evolution * 4 } }
  if stage >= 40 then
    table.insert(options, { "rocket", 2 })
  end
  if stage >= 30 and npc_data.techs()[tune.goals.expand.techs[1]] then
    table.insert(options, { "expand", 2 })
  end
  ---@type number
  local total = 0
  for _, option in ipairs(options) do
    total = total + option[2]
  end
  local roll = rng() * total
  for _, option in ipairs(options) do
    roll = roll - option[2]
    if roll <= 0 then
      f.goal = option[1] --[[@as cm.NpcGoal]]
      return
    end
  end
  f.goal = "grow"
end

-- The goal's ongoing purchases: ammo for defense (more while the planet is at war), rocket parts
-- once the silo is researched. Expansion opens a branch once a planet is discovered.
---@param f cm.NpcFactory
---@param minutes number
---@param rng LuaRandomGenerator
local function pursue_goal(f, minutes, rng)
  if f.goal == "defense" then
    local war = storage.cm.war and storage.cm.war[f.home] or 1
    local wanted = tune.goals.defense.upkeep * total_lines(f) * war * minutes
    for _, ammo in ipairs(tune.goals.defense.ammo) do
      local recipe = npc_data.recipe_for(ammo)
      if recipe and f.recipes[recipe.name] then
        buy(f, ammo, f.home, wanted, f.cash * 0.1)
        break
      end
    end
    if not goal_target(f) and rng() < 0.05 then
      choose_goal(f, rng)
    end
  elseif f.goal == "rocket" then
    local rocket = tune.goals.rocket
    if f.researched[rocket.tech] then
      ---@type number
      local share = 1
      for part, count in pairs(rocket.parts) do
        local wanted = count * minutes
        share = math.min(share, buy(f, part, f.home, wanted, f.cash * 0.2) / wanted)
      end
      f.rocket_parts = f.rocket_parts + share * minutes / 10
      if f.rocket_parts >= 1 then
        f.rocket_parts = 0
        f.launches = f.launches + 1
        events.announce({ "cm.npc-launched", f.name })
        if f.launches >= rocket.launches then
          choose_goal(f, rng)
        end
      end
    end
  elseif f.goal == "expand" then
    for _, tech in ipairs(tune.goals.expand.techs) do
      local planet = tech:match("^planet%-discovery%-(.+)$")
      local present = false
      for _, site in pairs(f.sites) do
        present = present or site.market_id == planet
      end
      if planet and f.researched[tech] and not present and #f.sites < tune.max_sites then
        local market_open = false
        for _, id in ipairs(places.list()) do
          market_open = market_open or id == planet
        end
        local candidates = tune.planet_products[planet] or {}
        local product
        for _, item in ipairs(candidates) do
          if not product and prototypes.item[item] and npc_data.recipe_for(item) then
            product = item
          end
        end
        if market_open and product then
          -- A branch starts with the planet's own recipes, learned on arrival.
          local recipe = npc_data.recipe_for(product) --[[@as LuaRecipePrototype]]
          f.recipes[recipe.name] = true
          open_site(f, planet, product, 1)
          events.announce({ "cm.npc-expanded", f.name, places.label(planet) })
        end
        choose_goal(f, rng)
        return
      end
    end
    if not goal_target(f) then
      choose_goal(f, rng)
    end
  elseif rng() < 0.02 then
    choose_goal(f, rng)
  end
end

-- The build kit for a new line: the best one the factory has researched, scaled to a line's share
-- of a full machine.
---@param f cm.NpcFactory
---@return table<string, integer>
local function kit(f)
  local best = tune.kits[1].items
  for _, option in ipairs(tune.kits) do
    if not option.tech or f.researched[option.tech] then
      best = option.items
    end
  end
  local scaled = {}
  for item, count in pairs(best) do
    scaled[item] = math.max(1, math.ceil(count * tune.line_output))
  end
  return scaled
end

-- Grows the most profitable site by a line when cash allows, buying the kit from the market; shrinks
-- sites that keep losing; pivots a site whose product has stopped paying.
---@param f cm.NpcFactory
---@param rng LuaRandomGenerator
local function invest(f, rng)
  local parts = kit(f)
  ---@type number
  local cost = 0
  for item, count in pairs(parts) do
    cost = cost + (markets.price(markets.key(item, nil, f.home)) or math.huge) * count
  end
  ---@type cm.NpcSite?, number
  local best, margin = nil, tune.sell_margin
  for _, site in pairs(f.sites) do
    local price = markets.price(markets.key(site.product, nil, site.market_id))
    local unit = unit_cost(site.product, site.market_id, speed(f))
    if price and unit and unit > 0 and price / unit > margin then
      best, margin = site, price / unit
    end
  end
  if best and f.cash >= cost * tune.expand_reserve then
    local complete_kit = true
    for item, count in pairs(parts) do
      complete_kit = complete_kit and buy(f, item, f.home, count, f.cash) >= count
    end
    if complete_kit then
      -- A big site branches into a second product instead of growing forever.
      if best.lines >= 6 and #f.sites < tune.max_sites then
        local product = pick_product(f, f.home, rng, products())
        local made_here = false
        for _, site in pairs(f.sites) do
          made_here = made_here or (site.product == product and site.market_id == f.home)
        end
        if product and not made_here then
          open_site(f, f.home, product, 1)
          return
        end
      end
      best.lines = best.lines + 1
    end
  end

  for index = #f.sites, 1, -1 do
    local site = f.sites[index]
    if site.losing >= tune.pivot_minutes then
      local product = pick_product(f, site.market_id, rng, products())
      local twin
      for _, other in pairs(f.sites) do
        if other ~= site and other.product == product and other.market_id == site.market_id then
          twin = other
        end
      end
      if twin then
        -- Pivoting into something another site already makes there merges the two.
        twin.lines = twin.lines + site.lines
        table.remove(f.sites, index)
      elseif product then
        site.product, site.losing = product, 0
      end
    elseif site.losing >= tune.mothball_minutes and site.lines > 1 then
      site.lines = site.lines - 1
      site.losing = 0
    end
  end
  if #f.sites == 0 then
    local product = pick_product(f, f.home, rng, products())
    if product then
      open_site(f, f.home, product, 1)
    end
  end
end

-- Cash plus stock and packs at today's prices.
---@param f cm.NpcFactory
---@return number
function factory.worth(f)
  local total = f.cash
  for _, site in pairs(f.sites) do
    for item, count in pairs(site.stock) do
      total = total + (markets.price(markets.key(item, nil, site.market_id)) or 0) * count
    end
  end
  for pack, count in pairs(f.packs) do
    total = total + (markets.price(markets.key(pack, nil, f.home)) or 0) * count
  end
  return total
end

-- Plays `minutes` of the game. Returns true when the factory has gone bankrupt.
---@param f cm.NpcFactory
---@param minutes number
---@param rng LuaRandomGenerator
---@return boolean
function factory.act(f, minutes, rng)
  f.shortages = {}
  for _, site in pairs(f.sites) do
    run_site(f, site, minutes)
  end
  -- Growth first, then research with what's left, as a player expands when it can afford to.
  invest(f, rng)
  research(f, minutes)
  pursue_goal(f, minutes, rng)
  f.broke = f.cash < 0 and f.broke + minutes or 0
  f.worth = factory.worth(f)
  return f.broke >= tune.bankrupt_minutes
end

return factory

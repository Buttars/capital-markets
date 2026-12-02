-- The NPC economy: a roster of named factories (scripts/npc/factory.lua) plus an anonymous background
-- population on each planet. Named factories act once a simulated minute each, staggered across
-- seconds; `cm-npc-pace` speeds the simulation up by giving each act more minutes. Bankrupt
-- factories leave and new entrants take their slots. Everything draws from one stored random
-- generator, so every client agrees.
local events = require("scripts.events")
local factory = require("scripts.npc.factory")
local markets = require("scripts.markets")
local overrides = require("shared.overrides")
local places = require("scripts.places")

local npc = {}

local tune = overrides.npc_sim

---@class cm.NpcPopulation
---@field count number small factories on this market
---@field stage integer basket stage they're at

---@class cm.NpcState
---@field factories table<integer, cm.NpcFactory>
---@field next_id integer
---@field respawn_at integer tick a vacant slot may be filled
---@field population table<string, cm.NpcPopulation>
---@field rng LuaRandomGenerator

---@return cm.NpcState
local function state()
  local current = storage.cm.npc
  if not current then
    current = {
      factories = {},
      next_id = 1,
      respawn_at = 0,
      population = {},
      rng = game.create_random_generator(31),
    }
    storage.cm.npc = current
  end
  return current
end

---@return cm.NpcFactory[] sorted by id
function npc.factories()
  local list = {}
  for _, f in pairs(state().factories) do
    table.insert(list, f)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

---@param id integer
---@return cm.NpcFactory?
function npc.get(id)
  return state().factories[id]
end

---@return number simulated minutes per act
local function pace()
  return settings.global["cm-npc-pace"].value --[[@as number]]
end

-- A name no factory has now.
---@param current cm.NpcState
---@return string
local function new_name(current)
  local taken = {}
  for _, f in pairs(current.factories) do
    taken[f.name] = true
  end
  ---@type string[], string[]
  local first, second = tune.names.first, tune.names.second
  for _ = 1, 50 do
    local name = first[current.rng(#first)] .. " " .. second[current.rng(#second)]
    if not taken[name] then
      return name
    end
  end
  return "Factory " .. current.next_id
end

---@param current cm.NpcState
---@return cm.NpcFactory
local function spawn(current)
  local id = current.next_id
  current.next_id = id + 1
  local f = factory.new(id, new_name(current), places.HOME, current.rng)
  current.factories[id] = f
  return f
end

-- The median named factory's stage, which the background population follows.
---@return integer
function npc.median_stage()
  local stages = {}
  for _, f in pairs(state().factories) do
    table.insert(stages, factory.stage(f))
  end
  table.sort(stages)
  return stages[math.ceil(#stages / 2)] or 0
end

-- Markets with a background population: home, plus planets whose surface exists.
---@return string[]
local function populated_markets()
  local list = {}
  for _, id in ipairs(places.list()) do
    local planet = game.planets[id]
    if id ~= places.GLOBAL and (id == places.HOME or (planet and planet.surface)) then
      table.insert(list, id)
    end
  end
  return list
end

-- One market's background population trades a minute's basket, then grows while the market is
-- healthy (prices near normal) and shrinks in a slump.
---@param market_id string
---@param minutes number
local function run_population(market_id, minutes)
  local current = state()
  local spec = tune.population
  local scale = settings.global["cm-npc-population"].value / 100 --[[@as number]]
  local pop = current.population[market_id]
  if not pop then
    pop = { count = spec.start, stage = 1 }
    current.population[market_id] = pop
  end
  local median = npc.median_stage()
  local basket = spec.baskets[1]
  for index, option in ipairs(spec.baskets) do
    if median >= option.stage then
      basket, pop.stage = option, index
    end
  end
  local units = math.floor(pop.count * scale * minutes)
  if units <= 0 then
    return
  end
  ---@type number
  local index, samples = 0, 0
  for _, item in ipairs(basket.buys) do
    local key = markets.key(item, nil, market_id)
    local normal = prototypes.item[item] and markets.normal_value(key)
    local price = normal and markets.price(key)
    if normal and price then
      index, samples = index + price / normal, samples + 1
      if price <= normal * spec.buy_limit then
        markets.npc_buy(key, math.min(units, markets.available(key, false)) --[[@as integer]])
      end
    end
  end
  for _, item in ipairs(basket.sells) do
    local key = markets.key(item, nil, market_id)
    local normal = prototypes.item[item] and markets.normal_value(key)
    local price = normal and markets.price(key)
    if normal and price and price >= normal * spec.sell_floor then
      markets.npc_sell(key, math.min(units, markets.available(key, true)) --[[@as integer]])
    end
  end
  local health = samples > 0 and index / samples or 1
  local growth = (health >= 0.9 and health <= 1.3) and spec.growth or -spec.growth
  pop.count = math.max(spec.min, math.min(spec.max, pop.count * (1 + growth * minutes)))
end

-- Once a second: fill the roster, let each factory whose turn it is act, run one market's
-- background population a second in turn, and keep each factory's hourly worth for its trend.
function npc.tick()
  local current = state()
  local wanted = settings.global["cm-npc-factories"].value --[[@as integer]]
  local count = 0
  for _ in pairs(current.factories) do
    count = count + 1
  end
  if count < wanted and game.tick >= current.respawn_at then
    spawn(current)
  end
  local second = math.floor(game.tick / 60)
  local minutes = pace()
  for id, f in pairs(current.factories) do
    if (second + id * 7) % 60 == 0 then
      if game.tick - (f.worth_at or 0) >= 3600 * 60 then
        f.worth_before, f.worth_at = f.worth, game.tick
      end
      if factory.act(f, minutes, current.rng) then
        current.factories[id] = nil
        current.respawn_at = game.tick + tune.respawn_minutes * 3600
        events.announce({ "cm.npc-bankrupt", f.name })
      end
    end
  end
  local markets_list = populated_markets()
  local slot = second % 60
  for index, market_id in ipairs(markets_list) do
    if slot == (index * 11) % 60 then
      run_population(market_id, minutes)
    end
  end
end

-- What named factories on a market are short of, biggest first: the contract board's source.
---@param market_id string
---@return { key: string, units: number, factory: cm.NpcFactory }[]
function npc.shortages(market_id)
  local list = {}
  for _, f in pairs(state().factories) do
    for key, units in pairs(f.shortages) do
      if markets.market_of(key) == market_id then
        table.insert(list, { key = key, units = units, factory = f })
      end
    end
  end
  table.sort(list, function(a, b)
    local va = a.units * (markets.price(a.key) or 0)
    local vb = b.units * (markets.price(b.key) or 0)
    if va ~= vb then
      return va > vb
    end
    return a.key < b.key
  end)
  return list
end

-- For tests: a factory acts now.
---@param id integer
---@return boolean? bankrupt
function npc.act_now(id)
  local f = state().factories[id]
  return f and factory.act(f, pace(), state().rng)
end

-- For tests: spawns a factory now and returns it.
---@return cm.NpcFactory
function npc.spawn_now()
  return spawn(state())
end

return npc

local overrides = require("shared.overrides")

local prices = {}

local MAX_PASSES = 100

local function exists(name)
  return prototypes.item[name] ~= nil or prototypes.fluid[name] ~= nil
end

---@param product Product
local function expected_amount(product)
  local amount = product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2
  local shared = product.shared_probability
  local probability = (product.independent_probability or 1)
    * (shared and shared.max - shared.min or 1)
  return amount * probability + (product.extra_count_fraction or 0)
end

local function is_recycling(recipe)
  for _, category in pairs(recipe.categories) do
    if category == "recycling" then
      return true
    end
  end
  return false
end

local function priced_recipes()
  local list = {}
  for _, recipe in pairs(prototypes.recipe) do
    if not recipe.hidden and not recipe.parameter and not is_recycling(recipe) then
      table.insert(list, recipe)
    end
  end
  return list
end

-- Filling or emptying a barrel only repackages a fluid, so it adds no value: otherwise a barrel of
-- free water sells for several times the empty barrel.
local PACKAGING = { ["fill-barrel"] = true, ["empty-barrel"] = true }

-- Each recipe offers every product it makes at its total cost minus the known value of the other
-- products, split over the products without a value yet. Splitting by count alone lets a recipe
-- like barrel emptying price the barrel as a 51st of the fluid inside it.
---@param recipe LuaRecipePrototype
local function derive(values, fixed, recipe, time_value, value_add)
  if PACKAGING[recipe.subgroup.name] then
    time_value, value_add = 0, 1
  end
  ---@type number
  local cost = recipe.energy * time_value
  for _, ingredient in pairs(recipe.ingredients) do
    local value = values[ingredient.name]
    if not value then
      return false
    end
    cost = cost + value * ingredient.amount
  end
  cost = cost * value_add

  ---@type number
  local unknown = 0
  for _, product in pairs(recipe.products) do
    local amount = expected_amount(product)
    local value = values[product.name]
    if value then
      cost = cost - value * amount
    else
      unknown = unknown + amount
    end
  end

  local changed = false
  for _, product in pairs(recipe.products) do
    local amount = expected_amount(product)
    local name = product.name
    if not fixed[name] and amount > 0 then
      local current = values[name]
      local unit
      if current then
        unit = (cost + current * amount) / amount
      elseif unknown > 0 then
        unit = cost / unknown
      end
      if unit and unit > 0 and (not current or unit < current * (1 - 1e-9)) then
        values[name] = unit
        changed = true
      end
    end
  end
  return changed
end

local function derive_values()
  local time_value = settings.global["cm-time-value"].value
  local value_add = settings.global["cm-value-add-multiplier"].value
  local values, fixed = {}, {}
  for _, anchors in pairs({ overrides.raw_values, overrides.base_prices }) do
    for name, value in pairs(anchors) do
      if exists(name) then
        values[name] = value
        fixed[name] = true
      end
    end
  end

  local recipes = priced_recipes()
  for _ = 1, MAX_PASSES do
    local changed = false
    for _, recipe in pairs(recipes) do
      changed = derive(values, fixed, recipe, time_value, value_add) or changed
    end
    if not changed then
      break
    end
  end
  return values
end

-- Fluids stay fractional per unit since a single unit is worth far less than a credit; anything
-- that trades fluids rounds per transaction instead.
local function base_prices()
  local base = {}
  for name, value in pairs(derive_values()) do
    if prototypes.item[name] then
      base[name] = math.max(1, math.floor(value + 0.5))
    else
      base[name] = value
    end
  end
  return base
end

---@class cm.TechCost
---@field packs table<string, number> science packs per research unit
---@field count? number research units, for fixed-cost technologies
---@field formula? string research units by level, for infinite technologies

local function tech_costs()
  local costs = {}
  for name, tech in pairs(prototypes.technology) do
    if not name:find("^cm%-") and not tech.research_trigger then
      local packs = {}
      for _, ingredient in pairs(tech.research_unit_ingredients) do
        packs[ingredient.name] = ingredient.amount
      end
      if next(packs) then
        costs[name] = {
          packs = packs,
          formula = tech.research_unit_count_formula,
          count = not tech.research_unit_count_formula and tech.research_unit_count or nil,
        }
      end
    end
  end
  return costs
end

-- DATA-01: derived once per configuration and whenever a setting that feeds the derivation changes.
function prices.refresh()
  storage.cm.prices = { base = base_prices() }
  storage.cm.tech_costs = tech_costs()
end

function prices.base(name)
  return storage.cm.prices.base[name]
end

-- PROG-05: knowledge is priced off the science pack's equilibrium value (its base price), never
-- its spot price, so dumping science on the market can't make knowledge cheap. `level` picks the
-- level of an infinite technology; it defaults to the technology's own.
---@param tech string
---@param level? integer
---@return number?
function prices.tech_cost(tech, level)
  local cost = storage.cm.tech_costs[tech]
  -- Saves from before infinite upgrades stored only pack totals; refresh() replaces them.
  if not cost or not cost.packs then
    return nil
  end
  local count = cost.count
  if cost.formula then
    level = level or prototypes.technology[tech].level
    count = helpers.evaluate_expression(cost.formula, { L = level, l = level })
  end
  ---@type number
  local total = 0
  for pack, amount in pairs(cost.packs) do
    total = total + (prices.base(pack) or 0) * amount * (count or 0)
  end
  return total > 0 and total or nil
end

prices.derivation_settings = {
  ["cm-time-value"] = true,
  ["cm-value-add-multiplier"] = true,
}

return prices

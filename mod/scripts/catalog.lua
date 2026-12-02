-- Control-stage view of the hidden technologies generated in prototypes/catalog.lua. Rebuilt from
-- prototypes on first use, so it is identical on every client and never stored (DATA-03).
local overrides = require("shared.overrides")
local prices = require("scripts.prices")
local startup = require("scripts.startup")

local catalog = {}

---@class cm.Entry
---@field tech string
---@field kind "knowledge"|"recipes"|"upgrades"
---@field id string
---@field name LocalisedString
---@field recipe? string
---@field resource? string
---@field source? string the vanilla technology an upgrade copies
---@field infinite? boolean
---@field start_level? integer first level of an infinite upgrade
---@field tier integer

---@class cm.Bundle
---@field id string
---@field name LocalisedString
---@field sprite string
---@field discount number
---@field entries cm.Entry[]
---@field tier integer
---@field product? string for a production line, what it makes

---@class cm.Source
---@field tech string
---@field share integer

local built = false
---@type cm.Entry[]
local entries = {}
---@type table<string, cm.Entry>
local by_tech = {}
---@type table<string, cm.Entry>
local by_recipe = {}
---@type table<string, cm.Entry>
local sale_knowledge = {}
---@type table<string, cm.Source[]>
local sources = {}
---@type cm.Bundle[]
local bundles = {}

-- LuaTechnologyPrototype::max_level for an infinite technology.
local INFINITE = 4294967295

local KINDS = {
  { prefix = "cm-knowledge-extract-", kind = "knowledge", id = "extract-", field = "resource" },
  { prefix = "cm-knowledge-process-", kind = "knowledge", id = "process-", field = "recipe" },
  { prefix = "cm-recipe-", kind = "recipes", id = "", field = "recipe" },
  { prefix = "cm-upgrade-", kind = "upgrades", id = "", field = "source" },
}

---@param prototype LuaTechnologyPrototype
---@return cm.Entry?
local function parse(tech, prototype)
  for _, kind in pairs(KINDS) do
    if tech:sub(1, #kind.prefix) == kind.prefix then
      local target = tech:sub(#kind.prefix + 1)
      ---@type cm.Entry
      local entry = {
        tech = tech,
        kind = kind.kind,
        id = kind.id .. target,
        name = prototype.localised_name,
        tier = 0,
      }
      entry[kind.field] = target
      if entry.source then
        -- Finite upgrade twins carry a -level suffix; see prototypes/catalog.lua.
        entry.source = target:gsub("%-level$", "")
      end
      if entry.source and prototype.max_level >= INFINITE then
        entry.infinite = true
        entry.start_level = prototype.level
      end
      return entry
    end
  end
end

local function unlocked_recipes(tech)
  local list = {}
  for _, effect in pairs(tech.effects) do
    if effect.type == "unlock-recipe" then
      table.insert(list, effect.recipe)
    end
  end
  return list
end

local function add_bundle(id, name, sprite, discount, techs)
  local contents = {}
  for _, tech in pairs(techs) do
    if by_tech[tech] then
      table.insert(contents, by_tech[tech])
    end
  end
  local tier = 0
  for _, entry in pairs(contents) do
    tier = math.max(tier, entry.tier)
  end
  if #contents >= 2 then
    table.insert(bundles, {
      id = id,
      name = name,
      sprite = sprite or ("technology/" .. contents[1].tech),
      discount = discount,
      entries = contents,
      tier = tier,
    })
  end
end

-- Longest prerequisite chain in the original tech tree. It tracks how far into the game something
-- sits better than science cost does, which jumps around between branches.
---@param memo table<string, integer>
---@param tech LuaTechnologyPrototype
---@return integer
local function depth_of(memo, tech)
  local depth = memo[tech.name]
  if not depth then
    depth = 0
    for _, prerequisite in pairs(tech.prerequisites) do
      depth = math.max(depth, depth_of(memo, prerequisite) + 1)
    end
    memo[tech.name] = depth
  end
  return depth
end

-- Starting recipes are tier 0 and anything unlocked by a technology comes after them. Extraction
-- knowledge takes the tier of the earliest purchase that consumes the resource, since it's worth
-- nothing before then.
local function assign_tiers()
  local memo = {}
  local consumer_tier = {}
  for _, entry in pairs(entries) do
    if entry.recipe then
      local tier
      for _, source in pairs(sources[entry.recipe] or {}) do
        local depth = depth_of(memo, prototypes.technology[source.tech]) + 1
        if not tier or depth < tier then
          tier = depth
        end
      end
      entry.tier = tier or 0
      for _, ingredient in pairs(prototypes.recipe[entry.recipe].ingredients) do
        local current = consumer_tier[ingredient.name]
        if not current or entry.tier < current then
          consumer_tier[ingredient.name] = entry.tier
        end
      end
    end
  end
  for _, entry in pairs(entries) do
    if entry.resource then
      entry.tier = consumer_tier[entry.resource] or 0
    elseif entry.source then
      entry.tier = depth_of(memo, prototypes.technology[entry.source]) + 1
    end
  end
end

-- Which catalog entry makes each product: the recipe named after it when there is one. Mined and
-- anchored raw materials (ore, crude oil, water) count as raw even if some recipe also makes them.
---@type table<string, cm.Entry>
local makers = {}

local function find_makers()
  makers = {}
  for recipe_name, entry in pairs(by_recipe) do
    local recipe = prototypes.recipe[recipe_name]
    for _, product in pairs(recipe and recipe.products or {}) do
      local raw = sale_knowledge[product.name] or overrides.raw_values[product.name]
      if not raw and (not makers[product.name] or recipe_name == product.name) then
        makers[product.name] = entry
      end
    end
  end
end

-- Every catalog entry needed to make `item` from raw resources, extraction knowledge included.
---@param item string
---@param seen table<string, boolean>
---@param techs string[]
local function supply_chain(item, seen, techs)
  if seen[item] then
    return
  end
  seen[item] = true
  if sale_knowledge[item] then
    table.insert(techs, sale_knowledge[item].tech)
  end
  local entry = makers[item]
  if not entry then
    return
  end
  table.insert(techs, entry.tech)
  for _, ingredient in pairs(prototypes.recipe[entry.recipe].ingredients) do
    supply_chain(ingredient.name, seen, techs)
  end
end

local function build()
  entries, by_tech, by_recipe, sale_knowledge, sources, bundles = {}, {}, {}, {}, {}, {}

  for name, tech in pairs(prototypes.technology) do
    local entry = parse(name, tech)
    if entry then
      table.insert(entries, entry)
      by_tech[name] = entry
      if entry.recipe then
        by_recipe[entry.recipe] = entry
      elseif entry.resource then
        sale_knowledge[entry.resource] = entry
      end
    else
      local recipes = unlocked_recipes(tech)
      for _, recipe in pairs(recipes) do
        sources[recipe] = sources[recipe] or {}
        table.insert(sources[recipe], { tech = name, share = #recipes })
      end
    end
  end

  assign_tiers()

  for _, bundle in pairs(overrides.bundles) do
    add_bundle(bundle.id, { "cm.bundle-" .. bundle.id }, nil, bundle.discount, bundle.techs)
  end
  find_makers()
  for _, product in pairs(overrides.product_lines) do
    local prototype = prototypes.item[product] or prototypes.fluid[product]
    if prototype and makers[product] then
      local techs = {}
      supply_chain(product, {}, techs)
      local before = #bundles
      add_bundle(
        "line-" .. product,
        { "cm.product-line", prototype.localised_name },
        (prototypes.item[product] and "item/" or "fluid/") .. product,
        overrides.product_line_discount,
        techs
      )
      if #bundles > before then
        bundles[#bundles].product = product
      end
    end
  end
  if startup.get("cm-auto-bundles") then
    for name, tech in pairs(prototypes.technology) do
      if not name:find("^cm%-") then
        local techs = {}
        for _, recipe in pairs(unlocked_recipes(tech)) do
          if by_recipe[recipe] then
            table.insert(techs, by_recipe[recipe].tech)
          end
        end
        add_bundle(
          "tech-" .. name,
          tech.localised_name,
          "technology/" .. name,
          overrides.auto_bundle_discount,
          techs
        )
      end
    end
  end
  built = true
end

local function ensure()
  if not built then
    build()
  end
end

function catalog.entries()
  ensure()
  return entries
end

---@class cm.Input
---@field name string
---@field share number its part of the value of the materials
---@field per_unit number how many go into one unit of the product

---@type table<string, cm.Input[]>
local inputs_of = {}
---@type table<string, string[]>?
local consumers_of = nil

-- The item ingredients of the recipe that makes `item`, each with its share of their total value.
---@param item string
---@return cm.Input[]
function catalog.inputs(item)
  ensure()
  local cached = inputs_of[item]
  if cached then
    return cached
  end
  local list = {}
  local entry = makers[item]
  local recipe = entry and prototypes.recipe[entry.recipe]
  ---@type number
  local total = 0
  ---@type number
  local made = 0
  for _, product in pairs(recipe and recipe.products or {}) do
    if product.name == item then
      made = made + (product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2)
    end
  end
  for _, ingredient in pairs(recipe and recipe.ingredients or {}) do
    local value = ingredient.type == "item" and prices.base(ingredient.name)
    if value then
      table.insert(list, {
        name = ingredient.name,
        share = value * ingredient.amount,
        per_unit = made > 0 and ingredient.amount / made or ingredient.amount,
      })
      total = total + value * ingredient.amount
    end
  end
  for _, input in pairs(list) do
    input.share = input.share / total
  end
  inputs_of[item] = list
  return list
end

-- Items whose recipe uses `item` as an ingredient.
---@param item string
---@return string[]
function catalog.consumers(item)
  ensure()
  if not consumers_of then
    consumers_of = {}
    for product in pairs(makers) do
      for _, input in pairs(catalog.inputs(product)) do
        consumers_of[input.name] = consumers_of[input.name] or {}
        table.insert(consumers_of[input.name], product)
      end
    end
    for _, list in pairs(consumers_of) do
      table.sort(list)
    end
  end
  return consumers_of[item] or {}
end

function catalog.bundles()
  ensure()
  return bundles
end

---@return cm.Entry?
function catalog.by_tech(tech)
  ensure()
  return by_tech[tech]
end

-- The catalog entry that enables a recipe (a recipe or process knowledge), if any.
---@param recipe string
---@return cm.Entry?
function catalog.by_recipe(recipe)
  ensure()
  return by_recipe[recipe]
end

---@return cm.Bundle?
function catalog.bundle(id)
  ensure()
  for _, bundle in pairs(bundles) do
    if bundle.id == id then
      return bundle
    end
  end
end

-- The extraction knowledge needed to sell an item, or nil if it sells freely.
function catalog.sale_knowledge(item)
  ensure()
  return sale_knowledge[item]
end

function catalog.sellables()
  local list = {}
  for _, item in pairs(overrides.post_display) do
    if prototypes.item[item] and prices.base(item) then
      table.insert(list, item)
    end
  end
  return list
end

local function product_value(recipe_name)
  local recipe = prototypes.recipe[recipe_name]
  local product = recipe.main_product or recipe.products[1]
  return product and prices.base(product.name) or 0
end

---@param entry cm.Entry
local function fallback_price(entry)
  local fallback = overrides.fallback_pricing
  local value
  if entry.source then
    value = fallback.upgrade
  elseif entry.resource then
    local units = prototypes.fluid[entry.resource] and fallback.fluid_extraction_units
      or fallback.item_extraction_units
    value = (prices.base(entry.resource) or 0) * units
  else
    value = product_value(entry.recipe) * fallback.recipe_value_units
  end
  return math.max(value, fallback.minimum)
end

-- The level an infinite upgrade's next purchase grants, counting what the wallet already bought.
---@param entry cm.Entry
---@return integer
function catalog.next_level(entry, w)
  local bought = w and w.levels and w.levels[entry.id] or 0
  return (entry.start_level or 1) + bought
end

-- PROG-05: a share of the cheapest vanilla technology that unlocks the recipe, or for an upgrade
-- the whole cost of the technology it copies (at the next level, for infinite ones). Starting
-- recipes, trigger technologies and extraction knowledge have no science cost to share.
---@param entry cm.Entry
---@param w? table the buying wallet, which sets an infinite upgrade's level
---@return integer
function catalog.price(entry, w)
  local override = overrides.catalog_prices[entry.tech]
  if override then
    return override
  end
  local price
  if entry.source then
    price = prices.tech_cost(entry.source, entry.infinite and catalog.next_level(entry, w) or nil)
  end
  for _, source in pairs(entry.recipe and sources[entry.recipe] or {}) do
    local cost = prices.tech_cost(source.tech)
    local share = cost and cost / source.share
    if share and (not price or share < price) then
      price = share
    end
  end
  price = (price or fallback_price(entry)) * settings.global["cm-price-multiplier"].value
  return math.max(1, math.floor(price + 0.5))
end

-- PROG-08: only the unowned contents count toward a bundle's price.
---@param bundle cm.Bundle
---@param owns fun(entry: cm.Entry): boolean
---@return integer
function catalog.bundle_price(bundle, owns)
  local total = 0
  for _, entry in pairs(bundle.entries) do
    if not owns(entry) then
      total = total + catalog.price(entry)
    end
  end
  return math.floor(total * (100 - bundle.discount) / 100)
end

-- What the raw materials consumed by making one `item` are worth, following the same recipes as
-- its production line.
---@param item string
---@param seen? table<string, boolean>
---@return number
function catalog.raw_cost(item, seen)
  ensure()
  seen = seen or {}
  local entry = makers[item]
  if not entry or seen[item] then
    return prices.base(item) or 0
  end
  seen[item] = true
  local recipe = prototypes.recipe[entry.recipe]
  if not recipe then
    return prices.base(item) or 0
  end
  ---@type number
  local made = 0
  for _, product in pairs(recipe.products) do
    if product.name == item then
      made = made + (product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2)
    end
  end
  ---@type number
  local cost = 0
  for _, ingredient in pairs(recipe.ingredients) do
    cost = cost + catalog.raw_cost(ingredient.name, seen) * ingredient.amount
  end
  seen[item] = nil
  return made > 0 and cost / made or prices.base(item) or 0
end

-- Every manufactured item with its value, raw-material cost and the recipe that makes it.
---@return { item: string, value: number, raw: number, entry: cm.Entry, seconds: number }[]
function catalog.margins()
  ensure()
  local list = {}
  for item, entry in pairs(makers) do
    local value = prices.base(item)
    local recipe = prototypes.recipe[entry.recipe]
    if value and recipe then
      ---@type number
      local made = 0
      for _, product in pairs(recipe.products) do
        if product.name == item then
          made = made + (product.amount or 1)
        end
      end
      table.insert(list, {
        item = item,
        value = value,
        raw = catalog.raw_cost(item),
        entry = entry,
        seconds = recipe.energy / math.max(1, made),
      })
    end
  end
  return list
end

-- Phase 1 saves recorded knowledge under hand-written ids that the generated catalog replaced.
local LEGACY_KNOWLEDGE = {
  ["iron-ore-mining"] = "extract-iron-ore",
  ["copper-ore-mining"] = "extract-copper-ore",
  ["coal-mining"] = "extract-coal",
  ["iron-smelting"] = "process-iron-plate",
  ["copper-smelting"] = "process-copper-plate",
}

-- Purchases are researched technologies, so they must be re-applied whenever the technology set
-- changes or a migration resets research.
---@param force LuaForce
function catalog.reapply(force, w)
  ensure()
  for old, new in pairs(LEGACY_KNOWLEDGE) do
    if w.owned.knowledge[old] then
      w.owned.knowledge[old] = nil
      w.owned.knowledge[new] = true
    end
  end
  for _, entry in pairs(entries) do
    local tech = force.technologies[entry.tech]
    if entry.infinite then
      local level = catalog.next_level(entry, w)
      if level > tech.level then
        tech.level = level
      end
    elseif
      (w.owned[entry.kind] and w.owned[entry.kind][entry.id])
      or (w.licensed and w.licensed[entry.tech])
    then
      tech.researched = true
    end
  end
end

return catalog

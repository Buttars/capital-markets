-- Generates one hidden technology per purchasable: extraction knowledge per raw resource, process
-- knowledge per refining recipe and one per assembled recipe. Runs in data-final-fixes so recipes
-- from every mod are covered; the control stage rebuilds the catalog from these technologies.
local overrides = require("shared.overrides")

local ITEM_TYPES = {}
for type in pairs(defines.prototypes.item) do
  table.insert(ITEM_TYPES, type)
end

local function find_item(name)
  for _, type in pairs(ITEM_TYPES) do
    local prototype = data.raw[type] and data.raw[type][name]
    if prototype then
      return prototype
    end
  end
end

local function icons_of(prototype)
  if not prototype then
    return nil
  end
  if prototype.icons then
    return table.deepcopy(prototype.icons)
  end
  if prototype.icon then
    return { { icon = prototype.icon, icon_size = prototype.icon_size or 64 } }
  end
end

local function results_of(recipe)
  return recipe.results or {}
end

local function main_product(recipe)
  if recipe.main_product and recipe.main_product ~= "" then
    return recipe.main_product
  end
  local first = results_of(recipe)[1]
  return first and first.name
end

local function product_icons(name)
  return icons_of(find_item(name)) or icons_of(data.raw.fluid[name])
end

local function recipe_icons(recipe)
  return icons_of(recipe)
    or product_icons(main_product(recipe) or "")
    or icons_of(data.raw.item["iron-gear-wheel"])
end

local function recipe_name(recipe)
  local product = main_product(recipe) or recipe.name
  return recipe.localised_name
    or {
      "?",
      { "recipe-name." .. recipe.name },
      { "item-name." .. product },
      { "fluid-name." .. product },
      { "entity-name." .. product },
    }
end

local function technology(name, icons, effects, localised_name)
  return {
    type = "technology",
    name = name,
    icons = icons,
    localised_name = localised_name,
    effects = effects,
    -- Never researched normally; the cost only satisfies the prototype schema.
    unit = { count = 1, time = 1, ingredients = { { "automation-science-pack", 1 } } },
    hidden = true,
  }
end

-- Categories an assembler or the character can craft count as assembly; anything else is a process.
local assembly = {}
local function add_categories(list)
  for _, category in pairs(list or {}) do
    assembly[category] = true
  end
end
for _, character in pairs(data.raw.character) do
  add_categories(character.crafting_categories)
end
for name, machine in pairs(data.raw["assembling-machine"]) do
  if name:find("^assembling%-machine") then
    add_categories(machine.crafting_categories)
  end
end

local unlocked = {}
for name, tech in pairs(data.raw.technology) do
  if not name:find("^cm%-") then
    for _, effect in pairs(tech.effects or {}) do
      if effect.type == "unlock-recipe" then
        unlocked[effect.recipe] = true
      end
    end
  end
end

-- Since 2.1 a recipe lists every category it can be crafted in; it defaults to crafting.
local function in_category(recipe, set)
  for _, category in pairs(recipe.categories or { "crafting" }) do
    if set[category] then
      return true
    end
  end
  return false
end

local techs = {}

-- The recycler mod's generated per-item recycling recipes are hidden, so the hidden check drops
-- them. Visible recycling such as scrap recycling is a process to buy, even when hand-craftable.
for name, recipe in pairs(data.raw.recipe) do
  local starts_enabled = recipe.enabled ~= false
  local candidate = (unlocked[name] or starts_enabled)
    and not recipe.hidden
    and not overrides.free_recipes[name]
    and not overrides.blocked_recipes[name]
    and not recipe.parameter
  if candidate then
    local effects = { { type = "unlock-recipe", recipe = name } }
    if in_category(recipe, assembly) and not in_category(recipe, { recycling = true }) then
      table.insert(
        techs,
        technology("cm-recipe-" .. name, recipe_icons(recipe), effects, recipe_name(recipe))
      )
    else
      table.insert(
        techs,
        technology(
          "cm-knowledge-process-" .. name,
          recipe_icons(recipe),
          effects,
          { "cm.knowledge-process", recipe_name(recipe) }
        )
      )
    end
  end
end

local extracted = {}
for _, resource in pairs(data.raw.resource) do
  local minable = resource.minable or {}
  local results = minable.results or (minable.result and { { name = minable.result } }) or {}
  for _, result in pairs(results) do
    local name = result.name or result[1]
    if name and not extracted[name] and not overrides.free_resources[name] then
      extracted[name] = true
      local is_fluid = data.raw.fluid[name] ~= nil
      table.insert(
        techs,
        technology(
          "cm-knowledge-extract-" .. name,
          product_icons(name),
          {},
          { "cm.knowledge-extract", { is_fluid and "fluid-name." .. name or "item-name." .. name } }
        )
      )
    end
  end
end

-- Upgrades: every vanilla technology with effects other than recipe unlocks (damage, stack sizes,
-- mining productivity, planet discovery, ...) gets a twin carrying just those effects. Infinite
-- technologies keep their level range and cost formula, so a level can be bought again and again.
local SKIPPED_EFFECTS = { ["unlock-recipe"] = true, ["nothing"] = true }
for name, tech in pairs(data.raw.technology) do
  if not name:find("^cm%-") then
    local effects = {}
    for _, effect in pairs(tech.effects or {}) do
      if not SKIPPED_EFFECTS[effect.type] then
        table.insert(effects, table.deepcopy(effect))
      end
    end
    if #effects > 0 then
      local base_name = name:gsub("%-%d+$", "")
      local level = name:match("%-(%d+)$")
      local infinite = tech.max_level == "infinite"
      local numbered = level ~= nil and not infinite
      -- A name ending in -<number> makes that number the technology's level, and Factorio rejects a
      -- series with gaps. A vanilla series can mix recipe-only levels (no twin) with modifier
      -- levels, so finite twins get a suffix to opt out; infinite twins need their level.
      local upgrade = technology(
        "cm-upgrade-" .. name .. (numbered and "-level" or ""),
        icons_of(tech) or icons_of(data.raw.item["iron-gear-wheel"]),
        effects,
        tech.localised_name
          or { "", { "technology-name." .. base_name }, numbered and (" " .. level) or "" }
      )
      upgrade.localised_description = tech.localised_description
        or { "technology-description." .. base_name }
      if infinite then
        upgrade.unit = table.deepcopy(tech.unit)
        upgrade.max_level = "infinite"
      end
      table.insert(techs, upgrade)
    end
  end
end

data:extend(techs)

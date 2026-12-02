-- What NPC factories know about the game: the vanilla technology tree (prerequisites, the recipes each
-- unlocks, its science cost) and which recipes a fresh game starts with. Players can't research these
-- technologies (the catalog replaces research), but NPCs play the game as designed. Derived from
-- prototypes on first use, so every client builds the same thing.
local overrides = require("shared.overrides")

local npc_data = {}

---@class cm.NpcTech
---@field name string
---@field prerequisites string[]
---@field unlocks string[] recipe names
---@field packs table<string, number> science packs per research unit
---@field units number research units; 0 for trigger technologies, which complete on their own

---@type table<string, cm.NpcTech>?
local techs = nil
---@type table<string, boolean>?
local starting = nil
---@type table<string, string>?
local maker_of = nil

---@param recipe LuaRecipePrototype
local function is_recycling(recipe)
  for _, category in pairs(recipe.categories) do
    if category == "recycling" then
      return true
    end
  end
  return false
end

local function build()
  techs, starting, maker_of = {}, {}, {}
  local unlocked = {}
  for name, tech in pairs(prototypes.technology) do
    if not name:find("^cm%-") and not tech.research_unit_count_formula then
      local prerequisites = {}
      for prerequisite in pairs(tech.prerequisites) do
        table.insert(prerequisites, prerequisite)
      end
      table.sort(prerequisites)
      local unlocks = {}
      for _, effect in pairs(tech.effects) do
        if effect.type == "unlock-recipe" then
          table.insert(unlocks, effect.recipe)
          unlocked[effect.recipe] = true
        end
      end
      local packs = {}
      for _, ingredient in pairs(tech.research_unit_ingredients) do
        packs[ingredient.name] = ingredient.amount
      end
      techs[name] = {
        name = name,
        prerequisites = prerequisites,
        unlocks = unlocks,
        packs = packs,
        units = tech.research_trigger and 0 or tech.research_unit_count,
      }
    end
  end
  for name, recipe in pairs(prototypes.recipe) do
    if not recipe.hidden and not recipe.parameter and not is_recycling(recipe) then
      if not unlocked[name] and not name:find("^cm%-") then
        starting[name] = true
      end
      for _, product in pairs(recipe.products) do
        -- Prefer the recipe named after the product, as the catalog does.
        if product.type == "item" and (not maker_of[product.name] or name == product.name) then
          maker_of[product.name] = name
        end
      end
    end
  end
end

---@return table<string, cm.NpcTech>
function npc_data.techs()
  if not techs then
    build()
  end
  return techs --[[@as table<string, cm.NpcTech>]]
end

---@return table<string, boolean> recipes a fresh game starts with
function npc_data.starting_recipes()
  if not starting then
    build()
  end
  return starting --[[@as table<string, boolean>]]
end

-- The recipe NPCs use to make an item.
---@param item string
---@return LuaRecipePrototype?
function npc_data.recipe_for(item)
  if not maker_of then
    build()
  end
  local name = (maker_of --[[@as table<string, string>]])[item]
  return name and prototypes.recipe[name] or nil
end

---@class cm.NpcInput
---@field name string
---@field per_unit number how many go into one unit of the product
---@field raw boolean mined by the factory itself rather than bought

---@type table<string, cm.NpcInput[]>
local inputs_of = {}

-- The item ingredients of an item's recipe, per unit made. Fluids are left out: NPC factories are
-- assumed to pump and process their own.
---@param item string
---@return cm.NpcInput[]
function npc_data.inputs(item)
  local cached = inputs_of[item]
  if cached then
    return cached
  end
  local list = {}
  local recipe = npc_data.recipe_for(item)
  local made = recipe and npc_data.made(recipe, item) or 0
  if recipe and made > 0 then
    for _, ingredient in pairs(recipe.ingredients) do
      if ingredient.type == "item" then
        table.insert(list, {
          name = ingredient.name,
          per_unit = ingredient.amount / made,
          raw = overrides.raw_values[ingredient.name] ~= nil,
        })
      end
    end
  end
  inputs_of[item] = list
  return list
end

-- How many of `item` one craft of its recipe makes, on average.
---@param recipe LuaRecipePrototype
---@param item string
---@return number
function npc_data.made(recipe, item)
  ---@type number
  local made = 0
  for _, product in pairs(recipe.products) do
    if product.name == item then
      local amount = product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2
      local shared = product.shared_probability
      local chance = (product.independent_probability or 1)
        * (shared and shared.max - shared.min or 1)
      made = made + amount * chance
    end
  end
  return made
end

return npc_data

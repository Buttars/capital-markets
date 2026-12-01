-- Shared by the data stage (to create the hidden technologies) and the control stage (prices).
-- All numbers are phase 1 placeholders until playtesting.
local catalog = {}

-- Starter post prices per unit, before the fee.
catalog.prices = {
  ["wood"] = 10,
  ["stone"] = 10,
  ["coal"] = 15,
  ["iron-ore"] = 15,
  ["copper-ore"] = 15,
  ["iron-plate"] = 35,
  ["copper-plate"] = 35,
}

-- kind "knowledge": `sells` lists raw resources it allows selling, `unlocks` the recipes it enables.
-- kind "recipes": unlocks the recipe named by `id`.
catalog.entries = {
  {
    kind = "knowledge",
    id = "iron-ore-mining",
    price = 2000,
    icon = "iron-ore",
    sells = { "iron-ore" },
  },
  {
    kind = "knowledge",
    id = "copper-ore-mining",
    price = 2000,
    icon = "copper-ore",
    sells = { "copper-ore" },
  },
  { kind = "knowledge", id = "coal-mining", price = 1500, icon = "coal", sells = { "coal" } },
  {
    kind = "knowledge",
    id = "iron-smelting",
    price = 3000,
    icon = "iron-plate",
    unlocks = { "iron-plate" },
  },
  {
    kind = "knowledge",
    id = "copper-smelting",
    price = 3000,
    icon = "copper-plate",
    unlocks = { "copper-plate" },
  },
  { kind = "recipes", id = "stone-furnace", price = 400 },
  { kind = "recipes", id = "iron-gear-wheel", price = 800 },
  { kind = "recipes", id = "burner-mining-drill", price = 1500 },
}

catalog.by_tech = {}
catalog.sale_knowledge = {}

for _, entry in pairs(catalog.entries) do
  if entry.kind == "knowledge" then
    entry.tech = "cm-knowledge-" .. entry.id
  else
    entry.tech = "cm-recipe-" .. entry.id
    entry.unlocks = { entry.id }
  end
  entry.unlocks = entry.unlocks or {}
  entry.sells = entry.sells or {}
  entry.icon = entry.icon or entry.id
  catalog.by_tech[entry.tech] = entry
  for _, item in pairs(entry.sells) do
    catalog.sale_knowledge[item] = entry
  end
end

return catalog

-- Hand-tuned data shared by both stages. All numbers are placeholders until playtesting.
local overrides = {}

-- Recipes that start unlocked and never appear in the catalog. The export terminal is here so a
-- team can sell from the start; the import terminal and remote terminal are upgrades to buy.
overrides.free_recipes = { ["wooden-chest"] = true, ["cm-export-terminal"] = true }

-- Resources anyone may sell without extraction knowledge.
overrides.free_resources = { ["wood"] = true, ["stone"] = true }

-- Anchors for price derivation, in credits per item or per fluid unit. Everything else is derived
-- from recipes; anything that is neither here nor craftable has no price and cannot be traded.
overrides.raw_values = {
  ["wood"] = 10,
  ["stone"] = 10,
  ["coal"] = 15,
  ["iron-ore"] = 15,
  ["copper-ore"] = 15,
  ["uranium-ore"] = 60,
  ["raw-fish"] = 20,
  ["crude-oil"] = 0.3,
  ["water"] = 0.01,
  ["steam"] = 0.02,
  -- Space Age
  ["scrap"] = 5,
  ["calcite"] = 20,
  ["tungsten-ore"] = 40,
  ["holmium-ore"] = 60,
  ["yumako"] = 10,
  ["jellynut"] = 10,
  ["spoilage"] = 1,
  ["carbonic-asteroid-chunk"] = 20,
  ["metallic-asteroid-chunk"] = 20,
  ["oxide-asteroid-chunk"] = 20,
  ["lava"] = 0.05,
  ["lithium-brine"] = 0.5,
  ["fluorine"] = 0.5,
  ["sulfuric-acid"] = 0.3,
  ["ammonia"] = 0.2,
}

-- Final base prices that replace derived ones, in whole credits.
---@type table<string, integer>
overrides.base_prices = {}

-- Catalog prices that replace derived ones, keyed by technology name, in whole credits.
---@type table<string, integer>
overrides.catalog_prices = {}

-- Catalog prices for purchases with no science cost to derive from: starting recipes, trigger
-- technologies and extraction knowledge. Multiples of the product's base price, before
-- cm-price-multiplier. Fluids are worth a fraction of a credit per unit, hence the larger factor.
overrides.fallback_pricing = {
  recipe_value_units = 5,
  item_extraction_units = 100,
  fluid_extraction_units = 10000,
  minimum = 250,
  -- Upgrades whose technology has no science cost (trigger technologies), in credits.
  upgrade = 1000,
}

-- Discount percent for the per-technology bundles generated when cm-auto-bundles is on.
overrides.auto_bundle_discount = 10

-- Items listed on the starter post panel, in display order.
overrides.post_display = {
  "wood",
  "stone",
  "coal",
  "iron-ore",
  "copper-ore",
  "iron-plate",
  "copper-plate",
}

-- Curated specialization packs. Entries that don't exist in the current game are skipped.
overrides.bundles = {
  {
    id = "smelter",
    discount = 20,
    techs = {
      "cm-knowledge-extract-iron-ore",
      "cm-knowledge-extract-copper-ore",
      "cm-knowledge-process-iron-plate",
      "cm-knowledge-process-copper-plate",
      "cm-recipe-stone-furnace",
    },
  },
  {
    id = "steel-mill",
    discount = 20,
    techs = {
      "cm-knowledge-extract-iron-ore",
      "cm-knowledge-process-iron-plate",
      "cm-knowledge-process-steel-plate",
      "cm-recipe-steel-furnace",
    },
  },
  {
    id = "logistics",
    discount = 15,
    techs = {
      "cm-recipe-transport-belt",
      "cm-recipe-underground-belt",
      "cm-recipe-splitter",
      "cm-recipe-burner-inserter",
      "cm-recipe-inserter",
    },
  },
  {
    id = "basic-electricity",
    discount = 15,
    techs = {
      "cm-recipe-offshore-pump",
      "cm-recipe-pipe",
      "cm-recipe-boiler",
      "cm-recipe-steam-engine",
      "cm-recipe-small-electric-pole",
    },
  },
  {
    id = "electronics",
    discount = 15,
    techs = {
      "cm-recipe-copper-cable",
      "cm-recipe-electronic-circuit",
      "cm-recipe-assembling-machine-1",
      "cm-recipe-small-electric-pole",
    },
  },
  {
    id = "oil-baron",
    discount = 25,
    techs = {
      "cm-knowledge-extract-crude-oil",
      "cm-knowledge-process-basic-oil-processing",
      "cm-knowledge-process-advanced-oil-processing",
      "cm-knowledge-process-plastic-bar",
      "cm-knowledge-process-sulfur",
      "cm-recipe-pumpjack",
      "cm-recipe-oil-refinery",
      "cm-recipe-chemical-plant",
    },
  },
  {
    id = "miner",
    discount = 20,
    techs = {
      "cm-recipe-burner-mining-drill",
      "cm-recipe-electric-mining-drill",
      "cm-knowledge-extract-coal",
      "cm-knowledge-extract-iron-ore",
      "cm-knowledge-extract-copper-ore",
    },
  },
  {
    id = "automation",
    discount = 15,
    techs = {
      "cm-recipe-assembling-machine-1",
      "cm-recipe-inserter",
      "cm-recipe-long-handed-inserter",
      "cm-recipe-iron-gear-wheel",
    },
  },
  {
    id = "storage",
    discount = 10,
    techs = {
      "cm-recipe-iron-chest",
      "cm-recipe-steel-chest",
      "cm-recipe-storage-tank",
    },
  },
  {
    id = "rail-logistics",
    discount = 20,
    techs = {
      "cm-recipe-rail",
      "cm-recipe-locomotive",
      "cm-recipe-cargo-wagon",
      "cm-recipe-fluid-wagon",
      "cm-recipe-train-stop",
      "cm-recipe-rail-signal",
      "cm-recipe-rail-chain-signal",
    },
  },
  {
    id = "power-grid",
    discount = 15,
    techs = {
      "cm-recipe-medium-electric-pole",
      "cm-recipe-big-electric-pole",
      "cm-recipe-substation",
    },
  },
  {
    id = "solar",
    discount = 20,
    techs = {
      "cm-recipe-solar-panel",
      "cm-recipe-accumulator",
    },
  },
  {
    id = "fast-logistics",
    discount = 15,
    techs = {
      "cm-recipe-fast-transport-belt",
      "cm-recipe-fast-underground-belt",
      "cm-recipe-fast-splitter",
      "cm-recipe-fast-inserter",
    },
  },
  {
    id = "advanced-circuits",
    discount = 20,
    techs = {
      "cm-knowledge-process-plastic-bar",
      "cm-knowledge-process-sulfur",
      "cm-recipe-advanced-circuit",
    },
  },
  {
    id = "defense",
    discount = 15,
    techs = {
      "cm-recipe-gun-turret",
      "cm-recipe-firearm-magazine",
      "cm-recipe-piercing-rounds-magazine",
      "cm-recipe-stone-wall",
      "cm-recipe-gate",
    },
  },
  {
    id = "engines",
    discount = 20,
    techs = {
      "cm-recipe-engine-unit",
      "cm-recipe-electric-engine-unit",
      "cm-knowledge-process-lubricant",
    },
  },
  {
    id = "cracking",
    discount = 20,
    techs = {
      "cm-knowledge-process-heavy-oil-cracking",
      "cm-knowledge-process-light-oil-cracking",
      "cm-knowledge-process-solid-fuel-from-light-oil",
      "cm-knowledge-process-solid-fuel-from-heavy-oil",
      "cm-knowledge-process-solid-fuel-from-petroleum-gas",
      "cm-knowledge-process-lubricant",
    },
  },
  {
    id = "modules",
    discount = 15,
    techs = {
      "cm-recipe-speed-module",
      "cm-recipe-productivity-module",
      "cm-recipe-efficiency-module",
      "cm-recipe-beacon",
    },
  },
  {
    id = "robotics",
    discount = 20,
    techs = {
      "cm-recipe-flying-robot-frame",
      "cm-recipe-construction-robot",
      "cm-recipe-logistic-robot",
      "cm-recipe-roboport",
      "cm-recipe-active-provider-chest",
      "cm-recipe-passive-provider-chest",
      "cm-recipe-storage-chest",
      "cm-recipe-buffer-chest",
      "cm-recipe-requester-chest",
    },
  },
  {
    id = "nuclear",
    discount = 25,
    techs = {
      "cm-knowledge-extract-uranium-ore",
      "cm-knowledge-process-uranium-processing",
      "cm-knowledge-process-kovarex-enrichment-process",
      "cm-knowledge-process-nuclear-fuel-reprocessing",
      "cm-recipe-centrifuge",
      "cm-recipe-uranium-fuel-cell",
      "cm-recipe-nuclear-reactor",
      "cm-recipe-heat-exchanger",
      "cm-recipe-heat-pipe",
      "cm-recipe-steam-turbine",
    },
  },
  -- Space Age. Bundles with fewer than two existing parts are skipped, so these vanish without it.
  {
    id = "vulcanus-foundry",
    discount = 20,
    techs = {
      "cm-recipe-foundry",
      "cm-knowledge-extract-tungsten-ore",
      "cm-knowledge-extract-calcite",
      "cm-knowledge-process-iron-ore-melting",
      "cm-knowledge-process-copper-ore-melting",
      "cm-knowledge-process-casting-iron",
      "cm-knowledge-process-casting-copper",
      "cm-knowledge-process-casting-steel",
      "cm-knowledge-process-tungsten-plate",
      "cm-recipe-tungsten-carbide",
    },
  },
  {
    id = "fulgora-recycling",
    discount = 20,
    techs = {
      "cm-recipe-recycler",
      "cm-knowledge-extract-scrap",
      "cm-knowledge-process-scrap-recycling",
      "cm-knowledge-process-holmium-solution",
      "cm-recipe-holmium-plate",
      "cm-recipe-electromagnetic-plant",
      "cm-knowledge-process-superconductor",
    },
  },
  {
    id = "gleba-agriculture",
    discount = 20,
    techs = {
      "cm-recipe-agricultural-tower",
      "cm-recipe-biochamber",
      "cm-recipe-yumako-processing",
      "cm-recipe-jellynut-processing",
      "cm-recipe-nutrients-from-spoilage",
      "cm-knowledge-process-bioflux",
    },
  },
  {
    id = "aquilo-cryogenics",
    discount = 20,
    techs = {
      "cm-recipe-cryogenic-plant",
      "cm-knowledge-extract-lithium-brine",
      "cm-knowledge-extract-fluorine",
      "cm-knowledge-process-lithium",
      "cm-knowledge-process-lithium-plate",
      "cm-knowledge-process-fluoroketone",
    },
  },
  {
    id = "space-platform",
    discount = 20,
    techs = {
      "cm-recipe-space-platform-foundation",
      "cm-recipe-space-platform-starter-pack",
      "cm-recipe-cargo-bay",
      "cm-recipe-thruster",
      "cm-recipe-asteroid-collector",
      "cm-recipe-crusher",
    },
  },
}

return overrides

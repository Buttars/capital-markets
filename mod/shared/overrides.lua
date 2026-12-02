-- Hand-tuned data shared by both stages. All numbers are placeholders until playtesting.
local overrides = {}

-- Recipes that start unlocked and never appear in the catalog. The export terminal is here so a
-- team can sell from the start; the import terminal and remote terminal are upgrades to buy.
overrides.free_recipes = { ["wooden-chest"] = true, ["cm-export-terminal"] = true }

-- PROTO-01: recipes that are never craftable and never in the catalog. Science has no use in the
-- factory; it's sold for standing instead.
overrides.blocked_recipes = { lab = true, biolab = true }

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

-- MKT-05: each quality level multiplies an item's normal price by (1 + premium), so at 1 a rare
-- item (level 2) is worth 4x normal and legendary (level 5) 32x, roughly tracking how much harder
-- each tier is to make.
overrides.quality_premium = 1

-- Order-book pricing model: units NPCs buy or sell per item per minute, before scaling up for
-- more valuable goods (which have deeper markets).
overrides.npc_depth_per_minute = 200

-- Banking (BANK-01..06). The credit score runs 0-100 and starts at `score_start`; each input moves
-- it by the amount given, and net worth adds up to `worth_points` on a log scale. The credit limit
-- is `credit_per_point` for each point above `score_floor`.
overrides.bank = {
  score_start = 50,
  on_time = 2,
  on_time_max = 25,
  missed = -10,
  contract_done = 3,
  contract_done_max = 15,
  contract_failed = -15,
  worth_points = 10,
  score_floor = 20,
  credit_per_point = 250,
  -- A term loan can be up to this many times the credit limit.
  term_loan_multiple = 2,
  -- Missed installments outstanding at once before new purchases freeze.
  freeze_after = 3,
}

-- SCI-01: standing earned per science pack sold, more for later colors.
overrides.science_standing = {
  ["automation-science-pack"] = 1,
  ["logistic-science-pack"] = 2,
  ["military-science-pack"] = 3,
  ["chemical-science-pack"] = 4,
  ["production-science-pack"] = 6,
  ["utility-science-pack"] = 6,
  ["space-science-pack"] = 10,
  ["metallurgic-science-pack"] = 8,
  ["electromagnetic-science-pack"] = 8,
  ["agricultural-science-pack"] = 8,
  ["cryogenic-science-pack"] = 12,
  ["promethium-science-pack"] = 20,
}

-- SCI-03: customer tiers by standing. Each raises the price and demand depth of that team's sales
-- and cuts its trading fees (MKT-11). Tier 0 is everyone with less standing than tier 1.
overrides.customer_tiers = {
  { threshold = 0, price = 1, depth = 1, fee_discount = 0 },
  { threshold = 200, price = 1.05, depth = 1.5, fee_discount = 0.2 },
  { threshold = 2000, price = 1.1, depth = 2, fee_discount = 0.4 },
  { threshold = 20000, price = 1.2, depth = 3, fee_discount = 0.6 },
}

-- SCI-06: fresh spoilable science sells for up to this much more (0.5 = +50% when fully fresh).
overrides.freshness_premium = 0.5

-- CON-01..05: the contract board. Each kind aims for a reward budget at tier 1, scaled up per tier.
overrides.contracts = {
  board_size = 6,
  board_minutes = 20,
  post_seconds = 60,
  deposit = 0.1,
  bulk_share = 0.35,
  min_value = 5,
  supply = { budget = 3000, tier_scale = 3, premium = 1.3, min_minutes = 10, max_minutes = 20 },
  bulk = { budget = 12000, tier_scale = 3, premium = 1.2, min_minutes = 30, max_minutes = 45 },
  interplanetary = {
    budget = 20000,
    tier_scale = 3,
    premium = 1.6,
    min_minutes = 40,
    max_minutes = 60,
  },
  interplanetary_share = 0.3,
  -- Courier contracts (Space Age): carry a sealed cargo lot between planets. The deposit is its
  -- declared value; the fee is a share of it.
  courier = {
    value = 20000,
    fee = 0.15,
    min_units = 5,
    max_units = 20,
    min_minutes = 40,
    max_minutes = 60,
  },
  courier_share = 0.25,
}

-- MKT-12: the least NPC trade per item per minute (before scaling for value) that order book depth
-- and market moves assume, even for an item NPCs aren't trading.
overrides.npc = { rate_per_minute = 60 }

-- Supply-chain ripples never move an equilibrium more than this factor either way.
overrides.ripple_limit = 2

-- War economy (scripts/war.lua): what counts as war goods, and how evolution and recent losses of
-- military buildings raise their prices on a planet's market.
overrides.war = {
  item_types = { ammo = true, ["repair-tool"] = true },
  placed_types = {
    ["ammo-turret"] = true,
    ["electric-turret"] = true,
    ["fluid-turret"] = true,
    ["artillery-turret"] = true,
    wall = true,
    gate = true,
    ["land-mine"] = true,
  },
  items = {
    grenade = true,
    ["cluster-grenade"] = true,
    ["defender-capsule"] = true,
    ["distractor-capsule"] = true,
    ["destroyer-capsule"] = true,
  },
  evolution = 0.5,
  per_loss = 0.02,
  max_losses = 25,
  loss_minutes = 10,
  announce_above = 1.2,
}

-- Experimental terminals: the bulk terminal's minimum lot and the share of sales it gets back, the
-- express terminal's surcharge, and the bonus a contract dock adds to what it delivers.
overrides.experimental =
  { bulk_lot = 500, bulk_bonus = 0.04, express_surcharge = 0.1, dock_bonus = 0.1 }

-- MKT-16: buyers on the Global Exchange pay more than any one planet's, which is what makes
-- shipping goods to orbit worth it.
overrides.market_premium = { global = 1.25 }

-- Production lines: one bundle per product, holding every recipe, process and extraction knowledge in
-- its supply chain, so a team can specialize in making something worth selling. Products a game
-- doesn't have are skipped.
overrides.product_lines = {
  "steel-plate",
  "electronic-circuit",
  "advanced-circuit",
  "processing-unit",
  "plastic-bar",
  "sulfur",
  "battery",
  "explosives",
  "engine-unit",
  "electric-engine-unit",
  "flying-robot-frame",
  "low-density-structure",
  "rocket-fuel",
  "solar-panel",
  "accumulator",
  "concrete",
  "piercing-rounds-magazine",
  "uranium-fuel-cell",
  -- Space Age
  "tungsten-carbide",
  "holmium-plate",
  "superconductor",
  "supercapacitor",
  "carbon-fiber",
  "lithium-plate",
  "quantum-processor",
}
overrides.product_line_discount = 20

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
      "cm-recipe-train-stop",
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
      "cm-recipe-submachine-gun",
      "cm-recipe-light-armor",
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
      "cm-recipe-roboport",
      "cm-recipe-passive-provider-chest",
      "cm-recipe-storage-chest",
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
  -- Tiers. Each builds on the one before; owned parts are free, so buying a tier after the
  -- previous costs only what's new.
  {
    id = "automation-2",
    discount = 15,
    techs = {
      "cm-recipe-assembling-machine-2",
      "cm-recipe-fast-inserter",
      "cm-recipe-steel-furnace",
    },
  },
  {
    id = "automation-3",
    discount = 20,
    techs = {
      "cm-recipe-assembling-machine-3",
      "cm-recipe-bulk-inserter",
      "cm-recipe-electric-furnace",
    },
  },
  {
    id = "express-logistics",
    discount = 20,
    techs = {
      "cm-recipe-express-transport-belt",
      "cm-recipe-express-underground-belt",
      "cm-recipe-express-splitter",
    },
  },
  {
    id = "turbo-logistics",
    discount = 20,
    techs = {
      "cm-knowledge-process-turbo-transport-belt",
      "cm-knowledge-process-turbo-underground-belt",
      "cm-knowledge-process-turbo-splitter",
    },
  },
  {
    id = "rails-2",
    discount = 15,
    techs = {
      "cm-recipe-rail-signal",
      "cm-recipe-rail-chain-signal",
      "cm-recipe-fluid-wagon",
    },
  },
  { id = "rails-3", discount = 15, techs = { "cm-recipe-rail-ramp", "cm-recipe-rail-support" } },
  {
    id = "defense-2",
    discount = 15,
    techs = {
      "cm-recipe-piercing-rounds-magazine",
      "cm-recipe-heavy-armor",
      "cm-recipe-grenade",
      "cm-recipe-shotgun",
      "cm-recipe-shotgun-shell",
      "cm-recipe-land-mine",
    },
  },
  {
    id = "defense-3",
    discount = 20,
    techs = {
      "cm-recipe-laser-turret",
      "cm-recipe-flamethrower-turret",
      "cm-knowledge-process-flamethrower-ammo",
      "cm-recipe-uranium-rounds-magazine",
      "cm-recipe-rocket-launcher",
      "cm-recipe-rocket",
      "cm-recipe-explosive-rocket",
      "cm-recipe-cluster-grenade",
      "cm-recipe-defender-capsule",
      "cm-recipe-distractor-capsule",
      "cm-recipe-destroyer-capsule",
    },
  },
  {
    id = "artillery",
    discount = 20,
    techs = {
      "cm-recipe-artillery-turret",
      "cm-recipe-artillery-shell",
      "cm-recipe-artillery-wagon",
    },
  },
  {
    id = "armor",
    discount = 15,
    techs = {
      "cm-recipe-modular-armor",
      "cm-recipe-power-armor",
      "cm-recipe-power-armor-mk2",
      "cm-recipe-personal-roboport-equipment",
      "cm-recipe-solar-panel-equipment",
      "cm-recipe-battery-equipment",
      "cm-recipe-exoskeleton-equipment",
      "cm-recipe-night-vision-equipment",
      "cm-recipe-energy-shield-equipment",
      "cm-recipe-personal-laser-defense-equipment",
      "cm-recipe-fission-reactor-equipment",
    },
  },
  {
    id = "modules-2",
    discount = 15,
    techs = {
      "cm-recipe-speed-module-2",
      "cm-recipe-productivity-module-2",
      "cm-recipe-efficiency-module-2",
    },
  },
  {
    id = "modules-3",
    discount = 20,
    techs = {
      "cm-recipe-speed-module-3",
      "cm-recipe-productivity-module-3",
      "cm-recipe-efficiency-module-3",
    },
  },
  {
    id = "logistic-robots",
    discount = 20,
    techs = {
      "cm-recipe-logistic-robot",
      "cm-recipe-requester-chest",
      "cm-recipe-buffer-chest",
      "cm-recipe-active-provider-chest",
    },
  },
  {
    id = "vehicles",
    discount = 15,
    techs = { "cm-recipe-car", "cm-recipe-tank", "cm-recipe-spidertron" },
  },
}

return overrides

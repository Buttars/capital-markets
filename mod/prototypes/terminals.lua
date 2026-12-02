require("circuit-connector-sprites")
local util = require("util")

local function tinted_icons(prototype, tint)
  local icons = prototype.icons and table.deepcopy(prototype.icons)
    or { { icon = prototype.icon, icon_size = prototype.icon_size or 64 } }
  for _, icon in pairs(icons) do
    icon.tint = tint
  end
  return icons
end

-- A 2x2 container built from a vanilla chest scaled up and tinted, until custom art exists.
local function container(name, base, tint, inventory_size)
  local entity = table.deepcopy(data.raw.container[base])
  entity.name = name
  entity.minable = { mining_time = 0.5, result = name }
  entity.fast_replaceable_group = nil
  entity.next_upgrade = nil
  entity.circuit_connector = nil
  entity.circuit_wire_max_distance = 0
  entity.inventory_size = inventory_size
  entity.collision_box = { { -0.9, -0.9 }, { 0.9, 0.9 } }
  entity.selection_box = { { -1, -1 }, { 1, 1 } }
  entity.icons = tinted_icons(entity, tint)
  entity.icon = nil

  local layers = entity.picture.layers or { entity.picture }
  for _, layer in pairs(layers) do
    layer.scale = (layer.scale or 1) * 2
    if layer.shift then
      layer.shift = { layer.shift[1] * 2, layer.shift[2] * 2 }
    end
    if not layer.draw_as_shadow then
      layer.tint = tint
    end
  end
  return entity
end

-- Lets a terminal be wired: it reads out its contents like any chest, and its input signals set
-- stock targets (scripts/terminal_circuits.lua). Vanilla's chest connector, moved for the 2x2 body.
local function wire(entity)
  -- Both globals come from core's circuit-connector-sprites, required above.
  ---@diagnostic disable-next-line: undefined-global
  local template = universal_connector_template
  entity.circuit_connector = circuit_connector_definitions.create_vector(template, {
    {
      variation = 26,
      main_offset = util.by_pixel(6, 11),
      shadow_offset = util.by_pixel(15, 15),
      show_shadow = true,
    },
  })
  entity.circuit_wire_max_distance = default_circuit_wire_max_distance
  return entity
end

local function item(name, entity, order)
  return {
    type = "item",
    name = name,
    icons = entity.icons,
    subgroup = "storage",
    order = "z[capital-markets]-" .. order,
    place_result = name,
    stack_size = 10,
  }
end

-- Enabled here so the catalog generator in data-final-fixes treats them as starting recipes; it then
-- disables them and makes them purchasable like every other recipe.
local function recipe(name, ingredients)
  local list = {}
  for ingredient, amount in pairs(ingredients) do
    table.insert(list, { type = "item", name = ingredient, amount = amount })
  end
  return {
    type = "recipe",
    name = name,
    enabled = true,
    energy_required = 2,
    ingredients = list,
    results = { { type = "item", name = name, amount = 1 } },
  }
end

local starter = container("cm-starter-post", "steel-chest", { r = 1, g = 0.8, b = 0.35 }, 32)
starter.minable = nil

local export =
  wire(container("cm-export-terminal", "iron-chest", { r = 0.45, g = 1, b = 0.45 }, 32))
local import = wire(container("cm-import-terminal", "iron-chest", { r = 0.45, g = 0.7, b = 1 }, 32))
local junker = container("cm-junker", "wooden-chest", { r = 0.7, g = 0.55, b = 0.45 }, 16)

local fluid = table.deepcopy(data.raw["storage-tank"]["storage-tank"])
fluid.name = "cm-fluid-terminal"
fluid.minable = { mining_time = 0.5, result = "cm-fluid-terminal" }
fluid.fast_replaceable_group = nil
fluid.next_upgrade = nil
fluid.icons = tinted_icons(fluid, { r = 0.8, g = 0.5, b = 1 })
fluid.icon = nil

-- Opens the market anywhere while carried. A radar tinted gold until custom art exists.
local radar = data.raw.item["radar"]
local remote = {
  type = "item",
  name = "cm-remote-terminal",
  icons = tinted_icons(radar, { r = 1, g = 0.8, b = 0.35 }),
  subgroup = "storage",
  order = "z[capital-markets]-e",
  stack_size = 1,
}

local shortcut = {
  type = "shortcut",
  name = "cm-open-market",
  action = "lua",
  associated_control_input = "cm-toggle-market",
  icons = remote.icons,
  small_icons = remote.icons,
  order = "z[capital-markets]",
}

data:extend({
  starter,
  export,
  import,
  junker,
  fluid,
  item("cm-export-terminal", export, "a"),
  item("cm-import-terminal", import, "b"),
  item("cm-fluid-terminal", fluid, "c"),
  item("cm-junker", junker, "d"),
  recipe("cm-export-terminal", { wood = 20, stone = 20 }),
  recipe("cm-import-terminal", { wood = 20, stone = 20 }),
  recipe("cm-junker", { wood = 10, stone = 10 }),
  recipe("cm-fluid-terminal", { ["iron-plate"] = 10, stone = 20 }),
  remote,
  shortcut,
  recipe("cm-remote-terminal", { wood = 10, ["iron-plate"] = 5 }),
})

-- MKT-16: the Global Exchange is reached from orbit. With Space Age that's this terminal, which
-- can only be built on a space platform (zero gravity); the base game sells by rocket instead.
if mods["space-age"] then
  local orbital =
    wire(container("cm-orbital-exchange", "steel-chest", { r = 0.8, g = 0.55, b = 1 }, 48))
  orbital.surface_conditions = { { property = "gravity", max = 0 } }
  local crate = data.raw.item["steel-chest"]
  data:extend({
    {
      type = "item",
      name = "cm-sealed-cargo",
      icons = tinted_icons(crate, { r = 0.9, g = 0.75, b = 0.4 }),
      subgroup = "storage",
      order = "z[capital-markets]-y",
      stack_size = 10,
      hidden_in_factoriopedia = true,
    },
  })
  data:extend({
    orbital,
    item("cm-orbital-exchange", orbital, "f"),
    recipe("cm-orbital-exchange", {
      ["steel-plate"] = 20,
      ["electronic-circuit"] = 20,
      ["low-density-structure"] = 5,
    }),
  })
end

-- Experimental terminals, each a variant with a trade-off (see scripts/terminals.lua).
if settings.startup["cm-experimental-terminals"].value then
  local bulk =
    wire(container("cm-bulk-terminal", "steel-chest", { r = 0.35, g = 0.85, b = 0.75 }, 96))
  local express =
    wire(container("cm-express-terminal", "iron-chest", { r = 1, g = 0.5, b = 0.3 }, 32))
  local dock =
    wire(container("cm-contract-dock", "iron-chest", { r = 0.95, g = 0.95, b = 0.5 }, 48))
  data:extend({
    bulk,
    express,
    dock,
    item("cm-bulk-terminal", bulk, "g"),
    item("cm-express-terminal", express, "h"),
    item("cm-contract-dock", dock, "i"),
    recipe("cm-bulk-terminal", { ["steel-plate"] = 20, ["iron-gear-wheel"] = 20 }),
    recipe("cm-express-terminal", { ["iron-plate"] = 20, ["electronic-circuit"] = 10 }),
    recipe("cm-contract-dock", { ["iron-plate"] = 20, ["stone-brick"] = 20 }),
  })
end

-- MP-05: physical currency, only with cm-currency = coins.
if settings.startup["cm-currency"].value == "coins" then
  local coin = data.raw.item["coin"] or data.raw.item["iron-plate"]
  data:extend({
    {
      type = "item",
      name = "cm-coin",
      icons = {
        { icon = coin.icon, icon_size = coin.icon_size or 64, tint = { r = 1, g = 0.85, b = 0.4 } },
      },
      subgroup = "storage",
      order = "z[capital-markets]-z",
      stack_size = 10000,
    },
  })
end

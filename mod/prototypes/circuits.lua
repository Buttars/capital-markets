-- The market combinator (a constant combinator the script writes to) and the virtual signals it
-- uses. Placeholder art: tinted vanilla graphics until custom art exists.
local function tinted(icons, tint)
  local copy = table.deepcopy(icons)
  for _, icon in pairs(copy) do
    icon.tint = tint
  end
  return copy
end

local coin = data.raw.item["coin"] or data.raw.item["iron-plate"]
local coin_icons = (coin.icons or { { icon = coin.icon, icon_size = coin.icon_size or 64 } }) --[[@as data.IconData[] ]]

local function signal(name, tint, order)
  return {
    type = "virtual-signal",
    name = name,
    icons = tinted(coin_icons, tint),
    subgroup = "virtual-signal",
    order = "z[capital-markets]-" .. order,
  }
end

local combinator = table.deepcopy(data.raw["constant-combinator"]["constant-combinator"])
local combinator_item = data.raw.item["constant-combinator"]
combinator.name = "cm-market-combinator"
combinator.minable = { mining_time = 0.1, result = "cm-market-combinator" }
combinator.fast_replaceable_group = nil
combinator.next_upgrade = nil
combinator.icons = tinted(
  combinator_item.icons
    or { { icon = combinator_item.icon, icon_size = combinator_item.icon_size or 64 } },
  { r = 1, g = 0.8, b = 0.35 }
)
combinator.icon = nil

data:extend({
  signal("cm-balance", { r = 1, g = 0.85, b = 0.4 }, "a"),
  signal("cm-loan", { r = 1, g = 0.45, b = 0.4 }, "b"),
  signal("cm-quantity", { r = 0.5, g = 0.8, b = 1 }, "c"),
  combinator,
  {
    type = "item",
    name = "cm-market-combinator",
    icons = combinator.icons,
    subgroup = "circuit-network",
    order = "z[capital-markets]",
    place_result = "cm-market-combinator",
    stack_size = 50,
  },
  -- Enabled so the catalog generator makes it a purchasable recipe, like the terminals.
  {
    type = "recipe",
    name = "cm-market-combinator",
    enabled = true,
    energy_required = 1,
    ingredients = {
      { type = "item", name = "copper-cable", amount = 5 },
      { type = "item", name = "electronic-circuit", amount = 2 },
    },
    results = { { type = "item", name = "cm-market-combinator", amount = 1 } },
  },
})

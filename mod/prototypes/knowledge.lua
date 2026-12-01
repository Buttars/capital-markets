local catalog = require("shared.catalog")

-- Purchases are hidden technologies so that force.reset_technology_effects() (run by migrations and
-- other mods) re-applies them instead of wiping recipes enabled directly by script.
for _, entry in pairs(catalog.entries) do
  local icon_item = data.raw.item[entry.icon]
  local effects = {}
  for _, recipe in pairs(entry.unlocks) do
    table.insert(effects, { type = "unlock-recipe", recipe = recipe })
  end

  data:extend({
    {
      type = "technology",
      name = entry.tech,
      icon = icon_item.icon,
      icon_size = icon_item.icon_size or 64,
      effects = effects,
      -- Never researched normally; the cost only satisfies the prototype schema.
      unit = { count = 1, time = 1, ingredients = { { "automation-science-pack", 1 } } },
      hidden = true,
      localised_name = entry.kind == "recipes"
          and { "?", { "recipe-name." .. entry.id }, { "item-name." .. entry.id } }
        or nil,
    },
  })
end

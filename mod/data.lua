require("prototypes.terminals")

-- Placeholder art: the vanilla coin icon until custom graphics exist.
local coin = data.raw.item["coin"] or data.raw.item["iron-plate"]

-- Solid colors for the price chart, tinted from the game's white square.
local function swatch(name, tint)
  return {
    type = "sprite",
    name = name,
    filename = "__core__/graphics/white-square.png",
    size = 10,
    tint = tint,
    flags = { "gui" },
  }
end

data:extend({
  {
    type = "sprite",
    name = "cm-credits",
    filename = coin.icon,
    size = coin.icon_size or 64,
    flags = { "gui-icon" },
  },
  swatch("cm-chart-up", { r = 0.35, g = 0.85, b = 0.4 }),
  swatch("cm-chart-down", { r = 0.9, g = 0.3, b = 0.3 }),
  swatch("cm-chart-volume", { r = 0.45, g = 0.55, b = 0.7 }),
  swatch("cm-chart-base", { r = 0.8, g = 0.8, b = 0.5 }),
  {
    type = "custom-input",
    name = "cm-toggle-market",
    key_sequence = "SHIFT + M",
    consuming = "none",
  },
})

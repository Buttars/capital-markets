require("prototypes.starter-post")
require("prototypes.knowledge")

-- Placeholder art: the vanilla coin icon until custom graphics exist.
local coin = data.raw.item["coin"] or data.raw.item["iron-plate"]

data:extend({
  {
    type = "sprite",
    name = "cm-credits",
    filename = coin.icon,
    size = coin.icon_size or 64,
    flags = { "gui-icon" },
  },
  {
    type = "custom-input",
    name = "cm-toggle-market",
    key_sequence = "SHIFT + M",
    consuming = "none",
  },
})

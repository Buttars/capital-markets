-- Runs last so recipes and technologies added by other mods are covered too. The catalog must be
-- generated before recipes are disabled, since it reads which recipes start enabled.
local overrides = require("shared.overrides")
require("prototypes.catalog")

for name, recipe in pairs(data.raw.recipe) do
  recipe.enabled = overrides.free_recipes[name] == true
end

for name, technology in pairs(data.raw.technology) do
  if not name:find("^cm%-") then
    technology.hidden = true
    technology.enabled = false
  end
end

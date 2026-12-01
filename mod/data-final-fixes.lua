-- Runs last so recipes and technologies added by other mods are covered too.
for name, recipe in pairs(data.raw.recipe) do
  recipe.enabled = name == "wooden-chest"
end

for name, technology in pairs(data.raw.technology) do
  if not name:find("^cm%-") then
    technology.hidden = true
    technology.enabled = false
  end
end

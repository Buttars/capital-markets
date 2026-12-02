-- MKT-16/17, TERM-01: which market a place trades on. Each planet has its own local market and
-- the Global Exchange is reached from orbit (an orbital exchange on a space platform, or a rocket
-- in the base game). `cm-market-structure` can drop either kind.
local startup = require("scripts.startup")

local places = {}

places.HOME = "nauvis"
places.GLOBAL = "global"

---@return "hybrid"|"local-only"|"global-only"
function places.structure()
  return startup.get("cm-market-structure")
end

-- The market a surface's terminals trade on.
---@param surface LuaSurface
---@return string
function places.of_surface(surface)
  local structure = places.structure()
  if structure == "global-only" then
    return places.GLOBAL
  end
  if surface.platform then
    return structure == "local-only" and places.HOME or places.GLOBAL
  end
  if structure == "local-only" or not surface.planet then
    return surface.planet and surface.planet.name or places.HOME
  end
  return surface.planet.name
end

-- Every market currently open: each planet's local market, plus the Global Exchange.
---@return string[]
function places.list()
  local structure = places.structure()
  if structure == "global-only" then
    return { places.GLOBAL }
  end
  local list = {}
  for name in pairs(game.planets) do
    table.insert(list, name)
  end
  if #list == 0 then
    list = { places.HOME }
  end
  table.sort(list, function(a, b)
    return a == places.HOME or (b ~= places.HOME and a < b)
  end)
  if structure == "hybrid" then
    table.insert(list, places.GLOBAL)
  end
  return list
end

---@param id string
---@return LocalisedString
function places.label(id)
  if id == places.GLOBAL then
    return { "cm.market-global" }
  end
  return { "?", { "space-location-name." .. id }, id }
end

---@return integer
function places.global_threshold()
  return settings.global["cm-global-standing"].value --[[@as integer]]
end

-- SCI-05: the Global Exchange only deals with teams of standing on some local market.
---@return boolean
function places.global_access(w)
  local threshold = places.global_threshold()
  for id, value in pairs(w.standing or {}) do
    if id ~= places.GLOBAL and value >= threshold then
      return true
    end
  end
  return threshold <= 0
end

return places

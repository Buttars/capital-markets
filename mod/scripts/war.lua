-- War economy: on each planet, enemy evolution and the team's recent losses of military buildings
-- raise what that planet's market pays and charges for war goods (see markets.equilibrium).
local events = require("scripts.events")
local overrides = require("shared.overrides")
local places = require("scripts.places")
local wallet = require("scripts.wallet")

local war = {}

---@return table<string, integer[]> ticks of recent military losses, by surface name
local function losses()
  storage.cm.war_losses = storage.cm.war_losses or {}
  return storage.cm.war_losses
end

---@param event EventData.on_entity_died
function war.on_entity_died(event)
  local entity = event.entity
  local force = entity.force --[[@as LuaForce]]
  if not wallet.is_team(force) or not overrides.war.placed_types[entity.type] then
    return
  end
  local list = losses()[entity.surface.name] or {}
  table.insert(list, event.tick)
  losses()[entity.surface.name] = list
end

-- The premium on war goods for a surface right now.
---@param surface LuaSurface
---@return number
function war.factor(surface)
  local tune = overrides.war
  local list = losses()[surface.name] or {}
  local since = game.tick - tune.loss_minutes * 3600
  while list[1] and list[1] < since do
    table.remove(list, 1)
  end
  local evolution = game.forces.enemy.get_evolution_factor(surface)
  return 1 + evolution * tune.evolution + math.min(#list, tune.max_losses) * tune.per_loss
end

-- Every ten seconds: each planet's market gets the premium of its surface, and the news reports a
-- war premium starting or ending.
function war.tick()
  storage.cm.war = storage.cm.war or {}
  local current = storage.cm.war
  local threshold = overrides.war.announce_above
  for _, planet in pairs(game.planets) do
    local surface = planet.surface
    if surface then
      local market_id = places.of_surface(surface)
      local factor = war.factor(surface)
      local before = current[market_id] or 1
      if before < threshold and factor >= threshold then
        events.announce({
          "cm.war-start",
          places.label(market_id),
          math.floor((factor - 1) * 100 + 0.5),
        })
      elseif before >= threshold and factor < threshold then
        events.announce({ "cm.war-end", places.label(market_id) })
      end
      current[market_id] = factor
    end
  end
end

return war

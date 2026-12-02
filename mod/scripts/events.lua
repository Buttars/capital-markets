-- MKT-13: market events. An item's demand surges or its market is flooded; its equilibrium shifts
-- for a while, the live price drifts toward the new level, and everyone is told. Events never start
-- at random: prices move only from real trade, so events come only from player actions (and tests).
-- Draws come from a stored random generator, so every client agrees (PERF-03).
local events = {}

-- Market news goes only to players who haven't turned it off.
---@param message LocalisedString
function events.announce(message)
  for _, player in pairs(game.connected_players) do
    if player.mod_settings["cm-market-news"].value then
      player.print(message)
    end
  end
end

local places = require("scripts.places")
local MIN_MINUTES, MAX_MINUTES = 5, 15

---@class cm.MarketEvent
---@field id integer
---@field item string
---@field kind "surge"|"glut"|"embargo"
---@field multiplier number
---@field ends integer

---@class cm.Events
---@field active table<integer, cm.MarketEvent>
---@field next_id integer
---@field rng LuaRandomGenerator

-- How far each kind moves the equilibrium, as a range to draw from.
-- The market a key trades on. Duplicates markets.market_of, for the same reason as `icon`.
---@param key string
---@return string
local function key_market(key)
  return key:match("^(.-)::") or places.HOME
end

-- Rich text for a market key. Duplicates markets.icon because markets requires this module.
---@param key string
---@return string
local function icon(key)
  key = key:match("::(.+)$") or key
  local item, quality = key:match("^(.-)|(.+)$")
  if item then
    return "[item=" .. item .. ",quality=" .. quality .. "]"
  end
  return "[item=" .. key .. "]"
end

---@type table<string, { low: number, high: number }>
local KINDS = {
  surge = { low = 1.3, high = 1.8 },
  glut = { low = 0.45, high = 0.75 },
  embargo = { low = 1.2, high = 1.35 },
}

---@return cm.Events
local function state()
  local current = storage.cm.events
  if not current then
    current = {
      active = {},
      next_id = 1,
      rng = game.create_random_generator(),
    }
    storage.cm.events = current
  end
  return current
end

-- How far an item's equilibrium is shifted by events running on it.
---@param item string
---@return number
function events.multiplier(item)
  local current = storage.cm.events
  if not current then
    return 1
  end
  ---@type number
  local multiplier = 1
  for _, event in pairs(current.active) do
    if event.item == item then
      multiplier = multiplier * event.multiplier
    end
  end
  return multiplier
end

-- Whether an embargo blocks imports of a market key right now.
---@param key string
---@return boolean
function events.embargoed(key)
  for _, event in pairs(state().active) do
    if event.kind == "embargo" and event.item == key and game.tick < event.ends then
      return true
    end
  end
  return false
end

---@return cm.MarketEvent[]
function events.active()
  local list = {}
  for _, event in pairs(state().active) do
    table.insert(list, event)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- Picks among items that have been traded, since an event on something nobody makes is noise.
---@param candidates string[]
---@param forced? "surge"|"glut"|"embargo" the kind; drawn at random when not given
---@return cm.MarketEvent?
function events.start(candidates, forced)
  local current = state()
  if #candidates == 0 then
    return nil
  end
  local item = candidates[current.rng(#candidates)] --[[@as string]]
  local kind = forced or (current.rng() < 0.5 and "surge" or "glut")
  local range = KINDS[kind]
  local minutes = current.rng(MIN_MINUTES, MAX_MINUTES) --[[@as integer]]
  ---@type cm.MarketEvent
  local event = {
    id = current.next_id,
    item = item,
    kind = kind,
    multiplier = range.low + (range.high - range.low) * current.rng(),
    ends = game.tick + minutes * 60 * 60,
  }
  current.next_id = current.next_id + 1
  current.active[event.id] = event
  local percent = math.floor(math.abs(event.multiplier - 1) * 100 + 0.5)
  events.announce({
    "cm.event-" .. kind,
    icon(item),
    percent,
    minutes,
    places.label(key_market(item)),
  })
  return event
end

-- Once a second: end finished events.
function events.tick()
  local current = state()
  for id, event in pairs(current.active) do
    if game.tick >= event.ends then
      current.active[id] = nil
      events.announce({ "cm.event-end", icon(event.item) })
    end
  end
end

return events

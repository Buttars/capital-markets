local wallet = require("scripts.wallet")

local terminals = {}

terminals.IMPORT = "cm-import-terminal"
terminals.EXPORT = "cm-export-terminal"

local KINDS = { [terminals.IMPORT] = true, [terminals.EXPORT] = true }

---@class cm.Terminal
---@field kind string
---@field entity LuaEntity
---@field wallet_id string
---@field market_id string
---@field number integer
---@field rules? cm.ExportRule[]

---@class cm.ExportRule
---@field item? string
---@field min_price? integer
---@field keep? integer
---@field limit? integer
---@field sold integer

---@param entity LuaEntity
function terminals.register(entity)
  if not (entity.valid and KINDS[entity.name]) then
    return
  end
  local unit = entity.unit_number --[[@as integer]]
  if storage.cm.terminals[unit] then
    return
  end
  local number = storage.cm.next_id.terminal or 1
  storage.cm.next_id.terminal = number + 1
  storage.cm.terminals[unit] = {
    kind = entity.name,
    entity = entity,
    wallet_id = wallet.id(entity.force --[[@as LuaForce]]),
    market_id = "nauvis",
    number = number,
    rules = entity.name == terminals.EXPORT and {} or nil,
  }
end

-- Picks up terminals built before this script tracked them.
function terminals.scan()
  for _, surface in pairs(game.surfaces) do
    for _, entity in
      pairs(surface.find_entities_filtered({ name = { terminals.IMPORT, terminals.EXPORT } }))
    do
      terminals.register(entity)
    end
  end
end

---@param unit integer?
---@return cm.Terminal?
function terminals.get(unit)
  local terminal = unit and storage.cm.terminals[unit]
  if terminal and terminal.entity.valid and KINDS[terminal.kind] then
    return terminal
  end
end

---@param entity LuaEntity?
---@return cm.Terminal?
function terminals.of_entity(entity)
  if entity and entity.valid and KINDS[entity.name] then
    return terminals.get(entity.unit_number)
  end
end

-- The wallet's valid terminals of one kind, oldest first.
---@param wallet_id string
---@param kind string
---@return cm.Terminal[]
function terminals.list(wallet_id, kind)
  local list = {}
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == kind and terminal.wallet_id == wallet_id and terminal.entity.valid then
      table.insert(list, terminal)
    end
  end
  table.sort(list, function(a, b)
    return a.number < b.number
  end)
  return list
end

---@param terminal cm.Terminal
---@return LocalisedString
function terminals.label(terminal)
  return { "cm.terminal-label", { "entity-name." .. terminal.kind }, terminal.number }
end

---@param terminal cm.Terminal
---@param text LocalisedString
---@param color? Color
function terminals.flying_text(terminal, text, color)
  local entity = terminal.entity
  for _, player in
    pairs((entity.force --[[@as LuaForce]]).connected_players)
  do
    if player.surface == entity.surface then
      player.create_local_flying_text({ text = text, position = entity.position, color = color })
    end
  end
end

-- Deliveries check their terminal themselves, so dropping a dead one here loses nothing.
function terminals.prune()
  for unit, terminal in pairs(storage.cm.terminals) do
    if KINDS[terminal.kind] and not terminal.entity.valid then
      storage.cm.terminals[unit] = nil
    end
  end
end

return terminals

local places = require("scripts.places")
local wallet = require("scripts.wallet")

local terminals = {}

terminals.IMPORT = "cm-import-terminal"
terminals.EXPORT = "cm-export-terminal"
terminals.JUNKER = "cm-junker"
terminals.FLUID = "cm-fluid-terminal"
terminals.COMBINATOR = "cm-market-combinator"
-- A space platform terminal on the Global Exchange: it sells like an export terminal and receives
-- deliveries like an import terminal.
terminals.ORBITAL = "cm-orbital-exchange"
-- Experimental (cm-experimental-terminals): a bulk export terminal that sells only in big lots but
-- keeps most of the fees, an express import terminal that gets orders instantly at a surcharge,
-- and a contract dock that only delivers to contracts but earns them a bonus.
terminals.BULK = "cm-bulk-terminal"
terminals.EXPRESS = "cm-express-terminal"
terminals.DOCK = "cm-contract-dock"

local KINDS = {
  [terminals.IMPORT] = true,
  [terminals.EXPORT] = true,
  [terminals.JUNKER] = true,
  [terminals.FLUID] = true,
  [terminals.COMBINATOR] = true,
  [terminals.ORBITAL] = true,
  [terminals.BULK] = true,
  [terminals.EXPRESS] = true,
  [terminals.DOCK] = true,
}
terminals.NAMES = {
  terminals.IMPORT,
  terminals.EXPORT,
  terminals.JUNKER,
  terminals.FLUID,
  terminals.COMBINATOR,
  terminals.ORBITAL,
  terminals.BULK,
  terminals.EXPRESS,
  terminals.DOCK,
}

---@class cm.Terminal
---@field kind string
---@field entity LuaEntity
---@field wallet_id string
---@field market_id string
---@field number integer
---@field rules? cm.ExportRule[]
---@field fluid_rule? cm.FluidRule
---@field carry? number credits owed or earned below one whole credit
---@field refused? table<string, integer> tick each item was last refused, to limit flying text
---@field circuit? cm.CircuitSettings
---@field pledged? integer the collateral loan this terminal's stock backs
---@field circuit_orders? table<string, integer> tick a wire target last ordered each item

---@class cm.CircuitSettings
---@field mode "prices"|"saturation"|"account"|"orders"|"control"
---@field channel "bid"|"ask" which price the prices mode outputs
---@field sell_unit? integer export terminal that circuit sell orders go to
---@field buy_unit? integer import terminal that circuit buy orders deliver to
---@field signature? string the input signals last applied, to notice changes
---@field applied_tick? integer
---@field buys? integer[] limit order ids placed from signals

---@class cm.FluidRule
---@field mode "sell"|"buy"
---@field fluid? string
---@field amount? integer sell above this level, or buy up to it

---@class cm.ExportRule
---@field item? string
---@field quality? string nil for normal quality
---@field min_price? integer
---@field keep? integer
---@field limit? integer
---@field sold integer
---@field held? boolean added automatically when the item arrived; nothing sells until a player turns it on
---@field circuit? boolean set from a market combinator's signals, replaced when they change
---@field wired? boolean added by a signal on the terminal's own wires; dropped when the signal goes
---@field circuit_keep? integer the keep amount a signal on the terminal's wires sets; it overrides keep and held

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
    market_id = places.of_surface(entity.surface),
    number = number,
    rules = terminals.sells(entity.name) and {} or nil,
    fluid_rule = entity.name == terminals.FLUID and { mode = "sell" } or nil,
    circuit = entity.name == terminals.COMBINATOR and { mode = "prices", channel = "ask" } or nil,
    carry = 0,
  }
end

-- Kinds that sell by rules, and kinds that receive deliveries.
---@param kind string
---@return boolean
function terminals.sells(kind)
  return kind == terminals.EXPORT or kind == terminals.ORBITAL or kind == terminals.BULK
end

---@param kind string
---@return boolean
function terminals.receives(kind)
  return kind == terminals.IMPORT or kind == terminals.ORBITAL or kind == terminals.EXPRESS
end

-- Terminal names that exist in this game: Space Age and the experimental setting add some.
---@return string[]
function terminals.existing_names()
  local list = {}
  for _, name in pairs(terminals.NAMES) do
    if prototypes.entity[name] then
      table.insert(list, name)
    end
  end
  return list
end

-- Picks up terminals built before this script tracked them.
function terminals.scan()
  for _, surface in pairs(game.surfaces) do
    for _, entity in pairs(surface.find_entities_filtered({ name = terminals.existing_names() })) do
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

-- The wallet's valid terminals that sell by rules (export and orbital), or that receive deliveries
-- (import and orbital), oldest first.
---@param wallet_id string
---@param role "sells"|"receives"
---@return cm.Terminal[]
function terminals.list_role(wallet_id, role)
  local list = {}
  for _, kind in pairs(terminals.NAMES) do
    if terminals[role](kind) then
      for _, terminal in pairs(terminals.list(wallet_id, kind)) do
        table.insert(list, terminal)
      end
    end
  end
  table.sort(list, function(a, b)
    return a.number < b.number
  end)
  return list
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

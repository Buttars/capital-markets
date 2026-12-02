-- Circuit control for wired import and export terminals. A wired terminal reads out its contents
-- like any chest; the item signals other entities put on its wires set stock targets:
-- an import terminal keeps that many in stock by ordering the shortfall, and an export terminal
-- sells everything above that many. The terminal's own contents are subtracted from what it reads,
-- so they don't feed back into the target.
local imports = require("scripts.imports")
local markets = require("scripts.markets")
local terminals = require("scripts.terminals")

local terminal_circuits = {}

local WIRES = { defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green }

---@param name string
---@param quality string
---@return string
local function id(name, quality)
  return name .. "|" .. quality
end

-- Item targets on the terminal's wires, net of its own contents, keyed by `id(name, quality)`.
---@param terminal cm.Terminal
---@return table<string, integer>
local function targets(terminal)
  local entity = terminal.entity
  -- Each connected wire carries the terminal's contents once.
  local wires = 0
  for _, wire in pairs(WIRES) do
    if entity.get_circuit_network(wire) then
      wires = wires + 1
    end
  end
  local result = {}
  if wires == 0 then
    return result
  end
  local signals = entity.get_signals(WIRES[1], WIRES[2]) or {}
  for _, signal in pairs(signals) do
    local s = signal.signal
    if (s.type == nil or s.type == "item") and s.name and prototypes.item[s.name] then
      local key = id(s.name, s.quality --[[@as string?]] or "normal")
      result[key] = (result[key] or 0) + signal.count
    end
  end
  local inventory = entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  for _, content in pairs(inventory.get_contents()) do
    local key = id(content.name, content.quality)
    if result[key] then
      result[key] = result[key] - content.count * wires
    end
  end
  for key, count in pairs(result) do
    if count <= 0 then
      result[key] = nil
    end
  end
  return result
end

-- Orders the shortfall of each target, once nothing for that item is already on its way and the
-- circuit cooldown since the last order has passed.
---@param terminal cm.Terminal
local function keep_stocked(terminal)
  local wanted = targets(terminal)
  if next(wanted) == nil then
    return
  end
  local unit = terminal.entity.unit_number --[[@as integer]]
  local in_flight = {}
  for _, delivery in pairs(imports.pending(terminal.wallet_id, unit)) do
    local name, quality = markets.split(delivery.item)
    in_flight[id(name, quality)] = true
  end
  terminal.circuit_orders = terminal.circuit_orders or {}
  local cooldown = settings.global["cm-circuit-cooldown"].value * 60 --[[@as number]]
  local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  for key, target in pairs(wanted) do
    local name, quality = key:match("^(.-)|(.+)$")
    local last = terminal.circuit_orders[key] or -math.huge
    if name and not in_flight[key] and game.tick >= last + cooldown then
      local held = inventory.get_item_count({ name = name, quality = quality })
      local short = target - held
      if short > 0 then
        terminal.circuit_orders[key] = game.tick
        imports.order(
          terminal.entity.force --[[@as LuaForce]],
          "circuit",
          markets.key(name, quality),
          math.min(short, imports.MAX_QUANTITY),
          unit
        )
      end
    end
  end
end

-- Points each target at the item's rule as its keep amount, adding a wired rule for items with
-- none, and drops wired rules whose signal has gone.
---@param terminal cm.Terminal
local function sell_above(terminal)
  local wanted = targets(terminal)
  terminal.rules = terminal.rules or {}
  local covered = {}
  local kept = {}
  for _, rule in pairs(terminal.rules) do
    local key = rule.item and id(rule.item, rule.quality or "normal")
    rule.circuit_keep = key and wanted[key] or nil
    if key and wanted[key] then
      covered[key] = true
    end
    if not rule.wired or rule.circuit_keep then
      table.insert(kept, rule)
    end
  end
  terminal.rules = kept
  for key, target in pairs(wanted) do
    if not covered[key] then
      local name, quality = key:match("^(.-)|(.+)$")
      table.insert(terminal.rules, {
        item = name,
        quality = quality ~= "normal" and quality or nil,
        sold = 0,
        wired = true,
        circuit_keep = target,
      })
    end
  end
end

-- Once a second, before exports and imports are processed.
function terminal_circuits.process()
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.entity.valid then
      if terminals.receives(terminal.kind) then
        keep_stocked(terminal)
      end
      if terminals.sells(terminal.kind) then
        sell_above(terminal)
      end
    end
  end
end

return terminal_circuits

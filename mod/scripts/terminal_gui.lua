-- Panels on the import and export terminals' own windows, plus the export rule editor and delivery
-- list that the market window reuses for remote access.
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local imports = require("scripts.imports")
local market = require("scripts.market")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local terminal_gui = {}

local IMPORT_PANEL = "cm_import_panel"
local EXPORT_PANEL = "cm_export_panel"
local RULE_COLUMNS = { "item", "min_price", "keep", "limit", "sold", "market", "remove" }

---@param parent LuaGuiElement
local function numeric_field(parent, terminal, index, field, value)
  local box = parent.add({
    type = "textfield",
    text = value and tostring(value) or "",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tags = {
      cm_action = "export-field",
      unit = terminal.entity.unit_number,
      index = index,
      field = field,
    },
  })
  box.style.width = 70
  return box
end

-- Laid out once per terminal and rule count, so typing isn't interrupted by the per-second refresh.
---@param parent LuaGuiElement
---@param terminal cm.Terminal
function terminal_gui.build_rules(parent, terminal)
  local unit = terminal.entity.unit_number --[[@as integer]]
  local rules = terminal.rules or {}
  local flow = parent.rules_flow or gui_util.spaced(parent, "rules_flow", 8)
  local existing = flow.rules
  if existing and existing.tags.unit == unit and existing.tags.count == #rules then
    return existing
  end
  flow.clear()

  local list = flow.add({
    type = "table",
    name = "rules",
    column_count = #RULE_COLUMNS,
    tags = { unit = unit, count = #rules },
  })
  list.style.horizontal_spacing = 8
  list.style.vertical_spacing = 4
  for _, column in pairs(RULE_COLUMNS) do
    list.add({ type = "label", caption = { "cm.rule-" .. column }, style = "caption_label" })
  end
  for index, rule in pairs(rules) do
    list.add({
      type = "choose-elem-button",
      elem_type = "item",
      item = rule.item,
      elem_filters = { { filter = "hidden", invert = true } },
      tags = { cm_action = "export-field", unit = unit, index = index, field = "item" },
    })
    numeric_field(list, terminal, index, "min_price", rule.min_price)
    numeric_field(list, terminal, index, "keep", rule.keep)
    numeric_field(list, terminal, index, "limit", rule.limit)
    list.add({ type = "label", name = "sold:" .. index })
    list.add({ type = "label", name = "market:" .. index })
    list.add({
      type = "sprite-button",
      sprite = "utility/trash",
      style = "tool_button_red",
      tooltip = { "cm.rule-remove-tooltip" },
      tags = { cm_action = "export-remove", unit = unit, index = index },
    })
  end
  flow.add({
    type = "button",
    caption = { "cm.rule-add" },
    tags = { cm_action = "export-add", unit = unit },
  })
  return list
end

---@param list LuaGuiElement
---@param terminal cm.Terminal
function terminal_gui.refresh_rules(list, terminal, w)
  for index, rule in pairs(terminal.rules or {}) do
    local sold = list["sold:" .. index]
    local quote = list["market:" .. index]
    if sold and quote then
      sold.caption = rule.limit and { "", rule.sold, " / ", rule.limit } or tostring(rule.sold)
      local price = rule.item and market.sell_price(rule.item)
      local allowed, required = true, nil
      if rule.item then
        allowed, required = market.can_sell(w, rule.item)
      end
      if not allowed and required then
        quote.caption = { "cm.locked" }
        quote.tooltip = { "cm.requires", required.name }
        quote.style.font_color = gui_util.GREY
      elseif price then
        local below = rule.min_price and price < rule.min_price
        quote.caption = credits.text(price)
        quote.tooltip = below and { "cm.rule-below-min" } or ""
        quote.style.font_color = below and gui_util.GREY or gui_util.WHITE
      else
        quote.caption = "—"
        quote.tooltip = rule.item and { "cm.order-not-for-sale" } or ""
        quote.style.font_color = gui_util.GREY
      end
    end
  end
end

-- Rebuilt every refresh; it is short and read-only.
---@param parent LuaGuiElement
---@param wallet_id string
---@param unit? integer
function terminal_gui.build_incoming(parent, wallet_id, unit)
  parent.clear()
  local pending = imports.pending(wallet_id, unit)
  if #pending == 0 then
    local none = parent.add({ type = "label", caption = { "cm.no-deliveries" } })
    none.style.font_color = gui_util.GREY
    return
  end
  for _, delivery in pairs(pending) do
    ---@type LocalisedString
    local destination = ""
    if not unit then
      local terminal = terminals.get(delivery.unit)
      destination = terminal and { "", " → ", terminals.label(terminal) } or ""
    end
    parent.add({
      type = "label",
      caption = {
        "cm.delivery-line",
        delivery.remaining,
        "[item=" .. delivery.item .. "]",
        destination,
        gui_util.duration(delivery.due_tick - game.tick),
      },
    })
  end
end

---@param player LuaPlayer
local function import_panel(player, terminal, w)
  local panel, fresh = gui_util.relative_panel(
    player,
    IMPORT_PANEL,
    terminals.IMPORT,
    { "entity-name.cm-import-terminal" }
  )
  if fresh then
    local inner = panel.add({
      type = "frame",
      name = "inner",
      direction = "vertical",
      style = "inside_shallow_frame",
    })
    inner.style.minimal_width = 300
    gui_util.subheader(inner, "", "balance")
    local content = gui_util.spaced(inner, "content", 8)
    content.style.padding = { 8, 12, 12, 12 }
    content.add({ type = "label", caption = { "cm.incoming" }, style = "caption_label" })
    content.add({ type = "flow", name = "incoming", direction = "vertical" })
    local order = content.add({ type = "button", name = "order", caption = { "cm.place-order" } })
    order.style.horizontally_stretchable = true
  end
  local inner = panel.inner
  inner.header.title.caption = terminals.label(terminal)
  inner.header.balance.caption = credits.text(w.balance)
  inner.content.order.tags = { cm_action = "import-order", unit = terminal.entity.unit_number }
  terminal_gui.build_incoming(
    inner.content.incoming,
    terminal.wallet_id,
    terminal.entity.unit_number
  )
end

---@param player LuaPlayer
local function export_panel(player, terminal, w)
  local panel, fresh = gui_util.relative_panel(
    player,
    EXPORT_PANEL,
    terminals.EXPORT,
    { "entity-name.cm-export-terminal" }
  )
  if fresh then
    local inner = panel.add({
      type = "frame",
      name = "inner",
      direction = "vertical",
      style = "inside_shallow_frame",
    })
    gui_util.subheader(inner, "", "balance")
    local content = gui_util.spaced(inner, "content", 8)
    content.style.padding = { 8, 12, 12, 12 }
    local hint = content.add({ type = "label", caption = { "cm.export-hint" } })
    hint.style.single_line = false
    hint.style.maximal_width = 520
  end
  local inner = panel.inner
  inner.header.title.caption = terminals.label(terminal)
  inner.header.balance.caption = credits.text(w.balance)
  local list = terminal_gui.build_rules(inner.content, terminal)
  terminal_gui.refresh_rules(list, terminal, w)
end

-- Fills whichever terminal panel matches the entity the player has open.
---@param player LuaPlayer
function terminal_gui.refresh(player, w)
  local opened = player.opened_gui_type == defines.gui_type.entity and player.opened --[[@as LuaEntity?]]
  local terminal = terminals.of_entity(opened or nil)
  if
    not terminal or terminal.wallet_id ~= wallet.id(player.force --[[@as LuaForce]])
  then
    return
  end
  if terminal.kind == terminals.IMPORT then
    import_panel(player, terminal, w)
  else
    export_panel(player, terminal, w)
  end
end

return terminal_gui

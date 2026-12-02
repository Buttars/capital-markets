-- Panels on the import and export terminals' own windows, plus the export rule editor and delivery
-- list that the market window reuses for remote access.
local circuits = require("scripts.circuits")
local credits = require("scripts.credits")
local fluids = require("scripts.fluids")
local gui_util = require("scripts.gui_util")
local imports = require("scripts.imports")
local market = require("scripts.market")
local markets = require("scripts.markets")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local terminal_gui = {}

local IMPORT_PANEL = "cm_import_panel"
local EXPORT_PANEL = "cm_export_panel"
local COMBINATOR_PANEL = "cm_combinator_panel"
local ORBITAL_PANEL = "cm_orbital_panel"
local RULE_COLUMNS =
  { "selling", "item", "min_price", "keep", "limit", "sold", "market", "sell_now", "remove" }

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
      type = "checkbox",
      name = "selling:" .. index,
      state = not rule.held,
      tooltip = { "cm.rule-selling-tooltip" },
      tags = { cm_action = "export-field", unit = unit, index = index, field = "selling" },
    })
    local picker = {
      type = "choose-elem-button",
      elem_type = gui_util.item_picker(),
      elem_filters = { { filter = "hidden", invert = true } },
      tags = { cm_action = "export-field", unit = unit, index = index, field = "item" },
    }
    for key, value in pairs(gui_util.picker_value(rule.item, rule.quality)) do
      picker[key] = value
    end
    list.add(picker)
    numeric_field(list, terminal, index, "min_price", rule.min_price)
    numeric_field(list, terminal, index, "keep", rule.keep)
    numeric_field(list, terminal, index, "limit", rule.limit)
    list.add({ type = "label", name = "sold:" .. index })
    list.add({ type = "label", name = "market:" .. index })
    list.add({
      type = "button",
      caption = { "cm.rule-sell-now" },
      tooltip = {
        "cm.rule-sell-now-tooltip",
        settings.global["cm-export-default-minimum"].value --[[@as integer]],
      },
      tags = { cm_action = "export-sell-now", unit = unit, index = index },
    })
    list.add({
      type = "sprite-button",
      sprite = "utility/trash",
      style = "tool_button_red",
      tooltip = { "cm.rule-remove-tooltip" },
      tags = { cm_action = "export-remove", unit = unit, index = index },
    })
  end
  local buttons = flow.add({ type = "flow", direction = "horizontal" })
  buttons.add({
    type = "button",
    caption = { "cm.rule-add" },
    tags = { cm_action = "export-add", unit = unit },
  })
  buttons.add({
    type = "button",
    caption = { "cm.rule-sell-held" },
    tooltip = {
      "cm.rule-sell-held-tooltip",
      settings.global["cm-export-default-minimum"].value --[[@as integer]],
    },
    tags = { cm_action = "export-sell-held", unit = unit },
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
      local toggle = list["selling:" .. index]
      if toggle then
        toggle.state = not rule.held
      end
      sold.caption = rule.limit and { "", rule.sold, " / ", rule.limit } or tostring(rule.sold)
      local price = rule.item and market.sell_price(markets.key(rule.item, rule.quality), w)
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

-- The fluid terminal's single rule: sell above a level or buy up to one. Laid out once per
-- terminal, so typing isn't interrupted by the per-second refresh.
---@param parent LuaGuiElement
---@param terminal cm.Terminal
---@return LuaGuiElement
function terminal_gui.build_fluid(parent, terminal)
  local unit = terminal.entity.unit_number --[[@as integer]]
  local existing = parent.fluid_editor
  if existing and existing.tags.unit == unit then
    return existing
  end
  parent.clear()
  local rule = terminal.fluid_rule or { mode = "sell" }
  local editor = parent.add({
    type = "flow",
    name = "fluid_editor",
    direction = "vertical",
    tags = { unit = unit },
  })
  local row = editor.add({ type = "flow", name = "row", direction = "horizontal" })
  row.style.vertical_align = "center"
  row.style.horizontal_spacing = 8
  local function tags(field)
    return { cm_action = "fluid-field", unit = unit, field = field }
  end
  row.add({
    type = "drop-down",
    items = { { "cm.fluid-sell" }, { "cm.fluid-buy" } },
    selected_index = rule.mode == "buy" and 2 or 1,
    tags = tags("mode"),
  })
  row.add({
    type = "choose-elem-button",
    elem_type = "fluid",
    fluid = rule.fluid,
    tags = tags("fluid"),
  })
  row.add({ type = "label", caption = { "cm.fluid-level" } })
  local level = row.add({
    type = "textfield",
    text = rule.amount and tostring(rule.amount) or "",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tags = tags("amount"),
  })
  level.style.width = 90
  local status = editor.add({ type = "label", name = "status" })
  status.style.single_line = false
  status.style.maximal_width = 520
  return editor
end

---@param editor LuaGuiElement
---@param terminal cm.Terminal
function terminal_gui.refresh_fluid(editor, terminal, w)
  local rule = terminal.fluid_rule
  local stored = terminal.entity.get_fluid(1)
  local level = stored and math.floor(stored.amount) or 0
  if not rule or not rule.fluid then
    editor.status.caption = { "cm.fluid-pick", level }
    return
  end
  local sell, buy = fluids.unit_prices(rule.fluid, w)
  local allowed, required = market.can_sell(w, rule.fluid)
  if rule.mode == "sell" and not allowed and required then
    editor.status.caption = { "cm.requires", required.name }
  elseif sell and buy then
    editor.status.caption = {
      "cm.fluid-status",
      level,
      "[fluid=" .. rule.fluid .. "]",
      credits.text(math.floor((rule.mode == "buy" and buy or sell) * 100 + 0.5)),
    }
  else
    editor.status.caption = { "cm.order-not-for-sale" }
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
        markets.icon(delivery.item),
        destination,
        gui_util.duration(delivery.due_tick - game.tick),
      },
    })
  end
end

---@param player LuaPlayer
---@param panel_name string
---@param entity_name string
local function import_panel(player, terminal, w, panel_name, entity_name)
  local panel, fresh =
    gui_util.relative_panel(player, panel_name, entity_name, { "entity-name." .. entity_name })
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
  inner.header.balance.caption = gui_util.balance(w)
  inner.content.order.tags = { cm_action = "import-order", unit = terminal.entity.unit_number }
  terminal_gui.build_incoming(
    inner.content.incoming,
    terminal.wallet_id,
    terminal.entity.unit_number
  )
end

-- The sell-rule panel, shared by export terminals and orbital exchanges.
---@param player LuaPlayer
---@param panel_name string
---@param entity_name string
local function export_panel(player, terminal, w, panel_name, entity_name)
  local panel, fresh =
    gui_util.relative_panel(player, panel_name, entity_name, { "entity-name." .. entity_name })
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
  inner.header.balance.caption = gui_util.balance(w)
  local list = terminal_gui.build_rules(inner.content, terminal)
  terminal_gui.refresh_rules(list, terminal, w)
end

---@param parent LuaGuiElement
---@param name string
---@param field string
---@param unit integer the combinator
---@param list cm.Terminal[]
---@param selected integer?
local function terminal_choice(parent, name, field, unit, list, selected)
  local units, items, index = { 0 }, { { "cm.circuit-no-terminal" } }, 1
  for _, terminal in ipairs(list) do
    table.insert(units, terminal.entity.unit_number)
    table.insert(items, terminals.label(terminal))
    if terminal.entity.unit_number == selected then
      index = #units
    end
  end
  local choice = parent.add({
    type = "drop-down",
    name = name,
    items = items,
    selected_index = index,
    tags = { cm_action = "combinator-field", unit = unit, field = field, units = units },
  })
  choice.style.width = 220
end

-- The market combinator's settings, attached to its constant combinator window.
---@param player LuaPlayer
---@param combinator cm.Terminal
local function combinator_panel(player, combinator, w)
  local unit = combinator.entity.unit_number --[[@as integer]]
  local config = combinator.circuit --[[@as cm.CircuitSettings]]
  local panel = gui_util.relative_panel(
    player,
    COMBINATOR_PANEL,
    terminals.COMBINATOR,
    { "entity-name.cm-market-combinator" },
    defines.relative_gui_type.constant_combinator_gui
  )
  if not (panel.inner and panel.inner.tags.unit == unit) then
    panel.clear()
    local inner = panel.add({
      type = "frame",
      name = "inner",
      direction = "vertical",
      style = "inside_shallow_frame",
      tags = { unit = unit },
    })
    gui_util.subheader(inner, { "cm.circuit-title" }, "balance")
    local content = gui_util.spaced(inner, "content", 8)
    content.style.padding = { 8, 12, 12, 12 }
    local function index_of(list, value)
      for i, candidate in ipairs(list) do
        if candidate == value then
          return i
        end
      end
      return 1
    end
    local modes = {}
    for _, mode in ipairs(circuits.MODES) do
      table.insert(modes, { "cm.circuit-mode-" .. mode })
    end
    content.add({
      type = "drop-down",
      name = "mode",
      items = modes,
      selected_index = index_of(circuits.MODES, config.mode),
      tags = { cm_action = "combinator-field", unit = unit, field = "mode" },
    })
    content.add({
      type = "drop-down",
      name = "channel",
      items = { { "cm.circuit-bid" }, { "cm.circuit-ask" } },
      selected_index = index_of(circuits.CHANNELS, config.channel),
      tags = { cm_action = "combinator-field", unit = unit, field = "channel" },
    })
    content.add({ type = "label", name = "sell_label", caption = { "cm.circuit-sell-to" } })
    terminal_choice(
      content,
      "sell",
      "sell_unit",
      unit,
      terminals.list_role(combinator.wallet_id, "sells"),
      config.sell_unit
    )
    content.add({ type = "label", name = "buy_label", caption = { "cm.circuit-buy-into" } })
    terminal_choice(
      content,
      "buy",
      "buy_unit",
      unit,
      terminals.list_role(combinator.wallet_id, "receives"),
      config.buy_unit
    )
    local hint = content.add({ type = "label", name = "hint" })
    hint.style.single_line = false
    hint.style.maximal_width = 320
  end

  local content = panel.inner.content
  panel.inner.header.balance.caption = gui_util.balance(w)
  content.channel.visible = config.mode == "prices"
  local control = config.mode == "control"
  content.sell_label.visible = control
  content.sell.visible = control
  content.buy_label.visible = control or config.mode == "orders"
  content.buy.visible = control or config.mode == "orders"
  content.hint.caption = { "cm.circuit-hint-" .. config.mode }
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
    import_panel(player, terminal, w, IMPORT_PANEL, terminals.IMPORT)
  elseif terminal.kind == terminals.EXPRESS then
    import_panel(player, terminal, w, "cm_express_panel", terminals.EXPRESS)
  elseif terminal.kind == terminals.BULK then
    export_panel(player, terminal, w, "cm_bulk_panel", terminals.BULK)
  elseif terminal.kind == terminals.EXPORT then
    export_panel(player, terminal, w, EXPORT_PANEL, terminals.EXPORT)
  elseif terminal.kind == terminals.ORBITAL then
    export_panel(player, terminal, w, ORBITAL_PANEL, terminals.ORBITAL)
  elseif terminal.kind == terminals.COMBINATOR then
    combinator_panel(player, terminal, w)
  end
end

return terminal_gui

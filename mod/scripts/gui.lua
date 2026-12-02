local auctions = require("scripts.auctions")
local bank = require("scripts.bank")
local collateral = require("scripts.collateral")
local coins = require("scripts.coins")
local contracts = require("scripts.contracts")
local places = require("scripts.places")
local catalog = require("scripts.catalog")
local overrides = require("shared.overrides")
local standing = require("scripts.standing")
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local imports = require("scripts.imports")
local licenses = require("scripts.licenses")
local loan = require("scripts.loan")
local exports = require("scripts.exports")
local finance = require("scripts.finance")
local npc = require("scripts.npc.init")
local npc_factory = require("scripts.npc.factory")
local houses = require("scripts.houses")
local markets = require("scripts.markets")
local market = require("scripts.market")
local prices = require("scripts.prices")
local orders = require("scripts.orders")
local price_gui = require("scripts.price_gui")
local startup = require("scripts.startup")
local search = require("scripts.search")
local starter_post = require("scripts.starter_post")
local terminal_gui = require("scripts.terminal_gui")
local hud = require("scripts.hud")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local gui = {}

local WINDOW = "cm_market"
local POST_PANEL = "cm_post_panel"
-- Term loan offers, as percents of the most the bank will lend.
local TERM_LOAN_SHARES = { 25, 50, 100 }
-- Forward terms on offer, in minutes.
---@type integer[]
local FORWARD_TERMS = { 10, 30, 60 }

-- The forward form's choices: side, market key on the chosen market, quantity and term.
---@param tab LuaGuiElement the Contracts tab
---@param market_id string? the market filter's choice
---@return "sell"|"buy" side
---@return string? key
---@return number quantity
---@return integer minutes
local function forward_input(tab, market_id)
  local form = tab.forward
  local picked = gui_util.picked_key(form.item)
  local key
  if picked then
    local name, quality = markets.split(picked)
    key = markets.key(name, quality, market_id or places.HOME)
  end
  return form.side.selected_index == 2 and "buy" or "sell",
    key,
    tonumber(form.quantity.text) or 0,
    FORWARD_TERMS[form.term.selected_index] or 10
end

-- The Rivals tab's leaderboard columns.
local RIVAL_COLUMNS =
  { "name", "planets", "stage", "researching", "making", "goal", "worth", "trend" }

-- The Catalog tab's subtabs, in order. Each is also the name of its content element.
local CATALOG_SECTIONS = { "bundles", "lines", "knowledge", "recipes", "upgrades" }

local TABS =
  { catalog = 1, prices = 2, orders = 3, exports = 4, contracts = 5, bank = 6, invest = 7 }

local spaced = gui_util.spaced
local add_icon = gui_util.add_icon

local function entry_tooltip(entry)
  if entry.resource then
    local kind = prototypes.fluid[entry.resource] and "fluid" or "item"
    return { "cm.extract-tooltip", "[" .. kind .. "=" .. entry.resource .. "]" }
  end
  if entry.source then
    return prototypes.technology[entry.tech].localised_description
  end
  local key = entry.kind == "knowledge" and "cm.process-tooltip" or "cm.recipe-tooltip"
  return { key, "[recipe=" .. entry.recipe .. "]" }
end

---@param owns fun(entry: cm.Entry): boolean
local function bundle_tooltip(bundle, owns)
  local owned = 0
  for _, entry in pairs(bundle.entries) do
    owned = owned + (owns(entry) and 1 or 0)
  end
  local lines = {
    "",
    { "cm.bundle-tooltip", bundle.discount },
    owned > 0 and { "cm.bundle-owned", owned, #bundle.entries } or "",
  }
  if bundle.product then
    local value = prices.base(bundle.product) or 0
    local raw = catalog.raw_cost(bundle.product)
    if value > 0 and raw > 0 then
      local margin = math.floor((value / raw - 1) * 100 + 0.5)
      table.insert(
        lines,
        2,
        { "cm.line-margin", margin, credits.text(math.floor(value - raw + 0.5)) }
      )
    end
  end
  -- A localised string takes at most 20 parameters, and production lines can list more parts than
  -- that, so the parts go in nested chunks.
  local chunk = { "" }
  for _, entry in pairs(bundle.entries) do
    if #chunk == 20 then
      table.insert(lines, chunk)
      chunk = { "" }
    end
    local mark = owns(entry) and "[img=utility/check_mark_green] " or ""
    table.insert(chunk, { "", "\n", mark, "[technology=" .. entry.tech .. "] ", entry.name })
  end
  table.insert(lines, chunk)
  return lines
end

-- Attached to the starter post's own window, so it only appears while the post is open.
---@param player LuaPlayer
---@return LuaGuiElement
local function ensure_post_panel(player)
  local panel, fresh =
    gui_util.relative_panel(player, POST_PANEL, "cm-starter-post", { "cm.post-title" })
  if not fresh then
    return panel
  end
  local inner = panel.add({
    type = "frame",
    name = "inner",
    direction = "vertical",
    style = "inside_shallow_frame",
  })
  inner.style.minimal_width = 300
  gui_util.subheader(inner, { "cm.balance" }, "balance")

  local content = spaced(inner, "content", 8)
  content.style.padding = { 8, 12, 12, 12 }
  content.add({ type = "label", name = "fee", style = "caption_label" })

  local list = content.add({ type = "table", name = "prices", column_count = 3 })
  list.style.horizontal_spacing = 8
  list.style.vertical_spacing = 4
  for _, item in pairs(catalog.sellables()) do
    add_icon(list, "item/" .. item)
    local name = list.add({
      type = "label",
      name = "name:" .. item,
      caption = prototypes.item[item].localised_name,
    })
    name.style.horizontally_stretchable = true
    local price = list.add({ type = "label", name = item })
    price.style.minimal_width = 72
    price.style.horizontal_align = "right"
  end

  local open = content.add({
    type = "button",
    caption = { "cm.open-market" },
    tooltip = { "cm.open-market-tooltip" },
    tags = { cm_action = "open-market" },
  })
  open.style.horizontally_stretchable = true
  return panel
end

---@param player LuaPlayer
local function refresh_post_panel(player, w)
  local inner = ensure_post_panel(player).inner
  local content = inner.content
  local fee = settings.global["cm-starter-fee"].value --[[@as integer]]
  inner.header.balance.caption = gui_util.balance(w)
  content.fee.caption = { "cm.post-fee", fee }

  for _, item in pairs(catalog.sellables()) do
    local name = content.prices["name:" .. item]
    local price = content.prices[item]
    local required = catalog.sale_knowledge(item)
    if required and not licenses.can_use(w, required) then
      local tooltip = { "cm.requires", required.name }
      price.caption = { "cm.locked" }
      price.tooltip = tooltip
      name.tooltip = tooltip
      price.style.font_color = gui_util.GREY
      name.style.font_color = gui_util.GREY
    else
      price.caption = credits.text(market.post_sell_price(item, w) or 0)
      price.tooltip = ""
      name.tooltip = ""
      price.style.font_color = gui_util.WHITE
      name.style.font_color = gui_util.WHITE
    end
  end
end

---@generic T: { tier: integer }
---@param list T[]
---@param price fun(item: T): integer
---@return { item: T, price: integer }[]
local function sorted_by_tier(list, price)
  local rows = {}
  for _, item in pairs(list) do
    table.insert(rows, { item = item, tier = item.tier, price = price(item) })
  end
  table.sort(rows, function(a, b)
    if a.tier ~= b.tier then
      return a.tier < b.tier
    end
    return a.price < b.price
  end)
  return rows
end

-- One row per bundle and catalog entry, earliest tier first and cheapest within a tier. Each row
-- is a flow named by its key so refresh_window and the search filter can find it again.
local function catalog_rows(w)
  local function owns(entry)
    return wallet.owns(w, entry)
  end
  local bundles = {}
  local kinds = { knowledge = {}, recipes = {}, upgrades = {}, lines = {} }

  local bundle_rows = sorted_by_tier(catalog.bundles(), function(bundle)
    return catalog.bundle_price(bundle, owns)
  end)
  for _, row in pairs(bundle_rows) do
    local bundle = row.item
    table.insert(bundle.product and kinds.lines or bundles, {
      key = "bundle:" .. bundle.id,
      internal = bundle.id,
      sprite = bundle.sprite,
      caption = bundle.name,
      tooltip = bundle_tooltip(bundle, owns),
      tags = { cm_action = "buy-bundle", bundle = bundle.id },
    })
  end

  for _, row in pairs(sorted_by_tier(catalog.entries(), catalog.price)) do
    local entry = row.item
    table.insert(kinds[entry.kind], {
      key = entry.tech,
      internal = entry.id,
      sprite = "technology/" .. entry.tech,
      caption = entry.name,
      tooltip = entry_tooltip(entry),
      tags = { cm_action = "buy", tech = entry.tech },
      license = licenses.licensable(entry) and entry.tech or nil,
    })
  end
  return bundles, kinds
end

-- Rows are flows rather than table cells: hiding cells in a table shifts the rest out of their
-- columns, while a hidden flow takes its whole row with it.
---@param parent LuaGuiElement
local function add_section(parent, rows)
  local section = spaced(parent, "rows", 4)
  local empty = section.add({ type = "label", name = "no_results", caption = { "cm.no-results" } })
  empty.visible = #rows == 0
  for _, row in pairs(rows) do
    local line = section.add({
      type = "flow",
      name = row.key,
      direction = "horizontal",
      tags = { search = row.internal },
    })
    line.style.vertical_align = "center"
    line.style.horizontal_spacing = 8
    add_icon(line, row.sprite)
    local label = line.add({ type = "label", caption = row.caption, tooltip = row.tooltip })
    label.style.width = 220
    local price = line.add({ type = "label", name = "price" })
    price.style.width = 90
    price.style.horizontal_align = "right"
    local button = line.add({ type = "button", name = "buy", tags = row.tags })
    button.style.width = 80
    -- Every row gets the slot so the Buy buttons stay in one column; only licensable rows fill it.
    local license = line.add({
      type = "button",
      name = "license",
      caption = { "cm.license" },
      tags = row.license and { cm_action = "license", tech = row.license } or {},
    })
    license.style.width = 80
    license.visible = row.license ~= nil
  end
end

---@param tabs LuaGuiElement
---@return LuaGuiElement content
---@param scroll? boolean for tall tabs: content in a scroll pane, which can't space its children
local function add_tab(tabs, name, caption, scroll)
  local tab = tabs.add({ type = "tab", name = name .. "_tab", caption = caption })
  local content
  if scroll then
    content = tabs.add({ type = "scroll-pane", name = name, horizontal_scroll_policy = "never" })
    content.style.maximal_height = 600
  else
    content = tabs.add({ type = "flow", name = name, direction = "vertical" })
    content.style.vertical_spacing = 8
  end
  content.style.padding = 12
  tabs.add_tab(tab, content)
  return content
end

-- Keeps a destination dropdown in step with its options, preserving the selection by unit. With
-- no earlier selection it picks `default`, or the first option.
---@param dropdown LuaGuiElement
---@param options { unit: integer, label: LocalisedString }[]
---@param action string
---@param default? integer
---@return integer? unit
local function sync_dropdown(dropdown, options, action, default)
  local units, items = {}, {}
  for i, option in ipairs(options) do
    units[i] = option.unit
    items[i] = option.label
  end
  local current = (dropdown.tags.units or {}) --[[@as integer[] ]]
  local changed = #current ~= #units
  for i, unit in ipairs(units) do
    changed = changed or current[i] ~= unit
  end
  if changed then
    local selected = current[dropdown.selected_index]
    dropdown.items = items
    dropdown.tags = { cm_action = action, units = units }
    local index = #units > 0 and 1 or 0
    for i, unit in ipairs(units) do
      if unit == (selected or default) then
        index = i
      end
    end
    dropdown.selected_index = index
  end
  return units[dropdown.selected_index]
end

---@param list cm.Terminal[]
---@return { unit: integer, label: LocalisedString }[]
local function terminal_options(list)
  local options = {}
  for _, terminal in ipairs(list) do
    table.insert(options, { unit = terminal.entity.unit_number, label = terminals.label(terminal) })
  end
  return options
end

---@param dropdown LuaGuiElement
---@param unit integer
local function select_terminal(dropdown, unit)
  for i, candidate in
    ipairs((dropdown.tags.units or {}) --[[@as integer[] ]])
  do
    if candidate == unit then
      dropdown.selected_index = i
    end
  end
end

---@param player LuaPlayer
---@param tab LuaGuiElement
---@return LuaGuiElement search_field
local function build_catalog_tab(player, tab, w)
  local header = tab.add({ type = "flow", name = "catalog_header", direction = "horizontal" })
  header.style.vertical_align = "center"
  local pusher = header.add({ type = "empty-widget" })
  pusher.style.horizontally_stretchable = true
  add_icon(header, "utility/search", 16)
  for _, toggle in ipairs({ "hide_owned", "affordable" }) do
    header.add({
      type = "checkbox",
      name = toggle,
      state = false,
      caption = { "cm.catalog-" .. toggle },
      tags = { cm_action = "search" },
    })
  end
  local field = header.add({
    type = "textfield",
    name = "search",
    tooltip = { "cm.search-tooltip" },
    tags = { cm_action = "search" },
  })
  field.style.width = 200

  local bundles, kinds = catalog_rows(w)
  local groups = {
    bundles = bundles,
    lines = kinds.lines,
    knowledge = kinds.knowledge,
    recipes = kinds.recipes,
    upgrades = kinds.upgrades,
  }
  local pane = tab.add({ type = "tabbed-pane", name = "sub" })
  for _, name in ipairs(CATALOG_SECTIONS) do
    local label = pane.add({ type = "tab", name = name .. "_tab", caption = { "cm." .. name } })
    local scroll = pane.add({ type = "scroll-pane", name = name })
    scroll.style.maximal_height = 460
    scroll.style.minimal_width = 620
    pane.add_tab(label, scroll)
    add_section(scroll, groups[name])
    search.request(player, groups[name])
  end
  return field
end

---@param tab LuaGuiElement
local function build_orders_tab(tab)
  local hint = tab.add({ type = "label", caption = { "cm.order-hint" } })
  hint.style.single_line = false
  hint.style.maximal_width = 520

  local form = tab.add({ type = "flow", name = "form", direction = "horizontal" })
  form.style.vertical_align = "center"
  form.style.horizontal_spacing = 8
  form.add({
    type = "choose-elem-button",
    name = "item",
    elem_type = gui_util.item_picker(),
    elem_filters = { { filter = "hidden", invert = true } },
    tags = { cm_action = "order-input" },
  })
  local quantity = form.add({
    type = "textfield",
    name = "quantity",
    text = "1",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tooltip = { "cm.order-quantity" },
    tags = { cm_action = "order-input" },
  })
  quantity.style.width = 80
  -- The curve pricing model has no order book, so no limit orders.
  local limits = startup.pricing_model() ~= "curve"
  local label = form.add({
    type = "label",
    caption = { "cm.order-limit" },
    tooltip = { "cm.order-limit-tooltip" },
  })
  label.visible = limits
  local limit = form.add({
    type = "textfield",
    name = "limit",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tooltip = { "cm.order-limit-tooltip" },
    tags = { cm_action = "order-input" },
  })
  limit.style.width = 70
  limit.visible = limits
  form.add({ type = "label", caption = { "cm.order-to" } })
  local destination = form.add({
    type = "drop-down",
    name = "terminal",
    tags = { cm_action = "order-input", units = {} },
  })
  destination.style.width = 200
  form.add({
    type = "button",
    name = "place",
    caption = { "cm.place-order" },
    tags = { cm_action = "place-order" },
  })

  tab.add({ type = "label", name = "quote" })
  local build = tab.add({ type = "label", name = "build" })
  build.style.single_line = false
  build.style.font_color = gui_util.GREY
  local status = tab.add({ type = "label", name = "hint" })
  status.style.font_color = gui_util.GREY

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.open-orders" }, style = "caption_label" })
  tab.add({ type = "flow", name = "open", direction = "vertical" })
  tab.add({ type = "label", caption = { "cm.incoming" }, style = "caption_label" })
  tab.add({ type = "flow", name = "incoming", direction = "vertical" })
end

-- Buying by hand at the post is always offered; import terminals are listed after it and
-- preselected when there is one, since they're the cheaper way once built.
---@param player LuaPlayer
---@param tab LuaGuiElement
local function refresh_orders_tab(player, tab, w, wallet_id)
  local form = tab.form
  local list = terminals.list_role(wallet_id, "receives")
  local options = terminal_options(list)
  table.insert(options, 1, { unit = imports.POST, label = { "cm.order-to-post" } })
  local default = list[1] and list[1].entity.unit_number or imports.POST
  local unit = sync_dropdown(form.terminal, options, "order-input", default)
  local by_hand = unit == imports.POST
  local at_post = by_hand and imports.at_post(player)

  if by_hand and not at_post then
    tab.hint.caption = { "cm.order-post-too-far" }
  elseif #list == 0 then
    tab.hint.caption = { "cm.order-need-terminal" }
  else
    tab.hint.caption = ""
  end

  local item = gui_util.picked_key(form.item)
  local count = tonumber(form.quantity.text)
  local limit = tonumber(form.limit.text)
  local force = player.force --[[@as LuaForce]]
  tab.build.caption = item and price_gui.build_vs_buy((markets.split(item)), force) or ""
  -- Quote on the market the goods would be bought on: the destination terminal's.
  local destination = not by_hand and terminals.get(unit)
  if item and destination then
    local name, quality = markets.split(item)
    item = markets.key(name, quality, destination.market_id)
  end
  local price = item and (by_hand and market.post_buy_price(item, w) or market.buy_price(item, w))
  if item and not price then
    tab.quote.caption = { "cm.order-not-for-sale" }
    form.place.enabled = false
  elseif
    item
    and limit
    and limit >= 1
    and count
    and count >= 1
    and count <= imports.MAX_QUANTITY
  then
    count = math.floor(count)
    local escrow = count * math.floor(limit)
    local now = math.min(count, market.units_below(item, math.floor(limit), w))
    tab.quote.caption = {
      "cm.limit-quote",
      count,
      markets.icon(item),
      credits.text(math.floor(limit)),
      credits.text(escrow),
      now,
    }
    if by_hand then
      tab.hint.caption = { "cm.limit-needs-terminal" }
    end
    form.place.enabled = not by_hand and unit ~= nil and wallet.spendable(w) >= escrow
  elseif item and price and count and count >= 1 and count <= imports.MAX_QUANTITY then
    count = math.floor(count)
    local total = market.quote_buy(item, count, by_hand, w) or 0
    local icon = markets.icon(item)
    if by_hand then
      tab.quote.caption =
        { "cm.order-quote-post", count, icon, credits.text(price), credits.text(total) }
    else
      tab.quote.caption = {
        "cm.order-quote",
        count,
        icon,
        credits.text(price),
        credits.text(total),
        gui_util.duration(imports.delay_ticks(count)),
      }
    end
    local reachable = unit ~= nil and (not by_hand or at_post)
    form.place.enabled = reachable and wallet.spendable(w) >= total
  else
    tab.quote.caption = ""
    form.place.enabled = false
  end
  tab.open.clear()
  for _, order in pairs(orders.open(wallet_id)) do
    local row = tab.open.add({ type = "flow", direction = "horizontal" })
    row.style.vertical_align = "center"
    row.style.horizontal_spacing = 8
    local terminal = terminals.get(order.unit)
    row.add({
      type = "label",
      caption = {
        "cm.open-order",
        order.quantity - order.filled,
        markets.icon(order.item),
        credits.text(order.limit),
        terminal and terminals.label(terminal) or "",
        order.filled,
      },
    })
    row.add({
      type = "sprite-button",
      sprite = "utility/close",
      style = "tool_button_red",
      tooltip = { "cm.cancel-order" },
      tags = { cm_action = "cancel-order", id = order.id },
    })
  end
  if #tab.open.children == 0 then
    local none = tab.open.add({ type = "label", caption = { "cm.no-open-orders" } })
    none.style.font_color = gui_util.GREY
  end
  terminal_gui.build_incoming(tab.incoming, wallet_id)
end

---@param tab LuaGuiElement
local function build_exports_tab(tab)
  local hint = tab.add({ type = "label", caption = { "cm.export-hint" } })
  hint.style.single_line = false
  hint.style.maximal_width = 520
  local row = tab.add({ type = "flow", name = "picker", direction = "horizontal" })
  row.style.vertical_align = "center"
  row.add({ type = "label", caption = { "cm.export-terminal" } })
  local choice = row.add({
    type = "drop-down",
    name = "terminal",
    tags = { cm_action = "export-select", units = {} },
  })
  choice.style.width = 200
  local missing =
    tab.add({ type = "label", name = "no_terminal", caption = { "cm.export-need-terminal" } })
  missing.style.font_color = gui_util.GREY
  tab.add({ type = "flow", name = "editor", direction = "vertical" })
end

-- Export and fluid terminals, which both sell by rules.
---@param wallet_id string
---@return cm.Terminal[]
local function exportable_terminals(wallet_id)
  local list = terminals.list_role(wallet_id, "sells")
  for _, terminal in pairs(terminals.list(wallet_id, terminals.FLUID)) do
    table.insert(list, terminal)
  end
  return list
end

---@param tab LuaGuiElement
local function refresh_exports_tab(tab, w, wallet_id)
  local dropdown = tab.picker.terminal
  local unit =
    sync_dropdown(dropdown, terminal_options(exportable_terminals(wallet_id)), "export-select")
  local terminal = terminals.get(unit)
  tab.no_terminal.visible = terminal == nil
  if not terminal then
    tab.editor.clear()
    return
  end
  if terminal.kind == terminals.FLUID then
    local editor = terminal_gui.build_fluid(tab.editor, terminal)
    terminal_gui.refresh_fluid(editor, terminal, w)
    return
  end
  if tab.editor.fluid_editor then
    tab.editor.clear()
  end
  local list = terminal_gui.build_rules(tab.editor, terminal)
  terminal_gui.refresh_rules(list, terminal, w)
end

---@param tab LuaGuiElement
local function build_contracts_tab(tab)
  local hint = tab.add({ type = "label", caption = { "cm.contracts-hint" } })
  hint.style.single_line = false
  hint.style.maximal_width = 560
  local filters = tab.add({ type = "flow", name = "filters", direction = "horizontal" })
  filters.style.vertical_align = "center"
  filters.style.horizontal_spacing = 8
  filters.add({ type = "label", caption = { "cm.contracts-filter" } })
  filters.add({
    type = "drop-down",
    name = "market",
    items = { { "cm.all-markets" } },
    selected_index = 1,
    tags = { cm_action = "contract-filter", markets = {} },
  })
  local kinds = { "supply", "bulk", "interplanetary", "courier" }
  local kind_items = { { "cm.all-kinds" } }
  for _, kind in ipairs(kinds) do
    table.insert(kind_items, { "cm.contract-" .. kind })
  end
  filters.add({
    type = "drop-down",
    name = "kind",
    items = kind_items,
    selected_index = 1,
    tags = { cm_action = "contract-filter", kinds = kinds },
  })
  filters.add({
    type = "choose-elem-button",
    name = "item",
    elem_type = "item",
    elem_filters = { { filter = "hidden", invert = true } },
    tooltip = { "cm.contracts-item-filter" },
    tags = { cm_action = "contract-filter" },
  })
  filters.add({
    type = "checkbox",
    name = "takeable",
    state = false,
    caption = { "cm.contracts-takeable" },
    tags = { cm_action = "contract-filter" },
  })
  tab.add({ type = "label", caption = { "cm.contracts-board" }, style = "caption_label" })
  local open = tab.add({ type = "scroll-pane", name = "open" })
  open.style.maximal_height = 300
  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.contracts-mine" }, style = "caption_label" })
  local mine = tab.add({ type = "scroll-pane", name = "mine" })
  mine.style.maximal_height = 180

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.forward-title" }, style = "caption_label" })
  local form = tab.add({ type = "flow", name = "forward", direction = "horizontal" })
  form.style.vertical_align = "center"
  form.style.horizontal_spacing = 8
  form.add({
    type = "drop-down",
    name = "side",
    items = { { "cm.forward-sell" }, { "cm.forward-buy" } },
    selected_index = 1,
    tags = { cm_action = "order-input" },
  })
  form.add({
    type = "choose-elem-button",
    name = "item",
    elem_type = gui_util.item_picker(),
    elem_filters = { { filter = "hidden", invert = true } },
    tags = { cm_action = "order-input" },
  })
  local quantity = form.add({
    type = "textfield",
    name = "quantity",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tags = { cm_action = "order-input" },
  })
  quantity.style.width = 80
  local terms = {}
  for _, minutes in ipairs(FORWARD_TERMS) do
    table.insert(terms, { "cm.bond-term", minutes })
  end
  form.add({
    type = "drop-down",
    name = "term",
    items = terms,
    selected_index = 2,
    tags = { cm_action = "order-input" },
  })
  form.add({
    type = "button",
    caption = { "cm.forward-write" },
    tags = { cm_action = "write-forward" },
  })
  local quote = tab.add({ type = "label", name = "forward_quote" })
  quote.style.single_line = false
  quote.style.maximal_width = 560

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.auctions-title" }, style = "caption_label" })
  local auction_list = tab.add({ type = "scroll-pane", name = "auction_list" })
  auction_list.style.maximal_height = 160
end

---@param parent LuaGuiElement
---@param caption LocalisedString
---@param key? string the contract's market key, for a button that opens its price chart
local function contract_row(parent, caption, key)
  local row = parent.add({ type = "flow", direction = "horizontal" })
  row.style.vertical_align = "center"
  row.style.horizontal_spacing = 8
  if key then
    row.add({
      type = "sprite-button",
      sprite = "item/" .. markets.split(key),
      style = "slot_button",
      tooltip = { "cm.contract-chart" },
      tags = { cm_action = "contract-chart", item = key },
    })
  end
  local label = row.add({ type = "label", caption = caption })
  label.style.width = 470
  label.style.single_line = false
  return row
end

-- Keeps the market filter's choices in step with the open markets, keeping the selection.
---@param dropdown LuaGuiElement
---@return string? market id, or nil for all
local function sync_market_filter(dropdown)
  local known = dropdown.tags.markets --[[@as string[] ]]
  local selected = known[dropdown.selected_index - 1]
  local ids = places.list()
  if #ids ~= #known then
    local items = { { "cm.all-markets" } }
    local index = 1
    for i, id in ipairs(ids) do
      table.insert(items, places.label(id))
      if id == selected then
        index = i + 1
      end
    end
    dropdown.items = items
    dropdown.selected_index = index
    local tags = dropdown.tags
    tags.markets = ids
    dropdown.tags = tags
  end
  return ids[dropdown.selected_index - 1]
end

---@param tab LuaGuiElement
local function refresh_contracts_tab(tab, w, wallet_id)
  local open, mine = {}, {}
  for _, id in ipairs(places.list()) do
    local offered, taken = contracts.board(id, wallet_id)
    for _, contract in ipairs(offered) do
      table.insert(open, contract)
    end
    for _, contract in ipairs(taken) do
      table.insert(mine, contract)
    end
  end
  local filters = tab.filters
  local market_id = sync_market_filter(filters.market)
  local kind = (filters.kind.tags.kinds --[[@as string[] ]])[filters.kind.selected_index - 1]
  local item = filters.item.elem_value --[[@as string?]]
  local takeable = filters.takeable.state
  ---@param contract cm.Contract
  local function wanted(contract)
    return (not market_id or contract.market_id == market_id or contract.origin == market_id)
      and (not kind or contract.kind == kind)
      and (not item or markets.split(contract.item) == item)
  end

  tab.open.clear()
  local shown = 0
  for _, contract in ipairs(open) do
    local tier = standing.tier(w, contract.market_id)
    local can_take = tier >= contract.tier and wallet.spendable(w) >= contract.deposit
    if wanted(contract) and (can_take or not takeable) then
      shown = shown + 1
      local where = places.label(contract.market_id)
      if contract.origin then
        where = { "cm.contract-route", places.label(contract.origin), where }
      end
      local house = contract.house and houses.get(contract.house)
      if house then
        where = { "", where, " · ", { "cm.house-" .. house.personality } }
      end
      if contract.npc_name then
        where = { "", where, " · ", contract.npc_name }
      end
      local row = contract_row(tab.open, {
        "cm.contract-offer",
        { "", { "cm.contract-" .. contract.kind }, " (", where, ")" },
        contract.quantity,
        markets.icon(contract.item),
        credits.text(contract.reward),
        gui_util.duration(contract.duration),
        credits.text(contract.deposit),
        contract.tier - 1,
      }, contract.item)
      local take = row.add({
        type = "button",
        caption = { "cm.contract-take" },
        tags = { cm_action = "take-contract", id = contract.id },
      })
      take.enabled = can_take
      take.tooltip = tier < contract.tier and { "cm.contract-tier", contract.tier - 1 } or ""
    end
  end
  if shown == 0 then
    contract_row(tab.open, { #open == 0 and "cm.contracts-none" or "cm.contracts-filtered" })
  end
  tab.mine.clear()
  for _, contract in ipairs(mine) do
    local left = gui_util.duration(math.floor((contract.deadline or game.tick) - game.tick))
    if contract.kind == "forward-sell" or contract.kind == "forward-buy" then
      contract_row(tab.mine, {
        "cm.forward-line",
        { "cm." .. contract.kind },
        contract.quantity,
        markets.icon(contract.item),
        credits.text(contract.price or 0),
        left,
        contract.delivered,
      }, contract.item)
    else
      contract_row(tab.mine, {
        "cm.contract-progress",
        contract.delivered,
        contract.quantity,
        markets.icon(contract.item),
        credits.text(contract.reward),
        left,
      }, contract.item)
    end
  end
  if #mine == 0 then
    contract_row(tab.mine, { "cm.contracts-none" })
  end

  tab.auction_list.clear()
  for _, lot in ipairs(auctions.list()) do
    local leading = lot.bidder == wallet_id
    local row = contract_row(tab.auction_list, {
      "cm.auction-line",
      lot.quantity,
      markets.icon(lot.key),
      places.label(markets.market_of(lot.key)),
      credits.text(lot.bid),
      leading and { "cm.auction-you" }
        or (lot.bidder and { "cm.auction-team" } or { "cm.auction-npc" }),
      gui_util.duration(lot.ends - game.tick),
      credits.text(math.floor(lot.value)),
    }, lot.key)
    local bid = auctions.next_bid(lot)
    local button = row.add({
      type = "button",
      caption = { "cm.auction-bid", credits.text(bid) },
      tags = { cm_action = "auction-bid", id = lot.id },
    })
    button.enabled = not leading and wallet.spendable(w) >= bid
  end
  if #auctions.list() == 0 then
    contract_row(tab.auction_list, { "cm.auctions-none" })
  end

  local side, key, quantity, minutes = forward_input(tab, market_id)
  local price = key and (side == "sell" and market.sell_price(key, w) or market.buy_price(key, w))
  local margin = settings.global["cm-forward-margin"].value / 100 --[[@as number]]
  tab.forward_quote.caption = (price and quantity > 0)
      and {
        "cm.forward-quote",
        credits.text(price),
        credits.text(math.ceil(price * quantity * margin)),
        places.label(market_id or places.HOME),
        minutes,
      }
    or { "cm.forward-hint" }
end

---@param tab LuaGuiElement
local function build_rivals_tab(tab)
  tab.tags = { selected = 0 }
  local hint = tab.add({ type = "label", caption = { "cm.rivals-hint" } })
  hint.style.single_line = false
  hint.style.maximal_width = 620
  tab.add({ type = "label", name = "rank", style = "caption_label" })
  local board = tab.add({ type = "table", name = "board", column_count = #RIVAL_COLUMNS })
  board.style.horizontal_spacing = 12
  board.style.vertical_spacing = 4
  tab.add({ type = "line" })
  local detail = tab.add({ type = "label", name = "detail" })
  detail.style.single_line = false
  detail.style.maximal_width = 620
end

-- The ledger's biggest lines, by value, as rich text.
---@param book table<string, number>
---@param market_id string
---@return LocalisedString
local function ledger_lines(book, market_id)
  ---@type { item: string, count: number, value: number }[]
  local rows = {}
  for item, count in pairs(book) do
    local price = markets.price(markets.key(item, nil, market_id)) or 0
    table.insert(rows, { item = item, count = count, value = count * price })
  end
  table.sort(rows, function(a, b)
    if a.value ~= b.value then
      return a.value > b.value
    end
    return a.item < b.item
  end)
  local text = { "" }
  for i = 1, math.min(6, #rows) do
    local row = rows[i] --[[@as { item: string, count: number, value: number }]]
    table.insert(text, { "", "  [item=" .. row.item .. "] ", math.floor(row.count), "\n" })
  end
  if #rows == 0 then
    table.insert(text, { "cm.rivals-none" })
  end
  return text
end

--- tab LuaGuiElement
local function refresh_rivals_tab(tab, w)
  local board = tab.board
  board.clear()
  for _, column in ipairs(RIVAL_COLUMNS) do
    board.add({ type = "label", caption = { "cm.rivals-" .. column }, style = "caption_label" })
  end
  local list = npc.factories()
  table.sort(list, function(a, b)
    if a.worth ~= b.worth then
      return a.worth > b.worth
    end
    return a.id < b.id
  end)
  local rank = 1
  for _, f in ipairs(list) do
    if f.worth > w.balance then
      rank = rank + 1
    end
    local planets, products = {}, {}
    local seen = {}
    for _, site in ipairs(f.sites) do
      if not seen[site.market_id] then
        seen[site.market_id] = true
        table.insert(planets, places.label(site.market_id))
        table.insert(planets, " ")
      end
      table.insert(products, "[item=" .. site.product .. "]×" .. site.lines .. " ")
    end
    board.add({
      type = "button",
      caption = f.name,
      style = "list_box_item",
      tags = { cm_action = "rival-select", id = f.id },
    })
    board.add({ type = "label", caption = { "", table.unpack(planets) } })
    board.add({ type = "label", caption = tostring(npc_factory.stage(f)) })
    local current = f.research
    local researching = current and prototypes.technology[current.tech]
    board.add({
      type = "label",
      caption = (current and researching)
          and { "", "[technology=" .. current.tech .. "] ", researching.localised_name }
        or "–",
    })
    board.add({ type = "label", caption = table.concat(products) })
    board.add({ type = "label", caption = { "cm.npc-goal-" .. f.goal } })
    board.add({ type = "label", caption = credits.text(math.floor(f.worth)) })
    local change = f.worth - (f.worth_before or f.worth)
    local trend = board.add({
      type = "label",
      caption = change == 0 and "–"
        or ((change > 0 and "▲ " or "▼ ") .. credits.format(math.abs(math.floor(change)))),
    })
    trend.style.font_color = change > 0 and { 0.45, 1, 0.45 }
      or change < 0 and { 1, 0.45, 0.45 }
      or gui_util.GREY
  end
  tab.rank.caption = { "cm.rivals-rank", rank, #list + 1, credits.text(math.floor(w.balance)) }
  local selected = npc.get(tab.tags.selected --[[@as integer]])
  tab.detail.caption = selected
      and {
        "cm.rivals-detail",
        selected.name,
        ledger_lines(selected.ledger.bought, selected.home),
        ledger_lines(selected.ledger.sold, selected.home),
      }
    or { "cm.rivals-pick" }
end

-- Shows one rival's purchases and sales on the Rivals tab.
---@param player LuaPlayer
---@param id integer
function gui.select_rival(player, id)
  local frame = player.gui.screen[WINDOW]
  if frame then
    frame.inner.pane.rivals.tags = { selected = id }
    gui.refresh_player(player)
  end
end

---@param tab LuaGuiElement
local function build_invest_tab(tab)
  local hint = tab.add({ type = "label", caption = { "cm.invest-hint" } })
  hint.style.single_line = false
  hint.style.maximal_width = 520
  tab.add({ type = "label", caption = { "cm.savings-title" }, style = "caption_label" })
  tab.add({ type = "label", name = "savings" })

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.bonds-title" }, style = "caption_label" })
  local row = tab.add({ type = "flow", name = "bond_form", direction = "horizontal" })
  row.style.vertical_align = "center"
  row.style.horizontal_spacing = 8
  local amount = row.add({
    type = "textfield",
    name = "amount",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tags = { cm_action = "order-input" },
  })
  amount.style.width = 100
  local terms = {}
  for _, minutes in ipairs(finance.BOND_TERMS) do
    table.insert(terms, { "cm.bond-term", minutes })
  end
  row.add({
    type = "drop-down",
    name = "term",
    items = terms,
    selected_index = 2,
    tags = { cm_action = "order-input" },
  })
  row.add({ type = "button", caption = { "cm.bond-buy" }, tags = { cm_action = "buy-bond" } })
  tab.add({ type = "label", name = "bond_quote" })
  tab.add({ type = "flow", name = "bond_list", direction = "vertical" })

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.shorts-title" }, style = "caption_label" })
  local form = tab.add({ type = "flow", name = "short_form", direction = "horizontal" })
  form.style.vertical_align = "center"
  form.style.horizontal_spacing = 8
  form.add({
    type = "choose-elem-button",
    name = "item",
    elem_type = gui_util.item_picker(),
    elem_filters = { { filter = "hidden", invert = true } },
    tags = { cm_action = "order-input" },
  })
  local quantity = form.add({
    type = "textfield",
    name = "quantity",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tags = { cm_action = "order-input" },
  })
  quantity.style.width = 80
  form.add({ type = "button", caption = { "cm.short-sell" }, tags = { cm_action = "sell-short" } })
  local quote = tab.add({ type = "label", name = "short_quote" })
  quote.style.single_line = false
  quote.style.maximal_width = 520
  tab.add({ type = "flow", name = "short_list", direction = "vertical" })

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.houses-title" }, style = "caption_label" })
  local about = tab.add({ type = "label", caption = { "cm.houses-hint" } })
  about.style.single_line = false
  about.style.maximal_width = 520
  tab.add({ type = "flow", name = "house_list", direction = "vertical" })
end

---@param tab LuaGuiElement
---@param wallet_id string
local function refresh_houses(tab, w, wallet_id)
  tab.house_list.clear()
  for _, house in ipairs(houses.list()) do
    local line = tab.house_list.add({ type = "flow", direction = "horizontal" })
    line.style.vertical_align = "center"
    line.style.horizontal_spacing = 8
    local owned = house.owners[wallet_id] or 0
    local label = line.add({
      type = "label",
      caption = {
        "cm.house-line",
        { "cm.house-" .. house.personality },
        credits.text(math.floor(houses.share_price(house))),
        owned,
        houses.float(house),
        credits.text(house.last_dividend),
        houses.majority(house) == wallet_id and { "cm.house-majority" } or "",
      },
    })
    label.style.single_line = false
    label.style.maximal_width = 380
    local buy = line.add({
      type = "button",
      caption = { "cm.house-buy" },
      tags = { cm_action = "house-buy", id = house.id },
    })
    buy.enabled = houses.float(house) > 0 and wallet.spendable(w) >= houses.share_price(house) * 10
    local sell = line.add({
      type = "button",
      caption = { "cm.house-sell" },
      tags = { cm_action = "house-sell", id = house.id },
    })
    sell.enabled = owned > 0
  end
end

---@param tab LuaGuiElement
local function refresh_invest_tab(tab, w, wallet_id)
  refresh_houses(tab, w, wallet_id)
  local short_key = gui_util.picked_key(tab.short_form.item)
  local short_count = tonumber(tab.short_form.quantity.text) or 0
  local short_price = short_key and market.sell_price(short_key, w)
  local margin = settings.global["cm-short-margin"].value --[[@as integer]]
  tab.short_quote.caption = (short_key and short_price and short_count > 0)
      and {
        "cm.short-quote",
        short_count,
        markets.icon(short_key),
        credits.text(short_price),
        credits.text(math.ceil(short_price * short_count * margin / 100)),
      }
    or { "cm.short-hint", margin }
  tab.short_list.clear()
  for _, short in ipairs(finance.shorts(w)) do
    local cost = finance.buyback_cost(w, short) or 0
    local profit = math.floor(short.collateral - cost - short.collateral * margin / (100 + margin))
    local line = tab.short_list.add({ type = "flow", direction = "horizontal" })
    line.style.vertical_align = "center"
    line.style.horizontal_spacing = 8
    local label = line.add({
      type = "label",
      caption = {
        "cm.short-line",
        short.quantity,
        markets.icon(short.key),
        credits.text(cost),
        (profit >= 0 and "+" or "") .. credits.format(profit),
        short.call and { "cm.collateral-called", gui_util.duration(short.call - game.tick) } or "",
      },
    })
    label.style.font_color = short.call and { 1, 0.5, 0.45 }
      or (profit >= 0 and { 0.45, 1, 0.45 } or gui_util.WHITE)
    line.add({
      type = "button",
      caption = { "cm.short-close" },
      tags = { cm_action = "close-short", id = short.id },
    })
  end
  tab.savings.caption = {
    "cm.savings-status",
    string.format("%.2f", finance.savings_rate()),
    credits.text(w.savings_earned or 0),
  }
  local amount = tonumber(tab.bond_form.amount.text) or 0
  local minutes = finance.term(tab.bond_form.term.selected_index)
  tab.bond_quote.caption = amount > 0
      and {
        "cm.bond-quote",
        credits.text(finance.bond_payout(amount, minutes)),
        string.format("%.2f", finance.bond_rate(minutes)),
        settings.global["cm-bond-penalty"].value --[[@as integer]],
      }
    or ""
  tab.bond_list.clear()
  for _, bond in ipairs(finance.bonds(w)) do
    local line = tab.bond_list.add({ type = "flow", direction = "horizontal" })
    line.style.vertical_align = "center"
    line.style.horizontal_spacing = 8
    line.add({
      type = "label",
      caption = {
        "cm.bond-line",
        credits.text(bond.principal),
        credits.text(bond.payout),
        gui_util.duration(bond.matures - game.tick),
      },
    })
    line.add({
      type = "button",
      caption = { "cm.bond-redeem" },
      tags = { cm_action = "redeem-bond", id = bond.id },
    })
  end
end

---@param tab LuaGuiElement
local function build_bank_tab(tab, w)
  local status = tab.add({ type = "label", name = "status" })
  status.style.single_line = false
  status.style.maximal_width = 420
  tab.add({
    type = "button",
    name = "take_loan",
    caption = { "cm.take-loan" },
    tags = { cm_action = "take-loan" },
  })

  local repay = spaced(tab, "repay", 8)
  local pay = repay.add({ type = "flow", name = "pay", direction = "horizontal" })
  pay.style.vertical_align = "center"
  pay.style.horizontal_spacing = 8
  pay.add({ type = "label", caption = { "cm.pay-now" } })
  local amount = pay.add({
    type = "textfield",
    name = "amount",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
  })
  amount.style.width = 100
  pay.add({ type = "button", caption = { "cm.pay" }, tags = { cm_action = "repay" } })
  pay.add({
    type = "button",
    name = "all",
    caption = { "cm.pay-all" },
    tags = { cm_action = "repay-all" },
  })

  local auto = repay.add({ type = "flow", name = "auto", direction = "horizontal" })
  auto.style.vertical_align = "center"
  auto.style.horizontal_spacing = 8
  auto.add({ type = "label", caption = { "cm.autopay" }, tooltip = { "cm.autopay-tooltip" } })
  local share = auto.add({
    type = "textfield",
    name = "share",
    text = tostring(w.autopay or 0),
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tooltip = { "cm.autopay-tooltip" },
    tags = { cm_action = "autopay" },
  })
  share.style.width = 60
  auto.add({ type = "label", caption = "%" })

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.credit-title" }, style = "caption_label" })
  local credit = tab.add({ type = "label", name = "credit" })
  credit.style.single_line = false
  credit.style.maximal_width = 420

  tab.add({ type = "label", caption = { "cm.standing-title" }, style = "caption_label" })
  local status = tab.add({ type = "label", name = "standing" })
  status.style.single_line = false
  status.style.maximal_width = 420

  tab.add({ type = "label", caption = { "cm.term-loans" }, style = "caption_label" })
  local offer = tab.add({ type = "flow", name = "offer", direction = "horizontal" })
  offer.style.horizontal_spacing = 8
  for _, share in ipairs(TERM_LOAN_SHARES) do
    offer.add({
      type = "button",
      name = "share_" .. share,
      tags = { cm_action = "take-term-loan", share = share },
    })
  end
  tab.add({ type = "flow", name = "term_list", direction = "vertical" })
  tab.add({
    type = "button",
    name = "pay_overdue",
    caption = { "cm.pay-overdue" },
    tags = { cm_action = "pay-overdue" },
  })

  tab.add({ type = "label", caption = { "cm.collateral-title" }, style = "caption_label" })
  local pledge = tab.add({ type = "flow", name = "pledge", direction = "horizontal" })
  pledge.style.vertical_align = "center"
  pledge.style.horizontal_spacing = 8
  local choice = pledge.add({
    type = "drop-down",
    name = "terminal",
    tags = { cm_action = "order-input", units = {} },
  })
  choice.style.width = 200
  local amount = pledge.add({
    type = "textfield",
    name = "amount",
    numeric = true,
    allow_decimal = false,
    allow_negative = false,
    tags = { cm_action = "order-input" },
  })
  amount.style.width = 100
  pledge.add({
    type = "button",
    caption = { "cm.collateral-borrow" },
    tags = { cm_action = "collateral-borrow" },
  })
  local quote = tab.add({ type = "label", name = "collateral_quote" })
  quote.style.single_line = false
  quote.style.maximal_width = 520
  tab.add({ type = "flow", name = "collateral_list", direction = "vertical" })

  if coins.enabled() then
    tab.add({ type = "label", caption = { "cm.coins-title" }, style = "caption_label" })
    local row = tab.add({ type = "flow", name = "coins", direction = "horizontal" })
    row.style.vertical_align = "center"
    row.style.horizontal_spacing = 8
    local amount = row.add({
      type = "textfield",
      name = "amount",
      numeric = true,
      allow_decimal = false,
      allow_negative = false,
    })
    amount.style.width = 100
    row.add({
      type = "button",
      caption = { "cm.coins-withdraw" },
      tags = { cm_action = "withdraw-coins" },
    })
  end
end

---@param tab LuaGuiElement
local function refresh_bank_tab(tab, w, wallet_id)
  local active = loan.active(w)
  local rate = loan.hourly_rate()
  if active then
    local owed = loan.owed(w)
    tab.status.caption = {
      "cm.loan-status",
      credits.text(owed),
      rate,
      credits.text(math.ceil(active.balance * rate / 100)),
    }
    tab.repay.pay.all.enabled = w.balance > 0
  elseif w.starter_loan_taken then
    tab.status.caption = { "cm.loan-repaid" }
  else
    tab.status.caption = { "cm.loan-offer", credits.text(loan.starter_amount()), rate }
  end
  tab.take_loan.visible = not w.starter_loan_taken
  tab.repay.visible = active ~= nil

  tab.credit.caption = {
    "cm.credit-status",
    bank.score(w),
    credits.text(w.credit_limit or 0),
    credits.text(bank.drawn(w)),
    string.format("%.1f", bank.rate(w)),
  }
  local lines = { "" }
  for _, id in ipairs(places.list()) do
    local index, tier = standing.tier(w, id)
    local next_tier = overrides.customer_tiers[index + 1]
    table.insert(lines, {
      "cm.standing-status",
      places.label(id),
      math.floor(standing.get(w, id)),
      index - 1,
      math.floor((tier.price - 1) * 100 + 0.5),
      math.floor(tier.fee_discount * 100 + 0.5),
      next_tier and { "cm.standing-next", next_tier.threshold } or "",
    })
  end
  table.insert(lines, { "cm.standing-help", places.global_threshold() })
  tab.standing.caption = lines
  local most = bank.term_loan_max(w)
  for _, share in ipairs(TERM_LOAN_SHARES) do
    local button = tab.offer["share_" .. share]
    local amount = math.floor(most * share / 100)
    button.caption = { "cm.term-loan-offer", credits.text(amount) }
    button.enabled = amount > 0 and not w.frozen
  end
  tab.term_list.clear()
  for _, term in ipairs(bank.loans(w)) do
    local line = tab.term_list.add({
      type = "label",
      caption = {
        "cm.term-loan-line",
        credits.text(term.remaining),
        credits.text(term.installment),
        gui_util.duration(term.next_due - game.tick),
        credits.text(term.overdue),
      },
    })
    line.style.font_color = term.overdue > 0 and { 1, 0.5, 0.45 } or gui_util.WHITE
  end
  tab.pay_overdue.visible = (w.overdue or 0) > 0

  local sellers = {}
  for _, terminal in ipairs(terminals.list_role(wallet_id, "sells")) do
    if not terminal.pledged then
      table.insert(sellers, terminal)
    end
  end
  local unit = sync_dropdown(tab.pledge.terminal, terminal_options(sellers), "order-input")
  local terminal = terminals.get(unit or 0)
  tab.collateral_quote.caption = terminal
      and {
        "cm.collateral-quote",
        credits.text(collateral.value(terminal, w)),
        credits.text(collateral.limit(terminal, w)),
        string.format("%.1f", bank.rate(w) / 2),
        settings.global["cm-margin-limit"].value --[[@as integer]],
      }
    or { "cm.collateral-none" }
  tab.collateral_list.clear()
  for _, l in ipairs(collateral.loans(w)) do
    local line = tab.collateral_list.add({ type = "flow", direction = "horizontal" })
    line.style.vertical_align = "center"
    line.style.horizontal_spacing = 8
    local label = line.add({
      type = "label",
      caption = {
        "cm.collateral-line",
        credits.text(math.ceil(l.owed)),
        credits.text(collateral.value(terminals.get(l.unit), w)),
        l.call and { "cm.collateral-called", gui_util.duration(l.call - game.tick) } or "",
      },
    })
    label.style.font_color = l.call and { 1, 0.5, 0.45 } or gui_util.WHITE
    line.add({
      type = "button",
      caption = { "cm.collateral-repay" },
      tags = { cm_action = "collateral-repay", id = l.id },
    })
  end
end

---@param player LuaPlayer
---@return LuaGuiElement
local function build_window(player, w)
  local frame = player.gui.screen.add({
    type = "frame",
    name = WINDOW,
    direction = "vertical",
    tags = { layout = gui_util.LAYOUT },
  })

  local titlebar = frame.add({ type = "flow", direction = "horizontal" })
  titlebar.drag_target = frame
  titlebar.add({
    type = "label",
    caption = { "cm.market-title" },
    style = "frame_title",
    ignored_by_interaction = true,
  })
  local filler = titlebar.add({
    type = "empty-widget",
    style = "draggable_space_header",
    ignored_by_interaction = true,
  })
  filler.style.height = 24
  filler.style.horizontally_stretchable = true
  titlebar.add({
    type = "sprite-button",
    style = "frame_action_button",
    sprite = "utility/close",
    tags = { cm_action = "close" },
  })

  local inner = frame.add({
    type = "frame",
    name = "inner",
    direction = "vertical",
    style = "inside_deep_frame",
  })
  gui_util.subheader(inner, { "cm.balance" }, "balance")
  local tabs = inner.add({ type = "tabbed-pane", name = "pane" })
  local field = build_catalog_tab(player, add_tab(tabs, "catalog", { "cm.catalog" }), w)
  price_gui.build(player, add_tab(tabs, "prices", { "cm.prices" }))
  build_orders_tab(add_tab(tabs, "orders", { "cm.orders" }))
  build_exports_tab(add_tab(tabs, "exports", { "cm.exports" }))
  build_contracts_tab(add_tab(tabs, "contracts", { "cm.contracts" }, true))
  build_bank_tab(add_tab(tabs, "bank", { "cm.bank" }, true), w)
  build_invest_tab(add_tab(tabs, "invest", { "cm.invest" }, true))
  build_rivals_tab(add_tab(tabs, "rivals", { "cm.rivals" }, true))
  tabs.selected_tab_index = TABS.catalog

  local view = storage.cm.views and storage.cm.views[player.index]
  if view then
    tabs.selected_tab_index = view.tab
    tabs.catalog.sub.selected_tab_index = view.catalog_tab
    tabs.catalog.catalog_header.hide_owned.state = view.hide_owned
    tabs.catalog.catalog_header.affordable.state = view.affordable
    if view.price_item ~= "" then
      price_gui.select(tabs.prices, view.price_item)
    end
    price_gui.set_period(tabs.prices, view.period)
  end
  if view and view.location then
    -- The screen may be smaller than when the window was last open; keep its titlebar reachable.
    local screen = player.display_resolution
    local margin = 200 * player.display_scale
    frame.location = {
      x = math.floor(math.max(0, math.min(view.location.x, screen.width - margin))) --[[@as int32]],
      y = math.floor(math.max(0, math.min(view.location.y, screen.height - margin))) --[[@as int32]],
    }
  else
    frame.force_auto_center()
  end
  if tabs.selected_tab_index == TABS.catalog then
    field.focus()
  end
  return frame
end

---@class cm.WindowView
---@field tab integer
---@field catalog_tab integer
---@field hide_owned boolean
---@field affordable boolean
---@field price_item string
---@field period string
---@field location GuiLocation?

-- Remembers where the window was and what it showed, so reopening picks up where the player left.
---@param player LuaPlayer
---@param frame LuaGuiElement
local function remember(player, frame)
  local tabs = frame.inner.pane
  storage.cm.views = storage.cm.views or {}
  storage.cm.views[player.index] = {
    tab = tabs.selected_tab_index or TABS.catalog,
    catalog_tab = tabs.catalog.sub.selected_tab_index or 1,
    hide_owned = tabs.catalog.catalog_header.hide_owned.state,
    affordable = tabs.catalog.catalog_header.affordable.state,
    price_item = tabs.prices.tags.item --[[@as string]],
    period = tabs.prices.tags.period --[[@as string]],
    location = frame.location,
  }
end

---@class cm.RowState
---@field price integer what the Buy button costs now (a buyout, if licensed)
---@field owned boolean
---@field balance number what can be spent, counting available credit
---@field level? integer the level an infinite upgrade's button buys
---@field license? cm.License the license held, if any

---@param section LuaGuiElement
---@param state cm.RowState
local function refresh_row(section, key, state)
  local line = section[key]
  if not line then
    return
  end
  local button = line.buy
  line.price.caption = state.owned and "" or credits.text(state.price)
  if state.owned then
    button.caption = { "cm.owned" }
    button.enabled = false
    button.tooltip = ""
  else
    local caption = state.level and { "cm.buy-level", state.level } or { "cm.buy" }
    button.caption = state.license and { "cm.buy-out" } or caption
    button.enabled = state.balance >= state.price
    button.tooltip = button.enabled and "" or { "cm.cannot-afford" }
  end

  local license = line.license
  if license and license.tags.cm_action then
    license.visible = not state.owned
    license.enabled = state.license == nil
    license.caption = state.license and { "cm.licensed-label" } or { "cm.license" }
    license.tooltip = state.license
        and { "cm.license-paid", credits.text(math.floor(state.license.paid)) }
      or { "cm.license-tooltip", settings.global["cm-royalty-rate"].value }
  end
end

---@param frame LuaGuiElement
---@param player LuaPlayer
local function refresh_window(player, frame, w, wallet_id)
  frame.inner.header.balance.caption = gui_util.balance(w)
  local tabs = frame.inner.pane
  local sub = tabs.catalog.sub
  local function owns(entry)
    return wallet.owns(w, entry)
  end

  if sub then
    for _, bundle in pairs(catalog.bundles()) do
      local price = catalog.bundle_price(bundle, owns)
      refresh_row(
        sub[bundle.product and "lines" or "bundles"].rows,
        "bundle:" .. bundle.id,
        { price = price, owned = price == 0, balance = wallet.spendable(w) }
      )
    end
  end
  for _, entry in pairs(catalog.entries()) do
    local section = sub and sub[entry.kind] and sub[entry.kind].rows
    if section then
      local held = licenses.of(w, entry)
      refresh_row(section, entry.tech, {
        price = held and licenses.buyout_price(w, entry) or catalog.price(entry, w),
        owned = owns(entry),
        balance = wallet.spendable(w),
        level = entry.infinite and catalog.next_level(entry, w) or nil,
        license = held,
      })
    end
  end

  local header = tabs.catalog.catalog_header
  -- Affordability changes as the balance does, so these filters re-run with every refresh.
  if header.hide_owned.state or header.affordable.state then
    gui.apply_search(player)
  end
  if tabs.selected_tab_index == TABS.prices then
    price_gui.refresh(player, tabs.prices)
  end
  refresh_orders_tab(player, tabs.orders, w, wallet_id)
  refresh_exports_tab(tabs.exports, w, wallet_id)
  refresh_contracts_tab(tabs.contracts, w, wallet_id)
  refresh_bank_tab(tabs.bank, w, wallet_id)
  refresh_invest_tab(tabs.invest, w, wallet_id)
  refresh_rivals_tab(tabs.rivals, w)
end

---@param player LuaPlayer
---@return LuaGuiElement?
local function window(player)
  return player.gui.screen[WINDOW]
end

---@param player LuaPlayer
function gui.refresh_player(player)
  local force = player.force --[[@as LuaForce]]
  if not wallet.is_team(force) then
    return
  end
  local w = wallet.get(force)
  refresh_post_panel(player, w)
  terminal_gui.refresh(player, w)
  hud.refresh(player)
  local frame = window(player)
  if frame and frame.tags.layout ~= gui_util.LAYOUT then
    frame.destroy()
  elseif frame then
    refresh_window(player, frame, w, wallet.id(force))
  end
end

---@param force LuaForce
function gui.refresh_force(force)
  for _, player in pairs(force.players) do
    gui.refresh_player(player)
  end
end

function gui.refresh_all()
  for _, player in pairs(game.connected_players) do
    gui.refresh_player(player)
  end
end

-- The catalog and the post's item list are laid out once, so a mod change must lay them out again.
---@param player LuaPlayer
function gui.rebuild(player)
  for _, name in pairs({
    POST_PANEL,
    "cm_import_panel",
    "cm_export_panel",
    "cm_combinator_panel",
    "cm_orbital_panel",
    "cm_express_panel",
    "cm_bulk_panel",
  }) do
    local panel = player.gui.relative[name]
    if panel then
      panel.destroy()
    end
  end
  gui.close(player)
  gui.refresh_player(player)
end

-- options.tab names a tab to show; options.unit preselects an import terminal on the Orders tab.
---@param player LuaPlayer
---@param options? { tab: string?, unit: integer? }
function gui.open(player, options)
  local force = player.force --[[@as LuaForce]]
  if not wallet.is_team(force) then
    return
  end
  local frame = window(player)
  if not frame then
    frame = build_window(player, wallet.get(force))
    player.opened = frame
    gui.refresh_player(player)
  end
  if options and options.tab then
    frame.inner.pane.selected_tab_index = TABS[options.tab]
  end
  if options and options.unit then
    select_terminal(frame.inner.pane.orders.form.terminal, options.unit)
    gui.refresh_player(player)
  end
end

---@param player LuaPlayer
function gui.close(player)
  local frame = window(player)
  if frame then
    remember(player, frame)
    frame.destroy()
  end
end

---@param player LuaPlayer
function gui.toggle(player)
  if window(player) then
    gui.close(player)
  else
    gui.open(player)
  end
end

function gui.is_window(element)
  return element ~= nil and element.valid and element.name == WINDOW
end

---@param player LuaPlayer
function gui.apply_search(player)
  local frame = window(player)
  if not frame then
    return
  end
  local tab = frame.inner.pane.catalog
  local header = tab.catalog_header
  local terms = search.terms(tab.catalog_header.search.text)
  -- Each subtab shows how many of its rows match, so results on another subtab aren't missed.
  for _, name in ipairs(CATALOG_SECTIONS) do
    local rows = tab.sub[name].rows
    local shown = 0
    for _, line in pairs(rows.children) do
      if line.name ~= "no_results" then
        line.visible = search.matches(player, terms, line.name, line.tags.search --[[@as string]])
          and not (header.hide_owned.state and line.price.caption == "")
          and not (header.affordable.state and not line.buy.enabled)
        shown = shown + (line.visible and 1 or 0)
      end
    end
    rows.no_results.visible = shown == 0
    tab.sub[name .. "_tab"].caption = { "", { "cm." .. name }, " (" .. shown .. ")" }
  end
end

-- Reads the Orders tab form and places the order; returns a message for the player.
---@param player LuaPlayer
---@return boolean ok
---@return LocalisedString? message
function gui.place_order(player)
  local frame = window(player)
  if not frame then
    return false, nil
  end
  local form = frame.inner.pane.orders.form
  local units = (form.terminal.tags.units or {}) --[[@as integer[] ]]
  local item = gui_util.picked_key(form.item)
  local unit = units[form.terminal.selected_index]
  local limit = tonumber(form.limit.text)
  if limit then
    return orders.place(player, item, tonumber(form.quantity.text), limit, unit)
  end
  return imports.place(player, item, tonumber(form.quantity.text), unit)
end

-- The amount and term typed into the Invest tab's bond form.
---@param player LuaPlayer
---@return number amount
---@return integer minutes
function gui.bond_input(player)
  local frame = window(player)
  local form = frame and frame.inner.pane.invest.bond_form
  if not form then
    return 0, finance.term(1)
  end
  return tonumber(form.amount.text) or 0, finance.term(form.term.selected_index)
end

-- The item and quantity in the Invest tab's short form.
---@param player LuaPlayer
---@return string? key
---@return number quantity
function gui.short_input(player)
  local frame = window(player)
  local form = frame and frame.inner.pane.invest.short_form
  if not form then
    return nil, 0
  end
  return gui_util.picked_key(form.item), tonumber(form.quantity.text) or 0
end

-- The Contracts tab's forward form, on the market its filter shows (Nauvis for all markets).
---@param player LuaPlayer
---@return string market_id
---@return "sell"|"buy" side
---@return string? key
---@return number quantity
---@return integer minutes
function gui.forward_form(player)
  local frame = window(player)
  local tab = frame and frame.inner.pane.contracts
  if not tab then
    return places.HOME, "sell", nil, 0, FORWARD_TERMS[1] or 10
  end
  local dropdown = tab.filters.market
  local known = (dropdown.tags.markets or {}) --[[@as string[] ]]
  local market_id = known[dropdown.selected_index - 1] or places.HOME
  local side, key, quantity, minutes = forward_input(tab, market_id)
  return market_id, side, key, quantity, minutes
end

-- The terminal and amount picked in the Bank tab's collateral form.
---@param player LuaPlayer
---@return integer? unit
---@return number amount
function gui.collateral_input(player)
  local frame = window(player)
  local form = frame and frame.inner.pane.bank.pledge
  if not form then
    return nil, 0
  end
  local units = (form.terminal.tags.units or {}) --[[@as integer[] ]]
  return units[form.terminal.selected_index], tonumber(form.amount.text) or 0
end

-- The amount typed into the Bank tab's coin field, if any.
---@param player LuaPlayer
---@return number?
function gui.coin_amount(player)
  local frame = window(player)
  local row = frame and frame.inner.pane.bank.coins
  return row and tonumber(row.amount.text)
end

-- The amount typed into the Bank tab's pay field, if any.
---@param player LuaPlayer
---@return number?
function gui.repay_amount(player)
  local frame = window(player)
  return frame and tonumber(frame.inner.pane.bank.repay.pay.amount.text)
end

-- The Prices tab of the player's market window, if it's open.
---@param player LuaPlayer
---@return LuaGuiElement?
function gui.prices_tab(player)
  local frame = window(player)
  return frame and frame.inner.pane.prices
end

-- Opens the Prices tab on an item's chart.
---@param player LuaPlayer
---@param key string market key
function gui.show_chart(player, key)
  local frame = window(player)
  if not frame then
    return
  end
  price_gui.select(frame.inner.pane.prices, key)
  frame.inner.pane.selected_tab_index = TABS.prices
  gui.refresh_player(player)
end

-- From the price chart: the Orders tab with the item filled in.
---@param player LuaPlayer
---@param key string market key
function gui.quick_order(player, key)
  local frame = window(player)
  if not frame then
    return
  end
  local name, quality = markets.split(key)
  local picker = frame.inner.pane.orders.form.item
  picker.elem_value = gui_util.quality_enabled() and { name = name, quality = quality } or name
  frame.inner.pane.selected_tab_index = TABS.orders
  gui.refresh_player(player)
end

-- From the price chart: a held sell rule for the item on the export terminal picked on the Exports
-- tab, which then opens for the player to set its prices.
---@param player LuaPlayer
---@param key string market key
---@return LocalisedString? refusal
function gui.quick_sell(player, key)
  local frame = window(player)
  if not frame then
    return nil
  end
  local tabs = frame.inner.pane
  local dropdown = tabs.exports.picker.terminal
  local units = (dropdown.tags.units or {}) --[[@as integer[] ]]
  local terminal = terminals.get(units[dropdown.selected_index] or 0)
  if not terminal or terminal.kind == terminals.FLUID then
    return { "cm.export-need-terminal" }
  end
  local name, quality = markets.split(key)
  exports.add_rule(terminal)
  local rules = terminal.rules --[[@as cm.ExportRule[] ]]
  exports.set_field(
    terminal,
    #rules,
    "item",
    quality ~= "normal" and { name = name, quality = quality } or name
  )
  rules[#rules].held = true
  tabs.selected_tab_index = TABS.exports
  gui.refresh_player(player)
  return nil
end

return gui

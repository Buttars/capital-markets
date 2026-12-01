local catalog = require("scripts.catalog")
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local imports = require("scripts.imports")
local loan = require("scripts.loan")
local market = require("scripts.market")
local prices = require("scripts.prices")
local price_gui = require("scripts.price_gui")
local search = require("scripts.search")
local starter_post = require("scripts.starter_post")
local terminal_gui = require("scripts.terminal_gui")
local hud = require("scripts.hud")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local gui = {}

local WINDOW = "cm_market"
local POST_PANEL = "cm_post_panel"
local TABS = { catalog = 1, prices = 2, orders = 3, exports = 4, bank = 5 }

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

local function bundle_tooltip(bundle)
  local lines = { "", { "cm.bundle-tooltip", bundle.discount } }
  for _, entry in pairs(bundle.entries) do
    table.insert(lines, { "", "\n[technology=" .. entry.tech .. "] ", entry.name })
  end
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
  inner.header.balance.caption = credits.text(w.balance)
  content.fee.caption = { "cm.post-fee", fee }

  for _, item in pairs(catalog.sellables()) do
    local name = content.prices["name:" .. item]
    local price = content.prices[item]
    local required = catalog.sale_knowledge(item)
    if required and not wallet.owns(w, required) then
      local tooltip = { "cm.requires", required.name }
      price.caption = { "cm.locked" }
      price.tooltip = tooltip
      name.tooltip = tooltip
      price.style.font_color = gui_util.GREY
      name.style.font_color = gui_util.GREY
    else
      price.caption = credits.text(market.post_sell_price(item) or 0)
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
  local kinds = { knowledge = {}, recipes = {}, upgrades = {} }

  local bundle_rows = sorted_by_tier(catalog.bundles(), function(bundle)
    return catalog.bundle_price(bundle, owns)
  end)
  for _, row in pairs(bundle_rows) do
    local bundle = row.item
    table.insert(bundles, {
      key = "bundle:" .. bundle.id,
      internal = bundle.id,
      sprite = bundle.sprite,
      caption = bundle.name,
      tooltip = bundle_tooltip(bundle),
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
    })
  end
  return bundles, kinds
end

-- Rows are flows rather than table cells: hiding cells in a table shifts the rest out of their
-- columns, while a hidden flow takes its whole row with it.
---@param parent LuaGuiElement
local function add_section(parent, name, caption, rows)
  if #rows == 0 then
    return
  end
  local section = spaced(parent, name, 4)
  section.add({ type = "label", name = "header", caption = caption, style = "caption_label" })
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
  end
end

---@param tabs LuaGuiElement
---@return LuaGuiElement content
local function add_tab(tabs, name, caption)
  local tab = tabs.add({ type = "tab", name = name .. "_tab", caption = caption })
  local content = tabs.add({ type = "flow", name = name, direction = "vertical" })
  content.style.padding = 12
  content.style.vertical_spacing = 8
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
  local field = header.add({
    type = "textfield",
    name = "search",
    tooltip = { "cm.search-tooltip" },
    tags = { cm_action = "search" },
  })
  field.style.width = 200

  local scroll = tab.add({ type = "scroll-pane", name = "list" })
  scroll.style.maximal_height = 480
  local sections = spaced(scroll, "sections", 8)
  local bundles, kinds = catalog_rows(w)
  add_section(sections, "bundles", { "cm.bundles" }, bundles)
  add_section(sections, "knowledge", { "cm.knowledge" }, kinds.knowledge)
  add_section(sections, "recipes", { "cm.recipes" }, kinds.recipes)
  add_section(sections, "upgrades", { "cm.upgrades" }, kinds.upgrades)
  local empty = sections.add({ type = "label", name = "no_results", caption = { "cm.no-results" } })
  empty.visible = false

  for _, rows in pairs({ bundles, kinds.knowledge, kinds.recipes, kinds.upgrades }) do
    search.request(player, rows)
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
    elem_type = "item",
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
  local status = tab.add({ type = "label", name = "hint" })
  status.style.font_color = gui_util.GREY

  tab.add({ type = "line" })
  tab.add({ type = "label", caption = { "cm.incoming" }, style = "caption_label" })
  tab.add({ type = "flow", name = "incoming", direction = "vertical" })
end

-- Buying by hand at the post is always offered; import terminals are listed after it and
-- preselected when there is one, since they're the cheaper way once built.
---@param player LuaPlayer
---@param tab LuaGuiElement
local function refresh_orders_tab(player, tab, w, wallet_id)
  local form = tab.form
  local list = terminals.list(wallet_id, terminals.IMPORT)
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

  local item = form.item.elem_value --[[@as string?]]
  local count = tonumber(form.quantity.text)
  local price = item and (by_hand and market.post_buy_price(item) or market.buy_price(item))
  if item and not price then
    tab.quote.caption = { "cm.order-not-for-sale" }
    form.place.enabled = false
  elseif item and price and count and count >= 1 and count <= imports.MAX_QUANTITY then
    count = math.floor(count)
    local total = market.quote_buy(item, count, by_hand) or 0
    local icon = "[item=" .. item .. "]"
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
    form.place.enabled = reachable and w.balance >= total
  else
    tab.quote.caption = ""
    form.place.enabled = false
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

---@param tab LuaGuiElement
local function refresh_exports_tab(tab, w, wallet_id)
  local dropdown = tab.picker.terminal
  local unit = sync_dropdown(
    dropdown,
    terminal_options(terminals.list(wallet_id, terminals.EXPORT)),
    "export-select"
  )
  local terminal = terminals.get(unit)
  tab.no_terminal.visible = terminal == nil
  if not terminal then
    tab.editor.clear()
    return
  end
  local list = terminal_gui.build_rules(tab.editor, terminal)
  terminal_gui.refresh_rules(list, terminal, w)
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
end

---@param tab LuaGuiElement
local function refresh_bank_tab(tab, w)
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
  build_bank_tab(add_tab(tabs, "bank", { "cm.bank" }), w)
  tabs.selected_tab_index = TABS.catalog

  frame.force_auto_center()
  field.focus()
  return frame
end

---@param section LuaGuiElement
---@param level? integer the level an infinite upgrade's button buys
local function refresh_row(section, key, price, owned, balance, level)
  local line = section[key]
  if not line then
    return
  end
  local button = line.buy
  line.price.caption = owned and "" or credits.text(price)
  if owned then
    button.caption = { "cm.owned" }
    button.enabled = false
    button.tooltip = ""
  else
    button.caption = level and { "cm.buy-level", level } or { "cm.buy" }
    button.enabled = balance >= price
    button.tooltip = button.enabled and "" or { "cm.cannot-afford" }
  end
end

---@param frame LuaGuiElement
---@param player LuaPlayer
local function refresh_window(player, frame, w, wallet_id)
  frame.inner.header.balance.caption = credits.text(w.balance)
  local tabs = frame.inner.pane
  local scroll = tabs.catalog.list.sections
  local function owns(entry)
    return wallet.owns(w, entry)
  end

  if scroll.bundles then
    for _, bundle in pairs(catalog.bundles()) do
      local price = catalog.bundle_price(bundle, owns)
      refresh_row(scroll.bundles, "bundle:" .. bundle.id, price, price == 0, w.balance)
    end
  end
  for _, entry in pairs(catalog.entries()) do
    local section = scroll[entry.kind]
    if section then
      local level = entry.infinite and catalog.next_level(entry, w) or nil
      refresh_row(section, entry.tech, catalog.price(entry, w), owns(entry), w.balance, level)
    end
  end

  if tabs.selected_tab_index == TABS.prices then
    price_gui.refresh(tabs.prices)
  end
  refresh_orders_tab(player, tabs.orders, w, wallet_id)
  refresh_exports_tab(tabs.exports, w, wallet_id)
  refresh_bank_tab(tabs.bank, w)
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
  for _, name in pairs({ POST_PANEL, "cm_import_panel", "cm_export_panel" }) do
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
  local terms = search.terms(tab.catalog_header.search.text)
  local sections = tab.list.sections
  local any = false
  for _, section in pairs(sections.children) do
    if section.name ~= "no_results" then
      local shown = false
      for _, line in pairs(section.children) do
        if line.name ~= "header" then
          line.visible = search.matches(player, terms, line.name, line.tags.search --[[@as string]])
          shown = shown or line.visible
        end
      end
      section.header.visible = shown
      any = any or shown
    end
  end
  sections.no_results.visible = not any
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
  return imports.place(
    player,
    form.item.elem_value --[[@as string?]],
    tonumber(form.quantity.text),
    units[form.terminal.selected_index]
  )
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

return gui

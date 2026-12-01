-- The market window's Prices tab: a filterable item list and a candle chart built from tinted
-- sprites, since Factorio has no chart widget.
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local market = require("scripts.market")
local markets = require("scripts.markets")
local prices = require("scripts.prices")
local search = require("scripts.search")

local price_gui = {}

local CHART_HEIGHT = 160
local VOLUME_HEIGHT = 36
local CANDLE_WIDTH = 6
local WICK_WIDTH = 2
local CANDLES = 60

---@return LuaItemPrototype[]
local function priced_items()
  local list = {}
  for name, item in pairs(prototypes.item) do
    if not item.hidden and not item.parameter and prices.base(name) then
      table.insert(list, item)
    end
  end
  table.sort(list, function(a, b)
    if a.group.order ~= b.group.order then
      return a.group.order < b.group.order
    end
    if a.subgroup.order ~= b.subgroup.order then
      return a.subgroup.order < b.subgroup.order
    end
    if a.order ~= b.order then
      return a.order < b.order
    end
    return a.name < b.name
  end)
  return list
end

---@param label LuaGuiElement
---@param item string
local function show_deviation(label, item)
  local base = prices.base(item)
  local price = markets.price(item)
  if not base or not price or base <= 0 then
    label.caption = ""
    return
  end
  local percent = math.floor((price - base) / base * 100 + 0.5)
  if percent == 0 then
    label.caption = "–"
    label.style.font_color = gui_util.GREY
  else
    label.caption = (percent > 0 and "▲ " or "▼ ") .. math.abs(percent) .. "%"
    label.style.font_color = percent > 0 and { 0.45, 1, 0.45 } or { 1, 0.45, 0.45 }
  end
end

---@param player LuaPlayer
---@param tab LuaGuiElement
function price_gui.build(player, tab)
  tab.tags = { item = "", period = "1m" }
  local columns = tab.add({ type = "flow", name = "columns", direction = "horizontal" })
  columns.style.horizontal_spacing = 12

  local left = gui_util.spaced(columns, "left", 8)
  local filters = left.add({ type = "flow", name = "filters", direction = "horizontal" })
  filters.style.horizontal_spacing = 8

  local items = priced_items()
  local groups, captions, seen = { "" }, { { "cm.all-categories" } }, {}
  for _, item in pairs(items) do
    if not seen[item.group.name] then
      seen[item.group.name] = true
      table.insert(groups, item.group.name)
      table.insert(captions, item.group.localised_name)
    end
  end
  local category = filters.add({
    type = "drop-down",
    name = "category",
    items = captions,
    selected_index = 1,
    tags = { cm_action = "price-filter", groups = groups },
  })
  category.style.width = 150
  local field = filters.add({
    type = "textfield",
    name = "search",
    tooltip = { "cm.search-tooltip" },
    tags = { cm_action = "price-filter" },
  })
  field.style.width = 150

  local scroll = left.add({ type = "scroll-pane", name = "list" })
  scroll.style.height = 420
  scroll.style.width = 320
  local rows = gui_util.spaced(scroll, "rows", 2)
  local requests = {}
  for _, item in pairs(items) do
    local row = rows.add({
      type = "flow",
      name = item.name,
      direction = "horizontal",
      tags = { group = item.group.name },
    })
    row.style.vertical_align = "center"
    row.style.horizontal_spacing = 4
    local pick = row.add({
      type = "button",
      name = "pick",
      style = "list_box_item",
      caption = { "", "[item=" .. item.name .. "] ", item.localised_name },
      tags = { cm_action = "price-select", item = item.name },
    })
    pick.style.width = 180
    local price = row.add({ type = "label", name = "price" })
    price.style.width = 60
    price.style.horizontal_align = "right"
    local change = row.add({ type = "label", name = "change" })
    change.style.width = 52
    change.style.horizontal_align = "right"
    table.insert(requests, { key = "item:" .. item.name, caption = item.localised_name })
  end
  search.request(player, requests)

  local right = gui_util.spaced(columns, "right", 8)
  right.style.width = 560
  local header = right.add({ type = "flow", name = "header", direction = "horizontal" })
  header.style.vertical_align = "center"
  header.style.horizontal_spacing = 8
  header.add({
    type = "label",
    name = "title",
    caption = { "cm.price-pick" },
    style = "caption_label",
  })
  local pusher = header.add({ type = "empty-widget" })
  pusher.style.horizontally_stretchable = true
  for _, period in pairs(markets.PERIODS) do
    header.add({
      type = "button",
      name = "period:" .. period.name,
      caption = { "cm.period-" .. period.name },
      style = "tool_button",
      tags = { cm_action = "price-period", period = period.name },
    })
  end
  local quote = right.add({ type = "label", name = "quote" })
  quote.style.single_line = false

  local plot = right.add({ type = "flow", name = "plot", direction = "horizontal" })
  plot.style.horizontal_spacing = 6
  local axis = plot.add({ type = "flow", name = "axis", direction = "vertical" })
  axis.style.height = CHART_HEIGHT
  axis.style.width = 56
  axis.add({ type = "label", name = "high" })
  local gap = axis.add({ type = "empty-widget" })
  gap.style.vertically_stretchable = true
  axis.add({ type = "label", name = "low" })
  local candles = plot.add({ type = "flow", name = "candles", direction = "horizontal" })
  candles.style.horizontal_spacing = 2
  candles.style.height = CHART_HEIGHT

  local volume = right.add({ type = "flow", name = "volume", direction = "horizontal" })
  volume.style.horizontal_spacing = 2
  volume.style.left_padding = 62
  volume.style.height = VOLUME_HEIGHT
  local legend = right.add({ type = "label", name = "legend" })
  legend.style.font_color = gui_util.GREY
end

---@param parent LuaGuiElement
---@param sprite string?
---@param width integer
---@param height integer
local function block(parent, sprite, width, height)
  if height <= 0 then
    return
  end
  local element
  if sprite then
    element = parent.add({ type = "sprite", sprite = sprite })
    element.style.stretch_image_to_widget_size = true
  else
    element = parent.add({ type = "empty-widget" })
  end
  element.style.width = width
  element.style.height = height
end

---@param right LuaGuiElement
---@param candles cm.Candle[]
local function draw(right, candles)
  local plot = right.plot
  plot.candles.clear()
  right.volume.clear()

  local high, low, most = -math.huge, math.huge, 0
  for _, candle in pairs(candles) do
    high = math.max(high, candle.high)
    low = math.min(low, candle.low)
    most = math.max(most, candle.sold + candle.bought)
  end
  -- Keep a flat line off the chart's edges and give tiny moves some room.
  local pad = math.max((high - low) * 0.1, high * 0.02, 0.5)
  local top, bottom = high + pad, math.max(0, low - pad)
  local range = top - bottom
  local function y(value)
    return math.floor((top - value) / range * CHART_HEIGHT + 0.5)
  end

  plot.axis.high.caption = credits.text(math.floor(top + 0.5))
  plot.axis.low.caption = credits.text(math.floor(bottom + 0.5))

  for _, candle in pairs(candles) do
    local column = plot.candles.add({ type = "flow", direction = "vertical" })
    column.style.vertical_spacing = 0
    column.style.width = CANDLE_WIDTH
    column.style.horizontal_align = "center"
    local rising = candle.close >= candle.open
    local sprite = rising and "cm-chart-up" or "cm-chart-down"
    local body_top = y(math.max(candle.open, candle.close))
    local body_bottom = math.max(body_top + 1, y(math.min(candle.open, candle.close)))
    local wick_top = math.min(body_top, y(candle.high))
    local wick_bottom = math.max(body_bottom, y(candle.low))
    block(column, nil, CANDLE_WIDTH, wick_top)
    block(column, sprite, WICK_WIDTH, body_top - wick_top)
    block(column, sprite, CANDLE_WIDTH, body_bottom - body_top)
    block(column, sprite, WICK_WIDTH, wick_bottom - body_bottom)

    local bar = right.volume.add({ type = "flow", direction = "vertical" })
    bar.style.vertical_spacing = 0
    bar.style.width = CANDLE_WIDTH
    local traded = candle.sold + candle.bought
    local height = most > 0 and math.floor(traded / most * VOLUME_HEIGHT + 0.5) or 0
    block(bar, nil, CANDLE_WIDTH, VOLUME_HEIGHT - height)
    block(bar, "cm-chart-volume", CANDLE_WIDTH, height)
  end
end

---@param player LuaPlayer
---@param tab LuaGuiElement
function price_gui.apply_filter(player, tab)
  local filters = tab.columns.left.filters
  local groups = (filters.category.tags.groups or {}) --[[@as string[] ]]
  local group = groups[filters.category.selected_index] or ""
  local terms = search.terms(filters.search.text)
  for _, row in pairs(tab.columns.left.list.rows.children) do
    row.visible = (group == "" or row.tags.group == group)
      and search.matches(player, terms, "item:" .. row.name, row.name)
  end
end

---@param tab LuaGuiElement
---@param item string
function price_gui.select(tab, item)
  markets.track(item)
  tab.tags = { item = item, period = tab.tags.period }
end

---@param tab LuaGuiElement
---@param period string
function price_gui.set_period(tab, period)
  tab.tags = { item = tab.tags.item, period = period }
end

---@param tab LuaGuiElement
function price_gui.refresh(tab)
  for _, row in pairs(tab.columns.left.list.rows.children) do
    if row.visible then
      local price = markets.price(row.name)
      row.price.caption = price and credits.text(math.floor(price + 0.5)) or ""
      show_deviation(row.change, row.name)
    end
  end

  local item = tab.tags.item --[[@as string]]
  local period = tab.tags.period --[[@as string]]
  local right = tab.columns.right
  for _, choice in pairs(markets.PERIODS) do
    right.header["period:" .. choice.name].toggled = choice.name == period
  end
  local entry = item ~= "" and markets.entry(item)
  if not entry then
    right.header.title.caption = { "cm.price-pick" }
    right.quote.caption = ""
    right.legend.caption = ""
    right.plot.candles.clear()
    right.volume.clear()
    return
  end

  right.header.title.caption =
    { "", "[item=" .. item .. "] ", prototypes.item[item].localised_name }
  right.quote.caption = {
    "cm.price-quote",
    credits.text(math.floor(entry.price + 0.5)),
    credits.text(math.floor((prices.base(item) or 0) + 0.5)),
    credits.text(market.sell_price(item) or 0),
    credits.text(market.buy_price(item) or 0),
  }
  local list = entry.candles[period] or {}
  local shown = {}
  for i = math.max(1, #list - CANDLES + 1), #list do
    table.insert(shown, list[i])
  end
  local sold, bought = 0, 0
  for _, candle in pairs(shown) do
    sold = sold + candle.sold
    bought = bought + candle.bought
  end
  right.legend.caption = { "cm.price-legend", { "cm.period-" .. period }, sold, bought }
  draw(right, shown)
end

return price_gui

-- The market window's Prices tab: a filterable item list and a candle chart built from tinted
-- sprites, since Factorio has no chart widget.
local chart = require("scripts.chart")
local catalog = require("scripts.catalog")
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local market_events = require("scripts.events")
local manipulation = require("scripts.manipulation")
local market = require("scripts.market")
local markets = require("scripts.markets")
local prices = require("scripts.prices")
local places = require("scripts.places")
local search = require("scripts.search")
local wallet = require("scripts.wallet")

local price_gui = {}

local CANDLES = 60

-- The list's sort orders. Each scores a row (higher first) and says what the right-hand column
-- shows; rows with no score sink to the bottom in catalog order.
---@type string[]
local SORTS = {
  "default",
  "price-high",
  "price-low",
  "profit",
  "margin",
  "rising",
  "falling",
  "above-normal",
  "below-normal",
  "volume",
}

-- What the raw materials in one unit are worth. Base prices never change, so it's cached.
---@type table<string, number|false>
local raw_costs = {}

---@param item string
---@return number?
local function raw_cost(item)
  local cost = raw_costs[item]
  if cost == nil then
    cost = catalog.raw_cost(item)
    -- Raw materials cost themselves, which isn't a margin worth ranking.
    if cost <= 0 or cost == prices.base(item) then
      cost = false
    end
    raw_costs[item] = cost
  end
  return cost or nil
end

---@param label LuaGuiElement
---@param caption LocalisedString
---@param color Color?
local function show_metric(label, caption, color)
  label.caption = caption
  label.style.font_color = color or gui_util.WHITE
end

local GREEN = { 0.45, 1, 0.45 }
local RED = { 1, 0.45, 0.45 }

---@param percent number
---@return string
local function arrow(percent)
  local rounded = math.floor(math.abs(percent) + 0.5)
  if rounded == 0 then
    return "–"
  end
  return (percent > 0 and "▲ " or "▼ ") .. rounded .. "%"
end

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
---@param key string
local function show_deviation(label, key)
  local base = markets.normal_value(key)
  local price = markets.price(key)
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
  local news = tab.add({ type = "flow", name = "news", direction = "vertical" })
  news.style.vertical_spacing = 2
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
  local open = places.list()
  if #open > 1 then
    local labels = {}
    for _, id in ipairs(open) do
      table.insert(labels, places.label(id))
    end
    local where = filters.add({
      type = "drop-down",
      name = "where",
      items = labels,
      selected_index = 1,
      tags = { cm_action = "price-filter", markets = open },
    })
    where.style.width = 130
  end
  if gui_util.quality_enabled() then
    local tiers = {}
    for _, tier in pairs(prototypes.quality) do
      if not tier.hidden then
        table.insert(tiers, tier)
      end
    end
    table.sort(tiers, function(a, b)
      return a.level < b.level
    end)
    local names, labels = {}, {}
    for _, tier in ipairs(tiers) do
      table.insert(names, tier.name)
      table.insert(labels, { "", "[quality=" .. tier.name .. "] ", tier.localised_name })
    end
    local quality = filters.add({
      type = "drop-down",
      name = "tier",
      items = labels,
      selected_index = 1,
      tags = { cm_action = "price-filter", qualities = names },
    })
    quality.style.width = 130
  end
  local sort_captions = {}
  for _, name in ipairs(SORTS) do
    table.insert(sort_captions, { "cm.sort-" .. name })
  end
  local sort = left.add({ type = "flow", name = "sorting", direction = "horizontal" })
  sort.style.vertical_align = "center"
  sort.style.horizontal_spacing = 8
  sort.add({ type = "label", caption = { "cm.sort-by" } })
  local order = sort.add({
    type = "drop-down",
    name = "order",
    items = sort_captions,
    selected_index = 1,
    tags = { cm_action = "price-filter" },
  })
  order.style.width = 220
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
      tags = { group = item.group.name, order = #rows.children + 1 },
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
  for _, action in ipairs({ "buy", "sell" }) do
    header.add({
      type = "button",
      name = action .. "_action",
      caption = { "cm.price-" .. action },
      tooltip = { "cm.price-" .. action .. "-tooltip" },
      tags = { cm_action = "price-" .. action },
    })
  end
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
  local build = right.add({ type = "label", name = "build" })
  build.style.single_line = false
  local moves = right.add({ type = "flow", name = "moves", direction = "horizontal" })
  moves.style.horizontal_spacing = 8
  moves.add({ type = "label", caption = { "cm.manipulate" }, tooltip = { "cm.manipulate-tooltip" } })
  for _, action in ipairs({ "flood", "corner", "embargo" }) do
    moves.add({
      type = "button",
      name = action,
      caption = { "cm.manipulate-" .. action },
      tags = { cm_action = "manipulate", action = action },
    })
  end

  local stats = right.add({ type = "label", name = "stats" })
  stats.style.single_line = false
  stats.style.maximal_width = 560
  local depth = right.add({ type = "flow", name = "depth", direction = "horizontal" })
  depth.style.horizontal_spacing = 24
  for _, side in ipairs({ "asks", "bids" }) do
    local column = depth.add({ type = "flow", name = side, direction = "vertical" })
    column.add({ type = "label", caption = { "cm.book-" .. side }, style = "caption_label" })
    local levels = column.add({ type = "table", name = "levels", column_count = 3 })
    levels.style.horizontal_spacing = 12
  end

  local surface = chart.surface()
  local view = right.add({
    type = "camera",
    name = "view",
    position = chart.center(player),
    surface_index = surface.index,
    zoom = chart.ZOOM,
  })
  view.style.width = chart.WIDTH_PX
  view.style.height = chart.HEIGHT_PX
  local legend = right.add({ type = "label", name = "legend" })
  legend.style.font_color = gui_util.GREY
end

-- The quality tier the list and chart show: the dropdown's choice, or normal without quality.
---@param tab LuaGuiElement
---@return string
local function shown_quality(tab)
  local dropdown = tab.columns.left.filters.tier
  if not dropdown then
    return "normal"
  end
  local names = (dropdown.tags.qualities or {}) --[[@as string[] ]]
  return names[dropdown.selected_index] or "normal"
end

-- The market the list and chart show: the dropdown's choice, or Nauvis with a single market.
---@param tab LuaGuiElement
---@return string
local function shown_market(tab)
  local dropdown = tab.columns.left.filters.where
  if not dropdown then
    return places.list()[1] or places.HOME
  end
  local ids = (dropdown.tags.markets or {}) --[[@as string[] ]]
  return ids[dropdown.selected_index] or places.HOME
end

-- Prices, the sort's figure for each row, and the order. Rows keep their catalog position in
-- their `order` tag so the default sort and ties can restore it.
---@param tab LuaGuiElement
local function update_rows(tab)
  local left = tab.columns.left
  local sort = SORTS[left.sorting.order.selected_index] or "default"
  local quality, market_id = shown_quality(tab), shown_market(tab)
  local rows = left.list.rows
  ---@type { row: LuaGuiElement, score: number? }[]
  local scored = {}
  for _, row in pairs(rows.children) do
    local score
    if row.visible then
      local key = markets.key(row.name, quality, market_id)
      local price = markets.price(key)
      local normal = markets.normal_value(key)
      row.price.caption = price and credits.text(math.floor(price + 0.5)) or ""
      local deviation = price and normal and normal > 0 and (price - normal) / normal * 100 or nil
      if sort == "profit" or sort == "margin" then
        local raw = raw_cost(row.name)
        if price and raw then
          local profit = price - raw
          score = sort == "profit" and profit or price / raw
          show_metric(
            row.change,
            sort == "profit" and credits.format(math.floor(profit + 0.5))
              or string.format("%.1f×", price / raw),
            profit >= 0 and GREEN or RED
          )
        else
          show_metric(row.change, "")
        end
      elseif sort == "rising" or sort == "falling" then
        local change = price and market.stats(key).change
        if change then
          score = sort == "rising" and change or -change
          show_metric(
            row.change,
            arrow(change),
            change > 0 and GREEN or change < 0 and RED or gui_util.GREY
          )
        else
          show_metric(row.change, "")
        end
      elseif sort == "volume" then
        local volume = price and market.stats(key).volume or 0
        score = volume > 0 and volume or nil
        show_metric(row.change, volume > 0 and tostring(volume) or "", gui_util.GREY)
      else
        show_deviation(row.change, key)
        if sort == "price-high" then
          score = price
        elseif sort == "price-low" then
          score = price and -price
        elseif sort == "above-normal" then
          score = deviation
        elseif sort == "below-normal" then
          score = deviation and -deviation
        end
      end
    end
    table.insert(scored, { row = row, score = score })
  end
  table.sort(scored, function(a, b)
    if (a.score ~= nil) ~= (b.score ~= nil) then
      return a.score ~= nil
    end
    if a.score and b.score and a.score ~= b.score then
      return a.score > b.score
    end
    return (a.row.tags.order or 0) < (b.row.tags.order or 0)
  end)
  -- Move each row into place by swapping, tracking where the displaced rows went.
  ---@type table<uint32, integer>
  local position = {}
  for index, row in pairs(rows.children) do
    position[row.index] = index
  end
  ---@type table<integer, LuaGuiElement>
  local at = {}
  for index, row in pairs(rows.children) do
    at[index] = row
  end
  for target, entry in ipairs(scored) do
    local current = position[entry.row.index]
    if current ~= target then
      local other = at[target]
      rows.swap_children(target, current)
      at[target], at[current] = entry.row, other
      position[entry.row.index], position[other.index] = target, current
    end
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
  update_rows(tab)
end

-- `item` is an item name from the list (shown at the selected quality) or a market key from the
-- news, whose quality then becomes the selected one.
---@param tab LuaGuiElement
---@param item string
function price_gui.select(tab, item)
  local name, quality = markets.split(item)
  local market_id = shown_market(tab)
  local where = tab.columns.left.filters.where
  if item:find("::", 1, true) then
    market_id = markets.market_of(item)
    for i, candidate in
      ipairs(where and (where.tags.markets or {}) --[[@as string[] ]] or {})
    do
      if candidate == market_id and where then
        where.selected_index = i
      end
    end
  end
  local dropdown = tab.columns.left.filters.tier
  if quality == "normal" then
    quality = shown_quality(tab)
  elseif dropdown then
    for i, candidate in
      ipairs((dropdown.tags.qualities or {}) --[[@as string[] ]])
    do
      if candidate == quality then
        dropdown.selected_index = i
      end
    end
  end
  local key = markets.key(name, quality, market_id)
  markets.track(key)
  tab.tags = { item = key, period = tab.tags.period }
end

---@param tab LuaGuiElement
---@param period string
function price_gui.set_period(tab, period)
  tab.tags = { item = tab.tags.item, period = period }
end

-- One line comparing an item's import price with what it costs to make: imported materials plus
-- crafting time, not the machines.
---@param item string
---@param force LuaForce
---@return LocalisedString
function price_gui.build_vs_buy(item, force)
  local build = market.build_cost(item, force)
  local buy = market.buy_price(item, wallet.get(force))
  if not build or not buy then
    return { "cm.build-none" }
  end
  local difference = math.floor(math.abs(buy - build.per_unit) + 0.5)
  -- Relative to the market price, so it reads as how much cheaper or dearer building is than buying.
  local percent = buy > 0 and math.floor(math.abs(buy - build.per_unit) / buy * 100 + 0.5) or 0
  return {
    "cm.build-vs-buy",
    credits.text(math.floor(build.per_unit + 0.5)),
    credits.text(math.floor(build.materials + 0.5)),
    credits.text(math.floor(build.manufacturing + 0.5)),
    build.unlocked and "[recipe=" .. build.recipe.name .. "]"
      or { "cm.build-locked", "[recipe=" .. build.recipe.name .. "]" },
    credits.text(buy),
    build.per_unit < buy and { "cm.build-cheaper", credits.text(difference), percent }
      or { "cm.buy-cheaper", credits.text(difference), percent },
  }
end

local BOOK_LEVELS = 6
local ASK = { 1, 0.6, 0.55 }
local BID = { 0.55, 0.9, 0.55 }

---@param depth LuaGuiElement
---@param item string market key
local function fill_book(depth, item, w)
  local asks, bids = market.book(item, w)
  for side, levels in pairs({ asks = asks, bids = bids }) do
    local grid = depth[side].levels
    grid.clear()
    for i = 1, math.min(BOOK_LEVELS, #levels) do
      local level = levels[i] --[[@as cm.BookLevel]]
      local price = grid.add({ type = "label", caption = credits.text(level.price) })
      price.style.font_color = side == "asks" and ASK or BID
      price.style.minimal_width = 70
      price.style.horizontal_align = "right"
      local quantity = grid.add({ type = "label", caption = credits.format(level.quantity) })
      quantity.style.minimal_width = 50
      quantity.style.horizontal_align = "right"
      local who =
        grid.add({ type = "label", caption = { level.npc and "cm.book-npc" or "cm.book-player" } })
      who.style.font_color = gui_util.GREY
    end
  end
end

---@param item string market key
---@return LocalisedString
local function book_stats(item)
  local stats = market.stats(item)
  local change = stats.change and string.format("%+.1f%%", stats.change) or "–"
  return {
    "cm.market-stats",
    change,
    credits.format(stats.volume),
    credits.text(math.floor(stats.size + 0.5)),
    string.format("%.0f", stats.demand),
    string.format("%.0f", stats.supply),
  }
end

---@param player LuaPlayer
---@param tab LuaGuiElement
function price_gui.refresh(player, tab)
  tab.news.clear()
  for _, event in pairs(market_events.active()) do
    local percent = math.floor(math.abs(event.multiplier - 1) * 100 + 0.5)
    local line = tab.news.add({
      type = "button",
      style = "list_box_item",
      caption = {
        "cm.news-" .. event.kind,
        markets.icon(event.item),
        percent,
        gui_util.duration(event.ends - game.tick),
      },
      tags = { cm_action = "price-select", item = event.item },
    })
    line.style.horizontally_stretchable = true
  end
  update_rows(tab)

  local item = tab.tags.item --[[@as string]]
  local period = tab.tags.period --[[@as string]]
  local right = tab.columns.right
  for _, choice in pairs(markets.PERIODS) do
    right.header["period:" .. choice.name].toggled = choice.name == period
  end
  local entry = item ~= "" and markets.entry(item)
  if not entry then
    right.header.title.caption = { "cm.price-pick" }
    right.header.buy_action.visible = false
    right.header.sell_action.visible = false
    right.moves.visible = false
    right.quote.caption = ""
    right.build.caption = ""
    right.legend.caption = ""
    right.view.visible = false
    right.stats.caption = ""
    right.depth.asks.levels.clear()
    right.depth.bids.levels.clear()
    chart.clear(player)
    return
  end

  local w = wallet.get(player.force --[[@as LuaForce]])
  local name = markets.split(item)
  right.header.buy_action.visible = true
  right.header.sell_action.visible = true
  right.moves.visible = true
  local cost = manipulation.cost(item)
  local wait = manipulation.cooldown(w)
  for _, action in ipairs({ "flood", "corner", "embargo" }) do
    local button = right.moves[action]
    button.enabled = wait == 0 and wallet.spendable(w) >= cost
    button.tooltip = wait > 0 and { "cm.manipulation-cooldown", math.ceil(wait / 3600) }
      or {
        "cm.manipulate-" .. action .. "-tooltip",
        credits.text(cost),
        settings.global["cm-manipulation-standing"].value --[[@as integer]],
      }
  end
  right.header.title.caption = { "", markets.icon(item), " ", prototypes.item[name].localised_name }
  right.quote.caption = {
    "cm.price-quote",
    credits.text(math.floor(entry.price + 0.5)),
    credits.text(math.floor((markets.normal_value(item) or 0) + 0.5)),
    credits.text(market.sell_price(item, w) or 0),
    credits.text(market.buy_price(item, w) or 0),
  }
  right.build.caption = price_gui.build_vs_buy(name, player.force --[[@as LuaForce]])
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
  right.stats.caption = book_stats(item)
  fill_book(right.depth, item, w)
  right.view.visible = true
  chart.draw(player, { candles = shown, normal = markets.normal_value(item) or entry.price })
end

return price_gui

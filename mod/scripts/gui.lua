local catalog = require("shared.catalog")
local credits = require("scripts.credits")
local wallet = require("scripts.wallet")
local loan = require("scripts.loan")
local starter_post = require("scripts.starter_post")

local gui = {}

local WINDOW = "cm_market"
local POST_PANEL = "cm_post_panel"

local function entry_caption(entry)
  if entry.kind == "knowledge" then
    return { "technology-name." .. entry.tech }
  end
  return prototypes.recipe[entry.id].localised_name
end

local function entry_tooltip(entry)
  if entry.kind == "knowledge" then
    return { "technology-description." .. entry.tech }
  end
  return { "cm.recipe-tooltip", "[recipe=" .. entry.id .. "]" }
end

local function loan_status(w)
  local _, active = next(w.loans)
  if active then
    local minutes = math.max(0, math.ceil((active.next_due_tick - game.tick) / 3600))
    return {
      "cm.loan-status",
      credits.text(active.remaining),
      credits.text(math.min(active.installment, active.remaining)),
      minutes,
      credits.text(active.overdue),
    }
  end
  if w.starter_loan_taken then
    return { "cm.loan-repaid" }
  end
  local terms = loan.starter_terms()
  return {
    "cm.loan-offer",
    credits.text(terms.principal),
    credits.text(terms.total),
    terms.count,
    credits.text(terms.installment),
    terms.interval_minutes,
  }
end

local function add_balance_row(parent, caption)
  local row = parent.add({ type = "flow", name = "balance_row", direction = "horizontal" })
  row.style.vertical_align = "center"
  row.add({ type = "label", caption = caption })
  local spacer = row.add({ type = "empty-widget" })
  spacer.style.horizontally_stretchable = true
  row.add({ type = "label", name = "balance", style = "caption_label" })
end

-- Attached to the starter post's own window, so it only appears while the post is open.
local function ensure_post_panel(player)
  local panel = player.gui.relative[POST_PANEL]
  if panel then
    return panel
  end

  panel = player.gui.relative.add({
    type = "frame",
    name = POST_PANEL,
    direction = "vertical",
    caption = { "cm.post-title" },
    anchor = {
      gui = defines.relative_gui_type.container_gui,
      position = defines.relative_gui_position.right,
      name = "cm-starter-post",
    },
  })
  local content = panel.add({
    type = "frame",
    name = "content",
    direction = "vertical",
    style = "inside_shallow_frame_with_padding",
  })
  content.style.vertical_spacing = 8

  add_balance_row(content, { "cm.balance" })
  content.add({ type = "line" })
  content.add({ type = "label", name = "fee", style = "caption_label" })

  local prices = content.add({ type = "table", name = "prices", column_count = 2 })
  prices.style.horizontal_spacing = 16
  prices.style.column_alignments[2] = "right"
  for _, sellable in pairs(catalog.sellables) do
    local item = prototypes.item[sellable.item]
    prices.add({
      type = "label",
      caption = { "", "[item=" .. sellable.item .. "] ", item.localised_name },
    })
    prices.add({ type = "label", name = sellable.item })
  end

  content.add({ type = "line" })
  local open = content.add({
    type = "button",
    caption = { "cm.open-market" },
    tooltip = { "cm.open-market-tooltip" },
    tags = { cm_action = "open-market" },
  })
  open.style.horizontally_stretchable = true
  return panel
end

local function refresh_post_panel(player, w)
  local content = ensure_post_panel(player).content
  local fee = settings.global["cm-starter-fee"].value
  content.balance_row.balance.caption = credits.text(w.balance)
  content.fee.caption = { "cm.post-fee", fee }

  for _, sellable in pairs(catalog.sellables) do
    local label = content.prices[sellable.item]
    local required = catalog.sale_knowledge[sellable.item]
    if required and not wallet.owns(w, required) then
      label.caption = { "cm.requires", { "technology-name." .. required.tech } }
      label.style.font_color = { 0.6, 0.6, 0.6 }
    else
      label.caption = credits.text(starter_post.net_price(sellable.price, fee))
      label.style.font_color = { 1, 1, 1 }
    end
  end
end

local function build_window(player)
  local frame = player.gui.screen.add({ type = "frame", name = WINDOW, direction = "vertical" })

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

  local content = frame.add({
    type = "frame",
    name = "content",
    direction = "vertical",
    style = "inside_shallow_frame_with_padding",
  })
  content.style.vertical_spacing = 8

  add_balance_row(content, { "cm.balance" })
  content.add({ type = "line" })

  content.add({ type = "label", caption = { "cm.catalog" }, style = "caption_label" })
  local entries = content.add({ type = "table", name = "catalog", column_count = 4 })
  entries.style.horizontal_spacing = 12
  entries.style.vertical_spacing = 4
  entries.style.column_alignments[3] = "right"
  for _, entry in pairs(catalog.entries) do
    local sprite = entry.kind == "knowledge" and "item/" .. entry.icon or "recipe/" .. entry.id
    entries.add({ type = "sprite", sprite = sprite })
    local name = entries.add({
      type = "label",
      caption = entry_caption(entry),
      tooltip = entry_tooltip(entry),
    })
    name.style.minimal_width = 180
    entries.add({ type = "label", caption = credits.text(entry.price) })
    local button = entries.add({
      type = "button",
      name = entry.tech,
      tags = { cm_action = "buy", tech = entry.tech },
    })
    button.style.width = 80
  end

  content.add({ type = "line" })
  content.add({ type = "label", caption = { "cm.bank" }, style = "caption_label" })
  local status = content.add({ type = "label", name = "loan_status" })
  status.style.single_line = false
  status.style.maximal_width = 400
  content.add({
    type = "button",
    name = "take_loan",
    caption = { "cm.take-loan" },
    tags = { cm_action = "take-loan" },
  })

  frame.force_auto_center()
  return frame
end

local function refresh_window(frame, w)
  local content = frame.content
  content.balance_row.balance.caption = credits.text(w.balance)
  for _, entry in pairs(catalog.entries) do
    local button = content.catalog[entry.tech]
    if wallet.owns(w, entry) then
      button.caption = { "cm.owned" }
      button.enabled = false
      button.tooltip = ""
    else
      button.caption = { "cm.buy" }
      button.enabled = w.balance >= entry.price
      button.tooltip = button.enabled and "" or { "cm.cannot-afford" }
    end
  end
  content.loan_status.caption = loan_status(w)
  content.take_loan.visible = not w.starter_loan_taken
end

function gui.refresh_player(player)
  if not wallet.is_team(player.force) then
    return
  end
  local w = wallet.get(player.force)
  refresh_post_panel(player, w)
  local frame = player.gui.screen[WINDOW]
  if frame then
    refresh_window(frame, w)
  end
end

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

function gui.open(player)
  if player.gui.screen[WINDOW] or not wallet.is_team(player.force) then
    return
  end
  player.opened = build_window(player)
  gui.refresh_player(player)
end

function gui.close(player)
  local frame = player.gui.screen[WINDOW]
  if frame then
    frame.destroy()
  end
end

function gui.toggle(player)
  if player.gui.screen[WINDOW] then
    gui.close(player)
  else
    gui.open(player)
  end
end

function gui.is_window(element)
  return element ~= nil and element.valid and element.name == WINDOW
end

return gui

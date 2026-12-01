local catalog = require("shared.catalog")
local wallet = require("scripts.wallet")
local loan = require("scripts.loan")

local gui = {}

local WINDOW = "cm_market"
local TOP_BUTTON = "cm_top"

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
      active.remaining,
      math.min(active.installment, active.remaining),
      minutes,
      active.overdue,
    }
  end
  if w.starter_loan_taken then
    return { "cm.loan-closed" }
  end
  local terms = loan.starter_terms()
  return {
    "cm.loan-offer",
    terms.principal,
    terms.total,
    terms.count,
    terms.installment,
    terms.interval_minutes,
  }
end

function gui.ensure_top(player)
  if not player.gui.top[TOP_BUTTON] then
    player.gui.top.add({ type = "button", name = TOP_BUTTON, tooltip = { "cm.top-tooltip" } })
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

  content.add({ type = "label", caption = { "cm.catalog" }, style = "caption_label" })
  local entries = content.add({ type = "table", name = "catalog", column_count = 3 })
  for _, entry in pairs(catalog.entries) do
    local sprite = entry.kind == "knowledge" and "item/" .. entry.icon or "recipe/" .. entry.id
    entries.add({ type = "sprite", sprite = sprite })
    entries.add({ type = "label", caption = entry_caption(entry), tooltip = entry_tooltip(entry) })
    entries.add({
      type = "button",
      name = entry.tech,
      tags = { cm_action = "buy", tech = entry.tech },
    })
  end

  content.add({ type = "line" })
  content.add({ type = "label", caption = { "cm.bank" }, style = "caption_label" })
  local status = content.add({ type = "label", name = "loan_status" })
  status.style.single_line = false
  status.style.maximal_width = 360
  content.add({
    type = "button",
    name = "take_loan",
    caption = { "cm.take-loan" },
    tags = { cm_action = "take-loan" },
  })

  frame.force_auto_center()
  return frame
end

function gui.refresh_player(player)
  if not wallet.is_team(player.force) then
    return
  end
  local w = wallet.get(player.force)

  gui.ensure_top(player)
  player.gui.top[TOP_BUTTON].caption = { "cm.top-balance", w.balance }

  local frame = player.gui.screen[WINDOW]
  if not frame then
    return
  end
  local content = frame.content
  for _, entry in pairs(catalog.entries) do
    local button = content.catalog[entry.tech]
    if wallet.owns(w, entry) then
      button.caption = { "cm.owned" }
      button.enabled = false
    else
      button.caption = { "cm.buy", entry.price }
      button.enabled = w.balance >= entry.price
    end
  end
  content.loan_status.caption = loan_status(w)
  content.take_loan.visible = not w.starter_loan_taken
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

function gui.toggle(player)
  local frame = player.gui.screen[WINDOW]
  if frame then
    frame.destroy()
    return
  end
  if not wallet.is_team(player.force) then
    return
  end
  player.opened = build_window(player)
  gui.refresh_player(player)
end

function gui.is_window(element)
  return element ~= nil and element.valid and element.name == WINDOW
end

function gui.is_top_button(element)
  return element.name == TOP_BUTTON
end

return gui

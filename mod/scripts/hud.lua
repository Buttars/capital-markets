-- A compact balance readout that shows only while the player carries a remote terminal, so it stays
-- tied to an item rather than being a permanent HUD element (GUI-03).
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local loan = require("scripts.loan")
local price_tag = require("scripts.price_tag")
local wallet = require("scripts.wallet")

local hud = {}

local NAME = "cm_hud"
-- One sample a second; the arrows compare against the oldest, a minute back.
local WINDOW = 60
local UP = { 0.45, 1, 0.45 }
local DOWN = { 1, 0.45, 0.45 }

---@class cm.Sample
---@field balance integer
---@field owed integer

-- Called once a second for every wallet.
function hud.sample()
  for _, w in pairs(storage.cm.wallets) do
    w.samples = w.samples or {}
    table.insert(w.samples, { balance = w.balance, owed = loan.owed(w) })
    while #w.samples > WINDOW + 1 do
      table.remove(w.samples, 1)
    end
  end
end

---@param label LuaGuiElement
---@param change number
---@param rising_is_good boolean
local function show_change(label, change, rising_is_good)
  label.visible = change ~= 0
  if change == 0 then
    return
  end
  local good = (change > 0) == rising_is_good
  label.caption = (change > 0 and "▲ " or "▼ ") .. credits.format(math.abs(change))
  label.style.font_color = good and UP or DOWN
end

---@param player LuaPlayer
---@return LuaGuiElement
local function ensure(player)
  local frame = player.gui.top[NAME]
  if frame and frame.tags.layout == gui_util.LAYOUT then
    return frame
  end
  if frame then
    frame.destroy()
  end
  frame = player.gui.top.add({
    type = "frame",
    name = NAME,
    direction = "vertical",
    style = "inside_shallow_frame_with_padding",
    tags = { layout = gui_util.LAYOUT },
  })
  for _, row_name in pairs({ "balance_row", "loan_row" }) do
    local row = frame.add({ type = "flow", name = row_name, direction = "horizontal" })
    row.style.horizontal_spacing = 8
    row.style.vertical_align = "center"
    if row_name == "balance_row" then
      row.add({
        type = "sprite-button",
        sprite = "cm-credits",
        style = "tool_button",
        tooltip = { "cm.hud-open" },
        tags = { cm_action = "open-market" },
      })
    end
    row.add({ type = "label", name = "amount", style = "caption_label" })
    row.add({ type = "label", name = "change", tooltip = { "cm.hud-change-tooltip" } })
  end
  local tag =
    frame.add({ type = "label", name = "price_row", tooltip = { "cm.hud-price-tooltip" } })
  tag.style.font_color = { 0.8, 0.8, 0.8 }
  return frame
end

---@param player LuaPlayer
function hud.refresh(player)
  local show = player.mod_settings["cm-show-balance"].value
    and player.get_item_count(gui_util.REMOTE) > 0
  local frame = player.gui.top[NAME]
  if not show then
    if frame then
      frame.visible = false
    end
    return
  end

  local w = wallet.get(player.force --[[@as LuaForce]])
  frame = ensure(player)
  frame.visible = true
  local oldest = w.samples and w.samples[1]
  local owed = loan.owed(w)

  frame.balance_row.amount.caption = credits.text(w.balance)
  show_change(frame.balance_row.change, oldest and w.balance - oldest.balance or 0, true)

  frame.loan_row.visible = owed > 0
  frame.loan_row.amount.caption = { "cm.hud-loan", credits.text(owed) }
  show_change(frame.loan_row.change, oldest and owed - oldest.owed or 0, false)

  -- The item held in the cursor, the nearest thing to hovering an inventory slot.
  local stack = player.cursor_stack
  local quote = stack
    and stack.valid_for_read
    and price_tag.quote(
      player,
      stack.name,
      (stack.quality --[[@as LuaQualityPrototype]]).name,
      player.surface
    )
  frame.price_row.visible = quote ~= nil and quote ~= false
  if quote and stack then
    frame.price_row.caption = { "", "[item=" .. stack.name .. "] ", quote }
  end
end

return hud

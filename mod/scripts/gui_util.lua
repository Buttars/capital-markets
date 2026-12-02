local credits = require("scripts.credits")
local markets = require("scripts.markets")

local gui_util = {}

-- Bump when any panel or window layout changes. They persist in saves, and a control-only change
-- doesn't trigger on_configuration_changed to rebuild them.
gui_util.LAYOUT = 36

gui_util.REMOTE = "cm-remote-terminal"
gui_util.ICON_SIZE = 24
gui_util.GREY = { 0.6, 0.6, 0.6 }
gui_util.WHITE = { 1, 1, 1 }

-- Frames and scroll panes can't space their children; a vertical flow inside them can.
---@param parent LuaGuiElement
---@return LuaGuiElement
function gui_util.spaced(parent, name, spacing)
  local flow = parent.add({ type = "flow", name = name, direction = "vertical" })
  flow.style.vertical_spacing = spacing
  return flow
end

---@param parent LuaGuiElement
---@param size? integer
---@return LuaGuiElement
function gui_util.add_icon(parent, sprite, size)
  local icon = parent.add({ type = "sprite", sprite = sprite })
  icon.style.width = size or gui_util.ICON_SIZE
  icon.style.height = size or gui_util.ICON_SIZE
  icon.style.stretch_image_to_widget_size = true
  return icon
end

-- A vanilla-style subheader bar with a caption on the left and a named value label on the right.
---@param parent LuaGuiElement
---@param caption LocalisedString
---@param value_name string
---@return LuaGuiElement
function gui_util.subheader(parent, caption, value_name)
  local header = parent.add({ type = "frame", name = "header", style = "subheader_frame" })
  header.style.horizontally_stretchable = true
  header.add({
    type = "label",
    name = "title",
    caption = caption,
    style = "subheader_caption_label",
  })
  local pusher = header.add({ type = "empty-widget" })
  pusher.style.horizontally_stretchable = true
  header.add({ type = "label", name = value_name, style = "subheader_semibold_label" })
  return header
end

-- A relative panel anchored to the right of a container's own window, rebuilt when stale.
---@param player LuaPlayer
---@param name string
---@param entity_name string
---@param caption LocalisedString
---@param gui_type? defines.relative_gui_type the entity window to attach to; a container's by default
---@return LuaGuiElement panel
---@return boolean fresh
function gui_util.relative_panel(player, name, entity_name, caption, gui_type)
  local panel = player.gui.relative[name]
  if panel and panel.tags.layout == gui_util.LAYOUT then
    return panel, false
  end
  if panel then
    panel.destroy()
  end
  panel = player.gui.relative.add({
    type = "frame",
    name = name,
    direction = "vertical",
    caption = caption,
    tags = { layout = gui_util.LAYOUT },
    anchor = {
      gui = gui_type or defines.relative_gui_type.container_gui,
      position = defines.relative_gui_position.right,
      name = entity_name,
    },
  })
  return panel, true
end

-- GUI-03: the balance, plus what the credit line can still lend, wherever money is shown.
---@return LocalisedString
function gui_util.balance(w)
  local available = math.max(0, (w.credit_limit or 0) + math.min(0, w.balance))
  if w.frozen then
    return { "cm.balance-frozen", credits.text(w.balance) }
  end
  if available <= 0 then
    return credits.text(w.balance)
  end
  return { "cm.balance-with-credit", credits.text(w.balance), credits.text(available) }
end

-- COMP-03: quality pickers only appear when the quality mod is active.
---@return boolean
function gui_util.quality_enabled()
  return script.active_mods["quality"] ~= nil
end

---@return "item"|"item-with-quality"
function gui_util.item_picker()
  return gui_util.quality_enabled() and "item-with-quality" or "item"
end

-- The market key an item picker holds: a quality-aware picker gives { name, quality }.
---@param element LuaGuiElement
---@return string?
function gui_util.picked_key(element)
  local value = element.elem_value
  if type(value) == "table" then
    return markets.key(value.name --[[@as string]], value.quality --[[@as string?]])
  end
  return value --[[@as string?]]
end

-- Preset arguments for an item picker showing `item` at `quality`.
---@param item string?
---@param quality string?
---@return table
function gui_util.picker_value(item, quality)
  if not item then
    return {}
  end
  if gui_util.quality_enabled() then
    return { ["item-with-quality"] = { name = item, quality = quality or "normal" } }
  end
  return { item = item }
end

---@param ticks integer
---@return string
function gui_util.duration(ticks)
  local seconds = math.max(0, math.ceil(ticks / 60))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

return gui_util

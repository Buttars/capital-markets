local gui_util = {}

-- Bump when any panel or window layout changes. They persist in saves, and a control-only change
-- doesn't trigger on_configuration_changed to rebuild them.
gui_util.LAYOUT = 7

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
---@return LuaGuiElement panel
---@return boolean fresh
function gui_util.relative_panel(player, name, entity_name, caption)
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
      gui = defines.relative_gui_type.container_gui,
      position = defines.relative_gui_position.right,
      name = entity_name,
    },
  })
  return panel, true
end

---@param ticks integer
---@return string
function gui_util.duration(ticks)
  local seconds = math.max(0, math.ceil(ticks / 60))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

return gui_util

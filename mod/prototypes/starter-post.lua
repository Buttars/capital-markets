local tint = { r = 1, g = 0.8, b = 0.35 }

local post = table.deepcopy(data.raw.container["steel-chest"])
post.name = "cm-starter-post"
post.minable = nil
post.fast_replaceable_group = nil
post.next_upgrade = nil
post.circuit_connector = nil
post.circuit_wire_max_distance = 0
post.inventory_size = 32
post.collision_box = { { -0.9, -0.9 }, { 0.9, 0.9 } }
post.selection_box = { { -1, -1 }, { 1, 1 } }
post.icons = { { icon = post.icon, icon_size = post.icon_size or 64, tint = tint } }
post.icon = nil

local layers = post.picture.layers or { post.picture }
for _, layer in pairs(layers) do
  layer.scale = (layer.scale or 1) * 2
  if layer.shift then
    layer.shift = { layer.shift[1] * 2, layer.shift[2] * 2 }
  end
  if not layer.draw_as_shadow then
    layer.tint = tint
  end
end

data:extend({ post })

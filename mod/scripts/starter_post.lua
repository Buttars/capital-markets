local catalog = require("shared.catalog")
local credits = require("scripts.credits")
local wallet = require("scripts.wallet")
local loan = require("scripts.loan")

local starter_post = {}

local NAME = "cm-starter-post"
local REFUSAL_COOLDOWN = 5 * 60
local SALE_COLOR = { 0.6, 1, 0.6 }

-- The fee is rounded per unit so the price shown on the post panel is exactly what is paid.
function starter_post.net_price(price, fee)
  return price - math.floor(price * fee / 100)
end

local function is_post(entity)
  return entity ~= nil and entity.valid and entity.name == NAME
end

function starter_post.ensure(force)
  local id = wallet.id(force)
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == NAME and terminal.wallet_id == id and terminal.entity.valid then
      return
    end
  end

  local surface = game.surfaces.nauvis
  local spawn = force.get_spawn_position(surface)
  surface.request_to_generate_chunks(spawn, 2)
  surface.force_generate_chunk_requests()
  local position = surface.find_non_colliding_position(NAME, { spawn.x + 6, spawn.y }, 32, 1)
  if not position then
    return
  end

  local entity = surface.create_entity({ name = NAME, position = position, force = force })
  entity.destructible = false
  storage.cm.terminals[entity.unit_number] = {
    kind = NAME,
    entity = entity,
    wallet_id = id,
    market_id = "nauvis",
    refused = {},
  }
end

local function show_text(terminal, text, color)
  local entity = terminal.entity
  for _, player in pairs(entity.force.connected_players) do
    if player.surface == entity.surface then
      player.create_local_flying_text({ text = text, position = entity.position, color = color })
    end
  end
end

local function refuse(terminal, item, required)
  local last = terminal.refused[item]
  if last and game.tick - last < REFUSAL_COOLDOWN then
    return
  end
  terminal.refused[item] = game.tick

  local icon = "[item=" .. item .. "]"
  local message = required
      and { "cm.requires-knowledge", icon, { "technology-name." .. required.tech } }
    or { "cm.no-buyer", icon }
  show_text(terminal, message)
end

local function process(terminal, fee)
  local w = storage.cm.wallets[terminal.wallet_id]
  local inventory = terminal.entity.get_inventory(defines.inventory.chest)
  local earned = 0

  for _, stack in pairs(inventory.get_contents()) do
    local price = catalog.prices[stack.name]
    local required = catalog.sale_knowledge[stack.name]
    if price and not (required and not wallet.owns(w, required)) then
      earned = earned + inventory.remove(stack) * starter_post.net_price(price, fee)
    else
      refuse(terminal, stack.name, required)
    end
  end

  if earned > 0 then
    local received = loan.garnish(w, earned)
    wallet.credit(w, received)
    show_text(terminal, { "cm.sold", credits.text(received) }, SALE_COLOR)
  end
end

function starter_post.process_all()
  local fee = settings.global["cm-starter-fee"].value
  for unit_number, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == NAME then
      if terminal.entity.valid then
        process(terminal, fee)
      else
        storage.cm.terminals[unit_number] = nil
      end
    end
  end
end

-- TERM-06: the post accepts goods by hand only, so inserters and loaders may not attach to it.
function starter_post.on_built(event)
  local entity = event.entity
  local attached
  if entity.type == "inserter" then
    attached = is_post(entity.drop_target) or is_post(entity.pickup_target)
  else
    attached = is_post(entity.loader_container)
  end
  if not attached then
    return
  end

  local player = event.player_index and game.get_player(event.player_index)
  if player then
    player.mine_entity(entity, true)
    player.create_local_flying_text({ text = { "cm.hand-insert-only" }, create_at_cursor = true })
  else
    entity.order_deconstruction(entity.force)
  end
end

starter_post.built_filters = {
  { filter = "type", type = "inserter" },
  { filter = "type", type = "loader" },
  { filter = "type", type = "loader-1x1" },
}

return starter_post

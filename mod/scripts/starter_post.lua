local catalog = require("scripts.catalog")
local coins = require("scripts.coins")
local market = require("scripts.market")
local markets = require("scripts.markets")
local licenses = require("scripts.licenses")
local credits = require("scripts.credits")
local wallet = require("scripts.wallet")
local loan = require("scripts.loan")

local starter_post = {}

local NAME = "cm-starter-post"
local REFUSAL_COOLDOWN = 5 * 60
local SALE_COLOR = { 0.6, 1, 0.6 }

-- The wallet's starter post entity, if it still exists.
---@param wallet_id string
---@return LuaEntity?
function starter_post.find(wallet_id)
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == NAME and terminal.wallet_id == wallet_id and terminal.entity.valid then
      return terminal.entity
    end
  end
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

  local surface = game.get_surface("nauvis")
  if not surface then
    return
  end
  local spawn = force.get_spawn_position(surface)
  surface.request_to_generate_chunks(spawn, 2)
  surface.force_generate_chunk_requests()
  local position = surface.find_non_colliding_position(NAME, { spawn.x + 6, spawn.y }, 32, 1)
  if not position then
    return
  end

  local entity = surface.create_entity({ name = NAME, position = position, force = force })
  if not entity then
    return
  end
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
  local message = required and { "cm.requires-knowledge", icon, required.name }
    or { "cm.no-buyer", icon }
  show_text(terminal, message)
end

local function process(terminal, buys)
  local w = storage.cm.wallets[terminal.wallet_id]
  local inventory = terminal.entity.get_inventory(defines.inventory.chest)
  coins.deposit(w, inventory --[[@as LuaInventory]])
  ---@type number
  local earned = 0

  for _, stack in pairs(inventory.get_contents()) do
    local key = markets.key(stack.name, stack.quality, terminal.market_id)
    local price = buys[stack.name] and market.post_sell_price(key, w)
    local required = catalog.sale_knowledge(stack.name)
    local room = markets.available(key, true)
    if price and room > 0 and not (required and not licenses.can_use(w, required)) then
      local count = math.min(stack.count, room) --[[@as integer]]
      local removed =
        inventory.remove({ name = stack.name, count = count, quality = stack.quality })
      earned = earned + licenses.on_sale(w, stack.name, removed, market.sell(key, removed, true, w))
    else
      refuse(terminal, stack.name, required)
    end
  end

  if earned > 0 then
    local received = loan.autopay(w, earned)
    wallet.credit(w, received)
    show_text(terminal, { "cm.sold", credits.text(received) }, SALE_COLOR)
  end
end

function starter_post.process_all()
  local buys = {}
  for _, item in pairs(catalog.sellables()) do
    buys[item] = true
  end
  for unit_number, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == NAME then
      if terminal.entity.valid then
        process(terminal, buys)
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

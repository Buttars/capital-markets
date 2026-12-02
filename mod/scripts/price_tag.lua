-- Live prices for players carrying a remote terminal. Inventory item tooltips are fixed at load and
-- can't change at runtime, so this covers what can: a tooltip line on the placed entity under the
-- cursor, and (in the HUD) the item held in the cursor.
local credits = require("scripts.credits")
local gui_util = require("scripts.gui_util")
local market = require("scripts.market")
local markets = require("scripts.markets")
local places = require("scripts.places")
local wallet = require("scripts.wallet")

local price_tag = {}

-- Tooltip fields are per entity and shared by every player, so the line is added while someone
-- with a remote hovers the entity and removed when they move off it.
local FIELD = 7247

---@param player LuaPlayer
---@return boolean
function price_tag.enabled(player)
  return player.get_item_count(gui_util.REMOTE) > 0
end

-- "Sells for X · costs Y" for one unit on the market of `surface`, or nil when it isn't traded.
---@param player LuaPlayer
---@param item string
---@param quality string
---@param surface LuaSurface
---@return LocalisedString?
function price_tag.quote(player, item, quality, surface)
  if not prototypes.item[item] then
    return nil
  end
  local w = wallet.get(player.force --[[@as LuaForce]])
  local key = markets.key(item, quality, places.of_surface(surface))
  local sell = market.sell_price(key, w)
  local buy = market.buy_price(key, w)
  if not sell and not buy then
    return nil
  end
  return {
    "cm.price-tag",
    sell and credits.text(sell) or "—",
    buy and credits.text(buy) or "—",
  }
end

-- The item an entity is worth: the item that places it, or for a resource what mining it gives.
---@param entity LuaEntity
---@return string?
local function item_of(entity)
  local prototype = entity.prototype
  if entity.type == "resource" then
    local product = (prototype.mineable_properties.products or {})[1]
    return product and product.type == "item" and product.name or nil
  end
  local place = (prototype.items_to_place_this or {})[1]
  return place and place.name
end

---@param event EventData.on_selected_entity_changed
function price_tag.on_selected(event)
  local last = event.last_entity
  if last and last.valid and last.get_tooltip_field(FIELD) then
    last.clear_tooltip_field(FIELD)
  end
  local player = game.get_player(event.player_index)
  local entity = player and player.selected
  if not player or not entity or not price_tag.enabled(player) then
    return
  end
  local item = item_of(entity)
  local value = item
    and price_tag.quote(player, item, entity.quality.name, entity.surface --[[@as LuaSurface]])
  if value then
    entity.set_tooltip_field({ id = FIELD, name = { "cm.price-tag-name" }, value = value })
  end
end

return price_tag

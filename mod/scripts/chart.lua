-- Price charts drawn like the production statistics: GUI elements can't draw lines or overlap, so
-- each chart is rendered onto a private, empty surface and shown through a camera element. Every
-- player gets their own patch of that surface, and their drawing is only visible to them.
local credits = require("scripts.credits")

local chart = {}

local SURFACE = "cm-charts"
-- Distance between players' patches, in tiles, so no chart overlaps another.
local SPACING = 64
-- Drawings expire on their own in case a redraw never comes (window closed mid-refresh).
local LIFETIME = 5 * 60

-- Chart layout in tiles, relative to the patch center. The camera shows 17.5 x 6.25 tiles.
chart.WIDTH_PX, chart.HEIGHT_PX, chart.ZOOM = 560, 200, 1
local LEFT, RIGHT = -8.6, 8.6
local TOP, PRICE_BOTTOM = -2.95, 1.35
local VOLUME_TOP, BOTTOM = 1.65, 2.95
local PLOT_LEFT = LEFT + 1.7

local BACKGROUND = { 0.11, 0.11, 0.12 }
local GRID = { 0.24, 0.24, 0.26 }
local LABEL = { 0.62, 0.62, 0.66 }
local PRICE = { 0.45, 0.76, 1 }
local BAND = { 0.2, 0.36, 0.55, 0.55 }
local NORMAL = { 0.9, 0.8, 0.4 }
local SOLD = { 0.85, 0.35, 0.3 }
local BOUGHT = { 0.35, 0.75, 0.4 }

-- The chart surface: 2 tiles of map so nothing generates, always lit, and hidden from every map.
---@return LuaSurface
function chart.surface()
  local surface = game.get_surface(SURFACE)
  if not surface then
    surface = game.create_surface(SURFACE, {
      width = 2,
      height = 2,
      default_enable_all_autoplace_controls = false,
      no_enemies_mode = true,
    })
    surface.always_day = true
    surface.show_clouds = false
    for _, force in pairs(game.forces) do
      force.set_surface_hidden(surface, true)
    end
  end
  return surface
end

---@param force LuaForce
function chart.hide_from(force)
  local surface = game.get_surface(SURFACE)
  if surface then
    force.set_surface_hidden(surface, true)
  end
end

---@param index integer a player index, which picks the patch
---@return { x: number, y: number }
local function patch(index)
  return { x = index * SPACING, y = 0 }
end

---@param player LuaPlayer
---@return { x: number, y: number }
function chart.center(player)
  return patch(player.index)
end

---@param index integer
local function clear(index)
  storage.cm.charts = storage.cm.charts or {}
  for _, id in pairs(storage.cm.charts[index] or {}) do
    local object = rendering.get_object_by_id(id)
    if object then
      object.destroy()
    end
  end
  storage.cm.charts[index] = {}
end

---@param player LuaPlayer
function chart.clear(player)
  clear(player.index)
end

---@class cm.ChartData
---@field candles cm.Candle[]
---@field normal number the item's normal price at this quality, for the reference line

-- Redraws a player's chart: a high/low band, the closing price, a dashed normal price, and sold
-- and bought volume underneath.
---@param index integer the patch and drawing slot, normally the viewer's player index
---@param players? LuaPlayer[] who sees it; nil for everyone, which only the headless test uses
---@param data cm.ChartData
---@return integer drawn objects
function chart.draw_at(index, players, data)
  clear(index)
  local surface = chart.surface()
  local center = patch(index)
  local ids = storage.cm.charts[index] --[[@as integer[] ]]
  local common = { surface = surface, players = players, time_to_live = LIFETIME }

  local function at(x, y)
    return { x = center.x + x, y = center.y + y }
  end
  local function keep(object)
    table.insert(ids, object.id)
  end
  local function with(fields)
    for key, value in pairs(common) do
      fields[key] = value
    end
    return fields
  end

  keep(rendering.draw_rectangle(with({
    color = BACKGROUND,
    filled = true,
    left_top = at(LEFT - 0.5, TOP - 0.5),
    right_bottom = at(RIGHT + 0.5, BOTTOM + 0.5),
  })))

  local candles = data.candles
  if #candles == 0 then
    return #ids
  end
  local high, low, most = data.normal, data.normal, 0
  for _, candle in pairs(candles) do
    high = math.max(high, candle.high)
    low = math.min(low, candle.low)
    most = math.max(most, candle.sold + candle.bought)
  end
  local pad = math.max((high - low) * 0.12, high * 0.02, 0.5)
  high, low = high + pad, math.max(0, low - pad)

  local step = (RIGHT - PLOT_LEFT) / math.max(1, #candles - 1)
  local function x(i)
    return PLOT_LEFT + (i - 1) * step
  end
  local function y(price)
    return PRICE_BOTTOM - (price - low) / (high - low) * (PRICE_BOTTOM - TOP)
  end

  for line = 0, 4 do
    local price = low + (high - low) * line / 4
    keep(rendering.draw_line(with({
      color = GRID,
      width = 1,
      from = at(PLOT_LEFT, y(price)),
      to = at(RIGHT, y(price)),
    })))
    keep(rendering.draw_text(with({
      text = credits.format(math.floor(price + 0.5)),
      color = LABEL,
      scale = 0.8,
      alignment = "right",
      vertical_alignment = "middle",
      target = at(PLOT_LEFT - 0.2, y(price)),
    })))
  end

  -- A triangle strip down the candles, alternating each one's high and low.
  if #candles > 1 then
    local band = {}
    for i, candle in ipairs(candles) do
      table.insert(band, at(x(i), y(candle.high)))
      table.insert(band, at(x(i), y(candle.low)))
    end
    keep(rendering.draw_polygon(with({ color = BAND, vertices = band })))
  end

  keep(rendering.draw_line(with({
    color = NORMAL,
    width = 1,
    dash_length = 0.25,
    gap_length = 0.2,
    from = at(PLOT_LEFT, y(data.normal)),
    to = at(RIGHT, y(data.normal)),
  })))

  for i = 2, #candles do
    local before = candles[i - 1] --[[@as cm.Candle]]
    local after = candles[i] --[[@as cm.Candle]]
    keep(rendering.draw_line(with({
      color = PRICE,
      width = 2,
      from = at(x(i - 1), y(before.close)),
      to = at(x(i), y(after.close)),
    })))
  end

  if most > 0 then
    local bar = math.max(0.06, step * 0.7)
    for i, candle in ipairs(candles) do
      local sold_top = BOTTOM - candle.sold / most * (BOTTOM - VOLUME_TOP)
      local bought_top = sold_top - candle.bought / most * (BOTTOM - VOLUME_TOP)
      if candle.sold > 0 then
        keep(rendering.draw_rectangle(with({
          color = SOLD,
          filled = true,
          left_top = at(x(i) - bar / 2, sold_top),
          right_bottom = at(x(i) + bar / 2, BOTTOM),
        })))
      end
      if candle.bought > 0 then
        keep(rendering.draw_rectangle(with({
          color = BOUGHT,
          filled = true,
          left_top = at(x(i) - bar / 2, bought_top),
          right_bottom = at(x(i) + bar / 2, sold_top),
        })))
      end
    end
  end
  return #ids
end

---@param player LuaPlayer
---@param data cm.ChartData
function chart.draw(player, data)
  chart.draw_at(player.index, { player }, data)
end

return chart

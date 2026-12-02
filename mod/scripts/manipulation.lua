-- Market manipulation: a team can flood a market with an item (its price falls), corner it (its
-- price spikes) or embargo its imports on one market (nobody can order it there, and its price
-- rises). Each costs credits and standing on that market and has a team-wide cooldown. These are the
-- only market events; nothing starts one at random.
local events = require("scripts.events")
local markets = require("scripts.markets")
local standing = require("scripts.standing")
local wallet = require("scripts.wallet")

local manipulation = {}

---@type table<string, "glut"|"surge"|"embargo">
manipulation.ACTIONS = { flood = "glut", corner = "surge", embargo = "embargo" }

-- About ten minutes of the item's NPC trade at its normal price: moving a market isn't cheap.
---@param key string
---@return integer
function manipulation.cost(key)
  local normal = markets.normal_value(key) or 0
  return math.ceil(markets.npc_rate(key) * 10 * normal)
end

---@return integer ticks until the team may act again, 0 when it can
function manipulation.cooldown(w)
  return math.max(0, (w.manipulated or -math.huge) + manipulation.cooldown_ticks() - game.tick)
end

---@return integer
function manipulation.cooldown_ticks()
  return math.floor(settings.global["cm-manipulation-cooldown"].value * 3600)
end

---@param key string
---@param action "flood"|"corner"|"embargo"
---@return boolean ok
---@return LocalisedString? refusal
function manipulation.act(w, key, action)
  local kind = manipulation.ACTIONS[action]
  if not kind or not markets.normal_value(key) then
    return false, { "cm.order-not-for-sale" }
  end
  local wait = manipulation.cooldown(w)
  if wait > 0 then
    return false, { "cm.manipulation-cooldown", math.ceil(wait / 3600) }
  end
  local cost = manipulation.cost(key)
  if not wallet.debit(w, cost) then
    return false, { "cm.cannot-afford" }
  end
  w.manipulated = game.tick
  local penalty = settings.global["cm-manipulation-standing"].value --[[@as number]]
  standing.add(w, markets.market_of(key), -penalty)
  events.start({ key }, kind)
  return true, nil
end

return manipulation

-- SCI-01..03: standing per team per market, earned by selling science, decaying over time, and
-- placing the team in a customer tier that pays better and charges less.
local overrides = require("shared.overrides")

local standing = {}

standing.DEFAULT_MARKET = "nauvis"

---@class cm.Tier
---@field threshold number
---@field price number sale price multiplier
---@field depth number demand depth multiplier for this team's sales
---@field fee_discount number share of fees waived

---@return table<string, number>
local function points(w)
  w.standing = w.standing or {}
  return w.standing
end

---@param market_id? string
---@return number
function standing.get(w, market_id)
  return points(w)[market_id or standing.DEFAULT_MARKET] or 0
end

---@param market_id? string
---@return integer index 1 for the base tier
---@return cm.Tier
function standing.tier(w, market_id)
  local value = w and standing.get(w, market_id) or 0
  local index = 1
  for i, tier in ipairs(overrides.customer_tiers) do
    if value >= tier.threshold then
      index = i
    end
  end
  return index, overrides.customer_tiers[index] --[[@as cm.Tier]]
end

-- SCI-01: selling science earns standing on that market.
---@param item string
---@param count integer
---@param market_id? string
function standing.on_sale(w, item, count, market_id)
  local per_pack = overrides.science_standing[item]
  if per_pack and count > 0 then
    local list = points(w)
    local id = market_id or standing.DEFAULT_MARKET
    list[id] = (list[id] or 0) + per_pack * count
  end
end

-- SCI-02: once a second, every team's standing in every market decays at cm-standing-decay.
-- Adds (or with a negative amount, takes) standing on a market, never below zero.
---@param market_id string
---@param amount number
function standing.add(w, market_id, amount)
  local list = points(w)
  list[market_id] = math.max(0, (list[market_id] or 0) + amount)
end

function standing.tick()
  local per_hour = settings.global["cm-standing-decay"].value / 100 --[[@as number]]
  local factor = (1 - math.min(per_hour, 1)) ^ (1 / 3600)
  for _, w in pairs(storage.cm.wallets) do
    for id, value in pairs(points(w)) do
      points(w)[id] = value * factor
    end
  end
end

return standing

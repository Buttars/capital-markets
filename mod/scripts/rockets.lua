-- MKT-16: without Space Age there are no space platforms to put an orbital exchange on, so the
-- Global Exchange is reached by rocket: a rocket's cargo is sold there when its pod reaches orbit.
local credits = require("scripts.credits")
local licenses = require("scripts.licenses")
local loan = require("scripts.loan")
local market = require("scripts.market")
local markets = require("scripts.markets")
local places = require("scripts.places")
local standing = require("scripts.standing")
local wallet = require("scripts.wallet")

local rockets = {}

-- Sells everything in a rocket's cargo on the Global Exchange; returns what the team received.
---@param force LuaForce
---@param inventory LuaInventory
---@return integer
function rockets.sell_cargo(force, inventory)
  if not wallet.is_team(force) or places.structure() == "local-only" then
    return 0
  end
  local w = wallet.get(force)
  if not places.global_access(w) then
    force.print({ "cm.global-locked", places.global_threshold() })
    return 0
  end
  ---@type number
  local earned = 0
  for _, content in pairs(inventory.get_contents()) do
    local key = markets.key(content.name, content.quality, places.GLOBAL)
    local allowed = market.can_sell(w, content.name)
    if allowed and market.sell_price(key, w) then
      local removed =
        inventory.remove({ name = content.name, count = content.count, quality = content.quality })
      standing.on_sale(w, content.name, removed, places.GLOBAL)
      earned = earned
        + licenses.on_sale(w, content.name, removed, market.sell(key, removed, false, w))
    end
  end
  if earned <= 0 then
    return 0
  end
  local received = math.floor(loan.autopay(w, earned))
  wallet.credit(w, received)
  force.print({ "cm.rocket-sold", credits.text(received) })
  return received
end

---@param event EventData.on_cargo_pod_finished_ascending
function rockets.on_pod_ascended(event)
  if script.active_mods["space-age"] or not event.launched_by_rocket then
    return
  end
  local pod = event.cargo_pod
  local inventory = pod.valid and pod.get_inventory(defines.inventory.cargo_unit)
  if inventory then
    rockets.sell_cargo(pod.force --[[@as LuaForce]], inventory)
  end
end

return rockets

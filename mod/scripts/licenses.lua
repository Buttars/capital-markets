-- LIC-01..05: knowledge and recipes can be licensed instead of bought. A license enables its
-- recipe at once and charges a royalty per unit produced (or, for extraction knowledge, per unit
-- sold); a share of royalties paid counts toward buying it out. See docs/decisions/LIC-02.md for why
-- royalties come from polling machine counters.
local catalog = require("scripts.catalog")
local prices = require("scripts.prices")
local wallet = require("scripts.wallet")

local licenses = {}

-- Each machine is polled once per this many ticks, spread evenly across them (PERF-02).
local POLL_TICKS = 60
local CRAFTER_TYPES = { "assembling-machine", "furnace", "rocket-silo" }

---@class cm.License
---@field paid number royalties paid so far

---@class cm.Crafter
---@field entity LuaEntity
---@field wallet_id string
---@field finished integer products_finished at the last poll
---@field owed number royalty due but not yet paid
---@field paused boolean

licenses.CRAFTER_TYPES = CRAFTER_TYPES

local function rate()
  return settings.global["cm-royalty-rate"].value / 100 --[[@as number]]
end

---@return { crafters: table<integer, cm.Crafter>, order: integer[] }
local function registry()
  storage.cm.royalties = storage.cm.royalties or { crafters = {}, order = {} }
  return storage.cm.royalties
end

---@return table<string, cm.License>
local function held(w)
  w.licensed = w.licensed or {}
  return w.licensed
end

---@param entry cm.Entry
---@return boolean
function licenses.licensable(entry)
  return entry.kind == "knowledge" or entry.kind == "recipes"
end

---@param entry cm.Entry
---@return cm.License?
function licenses.of(w, entry)
  return held(w)[entry.tech]
end

-- Owning outright or holding a license both let a team use a catalog entry.
---@param entry cm.Entry
---@return boolean
function licenses.can_use(w, entry)
  return wallet.owns(w, entry) or licenses.of(w, entry) ~= nil
end

---@param force LuaForce
---@param entry cm.Entry
function licenses.grant(force, w, entry)
  held(w)[entry.tech] = { paid = 0 }
  force.technologies[entry.tech].researched = true
end

-- LIC-05: buying outright ends royalties, so the license record goes away.
---@param entry cm.Entry
function licenses.release(w, entry)
  held(w)[entry.tech] = nil
end

-- LIC-03: a share of royalties paid comes off the buyout price.
---@param entry cm.Entry
---@return integer
function licenses.buyout_price(w, entry)
  local price = catalog.price(entry, w)
  local license = licenses.of(w, entry)
  if not license then
    return price
  end
  local credit = settings.global["cm-royalty-buyout-credit"].value / 100 --[[@as number]]
  return math.max(0, price - math.floor(license.paid * credit))
end

-- The royalty on one craft of a recipe: a share of its products' normal value.
---@param recipe LuaRecipePrototype
---@return number
local function per_craft(recipe)
  ---@type number
  local value = 0
  for _, product in pairs(recipe.products) do
    local amount = product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2
    value = value + (prices.base(product.name) or 0) * amount
  end
  return value * rate()
end

-- The license a wallet is paying royalties on for a recipe, if any.
---@param recipe string
---@return cm.License?
local function recipe_license(w, recipe)
  local entry = catalog.by_recipe(recipe)
  if entry and not wallet.owns(w, entry) then
    return licenses.of(w, entry)
  end
end

---@param w table
---@param license cm.License
---@param amount number
---@return boolean paid
local function pay(w, license, amount)
  local due = math.ceil(amount)
  if wallet.spendable(w) < due then
    return false
  end
  w.balance = w.balance - due
  license.paid = license.paid + due
  return true
end

-- Royalty on licensed extraction knowledge, taken from a sale. Returns what is left of `amount`.
---@param item string
---@param count integer
---@param amount integer
---@return integer
function licenses.on_sale(w, item, count, amount)
  local entry = catalog.sale_knowledge(item)
  local license = entry and not wallet.owns(w, entry) and licenses.of(w, entry)
  if not license or count <= 0 then
    return amount
  end
  local royalty = math.min(amount, math.ceil((prices.base(item) or 0) * rate() * count))
  license.paid = license.paid + royalty
  return amount - royalty
end

-- Hand crafting is charged when queued; a craft the team can't pay for is cancelled.
---@param event EventData.on_pre_player_crafted_item
function licenses.on_pre_craft(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local w = wallet.get(player.force --[[@as LuaForce]])
  local license = recipe_license(w, event.recipe.name)
  if not license then
    return
  end
  if pay(w, license, per_craft(event.recipe.prototype) * event.queued_count) then
    return
  end
  for i = #player.crafting_queue, 1, -1 do
    local queued = player.crafting_queue[i]
    if queued.recipe == event.recipe.name and not queued.prerequisite then
      player.cancel_crafting({ index = queued.index, count = event.queued_count })
      break
    end
  end
  player.print({ "cm.royalty-cannot-afford", event.recipe.prototype.localised_name })
end

---@param entity LuaEntity
function licenses.register(entity)
  local list = registry()
  local unit = entity.unit_number --[[@as integer]]
  if list.crafters[unit] then
    return
  end
  list.crafters[unit] = {
    entity = entity,
    wallet_id = wallet.id(entity.force --[[@as LuaForce]]),
    finished = entity.products_finished,
    owed = 0,
    paused = false,
  }
  table.insert(list.order, unit)
end

function licenses.scan()
  for _, surface in pairs(game.surfaces) do
    for _, entity in pairs(surface.find_entities_filtered({ type = CRAFTER_TYPES })) do
      licenses.register(entity)
    end
  end
end

---@param crafter cm.Crafter
---@param paused boolean
local function set_paused(crafter, paused)
  if crafter.paused == paused then
    return
  end
  crafter.paused = paused
  crafter.entity.disabled_by_script = paused
  crafter.entity.custom_status = paused
      and { diode = defines.entity_status_diode.red, label = { "cm.royalty-unpaid" } }
    or nil
end

---@param crafter cm.Crafter
local function poll(crafter)
  local entity = crafter.entity
  local finished = entity.products_finished
  local crafts = finished - crafter.finished
  crafter.finished = finished
  local w = storage.cm.wallets[crafter.wallet_id]
  local recipe = entity.get_recipe()
  local license = w and recipe and recipe_license(w, recipe.name)
  if not recipe or not license then
    crafter.owed = 0
    set_paused(crafter, false)
    return
  end
  if crafts > 0 then
    crafter.owed = crafter.owed + per_craft(recipe.prototype) * crafts
  end
  -- LIC-04: a machine whose royalties can't be paid waits until they can. Whole credits are paid
  -- and the fraction carries over, so frequent polls don't round every payment up.
  local due = math.floor(crafter.owed)
  if due > 0 then
    if pay(w, license, due) then
      crafter.owed = crafter.owed - due
      set_paused(crafter, false)
    else
      set_paused(crafter, true)
    end
  end
end

-- Called every tick; each machine is polled once per POLL_TICKS.
---@param tick integer
function licenses.tick(tick)
  local list = registry()
  local dead = false
  for i = tick % POLL_TICKS + 1, #list.order, POLL_TICKS do
    local unit = list.order[i]
    local crafter = list.crafters[unit]
    if crafter and crafter.entity.valid then
      poll(crafter)
    else
      list.crafters[unit] = nil
      dead = true
    end
  end
  -- Dropping dead machines shifts later ones into other slices, which only delays their next poll.
  if dead then
    local alive = {}
    for _, unit in ipairs(list.order) do
      if list.crafters[unit] then
        table.insert(alive, unit)
      end
    end
    list.order = alive
  end
end

return licenses

-- MKT-14/15: the junker. In the base game it takes any item and pays its scrap value; with Space
-- Age it takes only scrap, which trades on the market like any other item.
local credits = require("scripts.credits")
local licenses = require("scripts.licenses")
local loan = require("scripts.loan")
local market = require("scripts.market")
local markets = require("scripts.markets")
local prices = require("scripts.prices")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local junker = {}

local SCRAP = "scrap"
-- What a recycler would return: a quarter of an item's ingredients.
local RECYCLED = 0.25
local REFUSAL_COOLDOWN = 5 * 60
local SALE_COLOR = { 0.6, 1, 0.6 }

-- COMP-03: Space Age's scrap is only present with the expansion.
local function scrap_only()
  return script.active_mods["space-age"] ~= nil and prototypes.item[SCRAP] ~= nil
end

---@param recipe LuaRecipePrototype
---@param item string
---@return number? value per unit of `item` made
local function ingredient_value(recipe, item)
  ---@type number
  local made = 0
  for _, product in pairs(recipe.products) do
    if product.name == item then
      made = made + (product.amount or ((product.amount_min or 0) + (product.amount_max or 0)) / 2)
    end
  end
  if made <= 0 then
    return nil
  end
  ---@type number
  local value = 0
  for _, ingredient in pairs(recipe.ingredients) do
    value = value + (prices.base(ingredient.name) or 0) * ingredient.amount
  end
  return value / made
end

-- Base game scrap value: a quarter of the ingredients' normal value for crafted items, the normal
-- price for raw resources, both at the junker rate.
---@param item string
---@return number?
function junker.scrap_value(item)
  local rate = settings.global["cm-junker-rate"].value / 100 --[[@as number]]
  local recipe = prototypes.recipe[item]
  local value = recipe and ingredient_value(recipe, item)
  if value then
    return value * RECYCLED * rate
  end
  local base = prices.base(item)
  return base and base * rate
end

---@param terminal cm.Terminal
---@param item string
---@param message LocalisedString
local function refuse(terminal, item, message)
  terminal.refused = terminal.refused or {}
  local last = terminal.refused[item]
  if last and game.tick - last < REFUSAL_COOLDOWN then
    return
  end
  terminal.refused[item] = game.tick
  terminals.flying_text(terminal, message)
end

---@param terminal cm.Terminal
local function process(terminal)
  local w = storage.cm.wallets[terminal.wallet_id]
  local inventory = terminal.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  local only_scrap = scrap_only()
  ---@type number
  local earned = terminal.carry or 0

  for _, content in pairs(inventory.get_contents()) do
    local item = content.name
    local stack = { name = item, count = content.count, quality = content.quality }
    local key = markets.key(item, content.quality, terminal.market_id)
    local icon = "[item=" .. item .. "]"
    local allowed, required = market.can_sell(w, item)
    if only_scrap and item ~= SCRAP then
      refuse(terminal, item, { "cm.junker-scrap-only", icon })
    elseif not allowed and required then
      refuse(terminal, item, { "cm.requires-knowledge", icon, required.name })
    elseif only_scrap then
      stack.count = math.min(stack.count, markets.available(key, true)) --[[@as integer]]
      local removed = stack.count > 0 and inventory.remove(stack) or 0
      earned = earned + licenses.on_sale(w, item, removed, market.sell(key, removed, false, w))
    else
      local value = junker.scrap_value(item)
      -- Higher quality is worth proportionally more as scrap too.
      local tier = (markets.normal_value(key) or 0) / (markets.normal_value(item) or 1)
      value = value and value * tier
      if value and value > 0 then
        earned = earned + inventory.remove(stack) * value
      else
        refuse(terminal, item, { "cm.no-buyer", icon })
      end
    end
  end

  local whole = math.floor(earned)
  terminal.carry = earned - whole
  if whole > 0 then
    local received = loan.autopay(w, whole)
    wallet.credit(w, received)
    terminals.flying_text(terminal, { "cm.sold", credits.text(received) }, SALE_COLOR)
  end
end

function junker.process()
  for _, terminal in pairs(storage.cm.terminals) do
    if terminal.kind == terminals.JUNKER and terminal.entity.valid then
      process(terminal)
    end
  end
end

return junker

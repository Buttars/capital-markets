-- MP-05: with cm-currency = coins, money also exists as an item. Coins convert to and from the team
-- balance only at terminals: put into the starter post or an export terminal they are deposited,
-- and the bank can pay them out into an import terminal.
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local coins = {}

coins.ITEM = "cm-coin"

---@return boolean
function coins.enabled()
  return prototypes.item[coins.ITEM] ~= nil
end

-- Deposits any coins in a terminal's inventory; returns how many.
---@param inventory LuaInventory
---@return integer
function coins.deposit(w, inventory)
  if not coins.enabled() then
    return 0
  end
  local held = inventory.get_item_count(coins.ITEM)
  if held == 0 then
    return 0
  end
  local count = inventory.remove({ name = coins.ITEM, count = held })
  wallet.credit(w, count)
  return count
end

-- Pays coins out of the balance into the team's first import terminal; returns how many.
---@param amount number
---@return integer
---@return LocalisedString? refusal
function coins.withdraw(w, wallet_id, amount)
  local target = terminals.list_role(wallet_id, "receives")[1]
  if not target then
    return 0, { "cm.coins-need-terminal" }
  end
  amount = math.max(0, math.min(math.floor(amount), math.floor(w.balance))) --[[@as integer]]
  local inventory = target.entity.get_inventory(defines.inventory.chest) --[[@as LuaInventory]]
  local inserted = amount > 0
      and inventory.insert({
        name = coins.ITEM,
        count = amount --[[@as integer]],
      })
    or 0
  w.balance = w.balance - inserted
  return inserted, nil
end

return coins

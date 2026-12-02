-- Auctions: now and then a lot goes up for a few minutes: a small batch at a rarer quality when the
-- quality mod is on, or a large batch of surplus stock. NPC bidders raise the price up to their own
-- private valuations; teams bid with escrow, refunded when outbid. A bid in the last half minute
-- extends the auction so it can't be sniped. The winning team's lot ships to its import terminal on
-- that market, like an order.
local credits = require("scripts.credits")
local events = require("scripts.events")
local imports = require("scripts.imports")
local markets = require("scripts.markets")
local places = require("scripts.places")
local terminals = require("scripts.terminals")
local wallet = require("scripts.wallet")

local auctions = {}

local EXTEND_TICKS = 30 * 60

---@class cm.Auction
---@field id integer
---@field key string market key
---@field quantity integer
---@field value number the lot's market value when it went up
---@field bid integer current top bid
---@field bidder? string wallet id of the top team bid; nil while an NPC leads
---@field npc_limit number the most any NPC will pay
---@field ends integer tick

---@class cm.Auctions
---@field list table<integer, cm.Auction>
---@field next_id integer
---@field next_lot integer
---@field rng LuaRandomGenerator

---@return cm.Auctions
local function state()
  local current = storage.cm.auctions
  if not current then
    current = { list = {}, next_id = 1, next_lot = 0, rng = game.create_random_generator(23) }
    storage.cm.auctions = current
  end
  return current
end

---@return cm.Auction[]
function auctions.list()
  local list = {}
  for _, lot in pairs(state().list) do
    table.insert(list, lot)
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- The smallest bid that beats the current one.
---@param lot cm.Auction
---@return integer
function auctions.next_bid(lot)
  return lot.bid + math.max(1, math.ceil(lot.bid * 0.05))
end

---@return number credits a lot is sized to be worth
local function budget()
  return settings.global["cm-auction-budget"].value --[[@as number]]
end

-- A lot from what's being traded: rarer quality when there is any, otherwise surplus stock.
---@param current cm.Auctions
---@return cm.Auction?
local function post(current, candidates)
  if #candidates == 0 then
    return nil
  end
  local rng = current.rng
  local base = candidates[rng(#candidates)] --[[@as string]]
  local name = markets.split(base)
  local market_id = markets.market_of(base)
  local quality = "normal"
  local rare = {}
  for tier_name, tier in pairs(prototypes.quality) do
    if not tier.hidden and tier.level > 0 then
      table.insert(rare, tier_name)
    end
  end
  table.sort(rare)
  if #rare > 0 and rng() < 0.5 then
    quality = rare[rng(#rare)] --[[@as string]]
  end
  local key = markets.key(name, quality, market_id)
  local unit = markets.normal_value(key)
  if not unit or unit <= 0 then
    return nil
  end
  local quantity = math.max(1, math.floor(budget() / unit))
  local value = unit * quantity
  ---@type cm.Auction
  local lot = {
    id = current.next_id,
    key = key,
    quantity = quantity,
    value = value,
    bid = math.max(1, math.floor(value * 0.5)),
    npc_limit = value * (0.7 + rng() * 0.4),
    ends = game.tick + math.floor(settings.global["cm-auction-length"].value * 3600),
  }
  current.next_id = current.next_id + 1
  current.list[lot.id] = lot
  events.announce({
    "cm.auction-posted",
    quantity,
    markets.icon(key),
    places.label(market_id),
    credits.text(lot.bid),
  })
  return lot
end

-- Refunds a team's escrow when it's outbid or the lot can't be delivered.
---@param lot cm.Auction
local function refund(lot)
  local w = lot.bidder and storage.cm.wallets[lot.bidder]
  if w then
    wallet.credit(w, lot.bid)
  end
end

---@param wallet_id string
---@param id integer
---@return boolean ok
---@return LocalisedString? refusal
function auctions.bid(w, wallet_id, id)
  local lot = state().list[id]
  if not lot or game.tick >= lot.ends then
    return false, { "cm.auction-gone" }
  end
  if lot.bidder == wallet_id then
    return false, { "cm.auction-leading" }
  end
  local amount = auctions.next_bid(lot)
  if not wallet.debit(w, amount) then
    return false, { "cm.cannot-afford" }
  end
  refund(lot)
  lot.bid = amount
  lot.bidder = wallet_id
  if lot.ends - game.tick < EXTEND_TICKS then
    lot.ends = game.tick + EXTEND_TICKS
  end
  return true, nil
end

-- Ships a won lot to the winner's import terminal on its market, or refunds without one.
---@param lot cm.Auction
local function close(lot)
  local w = lot.bidder and storage.cm.wallets[lot.bidder]
  if not w or not lot.bidder then
    events.announce({
      "cm.auction-npc-won",
      lot.quantity,
      markets.icon(lot.key),
      credits.text(lot.bid),
    })
    return
  end
  local destination
  for _, terminal in pairs(terminals.list_role(lot.bidder, "receives")) do
    if terminal.market_id == markets.market_of(lot.key) then
      destination = terminal
      break
    end
  end
  local force = wallet.force(w)
  if not destination then
    refund(lot)
    if force then
      force.print({ "cm.auction-no-terminal", markets.icon(lot.key) })
    end
    return
  end
  imports.ship(
    lot.bidder,
    destination.entity.unit_number --[[@as integer]],
    lot.key,
    lot.quantity,
    lot.bid
  )
  if force then
    force.print({ "cm.auction-won", lot.quantity, markets.icon(lot.key), credits.text(lot.bid) })
  end
end

-- Once a second: NPC bids, closing lots, and posting a new one when due.
---@param candidates fun(): string[]
function auctions.tick(candidates)
  local current = state()
  local rng = current.rng
  for id, lot in pairs(current.list) do
    if game.tick >= lot.ends then
      current.list[id] = nil
      close(lot)
    elseif rng() < 0.15 and auctions.next_bid(lot) <= lot.npc_limit then
      refund(lot)
      lot.bid = auctions.next_bid(lot)
      lot.bidder = nil
      if lot.ends - game.tick < EXTEND_TICKS then
        lot.ends = game.tick + EXTEND_TICKS
      end
    end
  end
  local minutes = settings.global["cm-auction-minutes"].value --[[@as number]]
  if minutes <= 0 then
    return
  end
  if current.next_lot == 0 then
    current.next_lot = game.tick + math.floor(minutes * 3600)
  elseif game.tick >= current.next_lot then
    post(current, candidates())
    current.next_lot = game.tick + math.floor(minutes * 3600)
  end
end

-- For tests: posts a lot right away.
---@param candidates string[]
---@return cm.Auction?
function auctions.post_now(candidates)
  return post(state(), candidates)
end

return auctions

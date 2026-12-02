local catalog = require("scripts.catalog")
local overrides = require("shared.overrides")
local price_tag = require("scripts.price_tag")
local prices = require("scripts.prices")
local credits = require("scripts.credits")
local wallet = require("scripts.wallet")
local war = require("scripts.war")
local loan = require("scripts.loan")
local auctions = require("scripts.auctions")
local bank = require("scripts.bank")
local collateral = require("scripts.collateral")
local coins = require("scripts.coins")
local contracts = require("scripts.contracts")
local rockets = require("scripts.rockets")
local standing = require("scripts.standing")
local places = require("scripts.places")
local starter_post = require("scripts.starter_post")
local gui = require("scripts.gui")
local search = require("scripts.search")
local terminals = require("scripts.terminals")
local terminal_circuits = require("scripts.terminal_circuits")
local houses = require("scripts.houses")
local imports = require("scripts.imports")
local npc = require("scripts.npc.init")
local npc_data = require("scripts.npc.data")
local npc_factory = require("scripts.npc.factory")
local orders = require("scripts.orders")
local exports = require("scripts.exports")
local finance = require("scripts.finance")
local circuits = require("scripts.circuits")
local fluids = require("scripts.fluids")
local junker = require("scripts.junker")
local market_events = require("scripts.events")
local gui_util = require("scripts.gui_util")
local hud = require("scripts.hud")
local markets = require("scripts.markets")
local manipulation = require("scripts.manipulation")
local market = require("scripts.market")
local price_gui = require("scripts.price_gui")
local chart = require("scripts.chart")
local startup = require("scripts.startup")
local licenses = require("scripts.licenses")

local STARTING_ITEMS = { ["pistol"] = 1, ["firearm-magazine"] = 10 }

local function setup_freeplay()
  local freeplay = remote.interfaces["freeplay"]
  if not freeplay then
    return
  end
  if freeplay.set_created_items then
    remote.call("freeplay", "set_created_items", STARTING_ITEMS)
  end
  if freeplay.set_respawn_items then
    remote.call("freeplay", "set_respawn_items", STARTING_ITEMS)
  end
  if freeplay.set_disable_crashsite then
    remote.call("freeplay", "set_disable_crashsite", true)
  end
  if freeplay.set_skip_intro then
    remote.call("freeplay", "set_skip_intro", true)
  end
end

local function setup_force(force)
  if not wallet.is_team(force) then
    return
  end
  force.disable_research()
  wallet.get(force)
  starter_post.ensure(force)
end

---@param force LuaForce
---@param entry cm.Entry
local function grant(force, w, entry)
  local tech = force.technologies[entry.tech]
  if entry.infinite then
    w.levels = w.levels or {}
    w.levels[entry.id] = (w.levels[entry.id] or 0) + 1
    tech.level = catalog.next_level(entry, w)
    return
  end
  w.owned[entry.kind] = w.owned[entry.kind] or {}
  w.owned[entry.kind][entry.id] = true
  tech.researched = true
end

local function buy(player, entry)
  local w = wallet.get(player.force --[[@as LuaForce]])
  if wallet.owns(w, entry) then
    return
  end
  local licensed = licenses.of(w, entry) ~= nil
  local price = licensed and licenses.buyout_price(w, entry) or catalog.price(entry, w)
  if not wallet.debit(w, price) then
    player.print({ "cm.cannot-afford" })
    return
  end
  local name = entry.infinite and { "cm.upgrade-level", entry.name, catalog.next_level(entry, w) }
    or entry.name
  local force = player.force --[[@as LuaForce]]
  grant(force, w, entry)
  if licensed then
    licenses.release(w, entry)
  end
  player.play_sound({ path = "utility/research_completed" })
  force.print({
    licensed and "cm.bought-out" or "cm.purchased",
    player.name,
    name,
    credits.text(price),
  })
end

---@param player LuaPlayer
---@param entry cm.Entry?
local function license(player, entry)
  local force = player.force --[[@as LuaForce]]
  local w = wallet.get(force)
  if not entry or not licenses.licensable(entry) or licenses.can_use(w, entry) then
    return
  end
  licenses.grant(force, w, entry)
  local rate = settings.global["cm-royalty-rate"].value --[[@as number]]
  force.print({ "cm.licensed", player.name, entry.name, rate })
end

local function buy_bundle(player, bundle)
  local w = wallet.get(player.force --[[@as LuaForce]])
  local function owns(entry)
    return wallet.owns(w, entry)
  end
  local price = catalog.bundle_price(bundle, owns)
  if price == 0 then
    return
  end
  if not wallet.debit(w, price) then
    player.print({ "cm.cannot-afford" })
    return
  end
  for _, entry in pairs(bundle.entries) do
    if not owns(entry) then
      grant(player.force, w, entry)
    end
  end
  player.play_sound({ path = "utility/research_completed" })
  player.force.print({ "cm.purchased", player.name, bundle.name, credits.text(price) })
end

-- A force keeps its recipe unlocks across mod updates, so a recipe made free later must be
-- unlocked explicitly in existing saves.
---@param force LuaForce
local function unlock_free_recipes(force)
  for name in pairs(overrides.free_recipes) do
    local recipe = force.recipes[name]
    if recipe then
      recipe.enabled = true
    end
  end
end

local function ensure_storage()
  storage.cm.deliveries = storage.cm.deliveries or {}
  storage.cm.translations = storage.cm.translations or {}
  storage.cm.next_id.delivery = storage.cm.next_id.delivery or 1
  storage.cm.next_id.terminal = storage.cm.next_id.terminal or 1
end

script.on_init(function()
  storage.cm = { wallets = {}, terminals = {}, next_id = { loan = 1 } }
  ensure_storage()
  startup.record()
  prices.refresh()
  setup_freeplay()
  for _, force in pairs(game.forces) do
    setup_force(force)
  end
end)

script.on_configuration_changed(function()
  ensure_storage()
  startup.record()
  prices.refresh()
  terminals.scan()
  licenses.scan()
  for _, w in pairs(storage.cm.wallets) do
    local force = wallet.force(w)
    if force then
      catalog.reapply(force, w)
      unlock_free_recipes(force)
    end
  end
  for _, player in pairs(game.players) do
    gui.rebuild(player)
  end
end)

script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  if prices.derivation_settings[event.setting] then
    prices.refresh()
  end
  local player = event.player_index and game.get_player(event.player_index)
  if event.setting == "cm-show-balance" and player then
    hud.refresh(player)
  end
end)

script.on_event(defines.events.on_force_created, function(event)
  setup_force(event.force)
  chart.hide_from(event.force)
end)

---@param handler fun(player: LuaPlayer)
---@return fun(event: EventData)
local function for_player(handler)
  return function(event)
    ---@cast event { player_index: integer }
    local player = game.get_player(event.player_index)
    if player then
      handler(player)
    end
  end
end

-- The market opens from any terminal's panel, but away from one it needs a remote terminal carried.
---@param player LuaPlayer
local function toggle_remote(player)
  if gui.is_window(player.gui.screen.cm_market) then
    gui.close(player)
  elseif player.get_item_count(gui_util.REMOTE) > 0 then
    gui.open(player)
  else
    player.create_local_flying_text({ text = { "cm.needs-remote" }, create_at_cursor = true })
  end
end

script.on_event(defines.events.on_player_created, for_player(gui.refresh_player))
script.on_event(defines.events.on_player_changed_force, for_player(gui.refresh_player))
script.on_event("cm-toggle-market", for_player(toggle_remote))

script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name == "cm-open-market" then
    for_player(toggle_remote)(event)
  end
end)

script.on_event(defines.events.on_gui_opened, function(event)
  if event.entity then
    for_player(gui.refresh_player)(event)
  end
end)

script.on_event(defines.events.on_gui_closed, function(event)
  local element = event.element
  local player = game.get_player(event.player_index)
  if player and element and gui.is_window(element) then
    gui.close(player)
  end
end)

-- Terminal edits arrive tagged with the terminal's unit, so they work from its panel or remotely.
---@param player LuaPlayer
---@return cm.Terminal?
local function own_terminal(player, unit)
  local terminal = terminals.get(unit)
  if
    terminal and terminal.wallet_id == wallet.id(player.force --[[@as LuaForce]])
  then
    return terminal
  end
end

---@param player LuaPlayer
---@param message LocalisedString?
local function report(player, ok, message)
  if message then
    if ok then
      (player.force --[[@as LuaForce]]).print(message)
    else
      player.print(message)
    end
  end
end

script.on_event(defines.events.on_gui_click, function(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local clicked = event.element.tags
  local prices_tab = gui.prices_tab(player)
  if
    prices_tab and (clicked.cm_action == "price-select" or clicked.cm_action == "price-period")
  then
    if clicked.cm_action == "price-select" then
      price_gui.select(prices_tab, clicked.item --[[@as string]])
    else
      price_gui.set_period(prices_tab, clicked.period --[[@as string]])
    end
    gui.refresh_player(player)
    return
  end
  local force = player.force --[[@as LuaForce]]
  local w = wallet.get(force)
  local element = event.element
  local tags = element.tags
  local action = tags.cm_action
  if action == "close" then
    gui.close(player)
  elseif action == "contract-chart" then
    gui.show_chart(player, tags.item --[[@as string]])
  elseif action == "manipulate" then
    local prices_tab = gui.prices_tab(player)
    local key = prices_tab and prices_tab.tags.item --[[@as string?]]
    if key and key ~= "" then
      local ok, refusal = manipulation.act(w, key, tags.action --[[@as "flood"|"corner"|"embargo"]])
      if ok then
        force.print({
          "cm.manipulated",
          player.name,
          { "cm.manipulate-" .. tags.action },
          markets.icon(key),
        })
      elseif refusal then
        player.print(refusal)
      end
    end
  elseif action == "price-buy" or action == "price-sell" then
    local prices_tab = gui.prices_tab(player)
    local key = prices_tab and prices_tab.tags.item --[[@as string?]]
    if key and key ~= "" then
      if action == "price-buy" then
        gui.quick_order(player, key)
      else
        local refusal = gui.quick_sell(player, key)
        if refusal then
          player.print(refusal)
        end
      end
    end
  elseif action == "open-market" then
    gui.open(player)
  elseif action == "buy" then
    buy(player, catalog.by_tech(tags.tech))
  elseif action == "license" then
    license(player, catalog.by_tech(tags.tech))
  elseif action == "buy-bundle" then
    buy_bundle(player, catalog.bundle(tags.bundle))
  elseif action == "take-loan" then
    local principal = loan.take_starter(w)
    if principal then
      force.print({ "cm.loan-taken", player.name, credits.text(principal) })
    end
  elseif action == "repay" or action == "repay-all" then
    local amount = action == "repay-all" and loan.owed(w) or gui.repay_amount(player) or 0
    local paid = loan.repay(w, amount)
    if paid > 0 then
      force.print({ "cm.loan-paid", player.name, credits.text(paid), credits.text(loan.owed(w)) })
    end
  elseif action == "place-order" then
    report(player, gui.place_order(player))
  elseif action == "take-term-loan" then
    local amount = math.floor(bank.term_loan_max(w) * tags.share --[[@as number]] / 100)
    local ok, refusal = bank.take_loan(w, amount)
    if ok then
      force.print({ "cm.term-loan-taken", player.name, credits.text(amount) })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "pay-overdue" then
    local paid = bank.pay_overdue(w)
    if paid > 0 then
      force.print({ "cm.overdue-paid", player.name, credits.text(paid) })
    end
  elseif action == "sell-short" then
    local key, quantity = gui.short_input(player)
    ---@type cm.Short?, LocalisedString?
    local short, refusal =
      nil, {
        "cm.short-hint",
        settings.global["cm-short-margin"].value --[[@as integer]],
      }
    if key then
      short, refusal = finance.sell_short(w, key, quantity)
    end
    if short then
      force.print({ "cm.short-opened", player.name, short.quantity, markets.icon(short.key) })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "close-short" then
    local result = finance.close_short(w, tags.id --[[@as integer]])
    force.print({ "cm.short-closed", player.name, credits.text(math.floor(result)) })
  elseif action == "auction-bid" then
    local ok, refusal = auctions.bid(w, wallet.id(force), tags.id --[[@as integer]])
    if not ok and refusal then
      player.print(refusal)
    end
  elseif action == "house-buy" or action == "house-sell" then
    local house = houses.get(tags.id --[[@as integer]])
    if house and action == "house-buy" then
      local ok, refusal = houses.buy_shares(w, wallet.id(force), house, 10)
      if not ok and refusal then
        player.print(refusal)
      end
    elseif house then
      houses.sell_shares(w, wallet.id(force), house, 10)
    end
  elseif action == "rival-select" then
    gui.select_rival(player, tags.id --[[@as integer]])
  elseif action == "write-forward" then
    local market_id, side, key, quantity, minutes = gui.forward_form(player)
    ---@type cm.Contract?, LocalisedString?
    local contract, refusal = nil, { "cm.forward-hint" }
    if key then
      contract, refusal =
        contracts.write_forward(w, wallet.id(force), market_id, key, side, quantity, minutes)
    end
    if contract then
      force.print({
        "cm.forward-written",
        player.name,
        { "cm." .. contract.kind },
        contract.quantity,
        markets.icon(contract.item),
        credits.text(contract.price or 0),
      })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "collateral-borrow" then
    local unit, amount = gui.collateral_input(player)
    ---@type boolean, LocalisedString?
    local ok, refusal = false, { "cm.collateral-no-terminal" }
    if unit then
      ok, refusal = collateral.borrow(w, wallet.id(force), unit, amount)
    end
    if ok then
      force.print({ "cm.collateral-taken", player.name, credits.text(math.floor(amount)) })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "collateral-repay" then
    local paid = collateral.repay(w, tags.id --[[@as integer]])
    if paid > 0 then
      force.print({ "cm.collateral-repaid", player.name, credits.text(paid) })
    end
  elseif action == "buy-bond" then
    local amount, minutes = gui.bond_input(player)
    local ok, refusal = finance.buy_bond(w, amount, minutes)
    if ok then
      force.print({ "cm.bond-bought", player.name, credits.text(math.floor(amount)), minutes })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "redeem-bond" then
    local returned = finance.redeem(w, tags.id --[[@as integer]])
    if returned > 0 then
      force.print({ "cm.bond-redeemed", player.name, credits.text(returned) })
    end
  elseif action == "withdraw-coins" then
    local paid, refusal = coins.withdraw(w, wallet.id(force), gui.coin_amount(player) or 0)
    if paid > 0 then
      force.print({ "cm.coins-withdrawn", player.name, paid })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "take-contract" then
    local ok, refusal = contracts.take(w, wallet.id(force), tags.id --[[@as integer]])
    if ok then
      force.print({ "cm.contract-taken", player.name })
    elseif refusal then
      player.print(refusal)
    end
  elseif action == "cancel-order" then
    orders.cancel(player, tags.id --[[@as integer]])
  elseif action == "import-order" then
    gui.open(player, {
      tab = "orders",
      unit = tags.unit --[[@as integer]],
    })
  elseif action == "export-add" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      exports.add_rule(terminal)
    end
  elseif action == "export-sell-now" or action == "export-sell-held" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      local sold, earned
      if action == "export-sell-held" then
        sold, earned = exports.sell_held(terminal)
      else
        local rule = (terminal.rules or {})[
          tags.index --[[@as integer]]
        ]
        sold, earned = 0, 0
        if rule and rule.item then
          sold, earned = exports.sell_once(terminal, rule.item, rule.quality or "normal")
        end
      end
      player.print(
        sold > 0 and { "cm.sold-once", sold, credits.text(earned) } or { "cm.sold-once-none" }
      )
    end
  elseif action == "export-remove" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      exports.remove_rule(terminal, tags.index --[[@as integer]])
    end
  else
    return
  end
  gui.refresh_force(force)
end)

---@param player LuaPlayer
---@param element LuaGuiElement
---@param value string|PrototypeWithQuality|nil
local function on_input(player, element, value)
  local tags = element.tags
  local action = tags.cm_action
  if action == "search" then
    gui.apply_search(player)
  elseif action == "price-filter" then
    local prices_tab = gui.prices_tab(player)
    if prices_tab then
      price_gui.apply_filter(player, prices_tab)
    end
  elseif action == "order-input" or action == "export-select" or action == "contract-filter" then
    gui.refresh_player(player)
  elseif action == "export-field" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      exports.set_field(terminal, tags.index --[[@as integer]], tags.field --[[@as string]], value)
    end
  elseif action == "fluid-field" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      local field = tags.field --[[@as string]]
      fluids.set_field(
        terminal,
        field,
        field == "mode" and element.selected_index or value --[[@as string?]]
      )
    end
  elseif action == "combinator-field" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      local value = element.selected_index
      local units = tags.units --[[@as integer[]?]]
      if units then
        value = units[value] or 0
      end
      circuits.set_field(terminal, tags.field --[[@as string]], value)
      gui.refresh_player(player)
    end
  elseif action == "autopay" then
    loan.set_autopay(wallet.get(player.force --[[@as LuaForce]]), tonumber(value))
  end
end

script.on_event(defines.events.on_gui_text_changed, function(event)
  local player = game.get_player(event.player_index)
  if player then
    on_input(player, event.element, event.text)
  end
end)

script.on_event(defines.events.on_gui_elem_changed, function(event)
  local player = game.get_player(event.player_index)
  if player then
    on_input(
      player,
      event.element,
      event.element.elem_value --[[@as string|PrototypeWithQuality|nil]]
    )
  end
end)

script.on_event(defines.events.on_gui_checked_state_changed, function(event)
  local player = game.get_player(event.player_index)
  if player then
    on_input(player, event.element, tostring(event.element.state))
  end
end)

script.on_event(defines.events.on_gui_selection_state_changed, function(event)
  local player = game.get_player(event.player_index)
  if player then
    on_input(player, event.element, nil)
  end
end)

script.on_event(defines.events.on_string_translated, function(event)
  if search.on_translated(event) then
    local player = game.get_player(event.player_index)
    if player then
      gui.apply_search(player)
      local prices_tab = gui.prices_tab(player)
      if prices_tab then
        price_gui.apply_filter(player, prices_tab)
      end
    end
  end
end)

script.on_event(defines.events.on_player_locale_changed, function(event)
  search.reset(event.player_index)
end)

script.on_event(defines.events.on_player_removed, function(event)
  search.reset(event.player_index)
end)

local TERMINAL_FILTERS = {}
local TERMINAL_NAMES = {}
for _, name in pairs(terminals.existing_names()) do
  table.insert(TERMINAL_FILTERS, { filter = "name", name = name })
  TERMINAL_NAMES[name] = true
end

local built_filters = {}
for _, filter in pairs(starter_post.built_filters) do
  table.insert(built_filters, filter)
end
for _, filter in pairs(TERMINAL_FILTERS) do
  table.insert(built_filters, filter)
end
local CRAFTERS = {}
for _, type in pairs(licenses.CRAFTER_TYPES) do
  CRAFTERS[type] = true
  table.insert(built_filters, { filter = "type", type = type })
end

local function on_built(event)
  local entity = event.entity
  if TERMINAL_NAMES[entity.name] then
    terminals.register(entity)
  elseif CRAFTERS[entity.type] then
    licenses.register(entity)
  else
    starter_post.on_built(event)
  end
end

script.on_event(defines.events.on_built_entity, on_built, built_filters)
script.on_event(defines.events.on_robot_built_entity, on_built, built_filters)
script.on_event(defines.events.script_raised_built, on_built, built_filters)
script.on_event(defines.events.script_raised_revive, on_built, built_filters)

script.on_nth_tick(60, function()
  starter_post.process_all()
  circuits.process()
  terminal_circuits.process()
  exports.process()
  junker.process()
  fluids.process()
  market_events.tick()
  if game.tick % 600 == 0 then
    war.tick()
  end
  imports.process()
  orders.process()
  loan.accrue()
  bank.tick()
  finance.tick()
  collateral.tick()
  standing.tick()
  contracts.tick(places.list())
  auctions.tick(markets.tracked)
  houses.tick()
  npc.tick()
  terminals.prune()
  hud.sample()
  gui.refresh_all()
end)

script.on_event(defines.events.on_selected_entity_changed, price_tag.on_selected)

local war_filters = {}
for type in pairs(overrides.war.placed_types) do
  table.insert(war_filters, { filter = "type", type = type })
end
script.on_event(defines.events.on_entity_died, war.on_entity_died, war_filters)
script.on_event(
  defines.events.on_player_cursor_stack_changed,
  for_player(function(player)
    hud.refresh(player)
  end)
)

script.on_event(defines.events.on_gui_selected_tab_changed, for_player(gui.refresh_player))

-- Hooks for the headless test mods under tests/; nothing in the game calls these.
remote.add_interface("cm_debug", {
  -- Sells and buys a batch of every tradable item, so every one is tracked.
  stress = function()
    local count = 0
    for name in pairs(prototypes.item) do
      if markets.price(name) then
        markets.sell(name, 50)
        markets.buy(name, 20)
        count = count + 1
      end
    end
    return count
  end,
  ---@param unit integer
  ---@param item string
  export_rule = function(unit, item)
    local terminal = terminals.get(unit)
    if terminal then
      exports.add_rule(terminal)
      exports.set_field(terminal, #terminal.rules, "item", item)
      return true
    end
    return false
  end,
  ---@param item string
  price = function(item)
    return markets.price(item)
  end,
  ---@param item string
  ---@param quality string
  normal_value = function(item, quality)
    return markets.normal_value(markets.key(item, quality))
  end,
  ---@param item string
  ---@param quality string
  quality_price = function(item, quality)
    return markets.price(markets.key(item, quality))
  end,
  -- Buys a catalog entry for a force without a player, as the market window would.
  ---@param force_name string
  ---@param tech string
  buy = function(force_name, tech)
    local force = game.forces[force_name]
    local w = wallet.get(force)
    local entry = catalog.by_tech(tech)
    if not entry then
      return nil
    end
    local price = catalog.price(entry, w)
    wallet.credit(w, price)
    wallet.debit(w, price)
    grant(force, w, entry)
    return price
  end,
  ---@param force_name string
  ---@param tech string
  license = function(force_name, tech)
    local force = game.forces[force_name]
    local entry = catalog.by_tech(tech)
    if not entry then
      return false
    end
    licenses.grant(force, wallet.get(force), entry)
    return true
  end,
  ---@param force_name string
  ---@param tech string
  license_paid = function(force_name, tech)
    local license = wallet.get(game.forces[force_name]).licensed[tech]
    return license and license.paid
  end,
  ---@param item string
  ---@param force_name string
  build_cost = function(item, force_name)
    local build = market.build_cost(item, game.forces[force_name])
    return build
      and {
        recipe = build.recipe.name,
        per_unit = build.per_unit,
        materials = build.materials,
        manufacturing = build.manufacturing,
      }
  end,
  ---@param item string
  buy_price = function(item)
    return market.buy_price(item)
  end,
  ---@param item string
  base_price = function(item)
    return prices.base(item)
  end,
  ---@param force_name string
  ---@param amount integer
  set_balance = function(force_name, amount)
    wallet.get(game.forces[force_name]).balance = amount
  end,
  -- Profiles one full second of royalty polling (all slices) and logs it.
  profile_royalties = function()
    local profiler = helpers.create_profiler()
    for tick = game.tick, game.tick + 59 do
      licenses.tick(tick)
    end
    profiler.stop()
    log({ "", "CM-TEST royalty second: ", profiler })
  end,
  ---@param unit integer
  ---@param mode string
  ---@param fluid string
  ---@param amount integer
  fluid_rule = function(unit, mode, fluid, amount)
    local terminal = terminals.get(unit)
    if not terminal then
      return false
    end
    terminal.fluid_rule =
      { mode = mode == "buy" and "buy" or "sell", fluid = fluid, amount = amount }
    return true
  end,
  ---@param item string
  ---@param kind "surge"|"glut"
  start_event = function(item, kind)
    local event = market_events.start({ item }, kind)
    return event and event.multiplier
  end,
  ---@param force_name string
  ---@param item string
  ---@param count integer
  ---@param limit integer
  ---@param unit integer
  limit_order = function(force_name, item, count, limit, unit)
    local order = orders.create(game.forces[force_name], item, count, limit, unit)
    return order and order.id
  end,
  ---@param id integer
  order = function(id)
    local order = storage.cm.orders and storage.cm.orders[id]
    return order
      and {
        filled = order.filled,
        escrow = order.escrow,
        limit = order.limit,
        quantity = order.quantity,
      }
  end,
  -- Overrides the recorded pricing model, as a different startup setting would have.
  ---@param model string
  set_pricing_model = function(model)
    storage.cm.startup_settings["cm-pricing-model"] = model
  end,
  ---@param item string
  ---@param selling boolean
  available = function(item, selling)
    return markets.available(item, selling)
  end,
  -- Draws a chart of an item's minute candles for nobody in particular, as the headless test can't
  -- have a viewer. Returns the objects drawn and whether the chart surface is hidden from a force.
  ---@param item string
  ---@param force_name string
  chart = function(item, force_name)
    local entry = markets.track(item)
    if not entry then
      return nil
    end
    local drawn = chart.draw_at(100000, nil, {
      candles = entry.candles["1m"],
      normal = markets.normal_value(item) or entry.price,
    })
    return { drawn = drawn, hidden = game.forces[force_name].get_surface_hidden(chart.surface()) }
  end,
  ---@param unit integer
  ---@param mode "prices"|"saturation"|"account"|"orders"|"control"
  ---@param sell_unit? integer
  ---@param buy_unit? integer
  ---@param channel? "bid"|"ask"
  configure_combinator = function(unit, mode, sell_unit, buy_unit, channel)
    local terminal = terminals.get(unit)
    if not terminal or not terminal.circuit then
      return false
    end
    terminal.circuit.mode = mode
    terminal.circuit.sell_unit = sell_unit
    terminal.circuit.buy_unit = buy_unit
    terminal.circuit.channel = channel or "ask"
    return true
  end,
  -- The signals a market combinator is outputting, as { [signal name] = value }.
  ---@param unit integer
  combinator_output = function(unit)
    local terminal = terminals.get(unit)
    local behavior = terminal and terminal.entity.get_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
    local section = behavior and behavior.get_section(1)
    local out = {}
    for _, filter in pairs(section and section.filters or {}) do
      if filter.value then
        out[filter.value.name .. ":" .. (filter.value.quality or "normal")] = filter.min
      end
    end
    return out
  end,
  ---@param unit integer
  combinator_buys = function(unit)
    local terminal = terminals.get(unit)
    return terminal and terminal.circuit and terminal.circuit.buys
  end,
  -- Units still on their way to an import terminal.
  ---@param unit integer
  pending_units = function(unit)
    local terminal = terminals.get(unit)
    local total = 0
    for _, delivery in pairs(terminal and imports.pending(terminal.wallet_id, unit) or {}) do
      total = total + delivery.remaining
    end
    return total
  end,
  ---@param unit integer
  ---@param item string
  sell_once = function(unit, item)
    local terminal = terminals.get(unit)
    if not terminal then
      return 0
    end
    return (exports.sell_once(terminal, item, "normal"))
  end,
  ---@param unit integer
  ---@param index integer
  ---@param field string
  ---@param value string
  export_field = function(unit, index, field, value)
    local terminal = terminals.get(unit)
    if terminal then
      exports.set_field(terminal, index, field, value)
    end
  end,
  ---@param unit integer
  export_rules = function(unit)
    local terminal = terminals.get(unit)
    return terminal and terminal.rules
  end,
  ---@param force_name string
  ---@param amount integer
  spend = function(force_name, amount)
    return wallet.debit(wallet.get(game.forces[force_name]), amount)
  end,
  ---@param force_name string
  bank_state = function(force_name)
    local w = wallet.get(game.forces[force_name])
    return {
      score = bank.score(w),
      limit = w.credit_limit or 0,
      carry = bank.credit(w).interest_carry,
      overdue = w.overdue or 0,
      frozen = w.frozen == true,
      loans = #bank.loans(w),
    }
  end,
  ---@param force_name string
  ---@param amount integer
  take_term_loan = function(force_name, amount)
    return (bank.take_loan(wallet.get(game.forces[force_name]), amount))
  end,
  -- Makes every term loan installment due now, so a test needn't wait minutes.
  ---@param force_name string
  loans_due = function(force_name)
    for _, term in pairs(bank.loans(wallet.get(game.forces[force_name]))) do
      term.next_due = game.tick
    end
  end,
  ---@param force_name string
  ---@param amount integer
  sale_proceeds = function(force_name, amount)
    return loan.autopay(wallet.get(game.forces[force_name]), amount)
  end,
  ---@param force_name string
  standing = function(force_name)
    local w = wallet.get(game.forces[force_name])
    local index = standing.tier(w)
    return { value = standing.get(w), tier = index }
  end,
  ---@param item string
  ---@param force_name string
  sell_price = function(item, force_name)
    return market.sell_price(item, wallet.get(game.forces[force_name]))
  end,
  ---@param kind? "supply"|"bulk"|"interplanetary"|"courier"
  post_contract = function(kind)
    local contract = contracts.post_now(standing.DEFAULT_MARKET, kind or "supply")
    return contract
      and {
        kind = contract.kind,
        market_id = contract.market_id,
        origin = contract.origin,
        id = contract.id,
        item = contract.item,
        quantity = contract.quantity,
        reward = contract.reward,
        deposit = contract.deposit,
        tier = contract.tier,
      }
  end,
  ---@param force_name string
  ---@param id integer
  take_contract = function(force_name, id)
    local force = game.forces[force_name]
    -- Tests take any tier's contract, so lift the team into the top tier first.
    local w = wallet.get(force)
    w.standing = w.standing or {}
    w.standing[standing.DEFAULT_MARKET] = 1000000
    return (contracts.take(w, wallet.id(force), id))
  end,
  -- Delivers all of a contract at once, as if through a contract dock when `docked`.
  ---@param force_name string
  ---@param id integer
  ---@param docked boolean
  deliver_contract = function(force_name, id, docked)
    local contract = storage.cm.contract_board.list[id]
    local force = game.forces[force_name]
    if not contract or not force then
      return 0
    end
    return contracts.deliver(
      wallet.id(force),
      contract.market_id,
      contract.item,
      contract.quantity,
      docked
    )
  end,
  ---@param id integer
  expire_contract = function(id)
    local contract = storage.cm.contract_board and storage.cm.contract_board.list[id]
    if contract then
      contract.deadline = game.tick
    end
  end,
  ---@param id integer
  contract = function(id)
    local contract = storage.cm.contract_board and storage.cm.contract_board.list[id]
    return contract and { delivered = contract.delivered }
  end,
  ---@param force_name string
  credit_record = function(force_name)
    local credit = bank.credit(wallet.get(game.forces[force_name]))
    return { done = credit.contracts_done, failed = credit.contracts_failed }
  end,
  -- Sells a set of items as rocket cargo would be sold, without launching a rocket.
  ---@param force_name string
  ---@param items table<string, integer>
  rocket_cargo = function(force_name, items)
    local inventory = game.create_inventory(10)
    for name, count in pairs(items) do
      inventory.insert({ name = name, count = count })
    end
    local received = rockets.sell_cargo(game.forces[force_name], inventory)
    local left = inventory.get_item_count()
    inventory.destroy()
    return { received = received, left = left }
  end,
  ---@param force_name string
  ---@param market_id string
  ---@param value number
  set_standing = function(force_name, market_id, value)
    local w = wallet.get(game.forces[force_name])
    w.standing = w.standing or {}
    w.standing[market_id] = value
  end,
  ---@param unit integer
  terminal_market = function(unit)
    local terminal = terminals.get(unit)
    return terminal and terminal.market_id
  end,
  ---@param item string
  ---@param market_id string
  ---@param force_name string
  ---@param amount integer
  ---@param minutes integer
  buy_bond = function(force_name, amount, minutes)
    return (finance.buy_bond(wallet.get(game.forces[force_name]), amount, minutes))
  end,
  -- Matures every bond the team holds at its next update.
  ---@param force_name string
  mature_bonds = function(force_name)
    for _, bond in pairs(finance.bonds(wallet.get(game.forces[force_name]))) do
      bond.matures = game.tick
    end
  end,
  ---@param force_name string
  savings_earned = function(force_name)
    return wallet.get(game.forces[force_name]).savings_earned or 0
  end,
  ---@param force_name string
  ---@param unit integer
  collateral_limit = function(force_name, unit)
    return collateral.limit(terminals.get(unit), wallet.get(game.forces[force_name]))
  end,
  ---@param force_name string
  ---@param unit integer
  ---@param amount integer
  collateral_borrow = function(force_name, unit, amount)
    local force = game.forces[force_name]
    return (collateral.borrow(wallet.get(force), wallet.id(force), unit, amount))
  end,
  ---@param force_name string
  collateral_loans = function(force_name)
    return #collateral.loans(wallet.get(game.forces[force_name]))
  end,
  ---@param force_name string
  ---@param key string
  ---@param side "sell"|"buy"
  ---@param quantity integer
  ---@param minutes integer
  write_forward = function(force_name, key, side, quantity, minutes)
    local force = game.forces[force_name]
    local contract = contracts.write_forward(
      wallet.get(force),
      wallet.id(force),
      markets.market_of(key),
      key,
      side,
      quantity,
      minutes
    )
    return contract and { id = contract.id, price = contract.price, deposit = contract.deposit }
  end,
  ---@param force_name string
  ---@param key string
  ---@param quantity integer
  sell_short = function(force_name, key, quantity)
    local short = finance.sell_short(wallet.get(game.forces[force_name]), key, quantity)
    return short and short.id
  end,
  ---@param force_name string
  shorts_open = function(force_name)
    return #finance.shorts(wallet.get(game.forces[force_name]))
  end,
  ---@param force_name string
  ---@param key string
  ---@param action "flood"|"corner"|"embargo"
  manipulate = function(force_name, key, action)
    return (manipulation.act(wallet.get(game.forces[force_name]), key, action))
  end,
  ---@param key string
  embargoed = function(key)
    return market_events.embargoed(key)
  end,
  -- Posts an auction for one of `keys`, closing soon and with no NPC interest.
  ---@param keys string[]
  post_auction = function(keys)
    local lot = auctions.post_now(keys)
    if not lot then
      return nil
    end
    lot.npc_limit = 0
    lot.ends = game.tick + 120
    return lot.id
  end,
  -- Ends a lot at its next update.
  ---@param id integer
  end_auction = function(id)
    for _, lot in pairs(auctions.list()) do
      if lot.id == id then
        lot.ends = game.tick
      end
    end
  end,
  ---@param force_name string
  ---@param id integer
  auction_bid = function(force_name, id)
    local force = game.forces[force_name]
    return (auctions.bid(wallet.get(force), wallet.id(force), id))
  end,
  -- Lets a trading house trade now.
  ---@param id integer
  house_act = function(id)
    local house = houses.get(id)
    if house then
      houses.debug_act(house)
    end
  end,
  ---@param id integer
  house_info = function(id)
    local house = houses.get(id)
    return house
      and {
        personality = house.personality,
        cash = house.cash,
        holdings = house.holdings,
        last_product = house.last_product,
        majority = houses.majority(house),
      }
  end,
  ---@param force_name string
  ---@param id integer
  ---@param count integer
  buy_house_shares = function(force_name, id, count)
    local force = game.forces[force_name]
    local house = houses.get(id)
    return house and (houses.buy_shares(wallet.get(force), wallet.id(force), house, count))
  end,
  -- Gives a house a profit and pays its dividend now.
  ---@param id integer
  ---@param profit number
  house_dividend = function(id, profit)
    local house = houses.get(id)
    if house then
      house.cash = house.cash + profit
      houses.debug_dividend(house)
    end
  end,
  -- Has a house post its contract now; returns the contract id.
  ---@param id integer
  house_contract = function(id)
    local house = houses.get(id)
    local contract = house and houses.debug_contract(house)
    return contract and contract.id
  end,
  npc_spawn = function()
    return npc.spawn_now().id
  end,
  ---@param id integer
  npc_info = function(id)
    local f = npc.get(id)
    if not f then
      return nil
    end
    ---@type number, number, table[]
    local sold, bought, sites = 0, 0, {}
    for _, count in pairs(f.ledger.sold) do
      sold = sold + count
    end
    for _, count in pairs(f.ledger.bought) do
      bought = bought + count
    end
    for _, site in ipairs(f.sites) do
      table.insert(
        sites,
        { market_id = site.market_id, product = site.product, lines = site.lines }
      )
    end
    local shortages = 0
    for _ in pairs(f.shortages) do
      shortages = shortages + 1
    end
    return {
      name = f.name,
      cash = f.cash,
      shortages = shortages,
      goal = f.goal,
      research = f.research and f.research.tech,
      sold = sold,
      bought = bought,
      sites = sites,
    }
  end,
  -- Sets a factory's cash, goal, research target or days broke, or marks a technology researched.
  ---@param id integer
  ---@param field "cash"|"goal"|"research"|"broke"|"researched"
  ---@param value any
  npc_set = function(id, field, value)
    local f = npc.get(id)
    if not f then
      return
    end
    if field == "research" then
      f.research = { tech = value, done = 0 }
    elseif field == "researched" then
      f.researched[value] = true
      for _, recipe in ipairs(npc_data.techs()[value].unlocks) do
        f.recipes[recipe] = true
      end
    else
      f[field] = value
    end
  end,
  ---@param id integer
  npc_act = function(id)
    return npc.act_now(id)
  end,
  -- NPC units bought and sold of a key this minute.
  ---@param key string
  npc_flow = function(key)
    local entry = markets.track(key)
    local flow = entry and entry.flow
    return { bought = flow and flow.bought or 0, sold = flow and flow.sold or 0 }
  end,
  -- Posts a contract for the biggest NPC shortage on a market; returns the factory's name.
  ---@param market_id string
  npc_contract = function(market_id)
    local need = npc.shortages(market_id)[1]
    local contract = need and contracts.post_now(market_id, nil, need)
    return contract and contract.npc_name
  end,
  -- The NPC economy at a glance, for soak runs.
  npc_summary = function()
    local list = {}
    for _, f in ipairs(npc.factories()) do
      local products = {}
      for _, site in ipairs(f.sites) do
        table.insert(products, site.product .. "x" .. site.lines .. "@" .. site.market_id)
      end
      table.insert(list, {
        name = f.name,
        stage = npc_factory.stage(f),
        worth = math.floor(f.worth),
        cash = math.floor(f.cash),
        goal = f.goal,
        research = f.research and f.research.tech or "-",
        products = table.concat(products, ","),
        launches = f.launches,
      })
    end
    ---@type number, integer, integer
    local sum, count, wild = 0, 0, 0
    for _, key in pairs(markets.tracked()) do
      local normal = markets.normal_value(key)
      local price = markets.price(key)
      if normal and price and normal > 0 then
        local ratio = price / normal
        sum, count = sum + ratio, count + 1
        if ratio < 0.5 or ratio > 2 then
          wild = wild + 1
        end
      end
    end
    local population = {}
    for id, pop in pairs(storage.cm.npc and storage.cm.npc.population or {}) do
      population[id] = math.floor(pop.count)
    end
    return {
      factories = list,
      median = npc.median_stage(),
      tracked = count,
      index = count > 0 and sum / count or 1,
      wild = wild,
      population = population,
    }
  end,
  -- Tracks a market key and sets its live price.
  ---@param key string
  ---@param price number
  set_price = function(key, price)
    local entry = markets.track(key)
    if entry then
      entry.price = price
    end
  end,
  ---@param key string
  market_entry = function(key)
    local entry = markets.track(key)
    return entry
      and {
        price = entry.price,
        normal = markets.normal_value(key),
        equilibrium = markets.equilibrium(key),
        push = entry.push or 1,
        pull = entry.pull or 1,
      }
  end,
  market_price = function(item, market_id)
    return markets.price(markets.key(item, nil, market_id))
  end,
  ---@param item string
  book = function(item)
    local asks, bids = market.book(item)
    local player_bids = 0
    for _, level in pairs(bids) do
      player_bids = player_bids + (level.npc and 0 or 1)
    end
    local stats = market.stats(item)
    return {
      asks = #asks,
      bids = #bids,
      best_ask = asks[1] and asks[1].price,
      best_bid = bids[1] and bids[1].price,
      player_bids = player_bids,
      demand = stats.demand,
      supply = stats.supply,
    }
  end,
  -- Test mods can't change another mod's settings, so this does it for them.
  ---@param name string
  ---@param value boolean|number|string
  set_setting = function(name, value)
    settings.global[name] = { value = value }
  end,
  margins = function()
    local list = {}
    for _, m in pairs(catalog.margins()) do
      table.insert(list, {
        item = m.item,
        value = m.value,
        raw = m.raw,
        tier = m.entry.tier,
        seconds = m.seconds,
        unlock = catalog.price(m.entry),
      })
    end
    return list
  end,
  ---@param product string
  production_line = function(product)
    for _, bundle in pairs(catalog.bundles()) do
      if bundle.product == product then
        local techs = {}
        for _, entry in pairs(bundle.entries) do
          techs[entry.tech] = true
        end
        return {
          techs = techs,
          count = #bundle.entries,
          value = prices.base(product),
          raw = catalog.raw_cost(product),
        }
      end
    end
  end,
  ---@param force_name string
  ---@param item string
  ---@param count integer
  ---@param unit integer
  order_now = function(force_name, item, count, unit)
    local force = game.forces[force_name]
    local player = { force = force, name = force_name }
    return imports.place(player --[[@as LuaPlayer]], item, count, unit)
  end,
  -- Profiles one full second of market updates (all 60 slices) and logs it.
  profile_market = function()
    local profiler = helpers.create_profiler()
    for tick = game.tick, game.tick + 59 do
      markets.tick(tick)
    end
    profiler.stop()
    log({ "", "CM-TEST market second: ", profiler })
  end,
  ---@param force_name string
  balance = function(force_name)
    return wallet.get(game.forces[force_name]).balance
  end,
})

script.on_event(defines.events.on_tick, function(event)
  markets.tick(event.tick)
  licenses.tick(event.tick)
end)

script.on_event(defines.events.on_pre_player_crafted_item, licenses.on_pre_craft)

script.on_event(defines.events.on_cargo_pod_finished_ascending, rockets.on_pod_ascended)

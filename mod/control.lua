local catalog = require("scripts.catalog")
local overrides = require("shared.overrides")
local prices = require("scripts.prices")
local credits = require("scripts.credits")
local wallet = require("scripts.wallet")
local loan = require("scripts.loan")
local starter_post = require("scripts.starter_post")
local gui = require("scripts.gui")
local search = require("scripts.search")
local terminals = require("scripts.terminals")
local imports = require("scripts.imports")
local exports = require("scripts.exports")
local gui_util = require("scripts.gui_util")
local hud = require("scripts.hud")
local markets = require("scripts.markets")
local price_gui = require("scripts.price_gui")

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
  local price = catalog.price(entry, w)
  if not wallet.debit(w, price) then
    player.print({ "cm.cannot-afford" })
    return
  end
  local name = entry.infinite and { "cm.upgrade-level", entry.name, catalog.next_level(entry, w) }
    or entry.name
  local force = player.force --[[@as LuaForce]]
  grant(force, w, entry)
  force.print({ "cm.purchased", player.name, name, credits.text(price) })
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
  prices.refresh()
  setup_freeplay()
  for _, force in pairs(game.forces) do
    setup_force(force)
  end
end)

script.on_configuration_changed(function()
  ensure_storage()
  prices.refresh()
  terminals.scan()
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
  if element and gui.is_window(element) then
    element.destroy()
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
  elseif action == "open-market" then
    gui.open(player)
  elseif action == "buy" then
    buy(player, catalog.by_tech(tags.tech))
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
---@param value string?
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
  elseif action == "order-input" or action == "export-select" then
    gui.refresh_player(player)
  elseif action == "export-field" then
    local terminal = own_terminal(player, tags.unit)
    if terminal then
      exports.set_field(terminal, tags.index --[[@as integer]], tags.field --[[@as string]], value)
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
    on_input(player, event.element, event.element.elem_value --[[@as string?]])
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

local TERMINAL_FILTERS = {
  { filter = "name", name = terminals.IMPORT },
  { filter = "name", name = terminals.EXPORT },
}

local built_filters = {}
for _, filter in pairs(starter_post.built_filters) do
  table.insert(built_filters, filter)
end
for _, filter in pairs(TERMINAL_FILTERS) do
  table.insert(built_filters, filter)
end

local function on_built(event)
  local entity = event.entity
  if entity.name == terminals.IMPORT or entity.name == terminals.EXPORT then
    terminals.register(entity)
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
  exports.process()
  imports.process()
  loan.accrue()
  terminals.prune()
  hud.sample()
  gui.refresh_all()
end)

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
end)

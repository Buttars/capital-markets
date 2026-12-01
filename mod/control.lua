local catalog = require("shared.catalog")
local credits = require("scripts.credits")
local wallet = require("scripts.wallet")
local loan = require("scripts.loan")
local starter_post = require("scripts.starter_post")
local gui = require("scripts.gui")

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

local function buy(player, entry)
  local w = wallet.get(player.force)
  if wallet.owns(w, entry) then
    return
  end
  if not wallet.debit(w, entry.price) then
    player.print({ "cm.cannot-afford" })
    return
  end
  w.owned[entry.kind][entry.id] = true
  player.force.technologies[entry.tech].researched = true
  local name = entry.kind == "knowledge" and { "technology-name." .. entry.tech }
    or prototypes.recipe[entry.id].localised_name
  player.force.print({ "cm.purchased", player.name, name, credits.text(entry.price) })
end

script.on_init(function()
  storage.cm = { wallets = {}, terminals = {}, next_id = { loan = 1 } }
  setup_freeplay()
  for _, force in pairs(game.forces) do
    setup_force(force)
  end
end)

script.on_configuration_changed(function()
  for _, player in pairs(game.players) do
    gui.refresh_player(player)
  end
end)

script.on_event(defines.events.on_force_created, function(event)
  setup_force(event.force)
end)

script.on_event(defines.events.on_player_created, function(event)
  gui.refresh_player(game.get_player(event.player_index))
end)

script.on_event(defines.events.on_player_changed_force, function(event)
  gui.refresh_player(game.get_player(event.player_index))
end)

script.on_event("cm-toggle-market", function(event)
  gui.toggle(game.get_player(event.player_index))
end)

script.on_event(defines.events.on_gui_closed, function(event)
  if gui.is_window(event.element) then
    event.element.destroy()
  end
end)

script.on_event(defines.events.on_gui_click, function(event)
  local player = game.get_player(event.player_index)
  local element = event.element
  local action = element.tags.cm_action
  if action == "close" then
    gui.close(player)
  elseif action == "open-market" then
    gui.open(player)
  elseif action == "buy" then
    buy(player, catalog.by_tech[element.tags.tech])
    gui.refresh_force(player.force)
  elseif action == "take-loan" then
    local principal = loan.take_starter(wallet.get(player.force))
    if principal then
      player.force.print({ "cm.loan-taken", player.name, credits.text(principal) })
    end
    gui.refresh_force(player.force)
  end
end)

script.on_event(defines.events.on_built_entity, starter_post.on_built, starter_post.built_filters)
script.on_event(
  defines.events.on_robot_built_entity,
  starter_post.on_built,
  starter_post.built_filters
)

script.on_nth_tick(60, function()
  starter_post.process_all()
  loan.process_due()
  gui.refresh_all()
end)

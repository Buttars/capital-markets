-- COMP-05: startup settings are recorded when a save starts, and the save keeps using the recorded
-- values; changing one later only warns, since switching pricing models mid-game would strand open
-- orders and market state built for the old one.
local startup = {}

local RECORDED = {
  "cm-pricing-model",
  "cm-market-structure",
  "cm-auto-bundles",
  "cm-experimental-terminals",
  "cm-currency",
}

---@return table<string, any>
local function recorded()
  storage.cm.startup_settings = storage.cm.startup_settings or {}
  return storage.cm.startup_settings
end

-- Records any setting not yet recorded (a new save, or a save from before it existed) and warns
-- about any that changed since.
function startup.record()
  local values = recorded()
  for _, name in pairs(RECORDED) do
    local current = settings.startup[name].value
    if values[name] == nil then
      values[name] = current
    elseif values[name] ~= current then
      game.print({ "cm.startup-changed", { "mod-setting-name." .. name }, tostring(values[name]) })
    end
  end
end

---@param name string
---@return any
function startup.get(name)
  local value = storage.cm and storage.cm.startup_settings and storage.cm.startup_settings[name]
  if value == nil then
    return settings.startup[name].value
  end
  return value
end

---@return "hybrid"|"order-book"|"curve"
function startup.pricing_model()
  return startup.get("cm-pricing-model")
end

return startup

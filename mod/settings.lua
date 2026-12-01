local function setting(type, name, order, default, minimum, maximum)
  return {
    type = type,
    name = name,
    setting_type = "runtime-global",
    order = order,
    default_value = default,
    minimum_value = minimum,
    maximum_value = maximum,
  }
end

data:extend({
  {
    type = "bool-setting",
    name = "cm-show-balance",
    setting_type = "runtime-per-user",
    order = "a",
    default_value = true,
  },
  {
    type = "bool-setting",
    name = "cm-auto-bundles",
    setting_type = "startup",
    order = "a",
    default_value = false,
  },

  setting("int-setting", "cm-starting-balance", "a", 0, 0),
  setting("int-setting", "cm-starter-fee", "b", 20, 0, 100),
  setting("int-setting", "cm-starter-loan", "c", 1000, 0),
  setting("double-setting", "cm-loan-interest", "d", 10, 0),

  setting("double-setting", "cm-price-multiplier", "h", 1, 0.01),
  setting("double-setting", "cm-value-add-multiplier", "i", 1.25, 1),
  setting("double-setting", "cm-time-value", "j", 2, 0),
  setting("int-setting", "cm-broker-fee", "k", 3, 0, 100),
  setting("int-setting", "cm-sales-tax", "l", 2, 0, 100),
  setting("int-setting", "cm-royalty-rate", "m", 10, 0, 100),
  setting("int-setting", "cm-royalty-buyout-credit", "n", 25, 0, 100),
  setting("int-setting", "cm-junker-rate", "o", 50, 0, 100),
  setting("double-setting", "cm-delivery-delay", "p", 10, 0),
  setting("double-setting", "cm-delivery-delay-per-unit", "q", 0.05, 0),
  setting("double-setting", "cm-saturation-rate", "r", 0.05, 0),
  setting("double-setting", "cm-recovery-rate", "s", 10, 0, 100),
})

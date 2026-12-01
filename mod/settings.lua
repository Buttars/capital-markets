local function int_setting(name, order, default, minimum, maximum)
  return {
    type = "int-setting",
    name = name,
    setting_type = "runtime-global",
    order = order,
    default_value = default,
    minimum_value = minimum,
    maximum_value = maximum,
  }
end

data:extend({
  int_setting("cm-starting-balance", "a", 0, 0),
  int_setting("cm-starter-fee", "b", 20, 0, 100),
  int_setting("cm-starter-loan", "c", 1000, 0),
  int_setting("cm-starter-loan-interest", "d", 10, 0),
  int_setting("cm-starter-loan-installments", "e", 10, 1),
  int_setting("cm-starter-loan-interval", "f", 3, 1),
  int_setting("cm-garnish-rate", "g", 50, 0, 100),
})

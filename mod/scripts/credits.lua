local credits = {}

credits.ICON = "[img=cm-credits]"

function credits.format(amount)
  local digits = tostring(math.abs(amount))
  local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (amount < 0 and "-" or "") .. grouped
end

function credits.text(amount)
  return credits.ICON .. " " .. credits.format(amount)
end

return credits

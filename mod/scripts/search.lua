-- Catalog names are LocalisedStrings, which script can't read as text. Each player's client
-- translates them once into a per-player cache; until a translation arrives, matching falls back to
-- the internal name.
local search = {}

---@class cm.Translations
---@field names table<string, string>
---@field pending table<integer, string>

---@param player LuaPlayer
---@return cm.Translations
local function translations(player)
  storage.cm.translations = storage.cm.translations or {}
  local cache = storage.cm.translations[player.index]
  if not cache then
    cache = { names = {}, pending = {} }
    storage.cm.translations[player.index] = cache
  end
  return cache
end

-- rows: { key = string, caption = LocalisedString }[]
---@param player LuaPlayer
function search.request(player, rows)
  local cache = translations(player)
  local keys, strings = {}, {}
  for _, row in pairs(rows) do
    if not cache.names[row.key] then
      table.insert(keys, row.key)
      table.insert(strings, row.caption)
    end
  end
  if #strings == 0 then
    return
  end
  for i, id in pairs(player.request_translations(strings)) do
    cache.pending[id] = keys[i]
  end
end

---@param event EventData.on_string_translated
---@return boolean stored
function search.on_translated(event)
  local cache = storage.cm.translations and storage.cm.translations[event.player_index]
  local key = cache and cache.pending[event.id]
  if not key then
    return false
  end
  cache.pending[event.id] = nil
  if event.translated then
    cache.names[key] = event.result:lower()
  end
  return true
end

---@param player_index integer
function search.reset(player_index)
  if storage.cm.translations then
    storage.cm.translations[player_index] = nil
  end
end

---@param query string
---@return string[]
function search.terms(query)
  local terms = {}
  for word in query:lower():gmatch("%S+") do
    table.insert(terms, word)
  end
  return terms
end

-- Every term must appear in the translated or internal name, in any order.
---@param player LuaPlayer
---@param terms string[]
---@param key string
---@param internal string
function search.matches(player, terms, key, internal)
  if #terms == 0 then
    return true
  end
  local haystack = (translations(player).names[key] or "") .. " " .. internal:gsub("-", " ")
  for _, term in pairs(terms) do
    if not haystack:find(term, 1, true) then
      return false
    end
  end
  return true
end

return search

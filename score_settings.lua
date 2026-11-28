local NOTE_KEY = "score_note_scale"
local TEXT_KEY = "score_text_scale"
local MIN = 50
local MAX = 300
local STEP = 10
local DEFAULT = 100
local clamp
clamp = function(value)
  value = tonumber(value)
  if not (value) then
    return DEFAULT
  end
  value = math.floor(value)
  return math.max(MIN, math.min(MAX, value))
end
local M
M = {
  NOTE_KEY = NOTE_KEY,
  TEXT_KEY = TEXT_KEY,
  MIN = MIN,
  MAX = MAX,
  STEP = STEP,
  DEFAULT = DEFAULT,
  get = function(key)
    return clamp(G_reader_settings:readSetting(key))
  end,
  get_note = function()
    return M.get(NOTE_KEY)
  end,
  get_text = function()
    return M.get(TEXT_KEY)
  end,
  save = function(key, value)
    value = clamp(value)
    G_reader_settings:saveSetting(key, value)
    return value
  end,
  note_factor = function()
    return M.get_note() / 100
  end,
  text_factor = function()
    return M.get_text() / 100
  end
}
return M

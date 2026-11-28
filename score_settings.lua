local NOTE_KEY = "score_note_scale"
local TEXT_KEY = "score_text_scale"
local BASE_NOTE_SCALE = 0.7
local MIN_NOTE = 50
local MAX_NOTE = 400
local MIN_TEXT = 50
local MAX_TEXT = 300
local STEP = 10
local DEFAULT = 100
local bounds
bounds = function(key)
  if key == NOTE_KEY then
    return MIN_NOTE, MAX_NOTE
  else
    return MIN_TEXT, MAX_TEXT
  end
end
local clamp
clamp = function(key, value)
  value = tonumber(value)
  if not (value) then
    return DEFAULT
  end
  value = math.floor(value)
  local lo, hi = bounds(key)
  return math.max(lo, math.min(hi, value))
end
local M
M = {
  NOTE_KEY = NOTE_KEY,
  TEXT_KEY = TEXT_KEY,
  BASE_NOTE_SCALE = BASE_NOTE_SCALE,
  STEP = STEP,
  DEFAULT = DEFAULT,
  MIN_NOTE = MIN_NOTE,
  MAX_NOTE = MAX_NOTE,
  MIN_TEXT = MIN_TEXT,
  MAX_TEXT = MAX_TEXT,
  bounds = bounds,
  min_for = function(key)
    local lo = bounds(key)
    return lo
  end,
  max_for = function(key)
    local _, hi = bounds(key)
    return hi
  end,
  get = function(key)
    return clamp(key, (G_reader_settings:readSetting(key)))
  end,
  get_note = function()
    return M.get(NOTE_KEY)
  end,
  get_text = function()
    return M.get(TEXT_KEY)
  end,
  save = function(key, value)
    value = clamp(key, value)
    G_reader_settings:saveSetting(key, value)
    return value
  end,
  note_factor = function()
    return M.get_note() / 100 * BASE_NOTE_SCALE
  end,
  text_factor = function()
    return M.get_text() / 100
  end
}
return M

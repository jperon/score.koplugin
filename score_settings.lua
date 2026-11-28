local DoubleSpinWidget = require("ui/widget/doublespinwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local NOTE_KEY = "score_note_scale"
local TEXT_KEY = "score_text_scale"
local BASE_NOTE_SCALE = 0.7
local MIN_NOTE = 10
local MAX_NOTE = 400
local MIN_TEXT = 10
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
    local hi
    _, hi = bounds(key)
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
  end,
  show_dialog = function(on_apply, on_close)
    local dialog = DoubleSpinWidget:new({
      modal = true,
      title_text = _("Note and text size"),
      left_text = _("Notes"),
      right_text = _("Text"),
      left_value = M.get(NOTE_KEY),
      right_value = M.get(TEXT_KEY),
      left_min = MIN_NOTE,
      left_max = MAX_NOTE,
      right_min = MIN_TEXT,
      right_max = MAX_TEXT,
      left_step = STEP,
      right_step = STEP,
      left_hold_step = STEP,
      right_hold_step = STEP,
      left_default = DEFAULT,
      right_default = DEFAULT,
      default_text = _("Reset"),
      unit = "%",
      ok_text = _("Apply"),
      cancel_text = _("Close"),
      ok_always_enabled = true,
      keep_shown_on_apply = true,
      callback = function(note, text)
        note = M.save(NOTE_KEY, note)
        text = M.save(TEXT_KEY, text)
        if on_apply then
          return on_apply(note, text)
        end
      end,
      close_callback = on_close
    })
    UIManager:show(dialog)
    return dialog
  end
}
return M

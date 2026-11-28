-- Persistent note/text size percentages, stored in G_reader_settings.
--
-- Values are integers in percent of the scoretk default size. Note and text
-- sizes have their own bounds; the note percentage is also multiplied by
-- BASE_NOTE_SCALE before reaching the engine.

DoubleSpinWidget = require "ui/widget/doublespinwidget"
UIManager = require "ui/uimanager"
_ = require "gettext"

NOTE_KEY = "score_note_scale"
TEXT_KEY = "score_text_scale"
-- 100 % of the note setting means 0.7 on the engine side: the printed note
-- size is too large on an e-reader.
BASE_NOTE_SCALE = 0.7
MIN_NOTE = 10
MAX_NOTE = 400
MIN_TEXT = 10
MAX_TEXT = 300
STEP = 10
DEFAULT = 100

-- Engine accepts `set scale` down to 0.07 and `set text` down to 0.1:
-- 10 % -> 0.07 (notes) or 0.1 (text), 400 % -> 2.8.
bounds = (key) ->
  if key == NOTE_KEY
    MIN_NOTE, MAX_NOTE
  else
    MIN_TEXT, MAX_TEXT

clamp = (key, value) ->
  value = tonumber value
  return DEFAULT unless value
  value = math.floor value
  lo, hi = bounds key
  math.max lo, math.min hi, value

local ^  -- forward declare M for the accessors below

M = {
  :NOTE_KEY, :TEXT_KEY, :BASE_NOTE_SCALE, :STEP, :DEFAULT
  :MIN_NOTE, :MAX_NOTE, :MIN_TEXT, :MAX_TEXT

  bounds: bounds

  min_for: (key) ->
    lo = bounds key
    lo

  max_for: (key) ->
    _, hi = bounds key
    hi

  get: (key) -> clamp key, (G_reader_settings\readSetting key)
  get_note: -> M.get NOTE_KEY
  get_text: -> M.get TEXT_KEY

  save: (key, value) ->
    value = clamp key, value
    G_reader_settings\saveSetting key, value
    value

  note_factor: -> M.get_note! / 100 * BASE_NOTE_SCALE
  text_factor: -> M.get_text! / 100

  -- One dialog for both sizes, shared by the viewer (settings icon, long
  -- press) and the menu. Values are saved on Apply; `on_apply` then gets the
  -- clamped values, `on_close` runs when the dialog is dismissed.
  show_dialog: (on_apply, on_close) ->
    dialog = DoubleSpinWidget\new
      -- The viewer is a full-screen modal window: a non-modal dialog would be
      -- stacked below it, never painted and never reached by a tap.
      modal: true
      title_text: _("Note and text size")
      left_text: _("Notes")
      right_text: _("Text")
      left_value: M.get NOTE_KEY
      right_value: M.get TEXT_KEY
      left_min: MIN_NOTE
      left_max: MAX_NOTE
      right_min: MIN_TEXT
      right_max: MAX_TEXT
      left_step: STEP
      right_step: STEP
      left_hold_step: STEP
      right_hold_step: STEP
      left_default: DEFAULT
      right_default: DEFAULT
      default_text: _("Reset")
      unit: "%"
      ok_text: _("Apply")
      cancel_text: _("Close")
      ok_always_enabled: true
      keep_shown_on_apply: true
      callback: (note, text) ->
        note = M.save NOTE_KEY, note
        text = M.save TEXT_KEY, text
        on_apply note, text if on_apply
      close_callback: on_close
    UIManager\show dialog
    dialog
}

return M

-- Persistent note/text size percentages and per-file part sizes, stored in
-- G_reader_settings.
--
-- Values are integers in percent of the scoretk default size. Note and text
-- sizes have their own bounds; the note percentage is also multiplied by
-- BASE_NOTE_SCALE before reaching the engine. Part sizes are saved per score
-- path (a part index means nothing in another file).

DoubleSpinWidget = require "ui/widget/doublespinwidget"
Menu = require "ui/widget/menu"
SpinWidget = require "ui/widget/spinwidget"
UIManager = require "ui/uimanager"
_ = require "gettext"

NOTE_KEY = "score_note_scale"
TEXT_KEY = "score_text_scale"
PARTS_KEY = "score_part_sizes"
-- 100 % of the note setting means 0.7 on the engine side: the printed note
-- size is too large on an e-reader.
BASE_NOTE_SCALE = 0.7
MIN_NOTE = 10
MAX_NOTE = 400
MIN_TEXT = 10
MAX_TEXT = 300
PART_MIN = 10
PART_MAX = 300
PART_STEP = 10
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

clamp_part = (value) ->
  value = tonumber value
  return DEFAULT unless value
  math.max PART_MIN, math.min PART_MAX, math.floor value

-- Whole saved map: path → { [index string] = percent }. readSetting returns the
-- live table, so save_part_size edits it in place and writes it back after
-- removing empty entries.
read_all = ->
  all = G_reader_settings\readSetting PARTS_KEY
  if type(all) == "table" then all else {}

local ^  -- forward declare M for the dialogs below

M = {
  :NOTE_KEY, :TEXT_KEY, :PARTS_KEY, :BASE_NOTE_SCALE, :STEP, :DEFAULT
  :MIN_NOTE, :MAX_NOTE, :MIN_TEXT, :MAX_TEXT
  :PART_MIN, :PART_MAX, :PART_STEP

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

  -- Part sizes of one score: numeric index → percent, bounded to
  -- PART_MIN..PART_MAX. Unknown paths give an empty table.
  get_part_sizes: (path) ->
    sizes = {}
    return sizes unless path
    saved = read_all![path]
    return sizes unless type(saved) == "table"
    for index, percent in pairs saved
      number = tonumber index
      continue unless number
      sizes[number] = clamp_part percent
    sizes

  -- Saves one part size (100 removes the override). An empty score table
  -- removes the path itself. Returns the bounded value.
  save_part_size: (path, index, percent) ->
    return unless path and tonumber index
    percent = clamp_part percent
    all = read_all!
    sizes = all[path]
    sizes = {} unless type(sizes) == "table"
    if percent == DEFAULT
      sizes[tostring index] = nil
    else
      sizes[tostring index] = percent
    if next sizes
      all[path] = sizes
    else
      all[path] = nil
    G_reader_settings\saveSetting PARTS_KEY, all
    percent

  -- One part size as a modal SpinWidget. Apply stores it, hands the new sizes
  -- to `ctx.on_sizes` (the viewer reopens the score), then calls `on_done` so
  -- the caller can rebuild its list.
  show_part_dialog: (ctx, part, on_done) ->
    sizes = M.get_part_sizes ctx.path
    dialog = SpinWidget\new
      modal: true
      title_text: part.name
      value: sizes[part.index] or DEFAULT
      value_min: PART_MIN
      value_max: PART_MAX
      value_step: PART_STEP
      value_hold_step: PART_STEP
      default_value: DEFAULT
      default_text: _("Reset")
      unit: "%"
      ok_text: _("Apply")
      cancel_text: _("Close")
      ok_always_enabled: true
      callback: (spin) ->
        M.save_part_size ctx.path, part.index, spin.value
        ctx.on_sizes M.get_part_sizes(ctx.path) if ctx.on_sizes
      close_callback: -> on_done! if on_done
    UIManager\show dialog
    dialog

  -- Modal list of the open score's parts, each line "name — 70 %". Tapping a
  -- line opens show_part_dialog; "Reset all" clears every override. `ctx`
  -- carries the path, the part list from the engine and `on_sizes`.
  show_parts_dialog: (ctx) ->
    parts = ctx.parts or {}
    menu = nil

    build_items = ->
      sizes = M.get_part_sizes ctx.path
      items = {}
      for part in *parts
        percent = sizes[part.index] or DEFAULT
        table.insert items, {
          text: "#{part.name} — #{percent} %"
          callback: ->
            UIManager\close menu
            M.show_part_dialog ctx, part, -> M.show_parts_dialog ctx
        }
      table.insert items, {
        text: _("Reset all")
        callback: ->
          for part in *parts
            M.save_part_size ctx.path, part.index, DEFAULT
          ctx.on_sizes M.get_part_sizes(ctx.path) if ctx.on_sizes
          UIManager\close menu
          M.show_parts_dialog ctx
      }
      items

    menu = Menu\new
      modal: true
      title: _("Part sizes")
      item_table: build_items!
    UIManager\show menu
    menu

  -- One dialog for note and text sizes, shared by the viewer (settings icon,
  -- long press) and the menu. Values are saved on Apply; `on_apply` then gets
  -- the clamped values, `on_close` runs when the dialog is dismissed.
  -- `part_ctx` (optional) adds the "Part sizes…" button; it is nil from the
  -- menu, where no score is open.
  show_dialog: (on_apply, on_close, part_ctx) ->
    opts =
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

    if part_ctx and part_ctx.parts and #part_ctx.parts > 0
      opts.extra_text = _("Part sizes…")
      opts.extra_callback = -> M.show_parts_dialog part_ctx

    dialog = DoubleSpinWidget\new opts
    UIManager\show dialog
    dialog
}

return M

-- Persistent settings for the score viewer: note/text size percentages,
-- per-file part sizes, the LilyPond score choice, rotation, overlapping
-- systems, empty-stave hiding, transposition and the footer bar, stored in
-- G_reader_settings.
--
-- Values are integers in percent of the scoretk default size. Note and text
-- sizes have their own bounds; the note percentage is also multiplied by
-- BASE_NOTE_SCALE before reaching the engine. Part sizes are saved per score
-- path (a part index means nothing in another file).
--
-- The menu items are shared by the plugin's KOReader entry and by the viewer's
-- own top menu. They use KOReader widgets (SpinWidget for numbers, checked_func
-- for checkboxes) instead of a private settings dialog.

Device = require "device"
Menu = require "ui/widget/menu"
SpinWidget = require "ui/widget/spinwidget"
UIManager = require "ui/uimanager"
T = require "gettext"

Screen = Device.screen

NOTE_KEY = "score_note_scale"
TEXT_KEY = "score_text_scale"
PARTS_KEY = "score_part_sizes"
LY_SCORE_KEY = "score_ly_scores"
ROTATION_KEY = "score_rotation"
OVERLAP_KEY = "score_overlap"
FOOTER_KEY = "score_footer_visible"
HIDE_EMPTY_KEY = "score_hide_empty"
SYLLABIC_BEAMS_KEY = "score_syllabic_beams"
TRANSPOSE_KEY = "score_transpose"
-- 100 % of the note setting means 0.7 on the engine side: the printed note
-- size is too large on an e-reader.
BASE_NOTE_SCALE = 0.7
MIN_NOTE = 10
MAX_NOTE = 400
MIN_TEXT = 10
MAX_TEXT = 300
STEP = 10
PART_MIN = 10
PART_MAX = 300
PART_STEP = 10
DEFAULT = 100
-- The engine accepts 0..8, but repeating more than four systems is of no use
-- on an e-reader screen.
OVERLAP_MIN = 0
OVERLAP_MAX = 4
OVERLAP_STEP = 1
OVERLAP_DEFAULT = 0
-- Engraved-pitch transposition, in signed semitones.
TRANSPOSE_MIN = -12
TRANSPOSE_MAX = 12
TRANSPOSE_STEP = 1
TRANSPOSE_DEFAULT = 0

-- The four canonical modes, in clockwise order, as defined by
-- base/ffi/framebuffer.lua (DEVICE_ROTATED_UPRIGHT / _CLOCKWISE /
-- _UPSIDE_DOWN / _COUNTER_CLOCKWISE). Never assume their numeric values when
-- walking the cycle.
ROTATION_MODES = {
  Screen.DEVICE_ROTATED_UPRIGHT
  Screen.DEVICE_ROTATED_CLOCKWISE
  Screen.DEVICE_ROTATED_UPSIDE_DOWN
  Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
}

-- Engine accepts `set scale` down to 0.07 and `set text` down to 0.1:
-- 10 % -> 0.07 (notes) or 0.1 (text), 400 % -> 2.8. `set text` scales every
-- text style, including lyrics and stanza labels; the engraver's `lyricSize`
-- option is not exposed by the serve protocol, so there is no separate slider.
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

clamp_overlap = (value) ->
  value = tonumber value
  return OVERLAP_DEFAULT unless value
  math.max OVERLAP_MIN, math.min OVERLAP_MAX, math.floor value

clamp_transpose = (value) ->
  value = tonumber value
  return TRANSPOSE_DEFAULT unless value
  math.max TRANSPOSE_MIN, math.min TRANSPOSE_MAX, math.floor value

-- Whole saved map: path → { [index string] = percent }. readSetting returns the
-- live table, so save_part_size edits it in place and writes it back after
-- removing empty entries.
read_all = ->
  all = G_reader_settings\readSetting PARTS_KEY
  if type(all) == "table" then all else {}

-- Choice of LilyPond `\score`, keyed by path like the part sizes. A missing
-- entry means `auto`: the engine engraves its recommended candidate.
read_all_ly = ->
  all = G_reader_settings\readSetting LY_SCORE_KEY
  if type(all) == "table" then all else {}

is_lily_path = (path) ->
  return false unless path
  suffix = path\match "%.([^%.]+)$"
  return false unless suffix
  suffix = suffix\lower!
  suffix == "ly" or suffix == "ily"

get_ly_score = (path) ->
  return nil unless path
  value = tonumber read_all_ly![path]
  return nil unless value
  index = math.floor value
  return nil if index < 0
  index

save_ly_score = (path, index) ->
  return nil unless path
  all = read_all_ly!
  index = tonumber index
  if index
    all[path] = math.floor index
  else
    all[path] = nil
  if next all
    G_reader_settings\saveSetting LY_SCORE_KEY, all
  elseif G_reader_settings.delSetting
    G_reader_settings\delSetting LY_SCORE_KEY
  else
    G_reader_settings\saveSetting LY_SCORE_KEY, all
  G_reader_settings\flush!
  index

-- A LilyPond candidate with `flags=midi-only` is never engraved: only a file
-- with several *other* candidates offers a choice.
engravable_candidates = (candidates) ->
  result = {}
  for candidate in *(candidates or {})
    table.insert result, candidate unless candidate.midi_only
  result

has_score_choice = (candidates) -> #engravable_candidates(candidates) > 1

-- One radio-button dialog listing the readable labels from score_engine.
-- The recommended candidate is marked in its label; `selected` (the saved
-- choice, else the recommendation) is checked. Apply saves the choice through
-- `on_choice`; Cancel and a tap outside go through `on_cancel`, which is told
-- apart from applying the preselected candidate so the caller can open the
-- score without memorising anything.
show_score_dialog = (ctx) ->
  RadioButtonWidget = require "ui/widget/radiobuttonwidget"
  choices = ctx.candidates or {}
  radio_buttons = {}
  for candidate in *choices
    table.insert radio_buttons, { {
      text: candidate.label
      provider: candidate.index
      checked: candidate.index == ctx.selected
    } }
  chosen = false
  on_choice = (index) ->
    return if chosen
    chosen = true
    ctx.on_choice index if ctx.on_choice
  on_cancel = ->
    return if chosen
    chosen = true
    if ctx.on_cancel
      ctx.on_cancel!
    elseif ctx.on_choice
      ctx.on_choice ctx.selected
  dialog = RadioButtonWidget\new
    title_text: T("Choose score")
    info_text: T("Select the score to engrave for this file.")
    width_factor: 0.9
    radio_buttons: radio_buttons
    callback: (radio) -> on_choice radio.provider
    cancel_callback: on_cancel
    close_callback: on_cancel
  UIManager\show dialog
  dialog

-- A saved rotation is only honoured when it is one of the four known modes;
-- an unset key means "leave KOReader's current rotation alone".
get_rotation = ->
  mode = G_reader_settings\readSetting ROTATION_KEY
  for candidate in *ROTATION_MODES
    return candidate if candidate == mode

next_rotation = (mode) ->
  for i, candidate in ipairs ROTATION_MODES
    if candidate == mode
      return ROTATION_MODES[i % #ROTATION_MODES + 1]
  ROTATION_MODES[1]

save_rotation = (mode) ->
  G_reader_settings\saveSetting ROTATION_KEY, mode
  G_reader_settings\flush!
  mode

get_overlap = ->
  clamp_overlap G_reader_settings\readSetting OVERLAP_KEY

save_overlap = (value) ->
  value = clamp_overlap value
  G_reader_settings\saveSetting OVERLAP_KEY, value
  G_reader_settings\flush!
  value

-- Footer bar and location indicator. An unset key means visible; only an
-- explicit false hides them.
get_footer_visible = ->
  G_reader_settings\readSetting(FOOTER_KEY) ~= false

save_footer_visible = (visible) ->
  value = visible ~= false
  G_reader_settings\saveSetting FOOTER_KEY, value
  G_reader_settings\flush!
  value

-- Hide empty staves: the protocol default is off, so only an explicit true
-- turns it on. Persisted like the other viewer settings.
get_hide_empty = ->
  G_reader_settings\readSetting(HIDE_EMPTY_KEY) == true

save_hide_empty = (hide) ->
  value = hide == true
  G_reader_settings\saveSetting HIDE_EMPTY_KEY, value
  G_reader_settings\flush!
  value

-- Syllabic beaming: the protocol default is on, so only an explicit false
-- turns it off. Persisted like the other viewer settings.
get_syllabic_beams = ->
  G_reader_settings\readSetting(SYLLABIC_BEAMS_KEY) ~= false

save_syllabic_beams = (value) ->
  value = value ~= false
  G_reader_settings\saveSetting SYLLABIC_BEAMS_KEY, value
  G_reader_settings\flush!
  value

-- Transposition in semitones, keyed by score path like the part sizes: a
-- shift meaningful for one score says nothing about another. An unset entry
-- means 0, the engraved pitch.
read_all_transpose = ->
  all = G_reader_settings\readSetting TRANSPOSE_KEY
  if type(all) == "table" then all else {}

get_transpose = (path) ->
  return TRANSPOSE_DEFAULT unless path
  clamp_transpose read_all_transpose![path]

save_transpose = (path, value) ->
  return nil unless path
  value = clamp_transpose value
  all = read_all_transpose!
  if value == TRANSPOSE_DEFAULT
    all[path] = nil
  else
    all[path] = value
  if next all
    G_reader_settings\saveSetting TRANSPOSE_KEY, all
  elseif G_reader_settings.delSetting
    G_reader_settings\delSetting TRANSPOSE_KEY
  else
    G_reader_settings\saveSetting TRANSPOSE_KEY, all
  G_reader_settings\flush!
  value

-- Signed semitone count for display: "0", "+2", "-3".
format_transpose = (value) ->
  value = tonumber(value) or 0
  if value > 0 then "+#{value}" else "#{value}"

transpose_label = (value) ->
  value = tonumber(value) or 0
  unit = if math.abs(value) == 1 then T("demi-ton") else T("demi-tons")
  "#{T("Transposition")} : #{format_transpose value} #{unit}"

local ^  -- forward declare M for the callbacks below

M = {
  :NOTE_KEY, :TEXT_KEY, :PARTS_KEY, :LY_SCORE_KEY, :ROTATION_KEY, :OVERLAP_KEY, :FOOTER_KEY, :HIDE_EMPTY_KEY, :SYLLABIC_BEAMS_KEY, :TRANSPOSE_KEY
  :BASE_NOTE_SCALE, :STEP, :DEFAULT
  :MIN_NOTE, :MAX_NOTE, :MIN_TEXT, :MAX_TEXT
  :PART_MIN, :PART_MAX, :PART_STEP
  :OVERLAP_MIN, :OVERLAP_MAX, :OVERLAP_STEP, :OVERLAP_DEFAULT
  :TRANSPOSE_MIN, :TRANSPOSE_MAX, :TRANSPOSE_STEP, :TRANSPOSE_DEFAULT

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

  get_rotation: get_rotation
  next_rotation: next_rotation
  save_rotation: save_rotation

  get_overlap: get_overlap
  save_overlap: save_overlap

  get_footer_visible: get_footer_visible
  save_footer_visible: save_footer_visible

  get_hide_empty: get_hide_empty
  save_hide_empty: save_hide_empty

  get_syllabic_beams: get_syllabic_beams
  save_syllabic_beams: save_syllabic_beams

  get_transpose: get_transpose
  save_transpose: save_transpose

  is_lily_path: is_lily_path
  get_ly_score: get_ly_score
  save_ly_score: save_ly_score
  engravable_candidates: engravable_candidates
  has_score_choice: has_score_choice
  show_score_dialog: show_score_dialog

  save: (key, value) ->
    value = clamp key, value
    G_reader_settings\saveSetting key, value
    G_reader_settings\flush!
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
    G_reader_settings\flush!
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
      unit: "%"
      ok_text: T("Apply")
      cancel_text: T("Close")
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
        text: T("Reset all")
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
      title: T("Part sizes")
      item_table: build_items!
    UIManager\show menu
    menu

  -- A percentage setting as a SpinWidget, used straight from the menu. `save`
  -- already flushes; `on_change` gets "layout" so an open score is re-engraved.
  show_size_spin: (key, on_change) ->
    title = if key == NOTE_KEY then T("Note size") else T("Text size")
    dialog = SpinWidget\new
      modal: true
      title_text: title
      value: M.get key
      value_min: M.min_for key
      value_max: M.max_for key
      value_step: STEP
      value_hold_step: STEP
      default_value: DEFAULT
      unit: "%"
      ok_text: T("Apply")
      cancel_text: T("Close")
      ok_always_enabled: true
      callback: (spin) ->
        M.save key, spin.value
        on_change "layout" if on_change
    UIManager\show dialog
    dialog

  reset_sizes: (on_change) ->
    M.save NOTE_KEY, DEFAULT
    M.save TEXT_KEY, DEFAULT
    on_change "layout" if on_change

  show_overlap_spin: (on_change) ->
    dialog = SpinWidget\new
      modal: true
      title_text: T("Overlapping systems")
      value: M.get_overlap!
      value_min: OVERLAP_MIN
      value_max: OVERLAP_MAX
      value_step: OVERLAP_STEP
      value_hold_step: OVERLAP_STEP
      default_value: OVERLAP_DEFAULT
      ok_text: T("Apply")
      cancel_text: T("Close")
      ok_always_enabled: true
      callback: (spin) ->
        M.save_overlap spin.value
        on_change "layout" if on_change
    UIManager\show dialog
    dialog

  -- Engraved-pitch shift of one score, in semitones, as a SpinWidget. Apply
  -- stores it for `path`; the layout event makes the viewer re-engrave.
  show_transpose_spin: (path, on_change) ->
    dialog = SpinWidget\new
      modal: true
      title_text: T("Transposition")
      value: M.get_transpose path
      value_min: TRANSPOSE_MIN
      value_max: TRANSPOSE_MAX
      value_step: TRANSPOSE_STEP
      value_hold_step: TRANSPOSE_STEP
      default_value: TRANSPOSE_DEFAULT
      unit: T("demi-tons")
      ok_text: T("Apply")
      cancel_text: T("Close")
      ok_always_enabled: true
      callback: (spin) ->
        M.save_transpose path, spin.value
        on_change "layout" if on_change
    UIManager\show dialog
    dialog

  -- Shared menu items for the plugin's main-menu entry and the viewer's Score
  -- tab. `on_change(reason)` is "layout" when the engraved page must be
  -- rebuilt, "visual" for the footer only. `get_path` returns the score path
  -- the per-file items act on, or nil when no score is open.
  menu_items: (on_change, get_path) ->
    {
      {
        text: T("Note size…")
        callback: -> M.show_size_spin NOTE_KEY, on_change
      }
      {
        text: T("Text size…")
        callback: -> M.show_size_spin TEXT_KEY, on_change
      }
      {
        text: T("Reset sizes")
        callback: -> M.reset_sizes on_change
      }
      {
        text: T("Overlapping systems…")
        callback: -> M.show_overlap_spin on_change
      }
      {
        text: T("Hide empty staves")
        checked_func: -> M.get_hide_empty!
        callback: ->
          M.save_hide_empty not M.get_hide_empty!
          on_change "layout" if on_change
      }
      {
        text: T("Ligatures syllabiques")
        checked_func: -> M.get_syllabic_beams!
        callback: ->
          M.save_syllabic_beams not M.get_syllabic_beams!
          on_change "layout" if on_change
      }
      {
        text_func: ->
          path = if get_path then get_path! else nil
          transpose_label M.get_transpose path
        enabled_func: -> get_path and get_path! != nil
        callback: ->
          path = get_path and get_path!
          return unless path
          M.show_transpose_spin path, on_change
      }
      {
        text: T("Show position bar")
        checked_func: -> M.get_footer_visible!
        callback: ->
          M.save_footer_visible not M.get_footer_visible!
          on_change "visual" if on_change
      }
    }
}

return M

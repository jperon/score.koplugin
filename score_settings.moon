-- Persistent note/text size percentages, per-file part sizes, the viewer's
-- rotation mode and the number of overlapping systems, stored in G_reader_settings.
--
-- Values are integers in percent of the scoretk default size. Note and text
-- sizes have their own bounds; the note percentage is also multiplied by
-- BASE_NOTE_SCALE before reaching the engine. Part sizes are saved per score
-- path (a part index means nothing in another file).

Blitbuffer = require "ffi/blitbuffer"
ButtonTable = require "ui/widget/buttontable"
CenterContainer = require "ui/widget/container/centercontainer"
Device = require "device"
FocusManager = require "ui/widget/focusmanager"
Font = require "ui/font"
FrameContainer = require "ui/widget/container/framecontainer"
Geom = require "ui/geometry"
GestureRange = require "ui/gesturerange"
HorizontalGroup = require "ui/widget/horizontalgroup"
Menu = require "ui/widget/menu"
MovableContainer = require "ui/widget/container/movablecontainer"
NumberPickerWidget = require "ui/widget/numberpickerwidget"
Size = require "ui/size"
SpinWidget = require "ui/widget/spinwidget"
TextWidget = require "ui/widget/textwidget"
TitleBar = require "ui/widget/titlebar"
UIManager = require "ui/uimanager"
VerticalGroup = require "ui/widget/verticalgroup"
WidgetContainer = require "ui/widget/container/widgetcontainer"
_ = require "gettext"

Screen = Device.screen

NOTE_KEY = "score_note_scale"
TEXT_KEY = "score_text_scale"
PARTS_KEY = "score_part_sizes"
ROTATION_KEY = "score_rotation"
OVERLAP_KEY = "score_overlap"
FOOTER_KEY = "score_footer_visible"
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

-- Whole saved map: path → { [index string] = percent }. readSetting returns the
-- live table, so save_part_size edits it in place and writes it back after
-- removing empty entries.
read_all = ->
  all = G_reader_settings\readSetting PARTS_KEY
  if type(all) == "table" then all else {}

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

-- Footer bar, location indicator and settings icon are shown together. An
-- unset key means visible; only an explicit false hides them.
get_footer_visible = ->
  G_reader_settings\readSetting(FOOTER_KEY) ~= false

save_footer_visible = (visible) ->
  value = visible ~= false
  G_reader_settings\saveSetting FOOTER_KEY, value
  G_reader_settings\flush!
  value

local ^  -- forward declare M for the dialogs below

-- Same layout as KOReader's DoubleSpinWidget, but with two extra actions:
-- "Rotate 90°" and, when a score is open, "Part sizes…". The double spin
-- widget only offers a single extra_text/extra_callback button.
SettingsDialog = with FocusManager\extend
  modal: true

  .init = =>
    @title_face = Font\getFace "x_smalltfont"
    if Device\hasKeys!
      @key_events.Close = {{Device.input.group.Back}}
    @build!

  -- Rebuilds the whole layout: the dialog also follows a rotation, since the
  -- screen dimensions are read again here. A moved dialog keeps its offset.
  .build = (left_value, right_value) =>
    @screen_width = Screen\getWidth!
    @screen_height = Screen\getHeight!
    @width = math.floor math.min(@screen_width, @screen_height) * 0.8
    prev_offset, prev_alpha = nil, nil
    if @movable
      prev_offset = @movable\getMovedOffset!
      prev_alpha = @movable.alpha
    @layout = {}

    left = NumberPickerWidget\new
      show_parent: @
      value: left_value or @left_value
      value_min: @left_min
      value_max: @left_max
      value_step: @left_step
      value_hold_step: @left_hold_step
      precision: "%1d"
      unit: @unit
    right = NumberPickerWidget\new
      show_parent: @
      value: right_value or @right_value
      value_min: @right_min
      value_max: @right_max
      value_step: @right_step
      value_hold_step: @right_hold_step
      precision: "%1d"
      unit: @unit
    @left_widget = left
    @right_widget = right
    left.picker_updated_callback = (value) -> @build value, right\getValue!
    right.picker_updated_callback = (value) -> @build left\getValue!, value
    @mergeLayoutInHorizontal left
    @mergeLayoutInHorizontal right

    labels_width = math.floor 0.95 * @width / 2
    left_group = VerticalGroup\new {
      align: "center"
      TextWidget\new {
        text: @left_text
        face: @title_face
        max_width: labels_width
      }
      left
    }
    right_group = VerticalGroup\new {
      align: "center"
      TextWidget\new {
        text: @right_text
        face: @title_face
        max_width: labels_width
      }
      right
    }
    pickers = HorizontalGroup\new {
      align: "center"
      CenterContainer\new {
        dimen: Geom\new w: @width / 2, h: left_group\getSize!.h
        left_group
      }
      CenterContainer\new {
        dimen: Geom\new w: @width / 2, h: right_group\getSize!.h
        right_group
      }
    }

    buttons = {}
    if @left_default and @right_default
      table.insert buttons, {
        {
          text: @default_text or _("Reset")
          callback: -> @reset_values!
        }
      }
    if @part_ctx and @part_ctx.parts and #@part_ctx.parts > 0
      table.insert buttons, {
        {
          text: _("Part sizes…")
          callback: -> M.show_parts_dialog @part_ctx
        }
      }
    if @on_rotate
      table.insert buttons, {
        {
          text: _("Rotate 90°")
          callback: -> @rotate!
        }
      }
    table.insert buttons, {
      {
        text: string.format(_("Overlap: %d"), @overlap_value or OVERLAP_DEFAULT)
        callback: -> @show_overlap!
      }
    }
    table.insert buttons, {
      {
        text: @cancel_text
        callback: -> @onClose!
      }
      {
        text: @ok_text
        callback: -> @apply!
      }
    }
    button_table = ButtonTable\new {
      width: @width - 2 * Size.padding.default
      buttons: buttons
      zero_sep: true
      show_parent: @
    }
    @button_table = button_table
    @mergeLayoutInVertical button_table

    title_bar = TitleBar\new {
      width: @width
      align: "left"
      with_bottom_line: true
      title: @title_text
      title_shrink_font_to_fit: true
      show_parent: @
    }

    widget_frame = FrameContainer\new {
      radius: Size.radius.window
      padding: 0
      margin: 0
      background: Blitbuffer.COLOR_WHITE
      VerticalGroup\new {
        align: "left"
        title_bar
        CenterContainer\new {
          dimen: Geom\new w: @width, h: pickers\getSize!.h + 4 * Size.padding.large
          pickers
        }
        CenterContainer\new {
          dimen: Geom\new w: @width, h: button_table\getSize!.h
          button_table
        }
      }
    }
    @widget_frame = widget_frame
    @movable = MovableContainer\new {
      alpha: prev_alpha
      widget_frame
    }
    @movable\setMovedOffset prev_offset if prev_offset
    @[1] = WidgetContainer\new {
      align: "center"
      dimen: Geom\new x: 0, y: 0, w: @screen_width, h: @screen_height
      @movable
    }

    if Device\isTouchDevice!
      @ges_events.TapClose = {
        GestureRange\new
          ges: "tap"
          range: Geom\new x: 0, y: 0, w: @screen_width, h: @screen_height
      }
    @refocusWidget!
    UIManager\setDirty @, ->
      "ui", widget_frame.dimen

  .onTapClose = (_, ges) =>
    @onClose! if ges.pos\notIntersectWith @widget_frame.dimen
    true

  .hasMoved = =>
    offset = @movable\getMovedOffset!
    offset.x ~= 0 or offset.y ~= 0

  .onCloseWidget = =>
    if @overlap_dialog
      UIManager\close @overlap_dialog
      @overlap_dialog = nil
    UIManager\setDirty nil, ->
      "ui", @widget_frame.dimen

  .onShow = =>
    UIManager\setDirty @, ->
      "ui", @widget_frame.dimen
    true

  .onClose = =>
    UIManager\close @
    @close_callback! if @close_callback
    true

  -- Apply keeps the dialog open (like the stock widget's keep_shown_on_apply).
  .apply = =>
    @left_value = @left_widget\getValue!
    @right_value = @right_widget\getValue!
    -- Plain callback: pass exactly (left, right), never the dialog as self.
    cb = @callback
    cb @left_value, @right_value if cb
    @build @left_value, @right_value

  .reset_values = => @build @left_default, @right_default

  -- The viewer rotates, re-engraves and reuses the current spin values.
  .rotate = =>
    @on_rotate!
    @build @left_widget\getValue!, @right_widget\getValue!

  -- Overlap is a separate modal SpinWidget: Apply saves it, asks the viewer
  -- to reopen the score and refreshes the button label here.
  .show_overlap = =>
    settings = @
    dialog = SpinWidget\new
      modal: true
      title_text: _("Overlapping systems")
      value: @overlap_value or OVERLAP_DEFAULT
      value_min: OVERLAP_MIN
      value_max: OVERLAP_MAX
      value_step: OVERLAP_STEP
      value_hold_step: OVERLAP_STEP
      default_value: OVERLAP_DEFAULT
      ok_text: _("Apply")
      cancel_text: _("Close")
      ok_always_enabled: true
      callback: (spin) ->
        settings.overlap_value = M.save_overlap spin.value
        cb = settings.on_overlap
        cb settings.overlap_value if cb
        settings\build settings.left_widget\getValue!, settings.right_widget\getValue!
      close_callback: -> @overlap_dialog = nil
    @overlap_dialog = dialog
    UIManager\show dialog
    dialog

M = {
  :NOTE_KEY, :TEXT_KEY, :PARTS_KEY, :ROTATION_KEY, :OVERLAP_KEY, :FOOTER_KEY, :BASE_NOTE_SCALE, :STEP, :DEFAULT
  :MIN_NOTE, :MAX_NOTE, :MIN_TEXT, :MAX_TEXT
  :PART_MIN, :PART_MAX, :PART_STEP
  :OVERLAP_MIN, :OVERLAP_MAX, :OVERLAP_STEP, :OVERLAP_DEFAULT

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
  -- menu, where no score is open. `rotate_ctx` (optional) adds "Rotate 90°".
  -- `overlap_ctx` (optional) asks the viewer to reopen on overlap changes.
  show_dialog: (on_apply, on_close, part_ctx, rotate_ctx, overlap_ctx) ->
    opts = {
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
      cancel_text: _("Close")
      ok_text: _("Apply")
      close_callback: on_close
      part_ctx: part_ctx
      on_rotate: rotate_ctx and rotate_ctx.on_rotate
      overlap_value: M.get_overlap!
      on_overlap: overlap_ctx and overlap_ctx.on_overlap
      callback: (note, text) ->
        note = M.save NOTE_KEY, note
        text = M.save TEXT_KEY, text
        on_apply note, text if on_apply
    }

    dialog = SettingsDialog\new opts
    UIManager\show dialog
    dialog
}

return M

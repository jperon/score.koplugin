-- Full-screen scoretk viewer: one engraved page at a time in a single BB8.
--
-- No SVG, no PNG, no page cache: the engraving subprocess writes straight
-- into a page buffer owned by the viewer, which may be taller than the
-- screen. A vertical swipe scrolls within the page; the wanted offset is
-- kept across page turns and suspend/resume.

Blitbuffer = require "ffi/blitbuffer"
Device = require "device"
Font = require "ui/font"
Geom = require "ui/geometry"
GestureRange = require "ui/gesturerange"
IconWidget = require "ui/widget/iconwidget"
InfoMessage = require "ui/widget/infomessage"
InputContainer = require "ui/widget/container/inputcontainer"
RenderText = require "ui/rendertext"
UIManager = require "ui/uimanager"
Score_engine = require "score_engine"
Settings = require "score_settings"
_ = require "gettext"

Screen = Device.screen

import max, min from math

TOP_STRIP = 60       -- tap there to close
ICON_SIZE = 32       -- settings icon, in device-independent pixels
ICON_NAME = "appbar.settings"
ICON_MARGIN = 14
ICON_TAP_FACTOR = 1.5 -- tap zone is 1.5x the icon, centred on it
SCROLLBAR_WIDTH = 3
SCROLLBAR_MIN_THUMB = 30
BAR_HEIGHT = 3          -- progress bar thickness, in device-independent pixels

Viewer = with InputContainer\extend
  name: "score_viewer"
  modal: true
  covers_fullscreen: true

  .init = =>
    -- Remember KOReader's own rotation before applying the one saved for the
    -- viewer; onClose puts it back. An unset setting leaves the screen alone.
    @original_rotation = Screen\getRotationMode!
    @rotation_restored = false
    saved_rotation = Settings.get_rotation!
    if saved_rotation and saved_rotation != @original_rotation
      Screen\setRotationMode saved_rotation
    @sync_screen!
    @page = 0
    @pages = 0
    @page_h = 0
    @wanted_offset = 0
    @error = nil
    @suspended = false
    @needs_restore = false
    @restore_task = nil
    @buffer = nil

    @note_scale = Settings.get Settings.NOTE_KEY
    @text_scale = Settings.get Settings.TEXT_KEY
    -- Per-file part sizes, applied before the first open (a suspend or a dead
    -- engine later reopens the score with the same sizes: the engine module
    -- keeps them).
    @part_sizes = Settings.get_part_sizes @path
    @overlap = Settings.get_overlap!
    @footer_visible = Settings.get_footer_visible!
    @measure_first = nil
    @measure_last = nil
    @measure_total = nil
    @parts = {}
    Score_engine.set_sizes Settings.note_factor!, Settings.text_factor!
    Score_engine.set_part_sizes @part_sizes
    Score_engine.set_overlap @overlap

    pages, err = Score_engine.open @path, @w, @h
    if pages
      @pages = pages
      @parts = Score_engine.parts! or {}
      @render_current!
      -- History and provider association: only a score that really opened.
      -- A suspend/resume or a size change reopens it later but must not add
      -- it again.
      @on_opened! if @on_opened
    else
      @error = err or _("Cannot open this score")

    @refresh_mode = Device\hasKaleidoWfm! and "partial" or "ui"
    if Device\hasKeys!
      @key_events =
        ScoreClose: {{Device.input.group.Back}}
        ScorePrev: {{Device.input.group.PgBack}}
        ScoreNext: {{Device.input.group.PgFwd}}

  -- Keeps the viewer geometry in step with the screen. Called on open, after
  -- a rotation and on resume, so a restore always uses the current dimensions.
  .sync_screen = =>
    @open_w = Screen\getWidth!
    @open_h = Screen\getHeight!
    @w = @open_w
    @h = @open_h
    @dimen = Geom\new x: 0, y: 0, w: @w, h: @h
    if Device\isTouchDevice!
      range = Geom\new x: 0, y: 0, w: @w, h: @h
      @ges_events =
        Tap: {GestureRange\new ges: "tap", range: range}
        Swipe: {GestureRange\new ges: "swipe", range: range}
        Hold: {GestureRange\new ges: "hold", range: range}

  -- The engine allocates a width × H page buffer; the previous one is freed
  -- only once the new page has been read, so a failure keeps the old page.
  .render_current = =>
    return if @suspended
    -- The measure cache belongs to one rendered page: drop it on every open,
    -- reopen and page turn, even when the render fails.
    @measure_first = nil
    @measure_last = nil
    @measure_total = nil
    bb, page_h = Score_engine.page @page, @w, @h
    if bb
      @buffer\free! if @buffer
      @buffer = bb
      @page_h = page_h
      @needs_restore = false
      @read_measures!
    else
      @needs_restore = true
      @show_restore_error page_h

  -- One query per rendered page. An old engine answering `err`, or a transport
  -- failure, leaves the cache empty: the footer falls back to page numbers.
  .read_measures = =>
    first, last, total = Score_engine.measures @page
    if first
      @measure_first = first
      @measure_last = last
      @measure_total = total
    true

  -- Height reserved at the bottom of the screen for the location, the
  -- settings icon, so the last staff of a tall page never hides under them.
  .footer_height = =>
    size = max Screen\scaleBySize(ICON_SIZE), Font\getFace("smallinfofont").size
    size + ICON_MARGIN

  -- How far a page taller than the screen may scroll: its own overflow plus
  -- the footer, so its last row can clear that footer.
  .max_offset = =>
    return 0 unless @buffer and @page_h and @page_h > @h
    @page_h - @h + @footer_height!

  -- Visible top row: the wanted offset, clamped to this page. The wanted
  -- value itself is left untouched, so a shorter page shows its end and the
  -- next page resumes at the same offset.
  .offset = =>
    return 0 unless @buffer and @page_h
    min @wanted_offset, @max_offset!

  .scroll_by = (delta) =>
    return false unless @buffer and @page_h and @page_h > @h
    @wanted_offset = max 0, min(@max_offset!, @wanted_offset + delta)
    UIManager\setDirty @, @refresh_mode
    true

  .scroll_step = => math.floor(@h * 3 / 4)

  .show_restore_error = (msg) =>
    UIManager\show InfoMessage\new
      text: "#{_("Cannot restore score")}: #{msg}"
      modal: true
      timeout: 8

  -- Reopens the same score at the current geometry and clamps the page number.
  .restore = =>
    @sync_screen!
    pages, err = Score_engine.reopen @path, @open_w, @open_h
    unless pages
      @needs_restore = true
      @show_restore_error err or _("Cannot restore score")
      return false
    @needs_restore = false
    @error = nil
    @pages = pages
    @page = min @page, pages - 1
    @render_current!
    UIManager\setDirty @, "full"
    true

  -- Size and geometry changes apply to the next open: reopen the score at the
  -- current dimensions, clamp the page and repaint. A failed open leaves the
  -- viewer in its retryable error state.
  .reopen = =>
    Score_engine.set_sizes @note_scale / 100 * Settings.BASE_NOTE_SCALE, @text_scale / 100
    Score_engine.set_part_sizes @part_sizes
    Score_engine.set_overlap @overlap
    pages, err = Score_engine.open @path, @open_w, @open_h
    unless pages
      @error = err or _("Cannot open this score")
      UIManager\setDirty @, "full"
      return false
    @error = nil
    @pages = pages
    @page = min @page, pages - 1
    @render_current!
    UIManager\setDirty @, "full"
    true

  .apply_sizes = => @reopen!

  -- One tap = one quarter turn clockwise (the four modes are enumerated in
  -- score_settings.moon from framebuffer.lua's DEVICE_ROTATED_* constants).
  -- Save the choice, resize the widget and re-engrave at the new dimensions.
  .rotate_view = =>
    return false if @suspended
    mode = Settings.next_rotation Screen\getRotationMode!
    return false unless Settings.save_rotation mode
    Screen\setRotationMode mode
    @sync_screen!
    @reopen!
    UIManager\setDirty nil, "full"
    true

  -- Both sizes live in one shared modal dialog (score_settings.show_dialog).
  -- Applying it reopens the score, so the page reflects the new setting
  -- immediately and stays visible behind the dialog. The extra "Part sizes…"
  -- button is offered only while a score is open.
  .show_size_dialog = =>
    viewer = @
    on_apply = (note, text) ->
      viewer.note_scale = note
      viewer.text_scale = text
      viewer\apply_sizes!
    on_part_sizes = (sizes) ->
      viewer.part_sizes = sizes
      viewer\apply_sizes!
    part_ctx = {
      path: @path
      parts: @parts
      on_sizes: on_part_sizes
    }
    rotate_ctx = {on_rotate: -> viewer\rotate_view!}
    -- Plain callback from the overlap SpinWidget: it receives the value only.
    overlap_ctx = {on_overlap: (value) ->
      viewer.overlap = value
      viewer\apply_sizes!
    }
    @size_dialog = Settings.show_dialog on_apply, (-> @size_dialog = nil),
      part_ctx, rotate_ctx, overlap_ctx
    true

  .turn = (delta) =>
    return false if @suspended or @error or @needs_restore or @pages <= 0
    wanted = @page + delta
    return false if wanted < 0 or wanted >= @pages
    @page = wanted
    @render_current!
    UIManager\setDirty @, @refresh_mode
    true

  .get_settings_icon = =>
    unless @settings_icon
      @settings_icon = IconWidget\new
        icon: ICON_NAME
        width: Screen\scaleBySize ICON_SIZE
        height: Screen\scaleBySize ICON_SIZE
    @settings_icon

  -- Icon size and position, shared by paintTo and the tap hit test.
  .icon_dimen = =>
    size = Screen\scaleBySize ICON_SIZE
    Geom\new
      x: @w - size - ICON_MARGIN
      y: @h - size - ICON_MARGIN
      w: size
      h: size

  .draw_indicator = (target, x, y) =>
    face = Font\getFace "smallinfofont"
    text = nil
    if @measure_first and @measure_total
      text = "#{@measure_first} / #{@measure_total}"
    else
      text = "#{@page + 1} / #{@pages}"
    width = math.floor (RenderText\sizeUtf8Text 0, @w, face, text, true).x
    left = x + ICON_MARGIN
    top = y + @h - face.size - ICON_MARGIN
    target\paintRect left - 5, top - 3, width + 10, face.size + 8, Blitbuffer.COLOR_WHITE
    RenderText\renderUtf8Text target, left, top + face.size, face, text,
      true, false, Blitbuffer.COLOR_BLACK
    icon = @get_settings_icon!
    dimen = @icon_dimen!
    icon\paintTo target, x + dimen.x, y + dimen.y
    @draw_progress target, x, y, (left - 5 + width + 10), (x + dimen.x)

  -- Slim KOReader-style bar (black outline, grey fill) in the space between
  -- the location text and the settings icon, centred vertically on the icon.
  .draw_progress = (target, x, y, start_edge, end_edge) =>
    left = math.floor start_edge + ICON_MARGIN
    right = math.floor end_edge - ICON_MARGIN
    bar_w = right - left
    return if bar_w < 8
    bar_h = max 2, Screen\scaleBySize(BAR_HEIGHT)
    icon = @icon_dimen!
    top = math.floor y + icon.y + icon.h / 2 - bar_h / 2
    fraction = 0
    if @measure_last and @measure_total
      fraction = @measure_last / @measure_total
    elseif @pages > 0
      fraction = (@page + 1) / @pages
    fraction = max 0, min 1, fraction
    target\paintRect left, top, bar_w, bar_h, Blitbuffer.COLOR_BLACK
    target\paintRect left + 1, top + 1, bar_w - 2, bar_h - 2,
      Blitbuffer.COLOR_WHITE
    fill_w = math.floor((bar_w - 2) * fraction)
    if fill_w > 0
      target\paintRect left + 1, top + 1, fill_w, bar_h - 2,
        Blitbuffer.COLOR_DARK_GRAY

  .in_icon_zone = (px, py) =>
    dimen = @icon_dimen!
    half = dimen.w * ICON_TAP_FACTOR / 2
    cx = dimen.x + dimen.w / 2
    cy = dimen.y + dimen.h / 2
    math.abs(px - cx) <= half and math.abs(py - cy) <= half

  .in_footer_zone = (px, py) =>
    py >= @h - @footer_height!

  -- The whole bottom band toggles the bar, the location and the icon together.
  .toggle_footer = =>
    @footer_visible = Settings.save_footer_visible((not @footer_visible))
    band = Geom\new x: 0, y: @h - @footer_height!, w: @w, h: @footer_height!
    UIManager\setDirty @, "ui", band
    true

  .draw_error = (target, x, y) =>
    text = tostring(@error)\sub(1, 120)
    face = Font\getFace "smallinfofont"
    target\paintRect x + 10, y + 40, @w - 20, 90, Blitbuffer.COLOR_WHITE
    RenderText\renderUtf8Text target, x + 20, y + 90, face, text,
      true, false, Blitbuffer.COLOR_BLACK

  -- Thin thumb on the far right edge, clear of the settings icon (which ends
  -- at @w - ICON_MARGIN) and of the page number in the bottom-left corner.
  .draw_scrollbar = (target, x, y) =>
    return unless @buffer and @page_h and @page_h > @h
    width = max 2, Screen\scaleBySize SCROLLBAR_WIDTH
    total = @page_h + @footer_height!
    thumb_h = min @h, max Screen\scaleBySize(SCROLLBAR_MIN_THUMB),
      math.floor(@h * @h / total)
    max_offset = @max_offset!
    top = max_offset > 0 and math.floor((@h - thumb_h) * @offset! / max_offset) or 0
    left = x + @w - width
    target\paintRect left, y, width, @h, Blitbuffer.COLOR_WHITE
    target\paintRect left, y + top, width, thumb_h, Blitbuffer.COLOR_BLACK

  .paintTo = (target, x=0, y=0) =>
    if @error
      @draw_error target, x, y
      return
    return unless @buffer
    offset = @offset!
    -- Never read past the page buffer: below it, paint white.
    visible_h = min @h, max(0, @page_h - offset)
    if visible_h > 0
      target\blitFrom @buffer, x, y, 0, offset, @w, visible_h
    if visible_h < @h
      target\paintRect x, y + visible_h, @w, @h - visible_h, Blitbuffer.COLOR_WHITE
    @draw_scrollbar target, x, y
    @draw_indicator target, x, y if @pages > 0 and @footer_visible

  .onShow = =>
    UIManager\setDirty @, "full"
    true

  -- A window-level widget receives broadcast Suspend/Resume events: stop the
  -- child to give its RAM back, but keep the last page on screen.
  .onSuspend = =>
    if @restore_task
      UIManager\unschedule @restore_task
      @restore_task = nil
    @suspended = true
    Score_engine.close!
    true

  .onResume = =>
    return true unless @suspended
    @suspended = false
    @restore_task = ->
      return unless @buffer
      @restore_task = nil
      @restore!
    UIManager\scheduleIn 0.1, @restore_task
    true

  .onExit = =>
    Score_engine.close!
    true

  -- Restore the rotation KOReader had before this viewer was opened. The flag
  -- makes this safe both from onClose and from a direct UIManager close.
  .restore_rotation = =>
    return false unless @original_rotation
    return false if @rotation_restored
    return false if Screen\getRotationMode! == @original_rotation
    @rotation_restored = true
    Screen\setRotationMode @original_rotation
    UIManager\setDirty nil, "full"

  .onClose = =>
    @restore_rotation!
    UIManager\close @
    true

  .onCloseWidget = =>
    @restore_rotation!
    @ges_events = {}
    if @restore_task
      UIManager\unschedule @restore_task
      @restore_task = nil
    if @size_dialog
      UIManager\close @size_dialog
      @size_dialog = nil
    @suspended = false
    @needs_restore = false
    if @buffer
      @buffer\free!
      @buffer = nil
    if @settings_icon
      @settings_icon\free!
      @settings_icon = nil
    Score_engine.close!
    UIManager\setDirty nil, "full"
    collectgarbage!
    true

  .onTap = (_, g) =>
    return @restore! if @needs_restore or @error
    pos = g.pos
    px = pos.x or pos[1]
    py = pos.y or pos[2]
    if @footer_visible and @pages > 0 and @in_icon_zone px, py
      @show_size_dialog!
      return true
    return @onClose! if py < TOP_STRIP
    -- A tap on the bottom band toggles the footer, never turns the page. When
    -- it is hidden the icon is not there, so its old tap zone toggles too.
    return @toggle_footer! if @in_footer_zone px, py
    return @turn(-1) if px < @w / 2
    @turn 1

  .onSwipe = (_, g) =>
    switch g.direction
      when "west" then @turn 1
      when "east" then @turn(-1)
      when "north" then @scroll_by @scroll_step!
      when "south" then @scroll_by -@scroll_step!
    true

  .onHold = =>
    @show_size_dialog!
    true

  .onScoreClose = => @onClose!
  .onScorePrev = => @turn(-1)
  .onScoreNext = => @turn 1

return Viewer

-- Full-screen scoretk viewer: one engraved page at a time in a single BB8.
--
-- No SVG, no PNG, no page cache: the engraving subprocess writes straight
-- into a page buffer owned by the viewer, which may be taller than the
-- screen. A vertical swipe scrolls within the page; the wanted offset is
-- kept across page turns and suspend/resume.

Blitbuffer = require "ffi/blitbuffer"
ButtonDialog = require "ui/widget/buttondialog"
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

Viewer = with InputContainer\extend
  name: "score_viewer"
  modal: true
  covers_fullscreen: true

  .init = =>
    @open_w = Screen\getWidth!
    @open_h = Screen\getHeight!
    @w = @open_w
    @h = @open_h
    @dimen = Geom\new x: 0, y: 0, w: @w, h: @h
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
    Score_engine.set_sizes Settings.note_factor!, Settings.text_factor!

    pages, err = Score_engine.open @path, @w, @h
    if pages
      @pages = pages
      @render_current!
    else
      @error = err or _("Cannot open this score")

    @refresh_mode = Device\hasKaleidoWfm! and "partial" or "ui"
    if Device\hasKeys!
      @key_events =
        ScoreClose: {{Device.input.group.Back}}
        ScorePrev: {{Device.input.group.PgBack}}
        ScoreNext: {{Device.input.group.PgFwd}}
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
    bb, page_h = Score_engine.page @page, @w, @h
    if bb
      @buffer\free! if @buffer
      @buffer = bb
      @page_h = page_h
      @needs_restore = false
    else
      @needs_restore = true
      @show_restore_error page_h

  -- Height reserved at the bottom of the screen for the page number and the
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

  -- Reopens the same score at the same geometry and clamps the page number.
  .restore = =>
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

  -- Size changes apply to the next open: reopen the score, clamp the page and
  -- repaint. A failed open leaves the viewer in its retryable error state.
  .apply_sizes = =>
    Score_engine.set_sizes @note_scale / 100 * Settings.BASE_NOTE_SCALE, @text_scale / 100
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

  .change_size = (kind, delta) =>
    key = kind == "note" and Settings.NOTE_KEY or Settings.TEXT_KEY
    current = kind == "note" and @note_scale or @text_scale
    lo, hi = Settings.bounds key
    value = max lo, min hi, current + delta
    return true if value == current
    if kind == "note"
      @note_scale = value
    else
      @text_scale = value
    Settings.save key, value
    @apply_sizes!
    @show_size_dialog!
    true

  .reset_sizes = =>
    @note_scale = Settings.DEFAULT
    @text_scale = Settings.DEFAULT
    Settings.save Settings.NOTE_KEY, Settings.DEFAULT
    Settings.save Settings.TEXT_KEY, Settings.DEFAULT
    @apply_sizes!
    @show_size_dialog!
    true

  -- Recreated on every change so its title shows the current percentages.
  .show_size_dialog = =>
    if @size_dialog
      UIManager\close @size_dialog
      @size_dialog = nil
    @size_dialog = ButtonDialog\new
      -- The viewer is a full-screen modal window: a non-modal dialog would be
      -- stacked below it, never painted and never reached by a tap.
      modal: true
      title: "#{_("Note size")}: #{@note_scale} %  ·  #{_("Text size")}: #{@text_scale} %"
      buttons: {
        {
          {text: _("Notes −"), callback: -> @change_size "note", -Settings.STEP}
          {text: _("Notes +"), callback: -> @change_size "note", Settings.STEP}
        }
        {
          {text: _("Text −"), callback: -> @change_size "text", -Settings.STEP}
          {text: _("Text +"), callback: -> @change_size "text", Settings.STEP}
        }
        {
          {text: _("Reset"), callback: -> @reset_sizes!}
        }
      }
    UIManager\show @size_dialog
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
    text = "#{@page + 1} / #{@pages}"
    face = Font\getFace "smallinfofont"
    width = math.floor (RenderText\sizeUtf8Text 0, @w, face, text, true).x
    left = x + ICON_MARGIN
    top = y + @h - face.size - ICON_MARGIN
    target\paintRect left - 5, top - 3, width + 10, face.size + 8, Blitbuffer.COLOR_WHITE
    RenderText\renderUtf8Text target, left, top + face.size, face, text,
      true, false, Blitbuffer.COLOR_BLACK
    icon = @get_settings_icon!
    dimen = @icon_dimen!
    icon\paintTo target, x + dimen.x, y + dimen.y

  .in_icon_zone = (px, py) =>
    dimen = @icon_dimen!
    half = dimen.w * ICON_TAP_FACTOR / 2
    cx = dimen.x + dimen.w / 2
    cy = dimen.y + dimen.h / 2
    math.abs(px - cx) <= half and math.abs(py - cy) <= half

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
    @draw_indicator target, x, y if @pages > 0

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

  .onClose = =>
    UIManager\close @
    true

  .onCloseWidget = =>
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
    if @pages > 0 and @in_icon_zone px, py
      @show_size_dialog!
      return true
    return @onClose! if py < TOP_STRIP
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

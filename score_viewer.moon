-- Full-screen scoretk viewer: one engraved page at a time in a single BB8.
--
-- No SVG, no PNG, no page cache: the engraving subprocess writes straight
-- into the reusable blitbuffer, which is blitted to the screen by paintTo.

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
    @error = nil
    @suspended = false
    @needs_restore = false
    @restore_task = nil
    @buffer = Blitbuffer.new @w, @h, Blitbuffer.TYPE_BB8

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

  -- The buffer is reused: each page reply is read straight into bb.data.
  .render_current = =>
    return if @suspended
    ok, msg = Score_engine.page @page, @buffer, @w, @h
    if ok
      @needs_restore = false
    else
      @needs_restore = true
      @show_restore_error msg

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

  .paintTo = (target, x=0, y=0) =>
    if @error
      @draw_error target, x, y
      return
    return unless @buffer
    target\blitFrom @buffer, x, y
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
      when "left" then @turn 1
      when "right" then @turn(-1)
    true

  .onHold = =>
    @show_size_dialog!
    true

  .onScoreClose = => @onClose!
  .onScorePrev = => @turn(-1)
  .onScoreNext = => @turn 1

return Viewer

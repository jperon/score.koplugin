-- Full-screen scoretk viewer: one engraved page at a time in a single BB8.
--
-- No SVG, no PNG, no page cache: st_render_page writes straight into the
-- reusable blitbuffer, which is blitted to the screen by paintTo. Opening a
-- document and rendering a page are the only expensive operations.

ffi = require "ffi"
Blitbuffer = require "ffi/blitbuffer"
Device = require "device"
Font = require "ui/font"
Geom = require "ui/geometry"
GestureRange = require "ui/gesturerange"
InputContainer = require "ui/widget/container/inputcontainer"
RenderText = require "ui/rendertext"
UIManager = require "ui/uimanager"
Score_ffi = require "score_ffi"
_ = require "gettext"

Screen = Device.screen

import max from math

FULL_EVERY = 6       -- one flashing refresh every six page turns
TOP_STRIP = 60       -- tap there to close

Viewer = with InputContainer\extend
  name: "score_viewer"
  modal: true
  covers_fullscreen: true

  .init = =>
    @w = Screen\getWidth!
    @h = Screen\getHeight!
    @dimen = Geom\new x: 0, y: 0, w: @w, h: @h
    @page = 0
    @turns = 0
    @pages = 0
    @error = nil
    @doc = nil
    @buffer = Blitbuffer.new @w, @h, Blitbuffer.TYPE_BB8

    @doc, @error = Score_ffi.open @path, @w, @h
    if @doc
      @pages = max 0, Score_ffi.page_count @doc
      @error = _("No page in this score") if @pages == 0
    if @error
      @doc = nil
    else
      @render_current!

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

  -- The buffer is reused: st_render_page clears it to white before drawing.
  .render_current = =>
    return unless @doc
    ok, msg = Score_ffi.render @doc, @page, ffi.cast("uint8_t*", @buffer.data),
      @w, @h, @buffer.stride
    @error = msg unless ok

  .turn = (delta) =>
    return false unless @doc and @pages > 0
    wanted = @page + delta
    return false if wanted < 0 or wanted >= @pages
    @page = wanted
    @render_current!
    @turns = @turns + 1
    mode = if @turns % FULL_EVERY == 0 then "full" else @refresh_mode
    UIManager\setDirty @, mode
    true

  .draw_indicator = (target, x, y) =>
    text = "#{_("page")} #{@page + 1} / #{@pages}"
    face = Font\getFace "smallinfofont"
    width = math.floor (RenderText\sizeUtf8Text 0, @w, face, text, true).x
    left = x + @w - width - 14
    top = y + @h - face.size - 14
    target\paintRect left - 5, top - 3, width + 10, face.size + 8, Blitbuffer.COLOR_WHITE
    RenderText\renderUtf8Text target, left, top + face.size, face, text,
      true, false, Blitbuffer.COLOR_BLACK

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

  .onClose = =>
    UIManager\close @
    true

  .onCloseWidget = =>
    @ges_events = {}
    if @buffer
      @buffer\free!
      @buffer = nil
    Score_ffi.close @doc if @doc
    @doc = nil
    UIManager\setDirty nil, "full"
    collectgarbage!
    true

  .onTap = (_, g) =>
    pos = g.pos
    px = pos.x or pos[1]
    py = pos.y or pos[2]
    return @onClose! if py < TOP_STRIP
    return @turn(-1) if px < @w / 2
    @turn 1

  .onSwipe = (_, g) =>
    switch g.direction
      when "left" then @turn 1
      when "right" then @turn(-1)
    true

  .onScoreClose = => @onClose!
  .onScorePrev = => @turn(-1)
  .onScoreNext = => @turn 1

return Viewer

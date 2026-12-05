local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderText = require("ui/rendertext")
local TouchMenu = require("ui/widget/touchmenu")
local UIManager = require("ui/uimanager")
local Score_engine = require("score_engine")
local Settings = require("score_settings")
local _ = require("gettext")
local Screen = Device.screen
local max, min
do
  local _obj_0 = math
  max, min = _obj_0.max, _obj_0.min
end
local TOP_STRIP = 60
local ICON_SIZE = 32
local ICON_NAME = "appbar.settings"
local ICON_MARGIN = 14
local ICON_TAP_FACTOR = 1.5
local SCROLLBAR_WIDTH = 3
local SCROLLBAR_MIN_THUMB = 30
local BAR_HEIGHT = 3
local Viewer
do
  local _with_0 = InputContainer:extend({
    name = "score_viewer",
    covers_fullscreen = true
  })
  _with_0.init = function(self)
    self.original_rotation = Screen:getRotationMode()
    self.rotation_restored = false
    local saved_rotation = Settings.get_rotation()
    if saved_rotation and saved_rotation ~= self.original_rotation then
      Screen:setRotationMode(saved_rotation)
    end
    self:sync_screen()
    self.page = 0
    self.pages = 0
    self.page_h = 0
    self.wanted_offset = 0
    self.error = nil
    self.suspended = false
    self.needs_restore = false
    self.restore_task = nil
    self.buffer = nil
    self.top_menu = nil
    self.top_menu_container = nil
    self.last_top_tab = 1
    self.note_scale = Settings.get(Settings.NOTE_KEY)
    self.text_scale = Settings.get(Settings.TEXT_KEY)
    self.part_sizes = Settings.get_part_sizes(self.path)
    self.overlap = Settings.get_overlap()
    self.footer_visible = Settings.get_footer_visible()
    self.measure_first = nil
    self.measure_last = nil
    self.measure_total = nil
    self.measures_cache = { }
    self.parts = { }
    Score_engine.set_sizes(Settings.note_factor(), Settings.text_factor())
    Score_engine.set_part_sizes(self.part_sizes)
    Score_engine.set_overlap(self.overlap)
    local pages, err = Score_engine.open(self.path, self.w, self.h)
    if pages then
      self.pages = pages
      self.parts = Score_engine.parts() or { }
      self:render_current()
      if self.on_opened then
        self:on_opened()
      end
    else
      self.error = err or _("Cannot open this score")
    end
    self.refresh_mode = Device:hasKaleidoWfm() and "partial" or "ui"
    if Device:hasKeys() then
      self.key_events = {
        ScoreClose = {
          {
            Device.input.group.Back
          }
        },
        ScorePrev = {
          {
            Device.input.group.PgBack
          }
        },
        ScoreNext = {
          {
            Device.input.group.PgFwd
          }
        }
      }
    end
  end
  _with_0.sync_screen = function(self)
    self.open_w = Screen:getWidth()
    self.open_h = Screen:getHeight()
    self.w = self.open_w
    self.h = self.open_h
    self.dimen = Geom:new({
      x = 0,
      y = 0,
      w = self.w,
      h = self.h
    })
    if Device:isTouchDevice() then
      local range = Geom:new({
        x = 0,
        y = 0,
        w = self.w,
        h = self.h
      })
      self.ges_events = {
        Tap = {
          GestureRange:new({
            ges = "tap",
            range = range
          })
        },
        Swipe = {
          GestureRange:new({
            ges = "swipe",
            range = range
          })
        },
        Hold = {
          GestureRange:new({
            ges = "hold",
            range = range
          })
        }
      }
    end
  end
  _with_0.render_current = function(self)
    if self.suspended then
      return 
    end
    self.measure_first = nil
    self.measure_last = nil
    self.measure_total = nil
    self.measures_cache = { }
    local bb, page_h = Score_engine.page(self.page, self.w, self.h)
    if bb then
      if self.buffer then
        self.buffer:free()
      end
      self.buffer = bb
      self.page_h = page_h
      self.needs_restore = false
      return self:read_measures()
    else
      self.needs_restore = true
      return self:show_restore_error(page_h)
    end
  end
  _with_0.measure_at = function(self, n)
    local cached = self.measures_cache[n]
    if cached then
      return cached[1], cached[2], cached[3]
    end
    local first, last, total = Score_engine.measures(n)
    if first then
      self.measures_cache[n] = {
        first,
        last,
        total
      }
    end
    return first, last, total
  end
  _with_0.read_measures = function(self)
    local first, last, total = self:measure_at(self.page)
    if first then
      self.measure_first = first
      self.measure_last = last
      self.measure_total = total
    end
    return true
  end
  _with_0.go_to_ratio = function(self, ratio)
    if self.pages <= 0 or self.suspended or self.error or self.needs_restore then
      return false
    end
    local viewer = self
    local measure_fn
    measure_fn = function(n)
      return viewer:measure_at(n)
    end
    local page = Score_engine.page_for_ratio(ratio, self.pages, measure_fn)
    page = max(0, min(self.pages - 1, page))
    if page == self.page then
      return false
    end
    self.page = page
    self:render_current()
    UIManager:setDirty(self, self.refresh_mode)
    return true
  end
  _with_0.footer_height = function(self)
    local size = max(Screen:scaleBySize(ICON_SIZE), Font:getFace("smallinfofont").size)
    return size + ICON_MARGIN
  end
  _with_0.max_offset = function(self)
    if not (self.buffer and self.page_h and self.page_h > self.h) then
      return 0
    end
    return self.page_h - self.h + self:footer_height()
  end
  _with_0.offset = function(self)
    if not (self.buffer and self.page_h) then
      return 0
    end
    return min(self.wanted_offset, self:max_offset())
  end
  _with_0.scroll_by = function(self, delta)
    if not (self.buffer and self.page_h and self.page_h > self.h) then
      return false
    end
    self.wanted_offset = max(0, min(self:max_offset(), self.wanted_offset + delta))
    UIManager:setDirty(self, self.refresh_mode)
    return true
  end
  _with_0.scroll_step = function(self)
    return math.floor(self.h * 3 / 4)
  end
  _with_0.show_restore_error = function(self, msg)
    return UIManager:show(InfoMessage:new({
      text = tostring(_("Cannot restore score")) .. ": " .. tostring(msg),
      modal = true,
      timeout = 8
    }))
  end
  _with_0.restore = function(self)
    self:sync_screen()
    local pages, err = Score_engine.reopen(self.path, self.open_w, self.open_h)
    if not (pages) then
      self.needs_restore = true
      self:show_restore_error(err or _("Cannot restore score"))
      return false
    end
    self.needs_restore = false
    self.error = nil
    self.pages = pages
    self.page = min(self.page, pages - 1)
    self:render_current()
    UIManager:setDirty(self, "full")
    return true
  end
  _with_0.reopen = function(self)
    Score_engine.set_sizes(self.note_scale / 100 * Settings.BASE_NOTE_SCALE, self.text_scale / 100)
    Score_engine.set_part_sizes(self.part_sizes)
    Score_engine.set_overlap(self.overlap)
    local pages, err = Score_engine.open(self.path, self.open_w, self.open_h)
    if not (pages) then
      self.error = err or _("Cannot open this score")
      UIManager:setDirty(self, "full")
      return false
    end
    self.error = nil
    self.pages = pages
    self.page = min(self.page, pages - 1)
    self:render_current()
    UIManager:setDirty(self, "full")
    return true
  end
  _with_0.apply_sizes = function(self)
    return self:reopen()
  end
  _with_0.rotate_view = function(self)
    if self.suspended then
      return false
    end
    local mode = Settings.next_rotation(Screen:getRotationMode())
    if not (Settings.save_rotation(mode)) then
      return false
    end
    Screen:setRotationMode(mode)
    self:sync_screen()
    self:reopen()
    UIManager:setDirty(nil, "full")
    return true
  end
  _with_0.show_size_dialog = function(self)
    local viewer = self
    local on_apply
    on_apply = function(note, text)
      viewer.note_scale = note
      viewer.text_scale = text
      return viewer:apply_sizes()
    end
    local on_part_sizes
    on_part_sizes = function(sizes)
      viewer.part_sizes = sizes
      return viewer:apply_sizes()
    end
    local part_ctx = {
      path = self.path,
      parts = self.parts,
      on_sizes = on_part_sizes
    }
    local rotate_ctx = {
      on_rotate = function()
        return viewer:rotate_view()
      end
    }
    local overlap_ctx = {
      on_overlap = function(value)
        viewer.overlap = value
        return viewer:apply_sizes()
      end
    }
    self.size_dialog = Settings.show_dialog(on_apply, (function()
      self.size_dialog = nil
    end), part_ctx, rotate_ctx, overlap_ctx)
    return true
  end
  _with_0.main_menu_tab = function(self)
    local ui = self.parent_ui
    if not (ui and ui.menu) then
      return nil
    end
    local menu = ui.menu
    if not (menu.tab_item_table) then
      menu:setUpdateItemTable()
    end
    local _list_0 = menu.tab_item_table
    for _index_0 = 1, #_list_0 do
      local tab = _list_0[_index_0]
      if tab.id == "main" then
        return tab
      end
    end
    return nil
  end
  _with_0.show_top_menu = function(self)
    if self.top_menu then
      return true
    end
    local viewer = self
    local tab_item_table = {
      {
        icon = "appbar.settings",
        text = _("Score"),
        {
          text = _("Note and text size…"),
          callback = function()
            return viewer:show_size_dialog()
          end
        },
        {
          text = _("Show/hide position bar"),
          callback = function()
            return viewer:toggle_footer()
          end
        }
      },
      {
        icon = "appbar.filebrowser",
        text = _("File manager"),
        remember = false,
        callback = function()
          return viewer:on_file_browser()
        end
      }
    }
    local main_tab = self:main_menu_tab()
    if main_tab then
      table.insert(tab_item_table, main_tab)
    end
    local container = CenterContainer:new({
      covers_header = true,
      ignore = "height",
      dimen = Screen:getSize()
    })
    local menu = TouchMenu:new({
      width = Screen:getWidth(),
      last_index = self.last_top_tab,
      tab_item_table = tab_item_table,
      show_parent = container
    })
    menu.close_callback = function()
      return viewer:close_top_menu()
    end
    container[1] = menu
    self.top_menu = menu
    self.top_menu_container = container
    UIManager:show(container)
    return true
  end
  _with_0.close_top_menu = function(self)
    if not (self.top_menu) then
      return false
    end
    local menu = self.top_menu
    local container = self.top_menu_container
    if menu.last_index then
      self.last_top_tab = menu.last_index
    end
    self.top_menu = nil
    self.top_menu_container = nil
    if container then
      UIManager:close(container)
    end
    UIManager:setDirty(self, "full")
    return true
  end
  _with_0.on_file_browser = function(self)
    self:close_top_menu()
    self:onClose()
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showFileManager(self.path)
    return true
  end
  _with_0.turn = function(self, delta)
    if self.suspended or self.error or self.needs_restore or self.pages <= 0 then
      return false
    end
    local wanted = self.page + delta
    if wanted < 0 or wanted >= self.pages then
      return false
    end
    self.page = wanted
    self:render_current()
    UIManager:setDirty(self, self.refresh_mode)
    return true
  end
  _with_0.get_settings_icon = function(self)
    if not (self.settings_icon) then
      self.settings_icon = IconWidget:new({
        icon = ICON_NAME,
        width = Screen:scaleBySize(ICON_SIZE),
        height = Screen:scaleBySize(ICON_SIZE)
      })
    end
    return self.settings_icon
  end
  _with_0.icon_dimen = function(self)
    local size = Screen:scaleBySize(ICON_SIZE)
    return Geom:new({
      x = self.w - size - ICON_MARGIN,
      y = self.h - size - ICON_MARGIN,
      w = size,
      h = size
    })
  end
  _with_0.indicator_text = function(self)
    if self.measure_first and self.measure_total then
      return tostring(self.measure_first) .. " / " .. tostring(self.measure_total)
    else
      return tostring(self.page + 1) .. " / " .. tostring(self.pages)
    end
  end
  _with_0.bar_dimen = function(self, x, y)
    if x == nil then
      x = 0
    end
    if y == nil then
      y = 0
    end
    local face = Font:getFace("smallinfofont")
    local width = math.floor((RenderText:sizeUtf8Text(0, self.w, face, self:indicator_text(), true)).x)
    local icon = self:icon_dimen()
    local left = math.floor(x + width + 2 * ICON_MARGIN + 5)
    local right = math.floor(x + icon.x - ICON_MARGIN)
    local bar_w = right - left
    if bar_w < 8 then
      return nil
    end
    local bar_h = max(2, Screen:scaleBySize(BAR_HEIGHT))
    return Geom:new({
      x = left,
      y = math.floor(y + icon.y + icon.h / 2 - bar_h / 2),
      w = bar_w,
      h = bar_h
    })
  end
  _with_0.draw_indicator = function(self, target, x, y)
    local face = Font:getFace("smallinfofont")
    local text = self:indicator_text()
    local width = math.floor((RenderText:sizeUtf8Text(0, self.w, face, text, true)).x)
    local left = x + ICON_MARGIN
    local top = y + self.h - face.size - ICON_MARGIN
    target:paintRect(left - 5, top - 3, width + 10, face.size + 8, Blitbuffer.COLOR_WHITE)
    RenderText:renderUtf8Text(target, left, top + face.size, face, text, true, false, Blitbuffer.COLOR_BLACK)
    local icon = self:get_settings_icon()
    local dimen = self:icon_dimen()
    icon:paintTo(target, x + dimen.x, y + dimen.y)
    local rect = self:bar_dimen(x, y)
    if not (rect) then
      return 
    end
    local fraction = 0
    if self.measure_last and self.measure_total then
      fraction = self.measure_last / self.measure_total
    elseif self.pages > 0 then
      fraction = (self.page + 1) / self.pages
    end
    return self:draw_progress(target, rect, (max(0, min(1, fraction))))
  end
  _with_0.draw_progress = function(self, target, rect, fraction)
    target:paintRect(rect.x, rect.y, rect.w, rect.h, Blitbuffer.COLOR_BLACK)
    target:paintRect(rect.x + 1, rect.y + 1, rect.w - 2, rect.h - 2, Blitbuffer.COLOR_WHITE)
    local fill_w = math.floor((rect.w - 2) * fraction)
    if fill_w > 0 then
      return target:paintRect(rect.x + 1, rect.y + 1, fill_w, rect.h - 2, Blitbuffer.COLOR_DARK_GRAY)
    end
  end
  _with_0.in_icon_zone = function(self, px, py)
    local dimen = self:icon_dimen()
    local half = dimen.w * ICON_TAP_FACTOR / 2
    local cx = dimen.x + dimen.w / 2
    local cy = dimen.y + dimen.h / 2
    return math.abs(px - cx) <= half and math.abs(py - cy) <= half
  end
  _with_0.in_footer_zone = function(self, px, py)
    return py >= self.h - self:footer_height()
  end
  _with_0.toggle_footer = function(self)
    self.footer_visible = Settings.save_footer_visible((not self.footer_visible))
    local band = Geom:new({
      x = 0,
      y = self.h - self:footer_height(),
      w = self.w,
      h = self:footer_height()
    })
    UIManager:setDirty(self, "ui", band)
    return true
  end
  _with_0.draw_error = function(self, target, x, y)
    local text = tostring(self.error):sub(1, 120)
    local face = Font:getFace("smallinfofont")
    target:paintRect(x + 10, y + 40, self.w - 20, 90, Blitbuffer.COLOR_WHITE)
    return RenderText:renderUtf8Text(target, x + 20, y + 90, face, text, true, false, Blitbuffer.COLOR_BLACK)
  end
  _with_0.draw_scrollbar = function(self, target, x, y)
    if not (self.buffer and self.page_h and self.page_h > self.h) then
      return 
    end
    local width = max(2, Screen:scaleBySize(SCROLLBAR_WIDTH))
    local total = self.page_h + self:footer_height()
    local thumb_h = min(self.h, max(Screen:scaleBySize(SCROLLBAR_MIN_THUMB), math.floor(self.h * self.h / total)))
    local max_offset = self:max_offset()
    local top = max_offset > 0 and math.floor((self.h - thumb_h) * self:offset() / max_offset) or 0
    local left = x + self.w - width
    target:paintRect(left, y, width, self.h, Blitbuffer.COLOR_WHITE)
    return target:paintRect(left, y + top, width, thumb_h, Blitbuffer.COLOR_BLACK)
  end
  _with_0.paintTo = function(self, target, x, y)
    if x == nil then
      x = 0
    end
    if y == nil then
      y = 0
    end
    if self.error then
      self:draw_error(target, x, y)
      return 
    end
    if not (self.buffer) then
      return 
    end
    local offset = self:offset()
    local visible_h = min(self.h, max(0, self.page_h - offset))
    if visible_h > 0 then
      target:blitFrom(self.buffer, x, y, 0, offset, self.w, visible_h)
    end
    if visible_h < self.h then
      target:paintRect(x, y + visible_h, self.w, self.h - visible_h, Blitbuffer.COLOR_WHITE)
    end
    self:draw_scrollbar(target, x, y)
    if self.pages > 0 and self.footer_visible then
      return self:draw_indicator(target, x, y)
    end
  end
  _with_0.onShow = function(self)
    UIManager:setDirty(self, "full")
    return true
  end
  _with_0.onSuspend = function(self)
    if self.restore_task then
      UIManager:unschedule(self.restore_task)
      self.restore_task = nil
    end
    self.suspended = true
    Score_engine.close()
    return true
  end
  _with_0.onResume = function(self)
    if not (self.suspended) then
      return true
    end
    self.suspended = false
    self.restore_task = function()
      if not (self.buffer) then
        return 
      end
      self.restore_task = nil
      return self:restore()
    end
    UIManager:scheduleIn(0.1, self.restore_task)
    return true
  end
  _with_0.onExit = function(self)
    Score_engine.close()
    return true
  end
  _with_0.onShowingReader = function(self)
    if self.top_menu then
      self:close_top_menu()
    end
    return self:onClose()
  end
  _with_0.onShowingScore = function(self)
    return self:onShowingReader()
  end
  _with_0.restore_rotation = function(self)
    if not (self.original_rotation) then
      return false
    end
    if self.rotation_restored then
      return false
    end
    if Screen:getRotationMode() == self.original_rotation then
      return false
    end
    self.rotation_restored = true
    Screen:setRotationMode(self.original_rotation)
    return UIManager:setDirty(nil, "full")
  end
  _with_0.onClose = function(self)
    self:restore_rotation()
    UIManager:close(self)
    return true
  end
  _with_0.onCloseWidget = function(self)
    self:restore_rotation()
    self.ges_events = { }
    if self.restore_task then
      UIManager:unschedule(self.restore_task)
      self.restore_task = nil
    end
    if self.top_menu then
      self:close_top_menu()
    end
    if self.size_dialog then
      UIManager:close(self.size_dialog)
      self.size_dialog = nil
    end
    self.suspended = false
    self.needs_restore = false
    if self.buffer then
      self.buffer:free()
      self.buffer = nil
    end
    if self.settings_icon then
      self.settings_icon:free()
      self.settings_icon = nil
    end
    Score_engine.close()
    UIManager:setDirty(nil, "full")
    collectgarbage()
    return true
  end
  _with_0.onTap = function(self, _, g)
    if self.needs_restore or self.error then
      return self:restore()
    end
    local pos = g.pos
    local px = pos.x or pos[1]
    local py = pos.y or pos[2]
    if self.footer_visible and self.pages > 0 and self:in_icon_zone(px, py) then
      self:show_size_dialog()
      return true
    end
    if py < TOP_STRIP then
      self:show_top_menu()
      return true
    end
    if self:in_footer_zone(px, py) then
      if not (self.footer_visible) then
        return self:toggle_footer()
      end
      local rect = self:bar_dimen()
      local ratio = 0
      if rect and rect.w > 0 then
        ratio = (px - rect.x) / rect.w
      end
      self:go_to_ratio(max(0, min(1, ratio)))
      return true
    end
    if px < self.w / 2 then
      return self:turn(-1)
    end
    return self:turn(1)
  end
  _with_0.onSwipe = function(self, _, g)
    local _exp_0 = g.direction
    if "west" == _exp_0 then
      self:turn(1)
    elseif "east" == _exp_0 then
      self:turn(-1)
    elseif "north" == _exp_0 then
      self:scroll_by(self:scroll_step())
    elseif "south" == _exp_0 then
      self:scroll_by(-self:scroll_step())
    end
    return true
  end
  _with_0.onHold = function(self, _, g)
    if g and g.pos then
      local pos = g.pos
      local px = pos.x or pos[1]
      local py = pos.y or pos[2]
      if self.footer_visible and self:in_footer_zone(px, py) then
        return self:toggle_footer()
      end
    end
    self:show_size_dialog()
    return true
  end
  _with_0.onScoreClose = function(self)
    return self:onClose()
  end
  _with_0.onScorePrev = function(self)
    return self:turn(-1)
  end
  _with_0.onScoreNext = function(self)
    return self:turn(1)
  end
  Viewer = _with_0
end
return Viewer

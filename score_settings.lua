local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FocusManager = require("ui/widget/focusmanager")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local Menu = require("ui/widget/menu")
local MovableContainer = require("ui/widget/container/movablecontainer")
local NumberPickerWidget = require("ui/widget/numberpickerwidget")
local Size = require("ui/size")
local SpinWidget = require("ui/widget/spinwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")
local Screen = Device.screen
local NOTE_KEY = "score_note_scale"
local TEXT_KEY = "score_text_scale"
local PARTS_KEY = "score_part_sizes"
local ROTATION_KEY = "score_rotation"
local OVERLAP_KEY = "score_overlap"
local FOOTER_KEY = "score_footer_visible"
local BASE_NOTE_SCALE = 0.7
local MIN_NOTE = 10
local MAX_NOTE = 400
local MIN_TEXT = 10
local MAX_TEXT = 300
local STEP = 10
local PART_MIN = 10
local PART_MAX = 300
local PART_STEP = 10
local DEFAULT = 100
local OVERLAP_MIN = 0
local OVERLAP_MAX = 4
local OVERLAP_STEP = 1
local OVERLAP_DEFAULT = 0
local ROTATION_MODES = {
  Screen.DEVICE_ROTATED_UPRIGHT,
  Screen.DEVICE_ROTATED_CLOCKWISE,
  Screen.DEVICE_ROTATED_UPSIDE_DOWN,
  Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
}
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
local clamp_part
clamp_part = function(value)
  value = tonumber(value)
  if not (value) then
    return DEFAULT
  end
  return math.max(PART_MIN, math.min(PART_MAX, math.floor(value)))
end
local clamp_overlap
clamp_overlap = function(value)
  value = tonumber(value)
  if not (value) then
    return OVERLAP_DEFAULT
  end
  return math.max(OVERLAP_MIN, math.min(OVERLAP_MAX, math.floor(value)))
end
local read_all
read_all = function()
  local all = G_reader_settings:readSetting(PARTS_KEY)
  if type(all) == "table" then
    return all
  else
    return { }
  end
end
local get_rotation
get_rotation = function()
  local mode = G_reader_settings:readSetting(ROTATION_KEY)
  for _index_0 = 1, #ROTATION_MODES do
    local candidate = ROTATION_MODES[_index_0]
    if candidate == mode then
      return candidate
    end
  end
end
local next_rotation
next_rotation = function(mode)
  for i, candidate in ipairs(ROTATION_MODES) do
    if candidate == mode then
      return ROTATION_MODES[i % #ROTATION_MODES + 1]
    end
  end
  return ROTATION_MODES[1]
end
local save_rotation
save_rotation = function(mode)
  G_reader_settings:saveSetting(ROTATION_KEY, mode)
  G_reader_settings:flush()
  return mode
end
local get_overlap
get_overlap = function()
  return clamp_overlap(G_reader_settings:readSetting(OVERLAP_KEY))
end
local save_overlap
save_overlap = function(value)
  value = clamp_overlap(value)
  G_reader_settings:saveSetting(OVERLAP_KEY, value)
  G_reader_settings:flush()
  return value
end
local get_footer_visible
get_footer_visible = function()
  return G_reader_settings:readSetting(FOOTER_KEY) ~= false
end
local save_footer_visible
save_footer_visible = function(visible)
  local value = visible ~= false
  G_reader_settings:saveSetting(FOOTER_KEY, value)
  G_reader_settings:flush()
  return value
end
local SettingsDialog, M
do
  local _with_0 = FocusManager:extend({
    modal = true
  })
  _with_0.init = function(self)
    self.title_face = Font:getFace("x_smalltfont")
    if Device:hasKeys() then
      self.key_events.Close = {
        {
          Device.input.group.Back
        }
      }
    end
    return self:build()
  end
  _with_0.build = function(self, left_value, right_value)
    self.screen_width = Screen:getWidth()
    self.screen_height = Screen:getHeight()
    self.width = math.floor(math.min(self.screen_width, self.screen_height) * 0.8)
    local prev_offset, prev_alpha = nil, nil
    if self.movable then
      prev_offset = self.movable:getMovedOffset()
      prev_alpha = self.movable.alpha
    end
    self.layout = { }
    local left = NumberPickerWidget:new({
      show_parent = self,
      value = left_value or self.left_value,
      value_min = self.left_min,
      value_max = self.left_max,
      value_step = self.left_step,
      value_hold_step = self.left_hold_step,
      precision = "%1d",
      unit = self.unit
    })
    local right = NumberPickerWidget:new({
      show_parent = self,
      value = right_value or self.right_value,
      value_min = self.right_min,
      value_max = self.right_max,
      value_step = self.right_step,
      value_hold_step = self.right_hold_step,
      precision = "%1d",
      unit = self.unit
    })
    self.left_widget = left
    self.right_widget = right
    left.picker_updated_callback = function(value)
      return self:build(value, right:getValue())
    end
    right.picker_updated_callback = function(value)
      return self:build(left:getValue(), value)
    end
    self:mergeLayoutInHorizontal(left)
    self:mergeLayoutInHorizontal(right)
    local labels_width = math.floor(0.95 * self.width / 2)
    local left_group = VerticalGroup:new({
      align = "center",
      TextWidget:new({
        text = self.left_text,
        face = self.title_face,
        max_width = labels_width
      }),
      left
    })
    local right_group = VerticalGroup:new({
      align = "center",
      TextWidget:new({
        text = self.right_text,
        face = self.title_face,
        max_width = labels_width
      }),
      right
    })
    local pickers = HorizontalGroup:new({
      align = "center",
      CenterContainer:new({
        dimen = Geom:new({
          w = self.width / 2,
          h = left_group:getSize().h
        }),
        left_group
      }),
      CenterContainer:new({
        dimen = Geom:new({
          w = self.width / 2,
          h = right_group:getSize().h
        }),
        right_group
      })
    })
    local buttons = { }
    if self.left_default and self.right_default then
      table.insert(buttons, {
        {
          text = self.default_text or _("Reset"),
          callback = function()
            return self:reset_values()
          end
        }
      })
    end
    if self.part_ctx and self.part_ctx.parts and #self.part_ctx.parts > 0 then
      table.insert(buttons, {
        {
          text = _("Part sizes…"),
          callback = function()
            return M.show_parts_dialog(self.part_ctx)
          end
        }
      })
    end
    if self.on_rotate then
      table.insert(buttons, {
        {
          text = _("Rotate 90°"),
          callback = function()
            return self:rotate()
          end
        }
      })
    end
    table.insert(buttons, {
      {
        text = string.format(_("Overlap: %d"), self.overlap_value or OVERLAP_DEFAULT),
        callback = function()
          return self:show_overlap()
        end
      }
    })
    table.insert(buttons, {
      {
        text = self.cancel_text,
        callback = function()
          return self:onClose()
        end
      },
      {
        text = self.ok_text,
        callback = function()
          return self:apply()
        end
      }
    })
    local button_table = ButtonTable:new({
      width = self.width - 2 * Size.padding.default,
      buttons = buttons,
      zero_sep = true,
      show_parent = self
    })
    self.button_table = button_table
    self:mergeLayoutInVertical(button_table)
    local title_bar = TitleBar:new({
      width = self.width,
      align = "left",
      with_bottom_line = true,
      title = self.title_text,
      title_shrink_font_to_fit = true,
      show_parent = self
    })
    local widget_frame = FrameContainer:new({
      radius = Size.radius.window,
      padding = 0,
      margin = 0,
      background = Blitbuffer.COLOR_WHITE,
      VerticalGroup:new({
        align = "left",
        title_bar,
        CenterContainer:new({
          dimen = Geom:new({
            w = self.width,
            h = pickers:getSize().h + 4 * Size.padding.large
          }),
          pickers
        }),
        CenterContainer:new({
          dimen = Geom:new({
            w = self.width,
            h = button_table:getSize().h
          }),
          button_table
        })
      })
    })
    self.widget_frame = widget_frame
    self.movable = MovableContainer:new({
      alpha = prev_alpha,
      widget_frame
    })
    if prev_offset then
      self.movable:setMovedOffset(prev_offset)
    end
    self[1] = WidgetContainer:new({
      align = "center",
      dimen = Geom:new({
        x = 0,
        y = 0,
        w = self.screen_width,
        h = self.screen_height
      }),
      self.movable
    })
    if Device:isTouchDevice() then
      self.ges_events.TapClose = {
        GestureRange:new({
          ges = "tap",
          range = Geom:new({
            x = 0,
            y = 0,
            w = self.screen_width,
            h = self.screen_height
          })
        })
      }
    end
    self:refocusWidget()
    return UIManager:setDirty(self, function()
      return "ui", widget_frame.dimen
    end)
  end
  _with_0.onTapClose = function(self, _, ges)
    if ges.pos:notIntersectWith(self.widget_frame.dimen) then
      self:onClose()
    end
    return true
  end
  _with_0.hasMoved = function(self)
    local offset = self.movable:getMovedOffset()
    return offset.x ~= 0 or offset.y ~= 0
  end
  _with_0.onCloseWidget = function(self)
    if self.overlap_dialog then
      UIManager:close(self.overlap_dialog)
      self.overlap_dialog = nil
    end
    return UIManager:setDirty(nil, function()
      return "ui", self.widget_frame.dimen
    end)
  end
  _with_0.onShow = function(self)
    UIManager:setDirty(self, function()
      return "ui", self.widget_frame.dimen
    end)
    return true
  end
  _with_0.onClose = function(self)
    UIManager:close(self)
    if self.close_callback then
      self:close_callback()
    end
    return true
  end
  _with_0.apply = function(self)
    self.left_value = self.left_widget:getValue()
    self.right_value = self.right_widget:getValue()
    local cb = self.callback
    if cb then
      cb(self.left_value, self.right_value)
    end
    return self:build(self.left_value, self.right_value)
  end
  _with_0.reset_values = function(self)
    return self:build(self.left_default, self.right_default)
  end
  _with_0.rotate = function(self)
    self:on_rotate()
    return self:build(self.left_widget:getValue(), self.right_widget:getValue())
  end
  _with_0.show_overlap = function(self)
    local settings = self
    local dialog = SpinWidget:new({
      modal = true,
      title_text = _("Overlapping systems"),
      value = self.overlap_value or OVERLAP_DEFAULT,
      value_min = OVERLAP_MIN,
      value_max = OVERLAP_MAX,
      value_step = OVERLAP_STEP,
      value_hold_step = OVERLAP_STEP,
      default_value = OVERLAP_DEFAULT,
      ok_text = _("Apply"),
      cancel_text = _("Close"),
      ok_always_enabled = true,
      callback = function(spin)
        settings.overlap_value = M.save_overlap(spin.value)
        local cb = settings.on_overlap
        if cb then
          cb(settings.overlap_value)
        end
        return settings:build(settings.left_widget:getValue(), settings.right_widget:getValue())
      end,
      close_callback = function()
        self.overlap_dialog = nil
      end
    })
    self.overlap_dialog = dialog
    UIManager:show(dialog)
    return dialog
  end
  SettingsDialog = _with_0
end
M = {
  NOTE_KEY = NOTE_KEY,
  TEXT_KEY = TEXT_KEY,
  PARTS_KEY = PARTS_KEY,
  ROTATION_KEY = ROTATION_KEY,
  OVERLAP_KEY = OVERLAP_KEY,
  FOOTER_KEY = FOOTER_KEY,
  BASE_NOTE_SCALE = BASE_NOTE_SCALE,
  STEP = STEP,
  DEFAULT = DEFAULT,
  MIN_NOTE = MIN_NOTE,
  MAX_NOTE = MAX_NOTE,
  MIN_TEXT = MIN_TEXT,
  MAX_TEXT = MAX_TEXT,
  PART_MIN = PART_MIN,
  PART_MAX = PART_MAX,
  PART_STEP = PART_STEP,
  OVERLAP_MIN = OVERLAP_MIN,
  OVERLAP_MAX = OVERLAP_MAX,
  OVERLAP_STEP = OVERLAP_STEP,
  OVERLAP_DEFAULT = OVERLAP_DEFAULT,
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
  get_rotation = get_rotation,
  next_rotation = next_rotation,
  save_rotation = save_rotation,
  get_overlap = get_overlap,
  save_overlap = save_overlap,
  get_footer_visible = get_footer_visible,
  save_footer_visible = save_footer_visible,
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
  get_part_sizes = function(path)
    local sizes = { }
    if not (path) then
      return sizes
    end
    local saved = read_all()[path]
    if not (type(saved) == "table") then
      return sizes
    end
    for index, percent in pairs(saved) do
      local _continue_0 = false
      repeat
        local number = tonumber(index)
        if not (number) then
          _continue_0 = true
          break
        end
        sizes[number] = clamp_part(percent)
        _continue_0 = true
      until true
      if not _continue_0 then
        break
      end
    end
    return sizes
  end,
  save_part_size = function(path, index, percent)
    if not (path and tonumber(index)) then
      return 
    end
    percent = clamp_part(percent)
    local all = read_all()
    local sizes = all[path]
    if not (type(sizes) == "table") then
      sizes = { }
    end
    if percent == DEFAULT then
      sizes[tostring(index)] = nil
    else
      sizes[tostring(index)] = percent
    end
    if next(sizes) then
      all[path] = sizes
    else
      all[path] = nil
    end
    G_reader_settings:saveSetting(PARTS_KEY, all)
    return percent
  end,
  show_part_dialog = function(ctx, part, on_done)
    local sizes = M.get_part_sizes(ctx.path)
    local dialog = SpinWidget:new({
      modal = true,
      title_text = part.name,
      value = sizes[part.index] or DEFAULT,
      value_min = PART_MIN,
      value_max = PART_MAX,
      value_step = PART_STEP,
      value_hold_step = PART_STEP,
      default_value = DEFAULT,
      unit = "%",
      ok_text = _("Apply"),
      cancel_text = _("Close"),
      ok_always_enabled = true,
      callback = function(spin)
        M.save_part_size(ctx.path, part.index, spin.value)
        if ctx.on_sizes then
          return ctx.on_sizes(M.get_part_sizes(ctx.path))
        end
      end,
      close_callback = function()
        if on_done then
          return on_done()
        end
      end
    })
    UIManager:show(dialog)
    return dialog
  end,
  show_parts_dialog = function(ctx)
    local parts = ctx.parts or { }
    local menu = nil
    local build_items
    build_items = function()
      local sizes = M.get_part_sizes(ctx.path)
      local items = { }
      for _index_0 = 1, #parts do
        local part = parts[_index_0]
        local percent = sizes[part.index] or DEFAULT
        table.insert(items, {
          text = tostring(part.name) .. " — " .. tostring(percent) .. " %",
          callback = function()
            UIManager:close(menu)
            return M.show_part_dialog(ctx, part, function()
              return M.show_parts_dialog(ctx)
            end)
          end
        })
      end
      table.insert(items, {
        text = _("Reset all"),
        callback = function()
          for _index_0 = 1, #parts do
            local part = parts[_index_0]
            M.save_part_size(ctx.path, part.index, DEFAULT)
          end
          if ctx.on_sizes then
            ctx.on_sizes(M.get_part_sizes(ctx.path))
          end
          UIManager:close(menu)
          return M.show_parts_dialog(ctx)
        end
      })
      return items
    end
    menu = Menu:new({
      modal = true,
      title = _("Part sizes"),
      item_table = build_items()
    })
    UIManager:show(menu)
    return menu
  end,
  show_dialog = function(on_apply, on_close, part_ctx, rotate_ctx, overlap_ctx)
    local opts = {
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
      cancel_text = _("Close"),
      ok_text = _("Apply"),
      close_callback = on_close,
      part_ctx = part_ctx,
      on_rotate = rotate_ctx and rotate_ctx.on_rotate,
      overlap_value = M.get_overlap(),
      on_overlap = overlap_ctx and overlap_ctx.on_overlap,
      callback = function(note, text)
        note = M.save(NOTE_KEY, note)
        text = M.save(TEXT_KEY, text)
        if on_apply then
          return on_apply(note, text)
        end
      end
    }
    local dialog = SettingsDialog:new(opts)
    UIManager:show(dialog)
    return dialog
  end
}
return M

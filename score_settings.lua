local DoubleSpinWidget = require("ui/widget/doublespinwidget")
local Menu = require("ui/widget/menu")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local NOTE_KEY = "score_note_scale"
local TEXT_KEY = "score_text_scale"
local PARTS_KEY = "score_part_sizes"
local BASE_NOTE_SCALE = 0.7
local MIN_NOTE = 10
local MAX_NOTE = 400
local MIN_TEXT = 10
local MAX_TEXT = 300
local PART_MIN = 10
local PART_MAX = 300
local PART_STEP = 10
local DEFAULT = 100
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
local read_all
read_all = function()
  local all = G_reader_settings:readSetting(PARTS_KEY)
  if type(all) == "table" then
    return all
  else
    return { }
  end
end
local M
M = {
  NOTE_KEY = NOTE_KEY,
  TEXT_KEY = TEXT_KEY,
  PARTS_KEY = PARTS_KEY,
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
      default_text = _("Reset"),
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
  show_dialog = function(on_apply, on_close, part_ctx)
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
      ok_text = _("Apply"),
      cancel_text = _("Close"),
      ok_always_enabled = true,
      keep_shown_on_apply = true,
      callback = function(note, text)
        note = M.save(NOTE_KEY, note)
        text = M.save(TEXT_KEY, text)
        if on_apply then
          return on_apply(note, text)
        end
      end,
      close_callback = on_close
    }
    if part_ctx and part_ctx.parts and #part_ctx.parts > 0 then
      opts.extra_text = _("Part sizes…")
      opts.extra_callback = function()
        return M.show_parts_dialog(part_ctx)
      end
    end
    local dialog = DoubleSpinWidget:new(opts)
    UIManager:show(dialog)
    return dialog
  end
}
return M

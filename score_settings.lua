local Device = require("device")
local Menu = require("ui/widget/menu")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local T = require("gettext")
local Screen = Device.screen
local NOTE_KEY = "score_note_scale"
local TEXT_KEY = "score_text_scale"
local PARTS_KEY = "score_part_sizes"
local LY_SCORE_KEY = "score_ly_scores"
local ROTATION_KEY = "score_rotation"
local OVERLAP_KEY = "score_overlap"
local FOOTER_KEY = "score_footer_visible"
local HIDE_EMPTY_KEY = "score_hide_empty"
local SYLLABIC_BEAMS_KEY = "score_syllabic_beams"
local TRANSPOSE_KEY = "score_transpose"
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
local TRANSPOSE_MIN = -12
local TRANSPOSE_MAX = 12
local TRANSPOSE_STEP = 1
local TRANSPOSE_DEFAULT = 0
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
local clamp_transpose
clamp_transpose = function(value)
  value = tonumber(value)
  if not (value) then
    return TRANSPOSE_DEFAULT
  end
  return math.max(TRANSPOSE_MIN, math.min(TRANSPOSE_MAX, math.floor(value)))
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
local read_all_ly
read_all_ly = function()
  local all = G_reader_settings:readSetting(LY_SCORE_KEY)
  if type(all) == "table" then
    return all
  else
    return { }
  end
end
local is_lily_path
is_lily_path = function(path)
  if not (path) then
    return false
  end
  local suffix = path:match("%.([^%.]+)$")
  if not (suffix) then
    return false
  end
  suffix = suffix:lower()
  return suffix == "ly" or suffix == "ily"
end
local get_ly_score
get_ly_score = function(path)
  if not (path) then
    return nil
  end
  local value = tonumber(read_all_ly()[path])
  if not (value) then
    return nil
  end
  local index = math.floor(value)
  if index < 0 then
    return nil
  end
  return index
end
local save_ly_score
save_ly_score = function(path, index)
  if not (path) then
    return nil
  end
  local all = read_all_ly()
  index = tonumber(index)
  if index then
    all[path] = math.floor(index)
  else
    all[path] = nil
  end
  if next(all) then
    G_reader_settings:saveSetting(LY_SCORE_KEY, all)
  elseif G_reader_settings.delSetting then
    G_reader_settings:delSetting(LY_SCORE_KEY)
  else
    G_reader_settings:saveSetting(LY_SCORE_KEY, all)
  end
  G_reader_settings:flush()
  return index
end
local engravable_candidates
engravable_candidates = function(candidates)
  local result = { }
  local _list_0 = (candidates or { })
  for _index_0 = 1, #_list_0 do
    local candidate = _list_0[_index_0]
    if not (candidate.midi_only) then
      table.insert(result, candidate)
    end
  end
  return result
end
local has_score_choice
has_score_choice = function(candidates)
  return #engravable_candidates(candidates) > 1
end
local show_score_dialog
show_score_dialog = function(ctx)
  local RadioButtonWidget = require("ui/widget/radiobuttonwidget")
  local choices = ctx.candidates or { }
  local radio_buttons = { }
  for _index_0 = 1, #choices do
    local candidate = choices[_index_0]
    table.insert(radio_buttons, {
      {
        text = candidate.label,
        provider = candidate.index,
        checked = candidate.index == ctx.selected
      }
    })
  end
  local chosen = false
  local on_choice
  on_choice = function(index)
    if chosen then
      return 
    end
    chosen = true
    if ctx.on_choice then
      return ctx.on_choice(index)
    end
  end
  local on_cancel
  on_cancel = function()
    if chosen then
      return 
    end
    chosen = true
    if ctx.on_cancel then
      return ctx.on_cancel()
    elseif ctx.on_choice then
      return ctx.on_choice(ctx.selected)
    end
  end
  local dialog = RadioButtonWidget:new({
    title_text = T("Choose score"),
    info_text = T("Select the score to engrave for this file."),
    width_factor = 0.9,
    radio_buttons = radio_buttons,
    callback = function(radio)
      return on_choice(radio.provider)
    end,
    cancel_callback = on_cancel,
    close_callback = on_cancel
  })
  UIManager:show(dialog)
  return dialog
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
local get_hide_empty
get_hide_empty = function()
  return G_reader_settings:readSetting(HIDE_EMPTY_KEY) == true
end
local save_hide_empty
save_hide_empty = function(hide)
  local value = hide == true
  G_reader_settings:saveSetting(HIDE_EMPTY_KEY, value)
  G_reader_settings:flush()
  return value
end
local get_syllabic_beams
get_syllabic_beams = function()
  return G_reader_settings:readSetting(SYLLABIC_BEAMS_KEY) ~= false
end
local save_syllabic_beams
save_syllabic_beams = function(value)
  value = value ~= false
  G_reader_settings:saveSetting(SYLLABIC_BEAMS_KEY, value)
  G_reader_settings:flush()
  return value
end
local read_all_transpose
read_all_transpose = function()
  local all = G_reader_settings:readSetting(TRANSPOSE_KEY)
  if type(all) == "table" then
    return all
  else
    return { }
  end
end
local get_transpose
get_transpose = function(path)
  if not (path) then
    return TRANSPOSE_DEFAULT
  end
  return clamp_transpose(read_all_transpose()[path])
end
local save_transpose
save_transpose = function(path, value)
  if not (path) then
    return nil
  end
  value = clamp_transpose(value)
  local all = read_all_transpose()
  if value == TRANSPOSE_DEFAULT then
    all[path] = nil
  else
    all[path] = value
  end
  if next(all) then
    G_reader_settings:saveSetting(TRANSPOSE_KEY, all)
  elseif G_reader_settings.delSetting then
    G_reader_settings:delSetting(TRANSPOSE_KEY)
  else
    G_reader_settings:saveSetting(TRANSPOSE_KEY, all)
  end
  G_reader_settings:flush()
  return value
end
local format_transpose
format_transpose = function(value)
  value = tonumber(value) or 0
  if value > 0 then
    return "+" .. tostring(value)
  else
    return tostring(value)
  end
end
local transpose_label
transpose_label = function(value)
  value = tonumber(value) or 0
  local unit
  if math.abs(value) == 1 then
    unit = T("demi-ton")
  else
    unit = T("demi-tons")
  end
  return tostring(T("Transposition")) .. " : " .. tostring(format_transpose(value)) .. " " .. tostring(unit)
end
local M
M = {
  NOTE_KEY = NOTE_KEY,
  TEXT_KEY = TEXT_KEY,
  PARTS_KEY = PARTS_KEY,
  LY_SCORE_KEY = LY_SCORE_KEY,
  ROTATION_KEY = ROTATION_KEY,
  OVERLAP_KEY = OVERLAP_KEY,
  FOOTER_KEY = FOOTER_KEY,
  HIDE_EMPTY_KEY = HIDE_EMPTY_KEY,
  SYLLABIC_BEAMS_KEY = SYLLABIC_BEAMS_KEY,
  TRANSPOSE_KEY = TRANSPOSE_KEY,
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
  TRANSPOSE_MIN = TRANSPOSE_MIN,
  TRANSPOSE_MAX = TRANSPOSE_MAX,
  TRANSPOSE_STEP = TRANSPOSE_STEP,
  TRANSPOSE_DEFAULT = TRANSPOSE_DEFAULT,
  bounds = bounds,
  min_for = function(key)
    local lo = bounds(key)
    return lo
  end,
  max_for = function(key)
    local _, hi = bounds(key)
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
  get_hide_empty = get_hide_empty,
  save_hide_empty = save_hide_empty,
  get_syllabic_beams = get_syllabic_beams,
  save_syllabic_beams = save_syllabic_beams,
  get_transpose = get_transpose,
  save_transpose = save_transpose,
  is_lily_path = is_lily_path,
  get_ly_score = get_ly_score,
  save_ly_score = save_ly_score,
  engravable_candidates = engravable_candidates,
  has_score_choice = has_score_choice,
  show_score_dialog = show_score_dialog,
  save = function(key, value)
    value = clamp(key, value)
    G_reader_settings:saveSetting(key, value)
    G_reader_settings:flush()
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
    G_reader_settings:flush()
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
      ok_text = T("Apply"),
      cancel_text = T("Close"),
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
        text = T("Reset all"),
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
      title = T("Part sizes"),
      item_table = build_items()
    })
    UIManager:show(menu)
    return menu
  end,
  show_size_spin = function(key, on_change)
    local title
    if key == NOTE_KEY then
      title = T("Note size")
    else
      title = T("Text size")
    end
    local dialog = SpinWidget:new({
      modal = true,
      title_text = title,
      value = M.get(key),
      value_min = M.min_for(key),
      value_max = M.max_for(key),
      value_step = STEP,
      value_hold_step = STEP,
      default_value = DEFAULT,
      unit = "%",
      ok_text = T("Apply"),
      cancel_text = T("Close"),
      ok_always_enabled = true,
      callback = function(spin)
        M.save(key, spin.value)
        if on_change then
          return on_change("layout")
        end
      end
    })
    UIManager:show(dialog)
    return dialog
  end,
  reset_sizes = function(on_change)
    M.save(NOTE_KEY, DEFAULT)
    M.save(TEXT_KEY, DEFAULT)
    if on_change then
      return on_change("layout")
    end
  end,
  show_overlap_spin = function(on_change)
    local dialog = SpinWidget:new({
      modal = true,
      title_text = T("Overlapping systems"),
      value = M.get_overlap(),
      value_min = OVERLAP_MIN,
      value_max = OVERLAP_MAX,
      value_step = OVERLAP_STEP,
      value_hold_step = OVERLAP_STEP,
      default_value = OVERLAP_DEFAULT,
      ok_text = T("Apply"),
      cancel_text = T("Close"),
      ok_always_enabled = true,
      callback = function(spin)
        M.save_overlap(spin.value)
        if on_change then
          return on_change("layout")
        end
      end
    })
    UIManager:show(dialog)
    return dialog
  end,
  show_transpose_spin = function(path, on_change)
    local dialog = SpinWidget:new({
      modal = true,
      title_text = T("Transposition"),
      value = M.get_transpose(path),
      value_min = TRANSPOSE_MIN,
      value_max = TRANSPOSE_MAX,
      value_step = TRANSPOSE_STEP,
      value_hold_step = TRANSPOSE_STEP,
      default_value = TRANSPOSE_DEFAULT,
      unit = T("demi-tons"),
      ok_text = T("Apply"),
      cancel_text = T("Close"),
      ok_always_enabled = true,
      callback = function(spin)
        M.save_transpose(path, spin.value)
        if on_change then
          return on_change("layout")
        end
      end
    })
    UIManager:show(dialog)
    return dialog
  end,
  menu_items = function(on_change, get_path)
    return {
      {
        text = T("Note size…"),
        callback = function()
          return M.show_size_spin(NOTE_KEY, on_change)
        end
      },
      {
        text = T("Text size…"),
        callback = function()
          return M.show_size_spin(TEXT_KEY, on_change)
        end
      },
      {
        text = T("Reset sizes"),
        callback = function()
          return M.reset_sizes(on_change)
        end
      },
      {
        text = T("Overlapping systems…"),
        callback = function()
          return M.show_overlap_spin(on_change)
        end
      },
      {
        text = T("Hide empty staves"),
        checked_func = function()
          return M.get_hide_empty()
        end,
        callback = function()
          M.save_hide_empty(not M.get_hide_empty())
          if on_change then
            return on_change("layout")
          end
        end
      },
      {
        text = T("Ligatures syllabiques"),
        checked_func = function()
          return M.get_syllabic_beams()
        end,
        callback = function()
          M.save_syllabic_beams(not M.get_syllabic_beams())
          if on_change then
            return on_change("layout")
          end
        end
      },
      {
        text_func = function()
          local path
          if get_path then
            path = get_path()
          else
            path = nil
          end
          return transpose_label(M.get_transpose(path))
        end,
        enabled_func = function()
          return get_path and get_path() ~= nil
        end,
        callback = function()
          local path = get_path and get_path()
          if not (path) then
            return 
          end
          return M.show_transpose_spin(path, on_change)
        end
      },
      {
        text = T("Show position bar"),
        checked_func = function()
          return M.get_footer_visible()
        end,
        callback = function()
          M.save_footer_visible(not M.get_footer_visible())
          if on_change then
            return on_change("visual")
          end
        end
      }
    }
  end
}
return M

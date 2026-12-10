local DataStorage = require("datastorage")
local DocumentRegistry = require("document/documentregistry")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local PathChooser = require("ui/widget/pathchooser")
local ReadHistory = require("readhistory")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local util = require("util")
local _ = require("gettext")
local Score_engine = require("score_engine")
local Settings = require("score_settings")
local EXTENSIONS = {
  mscz = true,
  mscx = true,
  musicxml = true,
  xml = true,
  mxl = true,
  mei = true,
  abc = true,
  ly = true,
  mid = true,
  midi = true,
  gabc = true
}
local active_viewer = nil
local is_supported
is_supported = function(path)
  if not (path) then
    return false
  end
  local suffix = util.getFileNameSuffix(path):lower()
  return EXTENSIONS[suffix] == true
end
local Score
do
  local _with_0 = WidgetContainer:extend({
    name = "score",
    is_doc_only = false,
    fullname = _("Score viewer")
  })
  _with_0.init = function(self)
    self.ui.menu:registerToMainMenu(self)
    DocumentRegistry:addAuxProvider({
      provider_name = self.fullname,
      provider = self.name,
      order = 41,
      disable_file = false,
      disable_type = false
    })
    for suffix in pairs(EXTENSIONS) do
      if not (DocumentRegistry:getProviders("file." .. suffix)) then
        self:associate_type(suffix)
      end
    end
  end
  _with_0.isFileTypeSupported = function(self, file)
    return is_supported(file)
  end
  _with_0.openFile = function(self, file)
    return self:open_score(file)
  end
  _with_0.open_score = function(self, path)
    local plugin = self
    local Viewer = require("score_viewer")
    UIManager:broadcastEvent(Event:new("ShowingScore"))
    local viewer = Viewer:new({
      path = path,
      parent_ui = self.ui,
      on_opened = function()
        return plugin:record_opened(path)
      end,
      on_closed = function()
        return plugin:unregister_viewer(viewer)
      end
    })
    self:register_viewer(viewer)
    return UIManager:show(viewer)
  end
  _with_0.get_active_viewer = function(self)
    return active_viewer
  end
  _with_0.register_viewer = function(self, viewer)
    active_viewer = viewer
  end
  _with_0.unregister_viewer = function(self, viewer)
    if active_viewer == viewer then
      active_viewer = nil
    end
  end
  _with_0.associate_type = function(self, suffix)
    local providers = G_reader_settings:readSetting("provider", { })
    if providers[suffix] then
      return 
    end
    providers[suffix] = self.name
    G_reader_settings:saveSetting("provider", providers)
    return G_reader_settings:flush()
  end
  _with_0.associate_file = function(self, path)
    if not (DocumentRegistry:getProviders(path)) then
      return 
    end
    return DocumentRegistry:setProvider(path, {
      provider = self.name
    }, false)
  end
  _with_0.record_opened = function(self, path)
    self:associate_file(path)
    ReadHistory:addItem(path)
    if not (is_supported(G_reader_settings:readSetting("lastfile"))) then
      return 
    end
    local last = nil
    local _list_0 = ReadHistory.hist
    for _index_0 = 1, #_list_0 do
      local entry = _list_0[_index_0]
      if entry.select_enabled and not is_supported(entry.file) then
        last = entry.file
        break
      end
    end
    if last then
      G_reader_settings:saveSetting("lastfile", last)
    else
      G_reader_settings:delSetting("lastfile")
    end
    return G_reader_settings:flush()
  end
  _with_0.choose_file = function(self)
    return UIManager:show(PathChooser:new({
      select_directory = false,
      select_file = true,
      path = DataStorage:getDataDir(),
      file_filter = is_supported,
      onConfirm = function(file_path)
        return self:open_score(file_path)
      end
    }))
  end
  _with_0.onExit = function(self)
    return Score_engine.close()
  end
  _with_0.about = function(self)
    local version, err = Score_engine.version()
    local text
    if version then
      text = "scoretk " .. tostring(version)
    else
      text = "scoretk: " .. tostring(err)
    end
    return UIManager:show(InfoMessage:new({
      text = text,
      modal = true,
      timeout = 10
    }))
  end
  _with_0.notify_settings = function(self, reason)
    return UIManager:broadcastEvent(Event:new("ScoreSettingsChanged", reason))
  end
  _with_0.show_setting = function(self, key)
    local plugin = self
    return Settings.show_size_spin(key, function(reason)
      return plugin:notify_settings(reason)
    end)
  end
  _with_0.show_overlap_setting = function(self)
    local plugin = self
    return Settings.show_overlap_spin(function(reason)
      return plugin:notify_settings(reason)
    end)
  end
  _with_0.reset_sizes = function(self)
    local plugin = self
    return Settings.reset_sizes(function(reason)
      return plugin:notify_settings(reason)
    end)
  end
  _with_0.toggle_hide_empty = function(self)
    Settings.save_hide_empty(not Settings.get_hide_empty())
    return self:notify_settings("layout")
  end
  _with_0.toggle_syllabic_beams = function(self)
    Settings.save_syllabic_beams(not Settings.get_syllabic_beams())
    return self:notify_settings("layout")
  end
  _with_0.show_transpose = function(self)
    local plugin = self
    local viewer = self:get_active_viewer()
    if not (viewer) then
      return 
    end
    return Settings.show_transpose_spin(viewer.path, function(reason)
      return plugin:notify_settings(reason)
    end)
  end
  _with_0.toggle_footer = function(self)
    Settings.save_footer_visible(not Settings.get_footer_visible())
    return self:notify_settings("visual")
  end
  _with_0.show_parts = function(self)
    local viewer = self:get_active_viewer()
    if not (viewer) then
      return 
    end
    return Settings.show_parts_dialog({
      path = viewer.path,
      parts = viewer.parts,
      on_sizes = function(sizes)
        return viewer:set_part_sizes(sizes)
      end
    })
  end
  _with_0.rotate_score = function(self)
    local viewer = self:get_active_viewer()
    if viewer then
      return viewer:rotate_view()
    end
  end
  _with_0.choose_score = function(self)
    local viewer = self:get_active_viewer()
    if viewer and viewer:has_score_choice() then
      return viewer:show_score_dialog()
    end
  end
  _with_0.addToMainMenu = function(self, menu_items)
    local plugin = self
    local path_getter
    path_getter = function()
      local viewer = plugin:get_active_viewer()
      return viewer and viewer.path
    end
    local settings = Settings.menu_items((function(reason)
      return plugin:notify_settings(reason)
    end), path_getter)
    table.insert(settings, {
      text = _("Choose score…"),
      select_enabled_func = function()
        local viewer = plugin:get_active_viewer()
        return viewer ~= nil and viewer:has_score_choice()
      end,
      callback = function()
        return self:choose_score()
      end
    })
    table.insert(settings, {
      text = _("Part sizes…"),
      select_enabled_func = function()
        return plugin:get_active_viewer() ~= nil
      end,
      callback = function()
        return self:show_parts()
      end
    })
    table.insert(settings, {
      text = _("Rotate 90°"),
      select_enabled_func = function()
        return plugin:get_active_viewer() ~= nil
      end,
      callback = function()
        return self:rotate_score()
      end
    })
    menu_items.score_viewer = {
      text = self.fullname,
      sorting_hint = "more_tools",
      sub_item_table = {
        {
          text = _("Open a score file…"),
          callback = function()
            return self:choose_file()
          end
        },
        {
          text = _("Score settings"),
          sub_item_table = settings
        },
        {
          text = _("About / version"),
          callback = function()
            return self:about()
          end
        }
      }
    }
  end
  Score = _with_0
end
return Score

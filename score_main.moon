-- Score viewer plugin: a persistent scoretk engraving subprocess draws one
-- grey page at a time into a reusable buffer. No SVG, PNG or page cache.

DataStorage = require "datastorage"
DocumentRegistry = require "document/documentregistry"
Event = require "ui/event"
InfoMessage = require "ui/widget/infomessage"
PathChooser = require "ui/widget/pathchooser"
ReadHistory = require "readhistory"
UIManager = require "ui/uimanager"
WidgetContainer = require "ui/widget/container/widgetcontainer"
util = require "util"
_ = require "gettext"
Score_engine = require "score_engine"
Settings = require "score_settings"

-- Formats accepted by scoretk's readers. Also used as the file chooser filter
-- and by KOReader's "Open with" dialog.
EXTENSIONS = {
  mscz: true
  mscx: true
  musicxml: true
  xml: true
  mxl: true
  mei: true
  abc: true
  ly: true
  mid: true
  midi: true
  gabc: true
}

-- The viewer registered its own Score tab and it is the target of the
-- score-only menu entries. Cleared when the viewer closes, so a stale widget
-- is never reused after the engine has stopped.
active_viewer = nil

is_supported = (path) ->
  return false unless path
  suffix = util.getFileNameSuffix(path)\lower!
  EXTENSIONS[suffix] == true

Score = with WidgetContainer\extend
  name: "score"
  is_doc_only: false
  fullname: _("Score viewer")

  .init = =>
    @ui.menu\registerToMainMenu @
    DocumentRegistry\addAuxProvider
      provider_name: @fullname
      provider: @name
      order: 41 -- distinct from archiveviewer (40), score (41), gabc (42)
      disable_file: false
      disable_type: false
    -- The file manager and the history ask DocumentRegistry which handler to
    -- use for a file; a type association (the one the "Open with… → Always"
    -- dialog writes) routes our score formats here. Extensions a reader engine
    -- already claims (.xml) are left alone and associated per file instead.
    for suffix in pairs EXTENSIONS
      unless DocumentRegistry\getProviders "file." .. suffix
        @associate_type suffix

  .isFileTypeSupported = (file) => is_supported file

  .openFile = (file) => @open_score file

  .open_score = (path) =>
    plugin = @
    Viewer = require "score_viewer"
    -- Opening another score replaces the current viewer instead of stacking a
    -- second modal over it. ReaderUI:showReader broadcasts "ShowingReader" for
    -- the same purpose; auxiliary providers do not, so announce ours as well.
    UIManager\broadcastEvent Event\new "ShowingScore"
    viewer = Viewer\new
      path: path
      -- The menu's general tab is built from the UI that opened the viewer:
      -- FileManager and ReaderUI both register their main-menu widgets with
      -- `ui = self`, so their history/favorites callbacks keep working.
      parent_ui: @ui
      -- Called once the score is really open, whatever way led here.
      on_opened: -> plugin\record_opened path
      on_closed: -> plugin\unregister_viewer viewer
    @register_viewer viewer
    UIManager\show viewer

  .get_active_viewer = => active_viewer

  .register_viewer = (viewer) => active_viewer = viewer

  .unregister_viewer = (viewer) =>
    active_viewer = nil if active_viewer == viewer

  -- Same key and shape as the global choice of the "Open with…" dialog.
  .associate_type = (suffix) =>
    providers = G_reader_settings\readSetting "provider", {}
    return if providers[suffix]
    providers[suffix] = @name
    G_reader_settings\saveSetting "provider", providers
    G_reader_settings\flush!

  -- A score whose extension is also read by a document engine (.xml) gets a
  -- per-file association: the type one would steal that format.
  .associate_file = (path) =>
    return unless DocumentRegistry\getProviders path
    DocumentRegistry\setProvider path, {provider: @name}, false

  -- Adds the score to KOReader's history, like ReaderUI does for a book.
  -- addItem also makes it "lastfile"; reader.lua opens that through ReaderUI,
  -- which ignores auxiliary providers, so keep the last regular book there
  -- instead of ending up on "File is not supported" at the next start.
  .record_opened = (path) =>
    @associate_file path
    ReadHistory\addItem path
    return unless is_supported G_reader_settings\readSetting "lastfile"
    last = nil
    for entry in *ReadHistory.hist
      if entry.select_enabled and not is_supported entry.file
        last = entry.file
        break
    if last
      G_reader_settings\saveSetting "lastfile", last
    else
      G_reader_settings\delSetting "lastfile"
    G_reader_settings\flush!

  .choose_file = =>
    UIManager\show PathChooser\new
      select_directory: false
      select_file: true
      path: DataStorage\getDataDir!
      file_filter: is_supported
      onConfirm: (file_path) -> @open_score file_path

  -- Suspend/Resume are broadcast to the full-screen viewer itself, which
  -- stops and restarts the engraving child while keeping its page on screen.
  .onExit = => Score_engine.close!

  .about = =>
    version, err = Score_engine.version!
    text = if version
      "scoretk #{version}"
    else
      "scoretk: #{err}"
    UIManager\show InfoMessage\new
      text: text
      modal: true
      timeout: 10

  -- Every menu setting writes G_reader_settings, then tells an open viewer to
  -- refresh. The viewer handles ScoreSettingsChanged itself; with no score
  -- open the event simply reaches nobody and the value is ready next time.
  .notify_settings = (reason) =>
    UIManager\broadcastEvent Event\new "ScoreSettingsChanged", reason

  .show_setting = (key) =>
    plugin = @
    Settings.show_size_spin key, (reason) -> plugin\notify_settings reason

  .show_overlap_setting = =>
    plugin = @
    Settings.show_overlap_spin (reason) -> plugin\notify_settings reason

  .reset_sizes = =>
    plugin = @
    Settings.reset_sizes (reason) -> plugin\notify_settings reason

  .toggle_hide_empty = =>
    Settings.save_hide_empty not Settings.get_hide_empty!
    @notify_settings "layout"

  .toggle_syllabic_beams = =>
    Settings.save_syllabic_beams not Settings.get_syllabic_beams!
    @notify_settings "layout"

  .show_transpose = =>
    plugin = @
    viewer = @get_active_viewer!
    return unless viewer
    Settings.show_transpose_spin viewer.path, (reason) -> plugin\notify_settings reason

  .toggle_footer = =>
    Settings.save_footer_visible not Settings.get_footer_visible!
    @notify_settings "visual"

  -- Score-only entries are disabled while no score is open. They act on the
  -- same viewer the Score tab uses, without keeping a second copy of it.
  .show_parts = =>
    viewer = @get_active_viewer!
    return unless viewer
    Settings.show_parts_dialog
      path: viewer.path
      parts: viewer.parts
      on_sizes: (sizes) -> viewer\set_part_sizes sizes

  .rotate_score = =>
    viewer = @get_active_viewer!
    viewer\rotate_view! if viewer

  -- Score-only entry, enabled only while a LilyPond file with several
  -- engravable `\score`s is open (the same guard as the viewer's Score tab).
  .choose_score = =>
    viewer = @get_active_viewer!
    viewer\show_score_dialog! if viewer and viewer\has_score_choice!

  .addToMainMenu = (menu_items) =>
    plugin = @
    path_getter = ->
      viewer = plugin\get_active_viewer!
      viewer and viewer.path
    settings = Settings.menu_items ((reason) -> plugin\notify_settings reason), path_getter
    table.insert settings, {
      text: _("Choose score…")
      select_enabled_func: ->
        viewer = plugin\get_active_viewer!
        viewer != nil and viewer\has_score_choice!
      callback: -> @choose_score!
    }
    table.insert settings, {
      text: _("Part sizes…")
      select_enabled_func: -> plugin\get_active_viewer! != nil
      callback: -> @show_parts!
    }
    table.insert settings, {
      text: _("Rotate 90°")
      select_enabled_func: -> plugin\get_active_viewer! != nil
      callback: -> @rotate_score!
    }
    menu_items.score_viewer =
      text: @fullname
      sorting_hint: "more_tools"
      sub_item_table: {
        {text: _("Open a score file…"), callback: -> @choose_file!}
        {
          text: _("Score settings")
          sub_item_table: settings
        }
        {text: _("About / version"), callback: -> @about!}
      }

return Score

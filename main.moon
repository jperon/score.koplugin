-- Score viewer plugin: a persistent scoretk engraving subprocess draws one
-- grey page at a time into a reusable buffer. No SVG, PNG or page cache.

DataStorage = require "datastorage"
DocumentRegistry = require "document/documentregistry"
InfoMessage = require "ui/widget/infomessage"
PathChooser = require "ui/widget/pathchooser"
SpinWidget = require "ui/widget/spinwidget"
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
      order: 40
      disable_file: false
      disable_type: false

  .isFileTypeSupported = (file) => is_supported file

  .openFile = (file) => @open_score file

  .open_score = (path) =>
    Viewer = require "score_viewer"
    UIManager\show Viewer\new path: path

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

  .show_scale_dialog = (key, title) =>
    spin = SpinWidget\new
      title_text: title
      value: Settings.get key
      value_min: Settings.min_for key
      value_max: Settings.max_for key
      value_step: Settings.STEP
      default_value: Settings.DEFAULT
      unit: "%"
      callback: (widget) -> Settings.save key, widget.value
    UIManager\show spin

  .addToMainMenu = (menu_items) =>
    menu_items.score_viewer =
      text: @fullname
      sorting_hint: "more_tools"
      sub_item_table: {
        {text: _("Open a score file…"), callback: -> @choose_file!}
        {text: _("Example: Ode to Joy (ABC)"), callback: -> @open_score "#{@path}/samples/ode_to_joy.abc"}
        {text: _("Example: MusicXML"), callback: -> @open_score "#{@path}/samples/test_breaks_page.musicxml"}
        {
          text_func: -> "#{_("Note size")}: #{Settings.get Settings.NOTE_KEY} %"
          callback: -> @show_scale_dialog Settings.NOTE_KEY, _("Note size")
        }
        {
          text_func: -> "#{_("Text size")}: #{Settings.get Settings.TEXT_KEY} %"
          callback: -> @show_scale_dialog Settings.TEXT_KEY, _("Text size")
        }
        {text: _("About / version"), callback: -> @about!}
      }

return Score

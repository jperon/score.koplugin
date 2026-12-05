#!/bin/sh
# Test de fumée DANS L'ÉMULATEUR KOReader (Xvfb, aucune fenêtre chez l'utilisateur).
#
# Usage : test/smoke_emulateur.sh [étape ...]
#   étape : "click X Y"  clic gauche (coordonnées écran 800x1100, +34 px en y réel)
#           "wait S"     attend S secondes
#           "shot NOM"   capture -> $OUT/NOM.png
#           "key K"      envoie une touche (xdotool key)
#           "suspend"    broadcast Suspend, vérifie qu'aucun moteur ne tourne
#           "resume"     broadcast Resume, vérifie que le moteur revient
#           "rotate"     ouvre le dialogue de réglages, actionne le bouton de
#                        rotation et vérifie que la page est regravée aux
#                        nouvelles dimensions (largeur/hauteur échangées)
#           "overlap"    règle le recouvrement à 1 via le bouton du dialogue et
#                        vérifie que le nombre de pages augmente après réouverture
#           "sizes"      règle les sélecteurs du dialogue à 60/60, presse le vrai
#                        bouton Apply et vérifie les réglages sauvegardés, les
#                        échelles du visualiseur et la page regravée (puis remet
#                        100/100)
#           "dialog"     laisse le dialogue de réglages ouvert (capture)
#           "close"      ferme le lecteur de partitions, vérifie que le moteur part
#           "history"    affiche l'historique puis touche sa première entrée,
#                        vérifie que la partition se rouvre dans le lecteur
#           "footer"     clic à 75 % de la barre (page changée), appui long dans
#                        la bande (masqué, aucun dialogue), puis clic (visible)
#           "menu"       clic dans la bande du haut : menu ouvert, vue là ;
#                        appui hors du menu (fermeture, page inchangée), Back
#                        (fermeture du menu), puis icône navigateur (vue fermée)
#           "mainmenu"   clic dans la bande du haut : trois onglets, le dernier
#                        « appbar.menu » ; vrai clic sur cet onglet, puis vrai
#                        clic sur « Historique » : l'historique s'ouvre, puis
#                        ouvrir un livre ordinaire ferme proprement la vue et
#                        arrête le moteur
#           "back"       touche Back sans menu : la vue se ferme
#
# La partition de test est ouverte SANS passer par le menu du plugin : reader.lua
# est lancé sur samples/ (gestionnaire de fichiers), et un plugin de test demande
# au gestionnaire d'ouvrir samples/test_breaks_page.musicxml comme le ferait un
# tap sur le fichier (le plugin s'est déclaré fournisseur par défaut de ses
# extensions dans DocumentRegistry, sans toucher aux formats de KOReader).
# Passer directement le fichier à reader.lua ne conviendrait pas :
# ReaderUI:showReader ignore les fournisseurs auxiliaires et afficherait
# « File is not supported ». Quand le script commence ses étapes, la partition
# est donc DÉJÀ affichée : toute étape « click » est un geste sur la partition
# (droite = page suivante, gauche = page précédente, haut = ouverture du menu
# du haut, dont l'icône navigateur ferme la vue), sauf l'étape « history », qui
# ferme le lecteur puis passe par l'historique.
#
# Le script vérifie aussi que la partition entre dans l'historique KOReader
# ($EMU/history.lua) à l'ouverture, et que l'entrée de l'historique la rouvre
# dans le lecteur de partitions (étape « history »). L'historique de
# l'émulateur garde donc cette partition, comme après un usage normal.
#
# Le script teste LE WORKTREE COURANT : il crée temporairement le lien
# plugins/score.koplugin de l'émulateur vers lui, lance l'émulateur, puis
# recherche Traceback / "attempt to" / "luajit:" dans le journal. Code de sortie
# 0 = rien trouvé, 1 = erreur Lua, 2 = l'émulateur n'a pas démarré, la partition
# ne s'est pas ouverte ou n'est pas entrée dans l'historique.
# Le lien est TOUJOURS rétabli (trap EXIT INT TERM), y compris en cas d'échec.
# Aucune capture n'est écrite en dehors de tmp/ du worktree (par défaut).
#
# Variables : KOROOT (checkout KOReader), OUT (sortie), DISPLAY_NUM (98),
# SMOKE_W / SMOKE_H (800x1100).
# SCORETK_ENGRAVE_SERVE : exécutable hôte à utiliser (par défaut le debug build
# de scoretk). L'exécutable musl statique reste dans bin/ du plugin sur la Kobo.
#
# ATTENTION : la fenêtre de l'émulateur est décalée de +34 px en y dans l'écran
# virtuel (bande noire en haut) ; les coordonnées des clics et des captures
# sont celles du repère racine, lues directement sur les PNG.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
KOROOT=${KOROOT:-/home/jacques/programmes/liseuse/koreader}
OUT=${OUT:-$HERE/tmp/smoke-$$}
D=${DISPLAY_NUM:-98}
SRV=${SCORETK_ENGRAVE_SERVE:-/home/jacques/tmp/scoretk/wt-ffi/target/debug/scoretk-engrave-serve}
CTRL="$HERE/tmp/smoke-ctrl-$$"
mkdir -p "$HERE/tmp" "$OUT" "$CTRL"
BOOK="$OUT/smoke_book.txt"
printf 'Smoke test book\n\nOpening it from the viewer must close the score viewer.\n' > "$BOOK"

EMU="$KOROOT/koreader-emulator-x86_64-unknown-linux-gnu-debug/koreader"
LINK="$EMU/plugins/score.koplugin"
TESTPLUG="$EMU/plugins/zzscoretest.koplugin"
LOG="$OUT/emulateur.log"
LOCK="$HERE/tmp/emulateur.lock"
# L'émulateur stocke ses données dans son répertoire (datastorage ".")
HIST="$EMU/history.lua"

exec 9>"$LOCK"
flock 9

if [ ! -x "$EMU/luajit" ]; then
  echo "ÉCHEC : émulateur introuvable ($EMU)" >&2
  exit 2
fi
if [ ! -x "$SRV" ]; then
  echo "ÉCHEC : serveur scoretk introuvable ou non exécutable ($SRV)" >&2
  exit 2
fi
SAMPLE="$HERE/samples/test_breaks_page.musicxml"
if [ ! -f "$SAMPLE" ]; then
  echo "ÉCHEC : partition de test introuvable ($SAMPLE)" >&2
  exit 2
fi
if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
  echo "ÉCHEC : $LINK est un répertoire réel, refus de l'écraser" >&2
  exit 2
fi

HAD_LINK=0
ORIG=""
if [ -L "$LINK" ]; then
  HAD_LINK=1
  ORIG=$(readlink "$LINK")
fi
restore() {
  [ -n "${EPID:-}" ] && kill -- "-$EPID" 2>/dev/null
  if [ "$HAD_LINK" -eq 1 ]; then
    ln -sfn "$ORIG" "$LINK"
  else
    rm -f "$LINK"
  fi
  rm -rf "$TESTPLUG" "$CTRL"
  [ -n "${XPID:-}" ] && kill "$XPID" 2>/dev/null
}
trap restore EXIT INT TERM
ln -sfn "$HERE" "$LINK"

# Plugin DE TEST UNIQUEMENT : diffuse Suspend/Resume quand le script touche un
# fichier de $CTRL, et ouvre la partition de $SCORETK_SMOKE_OPEN dès que le
# gestionnaire de fichiers existe. L'émulateur n'a pas de broadcast natif
# accessible (F2 ne fait que montrer l'écran de veille), et ouvrir par le menu
# ne servirait plus de rien. Ce plugin disparaît avec le trap.
mkdir -p "$TESTPLUG"
cat > "$TESTPLUG/_meta.lua" <<'META'
return {
  name = "zzscoretest",
  fullname = "Score smoke test",
  description = "Broadcasts Suspend/Resume and opens a score (tests only)",
}
META
cat > "$TESTPLUG/main.lua" <<'PLUG'
local Device = require("device")
local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ReadHistory = require("readhistory")
local Settings = require("score_settings")
local Test = WidgetContainer:extend{ name = "zzscoretest" }
local ctrl = os.getenv("SCORETK_SMOKE_CTRL")
local open_path = os.getenv("SCORETK_SMOKE_OPEN")
local book_path = os.getenv("SCORETK_SMOKE_BOOK")
local Screen = Device.screen

local last_viewer
local function find_viewer()
  for _, entry in ipairs(UIManager._window_stack) do
    local widget = entry.widget
    if widget and widget.name == "score_viewer" then
      last_viewer = widget
      return widget
    end
  end
end

-- w h open_w open_h buffer_w buffer_h page_h rotation, lus dans le widget lui-même.
local function viewer_state(viewer)
  local bb = viewer.buffer
  return string.format("%d %d %d %d %d %d %d %d",
    viewer.w or -1, viewer.h or -1, viewer.open_w or -1, viewer.open_h or -1,
    bb and bb.w or -1, bb and bb.h or -1, viewer.page_h or -1,
    Screen:getRotationMode())
end

local ffi = require("ffi")
local C = ffi.C
local Score_engine = require("score_engine")
require("ffi/linux_input_h")

-- Coordonnées logiques vues du visualiseur pour un point de la fenêtre Xvfb
-- (décalée de 34 px en y), après les hooks d'entrée et la rotation des gestes.
local function logical_from_root(rx, ry)
  local ex = { type = C.EV_ABS, code = C.ABS_MT_POSITION_X, value = rx }
  local ey = { type = C.EV_ABS, code = C.ABS_MT_POSITION_Y, value = ry - 34 }
  Device.input:eventAdjustHook(ex)
  Device.input:eventAdjustHook(ey)
  local ges = { ges = "tap", pos = { x = ex.value, y = ey.value } }
  Device.input.gesture_detector:adjustGesCoordinate(ges)
  return ges.pos.x, ges.pos.y
end

-- Premier point de la fenêtre dont la position logique satisfait le prédicat.
local function tap_point_where(accept)
  for ry = 20, 1100, 10 do
    for rx = 20, 1100, 10 do
      local gx, gy = logical_from_root(rx, ry)
      if accept(gx, gy) then return rx, ry end
    end
  end
end

local function band_point(viewer)
  local top = viewer.h - viewer:footer_height()
  return tap_point_where(function(gx, gy)
    return gx >= 10 and gx <= viewer.w - 10 and gy >= top + 5 and gy <= viewer.h - 5
      and not viewer:in_icon_zone(gx, gy)
  end)
end

local function bar_point(viewer, ratio)
  local rect = viewer:bar_dimen()
  if not rect then return end
  local tx = rect.x + ratio * rect.w
  local ty = rect.y + rect.h / 2
  return tap_point_where(function(gx, gy)
    return math.abs(gx - tx) <= 8 and math.abs(gy - ty) <= 8
      and not viewer:in_icon_zone(gx, gy)
  end)
end

local function modal_count()
  local n = 0
  for _, entry in ipairs(UIManager._window_stack) do
    local w = entry.widget
    if w and w.modal and w.name ~= "score_viewer" then n = n + 1 end
  end
  return n
end

local function widget_in_stack(widget)
  for _, entry in ipairs(UIManager._window_stack) do
    if entry.widget == widget then return 1 end
  end
  return 0
end

-- État du menu du haut, points à toucher pour l'ouvrir, pour l'icône
-- navigateur et pour l'onglet général / son entrée Historique (repère racine
-- de la fenêtre Xvfb), calculés à partir des widgets KOReader à l'écran.
local function write_top_menu_state(viewer, path)
  local viewer_in_stack = 0
  for _, entry in ipairs(UIManager._window_stack) do
    if entry.widget == viewer then viewer_in_stack = 1 end
  end
  local menu = viewer.top_menu
  local container = viewer.top_menu_container
  local menu_in_stack = 0
  if container then
    for _, entry in ipairs(UIManager._window_stack) do
      if entry.widget == container then menu_in_stack = 1 end
    end
  end
  local icons = {}
  for i, tab in ipairs(menu and menu.tab_item_table or {}) do
    table.insert(icons, tab.icon or "?")
  end
  local top_x, top_y = tap_point_where(function(gx, gy)
    return gy < 35 and gx > 100 and gx < 700
  end)
  local file_x, file_y, out_x, out_y
  if menu then
    -- Point sur la partition, hors du panneau du menu, pour vérifier qu'un
    -- tel appui ferme le menu sans tourner la page.
    local d = menu.dimen
    out_x, out_y = tap_point_where(function(gx, gy)
      return gx > 50 and gx < viewer.w - 50 and gy > 100 and gy < viewer.h - 100
        and not (d and gx >= d.x and gx <= d.x + d.w and gy >= d.y and gy <= d.y + d.h)
    end)
  end
  local main_x, main_y, main_index
  local history_x, history_y
  local main_id, main_items, history_open = 0, -1, 0
  if menu then
    for i, tab in ipairs(menu.tab_item_table) do
      local button = menu.bar and menu.bar.icon_widgets and menu.bar.icon_widgets[i]
      local d = button and button.dimen
      if tab.icon == "appbar.filebrowser" then
        if d then
          local cx, cy = d.x + d.w / 2, d.y + d.h / 2
          file_x, file_y = tap_point_where(function(gx, gy)
            return math.abs(gx - cx) <= 6 and math.abs(gy - cy) <= 6
          end)
        end
      elseif tab.icon == "appbar.menu" then
        main_index = i
        main_id = tab.id == "main" and 1 or 0
        main_items = #tab
        if d then
          local cx, cy = d.x + d.w / 2, d.y + d.h / 2
          main_x, main_y = tap_point_where(function(gx, gy)
            return math.abs(gx - cx) <= 6 and math.abs(gy - cy) <= 6
          end)
        end
      end
    end
    -- L'entrée n'est atteignable que quand l'onglet général est affiché : c'est
    -- le cas après un vrai clic sur son icône. Le centre de la ligne est
    -- calculé depuis VerticalGroup._offsets, comme le fait paintTo.
    if main_index and menu.cur_tab == main_index then
      local group = menu.item_group
      local size = group and group:getSize()
      if size then
        for i, child in ipairs(group) do
          if child.item and child.item.id == "history" then
            local off = group._offsets[i]
            if off then
              local cx = math.floor((size.w - off.x) / 2) + off.x / 2
              local cy = off.y + child:getSize().h / 2
              history_x, history_y = tap_point_where(function(gx, gy)
                return math.abs(gx - cx) <= 15 and math.abs(gy - cy) <= 15
              end)
            end
            break
          end
        end
      end
    end
  end
  local FileManager = require("apps/filemanager/filemanager")
  local fm = FileManager.instance
  history_open = fm and fm.history and fm.history.booklist_menu
    and widget_in_stack(fm.history.booklist_menu) or 0
  local f = io.open(path, "w")
  if f then
    f:write(string.format("%d %d %d %s %s %s %s %s %s %d %s %s %s %d %d %s %s %d %d\n",
      menu_in_stack, viewer_in_stack, #icons,
      tostring(top_x or -1), tostring(top_y or -1),
      tostring(file_x or -1), tostring(file_y or -1),
      tostring(out_x or -1), tostring(out_y or -1),
      viewer.page or -1, #icons > 0 and table.concat(icons, ",") or "-",
      tostring(main_x or -1), tostring(main_y or -1),
      main_id, main_items,
      tostring(history_x or -1), tostring(history_y or -1),
      history_open, (viewer.parent_ui and viewer.parent_ui.menu) and 1 or 0))
    f:close()
  end
end

-- État du pied de page, points à toucher et cible calculée en linéaire (sans
-- passer par page_for_ratio, qui est justement le code testé).
local function write_footer_state(viewer, path)
  local bx, by = band_point(viewer)
  local nx, ny = bar_point(viewer, 0.75)
  local rect = viewer:bar_dimen()
  local target, expected, total, first, last = -1, -1, -1, -1, -1
  local f0, l0, t0 = Score_engine.measures(0)
  if f0 and l0 and t0 then
    total = t0
    target = math.ceil(0.75 * t0)
    if target < 1 then target = 1 end
    first, last = viewer.measure_first, viewer.measure_last
    for p = 0, (viewer.pages or 0) - 1 do
      local _, lp = Score_engine.measures(p)
      if lp and lp >= target then
        expected = p
        break
      end
    end
  else
    expected = math.ceil(0.75 * (viewer.pages or 0)) - 1
    if expected < 0 then expected = 0 end
    if expected > (viewer.pages or 1) - 1 then expected = (viewer.pages or 1) - 1 end
  end
  local f = io.open(path, "w")
  if f then
    f:write(string.format(
      "%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s\n",
      tostring(viewer.footer_visible),
      tostring(G_reader_settings:readSetting(Settings.FOOTER_KEY)),
      tostring(viewer.page), tostring(bx or -1), tostring(by or -1),
      tostring(rect and rect.x or -1), tostring(rect and rect.w or -1),
      tostring(rect and rect.y or -1), tostring(nx or -1), tostring(ny or -1),
      tostring(expected), tostring(target), tostring(total),
      tostring(first), tostring(last), tostring(viewer.pages or -1),
      tostring(modal_count())))
    f:close()
  end
end

-- Ouvre le dialogue du visualiseur et appuie sur son bouton de rotation :
-- même callback que celui du tap, sans dépendre des coordonnées du dialogue.
local function rotate_via_dialog(viewer)
  local before = viewer_state(viewer)
  viewer:show_size_dialog()
  local dlg = viewer.size_dialog
  local clicked = false
  local buttons = dlg and dlg.button_table and dlg.button_table.buttons
  if buttons then
    for _, row in ipairs(buttons) do
      for _, cell in ipairs(row) do
        if type(cell.text) == "string" and cell.text:find("Rotate", 1, true)
          and cell.callback then
          cell.callback()
          clicked = true
          break
        end
      end
    end
  end
  local f = io.open(ctrl .. "/rotation_state", "w")
  if f then
    f:write(before, "|", viewer_state(viewer), "|",
      clicked and "clicked" or "missing", "\n")
    f:close()
  end
  if dlg then dlg:onClose() end
end

-- Ouvre le dialogue, presse son bouton "Overlap:", règle le spin à 1 avec son
-- bouton Apply, puis note le nombre de pages avant/après réouverture.
local function overlap_via_dialog(viewer)
  -- Le recouvrement n'ajoute de page que sur la mise en page large, et seulement
  -- avec des notes un peu plus grandes que le défaut du sample ; l'émulateur peut
  -- démarrer dans les deux orientations et garder le réglage d'une exécution précédente.
  -- On repart d'un état connu, sans modifier le réglage sauvegardé de l'échelle.
  if viewer.w < viewer.h then viewer:rotate_view() end
  local saved_note = viewer.note_scale
  viewer.note_scale = 130
  Settings.save_overlap(0)
  viewer.overlap = 0
  viewer:apply_sizes()
  local before = viewer.pages or -1
  viewer:show_size_dialog()
  local dlg = viewer.size_dialog
  local clicked = false
  local buttons = dlg and dlg.button_table and dlg.button_table.buttons
  if buttons then
    for _, row in ipairs(buttons) do
      for _, cell in ipairs(row) do
        if type(cell.text) == "string" and cell.text:find("Overlap:", 1, true)
          and cell.callback then
          cell.callback()
          clicked = true
          break
        end
      end
    end
  end
  local applied = false
  local spin
  for i = #UIManager._window_stack, 1, -1 do
    local w = UIManager._window_stack[i].widget
    if w and w.spin_frame and w.value_widget then spin = w break end
  end
  if spin then
    spin.value_widget.value = 1
    local buttons
    for _, child in ipairs(spin.vgroup or {}) do
      if child.buttons then
        buttons = child
        break
      end
      if child[1] and child[1].buttons then
        buttons = child[1]
        break
      end
    end
    if buttons then
      for _, row in ipairs(buttons.buttons) do
        for _, cell in ipairs(row) do
          if cell.text == spin.ok_text and cell.callback then
            cell.callback()
            applied = true
            break
          end
        end
      end
    end
  end
  local f = io.open(ctrl .. "/overlap_state", "w")
  if f then
    f:write(string.format("%s %s %s w=%s h=%s note=%s ov=%s saved=%s spin=%s\n",
      tostring(before), tostring(viewer.pages),
      clicked and applied and "clicked" or "missing",
      tostring(viewer.w), tostring(viewer.h), tostring(viewer.note_scale),
      tostring(viewer.overlap), tostring(Settings.get_overlap()),
      tostring(spin and spin.value)))
    f:close()
  end
  viewer.note_scale = saved_note
  viewer:apply_sizes()
  if dlg then dlg:onClose() end
end

-- Presse le bouton « Apply » du dialogue, exactement comme un tap le ferait.
local function click_apply(dlg)
  local buttons = dlg and dlg.button_table and dlg.button_table.buttons
  if buttons then
    for _, row in ipairs(buttons) do
      for _, cell in ipairs(row) do
        if cell.text == "Apply" and cell.callback then
          cell.callback()
          return true
        end
      end
    end
  end
  return false
end

-- Change un sélecteur via son widget, comme la saisie utilisateur du
-- NumberPickerWidget : value puis update(), ce qui appelle son callback et
-- reconstruit le dialogue (les widgets sont donc relus à chaque fois).
local function set_picker(dlg, side, value)
  local picker = side == "left" and dlg.left_widget or dlg.right_widget
  if not picker then return false end
  picker.value = value
  picker:update()
  picker = side == "left" and dlg.left_widget or dlg.right_widget
  return picker ~= nil and picker:getValue() == value
end

-- Ouvre le dialogue du visualiseur, règle notes/texte à 60/60, presse Apply,
-- puis écrit l'état observé. Apply laisse le dialogue ouvert : on remet 100/100
-- par le même bouton avant de le fermer, pour ne pas polluer les autres étapes.
local function sizes_via_dialog(viewer)
  local before_pages = viewer.pages or -1
  local before_h = viewer.page_h or -1
  local before_buffer = viewer.buffer
  viewer:show_size_dialog()
  local dlg = viewer.size_dialog
  local left_ok = set_picker(dlg, "left", 60)
  local right_ok = set_picker(dlg, "right", 60)
  local clicked = click_apply(dlg)
  local f = io.open(ctrl .. "/sizes_state", "w")
  if f then
    f:write(string.format(
      "clicked=%s left=%s right=%s saved=%s/%s scales=%s/%s pages=%s/%s heights=%s/%s reengraved=%s\n",
      tostring(clicked and left_ok and right_ok),
      tostring(dlg.left_widget and dlg.left_widget:getValue() or -1),
      tostring(dlg.right_widget and dlg.right_widget:getValue() or -1),
      tostring(G_reader_settings:readSetting(Settings.NOTE_KEY)),
      tostring(G_reader_settings:readSetting(Settings.TEXT_KEY)),
      tostring(viewer.note_scale), tostring(viewer.text_scale),
      tostring(before_pages), tostring(viewer.pages),
      tostring(before_h), tostring(viewer.page_h),
      tostring(before_buffer ~= nil and viewer.buffer ~= nil
        and viewer.buffer ~= before_buffer)))
    f:close()
  end
  set_picker(dlg, "left", 100)
  set_picker(dlg, "right", 100)
  click_apply(dlg)
  if dlg then dlg:onClose() end
end

-- Point à toucher pour ouvrir la première entrée de l'historique, dans le
-- repère de l'émulateur (le script ajoute le décalage de la fenêtre). Le menu
-- peut être une liste ou la mosaïque de CoverBrowser : on part du premier
-- élément après l'éventuel espacement/séparateur de tête.
local function write_history_xy(path)
  local fm = FileManager.instance
  local menu = fm and fm.history and fm.history.booklist_menu
  if not menu or not menu.item_dimen or not menu.item_group[1] then return end
  local header_h = 0
  if not menu.no_title and menu.title_bar then
    header_h = menu.title_bar:getHeight()
  end
  local top = menu.dimen.y + menu.border_size + header_h
  local first = menu.item_group[1]
  if not first.entry then -- helper before the first row (margin, separator)
    top = top + first:getSize().h
  end
  local item_h = menu.item_dimen.h
  local y = top + math.floor(item_h / 2)
  local x
  if menu.display_mode_type == "mosaic" then
    -- première vignette, en haut à gauche de la grille
    x = menu.dimen.x + menu.border_size + (menu.item_margin or 0)
      + math.floor((menu.item_width or menu.item_dimen.w) / 2)
  else
    x = menu.dimen.x + menu.border_size + math.floor(menu.inner_dimen.w / 2)
  end
  local f = io.open(path, "w")
  if f then
    f:write(x, " ", y, "\n")
    f:close()
  end
end

function Test:init()
  self.opened = false
  self.poll = function()
    for _, name in ipairs({ "suspend", "resume", "rotate", "overlap", "sizes", "close", "dialog", "footer_reset", "footer_state", "footer_park", "topmenu_state", "book_from_history" }) do
      local path = ctrl .. "/" .. name
      local f = io.open(path, "r")
      if f then
        f:close()
        os.remove(path)
        if name == "rotate" then
          local viewer = find_viewer()
          if viewer then rotate_via_dialog(viewer) end
        elseif name == "overlap" then
          local viewer = find_viewer()
          if viewer then overlap_via_dialog(viewer) end
        elseif name == "sizes" then
          local viewer = find_viewer()
          if viewer then sizes_via_dialog(viewer) end
        elseif name == "dialog" then
          local viewer = find_viewer()
          if viewer then viewer:show_size_dialog() end
        elseif name == "topmenu_state" then
          local viewer = find_viewer() or last_viewer
          if viewer then write_top_menu_state(viewer, ctrl .. "/topmenu_state_out") end
        elseif name == "book_from_history" then
          -- Presse l'entrée du livre de test dans l'historique déjà ouvert.
          -- CoverBrowser peut être en mosaïque : chercher le widget de l'entrée
          -- et appeler onTapSelect, exactement comme le fait un tap dessus.
          local found = 0
          local fm = FileManager.instance
          local menu = fm and fm.history and fm.history.booklist_menu
          -- L'historique peut être partagé avec d'autres sessions : le livre de
          -- test n'est pas forcément sur la première page affichée. Amener sa
          -- page avant de chercher son widget (les pages CoverBrowser comprises).
          if menu and menu.item_table and menu.getPageNumber then
            for i, item in ipairs(menu.item_table) do
              if item.file == book_path then
                local page = menu:getPageNumber(i)
                if page and menu.page ~= page then
                  menu.page = page
                  menu:updateItems()
                end
                break
              end
            end
          end
          local function find_entry(widget)
            if widget.entry and widget.entry.file == book_path then
              return widget
            end
            for _, child in ipairs(widget) do
              if type(child) == "table" then
                local hit = find_entry(child)
                if hit then return hit end
              end
            end
          end
          local item = menu and find_entry(menu.item_group)
          if item and item.onTapSelect then
            item:onTapSelect()
            found = 1
          end
          local f = io.open(ctrl .. "/book_from_history_out", "w")
          if f then
            f:write(found, "\n")
            f:close()
          end
        elseif name == "footer_reset" then
          local viewer = find_viewer()
          if viewer then
            viewer.footer_visible = Settings.save_footer_visible(true)
            UIManager:setDirty(viewer, "ui")
          end
        elseif name == "footer_state" then
          local viewer = find_viewer()
          if viewer then write_footer_state(viewer, ctrl .. "/footer_state_out") end
        elseif name == "footer_park" then
          -- Se garer sur une page différente de la cible pour que la recherche
          -- par la barre ait bien un changement de page à effectuer.
          local viewer = find_viewer()
          local fp = io.open(ctrl .. "/footer_park_arg", "r")
          local avoid = fp and tonumber(fp:read("*n")) or -1
          if fp then fp:close() os.remove(ctrl .. "/footer_park_arg") end
          if viewer then
            local target = (viewer.pages or 1) - 1
            if target == avoid and target > 0 then target = 0 end
            local guard = 0
            while viewer.page > target and guard < 20 do
              viewer:turn(-1)
              guard = guard + 1
            end
            while viewer.page < target and guard < 20 do
              viewer:turn(1)
              guard = guard + 1
            end
          end
        elseif name == "close" then
          local viewer = find_viewer()
          local original = viewer and viewer.original_rotation or -1
          local before = Screen:getRotationMode()
          if viewer then viewer:onClose() end
          local f = io.open(ctrl .. "/close_state", "w")
          if f then
            f:write(original, " ", before, " ", Screen:getRotationMode(), "\n")
            f:close()
          end
        else
          UIManager:broadcastEvent(Event:new(name == "suspend" and "Suspend" or "Resume"))
        end
      end
    end
    -- Rafraîchit l'historique et donne au script le point de la première
    -- entrée : c'est le même gestionnaire qu'un tap sur cette entrée.
    local ask = ctrl .. "/history"
    local fh = io.open(ask, "r")
    if fh then
      fh:close()
      os.remove(ask)
      local fm = FileManager.instance
      if fm then
        local old = fm.history.booklist_menu
        if old then old:onClose() end
        fm.history:onShowHist()
        write_history_xy(ctrl .. "/history_xy")
      end
    end
    -- Le gestionnaire n'existe qu'une fois l'interface construite. Même
    -- résolution que pour un tap dans le gestionnaire ou l'historique :
    -- le plugin est fournisseur du fichier via DocumentRegistry.
    local fm = FileManager.instance
    -- Le plugin est instancié à nouveau dans chaque ReaderUI : un seul
    -- obstacle global, sinon le lecteur suivant rouvre la partition.
    if open_path and not _G.__score_smoke_opened and fm and fm["score"] then
      _G.__score_smoke_opened = true
      self.opened = true
      fm:openFile(open_path)
    end
    -- Un livre ordinaire est ajouté juste après la partition dans l'historique :
    -- l'ouvrir depuis l'onglet général doit fermer la visionneuse et le moteur.
    if self.opened and book_path and not self.book_added
      and ReadHistory:getIndexByFile(open_path) then
      self.book_added = true
      ReadHistory:addItem(book_path, os.time() - 3600)
    end
    UIManager:scheduleIn(0.2, self.poll)
  end
  UIManager:scheduleIn(0.2, self.poll)
end
return Test
PLUG

# On NE passe PAS par `nix run .#run-custom-plugins` / `make run` : l'étape
# « Install plugins » fait `rm -rf plugins` puis recrée les liens, écrasant le
# nôtre. On lance luajit directement avec l'environnement du script nix run.
WRAPPER=$(ls -t /nix/store/*-koreader-run-custom-plugins/bin/koreader-run-custom-plugins 2>/dev/null | head -1)
SDL_LIB=""
WPATH=""
if [ -r "$WRAPPER" ]; then
  SDL_LIB=$(grep -o '/nix/store/[^:]*sdl3-[^:]*-lib/lib' "$WRAPPER" | head -1)
  WPATH=$(grep '^export PATH=' "$WRAPPER" | head -1 | sed 's/^export PATH=//; s/^"//; s/"$//; s/:\$PATH$//')
else
  # Le wrapper n'est pas matérialisé : reprendre son environnement dans la
  # dérivation en cache (pas de `nix eval` : cela peut relancer des téléchargements).
  DRV=$(ls -t /nix/store/*-koreader-run-custom-plugins.drv 2>/dev/null | head -1)
  if [ -r "$DRV" ]; then
    VALUES=$(python3 - "$DRV" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
for key in ("PATH", "LD_LIBRARY_PATH"):
    m = re.search(r"export " + key + r'=\\?"([^"]*)', s)
    print(m.group(1) if m else "")
PY
)
    WPATH=$(printf '%s\n' "$VALUES" | sed -n '1p' | sed 's/:\$PATH$//')
    SDL_LIB=$(printf '%s\n' "$VALUES" | sed -n '2p' | sed 's/\${.*//')
  fi
fi
[ -n "$SDL_LIB" ] || SDL_LIB="$(find /nix/store -maxdepth 1 -type d -name '*sdl3-3.2.20-lib' | head -1)/lib"

nice -n 19 ionice -c3 Xvfb ":$D" -screen 0 1100x1500x24 -nolisten tcp >"$OUT/xvfb.log" 2>&1 &
XPID=$!
sleep 2
export DISPLAY=":$D"
unset WAYLAND_DISPLAY

# Marque le début de ce lancement : history.lua doit être réécrit après.
: > "$OUT/launch.stamp"

setsid nice -n 19 ionice -c3 prlimit --as=3000000000 env PATH="$WPATH:$PATH" LC_MESSAGES=C SDL_VIDEODRIVER=x11 \
  EMULATE_READER_W=${SMOKE_W:-800} EMULATE_READER_H=${SMOKE_H:-1100} EMULATE_READER_DPI=160 \
  LD_LIBRARY_PATH="$SDL_LIB:${LD_LIBRARY_PATH:-}" \
  SCORETK_ENGRAVE_SERVE="$SRV" SCORETK_SMOKE_CTRL="$CTRL" \
  SCORETK_SMOKE_OPEN="$SAMPLE" SCORETK_SMOKE_BOOK="$BOOK" \
  sh -c 'cd "$1" && exec ./luajit reader.lua -d "$2"' sh "$EMU" "$HERE/samples" >"$LOG" 2>&1 &
EPID=$!

# Vrai si un serveur scoretk DESCEND DE NOTRE émulateur tourne encore.
engine_running() {
  for p in $(pgrep -f "$SRV" 2>/dev/null); do
    cur=$p
    hop=0
    while [ $hop -lt 6 ]; do
      ppid=$(ps -o ppid= -p "$cur" 2>/dev/null | tr -d ' ')
      [ -z "$ppid" ] && break
      [ "$ppid" = "$EPID" ] && return 0
      [ "$ppid" = "1" ] && break
      cur=$ppid
      hop=$((hop+1))
    done
  done
  return 1
}

# PID des serveurs scoretk descendants de notre émulateur (pour prouver que
# l'ancien moteur meurt quand un fichier est ouvert depuis le menu général).
engine_pids() {
  for p in $(pgrep -f "$SRV" 2>/dev/null); do
    cur=$p
    hop=0
    while [ $hop -lt 6 ]; do
      ppid=$(ps -o ppid= -p "$cur" 2>/dev/null | tr -d ' ')
      [ -z "$ppid" ] && break
      if [ "$ppid" = "$EPID" ]; then
        echo "$p"
        break
      fi
      [ "$ppid" = "1" ] && break
      cur=$ppid
      hop=$((hop+1))
    done
  done
}

# Attend le premier rafraîchissement (max 120 s).
i=0
while [ $i -lt 120 ]; do
  grep -q "refresh on logical rectangle" "$LOG" 2>/dev/null && break
  grep -q "luajit:" "$LOG" 2>/dev/null && break
  sleep 1; i=$((i+1))
done
sleep 3
if ! grep -q "refresh on logical rectangle" "$LOG"; then
  echo "ÉCHEC : l'émulateur n'a pas démarré (journal : $LOG)"; tail -15 "$LOG"; exit 2
fi

# Le plugin de test ouvre la partition : attendre que son moteur tourne, signe
# que la gravure a démarré et que la page est à l'écran (max 60 s).
i=0
while [ $i -lt 60 ]; do
  engine_running && break
  grep -q "luajit:" "$LOG" 2>/dev/null && break
  sleep 1; i=$((i+1))
done
if ! engine_running; then
  echo "ÉCHEC : la partition ne s'est pas ouverte (journal : $LOG)" >&2
  tail -20 "$LOG"
  exit 2
fi
sleep 2

# L'ouverture par le lecteur doit entrer dans l'historique KOReader, comme un
# livre : le fichier est réécrit pendant ce lancement et contient la partition.
i=0
while [ $i -lt 20 ]; do
  [ -f "$HIST" ] && [ "$HIST" -nt "$OUT/launch.stamp" ] \
    && grep -qF "test_breaks_page.musicxml" "$HIST" && break
  sleep 1; i=$((i+1))
done
if ! { [ -f "$HIST" ] && [ "$HIST" -nt "$OUT/launch.stamp" ] \
       && grep -qF "test_breaks_page.musicxml" "$HIST"; }; then
  echo "ÉCHEC : la partition n'est pas entrée dans l'historique ($HIST)" >&2
  tail -20 "$HIST" 2>/dev/null
  exit 2
fi
echo "OK : la partition est dans l'historique ($HIST)"

for w in $(xdotool search --onlyvisible --name . 2>/dev/null); do xdotool windowmove $w 0 34; done
sleep 2
import -window root "$OUT/start.png"

click() {
  xdotool mousemove "$1" "$2" click 1
  sleep 2
  NAV=$(( ${NAV:-0} + 1 ))
  import -window root "$OUT/nav$NAV.png" 2>/dev/null
}
# Lit l'état du pied de page écrit par le plugin de test : widget, réglage,
# page courante, puis coordonnées du milieu de la bande (repère racine).
footer_read() {
  rm -f "$CTRL/footer_state_out"
  touch "$CTRL/footer_state"
  i=0
  while [ ! -s "$CTRL/footer_state_out" ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
  cat "$CTRL/footer_state_out" 2>/dev/null
}
# État du menu du haut : menu dans la pile, vue dans la pile, onglets, points
# pour l'ouvrir et pour l'icône navigateur, icônes des onglets.
topmenu_read() {
  rm -f "$CTRL/topmenu_state_out"
  touch "$CTRL/topmenu_state"
  i=0
  while [ ! -s "$CTRL/topmenu_state_out" ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
  cat "$CTRL/topmenu_state_out" 2>/dev/null
}

# Aucune navigation de menu ici : la partition est déjà ouverte (voir l'en-tête).

run_step() {
  set -- $1
  case "$1" in
    click) click "$2" "$3" ;;
    wait)  sleep "$2" ;;
    suspend)
      touch "$CTRL/suspend"; sleep 2
      if engine_running; then
        echo "ÉCHEC : moteur encore vivant pendant la veille" >&2
        exit 1
      fi
      echo "OK : aucun moteur pendant la veille"
      ;;
    resume)
      touch "$CTRL/resume"; sleep 4
      if ! engine_running; then
        echo "ÉCHEC : moteur absent après le réveil" >&2
        exit 1
      fi
      echo "OK : moteur relancé après le réveil"
      ;;
    dialog)
      touch "$CTRL/dialog"; sleep 2
      import -window root "$OUT/dialog.png"
      ;;
    rotate)
      # Le plugin de test ouvre le dialogue du visualiseur, appuie sur le
      # bouton de rotation et écrit l'état avant/après (voir viewer_state).
      rm -f "$CTRL/rotation_state"
      touch "$CTRL/rotate"
      sleep 4
      if [ ! -s "$CTRL/rotation_state" ]; then
        echo "ÉCHEC : rotation non déclenchée (état absent)" >&2
        exit 1
      fi
      STATE=$(cat "$CTRL/rotation_state")
      BEFORE=${STATE%%|*}
      REST=${STATE#*|}
      AFTER=${REST%%|*}
      CLICKED=${REST##*|}
      if [ "$CLICKED" != "clicked" ]; then
        echo "ÉCHEC : bouton Rotate introuvable dans le dialogue" >&2
        exit 1
      fi
      set -- $BEFORE
      BW=$1; BH=$2; BOW=$3; BOH=$4; BBW=$5; BBH=$6; BPH=$7; BROT=$8
      set -- $AFTER
      AW=$1; AH=$2; AOW=$3; AOH=$4; ABW=$5; ABH=$6; APH=$7; AROT=$8
      NEXT=$(( (BROT + 1) % 4 ))
      if [ "$AW" != "$BOH" ] || [ "$AH" != "$BW" ] || \
         [ "$AOW" != "$BOH" ] || [ "$AOH" != "$BW" ] || \
         [ "$ABW" != "$AW" ] || [ "$AROT" != "$NEXT" ] || \
         [ "$APH" -lt "$AH" ]; then
        echo "ÉCHEC : rotation non répercutée ($BEFORE -> $AFTER)" >&2
        exit 1
      fi
      echo "OK : rotation ${BROT} -> ${AROT}, page regravée ${AW}x${APH} (avant ${BW}x${BPH})"
      import -window root "$OUT/rotation.png"
      ;;
    overlap)
      # Le plugin de test presse le bouton "Overlap:" du dialogue, applique 1
      # dans le SpinWidget et écrit les nombres de pages avant/après.
      rm -f "$CTRL/overlap_state"
      touch "$CTRL/overlap"
      sleep 5
      if [ ! -s "$CTRL/overlap_state" ]; then
        echo "ÉCHEC : recouvrement non déclenché (état absent)" >&2
        exit 1
      fi
      set -- $(cat "$CTRL/overlap_state")
      BEFORE=$1; AFTER=$2; CLICKED=$3
      if [ "$CLICKED" != "clicked" ]; then
        echo "ÉCHEC : bouton Overlap ou SpinWidget introuvable dans le dialogue" >&2
        exit 1
      fi
      if [ "$AFTER" -le "$BEFORE" ]; then
        echo "ÉCHEC : recouvrement 1 n'a pas ajouté de page ($*)" >&2
        exit 1
      fi
      echo "OK : recouvrement 1 appliqué via le dialogue, pages $BEFORE -> $AFTER"
      import -window root "$OUT/overlap.png"
      ;;
    sizes)
      # Le plugin de test règle les deux sélecteurs à 60/60, presse le bouton
      # « Apply » du dialogue et écrit l'état avant/après dans sizes_state.
      rm -f "$CTRL/sizes_state"
      touch "$CTRL/sizes"
      sleep 5
      if [ ! -s "$CTRL/sizes_state" ]; then
        echo "ÉCHEC : réglage des tailles non déclenché (état absent)" >&2
        exit 1
      fi
      set -- $(cat "$CTRL/sizes_state")
      CLICKED=${1#*=}; LEFT=${2#*=}; RIGHT=${3#*=}; SAVED=${4#*=}
      SCALES=${5#*=}; PAGES=${6#*=}; HEIGHTS=${7#*=}; REENGRAVED=${8#*=}
      SAVED_NOTE=${SAVED%%/*}; SAVED_TEXT=${SAVED##*/}
      SCALE_NOTE=${SCALES%%/*}; SCALE_TEXT=${SCALES##*/}
      H_BEFORE=${HEIGHTS%%/*}; H_AFTER=${HEIGHTS##*/}
      if [ "$CLICKED" != "true" ] || [ "$LEFT" != "60" ] || [ "$RIGHT" != "60" ]; then
        echo "ÉCHEC : sélecteurs ou bouton Apply introuvables ($*)" >&2
        exit 1
      fi
      if [ "$SAVED_NOTE" != "60" ] || [ "$SAVED_TEXT" != "60" ]; then
        echo "ÉCHEC : tailles non sauvegardées dans G_reader_settings ($*)" >&2
        exit 1
      fi
      if [ "$SCALE_NOTE" != "60" ] || [ "$SCALE_TEXT" != "60" ]; then
        echo "ÉCHEC : échelles du visualiseur non appliquées ($*)" >&2
        exit 1
      fi
      if [ "$REENGRAVED" != "true" ]; then
        echo "ÉCHEC : page non regravée après Apply ($*)" >&2
        exit 1
      fi
      echo "OK : 60/60 appliqué via Apply, enregistré, page regravée ${H_BEFORE} -> ${H_AFTER} px"
      import -window root "$OUT/sizes.png"
      ;;
    footer)
      # (1) vrai clic à 75 % de la barre : la page doit changer et contenir la
      # mesure visée ; (2) vrai appui long dans la bande : masquage, réglage
      # enregistré, aucun dialogue ; (3) vrai clic : réaffichage.
      touch "$CTRL/footer_reset"
      sleep 1
      BEFORE=$(footer_read)
      [ -n "$BEFORE" ] || { echo "ÉCHEC : état du pied de page illisible" >&2; exit 1; }
      set -- $BEFORE
      if [ "$1" != "true" ] || [ "$2" != "true" ]; then
        echo "ÉCHEC : pied de page initial masqué ($BEFORE)" >&2
        exit 1
      fi
      FX=$4; FY=$5; FX75=${9}; FY75=${10}
      EXP=${11}; TARGET=${12}; TOTAL=${13}; BW=${7}
      case "$FX$FY$FX75$FY75$EXP$TARGET" in
        *-*) echo "ÉCHEC : géométrie du pied de page introuvable ($BEFORE)" >&2; exit 1 ;;
      esac
      echo "$EXP" > "$CTRL/footer_park_arg"
      touch "$CTRL/footer_park"
      sleep 2
      PARKED=$(footer_read)
      set -- $PARKED
      PARKPAGE=$3
      if [ "$PARKPAGE" = "$EXP" ]; then
        echo "ÉCHEC : page de départ égale à la cible ($PARKED)" >&2
        exit 1
      fi
      xdotool mousemove "$FX75" "$FY75" click 1
      sleep 2
      AFTER_SEEK=$(footer_read)
      set -- $AFTER_SEEK
      NAVPAGE=$3; NAVFIRST=${14}; NAVLAST=${15}
      if [ "$NAVPAGE" != "$EXP" ] || [ "$NAVPAGE" = "$PARKPAGE" ]; then
        echo "ÉCHEC : recherche à 75 % : page $PARKPAGE -> $NAVPAGE, attendue $EXP ($AFTER_SEEK)" >&2
        exit 1
      fi
      if [ "$TOTAL" -gt 0 ]; then
        if [ "$NAVFIRST" -gt "$TARGET" ] || [ "$NAVLAST" -lt "$TARGET" ]; then
          echo "ÉCHEC : mesure $TARGET hors de la page $NAVPAGE ($NAVFIRST/$NAVLAST) ($AFTER_SEEK)" >&2
          exit 1
        fi
      fi
      echo "OK : clic à 75 % de la barre (${BW}px) -> page $PARKPAGE -> $NAVPAGE, mesure $TARGET/$TOTAL"
      import -window root "$OUT/footer_nav.png"

      xdotool mousemove "$FX" "$FY" mousedown 1
      sleep 1.5
      xdotool mouseup 1
      sleep 2
      HIDDEN=$(footer_read)
      set -- $HIDDEN
      if [ "$1" != "false" ] || [ "$2" != "false" ] || [ "$3" != "$NAVPAGE" ] \
         || [ "${17}" != "0" ]; then
        echo "ÉCHEC : appui long n'a pas masqué le pied ($HIDDEN)" >&2
        exit 1
      fi
      echo "OK : appui long dans la bande -> masqué, réglage enregistré, aucun dialogue"
      import -window root "$OUT/footer_hidden.png"

      xdotool mousemove "$FX" "$FY" click 1
      sleep 2
      SHOWN=$(footer_read)
      set -- $SHOWN
      if [ "$1" != "true" ] || [ "$2" != "true" ] || [ "$3" != "$NAVPAGE" ] \
         || [ "${17}" != "0" ]; then
        echo "ÉCHEC : appui court n'a pas réaffiché le pied ($SHOWN)" >&2
        exit 1
      fi
      echo "OK : appui court dans la bande masquée -> visible, page $NAVPAGE inchangée"
      import -window root "$OUT/footer_visible.png"
      ;;
    menu)
      # (1) vrai clic dans la bande du haut : le menu KOReader s'ouvre et la
      # vue reste affichée ; (2) appui hors du menu ; (3) touche Back ; (4) vrai
      # clic sur l'icône navigateur : le menu et la vue se ferment.
      BEFORE=$(topmenu_read)
      [ -n "$BEFORE" ] || { echo "ÉCHEC : état du menu illisible" >&2; exit 1; }
      set -- $BEFORE
      if [ "$1" != "0" ] || [ "$2" != "1" ] || [ "$4" = "-1" ] || [ "$5" = "-1" ]; then
        echo "ÉCHEC : état initial avant ouverture du menu ($BEFORE)" >&2
        exit 1
      fi
      TX=$4; TY=$5; PAGE=${10}
      xdotool mousemove "$TX" "$TY" click 1
      sleep 2
      OPEN=$(topmenu_read)
      set -- $OPEN
      if [ "$1" != "1" ] || [ "$2" != "1" ] || [ "$3" -lt 2 ] \
         || [ "$6" = "-1" ] || [ "$7" = "-1" ] || [ "$8" = "-1" ] || [ "$9" = "-1" ]; then
        echo "ÉCHEC : le menu du haut ne s'est pas ouvert ou la vue a disparu ($OPEN)" >&2
        exit 1
      fi
      echo "OK : appui en haut -> menu ouvert ($3 onglets : ${11}), vue toujours affichée"
      import -window root "$OUT/topmenu.png"

      xdotool mousemove "$8" "$9" click 1
      sleep 2
      OUTSIDE=$(topmenu_read)
      set -- $OUTSIDE
      if [ "$1" != "0" ] || [ "$2" != "1" ] || [ "${10}" != "$PAGE" ]; then
        echo "ÉCHEC : appui hors du menu ($OUTSIDE ; page attendue $PAGE)" >&2
        exit 1
      fi
      echo "OK : appui hors du menu -> menu fermé, vue là, page $PAGE inchangée"
      import -window root "$OUT/topmenu_outside.png"

      xdotool mousemove "$TX" "$TY" click 1
      sleep 2
      REOPEN=$(topmenu_read)
      set -- $REOPEN
      if [ "$1" != "1" ] || [ "$2" != "1" ]; then
        echo "ÉCHEC : menu non rouvert avant Back ($REOPEN)" >&2
        exit 1
      fi
      xdotool key Escape
      sleep 2
      BACK=$(topmenu_read)
      set -- $BACK
      if [ "$1" != "0" ] || [ "$2" != "1" ]; then
        echo "ÉCHEC : Back n'a pas fermé le menu seul ($BACK)" >&2
        exit 1
      fi
      echo "OK : Back -> menu fermé, vue toujours affichée"

      xdotool mousemove "$TX" "$TY" click 1
      sleep 2
      REOPEN=$(topmenu_read)
      set -- $REOPEN
      if [ "$1" != "1" ] || [ "$2" != "1" ] || [ "$6" = "-1" ] || [ "$7" = "-1" ]; then
        echo "ÉCHEC : menu non rouvert avant l'icône navigateur ($REOPEN)" >&2
        exit 1
      fi
      FX=$6; FY=$7
      xdotool mousemove "$FX" "$FY" click 1
      sleep 3
      CLOSED=$(topmenu_read)
      set -- $CLOSED
      if [ "$1" != "0" ] || [ "$2" != "0" ]; then
        echo "ÉCHEC : l'icône navigateur n'a pas fermé le menu et la vue ($CLOSED)" >&2
        exit 1
      fi
      if engine_running; then
        echo "ÉCHEC : moteur encore vivant après fermeture par l'icône navigateur" >&2
        exit 1
      fi
      echo "OK : icône navigateur -> menu et vue fermés, moteur arrêté"
      import -window root "$OUT/topmenu_filemanager.png"
      ;;
    mainmenu)
      # Le menu général est le troisième onglet, à droite : on l'ouvre par un
      # vrai clic sur son icône, puis on touche l'entrée Historique et un livre
      # ordinaire de l'historique. Ce dernier doit fermer la visionneuse et
      # arrêter le moteur, comme le fait ReaderUI:showReader.
      BEFORE=$(topmenu_read)
      set -- $BEFORE
      if [ "$1" != "0" ] || [ "$2" != "1" ] || [ "${19}" != "1" ]; then
        echo "ÉCHEC : état initial avant ouverture du menu général ($BEFORE)" >&2
        exit 1
      fi
      TX=$4; TY=$5
      xdotool mousemove "$TX" "$TY" click 1
      sleep 2
      OPEN=$(topmenu_read)
      set -- $OPEN
      MX=${12}; MY=${13}
      if [ "$1" != "1" ] || [ "$2" != "1" ] || [ "$3" != "3" ] \
         || [ "${11}" != "appbar.settings,appbar.filebrowser,appbar.menu" ] \
         || [ "${12}" = "-1" ] || [ "${13}" = "-1" ]; then
        echo "ÉCHEC : menu général absent à droite ($OPEN)" >&2
        exit 1
      fi
      if [ "${14}" != "1" ] || [ "${15}" -lt 5 ]; then
        echo "ÉCHEC : onglet général incomplet ($OPEN)" >&2
        exit 1
      fi
      echo "OK : trois onglets, menu général à droite (${15} entrées)"
      import -window root "$OUT/topmenu_main_tab.png"

      xdotool mousemove "$MX" "$MY" click 1
      sleep 2
      TAB=$(topmenu_read)
      set -- $TAB
      if [ "$1" != "1" ] || [ "${16}" = "-1" ] || [ "${17}" = "-1" ] \
         || [ "${18}" != "0" ]; then
        echo "ÉCHEC : entrée Historique introuvable dans l'onglet général ($TAB)" >&2
        exit 1
      fi
      HX=${16}; HY=${17}
      echo "OK : entrée Historique présente dans l'onglet général"
      import -window root "$OUT/topmenu_history_entry.png"

      OLDPID=$(engine_pids | head -1)
      xdotool mousemove "$HX" "$HY" click 1
      sleep 3
      HIST=$(topmenu_read)
      set -- $HIST
      if [ "${18}" != "1" ]; then
        echo "ÉCHEC : l'entrée Historique n'a pas ouvert l'historique ($HIST)" >&2
        exit 1
      fi
      echo "OK : Historique ouvert depuis le menu général"
      import -window root "$OUT/topmenu_history.png"

      rm -f "$CTRL/book_from_history_out"
      touch "$CTRL/book_from_history"
      i=0
      while [ ! -s "$CTRL/book_from_history_out" ] && [ $i -lt 10 ]; do sleep 1; i=$((i+1)); done
      if [ "$(cat "$CTRL/book_from_history_out" 2>/dev/null)" != "1" ]; then
        echo "ÉCHEC : entrée du livre de test introuvable dans l'historique" >&2
        exit 1
      fi
      sleep 4
      i=0
      while [ $i -lt 20 ] && engine_running; do sleep 1; i=$((i+1)); done
      CLOSED=$(topmenu_read)
      set -- $CLOSED
      if [ "$2" != "0" ]; then
        echo "ÉCHEC : la vue n'est pas fermée après ouverture du livre ($CLOSED)" >&2
        exit 1
      fi
      if engine_running; then
        echo "ÉCHEC : moteur encore vivant après ouverture du livre" >&2
        exit 1
      fi
      for p in $(engine_pids); do
        if [ "$p" = "$OLDPID" ]; then
          echo "ÉCHEC : ancien moteur $OLDPID encore vivant" >&2
          exit 1
        fi
      done
      echo "OK : livre ouvert depuis l'historique -> vue fermée, moteur arrêté"
      import -window root "$OUT/topmenu_book_open.png"
      ;;
    back)
      # Aucun menu ouvert : la touche Back ferme la vue et arrête le moteur.
      CURRENT=$(topmenu_read)
      set -- $CURRENT
      if [ "$1" != "0" ] || [ "$2" != "1" ]; then
        echo "ÉCHEC : vue absente avant Back ($CURRENT)" >&2
        exit 1
      fi
      xdotool key Escape
      sleep 3
      CLOSED=$(topmenu_read)
      set -- $CLOSED
      if [ "$2" != "0" ]; then
        echo "ÉCHEC : Back n'a pas fermé la vue ($CLOSED)" >&2
        exit 1
      fi
      if engine_running; then
        echo "ÉCHEC : moteur encore vivant après Back" >&2
        exit 1
      fi
      echo "OK : Back -> vue fermée, moteur arrêté"
      ;;
    close)
      # Fermeture via onClose (indépendante de l'orientation courante) : on
      # vérifie aussi que le mode de KOReader d'avant ouverture est restauré.
      rm -f "$CTRL/close_state"
      touch "$CTRL/close"
      sleep 2
      if engine_running; then
        echo "ÉCHEC : moteur encore vivant après fermeture du lecteur" >&2
        exit 1
      fi
      if [ ! -s "$CTRL/close_state" ]; then
        echo "ÉCHEC : état de rotation après fermeture illisible" >&2
        exit 1
      fi
      set -- $(cat "$CTRL/close_state")
      if [ "$1" = "-1" ] || [ "$3" != "$1" ]; then
        echo "ÉCHEC : rotation d'origine non restaurée ($*)" >&2
        exit 1
      fi
      echo "OK : lecteur fermé, moteur arrêté, rotation $2 -> $3 restaurée ($1)"
      ;;
    history)
      # Rafraîchit l'historique (le score vient d'y être ajouté) et récupère le
      # point de sa première entrée, puis la touche comme le ferait l'utilisateur.
      rm -f "$CTRL/history_xy"
      touch "$CTRL/history"
      sleep 3
      import -window root "$OUT/historique.png"
      if [ ! -s "$CTRL/history_xy" ]; then
        echo "ÉCHEC : première entrée de l'historique introuvable" >&2
        exit 1
      fi
      set -- $(cat "$CTRL/history_xy")
      xdotool mousemove "$1" "$(( $2 + 34 ))" click 1
      sleep 3
      i=0
      while [ $i -lt 20 ]; do
        engine_running && break
        sleep 1; i=$((i+1))
      done
      if ! engine_running; then
        echo "ÉCHEC : la partition ne se rouvre pas depuis l'historique" >&2
        tail -20 "$LOG"
        exit 1
      fi
      echo "OK : partition rouverte depuis l'historique"
      import -window root "$OUT/historique_rouverte.png"
      ;;
    shot)  import -window root "$OUT/$2.png" ;;
    key)   xdotool key "$2"; sleep 1 ;;
    *)     echo "étape inconnue : $*" >&2 ;;
  esac
}
if [ "$#" -eq 0 ]; then
  set -- "click 650 600" "shot page_suivante" "rotate" "shot apres_rotation" \
       "overlap" "shot apres_overlap" "footer" \
       "sizes" "shot apres_sizes" \
       "suspend" "resume" "shot apres_reveil" "click 150 600" \
       "shot page_precedente" "close" "history" "back" "history" "menu" \
       "history" "mainmenu"
fi
for etape in "$@"; do run_step "$etape"; done

sleep 3
import -window root "$OUT/final.png" 2>/dev/null
if grep -q "Traceback\|attempt to\|luajit:\|stack traceback" "$LOG"; then
  echo "ÉCHEC : erreur dans l'émulateur (journal : $LOG)"
  grep -n -B1 -A8 "luajit:\|attempt to\|stack traceback" "$LOG" | head -40
  exit 1
fi
echo "OK : aucune erreur dans le journal ($LOG ; captures dans $OUT)"
exit 0

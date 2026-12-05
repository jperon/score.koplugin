#!/bin/sh
# Vérifie le repli du chargeur dans une copie jetable sous /tmp : un .moon
# modifié SANS recompiler doit être compilé au lancement, le .lua et son
# sidecar réécrits, et le module chargé doit contenir la modification.
# Aucun moonscript système n'est utilisé : package.path/cpath sont assignés.
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
EMU=${EMU:-/home/jacques/programmes/liseuse/koreader/koreader-emulator-x86_64-unknown-linux-gnu-debug/koreader}
MARK=loader-fallback-ok
D=$(mktemp -d /tmp/score-loader-fallback-XXXXXX)
trap 'rm -rf "$D"' EXIT INT TERM

[ -x "$EMU/luajit" ] || { echo "ÉCHEC : luajit de l'émulateur introuvable" >&2; exit 2; }
cp "$HERE"/*.lua "$HERE"/*.lua.sha256 "$HERE"/*.moon "$D/"
cp "$HERE"/moonscript.lua "$D/"
(cd "$HERE" && find moonscript -type f -name '*.lua' ! -path '*/cmd/*' \
  -exec cp --parents {} "$D/" \;)

# On modifie SEULEMENT le .moon : le .lua et le sidecar restent périmés.
sed -i "/^return M$/i M.__fallback_marker = \"$MARK\"" "$D/score_settings.moon"
OLD_HASH=$(cat "$D/score_settings.lua.sha256")
if grep -q "$MARK" "$D/score_settings.lua"; then
  echo "ÉCHEC : le .lua_committé contient déjà le marqueur" >&2
  exit 2
fi
# Un second module est privé de .lua ET de sidecar : le chargement doit
# encore réussir en compilant depuis le .moon.
rm "$D/score_viewer.lua" "$D/score_viewer.lua.sha256"

cat > "$D/run.lua" <<'LUA'
local EMU = assert(os.getenv("EMU"))
local D = assert(os.getenv("D"))
local MARK = assert(os.getenv("MARK"))
package.path = D .. "/?.lua;" .. D .. "/?/init.lua;"
  .. EMU .. "/frontend/?.lua;" .. EMU .. "/base/?.lua;" .. EMU .. "/?.lua"
package.cpath = EMU .. "/libs/?.so;" .. EMU .. "/common/?.so;" .. EMU .. "/?.so"

-- Dépendances KOReader remplacées par un fantôme : seul le chargeur et les
-- modules du plugin sont réels.
local Dummy
Dummy = setmetatable({}, {
  __index = function() return Dummy end,
  __newindex = function() end,
  __call = function() return Dummy end,
})
for _, name in ipairs({
  "datastorage", "document/documentregistry", "ui/event",
  "ui/widget/infomessage", "ui/widget/pathchooser", "readhistory",
  "ui/uimanager", "ui/widget/container/widgetcontainer", "util", "gettext",
  "score_engine", "ffi/blitbuffer", "ffi/posix_h",
  "ui/widget/buttontable", "ui/widget/container/centercontainer", "device",
  "ui/widget/focusmanager", "ui/font", "ui/widget/container/framecontainer",
  "ui/geometry", "ui/gesturerange", "ui/widget/horizontalgroup", "ui/widget/menu",
  "ui/widget/container/movablecontainer", "ui/widget/numberpickerwidget",
  "ui/size", "ui/widget/spinwidget", "ui/widget/textwidget", "ui/widget/titlebar",
  "ui/widget/verticalgroup", "apps/reader/readerui",
  "ui/widget/iconwidget", "ui/widget/container/inputcontainer",
  "ui/rendertext", "ui/widget/touchmenu",
}) do
  package.preload[name] = function() return Dummy end
end

assert(require("main"), "le plugin ne charge pas")
local settings = require("score_settings")
assert(settings.__fallback_marker == MARK,
  "module chargé sans la modification du .moon : "
  .. tostring(settings.__fallback_marker))
assert(require("score_viewer"), "module sans .lua ni sidecar ne charge pas")

-- La bibliothèque utilisée doit être celle du plugin, pas une installation
-- système : elle est chargée paresseusement depuis D.
local ms = require("moonscript")
local source = debug.getinfo(ms.loadfile, "S").source:gsub("^@", "")
assert(source:sub(1, #D) == D, "MoonScript système utilisé : " .. source)
print("OK : module recompilé depuis le .moon modifié")
print("OK : MoonScript embarqué : " .. source)
LUA

EMU="$EMU" D="$D" MARK="$MARK" "$EMU/luajit" "$D/run.lua"

grep -q "$MARK" "$D/score_settings.lua" || {
  echo "ÉCHEC : le .lua réécrit ne contient pas la modification" >&2; exit 1; }
NEW_HASH=$(sha256sum "$D/score_settings.moon" | cut -d ' ' -f 1)
[ "$(cat "$D/score_settings.lua.sha256")" = "$NEW_HASH" ] || {
  echo "ÉCHEC : le sidecar n'a pas été réécrit" >&2; exit 1; }
[ "$OLD_HASH" != "$NEW_HASH" ] || {
  echo "ÉCHEC : l'ancien sidecar était déjà à jour" >&2; exit 1; }
moonc -p "$D/score_settings.moon" | diff -q - "$D/score_settings.lua" >/dev/null || {
  echo "ÉCHEC : le .lua réécrit diffère de moonc -p" >&2; exit 1; }
echo "OK : sidecar réécrit ($OLD_HASH -> $NEW_HASH), .lua identique à moonc -p"
VIEW_HASH=$(sha256sum "$D/score_viewer.moon" | cut -d ' ' -f 1)
[ "$(cat "$D/score_viewer.lua.sha256")" = "$VIEW_HASH" ] || {
  echo "ÉCHEC : module sans .lua : sidecar non recréé" >&2; exit 1; }
moonc -p "$D/score_viewer.moon" | diff -q - "$D/score_viewer.lua" >/dev/null || {
  echo "ÉCHEC : module sans .lua : .lua recréé diffère de moonc -p" >&2; exit 1; }
echo "OK : module sans .lua ni sidecar recompilé et réécrit"
echo "OK : copie jetable supprimée ($D)"

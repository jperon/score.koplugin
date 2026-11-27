#!/bin/sh
# Test de fumée DANS L'ÉMULATEUR KOReader (Xvfb, aucune fenêtre chez l'utilisateur).
#
# Usage : test/smoke_emulateur.sh [étape ...]
#   étape : "click X Y"  clic gauche (coordonnées écran 800x1100, +34 px en y réel)
#           "wait S"     attend S secondes
#           "shot NOM"   capture -> $OUT/NOM.png
#           "key K"      envoie une touche (xdotool key)
#
# Le script teste LE WORKTREE COURANT : il crée temporairement le lien
# plugins/score.koplugin de l'émulateur vers lui, lance l'émulateur, puis
# recherche Traceback / "attempt to" / "luajit:" dans le journal. Code de sortie
# 0 = rien trouvé, 1 = erreur Lua, 2 = l'émulateur n'a pas démarré.
# Le lien est TOUJOURS rétabli (trap EXIT INT TERM), y compris en cas d'échec.
# Aucune capture n'est écrite en dehors de tmp/ du worktree (par défaut).
#
# Variables : KOROOT (checkout KOReader), OUT (sortie), DISPLAY_NUM (98),
# SMOKE_W / SMOKE_H (800x1100), SMOKE_NAV="x,y;x,y;..." remplace la navigation
# par défaut jusqu'à l'ouverture de l'échantillon MusicXML.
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
mkdir -p "$HERE/tmp" "$OUT"

EMU="$KOROOT/koreader-emulator-x86_64-unknown-linux-gnu-debug/koreader"
LINK="$EMU/plugins/score.koplugin"
LOG="$OUT/emulateur.log"
LOCK="$HERE/tmp/emulateur.lock"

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
  [ -n "${XPID:-}" ] && kill "$XPID" 2>/dev/null
}
trap restore EXIT INT TERM
ln -sfn "$HERE" "$LINK"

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

setsid nice -n 19 ionice -c3 prlimit --as=3000000000 env PATH="$WPATH:$PATH" LC_MESSAGES=C SDL_VIDEODRIVER=x11 \
  EMULATE_READER_W=${SMOKE_W:-800} EMULATE_READER_H=${SMOKE_H:-1100} EMULATE_READER_DPI=160 \
  LD_LIBRARY_PATH="$SDL_LIB:${LD_LIBRARY_PATH:-}" \
  SCORETK_ENGRAVE_SERVE="$SRV" \
  sh -c 'cd "$1" && exec ./luajit reader.lua -d "$2"' sh "$EMU" "$HOME" >"$LOG" 2>&1 &
EPID=$!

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

for w in $(xdotool search --onlyvisible --name . 2>/dev/null); do xdotool windowmove $w 0 34; done
sleep 2
import -window root "$OUT/start.png"

click() {
  xdotool mousemove "$1" "$2" click 1
  sleep 2
  NAV=$(( ${NAV:-0} + 1 ))
  import -window root "$OUT/nav$NAV.png" 2>/dev/null
}
if [ -n "${SMOKE_NAV:-}" ]; then
  OLDIFS=$IFS; IFS=';'
  for xy in $SMOKE_NAV; do
    IFS=$OLDIFS; click "${xy%,*}" "${xy#*,}"; IFS=';'
  done
  IFS=$OLDIFS
else
  click 400 50       # menu
  click 250 70       # onglet Outils
  click 500 823      # page 2 de l'onglet Outils
  click 150 180      # More tools
  click 495 825      # page 2 de More tools
  click 495 825      # page 3 de More tools
  click 150 139      # Score viewer
  click 200 248      # Example: MusicXML
fi

run_step() {
  set -- $1
  case "$1" in
    click) click "$2" "$3" ;;
    wait)  sleep "$2" ;;
    shot)  import -window root "$OUT/$2.png" ;;
    key)   xdotool key "$2"; sleep 1 ;;
    *)     echo "étape inconnue : $*" >&2 ;;
  esac
}
if [ "$#" -eq 0 ]; then
  set -- "click 650 600" "shot page_suivante" "click 150 600" "shot page_precedente"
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

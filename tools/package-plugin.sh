#!/usr/bin/env bash
# Prépare un dossier de déploiement PROPRE pour le plugin score, contenant
# uniquement ce dont KOReader a besoin à l'exécution : modules Lua compilés,
# sources MoonScript et empreintes (repli du chargeur à empreintes), compilateur
# MoonScript embarqué, huit moteurs scoretk (quatre serveurs Linux statiques
# musl et quatre bibliothèques Android chargées par dlopen), avis de licence
# GPL du sous-module et adresse de sa source exacte.
#
# Usage : tools/package-plugin.sh <dossier_destination>
#         tools/package-plugin.sh --zip <fichier.zip>
#
# Le mode --zip produit un paquet reproductible (ordre trié, horodatages fixes,
# entrées `score.koplugin/...`) directement consommable par l'appstore.
#
# Sont EXCLUS : test/, tools/, tmp/, samples/, docs/, .git*, README.md, le
# sous-module scoretk (sauf ses avis LICENSE/NOTICE), tout fichier sous bin/
# ou lib/ autre que les huit moteurs attendus.
#
# Le script imprime la liste des fichiers copiés, vérifie que les huit moteurs
# sont présents et exécutables/lisibles, et que tout module local requis par un
# `require` du code embarqué est bien dans le paquet. Aucun accès réseau.
set -euo pipefail

PLUGIN_ROOT="${PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

log() { echo "package-plugin: $*" >&2; }
die() { echo "package-plugin: erreur: $*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage : tools/package-plugin.sh <dossier_destination>
        tools/package-plugin.sh --zip <fichier.zip>

Prépare <dossier_destination> (recréé) avec les fichiers d'exécution du plugin.
Le mode --zip construit le paquet dans un dossier temporaire, puis écrit
<fichier.zip> avec le seul dossier racine `score.koplugin/` attendu par
l'appstore. Les horodatages et l'ordre des entrées sont fixes : deux
exécutions donnent le même sha256.

Variables : PLUGIN_ROOT (racine du plugin, défaut : parent de tools/).
EOF
}

if [ $# -eq 0 ]; then
  usage
  exit 1
fi
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

ZIP=""
if [ "$1" = "--zip" ]; then
  [ $# -ge 2 ] || die "--zip attend un nom de fichier"
  ZIP="$2"
  command -v zip >/dev/null 2>&1 || die "commande zip introuvable"
  stage="$(mktemp -d)"
  trap 'rm -rf "$stage"' EXIT
  DEST="$stage/score.koplugin"
else
  DEST="$1"
fi
case "$DEST" in
  ""|"/") die "destination invalide : '$DEST'" ;;
esac
[ -d "$PLUGIN_ROOT" ] || die "racine du plugin introuvable : $PLUGIN_ROOT"

# Garde-fou : ne jamais détruire la racine du plugin ni un de ses sous-dossiers.
abs_dest="$(mkdir -p "$(dirname "$DEST")" && cd "$(dirname "$DEST")" && pwd)/$(basename "$DEST")"
case "$abs_dest/" in
  "$PLUGIN_ROOT/"*) die "la destination ne doit pas être dans le plugin ($abs_dest)" ;;
esac

rm -rf "$DEST"
mkdir -p "$DEST"

# --- Code d'exécution --------------------------------------------------------

copies=0
for f in "$PLUGIN_ROOT"/*.lua "$PLUGIN_ROOT"/*.moon "$PLUGIN_ROOT"/*.lua.sha256; do
  [ -e "$f" ] || continue
  cp -p "$f" "$DEST/"
  copies=$((copies + 1))
done

# Compilateur MoonScript embarqué : utilisé seulement si un .lua est périmé.
if [ -d "$PLUGIN_ROOT/moonscript" ]; then
  cp -R "$PLUGIN_ROOT/moonscript" "$DEST/"
  copies=$((copies + 1))
else
  die "compilateur MoonScript embarqué absent : $PLUGIN_ROOT/moonscript"
fi

# --- Moteurs scoretk ---------------------------------------------------------

SERVEURS=(armv7 aarch64 i686 x86_64)
ABIS=(arm64-v8a armeabi-v7a x86 x86_64)

for arch in "${SERVEURS[@]}"; do
  src="$PLUGIN_ROOT/bin/linux-$arch/scoretk-engrave-serve"
  [ -s "$src" ] || die "serveur Linux absent ou vide : $src"
  [ -x "$src" ] || die "serveur Linux non exécutable : $src"
  mkdir -p "$DEST/bin/linux-$arch"
  cp -p "$src" "$DEST/bin/linux-$arch/scoretk-engrave-serve"
  copies=$((copies + 1))
done

for abi in "${ABIS[@]}"; do
  src="$PLUGIN_ROOT/lib/$abi/libscoretk_ffi.so"
  [ -s "$src" ] || die "bibliothèque Android absente ou vide : $src"
  mkdir -p "$DEST/lib/$abi"
  cp -p "$src" "$DEST/lib/$abi/libscoretk_ffi.so"
  copies=$((copies + 1))
done

# --- Licence et source exacte des moteurs (GPL-3.0-only) --------------------
# Seuls les avis sont copiés : aucun fichier source du sous-module n'entre dans
# le paquet installable.
for doc in LICENSE NOTICE; do
  src="$PLUGIN_ROOT/scoretk/$doc"
  [ -s "$src" ] || die "avis de licence scoretk absent : $src"
  cp -p "$src" "$DEST/$doc-scoretk.txt"
  copies=$((copies + 1))
done
commit="$(git -C "$PLUGIN_ROOT/scoretk" rev-parse HEAD 2>/dev/null || echo inconnu)"
{
  printf 'Score viewer: moteurs scoretk (GPL-3.0-only), sans garantie.\n'
  printf 'Source correspondante : https://github.com/jperon/scoretk/tree/%s\n' "$commit"
  printf 'Sous-module : scoretk @ %s\n' "$commit"
} > "$DEST/SOURCES.txt"
copies=$((copies + 1))

[ "$copies" -gt 0 ] || die "aucun fichier d'exécution trouvé sous $PLUGIN_ROOT"

# --- Vérification des modules requis ----------------------------------------

MODULES=()
while IFS= read -r f; do
  MODULES+=("$(basename "${f%.*}")")
done < <(find "$PLUGIN_ROOT" -maxdepth 1 -type f \( -name '*.lua' -o -name '*.moon' \) \
  -printf '%p\n' | LC_ALL=C sort)

est_module_plugin() {
  local n="$1" m
  for m in "${MODULES[@]}"; do
    [ "$m" = "$n" ] && return 0
  done
  return 1
}

normaliser() { # nom de module -> dernier segment (basename)
  printf '%s\n' "${1//./\/}" | awk -F/ '{print $NF}'
}

requires() {
  grep -oE "require[[:space:]]*\(?[[:space:]]*['\"][^'\"]+['\"]" "$1" 2>/dev/null \
    | sed -E "s/^[^'\"]*['\"]//; s/['\"]$//" || true
}

manquants=()
while IFS= read -r lua; do
  while IFS= read -r nom; do
    [ -n "$nom" ] || continue
    base="$(normaliser "$nom")"
    if est_module_plugin "$base"; then
      if [ ! -f "$DEST/$base.lua" ]; then
        manquants+=("$base (requis par $(basename "$lua"))")
      fi
    fi
  done < <(requires "$lua")
done < <(find "$DEST" -type f -name '*.lua' -not -path "$DEST/moonscript/*")

if [ "${#manquants[@]}" -gt 0 ]; then
  log "modules locaux requis absents du paquet :"
  for m in "${manquants[@]}"; do echo "package-plugin:   - $m" >&2; done
  die "${#manquants[@]} module(s) requis manquant(s)"
fi

# Fichiers sans lesquels le chargeur ou le moteur ne peuvent pas démarrer.
FICHIERS_REQUIS=(
  main.lua _meta.lua
  score_main.lua score_main.moon score_main.lua.sha256
  score_engine.lua score_engine.moon score_engine.lua.sha256
  score_settings.lua score_settings.moon score_settings.lua.sha256
  score_viewer.lua score_viewer.moon score_viewer.lua.sha256
  moonscript.lua moonscript/init.lua moonscript/parse/slow.lua
  SOURCES.txt LICENSE-scoretk.txt NOTICE-scoretk.txt
)
for arch in "${SERVEURS[@]}"; do
  FICHIERS_REQUIS+=("bin/linux-$arch/scoretk-engrave-serve")
done
for abi in "${ABIS[@]}"; do
  FICHIERS_REQUIS+=("lib/$abi/libscoretk_ffi.so")
done
for rel in "${FICHIERS_REQUIS[@]}"; do
  [ -s "$DEST/$rel" ] || die "fichier d'exécution absent du paquet : $rel"
done

# --- Rapport ----------------------------------------------------------------

nb_fichiers="$(find "$DEST" -type f | wc -l | tr -d ' ')"
echo "package-plugin: paquet prêt dans $DEST ($nb_fichiers fichiers)"
find "$DEST" -type f -printf '%P\n' | LC_ALL=C sort
echo "package-plugin: taille totale : $(du -sh "$DEST" | cut -f1) ($(du -sb "$DEST" | cut -f1) octets)"

if [ -n "$ZIP" ]; then
  mkdir -p "$(dirname "$ZIP")"
  zip_abs="$(cd "$(dirname "$ZIP")" && pwd)/$(basename "$ZIP")"
  rm -f "$zip_abs"
  (
    cd "$stage"
    find score.koplugin -type f -exec touch -h -t 198001010000 {} +
    find score.koplugin -type f -print | LC_ALL=C sort \
      | TZ=UTC zip -X -q -D -@ "$zip_abs"
  )
  echo "package-plugin: zip prêt dans $zip_abs ($nb_fichiers fichiers, $(wc -c < "$zip_abs" | tr -d ' ') octets)"
fi
exit 0

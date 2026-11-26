#!/usr/bin/env bash
# Build a self-contained Kobo deployment directory for the Score plugin.
#
# Usage:
#   tools/install-kobo.sh [DEST]
#
# DEST defaults to a fresh directory under /tmp. It must not be inside the
# plugin (or any other) git repository: the deployment is never committed.
#
# The result contains everything the plugin needs on the device:
#   *.lua                    plugin sources
#   samples/                 bundled example score
#   bin/verovio-arm          cross-compiled Verovio (stripped)
#   verovio-data/            minimal Verovio resource subset (~6.5 MB)
#
# The script fails if bin/verovio-arm or any required resource is missing,
# and re-checks the produced tree before reporting success.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)
SOURCE_DATA="${PLUGIN_DIR}/vendor/verovio/data"
ARM_BINARY="${PLUGIN_DIR}/bin/verovio-arm"

if [ "$#" -ge 1 ] && [ -n "$1" ]; then
    DEST=$1
else
    DEST=$(mktemp -d /tmp/score.koplugin-kobo.XXXXXX)
fi

# Resolve DEST enough to reject a path inside the plugin repository.
DEST_PARENT=$(cd "$(dirname "${DEST}")" 2>/dev/null && pwd) || {
    echo "ERROR: cannot create destination parent for ${DEST}" >&2
    exit 1
}
DEST="${DEST_PARENT}/$(basename "${DEST}")"
case "${DEST}/" in
    "${PLUGIN_DIR}/"*)
        echo "ERROR: destination ${DEST} is inside the plugin repository" >&2
        echo "       choose a directory under /tmp or on the device" >&2
        exit 1
        ;;
esac

missing=0
require_file() {
    if [ ! -e "$1" ]; then
        echo "ERROR: missing $1" >&2
        missing=1
    fi
}
require_file "${ARM_BINARY}"
for file in \
    Bravura.css Bravura.xml Leipzig.css Leipzig.xml tuning-glyphnames.json \
    Bravura/E050.xml Leipzig/E050.xml text/Times.xml; do
    require_file "${SOURCE_DATA}/${file}"
done
for dir in Bravura Leipzig text; do
    if [ ! -d "${SOURCE_DATA}/${dir}" ]; then
        echo "ERROR: missing resource directory ${SOURCE_DATA}/${dir}" >&2
        missing=1
    fi
done
if [ "${missing}" -ne 0 ]; then
    echo "ERROR: cannot build a deployment without the ARM binary and its resources." >&2
    echo "       Build it with: ARCH=arm tools/build-verovio.sh" >&2
    echo "       Resources come from: git submodule update --init --depth 1 vendor/verovio" >&2
    exit 1
fi

echo "== deploying to ${DEST}"
mkdir -p "${DEST}/bin" "${DEST}/verovio-data" "${DEST}/samples"

# Plugin sources (including _meta.lua) and the sample opened by the menu;
# no documentation, tests or build tree.
cp -f "${PLUGIN_DIR}"/*.lua "${DEST}/"
cp -R "${PLUGIN_DIR}/samples/." "${DEST}/samples/"
cp -f "${ARM_BINARY}" "${DEST}/bin/verovio-arm"
chmod 755 "${DEST}/bin/verovio-arm"

# Minimal resource subset: Bravura is load-bearing at startup, Leipzig is the
# default font, `text/` holds the lyric/serif text fonts and the tuning table
# is read for transposition and instrument names.
cp -R \
    "${SOURCE_DATA}/Bravura" "${SOURCE_DATA}/Bravura.css" "${SOURCE_DATA}/Bravura.xml" \
    "${SOURCE_DATA}/Leipzig" "${SOURCE_DATA}/Leipzig.css" "${SOURCE_DATA}/Leipzig.xml" \
    "${SOURCE_DATA}/text" "${SOURCE_DATA}/tuning-glyphnames.json" \
    "${DEST}/verovio-data/"

# Re-check the produced tree: a truncated copy must not reach the device.
for file in \
    main.lua verovio.lua abc_parser.lua svg_renderer.lua _meta.lua \
    samples/ode_to_joy.abc \
    bin/verovio-arm verovio-data/Bravura/E050.xml verovio-data/Leipzig/E050.xml \
    verovio-data/Bravura.css verovio-data/Leipzig.css \
    verovio-data/text/Times.xml verovio-data/tuning-glyphnames.json; do
    if [ ! -e "${DEST}/${file}" ]; then
        echo "ERROR: deployment is incomplete: ${DEST}/${file} missing" >&2
        exit 1
    fi
done
if [ ! -x "${DEST}/bin/verovio-arm" ]; then
    echo "ERROR: ${DEST}/bin/verovio-arm is not executable" >&2
    exit 1
fi

echo "== result"
du -sh "${DEST}"
du -sh "${DEST}/bin/verovio-arm" "${DEST}/verovio-data"
echo "Deployment ready: ${DEST}"
echo "Copy it to the device, e.g. as koreader/plugins/score.koplugin/."

#!/usr/bin/env bash
# Build a Kobo deployment directory for the scoretk-based Score plugin.
#
# Usage:
#   SCORETK_ENGRAVE_KOBO_LIB=/path/to/arm/libscoretk_engrave_ffi.so \
#       tools/install-kobo.sh DEST [LIB]
#
# DEST is the target plugin directory (e.g. koreader/plugins/score.koplugin).
# The ARM library can also be passed as the second argument. Nothing is
# deployed to a device by this script.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

DEST=${1:-}
if [ -z "${DEST}" ]; then
    echo "ERROR: missing DEST (usage: tools/install-kobo.sh DEST [LIB])" >&2
    exit 1
fi
SRC_LIB=${2:-${SCORETK_ENGRAVE_KOBO_LIB:-}}
if [ -z "${SRC_LIB}" ]; then
    echo "ERROR: missing ARM library: pass it as second argument or set SCORETK_ENGRAVE_KOBO_LIB" >&2
    exit 1
fi
if [ ! -f "${SRC_LIB}" ]; then
    echo "ERROR: library not found: ${SRC_LIB}" >&2
    exit 1
fi
if [ ! -r "${SRC_LIB}" ]; then
    echo "ERROR: library is not readable: ${SRC_LIB}" >&2
    exit 1
fi

# Never overwrite the source tree with its own deployment.
DEST_PARENT=$(cd "$(dirname "${DEST}")" 2>/dev/null && pwd) || {
    echo "ERROR: cannot create destination parent for ${DEST}" >&2
    exit 1
}
DEST="${DEST_PARENT}/$(basename "${DEST}")"
case "${DEST}/" in
    "${PLUGIN_DIR}/tmp/"*) ;;  # ignored scratch space, used by the tests
    "${PLUGIN_DIR}/"*)
        echo "ERROR: destination ${DEST} is inside the plugin repository" >&2
        exit 1
        ;;
esac

echo "== deploying to ${DEST}"
mkdir -p "${DEST}/lib" "${DEST}/samples"
cp -f "${PLUGIN_DIR}"/*.lua "${DEST}/"
cp -R "${PLUGIN_DIR}/samples/." "${DEST}/samples/"
cp -f "${SRC_LIB}" "${DEST}/lib/libscoretk_engrave.so"
chmod 644 "${DEST}/lib/libscoretk_engrave.so"

# Re-check the produced tree: a truncated copy must not reach the device.
for file in main.lua score_ffi.lua score_viewer.lua _meta.lua \
            samples/ode_to_joy.abc samples/test_breaks_page.musicxml \
            lib/libscoretk_engrave.so; do
    if [ ! -s "${DEST}/${file}" ]; then
        echo "ERROR: deployment is incomplete: ${DEST}/${file} missing or empty" >&2
        exit 1
    fi
done

echo "== result"
du -sh "${DEST}"
du -sh "${DEST}/lib/libscoretk_engrave.so"
echo "Deployment ready: ${DEST}"
echo "Copy it to the device as koreader/plugins/score.koplugin/."

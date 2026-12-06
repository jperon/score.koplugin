#!/usr/bin/env bash
# Build a Kobo deployment directory for the scoretk-based Score plugin.
#
# Usage:
#   SCORETK_ENGRAVE_SERVE_KOBO=/path/to/scoretk-engrave-serve \
#       tools/install-kobo.sh DEST [SERVER]
#
# DEST is the target plugin directory (e.g. koreader/plugins/score.koplugin).
# The static musl helper can also be passed as the second argument. Nothing
# is deployed to a device by this script.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

DEST=${1:-}
if [ -z "${DEST}" ]; then
    echo "ERROR: missing DEST (usage: tools/install-kobo.sh DEST [SERVER])" >&2
    exit 1
fi
SRC_SERVER=${2:-${SCORETK_ENGRAVE_SERVE_KOBO:-$PLUGIN_DIR/bin/linux-armv7/scoretk-engrave-serve}}
if [ -z "${SRC_SERVER}" ]; then
    echo "ERROR: missing engraving server: pass it as second argument or set SCORETK_ENGRAVE_SERVE_KOBO" >&2
    exit 1
fi
if [ ! -f "${SRC_SERVER}" ]; then
    echo "ERROR: server not found: ${SRC_SERVER}" >&2
    exit 1
fi
if [ ! -r "${SRC_SERVER}" ]; then
    echo "ERROR: server is not readable: ${SRC_SERVER}" >&2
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
mkdir -p "${DEST}/bin/linux-armv7"
# The loader needs the .moon sources, their fingerprint sidecars and the
# embedded compiler as a fallback when a committed .lua is stale or missing.
cp -f "${PLUGIN_DIR}"/*.lua "${PLUGIN_DIR}"/*.moon \
      "${PLUGIN_DIR}"/*.lua.sha256 "${DEST}/"
rm -rf "${DEST}/moonscript"
cp -R "${PLUGIN_DIR}/moonscript" "${DEST}/"
cp -f "${SRC_SERVER}" "${DEST}/bin/linux-armv7/scoretk-engrave-serve"
chmod 755 "${DEST}/bin/linux-armv7/scoretk-engrave-serve"

# Re-check the produced tree: a truncated copy must not reach the device.
for file in main.lua score_main.lua score_main.moon score_main.lua.sha256 \
            score_engine.lua score_engine.lua.sha256 \
            score_settings.lua score_settings.lua.sha256 \
            score_viewer.lua score_viewer.lua.sha256 \
            moonscript.lua moonscript/init.lua moonscript/parse/slow.lua \
            _meta.lua bin/linux-armv7/scoretk-engrave-serve; do
    if [ ! -s "${DEST}/${file}" ]; then
        echo "ERROR: deployment is incomplete: ${DEST}/${file} missing or empty" >&2
        exit 1
    fi
done
if [ ! -x "${DEST}/bin/linux-armv7/scoretk-engrave-serve" ]; then
    echo "ERROR: ${DEST}/bin/linux-armv7/scoretk-engrave-serve is not executable" >&2
    exit 1
fi

echo "== result"
du -sh "${DEST}"
du -sh "${DEST}/bin/scoretk-engrave-serve"
echo "Deployment ready: ${DEST}"
echo "Copy it to the device as koreader/plugins/score.koplugin/."

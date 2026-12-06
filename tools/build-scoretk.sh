#!/usr/bin/env bash
# Build the engraving backends from the scoretk submodule into this plugin.
#
# Usage:
#   tools/build-scoretk.sh kobo|android|all
#
# kobo    -> bin/scoretk-engrave-serve (static musl, Kobo only)
# android -> lib/arm64-v8a/libscoretk_ffi.so, lib/armeabi-v7a/libscoretk_ffi.so
# all     -> both
#
# The scoretk scripts choose their own toolchains (musl target for Kobo, NDK
# through `nix develop .#android` for Android). Everything is started at the
# lowest CPU and I/O priority so a build never starves the desktop.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCORETK="$SCRIPT_DIR/scoretk"

case "${1:-}" in
    kobo|android|all) MODE=$1 ;;
    *)
        echo "Usage: $0 kobo|android|all" >&2
        exit 2
        ;;
esac

[ -f "$SCORETK/scripts/build-engrave-serve-kobo.sh" ] || {
    echo "scoretk submodule is missing or outdated: $SCORETK" >&2
    exit 1
}
[ -f "$SCORETK/scripts/build-ffi-android.sh" ] || {
    echo "scoretk submodule is missing or outdated: $SCORETK" >&2
    exit 1
}

run_low_priority() {
    nice -n 19 ionice -c3 "$@"
}

build_kobo() {
    echo "== building Kobo engraving server"
    (cd "$SCORETK" && run_low_priority scripts/build-engrave-serve-kobo.sh)
    local server="$SCORETK/target/armv7-unknown-linux-musleabihf/kobo/scoretk-engrave-serve"
    [ -x "$server" ] || { echo "server not found: $server" >&2; exit 1; }
    mkdir -p "$SCRIPT_DIR/bin"
    cp -f "$server" "$SCRIPT_DIR/bin/scoretk-engrave-serve"
    chmod 755 "$SCRIPT_DIR/bin/scoretk-engrave-serve"
    echo "== installed $SCRIPT_DIR/bin/scoretk-engrave-serve"
    file "$SCRIPT_DIR/bin/scoretk-engrave-serve"
}

build_android() {
    echo "== building Android FFI libraries"
    (cd "$SCORETK" && run_low_priority scripts/build-ffi-android.sh)
    local abi lib
    for abi in arm64-v8a armeabi-v7a; do
        lib="$SCORETK/target/android/$abi/libscoretk_ffi.so"
        [ -f "$lib" ] || { echo "library not found: $lib" >&2; exit 1; }
        mkdir -p "$SCRIPT_DIR/lib/$abi"
        cp -f "$lib" "$SCRIPT_DIR/lib/$abi/libscoretk_ffi.so"
        echo "== installed $SCRIPT_DIR/lib/$abi/libscoretk_ffi.so"
        file "$SCRIPT_DIR/lib/$abi/libscoretk_ffi.so"
    done
}

case "$MODE" in
    kobo) build_kobo ;;
    android) build_android ;;
    all) build_kobo; build_android ;;
esac

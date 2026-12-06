#!/usr/bin/env bash
# Build the engraving backends from the scoretk submodule into this plugin.
#
# Usage:
#   tools/build-scoretk.sh kobo|linux|linux-<arch>|android|android-<abi>|all
#
# kobo         -> bin/linux-armv7/scoretk-engrave-serve (current Kobo only)
# linux        -> bin/linux-<arch>/scoretk-engrave-serve for the four arches
# linux-<arch> -> one of armv7, aarch64, i686, x86_64 (handy to check a script)
# android      -> lib/<abi>/libscoretk_ffi.so for the four Android ABIs
# android-<abi>-> one of arm64-v8a, armeabi-v7a, x86, x86_64
# all          -> both full Linux and Android builds
#
# The plugin selects bin/linux-<arch>/ at runtime from `uname -m`, and
# lib/<abi>/ from android.abi (then uname -m, then LuaJIT's arch).
#
# Both scoretk scripts select their own toolchains: musl targets for Linux and
# NDK through `nix develop .#android` for Android. Everything is started at the
# lowest CPU and I/O priority so a build never starves the desktop.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCORETK="$SCRIPT_DIR/scoretk"

MODE=${1:-}
case "$MODE" in
    kobo|linux|android|all) ;;
    linux-armv7|linux-aarch64|linux-i686|linux-x86_64) ;;
    android-arm64-v8a|android-armeabi-v7a|android-x86|android-x86_64) ;;
    *)
        echo "Usage: $0 kobo|linux|linux-<arch>|android|android-<abi>|all" >&2
        exit 2
        ;;
esac

for script in scripts/build-engrave-serve-linux.sh scripts/build-ffi-android.sh; do
    [ -f "$SCORETK/$script" ] || {
        echo "scoretk submodule is missing or outdated: $SCORETK/$script" >&2
        exit 1
    }
done

run_low_priority() {
    nice -n 19 ionice -c3 "$@"
}

# The static Linux script puts each binary in the Cargo target directory named
# after its Rust triple; the plugin's runtime layout is bin/linux-<arch>/.
linux_triple() {
    case "$1" in
        armv7)   echo armv7-unknown-linux-musleabihf ;;
        aarch64) echo aarch64-unknown-linux-musl ;;
        i686)    echo i686-unknown-linux-musl ;;
        x86_64)  echo x86_64-unknown-linux-musl ;;
        *) echo "unknown Linux architecture: $1" >&2; exit 2 ;;
    esac
}

build_linux_arch() {
    local arch="$1" triple server dest
    triple=$(linux_triple "$arch")
    echo "== building static Linux engraving server for $arch ($triple)"
    (cd "$SCORETK" && run_low_priority scripts/build-engrave-serve-linux.sh "$arch")
    server="$SCORETK/target/$triple/release/scoretk-engrave-serve"
    [ -x "$server" ] || { echo "server not found: $server" >&2; exit 1; }
    dest="$SCRIPT_DIR/bin/linux-$arch/scoretk-engrave-serve"
    mkdir -p "$(dirname "$dest")"
    cp -f "$server" "$dest"
    chmod 755 "$dest"
    echo "== installed $dest"
    file "$dest"
}

build_linux() {
    local arch
    for arch in armv7 aarch64 i686 x86_64; do
        build_linux_arch "$arch"
    done
}

# For a single ABI the submodule script has no filter, so drive the same cargo
# profile/target/linker it uses directly. Everything still runs through
# `nix develop .#android` and at the lowest CPU and I/O priority.
android_target() {
    case "$1" in
        arm64-v8a)    echo aarch64-linux-android ;;
        armeabi-v7a)  echo armv7-linux-androideabi ;;
        x86)          echo i686-linux-android ;;
        x86_64)       echo x86_64-linux-android ;;
        *) echo "unknown Android ABI: $1" >&2; exit 2 ;;
    esac
}

android_linker() {
    case "$1" in
        arm64-v8a)    echo aarch64-linux-android21-clang ;;
        armeabi-v7a)  echo armv7a-linux-androideabi21-clang ;;
        x86)          echo i686-linux-android21-clang ;;
        x86_64)       echo x86_64-linux-android21-clang ;;
        *) echo "unknown Android ABI: $1" >&2; exit 2 ;;
    esac
}

build_android_abi() {
    local abi="$1" target linker lib dest
    target=$(android_target "$abi")
    linker=$(android_linker "$abi")
    echo "== building Android FFI library for $abi ($target)"
    (cd "$SCORETK" && run_low_priority nix develop .#android -c bash -c '
set -euo pipefail
abi=$1 target=$2 linker=$3
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}" RUSTUP_AUTO_INSTALL=0
ndk="${ANDROID_NDK_HOME:?}/toolchains/llvm/prebuilt/linux-x86_64/bin"
env_key="CARGO_TARGET_$(printf "%s" "$target" | tr "a-z-" "A-Z_")_LINKER"
export "$env_key=$ndk/$linker"
cargo build --profile android -p scoretk-ffi --target "$target"
built="target/$target/android/libscoretk_ffi.so"
[ -f "$built" ] || { echo "library not found: $built" >&2; exit 1; }
' bash "$abi" "$target" "$linker")
    lib="$SCORETK/target/$target/android/libscoretk_ffi.so"
    [ -f "$lib" ] || { echo "library not found: $lib" >&2; exit 1; }
    dest="$SCRIPT_DIR/lib/$abi/libscoretk_ffi.so"
    mkdir -p "$(dirname "$dest")"
    cp -f "$lib" "$dest"
    echo "== installed $dest"
    file "$dest"
}

build_android() {
    echo "== building Android FFI libraries for four ABIs"
    (cd "$SCORETK" && run_low_priority scripts/build-ffi-android.sh)
    local abi lib dest
    for abi in arm64-v8a armeabi-v7a x86 x86_64; do
        lib="$SCORETK/target/android/$abi/libscoretk_ffi.so"
        [ -f "$lib" ] || { echo "library not found: $lib" >&2; exit 1; }
        dest="$SCRIPT_DIR/lib/$abi/libscoretk_ffi.so"
        mkdir -p "$(dirname "$dest")"
        cp -f "$lib" "$dest"
        echo "== installed $dest"
        file "$dest"
    done
}

case "$MODE" in
    kobo) build_linux_arch armv7 ;;
    linux) build_linux ;;
    linux-*) build_linux_arch "${MODE#linux-}" ;;
    android) build_android ;;
    android-*) build_android_abi "${MODE#android-}" ;;
    all) build_linux; build_android ;;
esac

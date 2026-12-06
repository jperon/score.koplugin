#!/usr/bin/env bash
# Build every engraving backend embedded in the plugin, exactly once:
#   bin/linux-<arch>/scoretk-engrave-serve  (armv7, aarch64, i686, x86_64 ;
#                                           static musl, via `nix develop`
#                                           and rust-lld, no cross gcc/zig)
#   lib/<abi>/libscoretk_ffi.so             (arm64-v8a, armeabi-v7a, x86,
#                                           x86_64 ; NDK API 21 via
#                                           `nix develop .#android`)
#
# Usage : tools/build-all.sh
#
# The actual work is in tools/build-scoretk.sh, which drives the scripts of
# the scoretk submodule at the lowest CPU and I/O priority. Nix must be on
# PATH (the release workflow installs it with cachix/install-nix-action).
# Nothing is patched in the submodule.
set -euo pipefail

RACINE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$RACINE"

log() { echo "build-all: $*" >&2; }
die() { echo "build-all: erreur: $*" >&2; exit 1; }

[ -f tools/build-scoretk.sh ] || die "tools/build-scoretk.sh introuvable"
[ -f scoretk/scripts/build-engrave-serve-linux.sh ] \
  || die "sous-module scoretk absent ou périmé (git submodule update --init)"
[ -f scoretk/scripts/build-ffi-android.sh ] \
  || die "sous-module scoretk absent ou périmé (git submodule update --init)"

log "construction des quatre serveurs Linux et des quatre bibliothèques Android"
bash tools/build-scoretk.sh all

# Fail here rather than shipping a partial appstore zip if a build was skipped.
for arch in armv7 aarch64 i686 x86_64; do
    dest="bin/linux-$arch/scoretk-engrave-serve"
    [ -s "$dest" ] && [ -x "$dest" ] || die "serveur absent ou non exécutable : $dest"
    log "$arch : $(stat -c %s "$dest") octets"
done
for abi in arm64-v8a armeabi-v7a x86 x86_64; do
    dest="lib/$abi/libscoretk_ffi.so"
    [ -s "$dest" ] || die "bibliothèque absente : $dest"
    log "$abi : $(stat -c %s "$dest") octets"
done

log "les huit binaires sont prêts dans bin/ et lib/"

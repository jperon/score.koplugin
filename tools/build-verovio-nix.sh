#!/usr/bin/env bash
# Build Verovio 6.4.1 with Nix: host x86_64, or ARMv7 hard-float static musl.
#
#   tools/build-verovio-nix.sh host        # -> bin/verovio-nix-host
#   tools/build-verovio-nix.sh arm         # -> bin/verovio-arm-static
#   tools/build-verovio-nix.sh all         # both, default output names
#   tools/build-verovio-nix.sh --dry-run arm  # evaluate only, no compilation
#
# The ARM static variant is an OPTIONAL replacement for the default
# `bin/verovio-arm` (glibc, dynamically linked to libc/libm). It is never
# selected automatically: see `use_static_verovio` in tools/README.md.
#
# Everything is written below the plugin directory:
#   build-nix/          build scratch and copied sources (gitignored)
#   bin/                stripped binaries (gitignored)
# `vendor/verovio` is only read, never modified.
#
# Environment:
#   NIXPKGS    pinned nixpkgs source          (default below)
#   VENDOR     Verovio source tree            (default vendor/verovio)
#   BUILD_DIR  scratch directory              (default build-nix)
#   OUT        full output path for host/arm  (default bin/…)
#   STRIP_BIN  strip program                  (default strip)
#   DRY_RUN=1  same as --dry-run
#
# Prerequisites: nix, plus cmake and ninja on PATH (the derivation uses its
# own copies, but the check is explicit so a missing tool is reported before
# a long build). On NixOS: nix-shell -p cmake ninja --run ./tools/build-verovio-nix.sh arm
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)

# Pinned nixpkgs: `github:NixOS/nixpkgs` does not evaluate offline.
NIXPKGS=${NIXPKGS:-/nix/store/s9ai2k29jw25mk3xnbvl0j233ybc9rrm-source}
VENDOR=${VENDOR:-${PLUGIN_DIR}/vendor/verovio}
BUILD_DIR=${BUILD_DIR:-${PLUGIN_DIR}/build-nix}
SRC=${BUILD_DIR}/verovio-src
STRIP_BIN=${STRIP_BIN:-strip}
DRY_RUN=${DRY_RUN:-0}

usage() {
    sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

check_nix() {
    require_cmd nix
    [ -d "${NIXPKGS}" ] || die "pinned nixpkgs not found: ${NIXPKGS} (set NIXPKGS)"
}

# cmake/ninja are not called directly: the derivation uses its own. They are
# still required so a missing toolchain is reported before a long build.
check_build_tools() {
    require_cmd cmake
    require_cmd ninja
}

# Copies the submodule sources out of vendor/ so no build artefact can ever
# land next to the gitlink. .git/.gitmodules are dropped: the Nix source hash
# must only depend on the tracked files.
prepare_sources() {
    [ -d "${VENDOR}/cmake" ] || die "Verovio sources not found in ${VENDOR} (git submodule update --init vendor/verovio)"
    mkdir -p "${BUILD_DIR}"
    rm -rf "${SRC}.new"
    cp -a "${VENDOR}" "${SRC}.new"
    rm -rf "${SRC}.new/.git" "${SRC}.new/.gitmodules"
    rm -rf "${SRC}"
    mv "${SRC}.new" "${SRC}"
}

# Nix expression shared by both targets. `src` is passed with --argstr, so
# the generated files contain no absolute /tmp path and are byte identical on
# every run: the derivation hash is stable and `nix build` reuses its store
# output instead of recompiling.
write_host_nix() {
    cat > "${BUILD_DIR}/host.nix" <<'NIX'
{ src }:
let pkgs = import <nixpkgs> { };
in pkgs.stdenv.mkDerivation {
  pname = "verovio-nix-host"; version = "6.4.1";
  src = builtins.path {
    path = src;
    name = "verovio-6.4.1-source";
    filter = p: _t:
      let base = baseNameOf p; in
      !(base == ".git" || base == ".gitmodules"
        || base == "build-host" || base == "build-arm" || base == "build-nix");
  };
  nativeBuildInputs = with pkgs; [ cmake ninja git ];
  dontUseCmakeConfigure = true;
  # Kept trim: Humdrum/GABC/compressed MusicXML are unused. MEI, MusicXML
  # and ABC stay enabled, SVG is the only output.
  configurePhase = ''
    cmake -S cmake -B build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DNO_HUMDRUM_SUPPORT=ON -DNO_GABC_SUPPORT=ON -DNO_MXL_SUPPORT=ON
  '';
  buildPhase = "ninja -C build -j\"$NIX_BUILD_CORES\"";
  doCheck = false;
  installPhase = ''
    mkdir -p $out/bin
    cp $(find build -maxdepth 2 -name verovio -type f | head -1) $out/bin/
  '';
}
NIX
}

write_arm_nix() {
    cat > "${BUILD_DIR}/arm.nix" <<'NIX'
{ src }:
let
  pkgs = import <nixpkgs> { };
  # pkgsStatic gives an armv7l-unknown-linux-musleabihf triplet: fully static
  # binary, no GLIBC_ symbol at all.
  cross = pkgs.pkgsCross.armv7l-hf-multiplatform.pkgsStatic;
in cross.stdenv.mkDerivation {
  pname = "verovio-arm-static"; version = "6.4.1";
  src = builtins.path {
    path = src;
    name = "verovio-6.4.1-source";
    filter = p: _t:
      let base = baseNameOf p; in
      !(base == ".git" || base == ".gitmodules"
        || base == "build-host" || base == "build-arm" || base == "build-nix");
  };
  # Native tools on purpose: the pkgsStatic cmake 4.1.6 fails at bootstrap
  # ("Unknown argument --disable-shared").
  nativeBuildInputs = with pkgs; [ cmake ninja git ];
  dontUseCmakeConfigure = true;
  configurePhase = ''
    P=${cross.stdenv.cc.targetPrefix}
    # The nixpkgs cmake hook does not set CMAKE_SYSTEM_NAME for this cross
    # target, so the toolchain file below is explicit. -fpermissive is needed
    # for editortoolkit_cmn.cpp:730, where `return NULL` in a bool function is
    # rejected by gcc musl-static (NULL = nullptr); output is unaffected.
    cat > toolchain.cmake <<TOOLCHAIN
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR armv7l)
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
set(CMAKE_C_COMPILER ''${P}cc)
set(CMAKE_CXX_COMPILER ''${P}c++)
set(CMAKE_AR ''${P}ar)
set(CMAKE_RANLIB ''${P}ranlib)
set(CMAKE_STRIP ''${P}strip)
set(CMAKE_EXE_LINKER_FLAGS_INIT "-static")
set(CMAKE_C_FLAGS_INIT "-O2 -static")
set(CMAKE_CXX_FLAGS_INIT "-O2 -static -fpermissive")
TOOLCHAIN
    cmake -S cmake -B build -G Ninja \
      -DCMAKE_TOOLCHAIN_FILE=$PWD/toolchain.cmake \
      -DCMAKE_BUILD_TYPE=Release \
      -DNO_HUMDRUM_SUPPORT=ON -DNO_GABC_SUPPORT=ON -DNO_MXL_SUPPORT=ON
  '';
  buildPhase = "ninja -C build -j\"$NIX_BUILD_CORES\"";
  doCheck = false;
  installPhase = ''
    mkdir -p $out/bin
    cp $(find build -maxdepth 2 -name verovio -type f | head -1) $out/bin/
  '';
}
NIX
}

# Builds one target. In dry-run mode only evaluates and prints the planned
# derivation path, so the recipe can be checked without a 55 min compile.
build_target() {
    local kind=$1 nixfile=$2 link=$3 built=$4 out=$5
    local -a args=(--impure -I "nixpkgs=${NIXPKGS}" -f "${nixfile}" --argstr src "${SRC}")
    if [ "${DRY_RUN}" = 1 ]; then
        echo "== dry-run ${kind}: ${nixfile}"
        nix build "${args[@]}" --dry-run
        return 0
    fi
    echo "== building ${kind}"
    nix build "${args[@]}" --out-link "${link}" -L
    [ -x "${built}" ] || die "${kind} build produced no verovio binary (${built})"
    install_binary "${kind}" "${built}" "${out}"
}

install_binary() {
    local kind=$1 built=$2 out=$3
    mkdir -p "$(dirname "${out}")"
    cp -f "${built}" "${out}"
    chmod u+w "${out}"
    if command -v "${STRIP_BIN}" >/dev/null 2>&1; then
        "${STRIP_BIN}" "${out}"
    else
        echo "WARNING: ${STRIP_BIN} not found, binary left unstripped" >&2
    fi
    if command -v file >/dev/null 2>&1; then file "${out}"; fi
    ls -la "${out}"
    if [ "${kind}" = arm ]; then verify_arm "${out}"; fi
}

# Fails loudly if the static promise does not hold: a dynamic dependency or a
# GLIBC_ symbol would defeat the whole point of this variant.
verify_arm() {
    local out=$1
    command -v readelf >/dev/null 2>&1 || return 0
    local needed glibc
    needed=$(readelf -d "${out}" | grep -c NEEDED || true)
    glibc=$(readelf --version-info "${out}" | grep -o 'GLIBC_[0-9.]*' | sort -u || true)
    [ "${needed}" -eq 0 ] || die "ARM binary is not static: $(readelf -d "${out}" | grep NEEDED)"
    [ -z "${glibc}" ] || die "ARM binary references GLIBC symbols: ${glibc}"
}

default_out() {
    case "$1" in
        host) echo "${PLUGIN_DIR}/bin/verovio-nix-host" ;;
        arm)  echo "${PLUGIN_DIR}/bin/verovio-arm-static" ;;
        *) die "no default output for $1" ;;
    esac
}

CMD=""
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -n|--dry-run) DRY_RUN=1; shift ;;
        host|arm|all|clean)
            [ -z "${CMD}" ] || die "only one subcommand allowed (got ${CMD} and $1)"
            CMD=$1; shift ;;
        --) shift; break ;;
        -*) die "unknown option: $1 (try --help)" ;;
        *)
            [ -n "${CMD}" ] || die "unknown subcommand: $1 (try --help)"
            break ;;
    esac
done
CMD=${CMD:-all}
OUT=${OUT:-}
if [ $# -gt 0 ]; then
    [ -z "${OUT}" ] || die "output path given twice (OUT and argument)"
    OUT=$1; shift
fi
[ $# -eq 0 ] || die "too many arguments: $*"
if [ "${CMD}" = all ] && [ -n "${OUT}" ]; then
    die "OUT applies to host or arm, not to all"
fi

if [ "${CMD}" = clean ]; then
    rm -rf "${BUILD_DIR}"
    echo "removed ${BUILD_DIR}"
    exit 0
fi

check_nix
[ "${DRY_RUN}" = 1 ] || check_build_tools
prepare_sources
write_host_nix
write_arm_nix

case "${CMD}" in
    host)
        build_target host "${BUILD_DIR}/host.nix" \
            "${BUILD_DIR}/result-host" "${BUILD_DIR}/result-host/bin/verovio" \
            "${OUT:-$(default_out host)}"
        ;;
    arm)
        build_target arm "${BUILD_DIR}/arm.nix" \
            "${BUILD_DIR}/result-arm" "${BUILD_DIR}/result-arm/bin/verovio" \
            "${OUT:-$(default_out arm)}"
        ;;
    all)
        build_target host "${BUILD_DIR}/host.nix" \
            "${BUILD_DIR}/result-host" "${BUILD_DIR}/result-host/bin/verovio" \
            "$(default_out host)"
        build_target arm "${BUILD_DIR}/arm.nix" \
            "${BUILD_DIR}/result-arm" "${BUILD_DIR}/result-arm/bin/verovio" \
            "$(default_out arm)"
        ;;
    *) die "unknown subcommand: ${CMD}" ;;
esac

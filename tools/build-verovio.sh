#!/usr/bin/env bash
# Build Verovio (SVG renderer) for the host or cross-compiled for Kobo (ARMv7).
#
# Usage:
#   tools/build-verovio.sh                 # host build -> build-host/verovio
#   ARCH=arm tools/build-verovio.sh        # Kobo build -> bin/verovio-arm
#
# Tunables (environment):
#   ARCH=host|arm        target architecture                    (default: host)
#   CC / CXX             cross compilers (ARCH=arm only)
#   SYSROOT              cross sysroot (ARCH=arm only)
#   JOBS                 parallel jobs                          (default: nproc-1)
#   OUT                  output binary path
#   VENDOR               verovio source tree                    (default: vendor/verovio)
#
# The script is idempotent: re-running reconfigure and rebuilds incrementally.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(cd "${SCRIPT_DIR}/.." && pwd)
cd "${PLUGIN_DIR}"

ARCH=${ARCH:-host}
VENDOR=${VENDOR:-${PLUGIN_DIR}/vendor/verovio}
JOBS=${JOBS:-$(( $(nproc) > 1 ? $(nproc) - 1 : 1 ))}

# Size-reducing / dependency-reducing options:
#   NO_DARMS_SUPPORT    : DARMS (medieval notation input) not needed
#   NO_PAE_SUPPORT      : Plaine & Easie input not needed (we feed ABC)
#   NO_GABC_SUPPORT     : GABC/chant input not needed
#   NO_HUMDRUM_SUPPORT  : Humdrum **kern input/output not needed
#   NO_MXL_SUPPORT      : compressed MusicXML (.mxl, needs inflate) not needed
#   NO_RUNTIME          : real-time clock/runtime support not needed (default)
#   MUSICXML_DEFAULT_HUMDRUM=OFF : no implicit humdrum conversion
#   BUILD_AS_LIBRARY=OFF : command-line tool only
# Kept enabled: MEI (native format), MusicXML, ABC, SVG output.
# NO_EDIT_SUPPORT is intentionally NOT enabled: Verovio 6.4.1 does not build
# with it (editor sources still compiled, headers stripped).
CMAKE_OPTS=(
    -DCMAKE_BUILD_TYPE=Release
    -DNO_DARMS_SUPPORT=ON
    -DNO_PAE_SUPPORT=ON
    -DNO_GABC_SUPPORT=ON
    -DNO_HUMDRUM_SUPPORT=ON
    -DNO_MXL_SUPPORT=ON
    -DNO_RUNTIME=ON
    -DMUSICXML_DEFAULT_HUMDRUM=OFF
    -DBUILD_AS_LIBRARY=OFF
)

if [ "${ARCH}" = "arm" ]; then
    CC=${CC:-arm-kobo-linux-gnueabihf-gcc}
    CXX=${CXX:-arm-kobo-linux-gnueabihf-g++}
    : "${SYSROOT:=}"
    BUILD_DIR=${BUILD_DIR:-${PLUGIN_DIR}/build-arm}
    OUT=${OUT:-${PLUGIN_DIR}/bin/verovio-arm}

    CMAKE_OPTS+=(
        -DCMAKE_SYSTEM_NAME=Linux
        -DCMAKE_SYSTEM_PROCESSOR=arm
        -DCMAKE_C_COMPILER="${CC}"
        -DCMAKE_CXX_COMPILER="${CXX}"
        -DCMAKE_BUILD_TYPE=MinSizeRel
        -DCMAKE_C_FLAGS="-march=armv7-a -mtune=cortex-a8 -mfpu=neon -mfloat-abi=hard -ffunction-sections -fdata-sections"
        -DCMAKE_CXX_FLAGS="-march=armv7-a -mtune=cortex-a8 -mfpu=neon -mfloat-abi=hard -ffunction-sections -fdata-sections"
        -DCMAKE_EXE_LINKER_FLAGS="-static-libstdc++ -static-libgcc -Wl,--gc-sections -Wl,-O1"
    )
    if [ -n "${SYSROOT}" ]; then
        CMAKE_OPTS+=(
            -DCMAKE_SYSROOT="${SYSROOT}"
            -DCMAKE_FIND_ROOT_PATH="${SYSROOT}"
            -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER
            -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY
            -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY
        )
    fi
    # Optional CMake build wrapper: cmake may only be available in a nix shell,
    # in which case pass CMAKE="nix-shell -p cmake ninja gcc --run 'cmake ...'"
    CMAKE_CMD=${CMAKE:-cmake}
    GENERATOR=${GENERATOR:--G Ninja}
else
    BUILD_DIR=${BUILD_DIR:-${PLUGIN_DIR}/build-host}
    OUT=${OUT:-${PLUGIN_DIR}/build-host/verovio}
    CMAKE_OPTS+=(
        -DCMAKE_CXX_FLAGS="-ffunction-sections -fdata-sections"
        -DCMAKE_EXE_LINKER_FLAGS="-Wl,--gc-sections"
    )
    CMAKE_CMD=${CMAKE:-cmake}
    GENERATOR=${GENERATOR:--G Ninja}
fi

echo "== configuring ${ARCH} build in ${BUILD_DIR}"
${CMAKE_CMD} -S "${VENDOR}/cmake" -B "${BUILD_DIR}" ${GENERATOR} "${CMAKE_OPTS[@]}"

echo "== building with ${JOBS} jobs"
${CMAKE_CMD} --build "${BUILD_DIR}" -j "${JOBS}"

BUILT="${BUILD_DIR}/verovio"
[ -x "${BUILT}" ] || { echo "ERROR: ${BUILT} not produced" >&2; exit 1; }

# STRIP_BIN (not STRIP: nix shells export a host STRIP) selects the strip tool.
STRIP_BIN=${STRIP_BIN:-}
if [ -z "${STRIP_BIN}" ]; then
    if [ "${ARCH}" = "arm" ]; then
        # Derive strip from the cross compiler path/prefix when possible.
        case "${CC}" in
            *gcc) STRIP_BIN="${CC%gcc}strip" ;;
            *)    STRIP_BIN=strip ;;
        esac
        command -v "${STRIP_BIN}" >/dev/null 2>&1 || \
            [ -x "${STRIP_BIN}" ] || STRIP_BIN=strip
    else
        STRIP_BIN=strip
    fi
fi

echo "== strip -> ${OUT}"
mkdir -p "$(dirname "${OUT}")"
cp -f "${BUILT}" "${OUT}"
"${STRIP_BIN}" "${OUT}"

echo "== result"
if command -v file >/dev/null 2>&1; then
    file "${OUT}"
else
    # 'file' is not always installed (e.g. minimal nix shells); readelf works.
    readelf -h "${OUT}" | sed -n '2,5p'
fi
ls -la "${OUT}"

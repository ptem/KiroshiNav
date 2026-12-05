#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK_DIR="${SCRIPT_DIR}/RED4ext.SDK"
OUT_DIR="${SCRIPT_DIR}/build"
OUT_DLL="${OUT_DIR}/KNProf.dll"

if [[ ! -d "${SDK_DIR}/include/RED4ext" ]]; then
    echo "error: RED4ext.SDK headers not found at ${SDK_DIR}" >&2
    echo "Clone with: git clone --depth 1 https://github.com/WopsS/RED4ext.SDK.git ${SDK_DIR}" >&2
    exit 1
fi

mkdir -p "${OUT_DIR}"

find_mingw_cxx() {
    if command -v x86_64-w64-mingw32-g++ >/dev/null 2>&1; then
        command -v x86_64-w64-mingw32-g++
        return 0
    fi
    local cand
    cand="$(ls -d /nix/store/*x86_64-w64-mingw32-gcc-wrapper*/bin/x86_64-w64-mingw32-g++ 2>/dev/null | head -n 1 || true)"
    if [[ -n "${cand}" && -x "${cand}" ]]; then
        echo "${cand}"
        return 0
    fi
    return 1
}

find_mcfgthread_flags() {
    local inc lib
    inc="$(ls -d /nix/store/*mcfgthread-x86_64-w64-mingw32*-dev/include 2>/dev/null | head -n 1 || true)"
    lib="$(ls -d /nix/store/*mcfgthread-x86_64-w64-mingw32*/lib 2>/dev/null | grep -v -- '-dev/lib$' | head -n 1 || true)"
    if [[ -n "${inc}" ]]; then
        MCF_INC="-isystem ${inc}"
    else
        MCF_INC=""
    fi
    if [[ -n "${lib}" ]]; then
        MCF_LIB="-L${lib}"
    else
        MCF_LIB=""
    fi
}

compile_with() {
    local cxx="$1"
    find_mcfgthread_flags
    # shellcheck disable=SC2086
    "${cxx}" -std=c++23 -O2 -shared -static \
        -DNOMINMAX \
        -Wno-invalid-offsetof \
        -I"${SCRIPT_DIR}/compat_inc" \
        -I"${SDK_DIR}/include" \
        ${MCF_INC} ${MCF_LIB} \
        -fno-rtti -fno-threadsafe-statics \
        -Wl,--kill-at -s \
        "${SCRIPT_DIR}/kn_prof.cpp" \
        -o "${OUT_DLL}" \
        -lkernel32 -luser32
}

if CXX_BIN="$(find_mingw_cxx)"; then
    compile_with "${CXX_BIN}"
else
    nix --extra-experimental-features "nix-command flakes" \
        shell nixpkgs#pkgsCross.mingwW64.stdenv.cc \
        -c bash -c "$(declare -f find_mcfgthread_flags compile_with); OUT_DLL='${OUT_DLL}' SDK_DIR='${SDK_DIR}' SCRIPT_DIR='${SCRIPT_DIR}' compile_with x86_64-w64-mingw32-g++"
fi

echo "Built ${OUT_DLL} ($(wc -c < "${OUT_DLL}") bytes)"

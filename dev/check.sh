#!/usr/bin/env bash
set -euo pipefail

# Single local verification gate for KiroshiNav.
# Runs:
#   1. LuaJIT unit & geometry test suite (tests/verify_route.lua)
#   2. 7-bit ASCII check across src/*.lua and dev/*.lua
#   3. Out-of-game perf limits check (dev/perf_suite.lua --check=dev/perf_baseline.json)
#   4. Multi-resolution snapshot & rasterizer invariant check (dev/render_snapshots.lua --res=all --no-images --check)
#   5. Dry-run release zip build + offline release hygiene/safety scan (dev/scan_release.sh --offline)
#
# Usage: ./dev/check.sh [--frames=250]

FRAMES=250
for a in "$@"; do
    case "${a}" in
        --frames=*) FRAMES="${a#--frames=}" ;;
    esac
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

find_luajit() {
    if command -v luajit >/dev/null 2>&1; then command -v luajit; return 0; fi
    local cand
    cand="$(ls -d /nix/store/*-luajit-*/bin/luajit 2>/dev/null | head -n 1 || true)"
    if [[ -n "${cand}" && -x "${cand}" ]]; then echo "${cand}"; return 0; fi
    echo "error: luajit not found" >&2
    exit 1
}
LUAJIT="$(find_luajit)"

echo "================================================================================"
echo "[1/5] Unit & geometry test suite (verify_profiles, verify_route, verify_native_ui)"
echo "================================================================================"
TMP_TEST_DIR="$(mktemp -d)"
(cd "${TMP_TEST_DIR}" && "${LUAJIT}" "${REPO_ROOT}/tests/verify_profiles.lua" "${REPO_ROOT}/src")
rm -rf "${TMP_TEST_DIR}"
"${LUAJIT}" tests/verify_route.lua
"${LUAJIT}" tests/verify_native_ui.lua

echo ""
echo "================================================================================"
echo "[2/5] 7-bit ASCII check (src/*.lua and dev/*.lua)"
echo "================================================================================"
NON_ASCII="$(grep -Pn '[^\x00-\x7F]' src/*.lua dev/*.lua 2>/dev/null || true)"
if [[ -n "${NON_ASCII}" ]]; then
    echo "FAIL: non-ASCII characters found:"
    printf '%s\n' "${NON_ASCII}"
    exit 1
fi
echo "ASCII_CHECK_OK: all src/*.lua and dev/*.lua files are strictly 7-bit ASCII"

echo ""
echo "================================================================================"
echo "[3/5] Out-of-game perf limits check (dev/perf_baseline.json)"
echo "================================================================================"
if [[ -f dev/perf_baseline.json ]]; then
    "${LUAJIT}" dev/perf_suite.lua --frames="${FRAMES}" --check=dev/perf_baseline.json
else
    echo "WARN: dev/perf_baseline.json not found yet; running perf_suite without limit check"
    "${LUAJIT}" dev/perf_suite.lua --frames="${FRAMES}"
fi

echo ""
echo "================================================================================"
echo "[4/5] Multi-resolution snapshot & geometry invariant check (1080p, 1440p, 3440x1440)"
echo "================================================================================"
"${LUAJIT}" dev/render_snapshots.lua --res=all --no-images --check

echo ""
echo "================================================================================"
echo "[5/5] Dry-run release package + offline safety scan"
echo "================================================================================"
TMP_PKG="$(mktemp -d)"
trap 'rm -rf "${TMP_PKG}"' EXIT
./scripts/package.sh --no-test --out "${TMP_PKG}" "check"

echo ""
echo "================================================================================"
echo "ALL_CHECKS_PASSED"
echo "================================================================================"

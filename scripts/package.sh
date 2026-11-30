#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || -z "$1" ]]; then
    echo "usage: $0 <version>  (e.g. 0.1.1)" >&2
    exit 1
fi

VERSION="$1"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${REPO_ROOT}/dist"
OUT_ZIP="${DIST_DIR}/KiroshiNav-${VERSION}.zip"

if ! command -v zip >/dev/null 2>&1; then
    echo "error: zip not found on PATH." >&2
    exit 1
fi

"${REPO_ROOT}/scripts/test.sh"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

MOD_STAGE="${STAGE_DIR}/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav"
AXL_STAGE="${STAGE_DIR}/red4ext/plugins/AudioXL/sounds/KiroshiNav"
mkdir -p "${MOD_STAGE}" "${AXL_STAGE}" "${DIST_DIR}"

cp "${REPO_ROOT}"/src/*.lua "${MOD_STAGE}/"
cp "${REPO_ROOT}/audioxl/sounds.json" "${REPO_ROOT}/audioxl/chip_osc.wav" "${AXL_STAGE}/"

rm -f "${OUT_ZIP}"
(cd "${STAGE_DIR}" && zip -r -9 -q "${OUT_ZIP}" bin red4ext)

echo "Built ${OUT_ZIP}:"
unzip -l "${OUT_ZIP}" 2>/dev/null || zipinfo "${OUT_ZIP}"

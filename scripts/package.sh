#!/usr/bin/env bash
set -euo pipefail

RUN_TESTS=true
RUN_VT_SCAN=false
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${REPO_ROOT}/dist"
VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-test) RUN_TESTS=false; shift ;;
        --scan) RUN_VT_SCAN=true; shift ;;
        --out) DIST_DIR="$2"; shift 2 ;;
        --out=*) DIST_DIR="${1#--out=}"; shift ;;
        -h|--help)
            echo "usage: $0 [--no-test] [--scan] [--out DIR] <version>  (e.g. 0.3.4)" >&2
            exit 0
            ;;
        *)
            if [[ -z "${VERSION}" ]]; then
                VERSION="$1"
            else
                echo "error: unexpected argument: $1" >&2
                exit 1
            fi
            shift
            ;;
    esac
done

if [[ -z "${VERSION}" ]]; then
    echo "usage: $0 [--no-test] [--scan] [--out DIR] <version>  (e.g. 0.3.4)" >&2
    exit 1
fi

OUT_ZIP="${DIST_DIR}/KiroshiNav-${VERSION}.zip"

if ! command -v zip >/dev/null 2>&1; then
    echo "error: zip not found on PATH." >&2
    exit 1
fi

if [[ "${RUN_TESTS}" == true ]]; then
    "${REPO_ROOT}/scripts/test.sh"
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

MOD_STAGE="${STAGE_DIR}/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav"
REDS_STAGE="${STAGE_DIR}/r6/scripts/KiroshiNav"
AXL_STAGE="${STAGE_DIR}/red4ext/plugins/AudioXL/sounds/KiroshiNav"
mkdir -p "${MOD_STAGE}" "${REDS_STAGE}" "${AXL_STAGE}" "${DIST_DIR}"

cp "${REPO_ROOT}"/src/*.lua "${MOD_STAGE}/"
cp "${REPO_ROOT}"/r6/scripts/KiroshiNav/*.reds "${REDS_STAGE}/"
cp "${REPO_ROOT}/audioxl/sounds.json" "${REPO_ROOT}/audioxl/chip_osc.wav" "${AXL_STAGE}/"

# Guard: never ship local-only dev profiling/debug modules in release archives.
for forbidden in kn_dev.lua kn_prof.lua kn_geom_debug.lua kn_repro.lua json_util.lua KNProf.dll; do
    if [[ -e "${MOD_STAGE}/${forbidden}" ]]; then
        echo "error: forbidden dev artifact staged for release: ${forbidden}" >&2
        exit 1
    fi
done

rm -f "${OUT_ZIP}"
(cd "${STAGE_DIR}" && zip -r -9 -q "${OUT_ZIP}" bin red4ext r6)

echo "Built ${OUT_ZIP}:"
unzip -l "${OUT_ZIP}" 2>/dev/null || zipinfo "${OUT_ZIP}"

if [[ "${RUN_VT_SCAN}" == true ]]; then
    "${REPO_ROOT}/dev/scan_release.sh" "${OUT_ZIP}"
elif [[ -x "${REPO_ROOT}/dev/scan_release.sh" ]]; then
    "${REPO_ROOT}/dev/scan_release.sh" --offline "${OUT_ZIP}"
fi

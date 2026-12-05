#!/usr/bin/env bash
set -euo pipefail

# Archives live profiler traces and 30s dashcam repro captures from the game mod folder
# into a dated local folder under dev/captures/ (gitignored) tagged with the current git commit.
#
# Usage: ./dev/pull_capture.sh [label] [game_dir]

LABEL="${1:-session}"
SAFE_LABEL="$(printf '%s' "${LABEL}" | tr -cs 'A-Za-z0-9_-' '_' | sed 's/^_//;s/_$//')"
[[ -z "${SAFE_LABEL}" ]] && SAFE_LABEL="session"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GAME_DIR="${2:-${CYBERPUNK_DIR:-/mnt/b/SteamLibrary/steamapps/common/Cyberpunk 2077}}"
MOD_DIR="${GAME_DIR}/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav"

if [[ ! -d "${MOD_DIR}" ]]; then
    echo "error: mod directory not found: ${MOD_DIR}" >&2
    exit 1
fi

shopt -s nullglob
candidates=(
    "${MOD_DIR}"/KiroshiNav_devprof_ab.csv
    "${MOD_DIR}"/KiroshiNav_devprof_ab_summary.txt
    "${MOD_DIR}"/KiroshiNav_devprof_trace.csv
    "${MOD_DIR}"/KiroshiNav_perf.csv
    "${MOD_DIR}"/KiroshiNav_repro_*.json
    "${MOD_DIR}"/KiroshiNav_repro_*.note.txt
)
files=()
for f in "${candidates[@]}"; do
    [[ -f "${f}" ]] && files+=("${f}")
done

if [[ ${#files[@]} -eq 0 ]]; then
    echo "No profiler or repro capture files found in ${MOD_DIR}"
    exit 0
fi

STAMP="$(date +%Y%m%d_%H%M%S)"
DST="${REPO_ROOT}/dev/captures/${STAMP}_${SAFE_LABEL}"
mkdir -p "${DST}"

for f in "${files[@]}"; do
    cp -p "${f}" "${DST}/"
done
[[ -f "${MOD_DIR}/config.json" ]] && cp -p "${MOD_DIR}/config.json" "${DST}/config.json"
[[ -f "${MOD_DIR}/KiroshiNav.log" ]] && cp -p "${MOD_DIR}/KiroshiNav.log" "${DST}/KiroshiNav.log"

{
    echo "timestamp=${STAMP}"
    echo "label=${SAFE_LABEL}"
    echo "git_head=$(git -C "${REPO_ROOT}" rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "git_dirty=$(git -C "${REPO_ROOT}" status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
    echo "source=${MOD_DIR}"
} > "${DST}/meta.txt"

echo "Pulled ${#files[@]} capture file(s) -> ${DST}"
ls -lh "${DST}"

#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CYBERPUNK_DIR="${CYBERPUNK_DIR:-/mnt/b/SteamLibrary/steamapps/common/Cyberpunk 2077}"
MOD_DIR="${CYBERPUNK_DIR}/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav"
AXL_DIR="${CYBERPUNK_DIR}/red4ext/plugins/AudioXL/sounds/KiroshiNav"

RUN_TESTS=1
SYNC_AUDIO=0

for arg in "$@"; do
    case "${arg}" in
        --no-test)    RUN_TESTS=0 ;;
        --with-audio) SYNC_AUDIO=1 ;;
        -h|--help)
            echo "usage: $0 [--no-test] [--with-audio]"
            echo "  Copies src/*.lua into the live CET KiroshiNav mod directory without touching"
            echo "  runtime files (config.json, profiles.json, db.sqlite3, logs, CSV traces)."
            echo "  Override target root with CYBERPUNK_DIR=/path/to/Cyberpunk 2077."
            exit 0
            ;;
        *)
            echo "error: unknown flag '${arg}'" >&2
            exit 1
            ;;
    esac
done

if [[ ! -d "${MOD_DIR}" ]]; then
    echo "error: live CET mod directory not found: ${MOD_DIR}" >&2
    exit 1
fi

if [[ "${RUN_TESTS}" -eq 1 ]]; then
    "${REPO_ROOT}/scripts/test.sh"
fi

changed=0
for src in "${REPO_ROOT}"/src/*.lua; do
    base="$(basename "${src}")"
    dst="${MOD_DIR}/${base}"
    if [[ ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
        cp -f "${src}" "${dst}"
        echo "  updated: ${base}"
        changed=$((changed + 1))
    fi
done

if [[ "${changed}" -eq 0 ]]; then
    echo "CET Lua files already up to date in ${MOD_DIR}"
else
    echo "Synced ${changed} Lua file(s) to ${MOD_DIR}"
    echo "Hot-reload in-game via CET overlay -> Reload All Mods."
fi

if [[ "${SYNC_AUDIO}" -eq 1 ]]; then
    if [[ ! -d "${AXL_DIR}" ]]; then
        mkdir -p "${AXL_DIR}"
    fi
    audio_changed=0
    for asset in sounds.json chip_osc.wav; do
        src="${REPO_ROOT}/audioxl/${asset}"
        dst="${AXL_DIR}/${asset}"
        if [[ ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
            cp -f "${src}" "${dst}"
            echo "  updated audioxl: ${asset}"
            audio_changed=$((audio_changed + 1))
        fi
    done
    if [[ "${audio_changed}" -gt 0 ]]; then
        echo "Note: AudioXL asset changes require a full Cyberpunk 2077 restart."
    fi
fi

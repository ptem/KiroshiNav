#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CYBERPUNK_DIR="${CYBERPUNK_DIR:-/mnt/b/SteamLibrary/steamapps/common/Cyberpunk 2077}"
MOD_DIR="${CYBERPUNK_DIR}/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav"
REDS_DIR="${CYBERPUNK_DIR}/r6/scripts/KiroshiNav"
AXL_DIR="${CYBERPUNK_DIR}/red4ext/plugins/AudioXL/sounds/KiroshiNav"
DEV_DLL_DIR="${CYBERPUNK_DIR}/red4ext/plugins/KiroshiNavProf"

RUN_TESTS=1
SYNC_AUDIO=0
SYNC_DEV=0
CLEAN_DEV=0

for arg in "$@"; do
    case "${arg}" in
        --no-test)    RUN_TESTS=0 ;;
        --with-audio) SYNC_AUDIO=1 ;;
        --dev)        SYNC_DEV=1 ;;
        --clean-dev)  CLEAN_DEV=1 ;;
        -h|--help)
            echo "usage: $0 [--no-test] [--with-audio] [--dev] [--clean-dev]"
            echo "  Copies src/*.lua and r6/scripts/KiroshiNav/*.reds into the live Cyberpunk 2077"
            echo "  directories without touching runtime files (config.json, profiles.json, db.sqlite3, logs, CSV traces)."
            echo "  --dev       Also deploy local-only dev/ profiler, DebugDraw inspector, and KNProf.dll."
            echo "  --clean-dev Remove local-only dev Lua files and KNProf.dll from the game directory."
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

if [[ -d "${REPO_ROOT}/r6/scripts/KiroshiNav" ]]; then
    mkdir -p "${REDS_DIR}"
    reds_changed=0
    for src in "${REPO_ROOT}"/r6/scripts/KiroshiNav/*.reds; do
        [[ -e "${src}" ]] || continue
        base="$(basename "${src}")"
        dst="${REDS_DIR}/${base}"
        if [[ ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
            cp -f "${src}" "${dst}"
            echo "  updated redscript: ${base}"
            reds_changed=$((reds_changed + 1))
        fi
    done
    if [[ "${reds_changed}" -eq 0 ]]; then
        echo "Redscript bridge already up to date in ${REDS_DIR}"
    else
        echo "Synced ${reds_changed} Redscript file(s) to ${REDS_DIR}"
        echo "Note: Redscript bridge changes require a full Cyberpunk 2077 restart."
    fi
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

if [[ "${CLEAN_DEV}" -eq 1 ]]; then
    for devf in kn_dev.lua kn_prof.lua kn_geom_debug.lua kn_repro.lua json_util.lua; do
        if [[ -f "${MOD_DIR}/${devf}" ]]; then
            rm -f "${MOD_DIR}/${devf}"
            echo "  removed dev Lua: ${devf}"
        fi
    done
    if [[ -f "${DEV_DLL_DIR}/KNProf.dll" ]]; then
        rm -f "${DEV_DLL_DIR}/KNProf.dll"
        rmdir "${DEV_DLL_DIR}" 2>/dev/null || true
        echo "  removed dev DLL: ${DEV_DLL_DIR}/KNProf.dll"
    fi
fi

if [[ "${SYNC_DEV}" -eq 1 ]]; then
    dev_changed=0
    for devf in kn_dev.lua kn_prof.lua kn_geom_debug.lua kn_repro.lua json_util.lua; do
        src="${REPO_ROOT}/dev/${devf}"
        dst="${MOD_DIR}/${devf}"
        if [[ ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
            cp -f "${src}" "${dst}"
            echo "  updated dev Lua: ${devf}"
            dev_changed=$((dev_changed + 1))
        fi
    done

    dll_src="${REPO_ROOT}/dev/kn_prof_dll/build/KNProf.dll"
    if [[ ! -f "${dll_src}" ]]; then
        echo "Building KNProf.dll..."
        "${REPO_ROOT}/dev/kn_prof_dll/build.sh"
    fi
    mkdir -p "${DEV_DLL_DIR}"
    dll_dst="${DEV_DLL_DIR}/KNProf.dll"
    if [[ ! -f "${dll_dst}" ]] || ! cmp -s "${dll_src}" "${dll_dst}"; then
        cp -f "${dll_src}" "${dll_dst}"
        echo "  updated dev DLL: ${dll_dst}"
        echo "Note: KNProf.dll changes require a full Cyberpunk 2077 restart for RED4ext to load it."
    else
        echo "Dev DLL already up to date: ${dll_dst}"
    fi
fi

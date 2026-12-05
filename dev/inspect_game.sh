#!/usr/bin/env bash
set -euo pipefail

# Read-only inspector for the live Cyberpunk 2077 KiroshiNav install.
# Prints RED4ext plugin load status, CET/mod log warnings & errors, active config.json
# differences vs src/config.lua defaults, InWorldNavigation setting, and recent captures.
#
# Usage: ./dev/inspect_game.sh [game_dir]

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GAME_DIR="${1:-${CYBERPUNK_DIR:-/mnt/b/SteamLibrary/steamapps/common/Cyberpunk 2077}}"
MOD_DIR="${GAME_DIR}/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav"
CET_LOG="${GAME_DIR}/bin/x64/plugins/cyber_engine_tweaks/cyber_engine_tweaks.log"
RED4_LOG_DIR="${GAME_DIR}/red4ext/logs"
RED4_LOG="$(ls -t "${RED4_LOG_DIR}"/red4ext-*.log "${RED4_LOG_DIR}/red4ext.log" 2>/dev/null | head -n 1 || true)"
IWN_LOG="${RED4_LOG_DIR}/in_world_navigation.log"
MOD_SETTINGS_INI="${GAME_DIR}/red4ext/plugins/mod_settings/user.ini"

if [[ ! -d "${GAME_DIR}" ]]; then
    echo "error: game directory not found: ${GAME_DIR}" >&2
    exit 1
fi

find_luajit() {
    if command -v luajit >/dev/null 2>&1; then command -v luajit; return 0; fi
    ls -d /nix/store/*-luajit-*/bin/luajit 2>/dev/null | head -n 1 || true
}
LUAJIT="$(find_luajit)"

echo "================================================================================"
echo "KiroshiNav Live Game Status | ${GAME_DIR}"
echo "================================================================================"

echo ""
echo "[1] Deployed Mod & Dev Files"
if [[ -d "${MOD_DIR}" ]]; then
    echo "  Mod dir: ${MOD_DIR}"
    shopt -s nullglob
    dev_luas=("${MOD_DIR}"/kn_*.lua "${MOD_DIR}"/json_util.lua)
    if [[ ${#dev_luas[@]} -gt 0 ]]; then
        names="$(printf '%s ' "${dev_luas[@]##*/}")"
        echo "  Dev Lab lua deployed: YES (${names% })"
    else
        echo "  Dev Lab lua deployed: no"
    fi
    if [[ -f "${GAME_DIR}/red4ext/plugins/KiroshiNavProf/KNProf.dll" ]]; then
        ls -lh "${GAME_DIR}/red4ext/plugins/KiroshiNavProf/KNProf.dll" | awk '{print "  KNProf.dll: " $5 " (" $6 " " $7 " " $8 ")"}'
    else
        echo "  KNProf.dll: NOT deployed"
    fi
else
    echo "  Mod dir missing!"
fi

echo ""
echo "[2] RED4ext Plugin Load Status ($(basename "${RED4_LOG:-none}"))"
if [[ -n "${RED4_LOG}" && -f "${RED4_LOG}" ]]; then
    grep -iE "KiroshiNavProf|KNProf|debug_draw|in_world_navigation|REDGraph|AudioXL" "${RED4_LOG}" | tail -n 16 | sed 's/^/  /' || echo "  (no matching plugin entries)"
else
    echo "  (red4ext log not found)"
fi

echo ""
echo "[3] InWorldNavigation Status"
if [[ -f "${IWN_LOG}" ]]; then
    tail -n 6 "${IWN_LOG}" | sed 's/^/  /'
fi
if [[ -f "${MOD_SETTINGS_INI}" ]]; then
    iwn_cfg="$(awk '/^\[InWorldNavigation/,/^\[/' "${MOD_SETTINGS_INI}" | sed '$d' | head -n 10 || true)"
    if [[ -n "${iwn_cfg}" ]]; then
        printf '%s\n' "${iwn_cfg}" | sed 's/^/  /'
    else
        echo "  (no [InWorldNavigation] override in mod_settings/user.ini; using mod default)"
    fi
fi

echo ""
echo "[4] Recent KiroshiNav Log Entries & Errors"
if [[ -f "${MOD_DIR}/KiroshiNav.log" ]]; then
    echo "  --- KiroshiNav.log (last 12 lines) ---"
    tail -n 12 "${MOD_DIR}/KiroshiNav.log" | sed 's/^/  /'
fi
if [[ -f "${CET_LOG}" ]]; then
    errs="$(grep -iE "KiroshiNav|kn_dev|kn_prof|kn_repro|kn_geom" "${CET_LOG}" | grep -iE "error|fail|stack|nil|attempt" | tail -n 10 || true)"
    if [[ -n "${errs}" ]]; then
        echo "  --- CET log errors mentioning KiroshiNav ---"
        printf '%s\n' "${errs}" | sed 's/^/  /'
    else
        echo "  CET log: no errors mentioning KiroshiNav"
    fi
fi

echo ""
echo "[5] Live config.json Differences vs src/config.lua DEFAULTS"
if [[ -f "${MOD_DIR}/config.json" && -n "${LUAJIT}" ]]; then
    KN_REPO="${REPO_ROOT}" KN_CFG="${MOD_DIR}/config.json" "${LUAJIT}" -e '
local repo = os.getenv("KN_REPO")
local cfgPath = os.getenv("KN_CFG")
package.path = repo .. "/src/?.lua;" .. package.path
_G.spdlog = { info=function() end, warning=function() end, error=function() end }
local Config = require("config")
local Json = dofile(repo .. "/dev/json_util.lua")
local f = io.open(cfgPath, "r")
if not f then print("  (cannot open config.json)"); os.exit(0) end
local live = Json.decode(f:read("*a"))
f:close()
local diffs = {}
local function walk(prefix, def, cur)
    if type(def) == "table" and type(cur) == "table" then
        for k, dv in pairs(def) do
            walk(prefix == "" and tostring(k) or (prefix .. "." .. tostring(k)), dv, cur[k])
        end
    elseif def ~= cur then
        if type(def) == "number" and type(cur) == "number" and math.abs(def - cur) < 1e-4 then return end
        diffs[#diffs + 1] = string.format("  %-36s  default=%-12s  live=%s", prefix, tostring(def), tostring(cur))
    end
end
walk("", Config.DEFAULTS, live)
table.sort(diffs)
if #diffs == 0 then
    print("  (matches Config.DEFAULTS exactly)")
else
    for _, line in ipairs(diffs) do print(line) end
end
'
else
    echo "  (config.json not found or luajit missing)"
fi

echo ""
echo "[6] Captures Waiting in Mod Directory"
shopt -s nullglob
caps=("${MOD_DIR}"/KiroshiNav_devprof_* "${MOD_DIR}"/KiroshiNav_repro_* "${MOD_DIR}"/KiroshiNav_perf.csv)
if [[ ${#caps[@]} -eq 0 ]]; then
    echo "  (none yet)"
else
    for cf in "${caps[@]}"; do
        sz="$(du -h "${cf}" | awk '{print $1}')"
        mt="$(date -r "${cf}" '+%Y-%m-%d %H:%M')"
        printf '  %6s  %s  %s\n' "${sz}" "${mt}" "$(basename "${cf}")"
    done
fi

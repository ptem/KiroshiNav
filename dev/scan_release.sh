#!/usr/bin/env bash
set -euo pipefail

# Release safety & VirusTotal v3 scanner for KiroshiNav packaged zips (and any inner DLLs).
#
# Always runs offline hygiene checks first:
#   1. Verifies zero dev files, runtime configs/logs, or unexpected binaries are in the zip.
#   2. Scans packaged Lua files for suspicious calls (os.execute, io.popen, ffi, loadlib, URLs).
#   3. If a .dll is inside the zip, checks PE imports and VERSIONINFO metadata.
#
# Online VirusTotal v3 check (enabled unless --offline is passed):
#   - Uses VT_API_KEY env var or ~/.config/kiroshinav/vt_key (free public API: 4 req/min, 500/day).
#   - Checks SHA-256 first (GET /api/v3/files/<sha256>), uploads if new, polls until done.
#   - Prints ESET-NOD32, Microsoft Defender, and total engine counts + shareable VT link.
#
# Usage:
#   ./dev/scan_release.sh [--offline] [--allow-dll] <release.zip>

OFFLINE=false
ALLOW_DLL=false
ZIP_PATH=""

for arg in "$@"; do
    case "${arg}" in
        --offline) OFFLINE=true ;;
        --allow-dll) ALLOW_DLL=true ;;
        -h|--help)
            sed -n '4,18p' "$0"
            exit 0
            ;;
        *) ZIP_PATH="${arg}" ;;
    esac
done

if [[ -z "${ZIP_PATH}" || ! -f "${ZIP_PATH}" ]]; then
    echo "usage: $0 [--offline] [--allow-dll] <release.zip>" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

unzip -q "${ZIP_PATH}" -d "${TMP_DIR}"
ZIP_SHA="$(sha256sum "${ZIP_PATH}" | awk '{print $1}')"
ZIP_SIZE="$(stat -c %s "${ZIP_PATH}")"

echo "================================================================================"
echo "KiroshiNav Release Safety Scan: $(basename "${ZIP_PATH}")"
echo "  SHA-256: ${ZIP_SHA}  (${ZIP_SIZE} bytes)"
echo "================================================================================"

FAIL=0

echo "[1/3] Checking archive contents..."
FORBIDDEN_REGEX='(kn_dev\.lua|kn_prof\.lua|kn_geom_debug\.lua|kn_repro\.lua|json_util\.lua|KNProf\.dll|config\.json|profiles\.json|db\.sqlite3|\.log$|KiroshiNav_devprof_|KiroshiNav_repro_|KiroshiNav_perf\.csv)'
BAD_FILES="$(unzip -Z1 "${ZIP_PATH}" | grep -E "${FORBIDDEN_REGEX}" || true)"
if [[ -n "${BAD_FILES}" ]]; then
    echo "  FAIL: forbidden dev/runtime file(s) inside release archive:"
    printf '%s\n' "${BAD_FILES}" | sed 's/^/    /'
    FAIL=1
else
    echo "  OK: zero forbidden dev or runtime files"
fi

mapfile -t DLLS < <(find "${TMP_DIR}" -type f -iname '*.dll' | sort)
if [[ ${#DLLS[@]} -gt 0 && "${ALLOW_DLL}" == false ]]; then
    echo "  FAIL: unexpected DLL(s) inside archive (pass --allow-dll if intentional):"
    printf '    %s\n' "${DLLS[@]#${TMP_DIR}/}"
    FAIL=1
fi

echo "[2/3] Scanning packaged Lua files for suspicious APIs & non-ASCII..."
SUSPICIOUS_PAT='(os\.execute|io\.popen|package\.loadlib|require\s*\(\s*["'\'']ffi["'\'']|ffi\.load|ffi\.C\b|debug\.sethook|powershell|cmd\.exe|http://|https://)'
LUA_HITS=""
while IFS= read -r -d '' lf; do
    # Strip comments so doc comments/URLs are checked separately? No, flag active code lines.
    hits="$(grep -nE "${SUSPICIOUS_PAT}" "${lf}" | grep -vE '^[0-9]+:[[:space:]]*--' || true)"
    if [[ -n "${hits}" ]]; then
        rel="${lf#${TMP_DIR}/}"
        LUA_HITS+="${rel}:"$'\n'"${hits}"$'\n'
    fi
done < <(find "${TMP_DIR}" -type f -name '*.lua' -print0 | sort -z)

if [[ -n "${LUA_HITS}" ]]; then
    echo "  FAIL: suspicious Lua call(s) found in release code:"
    printf '%s\n' "${LUA_HITS}" | sed 's/^/    /'
    FAIL=1
else
    echo "  OK: zero shell/FFI/network/loadlib calls in packaged Lua"
fi

# Non-ASCII check on packaged Lua and Redscript files
NON_ASCII="$(find "${TMP_DIR}" -type f \( -name '*.lua' -o -name '*.reds' \) -exec grep -Pn '[^\x00-\x7F]' {} + 2>/dev/null || true)"
if [[ -n "${NON_ASCII}" ]]; then
    echo "  FAIL: non-7-bit-ASCII character(s) found in packaged Lua/Redscript:"
    printf '%s\n' "${NON_ASCII}" | sed "s|${TMP_DIR}/||g; s/^/    /"
    FAIL=1
else
    echo "  OK: all packaged Lua and Redscript files are 7-bit ASCII"
fi

# PE inspection if any DLL is intentionally packaged
if [[ ${#DLLS[@]} -gt 0 ]]; then
    echo "[2b] Inspecting packaged PE DLL(s)..."
    for dll in "${DLLS[@]}"; do
        rel="${dll#${TMP_DIR}/}"
        echo "  DLL: ${rel} ($(stat -c %s "${dll}") bytes, sha256=$(sha256sum "${dll}" | awk '{print $1}'))"
        if command -v objdump >/dev/null 2>&1; then
            imports="$(objdump -p "${dll}" 2>/dev/null | awk '/DLL Name:/{print $3}' | sort -u | tr '\n' ' ')"
            echo "    Imports: ${imports}"
            if printf '%s' "${imports}" | grep -iqE 'mcfgthread|wininet|winhttp|ws2_32|urlmon'; then
                echo "    WARN/FAIL: unexpected runtime or network DLL import detected!"
                FAIL=1
            fi
        fi
        if ! strings -el "${dll}" 2>/dev/null | grep -q "FileVersion"; then
            echo "    WARN: no VERSIONINFO resource found (unsigned DLLs without VERSIONINFO trip AV heuristics)"
        fi
    done
fi

if [[ "${FAIL}" -ne 0 ]]; then
    echo "OFFLINE_SCAN_FAILED"
    exit 1
fi

if [[ "${OFFLINE}" == true ]]; then
    echo "[3/3] VirusTotal online scan skipped (--offline)."
    echo "OFFLINE_SCAN_OK"
    exit 0
fi

echo "[3/3] Running VirusTotal v3 scan..."
VT_KEY="${VT_API_KEY:-}"
KEY_FILE="${HOME}/.config/kiroshinav/vt_key"
if [[ -z "${VT_KEY}" && -f "${KEY_FILE}" ]]; then
    VT_KEY="$(tr -d ' \r\n' < "${KEY_FILE}")"
fi
if [[ -z "${VT_KEY}" ]]; then
    echo "  VirusTotal API key not configured."
    echo "  Get a free key at https://www.virustotal.com -> API Key, then either:"
    echo "    mkdir -p ~/.config/kiroshinav && chmod 700 ~/.config/kiroshinav"
    echo "    printf '%s\n' 'YOUR_KEY' > ~/.config/kiroshinav/vt_key && chmod 600 ~/.config/kiroshinav/vt_key"
    echo "  or pass VT_API_KEY=... in your environment."
    exit 2
fi

scan_one_vt() {
    local target="$1"
    local label="$2"
    local sha
    sha="$(sha256sum "${target}" | awk '{print $1}')"
    local fsize
    fsize="$(stat -c %s "${target}")"
    if [[ "${fsize}" -gt 33554432 ]]; then
        echo "  error: ${label} exceeds 32 MB direct VirusTotal API limit (${fsize} bytes)" >&2
        return 1
    fi

    echo "  Checking ${label} (sha256=${sha})..."
    local resp code body
    resp="$(curl -sS -w '\n%{http_code}' -H "x-apikey: ${VT_KEY}" "https://www.virustotal.com/api/v3/files/${sha}")"
    code="${resp##*$'\n'}"
    body="${resp%$'\n'*}"

    if [[ "${code}" == "404" ]]; then
        echo "    Not seen before on VT; uploading..."
        local upResp upCode upBody anId
        upResp="$(curl -sS -w '\n%{http_code}' -H "x-apikey: ${VT_KEY}" -F "file=@${target}" "https://www.virustotal.com/api/v3/files")"
        upCode="${upResp##*$'\n'}"
        upBody="${upResp%$'\n'*}"
        if [[ "${upCode}" != "200" ]]; then
            echo "    error: VT upload failed (HTTP ${upCode}): ${upBody}" >&2
            return 1
        fi
        anId="$(printf '%s' "${upBody}" | jq -r '.data.id // empty')"
        if [[ -z "${anId}" ]]; then
            echo "    error: missing analysis id from VT upload response" >&2
            return 1
        fi
        echo "    Uploaded (analysis ${anId}); polling every 20s..."
        local status="queued"
        for attempt in $(seq 1 10); do
            sleep 20
            local pResp pCode pBody
            pResp="$(curl -sS -w '\n%{http_code}' -H "x-apikey: ${VT_KEY}" "https://www.virustotal.com/api/v3/analyses/${anId}")"
            pCode="${pResp##*$'\n'}"
            pBody="${pResp%$'\n'*}"
            status="$(printf '%s' "${pBody}" | jq -r '.data.attributes.status // "unknown"')"
            echo "    poll ${attempt}/10: status=${status}"
            if [[ "${status}" == "completed" ]]; then
                break
            fi
        done
        resp="$(curl -sS -w '\n%{http_code}' -H "x-apikey: ${VT_KEY}" "https://www.virustotal.com/api/v3/files/${sha}")"
        code="${resp##*$'\n'}"
        body="${resp%$'\n'*}"
    elif [[ "${code}" != "200" ]]; then
        echo "    error: VT lookup failed (HTTP ${code}): ${body}" >&2
        return 1
    fi

    local mal susp harm undet eset msft kasp bitd
    mal="$(printf '%s' "${body}" | jq -r '.data.attributes.last_analysis_stats.malicious // 0')"
    susp="$(printf '%s' "${body}" | jq -r '.data.attributes.last_analysis_stats.suspicious // 0')"
    harm="$(printf '%s' "${body}" | jq -r '.data.attributes.last_analysis_stats.harmless // 0')"
    undet="$(printf '%s' "${body}" | jq -r '.data.attributes.last_analysis_stats.undetected // 0')"
    local jqEng='if . == null then "not run" elif .category == "type-unsupported" then "skipped (type-unsupported)" else "\(.category // "n/a") (\(.result // "clean"))" end'
    eset="$(printf '%s' "${body}" | jq -r ".data.attributes.last_analysis_results[\"ESET-NOD32\"] | ${jqEng}")"
    msft="$(printf '%s' "${body}" | jq -r ".data.attributes.last_analysis_results[\"Microsoft\"] | ${jqEng}")"
    kasp="$(printf '%s' "${body}" | jq -r ".data.attributes.last_analysis_results[\"Kaspersky\"] | ${jqEng}")"
    bitd="$(printf '%s' "${body}" | jq -r ".data.attributes.last_analysis_results[\"Bitdefender\"] | ${jqEng}")"

    echo "    Verdict: malicious=${mal} suspicious=${susp} harmless=${harm} undetected=${undet}"
    echo "    ESET-NOD32:   ${eset}"
    echo "    Microsoft:    ${msft}"
    echo "    Kaspersky:    ${kasp}"
    echo "    Bitdefender:  ${bitd}"
    echo "    Report URL:   https://www.virustotal.com/gui/file/${sha}"

    if [[ "${mal}" -gt 0 || "${susp}" -gt 0 ]]; then
        echo "    FLAGGED ENGINES:"
        printf '%s' "${body}" | jq -r '.data.attributes.last_analysis_results | to_entries[] | select(.value.category=="malicious" or .value.category=="suspicious") | "      \(.key): \(.value.category) (\(.value.result))"'
        return 1
    fi
    return 0
}

VT_FAIL=0
scan_one_vt "${ZIP_PATH}" "$(basename "${ZIP_PATH}")" || VT_FAIL=1
for dll in "${DLLS[@]}"; do
    sleep 16 # Stay safely under VirusTotal free 4 req/min limit when scanning multiple files.
    scan_one_vt "${dll}" "${dll#${TMP_DIR}/}" || VT_FAIL=1
done

if [[ "${VT_FAIL}" -ne 0 ]]; then
    echo "VIRUSTOTAL_SCAN_FLAGGED"
    exit 1
fi
echo "VIRUSTOTAL_SCAN_CLEAN"

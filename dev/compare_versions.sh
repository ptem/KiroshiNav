#!/usr/bin/env bash
set -euo pipefail

# Out-of-game side-by-side performance comparison between any two git refs (or "worktree").
# Usage: ./dev/compare_versions.sh [base_ref=v0.3.2] [head_ref=v0.3.3] [frames=400]

BASE_REF="${1:-v0.3.2}"
HEAD_REF="${2:-v0.3.3}"
FRAMES="${3:-400}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

find_luajit() {
    if command -v luajit >/dev/null 2>&1; then
        command -v luajit
        return 0
    fi
    local cand
    cand="$(ls -d /nix/store/*-luajit-*/bin/luajit 2>/dev/null | head -n 1 || true)"
    if [[ -n "${cand}" && -x "${cand}" ]]; then
        echo "${cand}"
        return 0
    fi
    echo "error: luajit not found on PATH or /nix/store" >&2
    exit 1
}

LUAJIT="$(find_luajit)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

extract_ref() {
    local ref="$1"
    local dst="$2"
    mkdir -p "${dst}"
    if [[ "${ref}" == "worktree" ]]; then
        ln -s "${REPO_ROOT}/src" "${dst}/src"
    else
        git -C "${REPO_ROOT}" archive "${ref}" src | tar -x -C "${dst}"
    fi
}

extract_ref "${BASE_REF}" "${TMP_DIR}/base"
extract_ref "${HEAD_REF}" "${TMP_DIR}/head"

"${LUAJIT}" "${REPO_ROOT}/dev/perf_suite.lua" \
    --src="${TMP_DIR}/base/src" --label="${BASE_REF}" --frames="${FRAMES}" --tsv="${TMP_DIR}/base.tsv"
echo ""
"${LUAJIT}" "${REPO_ROOT}/dev/perf_suite.lua" \
    --src="${TMP_DIR}/head/src" --label="${HEAD_REF}" --frames="${FRAMES}" --tsv="${TMP_DIR}/head.tsv"
echo ""

cat > "${TMP_DIR}/diff.lua" << 'EOF'
local baseName, headName, basePath, headPath = arg[1], arg[2], arg[3], arg[4]
local function loadTsv(p)
    local out, order = {}, {}
    local hdr = nil
    for line in io.lines(p) do
        local vals = {}
        for v in (line .. "\t"):gmatch("([^\t]*)\t") do vals[#vals + 1] = v end
        if not hdr then
            hdr = vals
        else
            local row = {}
            for i, k in ipairs(hdr) do row[k] = tonumber(vals[i]) or vals[i] end
            out[row.id] = row
            order[#order + 1] = row.id
        end
    end
    return out, order
end
local A, order = loadTsv(basePath)
local B = loadTsv(headPath)
local function pct(a, b)
    if a == 0 and b == 0 then return "   0.0%" end
    if a == 0 then return "   +inf" end
    return string.format("%+6.1f%%", ((b - a) / a) * 100.0)
end
print("=========================================================================================================================================")
print(string.format("SIDE-BY-SIDE DELTA: %s  -->  %s", baseName, headName))
print("=========================================================================================================================================")
print(string.format(
    "%-24s | %14s %7s | %13s %7s | %13s %7s | %13s %7s | %13s %7s",
    "SCENARIO",
    "ops (A->B)", "dOps",
    "rays (A->B)", "dRays",
    "sol2 (A->B)", "dSol",
    "lua_us (A->B)", "dLua",
    "mid_ms (A->B)", "dMid"
))
print(string.rep("-", 137))
for _, id in ipairs(order) do
    local a, b = A[id], B[id]
    if a and b then
        print(string.format(
            "%-24s | %6.0f->%-6.0f %7s | %5.1f->%-6.1f %7s | %5.1f->%-6.1f %7s | %5.0f->%-6.0f %7s | %5.2f->%-6.2f %7s",
            id,
            a.ops, b.ops, pct(a.ops, b.ops),
            a.rays, b.rays, pct(a.rays, b.rays),
            a.sol, b.sol, pct(a.sol, b.sol),
            a.lua_us, b.lua_us, pct(a.lua_us, b.lua_us),
            a.est_mid_ms, b.est_mid_ms, pct(a.est_mid_ms, b.est_mid_ms)
        ))
    end
end
print("")
print(string.format("%-24s | %13s %7s | %13s %7s | %15s | %15s",
    "SCENARIO", "luaGC (A->B)", "dLuaGC", "estGC (A->B)", "dEstGC", "srcAbrt (A->B)", "mockAbrt (A->B)"))
print(string.rep("-", 112))
for _, id in ipairs(order) do
    local a, b = A[id], B[id]
    if a and b then
        local sa, sb = a.src_aborts or a.aborts, b.src_aborts or b.aborts
        local ma, mb = a.mock_aborts or 0, b.mock_aborts or 0
        print(string.format("%-24s | %5.2f->%-6.2f %7s | %5.2f->%-6.2f %7s | %6d->%-7d | %6d->%-7d",
            id,
            a.lua_gc_kb, b.lua_gc_kb, pct(a.lua_gc_kb, b.lua_gc_kb),
            a.est_gc_kb, b.est_gc_kb, pct(a.est_gc_kb, b.est_gc_kb),
            sa, sb, ma, mb))
    end
end
EOF
"${LUAJIT}" "${TMP_DIR}/diff.lua" "${BASE_REF}" "${HEAD_REF}" "${TMP_DIR}/base.tsv" "${TMP_DIR}/head.tsv"

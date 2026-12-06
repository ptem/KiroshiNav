#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LUAJIT_BIN="${LUAJIT:-$(command -v luajit || true)}"

if [[ -z "${LUAJIT_BIN}" ]]; then
    echo "error: luajit not found on PATH." >&2
    echo "Run inside 'nix develop' or with LUAJIT=/path/to/luajit ./scripts/test.sh." >&2
    exit 1
fi

# Enforce 7-bit ASCII across src/*.lua (CET's default ImGui font renders non-ASCII as '?').
"${LUAJIT_BIN}" - "${REPO_ROOT}"/src/*.lua <<'EOF'
for i = 1, #arg do
    local f = assert(io.open(arg[i], "rb"))
    local lineNo = 0
    for line in f:lines() do
        lineNo = lineNo + 1
        if line:find("[\128-\255]") then
            io.stderr:write(string.format("error: non-ASCII byte in %s:%d\n", arg[i], lineNo))
            os.exit(1)
        end
    end
    f:close()
end
EOF

# Run from a temp working directory so relative config.json/profiles.json lookups stay isolated.
TMP_WORKDIR="$(mktemp -d)"
trap 'rm -rf "${TMP_WORKDIR}"' EXIT

cd "${TMP_WORKDIR}"
"${LUAJIT_BIN}" "${REPO_ROOT}/tests/verify_profiles.lua" "${REPO_ROOT}/src"
"${LUAJIT_BIN}" "${REPO_ROOT}/tests/verify_route.lua" "${REPO_ROOT}/src"
"${LUAJIT_BIN}" "${REPO_ROOT}/tests/verify_native_ui.lua" "${REPO_ROOT}/src"

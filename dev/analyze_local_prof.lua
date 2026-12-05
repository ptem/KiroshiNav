#!/usr/bin/env luajit
-- Offline analyzer for KiroshiNav local dev profiler CSVs
-- (KiroshiNav_devprof_trace.csv and KiroshiNav_devprof_ab.csv).
-- Usage: luajit dev/analyze_local_prof.lua <path-to-csv> [mid_cpu_scale]

local path = arg[1]
local MID_SCALE = tonumber(arg[2]) or 3.0

if not path then
    io.stderr:write("usage: luajit dev/analyze_local_prof.lua <csv_path> [mid_cpu_scale=3.0]\n")
    os.exit(1)
end

local f, err = io.open(path, "r")
if not f then
    io.stderr:write("error: cannot open " .. tostring(path) .. ": " .. tostring(err) .. "\n")
    os.exit(1)
end

local metaLine = nil
local headers = nil
local colIdx = {}
local rows = {}

for rawLine in f:lines() do
    local line = rawLine:gsub("\r$", "")
    if line ~= "" then
        if line:sub(1, 1) == "#" then
            metaLine = line
        elseif not headers then
            headers = {}
            for col in (line .. ","):gmatch("([^,]*),") do
                headers[#headers + 1] = col
                colIdx[col] = #headers
            end
        else
            local vals = {}
            for col in (line .. ","):gmatch("([^,]*),") do
                vals[#vals + 1] = col
            end
            rows[#rows + 1] = vals
        end
    end
end
f:close()

if #rows == 0 then
    print("No frame rows in " .. path)
    os.exit(0)
end

local function num(row, name)
    local idx = colIdx[name]
    if not idx then return 0.0 end
    return tonumber(row[idx]) or 0.0
end

local function str(row, name)
    local idx = colIdx[name]
    if not idx then return "" end
    return row[idx] or ""
end

local function stats(arr)
    local n = #arr
    if n == 0 then return { n = 0, mean = 0, p50 = 0, p95 = 0, p99 = 0, max = 0, sum = 0 } end
    local copy = {}
    local sum = 0.0
    for i = 1, n do
        local v = arr[i]
        copy[i] = v
        sum = sum + v
    end
    table.sort(copy)
    local function pct(p)
        local idx = math.floor((n - 1) * p + 0.5) + 1
        if idx < 1 then idx = 1 elseif idx > n then idx = n end
        return copy[idx]
    end
    return {
        n = n,
        sum = sum,
        mean = sum / n,
        p50 = pct(0.50),
        p95 = pct(0.95),
        p99 = pct(0.99),
        max = copy[n],
    }
end

local cyclesPerUs = tonumber((metaLine or ""):match("cycles_per_us=([%d%.]+)")) or 5200.0
local noopUs = tonumber((metaLine or ""):match("noop_us=([%d%.]+)")) or 0.0
local scopePairUs = tonumber((metaLine or ""):match("scope_pair_us=([%d%.]+)")) or 0.0

print("================================================================================")
print("KiroshiNav Dev Profiler Analysis: " .. path)
if metaLine then print(metaLine) end
print(string.format("Rows: %d | Mid-range CPU projection scale: %.1fx (vs 16.67ms / 60 FPS)", #rows, MID_SCALE))
print("================================================================================")

-- Group by stage.
local stageOrder = {}
local byStage = {}
for i = 1, #rows do
    local st = str(rows[i], "stage")
    if st == "" then st = "live" end
    if not byStage[st] then
        byStage[st] = {}
        stageOrder[#stageOrder + 1] = st
    end
    byStage[st][#byStage[st] + 1] = rows[i]
end

if #stageOrder > 1 or stageOrder[1] ~= "live" then
    local baseDt = nil
    if byStage["01_NOOP_FLOOR"] then
        local arr = {}
        for i, r in ipairs(byStage["01_NOOP_FLOOR"]) do arr[i] = num(r, "dt_ms") end
        baseDt = stats(arr).mean
    end
    print("")
    print(string.format(
        "%-24s %4s %7s %7s %7s %7s %7s %7s %7s %6s %6s %5s %5s %5s",
        "STAGE", "N", "dt_ms", "d_dt", "upd_us", "drw_us", "tot_us", "p99_us", "mid_ms", "60f%", "gc_KB", "ops", "rays", "stall"
    ))
    print(string.rep("-", 124))
    for _, st in ipairs(stageOrder) do
        local list = byStage[st]
        local dts, upds, drws, tots, gcs, ops, rays, cycs = {}, {}, {}, {}, {}, {}, {}, {}
        for i, r in ipairs(list) do
            local u = num(r, "upd_us")
            local d = num(r, "draw_us")
            dts[i] = num(r, "dt_ms")
            upds[i] = u
            drws[i] = d
            tots[i] = u + d
            gcs[i] = num(r, "gc_upd_kb") + num(r, "gc_draw_kb")
            ops[i] = num(r, "ops_quad") + num(r, "ops_line") + num(r, "ops_tri")
                + num(r, "ops_rect") + num(r, "ops_rect_mc") + num(r, "ops_text")
            rays[i] = num(r, "ray_gs") + num(r, "ray_gt")
                + num(r, "ray_oc") + num(r, "ray_os") + num(r, "ray_ov") + num(r, "ray_od")
                + num(r, "ray_los") + num(r, "ray_aud")
            cycs[i] = num(r, "upd_cyc") + num(r, "draw_cyc")
        end
        local sDt = stats(dts)
        local sUpd = stats(upds)
        local sDrw = stats(drws)
        local sTot = stats(tots)
        local sGc = stats(gcs)
        local sOps = stats(ops)
        local sRays = stats(rays)
        local sCyc = stats(cycs)
        local dDt = baseDt and (sDt.mean - baseDt) or 0.0
        local midMs = sTot.mean * MID_SCALE * 0.001
        local budPct = (midMs / 16.667) * 100.0
        local stall = sTot.mean > 1.0 and (sCyc.mean / (sTot.mean * cyclesPerUs)) or 1.0
        print(string.format(
            "%-24s %4d %7.3f %+7.3f %7.1f %7.1f %7.1f %7.1f %7.3f %5.1f%% %6.2f %5.0f %5.1f %5.2f",
            st, sTot.n, sDt.mean, dDt, sUpd.mean, sDrw.mean, sTot.mean, sTot.p99, midMs, budPct,
            sGc.mean, sOps.mean, sRays.mean, stall
        ))
    end
end

-- Overall / state-sliced breakdown.
local function printSlice(label, pred)
    local dts, upds, drws, tots, gcs, drops, ops, rays, hoU2D, hoD2U, cycs = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
    local pQuad, pLine, pTri, pRect, pRmc, pTxt = 0, 0, 0, 0, 0, 0
    local lSh, lCo, lRib, lRng, lCg, lCf, lUt = 0, 0, 0, 0, 0, 0, 0
    local rGs, rGt, rOc, rOs, rOv, rOd, rOb, rOn, rLos, rAud = 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    local icNew, rawPtsSum, gcDropFrames = 0, 0, 0

    for _, r in ipairs(rows) do
        if pred(r) then
            local k = #tots + 1
            local u = num(r, "upd_us")
            local d = num(r, "draw_us")
            dts[k] = num(r, "dt_ms")
            upds[k] = u
            drws[k] = d
            tots[k] = u + d
            gcs[k] = num(r, "gc_upd_kb") + num(r, "gc_draw_kb")
            local dr = num(r, "gc_drop_kb")
            drops[k] = dr
            if dr > 0.1 then gcDropFrames = gcDropFrames + 1 end
            local q, ln, tr, rc, rmc, tx = num(r, "ops_quad"), num(r, "ops_line"), num(r, "ops_tri"), num(r, "ops_rect"), num(r, "ops_rect_mc"), num(r, "ops_text")
            ops[k] = q + ln + tr + rc + rmc + tx
            pQuad, pLine, pTri, pRect, pRmc, pTxt = pQuad + q, pLine + ln, pTri + tr, pRect + rc, pRmc + rmc, pTxt + tx
            lSh, lCo, lRib, lRng, lCg, lCf, lUt = lSh + num(r, "lay_shell"), lCo + num(r, "lay_core"), lRib + num(r, "lay_rib"), lRng + num(r, "lay_ring"), lCg + num(r, "lay_cgnd"), lCf + num(r, "lay_cflt"), lUt + num(r, "lay_cuturn")
            local gs, gt, oc, os_, ov, od, ob, on_, ls, au = num(r, "ray_gs"), num(r, "ray_gt"), num(r, "ray_oc"), num(r, "ray_os"), num(r, "ray_ov"), num(r, "ray_od"), num(r, "ray_obis"), num(r, "ray_onear"), num(r, "ray_los"), num(r, "ray_aud")
            rays[k] = gs + gt + oc + os_ + ov + od + ls + au
            rGs, rGt, rOc, rOs, rOv, rOd, rOb, rOn, rLos, rAud = rGs + gs, rGt + gt, rOc + oc, rOs + os_, rOv + ov, rOd + od, rOb + ob, rOn + on_, rLos + ls, rAud + au
            icNew = icNew + num(r, "sol_ic_new")
            rawPtsSum = rawPtsSum + num(r, "sol_raw_pts")
            cycs[k] = num(r, "upd_cyc") + num(r, "draw_cyc")
            local h1, h2 = num(r, "ho_u2d_us"), num(r, "ho_d2u_us")
            if h1 >= 0 then hoU2D[#hoU2D + 1] = h1 end
            if h2 >= 0 then hoD2U[#hoD2U + 1] = h2 end
        end
    end

    local n = #tots
    if n == 0 then return end
    local sDt, sUpd, sDrw, sTot = stats(dts), stats(upds), stats(drws), stats(tots)
    local sGc, sOps, sRays, sCyc = stats(gcs), stats(ops), stats(rays), stats(cycs)
    local sH1, sH2 = stats(hoU2D), stats(hoD2U)
    local totalSec = math.max(0.001, sDt.sum * 0.001)
    local midMs = sTot.mean * MID_SCALE * 0.001
    local stall = sTot.mean > 1.0 and (sCyc.mean / (sTot.mean * cyclesPerUs)) or 1.0

    print("")
    print(string.format("--- Slice: %s (n=%d, %.2fs) ---", label, n, totalSec))
    print(string.format("  dt_ms   : mean=%6.2f  p50=%6.2f  p95=%6.2f  p99=%6.2f  max=%6.2f", sDt.mean, sDt.p50, sDt.p95, sDt.p99, sDt.max))
    print(string.format("  upd_us  : mean=%6.1f  p50=%6.1f  p95=%6.1f  p99=%6.1f  max=%6.1f", sUpd.mean, sUpd.p50, sUpd.p95, sUpd.p99, sUpd.max))
    print(string.format("  draw_us : mean=%6.1f  p50=%6.1f  p95=%6.1f  p99=%6.1f  max=%6.1f", sDrw.mean, sDrw.p50, sDrw.p95, sDrw.p99, sDrw.max))
    print(string.format("  tot_us  : mean=%6.1f  p50=%6.1f  p95=%6.1f  p99=%6.1f  max=%6.1f  | mid(%.1fx)=%.2fms (%.1f%% of 60fps)  stall=%.2f",
        sTot.mean, sTot.p50, sTot.p95, sTot.p99, sTot.max, MID_SCALE, midMs, (midMs / 16.667) * 100.0, stall))
    print(string.format("  GC      : mean=%6.2f KB/f  p99=%6.2f  total=%.2f MB (%.0f KB/s)  sweep_drops=%d",
        sGc.mean, sGc.p99, sGc.sum / 1024.0, sGc.sum / totalSec, gcDropFrames))
    print(string.format("  Handoff : upd->draw p50=%.0fus (p95=%.0f) | draw->upd p50=%.0fus (p95=%.0f)",
        sH1.p50, sH1.p95, sH2.p50, sH2.p95))
    print(string.format("  DrawOps : mean=%6.1f  p99=%6.0f  max=%6.0f  | quad=%.0f line=%.0f tri=%.0f rect=%.0f rectMC=%.0f txt=%.0f",
        sOps.mean, sOps.p99, sOps.max, pQuad / n, pLine / n, pTri / n, pRect / n, pRmc / n, pTxt / n))
    print(string.format("  Layers  : shell=%.0f core=%.0f ribbon=%.0f ring=%.0f call_gnd=%.0f call_flt=%.0f uturn=%.0f",
        lSh / n, lCo / n, lRib / n, lRng / n, lCg / n, lCf / n, lUt / n))
    print(string.format("  Rays    : mean=%5.1f  p99=%5.0f  max=%5.0f  | gnd(S=%.1f T=%.1f) occ(C=%.1f S=%.1f V=%.1f D=%.1f bis=%.1f near=%.1f) los=%.2f aud=%.2f",
        sRays.mean, sRays.p99, sRays.max, rGs / n, rGt / n, rOc / n, rOs / n, rOv / n, rOd / n, rOb / n, rOn / n, rLos / n, rAud / n))
    print(string.format("  Sol2    : ICSettings NewObject=%d (%.2f/s) | rawGPS Vector4s=%d (%.0f/s)",
        icNew, icNew / totalSec, rawPtsSum, rawPtsSum / totalSec))
end

printSlice("ALL FRAMES", function() return true end)
printSlice("HIDDEN / IDLE (visible=0)", function(r) return num(r, "visible") == 0 end)
printSlice("VISIBLE, STEADY ONLY (pulse=0)", function(r) return num(r, "visible") == 1 and num(r, "pulse") == 0 end)
printSlice("VISIBLE, PULSE ACTIVE (pulse=1)", function(r) return num(r, "visible") == 1 and num(r, "pulse") == 1 end)
printSlice("ROUTE REBUILD FRAMES (rebuilt=1)", function(r) return num(r, "rebuilt") == 1 end)
printSlice("OCC FULL PASS FRAMES (occ_ran=1)", function(r) return num(r, "occ_ran") == 1 end)
printSlice("OCC NEAR PASS FRAMES (near_ran=1)", function(r) return num(r, "near_ran") == 1 end)

-- Sub-phase slot breakdown (present in granular trace CSVs).
local slotCols = {}
for _, h in ipairs(headers) do
    local nm = h:match("^s_(.+)_us$")
    if nm then
        slotCols[#slotCols + 1] = nm
    end
end

if #slotCols > 0 then
    print("")
    print("=== Sub-Phase Breakdown (sorted by mean_us) ===")
    print(string.format("%-18s %8s %8s %8s %8s %8s %8s %7s", "SLOT", "mean_us", "p50_us", "p95_us", "p99_us", "max_us", "mid_ms", "gc_KB/f"))
    print(string.rep("-", 86))
    local items = {}
    for _, nm in ipairs(slotCols) do
        local usArr, gcArr = {}, {}
        local nz = 0
        for i, r in ipairs(rows) do
            local u = num(r, "s_" .. nm .. "_us")
            local g = num(r, "s_" .. nm .. "_gc")
            usArr[i] = u
            gcArr[i] = g
            if u > 0.0 or g > 0.0 then nz = nz + 1 end
        end
        if nz > 0 then
            local su = stats(usArr)
            local sg = stats(gcArr)
            items[#items + 1] = { nm = nm, su = su, sg = sg }
        end
    end
    table.sort(items, function(a, b) return a.su.mean > b.su.mean end)
    for _, it in ipairs(items) do
        local su, sg = it.su, it.sg
        print(string.format(
            "%-18s %8.1f %8.1f %8.1f %8.1f %8.1f %8.3f %7.3f",
            it.nm, su.mean, su.p50, su.p95, su.p99, su.max, su.mean * MID_SCALE * 0.001, sg.mean
        ))
    end
    print(string.format("(Calibration note: noop_us=%.3f us, scopePair_us=%.3f us)", noopUs, scopePairUs))
end

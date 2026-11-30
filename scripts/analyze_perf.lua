#!/usr/bin/env luajit
-- Offline analyzer for KiroshiNav_perf.csv traces recorded in-game.
-- Usage: luajit scripts/analyze_perf.lua [path/to/KiroshiNav_perf.csv]

local DEFAULT_CSV = "/mnt/b/SteamLibrary/steamapps/common/Cyberpunk 2077/bin/x64/plugins/cyber_engine_tweaks/mods/KiroshiNav/KiroshiNav_perf.csv"
local csvPath = arg[1] or DEFAULT_CSV

local f, err = io.open(csvPath, "r")
if not f then
    io.stderr:write("error: cannot open " .. tostring(csvPath) .. ": " .. tostring(err) .. "\n")
    io.stderr:write("Usage: luajit scripts/analyze_perf.lua [path/to/KiroshiNav_perf.csv]\n")
    os.exit(1)
end

local metaLine = nil
local headers = nil
local colIdx = {}
local rows = {}

local function splitCsv(line)
    local out = {}
    local i = 1
    for field in (line .. ","):gmatch("([^,]*),") do
        out[i] = field
        i = i + 1
    end
    return out
end

for rawLine in f:lines() do
    local line = rawLine:gsub("\r$", "")
    if line == "" then
        -- skip blank
    elseif line:sub(1, 1) == "#" then
        metaLine = line
    elseif not headers then
        headers = splitCsv(line)
        for i, name in ipairs(headers) do
            colIdx[name] = i
        end
    else
        local parts = splitCsv(line)
        local row = {}
        for i = 1, #headers do
            row[headers[i]] = tonumber(parts[i]) or 0.0
        end
        rows[#rows + 1] = row
    end
end
f:close()

if #rows == 0 then
    print("No data rows in " .. csvPath)
    os.exit(0)
end

local function statsFor(list)
    local n = #list
    if n == 0 then return nil end
    local copy = {}
    local sum = 0.0
    for i = 1, n do
        local v = list[i]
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
        mean = sum / n,
        p50 = pct(0.50),
        p95 = pct(0.95),
        p99 = pct(0.99),
        max = copy[n],
    }
end

local function collect(pred, getter)
    local out = {}
    for i = 1, #rows do
        local r = rows[i]
        if (not pred) or pred(r) then
            out[#out + 1] = getter(r)
        end
    end
    return out
end

local function printRow(label, st, unit, extra)
    if not st then
        print(string.format("  %-24s (no samples)", label))
        return
    end
    unit = unit or "ms"
    if unit == "ms" then
        print(string.format("  %-24s n=%-5d mean=%7.3f  p50=%7.3f  p95=%7.3f  p99=%7.3f  max=%7.3f ms%s",
            label, st.n, st.mean, st.p50, st.p95, st.p99, st.max, extra or ""))
    else
        print(string.format("  %-24s n=%-5d mean=%7.1f  p50=%7.1f  p95=%7.1f  p99=%7.1f  max=%7.1f %s%s",
            label, st.n, st.mean, st.p50, st.p95, st.p99, st.max, unit, extra or ""))
    end
end

print("=== KiroshiNav Perf Trace Analysis ===")
print("File: " .. csvPath)
if metaLine then print("Meta: " .. metaLine) end
local gcDrops = 0
local maxWaves = 0
for i = 1, #rows do
    gcDrops = gcDrops + (rows[i].gc_drop or 0)
    if (rows[i].pulse_waves or 0) > maxWaves then maxWaves = rows[i].pulse_waves end
end
print(string.format("Rows: %d | GC drops observed: %d | Max concurrent pulse waves: %d", #rows, gcDrops, maxWaves))

local function isGameplay(r) return r.ui_open == 0 end

print("\n-- Gameplay Frame Budget (ui_open == 0) --")
local gCount = #collect(isGameplay, function(r) return r.frame_mod_ms end)
local scopePred = gCount > 0 and isGameplay or nil
if gCount == 0 then
    print("  (All frames had ui_open == 1; showing all frames below)")
end

printRow("frame_mod (upd+hud)", statsFor(collect(scopePred, function(r) return r.frame_mod_ms end)))
printRow("  steady (vis, no pulse)", statsFor(collect(function(r)
    return (not scopePred or scopePred(r)) and r.visible == 1 and r.pulse_active == 0
end, function(r) return r.frame_mod_ms end)))
printRow("  pulse (1 wave)", statsFor(collect(function(r)
    return (not scopePred or scopePred(r)) and r.visible == 1 and r.pulse_waves == 1
end, function(r) return r.frame_mod_ms end)))
printRow("  pulse (2+ waves)", statsFor(collect(function(r)
    return (not scopePred or scopePred(r)) and r.visible == 1 and r.pulse_waves >= 2
end, function(r) return r.frame_mod_ms end)))
printRow("  hidden", statsFor(collect(function(r)
    return (not scopePred or scopePred(r)) and r.visible == 0
end, function(r) return r.frame_mod_ms end)))

print("\n-- Phase Breakdown (per frame, gameplay scope) --")
for _, item in ipairs({
    { "onUpdate total", "update_ms" },
    { "  ctx",          "ctx_ms" },
    { "  audio",        "audio_ms" },
    { "  progress",     "progress_ms" },
    { "onDraw HUD",     "draw_mod_ms" },
    { "  view+masks",   "view_ms" },
    { "  beam",         "beam_ms" },
    { "  callouts",     "callout_ms" },
}) do
    printRow(item[1], statsFor(collect(scopePred, function(r) return r[item[2]] end)))
end
printRow("UI.draw (ui_open==1)", statsFor(collect(function(r) return r.ui_open == 1 end, function(r) return r.ui_ms end)))

print("\n-- Sparse Ticks (only frames where tick ran) --")
local occAll = collect(function(r) return r.occ_ran == 1 end, function(r) return r.occ_ms end)
local occRays = collect(function(r) return r.occ_ran == 1 end, function(r) return r.ray_occ_s + r.ray_occ_v + r.ray_occ_d end)
local occRaysS = statsFor(collect(function(r) return r.occ_ran == 1 end, function(r) return r.ray_occ_s end))
local occRaysV = statsFor(collect(function(r) return r.occ_ran == 1 end, function(r) return r.ray_occ_v end))
local occRaysD = statsFor(collect(function(r) return r.occ_ran == 1 end, function(r) return r.ray_occ_d end))
printRow("occ tick (all)", statsFor(occAll))
if occRaysS then
    printRow("  occ rays total", statsFor(occRays), "rays",
        string.format("  (mean S=%.1f V=%.1f D=%.1f)", occRaysS.mean, occRaysV.mean, occRaysD.mean))
end
printRow("occ tick (steady)", statsFor(collect(function(r) return r.occ_ran == 1 and r.pulse_active == 0 end, function(r) return r.occ_ms end)))
printRow("occ tick (pulse)", statsFor(collect(function(r) return r.occ_ran == 1 and r.pulse_active == 1 end, function(r) return r.occ_ms end)))
printRow("route cache hit", statsFor(collect(function(r) return r.route_tick == 1 and r.route_rebuilt == 0 end, function(r) return r.route_ms end)))
printRow("route rebuild", statsFor(collect(function(r) return r.route_rebuilt == 1 end, function(r) return r.route_ms end)))
printRow("  rebuild rays", statsFor(collect(function(r) return r.route_rebuilt == 1 end, function(r) return r.ray_ground + r.ray_los end)), "rays")
printRow("audio rays (nonzero)", statsFor(collect(function(r) return r.ray_audio > 0 end, function(r) return r.ray_audio end)), "rays")

print("\n-- Work & Allocation Counters (gameplay scope) --")
printRow("beam draw calls", statsFor(collect(scopePred, function(r) return r.draw_beam end)), "ops")
printRow("callout draw calls", statsFor(collect(scopePred, function(r) return r.draw_callouts end)), "ops")
printRow("GC alloc/frame", statsFor(collect(scopePred, function(r) return r.gc_kb end)), "KB")
printRow("game dt", statsFor(collect(scopePred, function(r) return r.dt_ms end)), "ms")

print("\n-- Top 10 Slowest Frames (frame_mod_ms) --")
local sorted = {}
for i = 1, #rows do sorted[i] = rows[i] end
table.sort(sorted, function(a, b) return a.frame_mod_ms > b.frame_mod_ms end)
local topN = math.min(10, #sorted)
print("  frame   t_sec   mod_ms   upd_ms   occ_ms   rte_ms   hud_ms  beam_ms  call_ms  rays(g/o/l)  draws(b/c)  flags")
for i = 1, topN do
    local r = sorted[i]
    local oRays = r.ray_occ_s + r.ray_occ_v + r.ray_occ_d
    local flags = {}
    if r.driving == 1 then flags[#flags + 1] = "DRV" else flags[#flags + 1] = "WLK" end
    if r.pulse_waves > 0 then flags[#flags + 1] = "P" .. tostring(r.pulse_waves) end
    if r.occ_ran == 1 then flags[#flags + 1] = "OCC" end
    if r.route_rebuilt == 1 then flags[#flags + 1] = "REBUILD" elseif r.route_tick == 1 then flags[#flags + 1] = "RTE" end
    if r.ui_open == 1 then flags[#flags + 1] = "UI" end
    if r.gc_drop == 1 then flags[#flags + 1] = "GC" end
    print(string.format("  %5d %7.2f %8.3f %8.3f %8.3f %8.3f %8.3f %8.3f %8.3f  %3d/%3d/%2d   %4d/%4d    %s",
        r.frame, r.t_sec, r.frame_mod_ms, r.update_ms, r.occ_ms, r.route_ms, r.draw_mod_ms, r.beam_ms, r.callout_ms,
        r.ray_ground, oRays, r.ray_los, r.draw_beam, r.draw_callouts, table.concat(flags, ",")))
end

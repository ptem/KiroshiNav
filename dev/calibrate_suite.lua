#!/usr/bin/env luajit
-- Fits real in-game native cost constants (solUs, solGcB, rayUs, opUs) from a live
-- KiroshiNav_devprof_ab.csv capture and writes dev/calibration.json so dev/perf_suite.lua
-- projects realistic 9850X3D and mid-range CPU frame times instead of guessed numbers.
--
-- Usage:
--   luajit dev/calibrate_suite.lua <KiroshiNav_devprof_ab.csv> [--out=dev/calibration.json] [--mid-scale=3.0]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
package.path = scriptDir .. "/?.lua;" .. package.path
local Json = require("json_util")

local CSV_PATH = arg[1]
if not CSV_PATH then
    io.stderr:write("usage: luajit dev/calibrate_suite.lua <KiroshiNav_devprof_ab.csv> [--out=dev/calibration.json] [--mid-scale=3.0]\n")
    os.exit(1)
end

local OUT_PATH = scriptDir .. "/calibration.json"
local MID_SCALE = 3.0
for i = 2, #arg do
    local a = arg[i]
    local v = a:match("^%-%-out=(.+)$"); if v then OUT_PATH = v end
    v = a:match("^%-%-mid%-scale=(.+)$"); if v then MID_SCALE = tonumber(v) or MID_SCALE end
end

local f, err = io.open(CSV_PATH, "r")
if not f then
    io.stderr:write("error: cannot read " .. CSV_PATH .. ": " .. tostring(err) .. "\n")
    os.exit(1)
end

local metaLine = ""
local colIdx = {}
local byStage = {}

for rawLine in f:lines() do
    local line = rawLine:gsub("\r$", "")
    if line ~= "" then
        if line:sub(1, 1) == "#" then
            metaLine = line
        elseif not next(colIdx) then
            local i = 0
            for col in (line .. ","):gmatch("([^,]*),") do
                i = i + 1
                colIdx[col] = i
            end
        else
            local row = {}
            local i = 0
            for val in (line .. ","):gmatch("([^,]*),") do
                i = i + 1
                row[i] = val
            end
            local st = row[colIdx.stage] or "live"
            byStage[st] = byStage[st] or {}
            byStage[st][#byStage[st] + 1] = row
        end
    end
end
f:close()

local function num(row, name)
    local idx = colIdx[name]
    return idx and (tonumber(row[idx]) or 0.0) or 0.0
end

local function stageMeans(stName)
    local rows = byStage[stName]
    if not rows or #rows == 0 then return nil end
    local n = #rows
    local upd, drw, dt, gc, ops, rays = 0, 0, 0, 0, 0, 0
    for _, r in ipairs(rows) do
        upd = upd + num(r, "upd_us")
        drw = drw + num(r, "draw_us")
        dt = dt + num(r, "dt_ms")
        gc = gc + num(r, "gc_upd_kb") + num(r, "gc_draw_kb")
        ops = ops + num(r, "ops_quad") + num(r, "ops_line") + num(r, "ops_tri")
            + num(r, "ops_rect") + num(r, "ops_rect_mc") + num(r, "ops_text")
        rays = rays + num(r, "ray_gs") + num(r, "ray_gt")
            + num(r, "ray_oc") + num(r, "ray_os") + num(r, "ray_ov") + num(r, "ray_od")
            + num(r, "ray_los") + num(r, "ray_aud")
    end
    return {
        n = n, updUs = upd / n, drawUs = drw / n, dtMs = dt / n,
        gcKb = gc / n, ops = ops / n, rays = rays / n,
    }
end

local function clamp(x, lo, hi)
    if x < lo then return lo elseif x > hi then return hi end
    return x
end

local solUs = tonumber(metaLine:match("noop_us=([%d%.]+)")) or 0.55
local solGcB = tonumber(metaLine:match("noop_gc_b=([%d%.]+)")) or 260.0
local rayUs = 6.5
local opUs = 0.85
local rayGcB = 200.0
local notes = {}

-- 1. Fit marginal PhysX ray cost from 16_OCC_OFF vs 20_OCC_ALL_WITH_NEAR (or 18_OCC_VEHICLES).
local sOff = stageMeans("16_OCC_OFF")
local sOcc = stageMeans("20_OCC_ALL_WITH_NEAR") or stageMeans("18_OCC_VEHICLES")
if sOff and sOcc and (sOcc.rays - sOff.rays) >= 4.0 then
    local dUs = sOcc.updUs - sOff.updUs
    local dRays = sOcc.rays - sOff.rays
    if dUs > 0.0 then
        rayUs = clamp(dUs / dRays, 1.0, 80.0)
        notes[#notes + 1] = string.format("rayUs=%.2f from %s vs 16_OCC_OFF (dUpd=%.1fus / dRays=%.1f)",
            rayUs, stageMeans("20_OCC_ALL_WITH_NEAR") and "20_OCC_ALL_WITH_NEAR" or "18_OCC_VEHICLES", dUs, dRays)
    end
    local dGcB = (sOcc.gcKb - sOff.gcKb) * 1024.0
    if dGcB > 0.0 then
        rayGcB = clamp(dGcB / dRays, 32.0, 2048.0)
    end
else
    notes[#notes + 1] = "rayUs kept at default 6.50 (need 16_OCC_OFF and 20_OCC_ALL_WITH_NEAR with >=4 delta rays)"
end

-- 2. Fit marginal ImDrawList op cost from 06_DEFAULT_IDLE_WIN vs 09_WIDE_GLOW_STEADY / 10_HEAVY_RAILS_STEADY.
local sIdle = stageMeans("06_DEFAULT_IDLE_WIN") or stageMeans("04_EMPTY_IMGUI_WIN")
local sHeavy = stageMeans("10_HEAVY_RAILS_STEADY") or stageMeans("09_WIDE_GLOW_STEADY")
if sIdle and sHeavy and (sHeavy.ops - sIdle.ops) >= 100.0 then
    local dUs = sHeavy.drawUs - sIdle.drawUs
    local dOps = sHeavy.ops - sIdle.ops
    if dUs > 0.0 then
        opUs = clamp(dUs / dOps, 0.10, 15.0)
        notes[#notes + 1] = string.format("opUs=%.3f from %s vs %s (dDraw=%.1fus / dOps=%.0f)",
            opUs,
            stageMeans("10_HEAVY_RAILS_STEADY") and "10_HEAVY_RAILS_STEADY" or "09_WIDE_GLOW_STEADY",
            stageMeans("06_DEFAULT_IDLE_WIN") and "06_DEFAULT_IDLE_WIN" or "04_EMPTY_IMGUI_WIN",
            dUs, dOps)
    end
else
    notes[#notes + 1] = "opUs kept at default 0.85 (need idle vs Wide Glow/Heavy Rails with >=100 delta ops)"
end

local cal = {
    format = "kiroshinav_calibration_v1",
    source = CSV_PATH:match("([^/\\]+)$") or CSV_PATH,
    midCpuScale = MID_SCALE,
    solUs = math.floor(solUs * 1000 + 0.5) / 1000,
    solGcB = math.floor(solGcB * 10 + 0.5) / 10,
    rayUs = math.floor(rayUs * 100 + 0.5) / 100,
    rayGcB = math.floor(rayGcB * 10 + 0.5) / 10,
    opUs = math.floor(opUs * 1000 + 0.5) / 1000,
    notes = notes,
}

local outF = assert(io.open(OUT_PATH, "w"))
outF:write(Json.encode(cal, true) .. "\n")
outF:close()

print("Wrote calibration -> " .. OUT_PATH)
print(string.format("  solUs=%.3f us  solGcB=%.1f B  rayUs=%.2f us  rayGcB=%.1f B  opUs=%.3f us  midScale=%.1fx",
    cal.solUs, cal.solGcB, cal.rayUs, cal.rayGcB, cal.opUs, cal.midCpuScale))
for _, n in ipairs(notes) do
    print("  - " .. n)
end

#!/usr/bin/env luajit
-- Offline timeline analyzer, SVG path/elevation plotter, and camera filmstrip replayer
-- for 30-second dashcam dumps saved by dev/kn_repro.lua (KiroshiNav_repro_*.json).
--
-- Usage:
--   luajit dev/replay_repro.lua <repro.json> [--out=DIR] [--at=SEC] [--emit-test]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
package.path = scriptDir .. "/?.lua;src/?.lua;" .. package.path

local Json = require("json_util")
local Raster = require("raster_lib")

local REPRO_PATH = arg[1]
if not REPRO_PATH then
    io.stderr:write("usage: luajit dev/replay_repro.lua <repro.json> [--out=DIR] [--at=SEC] [--emit-test]\n")
    os.exit(1)
end

local OUT_DIR = nil
local AT_SEC = nil
local EMIT_TEST = false

for i = 2, #arg do
    local a = arg[i]
    local v = a:match("^%-%-out=(.+)$"); if v then OUT_DIR = v end
    v = a:match("^%-%-at=(.+)$"); if v then AT_SEC = tonumber(v) end
    if a == "--emit-test" then EMIT_TEST = true end
end

local f, err = io.open(REPRO_PATH, "r")
if not f then
    io.stderr:write("error: cannot read " .. REPRO_PATH .. ": " .. tostring(err) .. "\n")
    os.exit(1)
end
local data = Json.decode(f:read("*a"))
f:close()

-- Load optional 1-line note sidecar if present.
local note = data.note or ""
local notePath = REPRO_PATH:gsub("%.json$", ".note.txt")
local nf = io.open(notePath, "r")
if nf then
    local s = (nf:read("*a") or ""):gsub("%s+$", "")
    nf:close()
    if s ~= "" then note = s end
end

local ts = data.timestamp or "unknown"
OUT_DIR = OUT_DIR or ("dev/repro_out/" .. ts)
os.execute(string.format("mkdir -p %q", OUT_DIR))

local frames = data.frames or {}
local routes = data.routes or {}
local rawTicks = data.rawTicks or {}
local occs = data.occlusions or {}
local events = data.events or {}

local routeByGen, occByGen, rawByGen = {}, {}, {}
for _, r in ipairs(routes) do routeByGen[r.gen] = r end
for _, o in ipairs(occs) do occByGen[o.gen] = o end
for _, rw in ipairs(rawTicks) do rawByGen[rw.gen] = rw end

local span = (#frames >= 2) and (frames[#frames].t - frames[1].t) or 0.0
print("================================================================================")
print("KiroshiNav 30s Dashcam Repro: " .. REPRO_PATH)
if note ~= "" then print("Note: " .. note) end
print(string.format("Window: t=%.2f..%.2fs (%.2fs) | frames=%d | rawTicks=%d | routes=%d | occPasses=%d | events=%d",
    data.tStart or 0, data.tEnd or 0, span, #frames, #rawTicks, #routes, #occs, #events))
print("================================================================================")

-- 1. Print events & route rebuild timeline + automatic anomaly detection.
local anomalies = {}
print("\nEvents & Route Rebuilds:")
for _, e in ipairs(events) do
    print(string.format("  t=%7.2fs  [%-6s]  %s", e.t or 0, e.kind or "", e.detail or ""))
end

for _, rt in ipairs(routes) do
    local samples = rt.samples or {}
    local unsnap, blk, terr, maxDz = 0, 0, 0, 0.0
    local maxDzAtS = 0.0
    for i = 1, #samples do
        local s = samples[i]
        local fl = s[7] or 0
        if (fl % 2) == 1 then unsnap = unsnap + 1 end
        if math.floor(fl / 2) % 2 == 1 then blk = blk + 1 end
        if math.floor(fl / 4) % 2 == 1 then terr = terr + 1 end
        if i > 1 then
            local dz = math.abs(s[3] - samples[i - 1][3])
            if dz > maxDz then maxDz = dz; maxDzAtS = s[4] or 0 end
        end
    end
    print(string.format("  Route gen=%d t=%.2fs (%s, %s, n=%d, raw=%d): unsnap=%d blk=%d terr=%d maxStepDz=%.2fm@s=%.0fm gndRays=%d",
        rt.gen, rt.t or 0, rt.reason or "?", rt.isDriving and "drv" or "walk",
        #samples, #(rt.rawPoints or {}), unsnap, blk, terr, maxDz, maxDzAtS, #(rt.gndRays or {})))
    if maxDz > 0.65 then
        anomalies[#anomalies + 1] = string.format("route gen=%d steep Z step %.2fm at s=%.1fm", rt.gen, maxDz, maxDzAtS)
    end
    if blk >= 5 then
        anomalies[#anomalies + 1] = string.format("route gen=%d has %d blocked samples", rt.gen, blk)
    end
    -- Detect front fold-back spur in rawPoints.
    local rp = rt.rawPoints or {}
    if #rp >= 3 then
        local a, b, c = rp[1], rp[2], rp[3]
        local ax, ay = b[1] - a[1], b[2] - a[2]
        local bx, by = c[1] - b[1], c[2] - b[2]
        local la2, lb2 = ax * ax + ay * ay, bx * bx + by * by
        if la2 > 1e-4 and lb2 > 1e-4 then
            local dot = ax * bx + ay * by
            if dot < 0 and (dot * dot) > (0.25 * la2 * lb2) then
                anomalies[#anomalies + 1] = string.format("route gen=%d rawPoints[1->2->3] has front fold-back spur", rt.gen)
            end
        end
    end
end

-- Check raw GPS tick stream for silent drops or geometry jumps without a rebuild.
if #rawTicks > 0 then
    local fullTicks, emptyTicks = 0, 0
    for _, rw in ipairs(rawTicks) do
        if rw.empty then emptyTicks = emptyTicks + 1
        elseif rw.points then fullTicks = fullTicks + 1 end
    end
    print(string.format("\nRaw GPS Ticks: total=%d | fullSnapshots=%d | tailDeduped=%d | empty=%d",
        #rawTicks, fullTicks, #rawTicks - fullTicks - emptyTicks, emptyTicks))
end

if #anomalies > 0 then
    print("\nDetected Anomalies:")
    for _, a in ipairs(anomalies) do print("  ! " .. a) end
else
    print("\nDetected Anomalies: none")
end

-- 2. Render SVG top-down XY map and (s, Z) elevation plot for the latest active route.
local targetRoute = routes[#routes]
if targetRoute and targetRoute.samples and #targetRoute.samples >= 2 then
    local samples = targetRoute.samples
    local rp = targetRoute.rawPoints or {}
    local gnd = targetRoute.gndRays or {}

    -- Top-down XY SVG
    local minX, maxX, minY, maxY = 1e9, -1e9, 1e9, -1e9
    local function fitXY(x, y)
        if x < minX then minX = x end; if x > maxX then maxX = x end
        if y < minY then minY = y end; if y > maxY then maxY = y end
    end
    for _, s in ipairs(samples) do fitXY(s[1], s[2]) end
    for _, p in ipairs(rp) do fitXY(p[1], p[2]) end
    for _, fr in ipairs(frames) do if fr.p then fitXY(fr.p[1], fr.p[2]) end end
    local pad = 8.0
    minX, maxX, minY, maxY = minX - pad, maxX + pad, minY - pad, maxY + pad
    local W, H = 960, 720
    local scale = math.min((W - 60) / math.max(1, maxX - minX), (H - 60) / math.max(1, maxY - minY))
    local function mx(x) return 30 + (x - minX) * scale end
    local function my(y) return H - 30 - (y - minY) * scale end

    local svg = {
        string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" style="background:#0d1118;font-family:monospace">', W, H),
        string.format('<text x="16" y="22" fill="#e6edf3" font-size="14">Top-Down XY (route gen=%d, %s) %s</text>', targetRoute.gen, targetRoute.reason or "", note),
    }
    -- Raw GPS polyline (orange)
    if #rp >= 2 then
        local pts = {}
        for _, p in ipairs(rp) do pts[#pts + 1] = string.format("%.1f,%.1f", mx(p[1]), my(p[2])) end
        svg[#svg + 1] = '<polyline fill="none" stroke="#ff9f1c" stroke-width="2" stroke-dasharray="5,4" points="' .. table.concat(pts, " ") .. '"/>'
    end
    -- Processed spline colored by snap flags
    for i = 1, #samples - 1 do
        local a, b = samples[i], samples[i + 1]
        local fl = a[7] or 0
        local col = "#3be87a" -- static snapped
        if math.floor(fl / 2) % 2 == 1 then col = "#ff4455" -- blocked
        elseif (fl % 2) == 1 then col = "#e056fd" -- unsnapped
        elseif math.floor(fl / 4) % 2 == 1 then col = "#f9ca24" end -- terrain
        svg[#svg + 1] = string.format('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="%s" stroke-width="2.5"/>',
            mx(a[1]), my(a[2]), mx(b[1]), my(b[2]), col)
    end
    -- Player trajectory (white)
    if #frames >= 2 then
        local pts = {}
        for i = 1, #frames, math.max(1, math.floor(#frames / 250)) do
            local fr = frames[i]
            if fr.p then pts[#pts + 1] = string.format("%.1f,%.1f", mx(fr.p[1]), my(fr.p[2])) end
        end
        svg[#svg + 1] = '<polyline fill="none" stroke="#ffffff" stroke-width="1.5" opacity="0.8" points="' .. table.concat(pts, " ") .. '"/>'
    end
    svg[#svg + 1] = '</svg>'
    local fxy = assert(io.open(OUT_DIR .. "/map_xy.svg", "w"))
    fxy:write(table.concat(svg, "\n"))
    fxy:close()

    -- Elevation (s, Z) SVG
    local minS, maxS, minZ, maxZ = 1e9, -1e9, 1e9, -1e9
    for _, s in ipairs(samples) do
        local sv, zv, rz = s[4] or 0, s[3] or 0, s[6] or s[3] or 0
        if sv < minS then minS = sv end; if sv > maxS then maxS = sv end
        if zv < minZ then minZ = zv end; if zv > maxZ then maxZ = zv end
        if rz < minZ then minZ = rz end; if rz > maxZ then maxZ = rz end
    end
    minZ, maxZ = minZ - 1.5, maxZ + 1.5
    local EW, EH = 960, 420
    local function ex(sv) return 50 + ((sv - minS) / math.max(1.0, maxS - minS)) * (EW - 80) end
    local function ez(zv) return EH - 40 - ((zv - minZ) / math.max(0.5, maxZ - minZ)) * (EH - 80) end

    local esvg = {
        string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" style="background:#0d1118;font-family:monospace">', EW, EH),
        string.format('<text x="16" y="22" fill="#e6edf3" font-size="14">Elevation Profile (s=%.0f..%.0fm, Z=%.1f..%.1fm) green=final yellow=rawSnappedZ</text>', minS, maxS, minZ, maxZ),
    }
    local rawZPts, finZPts = {}, {}
    for _, s in ipairs(samples) do
        rawZPts[#rawZPts + 1] = string.format("%.1f,%.1f", ex(s[4] or 0), ez(s[6] or s[3] or 0))
        finZPts[#finZPts + 1] = string.format("%.1f,%.1f", ex(s[4] or 0), ez(s[3] or 0))
    end
    esvg[#esvg + 1] = '<polyline fill="none" stroke="#f9ca24" stroke-width="1.5" opacity="0.7" points="' .. table.concat(rawZPts, " ") .. '"/>'
    esvg[#esvg + 1] = '<polyline fill="none" stroke="#3be87a" stroke-width="2.2" points="' .. table.concat(finZPts, " ") .. '"/>'
    esvg[#esvg + 1] = '</svg>'
    local fsz = assert(io.open(OUT_DIR .. "/profile_sz.svg", "w"))
    fsz:write(table.concat(esvg, "\n"))
    fsz:close()
    print(string.format("\nWrote plots: %s/map_xy.svg and %s/profile_sz.svg", OUT_DIR, OUT_DIR))
end

-- 3. Replay camera frames through Render.drawSplineBeam + Callouts to filmstrip PNGs.
_G.spdlog = { info = function() end, warning = function() end, error = function() end }
_G.json = { encode = function() return "{}" end, decode = function() return {} end }
_G.IsDefined = function(x) return x ~= nil end
_G.NameToString = function(x) return tostring(x or "") end
_G.Vector4 = { new = function(x, y, z, w) return { x = x or 0, y = y or 0, z = z or 0, w = w or 1 } end }
_G.Game = { GetSpatialQueriesSystem = function() return nil end }
_G.ImGui = {}

local Config = require("config")
local Route = require("route")
local Render = require("render")
local Callouts = require("callouts")

local cfg = data.cfg or Config.deepCopy(Config.DEFAULTS)
local latestT = (#frames > 0) and frames[#frames].t or 0.0
local targets = AT_SEC and { AT_SEC } or { latestT - 2.5, latestT - 1.5, latestT - 0.75, latestT }

local function findNearestFrame(targetT)
    local best, bestD = nil, 1e9
    for _, fr in ipairs(frames) do
        if fr.view then
            local d = math.abs(fr.t - targetT)
            if d < bestD then bestD, best = d, fr end
        end
    end
    return best
end

local rendered = 0
for idx, tt in ipairs(targets) do
    local fr = findNearestFrame(tt)
    local rt = fr and routeByGen[fr.rGen] or nil
    if fr and rt and rt.samples and #rt.samples >= 2 then
        local vw = fr.view
        local view = {
            origin = { x = vw.o[1], y = vw.o[2], z = vw.o[3] },
            forward = { x = vw.f[1], y = vw.f[2], z = vw.f[3] },
            right = { x = vw.r[1], y = vw.r[2], z = vw.r[3] },
            up = { x = vw.u[1], y = vw.u[2], z = vw.u[3] },
            fov = vw.fov or 80.0,
            aspect = vw.asp or (vw.w / vw.h),
            tanHalfFov = math.tan(math.rad(vw.fov or 80.0) * 0.5),
            w = vw.w or 2560,
            h = vw.h or 1440,
        }
        local samples = {}
        for i, s in ipairs(rt.samples) do
            samples[i] = { x = s[1], y = s[2], z = s[3], s = s[4], arc = s[5] }
        end
        local manList = {}
        if rt.maneuvers then
            for i, m in ipairs(rt.maneuvers) do
                local mArc = m.arc or (m.idx and samples[m.idx] and samples[m.idx].arc) or m.s or 0.0
                manList[i] = {
                    kind = m.kind, dir = m.dir, angle = m.angle, s = m.s, arc = mArc, idx = m.idx,
                    pos = m.pos and { x = m.pos[1], y = m.pos[2], z = m.pos[3] } or nil,
                }
            end
        end
        local playerPos = { x = fr.p[1], y = fr.p[2], z = fr.p[3] }
        local maxArc = samples[#samples].arc or rt.totalDist or 0.0
        local routeObj = {
            samples = samples,
            maneuvers = manList,
            baseTotalDist = maxArc,
            totalDist = rt.totalDist or maxArc,
            isDriving = rt.isDriving,
            isFlight = rt.isFlight,
            state = rt.state,
        }
        -- Recompute live s = arc - playerArc at fr.t so near/far fades, horizon, and occ intervals align.
        if Route.updatePlayerProgress then
            Route.updatePlayerProgress(routeObj, playerPos)
        end

        local occ = occByGen[fr.oGen]
        local occMap = occ and { intervals = occ.intervals } or nil
        local profile = fr.drv and cfg.driving or cfg.walking
        local rgb = (Route.colorForState and Route.colorForState(rt.state, cfg)) or { 45, 220, 255 }
        local steady = Render.makeLayerSteadyMasks(profile, routeObj.totalDist or samples[#samples].s, fr.drv, 1.0)
        local pulseMask = nil
        if fr.pw and #fr.pw >= 5 then
            local waves = { {
                elapsed = fr.pw[1], duration = fr.pw[2],
                speed = fr.pw[3], reach = fr.pw[4], startS = fr.pw[5],
            } }
            pulseMask = Render.makeLayerPulseMasks(waves, profile, 1.0, nil, fr.drv)
        end

        local canvas = Raster.newCanvas(view.w, view.h, 0.5)
        _G.ImGui = canvas:makeImGuiMock()
        Render.drawSplineBeam({}, view, samples, {
            rgb = rgb, zOffset = fr.drv and 0.14 or 0.08,
            steadyMaskFn = steady, pulseMaskFn = pulseMask, occlusionMap = occMap,
            cfg = cfg, profile = profile, isDriving = fr.drv,
            alphaMult = math.max(0.2, fr.vis or 1.0), lumBoost = 1.0,
            playerPos = playerPos, speed = fr.spd or 0.0,
        })
        if fr.manIdx and fr.manIdx > 0 then
            for _, m in ipairs(manList) do
                if m.idx == fr.manIdx and m.pos then
                    Callouts.drawTurnCallout({}, view, m, {
                        rgb = rgb, alpha = 0.9, urgency = 0.0, isDriving = fr.drv,
                        playerPos = playerPos, cfg = cfg,
                        samples = samples, occMap = occMap, timeSec = fr.t, lumBoost = 1.0,
                    })
                    break
                end
            end
        end
        if (fr.uturn or 0.0) > 0.02 then
            Callouts.drawUTurnIndicator({}, view, {
                rgb = rgb, alpha = fr.uturn * (cfg.opacity or 1.0) * math.max(0.2, fr.vis or 1.0),
                pulseBoost = fr.pulse == true, timeSec = fr.t, lumBoost = 1.0, cfg = cfg,
            })
        end
        canvas:finalizeOverdrawStats()
        local fname = string.format("%s/frame_%02d_t%.2f.png", OUT_DIR, idx, fr.t)
        Raster.saveRgbPng(canvas.rgba, canvas.w, canvas.h, fname)
        Raster.saveRgbPng(canvas.wire, canvas.w, canvas.h, fname:gsub("%.png$", "_wire.png"))
        rendered = rendered + 1
        print(string.format("  Replayed t=%.2fs -> %s (ops=%d bowties=%d maxOv=%d)",
            fr.t, fname, canvas.stats.ops, canvas.stats.bowtieQuads, canvas.stats.maxOverdraw))
    end
end

if EMIT_TEST and targetRoute and targetRoute.rawPoints then
    print("\n--- Pasteable verify_route.lua fixture ---")
    print("local reproRawPts = {")
    for _, p in ipairs(targetRoute.rawPoints) do
        print(string.format("    { x = %.2f, y = %.2f, z = %.2f },", p[1], p[2], p[3]))
    end
    print("}")
end

#!/usr/bin/env luajit
-- Offline frame renderer & before/after image comparison tool for KiroshiNav.
-- Captures KiroshiNav's exact 2D ImDrawList output across canonical driving/walking views
-- and resolutions (1920x1080, 2560x1440, 3440x1440), saves normal + wireframe + overdraw
-- heatmap PNGs, checks geometry invariants (NaN, bowtie quads, zero-alpha, off-screen waste),
-- and optionally renders before/after pixel diffs against any git ref (commit, tag, branch).
--
-- Usage:
--   luajit dev/render_snapshots.lua [--src=DIR] [--out=DIR] [--res=1440p|all] [--scale=0.5] [--check]
--   luajit dev/render_snapshots.lua --compare=<git-ref> [--out=DIR] [--res=1440p|all]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
package.path = scriptDir .. "/?.lua;" .. package.path

local Raster = require("raster_lib")
local Json = require("json_util")

local SRC_DIR = "src"
local OUT_DIR = "dev/snapshots/latest"
local RES_MODE = "1440p" -- "1440p" | "all" (1080p, 1440p, 3440x1440)
local RENDER_SCALE = 0.5
local CHECK_MODE = false
local COMPARE_REF = nil
local WRITE_IMAGES = true

for i = 1, #arg do
    local a = arg[i]
    local v = a:match("^%-%-src=(.+)$"); if v then SRC_DIR = v end
    v = a:match("^%-%-out=(.+)$"); if v then OUT_DIR = v end
    v = a:match("^%-%-res=(.+)$"); if v then RES_MODE = v end
    v = a:match("^%-%-scale=(.+)$"); if v then RENDER_SCALE = tonumber(v) or RENDER_SCALE end
    v = a:match("^%-%-compare=(.+)$"); if v then COMPARE_REF = v end
    if a == "--check" then CHECK_MODE = true end
    if a == "--no-images" then WRITE_IMAGES = false end
end

local function mkdirP(dir)
    os.execute(string.format("mkdir -p %q", dir))
end

-- Compare mode: extract git ref to /tmp, render both refs, compute pixel + stat diffs.
if COMPARE_REF then
    math.randomseed(os.time() + math.floor(os.clock() * 1e6))
    local tmpDir = string.format("/tmp/kn_snap_cmp_%d_%d", os.time(), math.random(10000, 99999))
    mkdirP(tmpDir .. "/ref")
    mkdirP(OUT_DIR)
    local rc = os.execute(string.format("git archive %q src | tar -x -C %q/ref", COMPARE_REF, tmpDir))
    if rc ~= 0 and rc ~= true then
        io.stderr:write("error: git archive failed for ref " .. COMPARE_REF .. "\n")
        os.exit(1)
    end
    local selfPath = debug.getinfo(1, "S").source:gsub("^@", "")
    local luajitBin = arg[-1] or "luajit"
    local cmdA = string.format("%q %q --src=%q --out=%q --res=%q --scale=%.3f",
        luajitBin, selfPath, tmpDir .. "/ref/src", OUT_DIR .. "/before_" .. COMPARE_REF, RES_MODE, RENDER_SCALE)
    local cmdB = string.format("%q %q --src=%q --out=%q --res=%q --scale=%.3f",
        luajitBin, selfPath, SRC_DIR, OUT_DIR .. "/after", RES_MODE, RENDER_SCALE)
    assert(os.execute(cmdA) == 0, "before render failed")
    assert(os.execute(cmdB) == 0, "after render failed")

    local function readJson(p)
        local f = assert(io.open(p, "r"))
        local s = f:read("*a")
        f:close()
        return Json.decode(s)
    end
    local sumA = readJson(OUT_DIR .. "/before_" .. COMPARE_REF .. "/summary.json")
    local sumB = readJson(OUT_DIR .. "/after/summary.json")
    local mapA = {}
    for _, item in ipairs(sumA.scenes) do mapA[item.key] = item end

    print("======================================================================================================")
    print(string.format("BEFORE (%s)  vs  AFTER (%s)  | out=%s", COMPARE_REF, SRC_DIR, OUT_DIR))
    print("======================================================================================================")
    print(string.format("%-32s %13s %11s %10s %10s %10s",
        "SCENE", "ops (A->B)", "maxOv(A->B)", "bowties", "zeroAlpha", "pxDiff%"))
    print(string.rep("-", 96))

    local ffi = require("ffi")
    local function loadPngRgb(pngPath, w, h)
        local ppm = pngPath .. ".read.ppm"
        os.execute(string.format("magick %q %q 2>/dev/null || convert %q %q 2>/dev/null", pngPath, ppm, pngPath, ppm))
        local f = io.open(ppm, "rb")
        if not f then return nil end
        local data = f:read("*a")
        f:close()
        os.remove(ppm)
        local headerEnd = data:find("\n255\n", 1, true)
        if not headerEnd then return nil end
        local payload = data:sub(headerEnd + 5)
        if #payload < w * h * 3 then return nil end
        local buf = ffi.new("uint8_t[?]", w * h * 3)
        ffi.copy(buf, payload, w * h * 3)
        return buf
    end

    mkdirP(OUT_DIR .. "/diff")
    for _, b in ipairs(sumB.scenes) do
        local a = mapA[b.key]
        local pxPct = 0.0
        if a and a.w == b.w and a.h == b.h then
            local pA = OUT_DIR .. "/before_" .. COMPARE_REF .. "/" .. b.key .. ".png"
            local pB = OUT_DIR .. "/after/" .. b.key .. ".png"
            local rA = loadPngRgb(pA, b.w, b.h)
            local rB = loadPngRgb(pB, b.w, b.h)
            if rA and rB then
                local diffBuf, ds = Raster.diffRgb(rA, rB, b.w, b.h)
                pxPct = ds.changedPct
                Raster.saveRgbPng(diffBuf, b.w, b.h, OUT_DIR .. "/diff/" .. b.key .. "_diff.png")
            end
        end
        print(string.format("%-32s %5d->%-6d %4d->%-5d %4d->%-4d %4d->%-4d %8.2f%%",
            b.key,
            a and a.ops or 0, b.ops,
            a and a.maxOverdraw or 0, b.maxOverdraw,
            a and a.bowtieQuads or 0, b.bowtieQuads,
            a and a.zeroAlpha or 0, b.zeroAlpha,
            pxPct
        ))
    end
    os.execute(string.format("rm -rf %q", tmpDir))
    os.exit(0)
end

-- Single-source snapshot pass.
package.path = SRC_DIR .. "/?.lua;" .. package.path

_G.spdlog = { info = function() end, warning = function() end, error = function() end }
_G.json = { encode = function() return "{}" end, decode = function() return {} end }
_G.IsDefined = function(x) return x ~= nil end
_G.NameToString = function(x) return tostring(x or "") end
_G.Vector4 = { new = function(x, y, z, w) return { x = x or 0, y = y or 0, z = z or 0, w = w or 1 } end }
_G.Transform = { new = function() return { GetPosition = function() return { x = 0, y = 0, z = 0 } end } end }
_G.Game = { GetSpatialQueriesSystem = function() return nil end }
_G.ImGui = {}

local Config = require("config")
local Profiles = require("profiles")
local Render = require("render")
local Callouts = require("callouts")

local function makeCfg(presetName, isDriving)
    local cfg = Config.deepCopy(Config.DEFAULTS)
    local mode = isDriving and "driving" or "walking"
    for _, p in ipairs(Profiles.list(mode, nil)) do
        if p.name == presetName then Profiles.apply(mode, p, cfg) end
    end
    return cfg
end

local function makeView(w, h, ox, oy, oz, fx, fy, fz, fov)
    local fl = math.sqrt(fx * fx + fy * fy + fz * fz)
    fx, fy, fz = fx / fl, fy / fl, fz / fl
    local rx, ry, rz = fy, -fx, 0.0
    local rl = math.sqrt(rx * rx + ry * ry)
    rx, ry = rx / rl, ry / rl
    local ux = ry * fz - rz * fy
    local uy = rz * fx - rx * fz
    local uz = rx * fy - ry * fx
    return {
        origin = { x = ox, y = oy, z = oz },
        forward = { x = fx, y = fy, z = fz },
        right = { x = rx, y = ry, z = rz },
        up = { x = ux, y = uy, z = uz },
        fov = fov or 80.0,
        aspect = w / h,
        tanHalfFov = math.tan(math.rad(fov or 80.0) * 0.5),
        w = w, h = h,
    }
end

local function buildSamplesFromPolyline(pts, step, playerArc)
    playerArc = playerArc or 0.0
    local samples = {}
    local cum = 0.0
    for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local seg = math.sqrt(dx * dx + dy * dy + dz * dz)
        local nSub = math.max(1, math.floor(seg / step + 0.5))
        for k = 0, nSub - 1 do
            local t = k / nSub
            local arcVal = cum + seg * t
            samples[#samples + 1] = {
                x = a[1] + dx * t, y = a[2] + dy * t, z = a[3] + dz * t,
                s = arcVal - playerArc, arc = arcVal,
            }
        end
        cum = cum + seg
    end
    local last = pts[#pts]
    samples[#samples + 1] = { x = last[1], y = last[2], z = last[3], s = cum - playerArc, arc = cum }
    return samples
end

local function buildHighwaySamples()
    -- Gentle sweeping Night City arterial with slight S-curve & smooth grade so the beam
    -- fills the lower-to-mid viewport cleanly at Cyberpunk's 55-deg vertical FOV.
    local pts = {
        { 0.0,   0, 0.0 },
        { 0.0,  14, 0.0 },
        { 0.8,  28, 0.05 },
        { 3.0,  44, 0.15 },
        { 5.5,  62, 0.25 },
        { 4.0,  82, 0.30 },
        { -2.0, 102, 0.25 },
        { -14.0, 120, 0.10 },
        { -34.0, 132, 0.0 },
        { -68.0, 136, 0.0 },
    }
    return buildSamplesFromPolyline(pts, 1.15, 0.0)
end

local function buildHillCrestSamples()
    -- Steep vertical crest turnaround edge case (road rises to eye-level then drops away).
    local pts = {}
    for y = 0, 120, 12 do pts[#pts + 1] = { 0, y, math.sin(y * 0.03) * 1.4 } end
    pts[#pts + 1] = { -10, 134, 0.2 }
    pts[#pts + 1] = { -28, 142, 0.0 }
    return buildSamplesFromPolyline(pts, 1.15, 0.0)
end

local function buildTurn90Samples(playerArc)
    local pts = {
        { 0, 0, 0 }, { 0, 14, 0 }, { 0, 26, 0.0 }, { -2.5, 31, 0.0 },
        { -9, 34, 0.0 }, { -24, 34, 0.0 }, { -58, 34, 0.0 },
    }
    return buildSamplesFromPolyline(pts, 1.0, playerArc or 0.0)
end

local function buildHairpinSamples(playerArc)
    local pts = {
        { 0, 0, 0 }, { 0, 14, 0 }, { 0, 24, 0.0 },
        { -2.5, 29, 0.0 }, { -7.0, 30.0, 0.0 }, { -11.0, 26.5, 0.0 },
        { -12.0, 16, 0.0 }, { -12.5, 2, 0.0 },
    }
    return buildSamplesFromPolyline(pts, 0.85, playerArc or 0.0)
end

local function buildWalkSamples()
    local pts = {
        { 0, 0, 0 }, { 0.3, 6, 0 }, { 1.2, 13, 0.1 }, { 0.4, 20, 0.35 },
        { -3.5, 26, 0.7 }, { -10.5, 30, 1.1 }, { -18, 36, 1.1 },
    }
    return buildSamplesFromPolyline(pts, 0.45, 0.0)
end

local RESOLUTIONS = (RES_MODE == "all")
    and {
        { tag = "1080p", w = 1920, h = 1080 },
        { tag = "1440p", w = 2560, h = 1440 },
        { tag = "uw1440", w = 3440, h = 1440 },
    }
    or {
        { tag = "1440p", w = 2560, h = 1440 },
    }

local SCENES = {
    {
        name = "highway_wide_glow",
        run = function(list, w, h)
            local cfg = makeCfg("Wide Glow", true)
            local samples = buildHighwaySamples()
            local view = makeView(w, h, 0, -4.5, 2.8, 0.02, 1, -0.14, 55)
            local steady = Render.makeLayerSteadyMasks(cfg.driving, samples[#samples].s, true, 1.0)
            local waves = { { elapsed = 0.28, duration = 1.6, speed = 125.0, reach = 190.0, startS = 1.0 } }
            local pulse = Render.makeLayerPulseMasks(waves, cfg.driving, 1.0, nil, true)
            Render.drawSplineBeam(list, view, samples, {
                rgb = { 45, 220, 255 }, zOffset = 0.14, steadyMaskFn = steady, pulseMaskFn = pulse,
                cfg = cfg, profile = cfg.driving, isDriving = true, alphaMult = 1.0, lumBoost = 1.0,
                playerPos = { x = 0, y = 0, z = 0 }, speed = 22.0,
            })
        end,
    },
    {
        name = "hill_crest_fold",
        run = function(list, w, h)
            local cfg = makeCfg("Wide Glow", true)
            local samples = buildHillCrestSamples()
            local view = makeView(w, h, 0, -4.0, 2.2, 0, 1, -0.07, 55)
            local steady = Render.makeLayerSteadyMasks(cfg.driving, samples[#samples].s, true, 1.0)
            Render.drawSplineBeam(list, view, samples, {
                rgb = { 45, 220, 255 }, zOffset = 0.14, steadyMaskFn = steady,
                cfg = cfg, profile = cfg.driving, isDriving = true, alphaMult = 1.0, lumBoost = 1.0,
                playerPos = { x = 0, y = 0, z = 0 }, speed = 22.0,
            })
        end,
    },
    {
        name = "turn90_ground_chev",
        run = function(list, w, h)
            local cfg = makeCfg("Wide Glow", true)
            cfg.driving.calloutStyle = "ground"
            cfg.driving.calloutLuminosity = 1.0
            local samples = buildTurn90Samples(10.0)
            local view = makeView(w, h, 0, 5.5, 3.0, -0.08, 1, -0.17, 55)
            local steady = Render.makeLayerSteadyMasks(cfg.driving, samples[#samples].s, true, 1.0)
            Render.drawSplineBeam(list, view, samples, {
                rgb = { 45, 220, 255 }, zOffset = 0.14, steadyMaskFn = steady,
                cfg = cfg, profile = cfg.driving, isDriving = true, alphaMult = 1.0, lumBoost = 1.0,
                playerPos = { x = 0, y = 10, z = 0 }, speed = 15.0,
            })
            local manIdx = 31
            local man = { kind = "turn", dir = "left", angle = 90, s = samples[manIdx].s, idx = manIdx, pos = samples[manIdx] }
            Callouts.drawTurnCallout(list, view, man, {
                rgb = { 45, 220, 255 }, alpha = 0.92, urgency = 0.2, isDriving = true,
                playerPos = { x = 0, y = 10, z = 0 }, cfg = cfg, samples = samples, timeSec = 1.0, lumBoost = 1.0,
            })
        end,
    },
    {
        name = "turn90_float_icon",
        run = function(list, w, h)
            local cfg = makeCfg("Default", true)
            cfg.driving.calloutStyle = "icon"
            cfg.driving.calloutLuminosity = 1.0
            local samples = buildTurn90Samples(10.0)
            local view = makeView(w, h, 0, 5.5, 3.0, -0.08, 1, -0.17, 55)
            local manIdx = 31
            local man = { kind = "turn", dir = "left", angle = 90, s = samples[manIdx].s, idx = manIdx, pos = samples[manIdx] }
            Callouts.drawTurnCallout(list, view, man, {
                rgb = { 45, 220, 255 }, alpha = 0.92, urgency = 0.2, isDriving = true,
                playerPos = { x = 0, y = 10, z = 0 }, cfg = cfg, samples = samples, timeSec = 1.0, lumBoost = 1.0,
            })
        end,
    },
    {
        name = "hairpin_swallowtail",
        run = function(list, w, h)
            local cfg = makeCfg("Heavy Rails", true)
            local samples = buildHairpinSamples(6.0)
            local view = makeView(w, h, -2.5, 1.5, 4.2, -0.18, 1, -0.25, 56)
            local steady = Render.makeLayerSteadyMasks(cfg.driving, samples[#samples].s, true, 1.0)
            Render.drawSplineBeam(list, view, samples, {
                rgb = { 255, 185, 50 }, zOffset = 0.14, steadyMaskFn = steady,
                cfg = cfg, profile = cfg.driving, isDriving = true, alphaMult = 1.0, lumBoost = 1.0,
                playerPos = { x = 0, y = 6, z = 0 }, speed = 12.0,
            })
        end,
    },
    {
        name = "occ_car_hull",
        run = function(list, w, h)
            local cfg = makeCfg("Wide Glow", true)
            local samples = buildHighwaySamples()
            local view = makeView(w, h, 0, -4.5, 2.8, 0.02, 1, -0.14, 55)
            local steady = Render.makeLayerSteadyMasks(cfg.driving, samples[#samples].s, true, 1.0)
            local occMap = { intervals = { { 12.0, 24.0 }, { 48.0, 68.0 } } }
            Render.drawSplineBeam(list, view, samples, {
                rgb = { 45, 220, 255 }, zOffset = 0.14, steadyMaskFn = steady, occlusionMap = occMap,
                cfg = cfg, profile = cfg.driving, isDriving = true, alphaMult = 1.0, lumBoost = 1.0,
                playerPos = { x = 0, y = 0, z = 0 }, speed = 18.0,
            })
        end,
    },
    {
        name = "uturn_hud",
        run = function(list, w, h)
            local cfg = makeCfg("Default", true)
            local view = makeView(w, h, 0, 0, 2.0, 0, 1, 0, 55)
            Callouts.drawUTurnIndicator(list, view, {
                rgb = { 255, 95, 75 }, alpha = 0.90, pulseBoost = true, timeSec = 1.25, lumBoost = 1.0, cfg = cfg,
            })
        end,
    },
    {
        name = "walk_heavy_rails",
        run = function(list, w, h)
            local cfg = makeCfg("Heavy Rails", false)
            local samples = buildWalkSamples()
            local view = makeView(w, h, 0, -1.0, 1.85, -0.05, 1, -0.22, 58)
            local steady = Render.makeLayerSteadyMasks(cfg.walking, samples[#samples].s, false, 1.0)
            Render.drawSplineBeam(list, view, samples, {
                rgb = { 70, 245, 160 }, zOffset = 0.08, steadyMaskFn = steady,
                cfg = cfg, profile = cfg.walking, isDriving = false, alphaMult = 1.0, lumBoost = 1.0,
                playerPos = { x = 0, y = 0, z = 0 }, speed = 3.0,
            })
        end,
    },
}

if WRITE_IMAGES then mkdirP(OUT_DIR) end

local summary = { src = SRC_DIR, resMode = RES_MODE, scale = RENDER_SCALE, scenes = {} }
local failures = {}

print(string.format("Rendering %d scenes x %d resolution(s) (scale=%.2f) -> %s", #SCENES, #RESOLUTIONS, RENDER_SCALE, OUT_DIR))
print(string.format("%-32s %6s %5s %5s %5s %5s %6s %7s %7s",
    "SCENE", "ops", "quad", "line", "rMC", "bowt", "0alpha", "maxOv", "avgOv"))
print(string.rep("-", 92))

for _, res in ipairs(RESOLUTIONS) do
    for _, sc in ipairs(SCENES) do
        local canvas = Raster.newCanvas(res.w, res.h, RENDER_SCALE)
        _G.ImGui = canvas:makeImGuiMock()
        sc.run({}, res.w, res.h)
        canvas:finalizeOverdrawStats()

        local st = canvas.stats
        local avgOv = st.coveredPx > 0 and (st.totalOverdrawPx / st.coveredPx) or 0.0
        local key = sc.name .. "_" .. res.tag
        print(string.format("%-32s %6d %5d %5d %5d %5d %6d %7d %7.2f",
            key, st.ops, st.quad, st.line, st.rect_mc, st.bowtieQuads, st.zeroAlpha, st.maxOverdraw, avgOv))

        if WRITE_IMAGES then
            Raster.saveRgbPng(canvas.rgba, canvas.w, canvas.h, OUT_DIR .. "/" .. key .. ".png")
            Raster.saveRgbPng(canvas.wire, canvas.w, canvas.h, OUT_DIR .. "/" .. key .. "_wire.png")
            Raster.saveRgbPng(canvas:buildHeatmapRgb(), canvas.w, canvas.h, OUT_DIR .. "/" .. key .. "_overdraw.png")
        end

        summary.scenes[#summary.scenes + 1] = {
            key = key, scene = sc.name, res = res.tag, w = canvas.w, h = canvas.h,
            ops = st.ops, quad = st.quad, tri = st.tri, line = st.line, rect = st.rect, rect_mc = st.rect_mc,
            nanCount = st.nanCount, bowtieQuads = st.bowtieQuads, zeroAlpha = st.zeroAlpha,
            offscreen = st.offscreen, maxOverdraw = st.maxOverdraw, avgOverdraw = avgOv,
        }

        if CHECK_MODE then
            if st.nanCount > 0 then
                failures[#failures + 1] = key .. ": NaN coordinates (" .. st.nanCount .. ")"
            end
            if st.ops == 0 then
                failures[#failures + 1] = key .. ": emitted 0 draw ops"
            end
        end
    end
end

if WRITE_IMAGES then
    local sf = assert(io.open(OUT_DIR .. "/summary.json", "w"))
    sf:write(Json.encode(summary, true) .. "\n")
    sf:close()
end

if CHECK_MODE then
    -- Built-in rasterizer self-test (4 quadrants, top-left shared edge rule, ABGR channels)
    -- so a bug in raster_lib.lua can never silently corrupt visual checks.
    local tc = Raster.newCanvas(2560, 1440, 0.5)
    tc:addQuad(100, 100, 140, 100, 140, 120, 100, 120, 0xFF336699)
    tc:addQuad(2200, 100, 2240, 100, 2240, 120, 2200, 120, 0xFF336699)
    tc:addQuad(100, 1200, 140, 1200, 140, 1220, 100, 1220, 0xFF336699)
    tc:addQuad(2200, 1200, 2240, 1200, 2240, 1220, 2200, 1220, 0xFF336699)
    tc:addQuad(500, 500, 540, 500, 540, 520, 500, 520, 0xFF336699)
    tc:addQuad(540, 500, 580, 500, 580, 520, 540, 520, 0xFF336699)
    tc:finalizeOverdrawStats()
    local tp = (255 * tc.w + 260) * 3
    if tc.stats.coveredPx ~= 1200 or tc.stats.maxOverdraw ~= 1
        or tc.rgba[tp] ~= 153 or tc.rgba[tp + 1] ~= 102 or tc.rgba[tp + 2] ~= 51 then
        failures[#failures + 1] = string.format("raster_lib self-test failed (covered=%d maxOv=%d)",
            tc.stats.coveredPx, tc.stats.maxOverdraw)
    end
    if #failures > 0 then
        io.stderr:write("SNAPSHOT CHECK FAILED:\n")
        for _, msg in ipairs(failures) do io.stderr:write("  - " .. msg .. "\n") end
        os.exit(1)
    end
    print("SNAPSHOT_CHECK_OK: rasterizer verified, zero NaNs, all scenes rendered cleanly")
end

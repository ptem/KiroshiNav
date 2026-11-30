-- Zero-overhead toggleable runtime profiler for KiroshiNav.
-- Uses high-resolution FFI monotonic timers when available, falling back to os.clock().
-- When Perf.enabled is false, callers skip timing and counter updates with a single boolean check.

local Perf = {}

local WINDOW = 600
local EVENT_WINDOW = 256
local MAX_REC_FRAMES = 6000
local SUMMARY_INTERVAL_SEC = 0.25

Perf.enabled = false
Perf.curDrawOps = 0
Perf.curRayGround = 0
Perf.curRayOccS = 0
Perf.curRayOccV = 0
Perf.curRayOccD = 0
Perf.curRayLos = 0
Perf.curRayAudio = 0

-- High-resolution clock initialization (reused cdata buffers; zero per-call allocations).
local clockSource = "none"
local clockResUs = 0.0
local clockProbed = false
local nowSecFn = nil

local function initClock()
    local okFfi, ffi = pcall(require, "ffi")
    if okFfi and ffi then
        if ffi.os == "Windows" then
            pcall(ffi.cdef, [[
                int QueryPerformanceCounter(int64_t *lpPerformanceCount);
                int QueryPerformanceFrequency(int64_t *lpFrequency);
            ]])
            local okQpc, fn = pcall(function()
                local freq = ffi.new("int64_t[1]")
                local base = ffi.new("int64_t[1]")
                local cur = ffi.new("int64_t[1]")
                if ffi.C.QueryPerformanceFrequency(freq) == 0 then return nil end
                local freqNum = tonumber(freq[0])
                if not freqNum or freqNum <= 0 then return nil end
                if ffi.C.QueryPerformanceCounter(base) == 0 then return nil end
                local invFreq = 1.0 / freqNum
                local baseVal = base[0]
                return function()
                    ffi.C.QueryPerformanceCounter(cur)
                    return tonumber(cur[0] - baseVal) * invFreq
                end
            end)
            if okQpc and fn then
                nowSecFn = fn
                clockSource = "ffi.QPC"
                return
            end
        elseif ffi.os == "Linux" or ffi.os == "OSX" then
            pcall(ffi.cdef, [[
                typedef struct { long tv_sec; long tv_nsec; } kiroshinav_timespec;
                int clock_gettime(int clk_id, kiroshinav_timespec *tp);
            ]])
            local clkId = (ffi.os == "Linux") and 1 or 6 -- CLOCK_MONOTONIC
            local okMono, fn = pcall(function()
                local tsBase = ffi.new("kiroshinav_timespec[1]")
                local tsCur = ffi.new("kiroshinav_timespec[1]")
                if ffi.C.clock_gettime(clkId, tsBase) ~= 0 then return nil end
                local baseSec = tonumber(tsBase[0].tv_sec)
                local baseNsec = tonumber(tsBase[0].tv_nsec)
                return function()
                    ffi.C.clock_gettime(clkId, tsCur)
                    return (tonumber(tsCur[0].tv_sec) - baseSec)
                        + (tonumber(tsCur[0].tv_nsec) - baseNsec) * 1e-9
                end
            end)
            if okMono and fn then
                nowSecFn = fn
                clockSource = "ffi.clock_gettime"
                return
            end
        end
    end

    if os and os.clock then
        local okClk, t0 = pcall(os.clock)
        if okClk and type(t0) == "number" then
            nowSecFn = os.clock
            clockSource = "os.clock"
            return
        end
    end

    nowSecFn = function() return 0.0 end
    clockSource = "none"
end

initClock()

local function probeClockResolution()
    if clockProbed then return end
    clockProbed = true
    if clockSource == "none" then
        clockResUs = 0.0
        return
    end
    local minDelta = nil
    local ticks = 0
    local prev = nowSecFn()
    local start = prev
    for _ = 1, 50000 do
        local cur = nowSecFn()
        local d = cur - prev
        if d > 0.0 then
            if (not minDelta) or d < minDelta then
                minDelta = d
            end
            ticks = ticks + 1
            prev = cur
            if ticks >= 4 then break end
        end
        if (cur - start) > 0.006 then break end
    end
    clockResUs = minDelta and (minDelta * 1e6) or 0.0
end

function Perf.nowSec()
    return nowSecFn()
end

function Perf.getClockInfo()
    probeClockResolution()
    return clockSource, clockResUs
end

-- Ring buffer helper (fixed-size numeric array, zero allocation on push).
local function makeRing(cap)
    local buf = {}
    for i = 1, cap do buf[i] = 0.0 end
    return { buf = buf, cap = cap, head = 0, count = 0 }
end

local function ringPush(r, val)
    local h = r.head + 1
    if h > r.cap then h = 1 end
    r.head = h
    r.buf[h] = val
    if r.count < r.cap then
        r.count = r.count + 1
    end
end

local function ringClear(r)
    r.head = 0
    r.count = 0
end

local sortScratch = {}
local function computeRingStats(r, out)
    local n = r.count
    if n == 0 then
        out.n = 0
        out.mean = 0.0
        out.p50 = 0.0
        out.p95 = 0.0
        out.p99 = 0.0
        out.max = 0.0
        return out
    end
    local buf = r.buf
    local sum = 0.0
    for i = 1, n do
        local v = buf[i]
        sortScratch[i] = v
        sum = sum + v
    end
    for i = n + 1, #sortScratch do
        sortScratch[i] = nil
    end
    table.sort(sortScratch)

    local function pct(p)
        local idx = math.floor((n - 1) * p + 0.5) + 1
        if idx < 1 then idx = 1 elseif idx > n then idx = n end
        return sortScratch[idx]
    end

    out.n = n
    out.mean = sum / n
    out.p50 = pct(0.50)
    out.p95 = pct(0.95)
    out.p99 = pct(0.99)
    out.max = sortScratch[n]
    return out
end

-- Per-frame rolling ring buffers.
local rings = {
    frameMod   = makeRing(WINDOW),
    update     = makeRing(WINDOW),
    ctx        = makeRing(WINDOW),
    audio      = makeRing(WINDOW),
    progress   = makeRing(WINDOW),
    drawMod    = makeRing(WINDOW),
    ui         = makeRing(WINDOW),
    view       = makeRing(WINDOW),
    beam       = makeRing(WINDOW),
    callouts   = makeRing(WINDOW),
    gcKB       = makeRing(WINDOW),
    drawBeam   = makeRing(WINDOW),
    drawCall   = makeRing(WINDOW),
    dtMs       = makeRing(WINDOW),
    -- Sparse / state-sliced event buffers (never diluted by idle zeros).
    occMs      = makeRing(EVENT_WINDOW),
    occRays    = makeRing(EVENT_WINDOW),
    routeHitMs = makeRing(EVENT_WINDOW),
    rebuildMs  = makeRing(EVENT_WINDOW),
    rebuildRay = makeRing(EVENT_WINDOW),
    steadyMod  = makeRing(EVENT_WINDOW),
    pulseMod   = makeRing(EVENT_WINDOW),
    pulseBeam  = makeRing(EVENT_WINDOW),
}

local totalFrames = 0
local totalGcDrops = 0
local totalOccTicks = 0
local totalRouteTicks = 0
local totalRebuilds = 0
local lastSummaryAt = -10.0

local cachedSummary = {}
for k, _ in pairs(rings) do
    cachedSummary[k] = { n = 0, mean = 0.0, p50 = 0.0, p95 = 0.0, p99 = 0.0, max = 0.0 }
end

-- Pending per-frame accumulator (shared across onUpdate + onDraw; zero allocations).
local cur = {
    hasUpdate = false,
    hasDraw = false,
    dtMs = 0.0,
    updateMs = 0.0,
    ctxMs = 0.0,
    audioMs = 0.0,
    progressMs = 0.0,
    routeMs = 0.0,
    occMs = 0.0,
    drawModMs = 0.0,
    uiMs = 0.0,
    viewMs = 0.0,
    beamMs = 0.0,
    calloutMs = 0.0,
    gcKB = 0.0,
    gcDrop = 0,
    rayGround = 0,
    rayOccS = 0,
    rayOccV = 0,
    rayOccD = 0,
    rayLos = 0,
    rayAudio = 0,
    drawBeam = 0,
    drawCall = 0,
    isDriving = 0,
    visible = 0,
    pulseActive = 0,
    pulseWaves = 0,
    routeTick = 0,
    routeRebuilt = 0,
    occRan = 0,
    uiOpen = 0,
    samples = 0,
    tUpdateStart = 0.0,
    memUpdateStart = 0.0,
    tDrawStart = 0.0,
    tOverlayStart = 0.0,
    memOverlayStart = 0.0,
}

local function resetPending()
    cur.hasUpdate = false
    cur.hasDraw = false
    cur.dtMs = 0.0
    cur.updateMs = 0.0
    cur.ctxMs = 0.0
    cur.audioMs = 0.0
    cur.progressMs = 0.0
    cur.routeMs = 0.0
    cur.occMs = 0.0
    cur.drawModMs = 0.0
    cur.uiMs = 0.0
    cur.viewMs = 0.0
    cur.beamMs = 0.0
    cur.calloutMs = 0.0
    cur.gcKB = 0.0
    cur.gcDrop = 0
    cur.rayGround = 0
    cur.rayOccS = 0
    cur.rayOccV = 0
    cur.rayOccD = 0
    cur.rayLos = 0
    cur.rayAudio = 0
    cur.drawBeam = 0
    cur.drawCall = 0
    cur.isDriving = 0
    cur.visible = 0
    cur.pulseActive = 0
    cur.pulseWaves = 0
    cur.routeTick = 0
    cur.routeRebuilt = 0
    cur.occRan = 0
    cur.uiOpen = 0
    cur.samples = 0
end

local function resetRayCounters()
    Perf.curRayGround = 0
    Perf.curRayOccS = 0
    Perf.curRayOccV = 0
    Perf.curRayOccD = 0
    Perf.curRayLos = 0
    Perf.curRayAudio = 0
end

-- CSV trace recorder (stores flat arrays in memory during capture, flushes once at stop).
local CSV_COLS = {
    "frame", "t_sec", "dt_ms",
    "frame_mod_ms", "update_ms", "ctx_ms", "audio_ms", "progress_ms", "route_ms", "occ_ms",
    "draw_mod_ms", "ui_ms", "view_ms", "beam_ms", "callout_ms",
    "gc_kb", "gc_drop",
    "ray_ground", "ray_occ_s", "ray_occ_v", "ray_occ_d", "ray_los", "ray_audio",
    "draw_beam", "draw_callouts",
    "driving", "visible", "pulse_active", "pulse_waves", "route_tick", "route_rebuilt", "occ_ran", "ui_open", "samples",
}

local rec = {
    active = false,
    wasEnabledBefore = false,
    path = "KiroshiNav_perf.csv",
    maxSec = 30.0,
    startSec = 0.0,
    count = 0,
    lastStatus = nil,
    cols = nil,
}

local function allocRecCols()
    local c = {}
    for i = 1, #CSV_COLS do
        c[i] = {}
    end
    return c
end

local function pushRecFrame(relSec, frameModMs)
    if not rec.active then return end
    local idx = rec.count + 1
    if idx > MAX_REC_FRAMES then
        Perf.stopRecording()
        return
    end
    rec.count = idx
    local c = rec.cols
    c[1][idx]  = idx
    c[2][idx]  = relSec
    c[3][idx]  = cur.dtMs
    c[4][idx]  = frameModMs
    c[5][idx]  = cur.updateMs
    c[6][idx]  = cur.ctxMs
    c[7][idx]  = cur.audioMs
    c[8][idx]  = cur.progressMs
    c[9][idx]  = cur.routeMs
    c[10][idx] = cur.occMs
    c[11][idx] = cur.drawModMs
    c[12][idx] = cur.uiMs
    c[13][idx] = cur.viewMs
    c[14][idx] = cur.beamMs
    c[15][idx] = cur.calloutMs
    c[16][idx] = cur.gcKB
    c[17][idx] = cur.gcDrop
    c[18][idx] = cur.rayGround
    c[19][idx] = cur.rayOccS
    c[20][idx] = cur.rayOccV
    c[21][idx] = cur.rayOccD
    c[22][idx] = cur.rayLos
    c[23][idx] = cur.rayAudio
    c[24][idx] = cur.drawBeam
    c[25][idx] = cur.drawCall
    c[26][idx] = cur.isDriving
    c[27][idx] = cur.visible
    c[28][idx] = cur.pulseActive
    c[29][idx] = cur.pulseWaves
    c[30][idx] = cur.routeTick
    c[31][idx] = cur.routeRebuilt
    c[32][idx] = cur.occRan
    c[33][idx] = cur.uiOpen
    c[34][idx] = cur.samples

    if relSec >= rec.maxSec then
        Perf.stopRecording()
    end
end

local function commitFrame()
    local frameModMs = cur.updateMs + cur.drawModMs
    totalFrames = totalFrames + 1
    if cur.gcDrop == 1 then
        totalGcDrops = totalGcDrops + 1
    end

    ringPush(rings.frameMod, frameModMs)
    ringPush(rings.update, cur.updateMs)
    ringPush(rings.ctx, cur.ctxMs)
    ringPush(rings.audio, cur.audioMs)
    ringPush(rings.progress, cur.progressMs)
    ringPush(rings.drawMod, cur.drawModMs)
    ringPush(rings.ui, cur.uiMs)
    ringPush(rings.view, cur.viewMs)
    ringPush(rings.beam, cur.beamMs)
    ringPush(rings.callouts, cur.calloutMs)
    ringPush(rings.gcKB, cur.gcKB)
    ringPush(rings.drawBeam, cur.drawBeam)
    ringPush(rings.drawCall, cur.drawCall)
    if cur.dtMs > 0.0 then
        ringPush(rings.dtMs, cur.dtMs)
    end

    if cur.occRan == 1 then
        totalOccTicks = totalOccTicks + 1
        ringPush(rings.occMs, cur.occMs)
        ringPush(rings.occRays, cur.rayOccS + cur.rayOccV + cur.rayOccD)
    end
    if cur.routeTick == 1 then
        totalRouteTicks = totalRouteTicks + 1
        if cur.routeRebuilt == 1 then
            totalRebuilds = totalRebuilds + 1
            ringPush(rings.rebuildMs, cur.routeMs)
            ringPush(rings.rebuildRay, cur.rayGround + cur.rayLos)
        else
            ringPush(rings.routeHitMs, cur.routeMs)
        end
    end
    if cur.visible == 1 then
        if cur.pulseActive == 1 then
            ringPush(rings.pulseMod, frameModMs)
            ringPush(rings.pulseBeam, cur.beamMs)
        else
            ringPush(rings.steadyMod, frameModMs)
        end
    end

    if rec.active then
        pushRecFrame(nowSecFn() - rec.startSec, frameModMs)
    end

    resetPending()
end

function Perf.reset()
    for _, r in pairs(rings) do
        ringClear(r)
    end
    totalFrames = 0
    totalGcDrops = 0
    totalOccTicks = 0
    totalRouteTicks = 0
    totalRebuilds = 0
    lastSummaryAt = -10.0
    resetPending()
    resetRayCounters()
    Perf.curDrawOps = 0
    for k, _ in pairs(rings) do
        computeRingStats(rings[k], cachedSummary[k])
    end
end

function Perf.setEnabled(flag)
    local on = (flag == true)
    if on and not Perf.enabled then
        probeClockResolution()
        resetPending()
        resetRayCounters()
        Perf.curDrawOps = 0
    elseif not on and Perf.enabled then
        if rec.active then
            Perf.stopRecording()
        end
        resetPending()
        resetRayCounters()
        Perf.curDrawOps = 0
    end
    Perf.enabled = on
end

function Perf.beginUpdate(dt)
    if cur.hasUpdate then
        commitFrame()
    end
    resetPending()
    resetRayCounters()
    cur.hasUpdate = true
    cur.dtMs = (dt or 0.0) * 1000.0
    cur.memUpdateStart = collectgarbage("count")
    cur.tUpdateStart = nowSecFn()
end

function Perf.endUpdate(ctxMs, audioMs, progressMs, routeMs, occMs, flags)
    if not (Perf.enabled and cur.hasUpdate) then return end
    local tEnd = nowSecFn()
    local memDelta = collectgarbage("count") - cur.memUpdateStart
    cur.updateMs = (tEnd - cur.tUpdateStart) * 1000.0
    cur.ctxMs = ctxMs or 0.0
    cur.audioMs = audioMs or 0.0
    cur.progressMs = progressMs or 0.0
    cur.routeMs = routeMs or 0.0
    cur.occMs = occMs or 0.0
    if memDelta >= 0.0 then
        cur.gcKB = cur.gcKB + memDelta
    else
        cur.gcDrop = 1
    end
    cur.rayGround = Perf.curRayGround
    cur.rayOccS = Perf.curRayOccS
    cur.rayOccV = Perf.curRayOccV
    cur.rayOccD = Perf.curRayOccD
    cur.rayLos = Perf.curRayLos
    cur.rayAudio = Perf.curRayAudio
    resetRayCounters()

    if flags then
        cur.isDriving = flags.isDriving and 1 or 0
        cur.visible = flags.visible and 1 or 0
        cur.pulseActive = flags.pulseActive and 1 or 0
        cur.pulseWaves = flags.pulseWaves or 0
        cur.routeTick = flags.routeTick and 1 or 0
        cur.routeRebuilt = flags.routeRebuilt and 1 or 0
        cur.occRan = flags.occRan and 1 or 0
        cur.samples = flags.samples or 0
    end
end

function Perf.beginDraw()
    cur.hasDraw = true
    local now = nowSecFn()
    cur.tDrawStart = now
    cur.tOverlayStart = now
    cur.memOverlayStart = collectgarbage("count")
    cur.uiMs = 0.0
    Perf.curDrawOps = 0
end

function Perf.markOverlayStart(uiOpen)
    if not (Perf.enabled and cur.hasDraw) then return end
    local now = nowSecFn()
    cur.uiMs = uiOpen and ((now - cur.tDrawStart) * 1000.0) or 0.0
    cur.tOverlayStart = now
    cur.memOverlayStart = collectgarbage("count")
    Perf.curDrawOps = 0
end

function Perf.endDraw(viewMs, beamMs, calloutMs, drawBeam, drawCall, uiOpen)
    if not (Perf.enabled and cur.hasDraw) then return end
    local tEnd = nowSecFn()
    local memDelta = collectgarbage("count") - cur.memOverlayStart
    cur.drawModMs = math.max(0.0, (tEnd - cur.tOverlayStart) * 1000.0)
    cur.viewMs = viewMs or 0.0
    cur.beamMs = beamMs or 0.0
    cur.calloutMs = calloutMs or 0.0
    cur.drawBeam = drawBeam or 0
    cur.drawCall = drawCall or 0
    cur.uiOpen = uiOpen and 1 or 0
    if memDelta >= 0.0 then
        cur.gcKB = cur.gcKB + memDelta
    else
        cur.gcDrop = 1
    end
    commitFrame()
end

function Perf.startRecording(durationSec, path)
    if rec.active then return false end
    probeClockResolution()
    rec.wasEnabledBefore = Perf.enabled
    rec.path = path or "KiroshiNav_perf.csv"
    rec.maxSec = math.max(1.0, math.min(300.0, durationSec or 30.0))
    rec.count = 0
    rec.cols = allocRecCols()
    rec.startSec = nowSecFn()
    rec.active = true
    rec.lastStatus = string.format("Recording up to %.0fs -> %s", rec.maxSec, rec.path)
    if not Perf.enabled then
        Perf.enabled = true
        resetPending()
        resetRayCounters()
        Perf.curDrawOps = 0
    end
    if spdlog and spdlog.info then
        spdlog.info(string.format("[KiroshiNav][Perf] Started %.0fs CSV capture (%s, res=%.2f us) -> %s",
            rec.maxSec, clockSource, clockResUs, rec.path))
    end
    return true
end

function Perf.stopRecording()
    if not rec.active then return false, nil end
    rec.active = false
    local elapsed = math.max(0.0, nowSecFn() - rec.startSec)
    local n = rec.count
    local c = rec.cols
    rec.cols = nil

    if not rec.wasEnabledBefore then
        Perf.enabled = false
        resetPending()
        resetRayCounters()
        Perf.curDrawOps = 0
    end

    local f, err = io.open(rec.path, "w")
    if not f then
        rec.lastStatus = "CSV write failed: " .. tostring(err)
        if spdlog and spdlog.warning then
            spdlog.warning("[KiroshiNav][Perf] " .. rec.lastStatus)
        end
        return false, rec.lastStatus
    end

    f:write(string.format("# clock=%s res_us=%.3f frames=%d duration_s=%.3f\n",
        clockSource, clockResUs, n, elapsed))
    f:write(table.concat(CSV_COLS, ",") .. "\n")

    local fmt = "%d,%.4f,%.3f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.3f,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n"
    for i = 1, n do
        f:write(string.format(fmt,
            c[1][i], c[2][i], c[3][i],
            c[4][i], c[5][i], c[6][i], c[7][i], c[8][i], c[9][i], c[10][i],
            c[11][i], c[12][i], c[13][i], c[14][i], c[15][i],
            c[16][i], c[17][i],
            c[18][i], c[19][i], c[20][i], c[21][i], c[22][i], c[23][i],
            c[24][i], c[25][i],
            c[26][i], c[27][i], c[28][i], c[29][i], c[30][i], c[31][i], c[32][i], c[33][i], c[34][i]))
    end
    f:close()

    rec.lastStatus = string.format("Saved %d frames (%.1fs) to %s", n, elapsed, rec.path)
    if spdlog and spdlog.info then
        spdlog.info("[KiroshiNav][Perf] " .. rec.lastStatus)
    end
    return true, rec.lastStatus
end

function Perf.toggleRecording(durationSec, path)
    if rec.active then
        return Perf.stopRecording()
    end
    return Perf.startRecording(durationSec, path)
end

local recStateOut = {}
function Perf.getRecordingState()
    recStateOut.active = rec.active
    recStateOut.elapsed = rec.active and math.max(0.0, nowSecFn() - rec.startSec) or 0.0
    recStateOut.maxSec = rec.maxSec
    recStateOut.frames = rec.count
    recStateOut.path = rec.path
    recStateOut.lastStatus = rec.lastStatus
    return recStateOut
end

local summaryOut = { stats = cachedSummary, recording = recStateOut }
function Perf.getSummary(forceRefresh)
    probeClockResolution()
    local now = nowSecFn()
    if forceRefresh or (now - lastSummaryAt) >= SUMMARY_INTERVAL_SEC or lastSummaryAt < 0.0 then
        lastSummaryAt = now
        for k, r in pairs(rings) do
            computeRingStats(r, cachedSummary[k])
        end
    end
    summaryOut.enabled = Perf.enabled
    summaryOut.clockSource = clockSource
    summaryOut.clockResUs = clockResUs
    summaryOut.totalFrames = totalFrames
    summaryOut.totalGcDrops = totalGcDrops
    summaryOut.totalOccTicks = totalOccTicks
    summaryOut.totalRouteTicks = totalRouteTicks
    summaryOut.totalRebuilds = totalRebuilds
    summaryOut.memKB = collectgarbage("count")
    summaryOut.recording = Perf.getRecordingState()
    return summaryOut
end

return Perf

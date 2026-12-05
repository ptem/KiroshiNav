-- Local-only 30-second rolling dashcam ("black box") repro recorder for KiroshiNav.
-- Keeps fixed pre-allocated ring buffers during normal play (~2 MB RAM, ~0 B/f GC, ~1-3 us/f)
-- so you can press one CET hotkey right after seeing a glitch to dump the past 30 seconds
-- of camera poses, raw GPS streams, route rebuilds, ground/occlusion rays, and events.
-- Auto-pauses whenever the profiler A/B sweep or granular trace recording is active.

local M = {}

local FRAME_CAP = 1800   -- 30s @ 60fps (or 60s @ 30fps)
local RAW_CAP = 220      -- ~33s @ 6.6Hz Route.sync ticks
local ROUTE_CAP = 40     -- last 40 route rebuilds / unsnapped refreshes
local OCC_CAP = 90       -- last 90 occlusion passes
local EVT_CAP = 128      -- last 128 discrete events
local MAX_GND_RAYS = 320
local MAX_OCC_RAYS = 140

M.enabled = true
M.windowSec = 30.0
M.captureOccRays = true
M.paused = false

local dumpCount = 0
local toastText = ""
local toastTimer = 0.0
local recentDumps = {} -- up to 8 recent { file, noteFile, ts, label, note, frames, routes }
local hooksRef = nil
local lastHideReason = nil
local curClock = 0.0

-- Generation counters linking frames to route/raw/occ snapshots.
local curRouteGen = 0
local curRawGen = 0
local curOccGen = 0

-- Pre-allocated SoA frame timeline ring stored in one table F (keeps M.dump well under
-- LuaJIT's 60-upvalue limit while preserving zero per-frame table allocations).
local fHead = 0
local fCount = 0
local F = {
    t = {}, dt = {},
    px = {}, py = {}, pz = {},
    fx = {}, fy = {}, spd = {},
    drv = {}, flt = {}, vis = {}, reason = {},
    pulse = {}, uturn = {}, manIdx = {},
    pwElap = {}, pwDur = {}, pwSpd = {}, pwReach = {}, pwStartS = {},
    rGen = {}, oGen = {}, rawGen = {},
    hasView = {},
    cx = {}, cy = {}, cz = {},
    cfx = {}, cfy = {}, cfz = {},
    crx = {}, cry = {}, crz = {},
    cux = {}, cuy = {}, cuz = {},
    fov = {}, asp = {}, w = {}, h = {},
}

for i = 1, FRAME_CAP do
    F.t[i], F.dt[i] = 0.0, 0.016
    F.px[i], F.py[i], F.pz[i] = 0.0, 0.0, 0.0
    F.fx[i], F.fy[i], F.spd[i] = 0.0, 1.0, 0.0
    F.drv[i], F.flt[i], F.vis[i], F.reason[i] = false, false, 0.0, ""
    F.pulse[i], F.uturn[i], F.manIdx[i] = false, 0.0, 0
    F.pwElap[i], F.pwDur[i], F.pwSpd[i], F.pwReach[i], F.pwStartS[i] = 0.0, 0.0, 0.0, 0.0, 0.0
    F.rGen[i], F.oGen[i], F.rawGen[i] = 0, 0, 0
    F.hasView[i] = false
    F.cx[i], F.cy[i], F.cz[i] = 0.0, 0.0, 0.0
    F.cfx[i], F.cfy[i], F.cfz[i] = 0.0, 1.0, 0.0
    F.crx[i], F.cry[i], F.crz[i] = 1.0, 0.0, 0.0
    F.cux[i], F.cuy[i], F.cuz[i] = 0.0, 0.0, 1.0
    F.fov[i], F.asp[i], F.w[i], F.h[i] = 80.0, 1.7777, 2560, 1440
end

-- Raw GPS tick ring (records every Route.sync tick, deduplicating unchanged interior points).
local rawRing = {}
local rawHead = 0
local rawCount = 0
local lastFullRawGen = 0
local lastRawTailHash = ""
local lastRawP1X, lastRawP1Y, lastRawP1Z = 0.0, 0.0, 0.0

-- Route rebuild / refresh ring.
local routeRing = {}
local routeHead = 0
local routeCount = 0

-- Active ground-snap ray staging buffer (reset on buildSpline start, snapshotted on rebuild).
local curGndRays = {}
local curGndCount = 0
for i = 1, MAX_GND_RAYS do
    curGndRays[i] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }
end

-- Occlusion pass ring + active pass ray staging buffer.
local occRing = {}
local occHead = 0
local occCount = 0
local curOccRays = {}
local curOccCount = 0
for i = 1, MAX_OCC_RAYS do
    curOccRays[i] = { 0, 0, 0, 0, 0, 0, 0, "", 0, 0, 0, 0 }
end

-- Discrete event log ring.
local evtRing = {}
local evtHead = 0
local evtCount = 0

local function round3(v)
    if type(v) ~= "number" or v ~= v then return 0.0 end
    return math.floor(v * 1000.0 + 0.5) * 0.001
end

local function round2(v)
    if type(v) ~= "number" or v ~= v then return 0.0 end
    return math.floor(v * 100.0 + 0.5) * 0.01
end

local function isActive()
    return M.enabled and (not M.paused)
end

function M.setClock(t, dt)
    curClock = t or curClock
    if toastTimer > 0.0 then
        toastTimer = math.max(0.0, toastTimer - (dt or 0.016))
    end
end

function M.setPaused(p)
    M.paused = (p == true)
end

function M.bindHooks(hooks)
    hooksRef = hooks
end

function M.shouldCaptureGroundRays()
    return isActive()
end

function M.shouldCaptureOccRays()
    return isActive() and M.captureOccRays
end

function M.recordEvent(t, kind, detail)
    if not isActive() then return end
    evtHead = (evtHead % EVT_CAP) + 1
    if evtCount < EVT_CAP then evtCount = evtCount + 1 end
    evtRing[evtHead] = {
        t = round3(t or 0.0),
        kind = tostring(kind or ""),
        detail = tostring(detail or ""),
    }
end

function M.beginGroundRebuild()
    if not isActive() then return end
    curGndCount = 0
end

function M.recordGroundRay(x, y, fromZ, toZ, hitZ, hit, blocked, fromTerrain, nx, ny, nz)
    if not isActive() or curGndCount >= MAX_GND_RAYS then return end
    curGndCount = curGndCount + 1
    local r = curGndRays[curGndCount]
    r[1], r[2], r[3], r[4], r[5] = round2(x), round2(y), round2(fromZ), round2(toZ), round2(hitZ or toZ)
    r[6] = hit and 1 or 0
    r[7] = blocked and 1 or 0
    r[8] = fromTerrain and 1 or 0
    r[9], r[10], r[11] = round2(nx or 0.0), round2(ny or 0.0), round2(nz or 1.0)
end

function M.beginOccPass()
    if not M.shouldCaptureOccRays() then return end
    curOccCount = 0
end

function M.recordOccRay(fx, fy, fz, tx, ty, tz, hit, kind, isBisect, isNear, hx, hy, hz)
    if not M.shouldCaptureOccRays() or curOccCount >= MAX_OCC_RAYS then return end
    curOccCount = curOccCount + 1
    local r = curOccRays[curOccCount]
    r[1], r[2], r[3] = round2(fx), round2(fy), round2(fz)
    r[4], r[5], r[6] = round2(tx), round2(ty), round2(tz)
    r[7] = hit and 1 or 0
    r[8] = kind or "s"
    r[9] = (isBisect and 1 or 0) + (isNear and 2 or 0)
    if hx and hy and hz then
        r[10], r[11], r[12] = round2(hx), round2(hy), round2(hz)
    else
        r[10], r[11], r[12] = 0, 0, 0
    end
end

function M.commitOccPass(t, isNear, occMap)
    if not isActive() then return end
    curOccGen = curOccGen + 1
    occHead = (occHead % OCC_CAP) + 1
    if occCount < OCC_CAP then occCount = occCount + 1 end

    local ivsOut = {}
    if occMap and occMap.intervals then
        for i = 1, #occMap.intervals do
            local iv = occMap.intervals[i]
            ivsOut[i] = { round2(iv[1]), round2(iv[2]) }
        end
    end
    local raysOut = nil
    if M.captureOccRays and curOccCount > 0 then
        raysOut = {}
        for i = 1, curOccCount do
            local src = curOccRays[i]
            raysOut[i] = { src[1], src[2], src[3], src[4], src[5], src[6], src[7], src[8], src[9], src[10], src[11], src[12] }
        end
    end
    occRing[occHead] = {
        gen = curOccGen,
        t = round3(t or 0.0),
        near = isNear and 1 or 0,
        intervals = ivsOut,
        rays = raysOut,
    }
end

local function hashRawTail(pts)
    local n = pts and #pts or 0
    if n < 2 then return tostring(n) end
    local p2 = pts[2]
    local pm = pts[math.max(2, math.floor(n * 0.5))]
    local pn = pts[n]
    return string.format("%d|%.1f,%.1f,%.1f|%.1f,%.1f,%.1f|%.1f,%.1f,%.1f",
        n, p2.x, p2.y, p2.z, pm.x, pm.y, pm.z, pn.x, pn.y, pn.z)
end

-- Called on every Route.sync tick (6.6 Hz) right after readRaw so we capture both
-- rebuilt routes AND failed/unchanged sync decisions ("why didn't it rebuild?").
function M.recordRawTick(raw, tOverride)
    if not isActive() then return end
    local t = tOverride or curClock
    curRawGen = curRawGen + 1
    rawHead = (rawHead % RAW_CAP) + 1
    if rawCount < RAW_CAP then rawCount = rawCount + 1 end

    if not raw then
        rawRing[rawHead] = { gen = curRawGen, t = round3(t or 0.0), empty = true }
        lastRawTailHash = ""
        return
    end

    local pts = raw.points
    local n = pts and #pts or 0
    local tailHash = hashRawTail(pts)
    local p1 = n >= 1 and pts[1] or nil
    local p1Jump = p1 and (math.abs(p1.x - lastRawP1X) + math.abs(p1.y - lastRawP1Y) + math.abs(p1.z - lastRawP1Z)) or 999.0
    local needFull = (tailHash ~= lastRawTailHash) or (lastFullRawGen == 0) or (p1Jump > 2.5)

    local mp = raw.mappinPos
    local entry = {
        gen = curRawGen,
        t = round3(t or 0.0),
        kind = raw.kind or "",
        state = raw.state or "",
        hasGps = raw.hasGpsPath == true,
        isFlight = raw.isFlight == true,
        nPts = n,
        mappinPos = mp and { round2(mp.x), round2(mp.y), round2(mp.z) } or nil,
        mappinHint = raw.mappinHint or "",
    }
    if p1 then
        entry.p1 = { round2(p1.x), round2(p1.y), round2(p1.z) }
        lastRawP1X, lastRawP1Y, lastRawP1Z = p1.x, p1.y, p1.z
    end
    if needFull and n >= 2 then
        local arr = {}
        for i = 1, n do
            local p = pts[i]
            arr[i] = { round2(p.x), round2(p.y), round2(p.z) }
        end
        entry.points = arr
        lastRawTailHash = tailHash
        lastFullRawGen = curRawGen
    else
        entry.sameTailAs = lastFullRawGen
    end
    rawRing[rawHead] = entry
end

-- Snapshots a full processed route on rebuild (or unsnapped upgrade).
function M.recordRouteSnapshot(t, route, reason)
    if not isActive() or not route or not route.samples then return end
    curRouteGen = curRouteGen + 1
    routeHead = (routeHead % ROUTE_CAP) + 1
    if routeCount < ROUTE_CAP then routeCount = routeCount + 1 end

    local rawOut = {}
    if route.rawPoints then
        for i = 1, #route.rawPoints do
            local p = route.rawPoints[i]
            rawOut[i] = { round2(p.x), round2(p.y), round2(p.z) }
        end
    end

    local sampOut = {}
    for i = 1, #route.samples do
        local s = route.samples[i]
        -- Compact tuple: [x, y, z, s, arc, rawSnappedZ_or_z, flags]
        -- flags bitmask: 1=unsnapped, 2=blocked, 4=fromTerrain/needTerrainUpgrade
        local fl = (s.unsnapped and 1 or 0)
            + (s.blocked and 2 or 0)
            + ((s.fromTerrain or s.needTerrainUpgrade) and 4 or 0)
        sampOut[i] = {
            round2(s.x), round2(s.y), round2(s.z),
            round2(s.s or 0.0), round2(s.arc or 0.0),
            round2(s.rawSnappedZ or s.z), fl,
        }
    end

    local manOut = {}
    if route.maneuvers then
        for i = 1, #route.maneuvers do
            local m = route.maneuvers[i]
            manOut[i] = {
                kind = m.kind or "",
                dir = m.dir or "",
                angle = round2(m.angle or 0.0),
                s = round2(m.s or 0.0),
                arc = round2(m.arc or m.s or 0.0),
                idx = m.idx or 1,
                pos = m.pos and { round2(m.pos.x), round2(m.pos.y), round2(m.pos.z) } or nil,
            }
        end
    end

    local gndOut = nil
    if curGndCount > 0 then
        gndOut = {}
        for i = 1, curGndCount do
            local src = curGndRays[i]
            gndOut[i] = { src[1], src[2], src[3], src[4], src[5], src[6], src[7], src[8], src[9], src[10], src[11] }
        end
    end

    local mp = route.mappinPos
    routeRing[routeHead] = {
        gen = curRouteGen,
        t = round3(t or 0.0),
        reason = reason or "rebuild",
        kind = route.kind or "",
        state = route.state or "",
        isDriving = route.isDriving == true,
        isFlight = route.isFlight == true,
        isOffRoad = route.isOffRoad == true,
        totalDist = round2(route.totalDist or 0.0),
        mappinPos = mp and { round2(mp.x), round2(mp.y), round2(mp.z) } or nil,
        rawPoints = rawOut,
        samples = sampOut,
        maneuvers = manOut,
        gndRays = gndOut,
    }
    M.recordEvent(t, "route", (reason or "rebuild") .. " gen=" .. tostring(curRouteGen) .. " n=" .. tostring(#sampOut))
end

-- Records one timeline frame unconditionally during onUpdate (zero table allocations).
function M.recordFrame(t, dt, state, pulse)
    curClock = t or curClock
    if not isActive() or not state then return end

    if state.reason ~= lastHideReason then
        lastHideReason = state.reason
        M.recordEvent(curClock, "state", tostring(state.reason or ""))
    end

    fHead = (fHead % FRAME_CAP) + 1
    if fCount < FRAME_CAP then fCount = fCount + 1 end
    local i = fHead
    F.t[i] = curClock
    F.dt[i] = dt or 0.016
    local p = state.playerPos
    if p then
        F.px[i], F.py[i], F.pz[i] = p.x, p.y, p.z
    end
    local f2 = state.forward2D
    if f2 then
        F.fx[i], F.fy[i] = f2.x, f2.y
    end
    F.spd[i] = state.isDriving and (state.speed or 0.0) or (state.moveSpeed or 0.0)
    F.drv[i] = state.isDriving == true
    F.flt[i] = (state.isFlight == true)
    F.vis[i] = state.visAlpha or 0.0
    F.reason[i] = state.reason or ""
    local pw = (pulse and pulse.active and pulse.waves and pulse.waves[1]) or nil
    F.pulse[i] = (pw ~= nil)
    if pw then
        F.pwElap[i] = pw.elapsed or 0.0
        F.pwDur[i] = pw.duration or 1.6
        F.pwSpd[i] = pw.speed or 120.0
        F.pwReach[i] = pw.reach or 180.0
        F.pwStartS[i] = pw.startS or 0.0
    else
        F.pwDur[i] = 0.0
    end
    F.uturn[i] = state.uTurnAlpha or 0.0
    F.manIdx[i] = (state.activeManeuver and state.activeManeuver.idx) or 0
    F.rGen[i] = curRouteGen
    F.oGen[i] = curOccGen
    F.rawGen[i] = curRawGen
    F.hasView[i] = false
end

-- Attaches camera view from onDraw onto the current frame slot (zero allocations, zero double-frames).
function M.attachView(view)
    if not isActive() or fCount == 0 then return end
    if not (view and view.origin and view.forward and view.right and view.up) then return end
    local i = fHead
    F.hasView[i] = true
    F.cx[i], F.cy[i], F.cz[i] = view.origin.x, view.origin.y, view.origin.z
    F.cfx[i], F.cfy[i], F.cfz[i] = view.forward.x, view.forward.y, view.forward.z
    F.crx[i], F.cry[i], F.crz[i] = view.right.x, view.right.y, view.right.z
    F.cux[i], F.cuy[i], F.cuz[i] = view.up.x, view.up.y, view.up.z
    F.fov[i] = view.fov or 80.0
    F.asp[i] = view.aspect or 1.7777
    F.w[i] = view.w or 2560
    F.h[i] = view.h or 1440
end

local function orderedRing(ring, head, count, cap)
    local out = {}
    if count == 0 then return out end
    local start = (count < cap) and 1 or ((head % cap) + 1)
    for k = 0, count - 1 do
        local idx = ((start - 1 + k) % cap) + 1
        if ring[idx] ~= nil then
            out[#out + 1] = ring[idx]
        end
    end
    return out
end

local function encodeJson(tbl)
    if json and json.encode then
        local ok, s = pcall(json.encode, tbl)
        if ok and type(s) == "string" then return s end
    end
    local okU, ju = pcall(require, "json_util")
    if okU and ju and ju.encode then
        return ju.encode(tbl, false)
    end
    return nil
end

function M.dump(note)
    if fCount == 0 then
        toastText = "Repro dashcam empty (no frames yet)"
        toastTimer = 3.0
        return nil
    end

    local latestT = F.t[fHead]
    local minT = latestT - (M.windowSec or 30.0)

    -- Collect frames within the rolling window in chronological order.
    local framesOut = {}
    local usedRouteGens, usedOccGens, usedRawGens = {}, {}, {}
    local start = (fCount < FRAME_CAP) and 1 or ((fHead % FRAME_CAP) + 1)
    for k = 0, fCount - 1 do
        local idx = ((start - 1 + k) % FRAME_CAP) + 1
        local ft = F.t[idx]
        if ft >= minT then
            local rg = F.rGen[idx]
            local og = F.oGen[idx]
            local rawg = F.rawGen[idx]
            if rg > 0 then usedRouteGens[rg] = true end
            if og > 0 then usedOccGens[og] = true end
            if rawg > 0 then usedRawGens[rawg] = true end
            local row = {
                t = round3(ft),
                dt = round3(F.dt[idx]),
                p = { round2(F.px[idx]), round2(F.py[idx]), round2(F.pz[idx]) },
                f2 = { round3(F.fx[idx]), round3(F.fy[idx]) },
                spd = round2(F.spd[idx]),
                drv = F.drv[idx],
                vis = round2(F.vis[idx]),
                reason = F.reason[idx],
                pulse = F.pulse[idx],
                uturn = round2(F.uturn[idx]),
                manIdx = F.manIdx[idx],
                rGen = rg,
                oGen = og,
                rawGen = rawg,
            }
            if F.pulse[idx] and F.pwDur[idx] > 0.0 then
                row.pw = {
                    round3(F.pwElap[idx]), round3(F.pwDur[idx]),
                    round2(F.pwSpd[idx]), round2(F.pwReach[idx]), round2(F.pwStartS[idx]),
                }
            end
            if F.hasView[idx] then
                row.view = {
                    o = { round2(F.cx[idx]), round2(F.cy[idx]), round2(F.cz[idx]) },
                    f = { round3(F.cfx[idx]), round3(F.cfy[idx]), round3(F.cfz[idx]) },
                    r = { round3(F.crx[idx]), round3(F.cry[idx]), round3(F.crz[idx]) },
                    u = { round3(F.cux[idx]), round3(F.cuy[idx]), round3(F.cuz[idx]) },
                    fov = round2(F.fov[idx]),
                    asp = round3(F.asp[idx]),
                    w = F.w[idx],
                    h = F.h[idx],
                }
            end
            framesOut[#framesOut + 1] = row
        end
    end

    -- Collect referenced raw ticks (plus any parent sameTailAs frames).
    local allRaw = orderedRing(rawRing, rawHead, rawCount, RAW_CAP)
    local rawOut = {}
    local neededFullRaw = {}
    for i = 1, #allRaw do
        local e = allRaw[i]
        if e.t >= minT or usedRawGens[e.gen] then
            if e.sameTailAs and e.sameTailAs > 0 then
                neededFullRaw[e.sameTailAs] = true
            end
        end
    end
    for i = 1, #allRaw do
        local e = allRaw[i]
        if e.t >= minT or usedRawGens[e.gen] or neededFullRaw[e.gen] then
            rawOut[#rawOut + 1] = e
        end
    end

    local allRoutes = orderedRing(routeRing, routeHead, routeCount, ROUTE_CAP)
    local routesOut = {}
    for i = 1, #allRoutes do
        local e = allRoutes[i]
        if e.t >= minT or usedRouteGens[e.gen] then
            routesOut[#routesOut + 1] = e
        end
    end

    local allOcc = orderedRing(occRing, occHead, occCount, OCC_CAP)
    local occOut = {}
    for i = 1, #allOcc do
        local e = allOcc[i]
        if e.t >= minT or usedOccGens[e.gen] then
            occOut[#occOut + 1] = e
        end
    end

    local allEvts = orderedRing(evtRing, evtHead, evtCount, EVT_CAP)
    local evtsOut = {}
    for i = 1, #allEvts do
        local e = allEvts[i]
        if e.t >= minT then
            evtsOut[#evtsOut + 1] = e
        end
    end

    local ts = (os and os.date) and os.date("%Y%m%d_%H%M%S") or string.format("%.0f", latestT)
    local clockLbl = (os and os.date) and os.date("%H:%M:%S") or ts
    local fname = "KiroshiNav_repro_" .. ts .. ".json"
    local noteFile = "KiroshiNav_repro_" .. ts .. ".note.txt"

    local payload = {
        format = "kiroshinav_repro_v1",
        timestamp = ts,
        note = note or "",
        windowSec = M.windowSec,
        tEnd = round3(latestT),
        tStart = #framesOut > 0 and framesOut[1].t or round3(latestT),
        cfg = hooksRef and hooksRef.cfg or nil,
        frames = framesOut,
        rawTicks = rawOut,
        routes = routesOut,
        occlusions = occOut,
        events = evtsOut,
    }

    local encoded = encodeJson(payload)
    if not encoded then
        toastText = "Repro dump failed: JSON encoder unavailable"
        toastTimer = 4.0
        return nil
    end

    local f, err = io.open(fname, "w")
    if not f then
        toastText = "Repro dump write error: " .. tostring(err)
        toastTimer = 4.0
        return nil
    end
    f:write(encoded)
    f:close()

    dumpCount = dumpCount + 1
    toastText = string.format("Saved repro #%d (%s) - %df, %d routes", dumpCount, clockLbl, #framesOut, #routesOut)
    toastTimer = 3.8
    if spdlog and spdlog.info then
        spdlog.info("[KiroshiNav Dev] " .. toastText .. " -> " .. fname)
    end

    table.insert(recentDumps, 1, {
        file = fname,
        noteFile = noteFile,
        ts = ts,
        label = string.format("#%d (%s)", dumpCount, clockLbl),
        note = note or "",
        frames = #framesOut,
        routes = #routesOut,
        savedNote = false,
    })
    while #recentDumps > 8 do table.remove(recentDumps) end
    return fname
end

function M.saveNote(entry)
    if not entry or not entry.noteFile then return end
    local f = io.open(entry.noteFile, "w")
    if f then
        f:write(tostring(entry.note or "") .. "\n")
        f:close()
        entry.savedNote = true
    end
end

function M.drawToast()
    if toastTimer <= 0.0 or toastText == "" then return end
    local flags = ImGuiWindowFlags.NoDecoration + ImGuiWindowFlags.AlwaysAutoResize
        + ImGuiWindowFlags.NoFocusOnAppearing + ImGuiWindowFlags.NoNav + ImGuiWindowFlags.NoInputs
    ImGui.SetNextWindowPos(16, 78, ImGuiCond.Always)
    ImGui.SetNextWindowBgAlpha(0.82)
    if ImGui.Begin("##KiroshiNavReproToast", true, flags) then
        ImGui.TextColored(0.45, 0.95, 0.65, 1.0, toastText)
    end
    ImGui.End()
end

function M.drawUiTab()
    local en, chEn = ImGui.Checkbox("Enable 30s Rolling Dashcam", M.enabled)
    if chEn then M.enabled = en end
    ImGui.SameLine()
    local cor, chCor = ImGui.Checkbox("Record occlusion rays", M.captureOccRays)
    if chCor then M.captureOccRays = cor end

    local ws, chWs = ImGui.SliderFloat("Rolling window (seconds)", M.windowSec, 5.0, 45.0, "%.0f s")
    if chWs then M.windowSec = ws end

    local span = 0.0
    if fCount >= 2 then
        local oldestIdx = (fCount < FRAME_CAP) and 1 or ((fHead % FRAME_CAP) + 1)
        span = math.max(0.0, F.t[fHead] - F.t[oldestIdx])
    end
    ImGui.Text(string.format(
        "Buffer: %d/%d frames (%.1fs) | %d raw ticks | %d routes | %d occ passes | %d events%s",
        fCount, FRAME_CAP, span, rawCount, routeCount, occCount, evtCount,
        M.paused and " [PAUSED for perf sweep]" or ""
    ))

    if ImGui.Button("Save Last " .. string.format("%.0fs", M.windowSec) .. " Repro Now") then
        M.dump("")
    end
    ImGui.SameLine()
    ImGui.TextDisabled("Tip: bind 'KiroshiNav Dev: Save Last 30s Repro' in CET Hotkeys (e.g. F10)")

    if toastText ~= "" then
        ImGui.TextColored(0.45, 0.95, 0.65, 1.0, "Last: " .. toastText)
    end

    ImGui.Separator()
    ImGui.Text("Recent Repros (add a 1-line note so captures stay clear):")
    if #recentDumps == 0 then
        ImGui.TextDisabled("  No repros saved this session yet.")
    else
        for i = 1, #recentDumps do
            local d = recentDumps[i]
            ImGui.Text(string.format("%s  %s  (%df, %d routes)", d.label, d.file, d.frames, d.routes))
            ImGui.SetNextItemWidth(420)
            local txt, changed = ImGui.InputText("Note##rn" .. i, d.note, 160)
            if changed and txt ~= nil then
                d.note = txt
                d.savedNote = false
            end
            ImGui.SameLine()
            if ImGui.Button((d.savedNote and "Saved" or "Save Note") .. "##sn" .. i) then
                M.saveNote(d)
            end
        end
    end
end

return M

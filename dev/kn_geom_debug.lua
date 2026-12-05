-- Local-only 3D geometry and raycast inspector powered by jackhumbert's Debug Draw plugin.
-- Strictly excluded from release archives; never runs unless deployed via scripts/deploy.sh --dev.
-- Uses its own dedicated DebugDraw channel ("kiroshinav_dev") and disables itself automatically
-- during A/B benchmark sweeps so debug drawing never skews performance numbers.

local M = {}

local CHANNEL_NAME = "kiroshinav_dev"
local RIBBON_CHANNEL_NAME = "kiroshinav_dev_rib"
local MAX_OCC_RAYS = 160
local MAX_GND_RAYS = 320

local available = false
local probed = false
local lastProbeDiag = "not probed"
local channelCName = nil
local ribbonCName = nil
local lastXRay = false
local lastMatIdx = 1
local caps = {
    rgba = false,
    clear = false,
    clearPlot = false,
    setXRay = false,
    setMaterial = false,
    plot = false,
    showCollision = false,
    showNavmesh = false,
}

-- Reusable color cache (lazy-initialized on first probe).
local COL = {}

local MAT_OPTIONS = {
    { label = "Default (translucent)", path = "", translucent = true },
    { label = "Hologram",              fn = "MaterialHologram",  translucent = true },
    { label = "Pulse",                 fn = "MaterialPulse",     translucent = true },
    { label = "Scanlines",             fn = "MaterialScanlines", translucent = true },
    { label = "Fade",                  fn = "MaterialFade",      translucent = true },
    { label = "Stripes",               fn = "MaterialStripes",   translucent = false },
}

M.opts = {
    enabled = false,
    throughWalls = false,       -- SetXRay(channel, true, 0.25)
    maxDrawDist = 140.0,        -- Cap world distance for markers/labels
    showRawGps = true,          -- Minimap raw points vs processed spline
    showSamples = true,         -- Processed spline color-coded by snap/occ status
    showSampleTicks = true,     -- Short vertical ticks at every sample vertex
    showOccSpans = true,        -- Occlusion interval start/end posts
    showOccRays = false,        -- Latest occlusion raycasts (green clear / red hit)
    showGroundRays = false,     -- Last rebuild's ground-snap downward probes + normals
    showManeuvers = true,       -- Turn centroids, tangent/side axes, chevron footprints
    show3dRibbon = false,       -- Depth-tested 3D triangle-strip ribbon prototype
    hide2dBeam = false,         -- Temporarily suppress 2D ImGui beam to compare with 3D ribbon
    ribbonWidth = 0.65,         -- Half-width in meters
    ribbonAlpha = 155,          -- 1..255
    ribbonMatIdx = 1,
    showCollision = false,      -- DebugDrawOverlays.ShowCollision around player
    showNavmesh = false,        -- DebugDrawOverlays.ShowNavmesh around player
    worldOverlayRadius = 22.0,
    showDebugPlots = false,     -- DebugDraw.Plot sparklines (upd_us, draw_us, ops, rays)
}

-- Pre-allocated ray capture ring buffers (zero per-frame allocations).
local occRays = {}
local occRayCount = 0
for i = 1, MAX_OCC_RAYS do
    occRays[i] = {
        fx = 0, fy = 0, fz = 0,
        tx = 0, ty = 0, tz = 0,
        hx = 0, hy = 0, hz = 0,
        hit = false, hasHitPos = false,
        kind = "static", isBisect = false, isNear = false,
    }
end

local gndRays = {}
local gndRayCount = 0
for i = 1, MAX_GND_RAYS do
    gndRays[i] = {
        x = 0, y = 0, fromZ = 0, toZ = 0,
        hitZ = 0, nx = 0, ny = 0, nz = 1,
        hit = false, blocked = false, fromTerrain = false,
    }
end

local function hasMember(obj, key)
    if obj == nil then return false end
    local ok, val = pcall(function() return obj[key] end)
    return ok and val ~= nil
end

local function makeColor(r, g, b, a)
    if caps.rgba then
        local ok, col = pcall(DebugDraw.Rgba, r, g, b, a or 0)
        if ok and col ~= nil then
            return col
        end
    end
    return Color.new({ Red = r, Green = g, Blue = b, Alpha = a or 255 })
end

function M.probe(force)
    if probed and not force then return available end
    probed = true
    available = false
    caps.rgba = false
    caps.clear = false
    caps.clearPlot = false
    caps.setXRay = false
    caps.setMaterial = false
    caps.plot = false
    caps.showCollision = false
    caps.showNavmesh = false

    if DebugDraw == nil then
        lastProbeDiag = "DebugDraw global is nil"
        return false
    end

    -- CET exposes RED4ext/Redscript RTTI classes as sol2 userdata, not Lua tables.
    local hasLine = hasMember(DebugDraw, "Line")
    local hasLines = hasMember(DebugDraw, "Lines")
    if not (hasLine and hasLines) then
        lastProbeDiag = string.format("DebugDraw type=%s Line=%s Lines=%s",
            type(DebugDraw), tostring(hasLine), tostring(hasLines))
        return false
    end

    local ok, cn = pcall(CName.new, CHANNEL_NAME)
    if not (ok and cn) then
        lastProbeDiag = "CName.new failed: " .. tostring(cn)
        return false
    end
    local okR, rcn = pcall(CName.new, RIBBON_CHANNEL_NAME)
    if not (okR and rcn) then
        lastProbeDiag = "CName.new ribbon failed: " .. tostring(rcn)
        return false
    end

    caps.rgba = hasMember(DebugDraw, "Rgba")
    caps.clear = hasMember(DebugDraw, "Clear")
    caps.clearPlot = hasMember(DebugDraw, "ClearPlot")
    caps.setXRay = hasMember(DebugDraw, "SetXRay")
    caps.setMaterial = hasMember(DebugDraw, "SetMaterial")
    caps.plot = hasMember(DebugDraw, "Plot")
    caps.showCollision = hasMember(DebugDrawOverlays, "ShowCollision")
    caps.showNavmesh = hasMember(DebugDrawOverlays, "ShowNavmesh")

    channelCName = cn
    ribbonCName = rcn
    COL.raw         = makeColor(255, 165, 30, 0)
    COL.rawVert     = makeColor(255, 210, 80, 0)
    COL.snapStatic  = makeColor(60, 245, 120, 0)
    COL.snapTerrain = makeColor(245, 225, 50, 0)
    COL.unsnapped   = makeColor(235, 70, 235, 0)
    COL.blocked     = makeColor(255, 65, 65, 0)
    COL.occluded    = makeColor(70, 110, 220, 0)
    COL.occSpan     = makeColor(255, 80, 140, 0)
    COL.rayClear    = makeColor(70, 230, 110, 140)
    COL.rayHit      = makeColor(255, 70, 70, 220)
    COL.rayVehHit   = makeColor(255, 165, 40, 230)
    COL.rayBisect   = makeColor(110, 210, 255, 200)
    COL.rayNear     = makeColor(255, 240, 90, 210)
    COL.gndHit      = makeColor(70, 255, 140, 200)
    COL.gndTerr     = makeColor(255, 220, 60, 200)
    COL.gndMiss     = makeColor(255, 70, 70, 180)
    COL.gndBlk      = makeColor(255, 40, 180, 220)
    COL.gndNorm     = makeColor(90, 220, 255, 0)
    COL.manSphere   = makeColor(60, 230, 255, 0)
    COL.axisFwd     = makeColor(60, 255, 100, 0)
    COL.axisSide    = makeColor(255, 80, 80, 0)
    COL.axisUp      = makeColor(80, 140, 255, 0)
    COL.chevPoly    = makeColor(255, 240, 80, 0)
    COL.white       = makeColor(245, 248, 255, 0)
    COL.plotUpd     = makeColor(80, 220, 255, 0)
    COL.plotDraw    = makeColor(255, 160, 60, 0)
    COL.plotOps     = makeColor(120, 255, 120, 0)
    COL.plotRays    = makeColor(255, 90, 140, 0)
    available = true
    lastProbeDiag = string.format("ok (type=%s overlays=%s)",
        type(DebugDraw), tostring(caps.showCollision or caps.showNavmesh))
    return available
end

function M.isAvailable()
    return M.probe()
end

function M.shouldCaptureOccRays()
    return available and M.opts.enabled and M.opts.showOccRays
end

function M.shouldCaptureGroundRays()
    return available and M.opts.enabled and M.opts.showGroundRays
end

function M.beginOccPass()
    if M.shouldCaptureOccRays() then
        occRayCount = 0
    end
end

function M.recordOccRay(fx, fy, fz, tx, ty, tz, hit, kind, isBisect, isNear, hx, hy, hz)
    if not M.shouldCaptureOccRays() then return end
    if occRayCount >= MAX_OCC_RAYS then return end
    occRayCount = occRayCount + 1
    local r = occRays[occRayCount]
    r.fx, r.fy, r.fz = fx, fy, fz
    r.tx, r.ty, r.tz = tx, ty, tz
    r.hit = (hit == true)
    r.kind = kind or "static"
    r.isBisect = (isBisect == true)
    r.isNear = (isNear == true)
    if hx and hy and hz then
        r.hx, r.hy, r.hz = hx, hy, hz
        r.hasHitPos = true
    else
        r.hasHitPos = false
    end
end

function M.beginGroundRebuild()
    if M.shouldCaptureGroundRays() then
        gndRayCount = 0
    end
end

function M.recordGroundRay(x, y, fromZ, toZ, hitZ, hit, blocked, fromTerrain, nx, ny, nz)
    if not M.shouldCaptureGroundRays() then return end
    if gndRayCount >= MAX_GND_RAYS then return end
    gndRayCount = gndRayCount + 1
    local r = gndRays[gndRayCount]
    r.x, r.y, r.fromZ, r.toZ = x, y, fromZ, toZ
    r.hitZ = hitZ or toZ
    r.hit = (hit == true)
    r.blocked = (blocked == true)
    r.fromTerrain = (fromTerrain == true)
    r.nx, r.ny, r.nz = nx or 0.0, ny or 0.0, nz or 1.0
end

local function clearChannels()
    if not (available and caps.clear) then return end
    pcall(DebugDraw.Clear, channelCName)
    pcall(DebugDraw.Clear, ribbonCName)
end

local function clearPlots()
    if not (available and caps.clearPlot) then return end
    pcall(DebugDraw.ClearPlot, "KN upd_us")
    pcall(DebugDraw.ClearPlot, "KN draw_us")
    pcall(DebugDraw.ClearPlot, "KN ops")
    pcall(DebugDraw.ClearPlot, "KN rays")
end

local function syncMaterialAndXRay()
    if not available then return end
    if M.opts.throughWalls ~= lastXRay then
        lastXRay = M.opts.throughWalls
        if caps.setXRay then
            pcall(DebugDraw.SetXRay, channelCName, lastXRay, 0.25)
        end
    end
    if M.opts.ribbonMatIdx ~= lastMatIdx then
        lastMatIdx = M.opts.ribbonMatIdx
        local spec = MAT_OPTIONS[lastMatIdx]
        if spec and caps.setMaterial then
            local matPath = spec.path
            if (not matPath) and spec.fn and hasMember(DebugDraw, spec.fn) then
                local ok, p = pcall(DebugDraw[spec.fn])
                matPath = ok and p or ""
            end
            pcall(DebugDraw.SetMaterial, ribbonCName, matPath or "", spec.translucent == true)
        end
    end
end

local function pushSeg(arr, ax, ay, az, bx, by, bz)
    arr[#arr + 1] = Vector4.new(ax, ay, az, 1.0)
    arr[#arr + 1] = Vector4.new(bx, by, bz, 1.0)
end

local function isSampleOccluded(s, idx, occMap)
    if not occMap then return false end
    if occMap[idx] then return true end
    local ivs = occMap.intervals
    if ivs and s then
        for k = 1, #ivs do
            local iv = ivs[k]
            if s >= iv[1] and s <= iv[2] then
                return true
            end
        end
    end
    return false
end

local function sampleSide2D(samples, n, i)
    local p0 = samples[i > 1 and (i - 1) or i]
    local p1 = samples[i < n and (i + 1) or i]
    local dx = p1.x - p0.x
    local dy = p1.y - p0.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-4 then return 1.0, 0.0 end
    return -dy / len, dx / len
end

-- Renders all enabled 3D debug_draw overlays (called once per frame from onUpdate).
function M.update(ctx)
    if not M.probe() then return end
    if not M.opts.enabled or (ctx and ctx.abActive) then
        return
    end

    syncMaterialAndXRay()

    local route = ctx and ctx.route or nil
    local state = ctx and ctx.state or nil
    local occMap = ctx and ctx.occMap or nil
    local cfg = ctx and ctx.cfg or nil
    local playerPos = state and state.playerPos or nil
    local maxD = M.opts.maxDrawDist or 140.0
    local maxD2 = maxD * maxD

    local function nearPlayer(x, y)
        if not playerPos then return true end
        local dx = x - playerPos.x
        local dy = y - playerPos.y
        return (dx * dx + dy * dy) <= maxD2
    end

    -- 1. Raw GPS polyline (directly from MinimapContainerController)
    if M.opts.showRawGps and route and route.rawPoints and #route.rawPoints >= 2 then
        local pts = route.rawPoints
        local segs = {}
        for i = 1, #pts - 1 do
            local a, b = pts[i], pts[i + 1]
            if nearPlayer(a.x, a.y) or nearPlayer(b.x, b.y) then
                pushSeg(segs, a.x, a.y, a.z + 0.32, b.x, b.y, b.z + 0.32)
            end
        end
        if #segs >= 2 then
            pcall(DebugDraw.Lines, segs, COL.raw, 0.0, false, channelCName, 0.025)
        end
        for i = 1, #pts do
            local p = pts[i]
            if nearPlayer(p.x, p.y) then
                pcall(DebugDraw.Sphere, Vector4.new(p.x, p.y, p.z + 0.32, 1.0), 0.14, COL.rawVert, 0.0, false, channelCName)
                if i <= 12 then
                    pcall(DebugDraw.Text, Vector4.new(p.x, p.y, p.z + 0.65, 1.0), "R" .. tostring(i), COL.rawVert, 0.0, channelCName, 0.85, 55.0)
                end
            end
        end
    end

    -- 2. Processed spline samples color-coded by snap / blocked / occluded status
    if M.opts.showSamples and route and route.samples and #route.samples >= 2 then
        local samples = route.samples
        local n = #samples
        local segSnap, segTerr, segUnsnap, segBlk, segOcc, ticks = {}, {}, {}, {}, {}, {}
        for i = 1, n - 1 do
            local a, b = samples[i], samples[i + 1]
            if nearPlayer(a.x, a.y) or nearPlayer(b.x, b.y) then
                local az, bz = a.z + 0.16, b.z + 0.16
                local occ = isSampleOccluded(a.s, i, occMap)
                if occ then
                    pushSeg(segOcc, a.x, a.y, az, b.x, b.y, bz)
                elseif a.blocked then
                    pushSeg(segBlk, a.x, a.y, az, b.x, b.y, bz)
                elseif a.unsnapped then
                    pushSeg(segUnsnap, a.x, a.y, az, b.x, b.y, bz)
                elseif a.needTerrainUpgrade or a.fromTerrain then
                    pushSeg(segTerr, a.x, a.y, az, b.x, b.y, bz)
                else
                    pushSeg(segSnap, a.x, a.y, az, b.x, b.y, bz)
                end
                if M.opts.showSampleTicks then
                    pushSeg(ticks, a.x, a.y, az, a.x, a.y, az + 0.18)
                end
            end
        end
        if #segSnap >= 2 then pcall(DebugDraw.Lines, segSnap, COL.snapStatic, 0.0, false, channelCName, 0.03) end
        if #segTerr >= 2 then pcall(DebugDraw.Lines, segTerr, COL.snapTerrain, 0.0, false, channelCName, 0.03) end
        if #segUnsnap >= 2 then pcall(DebugDraw.Lines, segUnsnap, COL.unsnapped, 0.0, false, channelCName, 0.03) end
        if #segBlk >= 2 then pcall(DebugDraw.Lines, segBlk, COL.blocked, 0.0, false, channelCName, 0.035) end
        if #segOcc >= 2 then pcall(DebugDraw.Lines, segOcc, COL.occluded, 0.0, false, channelCName, 0.03) end
        if #ticks >= 2 then pcall(DebugDraw.Lines, ticks, COL.white, 0.0, false, channelCName, 0.0) end
    end

    -- 3. Occlusion interval boundary markers
    if M.opts.showOccSpans and route and route.samples and occMap and occMap.intervals then
        local samples = route.samples
        local ivs = occMap.intervals
        local posts = {}
        for k = 1, #ivs do
            local iv = ivs[k]
            for endIdx = 1, 2 do
                local targetS = iv[endIdx]
                for i = 1, #samples do
                    if (samples[i].s or 0.0) >= targetS then
                        local p = samples[i]
                        if nearPlayer(p.x, p.y) then
                            pushSeg(posts, p.x, p.y, p.z + 0.05, p.x, p.y, p.z + 1.25)
                        end
                        break
                    end
                end
            end
        end
        if #posts >= 2 then
            pcall(DebugDraw.Lines, posts, COL.occSpan, 0.0, false, channelCName, 0.03)
        end
    end

    -- 4. Occlusion rays from last full/near pass
    if M.opts.showOccRays and occRayCount > 0 then
        local segClear, segHit, segVeh, segBis, segNear = {}, {}, {}, {}, {}
        for i = 1, occRayCount do
            local r = occRays[i]
            if r.isBisect then
                pushSeg(segBis, r.fx, r.fy, r.fz, r.tx, r.ty, r.tz)
            elseif r.isNear then
                pushSeg(segNear, r.fx, r.fy, r.fz, r.tx, r.ty, r.tz)
            elseif r.hit then
                if r.kind == "vehicle" or r.kind == "dynamic" then
                    pushSeg(segVeh, r.fx, r.fy, r.fz, r.tx, r.ty, r.tz)
                else
                    pushSeg(segHit, r.fx, r.fy, r.fz, r.tx, r.ty, r.tz)
                end
                if r.hasHitPos then
                    pcall(DebugDraw.Sphere, Vector4.new(r.hx, r.hy, r.hz, 1.0), 0.12, COL.rayHit, 0.0, false, channelCName)
                end
            else
                pushSeg(segClear, r.fx, r.fy, r.fz, r.tx, r.ty, r.tz)
            end
        end
        if #segClear >= 2 then pcall(DebugDraw.Lines, segClear, COL.rayClear, 0.0, false, channelCName, 0.0) end
        if #segHit >= 2 then pcall(DebugDraw.Lines, segHit, COL.rayHit, 0.0, false, channelCName, 0.0) end
        if #segVeh >= 2 then pcall(DebugDraw.Lines, segVeh, COL.rayVehHit, 0.0, false, channelCName, 0.0) end
        if #segBis >= 2 then pcall(DebugDraw.Lines, segBis, COL.rayBisect, 0.0, false, channelCName, 0.0) end
        if #segNear >= 2 then pcall(DebugDraw.Lines, segNear, COL.rayNear, 0.0, false, channelCName, 0.0) end
    end

    -- 5. Ground-snap probes + surface normals from last rebuild
    if M.opts.showGroundRays and gndRayCount > 0 then
        local segHit, segTerr, segMiss, segBlk, segNorm = {}, {}, {}, {}, {}
        for i = 1, gndRayCount do
            local r = gndRays[i]
            if nearPlayer(r.x, r.y) then
                if r.hit then
                    local dst = r.fromTerrain and segTerr or segHit
                    pushSeg(dst, r.x, r.y, r.fromZ, r.x, r.y, r.hitZ)
                    pushSeg(segNorm, r.x, r.y, r.hitZ, r.x + r.nx * 0.45, r.y + r.ny * 0.45, r.hitZ + r.nz * 0.45)
                elseif r.blocked then
                    pushSeg(segBlk, r.x, r.y, r.fromZ, r.x, r.y, r.toZ)
                else
                    pushSeg(segMiss, r.x, r.y, r.fromZ, r.x, r.y, r.toZ)
                end
            end
        end
        if #segHit >= 2 then pcall(DebugDraw.Lines, segHit, COL.gndHit, 0.0, false, channelCName, 0.0) end
        if #segTerr >= 2 then pcall(DebugDraw.Lines, segTerr, COL.gndTerr, 0.0, false, channelCName, 0.0) end
        if #segMiss >= 2 then pcall(DebugDraw.Lines, segMiss, COL.gndMiss, 0.0, false, channelCName, 0.0) end
        if #segBlk >= 2 then pcall(DebugDraw.Lines, segBlk, COL.gndBlk, 0.0, false, channelCName, 0.0) end
        if #segNorm >= 2 then pcall(DebugDraw.Lines, segNorm, COL.gndNorm, 0.0, false, channelCName, 0.0) end
    end

    -- 6. Maneuvers & slope-aligned basis + chevron footprint
    if M.opts.showManeuvers and route and route.maneuvers then
        local samples = route.samples
        for i = 1, #route.maneuvers do
            local m = route.maneuvers[i]
            if m and m.pos and nearPlayer(m.pos.x, m.pos.y) then
                local px, py, pz = m.pos.x, m.pos.y, m.pos.z + 0.25
                pcall(DebugDraw.Sphere, Vector4.new(px, py, pz, 1.0), 0.35, COL.manSphere, 0.0, false, channelCName)
                local lbl = string.format("%s %s %.0fdeg (%.0fm)",
                    tostring(m.kind or "?"), tostring(m.dir or ""), tonumber(m.angle or 0), tonumber(m.s or 0))
                pcall(DebugDraw.Text, Vector4.new(px, py, pz + 1.1, 1.0), lbl, COL.white, 0.0, channelCName, 1.0, 95.0)

                -- Local tangent / side / up frame + chevron footprint outline on road.
                local idx = m.idx
                if samples and idx and samples[idx] then
                    local pPrev = samples[math.max(1, idx - 1)]
                    local pNext = samples[math.min(#samples, idx + 1)]
                    local tx, ty, tz = pNext.x - pPrev.x, pNext.y - pPrev.y, pNext.z - pPrev.z
                    local tLen = math.sqrt(tx * tx + ty * ty + tz * tz)
                    if tLen > 1e-4 then
                        tx, ty, tz = tx / tLen, ty / tLen, tz / tLen
                        local sx, sy = -ty, tx
                        local sLen = math.sqrt(sx * sx + sy * sy)
                        if sLen > 1e-4 then sx, sy = sx / sLen, sy / sLen end
                        pcall(DebugDraw.Line, Vector4.new(px, py, pz, 1.0), Vector4.new(px + tx * 2.2, py + ty * 2.2, pz + tz * 2.2, 1.0), COL.axisFwd, 0.0, false, channelCName, 0.025)
                        pcall(DebugDraw.Line, Vector4.new(px, py, pz, 1.0), Vector4.new(px + sx * 1.6, py + sy * 1.6, pz, 1.0), COL.axisSide, 0.0, false, channelCName, 0.025)
                        pcall(DebugDraw.Line, Vector4.new(px, py, pz, 1.0), Vector4.new(px, py, pz + 1.4, 1.0), COL.axisUp, 0.0, false, channelCName, 0.025)

                        -- Simple world-space chevron footprint outline (shows ground projection footprint).
                        local hw = (state and state.isDriving) and 1.35 or 0.48
                        local hl = hw * 0.85
                        local tipX, tipY, tipZ = px + tx * hl, py + ty * hl, pz + tz * hl
                        local lX, lY, lZ = px - tx * (hl * 0.45) - sx * hw, py - ty * (hl * 0.45) - sy * hw, pz - tz * (hl * 0.45)
                        local rX, rY, rZ = px - tx * (hl * 0.45) + sx * hw, py - ty * (hl * 0.45) + sy * hw, pz - tz * (hl * 0.45)
                        local chev = {}
                        pushSeg(chev, lX, lY, lZ, tipX, tipY, tipZ)
                        pushSeg(chev, tipX, tipY, tipZ, rX, rY, rZ)
                        pcall(DebugDraw.Lines, chev, COL.chevPoly, 0.0, false, channelCName, 0.03)
                    end
                end
            end
        end
    end

    -- 7. Depth-tested 3D triangle-strip ribbon prototype (zero PhysX occlusion rays!)
    if M.opts.show3dRibbon and route and route.samples and #route.samples >= 2 then
        local samples = route.samples
        local n = #samples
        local hw = M.opts.ribbonWidth or 0.65
        local zLift = (state and state.isDriving) and 0.14 or 0.08
        local tris = {}
        local pLx, pLy, pLz, pRx, pRy, pRz
        local hasPrev = false
        for i = 1, n do
            local s = samples[i]
            if (s.s or 0.0) >= 1.5 and (s.s or 0.0) <= maxD then
                local rx, ry = sampleSide2D(samples, n, i)
                local lx, ly, lz = s.x - rx * hw, s.y - ry * hw, s.z + zLift
                local rrx, rry, rrz = s.x + rx * hw, s.y + ry * hw, s.z + zLift
                if hasPrev then
                    tris[#tris + 1] = Vector4.new(pLx, pLy, pLz, 1.0)
                    tris[#tris + 1] = Vector4.new(pRx, pRy, pRz, 1.0)
                    tris[#tris + 1] = Vector4.new(rrx, rry, rrz, 1.0)
                    tris[#tris + 1] = Vector4.new(pLx, pLy, pLz, 1.0)
                    tris[#tris + 1] = Vector4.new(rrx, rry, rrz, 1.0)
                    tris[#tris + 1] = Vector4.new(lx, ly, lz, 1.0)
                end
                pLx, pLy, pLz = lx, ly, lz
                pRx, pRy, pRz = rrx, rry, rrz
                hasPrev = true
            else
                hasPrev = false
            end
        end
        if #tris >= 3 then
            local a = math.max(1, math.min(255, math.floor(M.opts.ribbonAlpha or 155)))
            local ribCol = makeColor(60, 225, 255, a)
            pcall(DebugDraw.Triangles, tris, ribCol, 0.0, false, ribbonCName)
        end
    end

    -- 8. Engine collision / navmesh overlays around V
    if playerPos and DebugDrawOverlays ~= nil then
        local rad = M.opts.worldOverlayRadius or 22.0
        if M.opts.showCollision and caps.showCollision then
            pcall(DebugDrawOverlays.ShowCollision, Vector4.new(playerPos.x, playerPos.y, playerPos.z, 1.0), rad)
        end
        if M.opts.showNavmesh and caps.showNavmesh then
            pcall(DebugDrawOverlays.ShowNavmesh, Vector4.new(playerPos.x, playerPos.y, playerPos.z, 1.0), rad)
        end
    end

    -- 9. Live DebugDraw.Plot sparklines (rendered in engine debug pass, zero ImGui overhead)
    if M.opts.showDebugPlots and ctx and ctx.profMetrics and caps.plot then
        local pm = ctx.profMetrics
        pcall(DebugDraw.Plot, "KN upd_us", pm.updUs or 0.0, COL.plotUpd)
        pcall(DebugDraw.Plot, "KN draw_us", pm.drawUs or 0.0, COL.plotDraw)
        pcall(DebugDraw.Plot, "KN ops", pm.opsMean or 0.0, COL.plotOps)
        pcall(DebugDraw.Plot, "KN rays", pm.raysMean or 0.0, COL.plotRays)
    end
end

function M.shutdown()
    clearChannels()
    clearPlots()
end

-- ImGui tab for 3D Geometry & Ray Inspector (strictly 7-bit ASCII).
function M.drawUiTab()
    if not M.probe() then
        ImGui.TextColored(1.0, 0.55, 0.30, 1.0,
            "Debug Draw plugin not detected (red4ext/plugins/debug_draw). Install/enable it to use 3D geometry overlays.")
        ImGui.TextDisabled("Probe: " .. lastProbeDiag)
        if ImGui.Button("Re-probe Debug Draw") then
            M.probe(true)
        end
        return
    end

    local en, chEn = ImGui.Checkbox("Enable 3D Debug Draw Inspector", M.opts.enabled)
    if chEn then
        M.opts.enabled = en
        if not en then
            clearChannels()
            clearPlots()
        end
    end
    ImGui.SameLine()
    if ImGui.Button("Clear Shapes") then
        clearChannels()
        clearPlots()
    end
    ImGui.TextDisabled("Auto-paused during A/B sweeps so debug_draw never skews timing measurements.")

    if not M.opts.enabled then return end

    ImGui.Separator()
    M.opts.throughWalls = ImGui.Checkbox("X-Ray through walls (SetXRay)", M.opts.throughWalls)
    local md, chMd = ImGui.SliderFloat("Max draw distance (m)", M.opts.maxDrawDist, 25.0, 300.0, "%.0f m")
    if chMd then M.opts.maxDrawDist = md end

    ImGui.Separator()
    ImGui.Text("Route & Snap Geometry")
    M.opts.showRawGps = ImGui.Checkbox("Raw GPS points (orange + R1..R12)", M.opts.showRawGps)
    M.opts.showSamples = ImGui.Checkbox("Processed spline (green=static, yellow=terrain, magenta=unsnapped, red=blocked, blue=occ)", M.opts.showSamples)
    M.opts.showSampleTicks = ImGui.Checkbox("Sample vertex ticks (shows vertex density)", M.opts.showSampleTicks)
    M.opts.showManeuvers = ImGui.Checkbox("Maneuvers, local axes, and chevron footprints", M.opts.showManeuvers)

    ImGui.Separator()
    ImGui.Text(string.format("PhysX Raycasts (captured: occ=%d, ground=%d)", occRayCount, gndRayCount))
    M.opts.showOccSpans = ImGui.Checkbox("Occlusion interval boundary posts", M.opts.showOccSpans)
    M.opts.showOccRays = ImGui.Checkbox("Occlusion rays (green=clear, red=static hit, orange=veh hit, cyan=bisect, yellow=near)", M.opts.showOccRays)
    M.opts.showGroundRays = ImGui.Checkbox("Ground-snap probes + surface normals (from last rebuild)", M.opts.showGroundRays)

    ImGui.Separator()
    ImGui.Text("3D Depth-Tested Ribbon Prototype (Hardware Depth Buffer)")
    M.opts.show3dRibbon = ImGui.Checkbox("Draw 3D Triangle Ribbon (DebugDraw.Triangles)", M.opts.show3dRibbon)
    ImGui.SameLine()
    M.opts.hide2dBeam = ImGui.Checkbox("Hide 2D ImGui Beam (compare cleanly)", M.opts.hide2dBeam)
    if M.opts.show3dRibbon then
        local rw, chRw = ImGui.SliderFloat("Ribbon half-width (m)", M.opts.ribbonWidth, 0.15, 2.0, "%.2f m")
        if chRw then M.opts.ribbonWidth = rw end
        local ra, chRa = ImGui.SliderInt("Ribbon alpha", M.opts.ribbonAlpha, 20, 255)
        if chRa then M.opts.ribbonAlpha = ra end
        ImGui.Text("Material:")
        for i = 1, #MAT_OPTIONS do
            if i > 1 then ImGui.SameLine() end
            if ImGui.RadioButton(MAT_OPTIONS[i].label .. "##rmat", M.opts.ribbonMatIdx == i) then
                M.opts.ribbonMatIdx = i
            end
        end
    end

    ImGui.Separator()
    ImGui.Text("Engine Overlays & Debug Plots")
    M.opts.showCollision = ImGui.Checkbox("World Collision Wireframe", M.opts.showCollision)
    ImGui.SameLine()
    M.opts.showNavmesh = ImGui.Checkbox("World Navmesh Wireframe", M.opts.showNavmesh)
    local wr, chWr = ImGui.SliderFloat("World overlay radius (m)", M.opts.worldOverlayRadius, 8.0, 60.0, "%.0f m")
    if chWr then M.opts.worldOverlayRadius = wr end
    local dp, chDp = ImGui.Checkbox("DebugDraw.Plot live sparklines (upd/draw/ops/rays)", M.opts.showDebugPlots)
    if chDp then
        M.opts.showDebugPlots = dp
        if not dp then clearPlots() end
    end
end

return M

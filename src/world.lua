local Config = require("config")
local Perf = require("perf")

local World = {}

World.NEAR_PLANE = 0.25

local math_sqrt = math.sqrt
local math_abs = math.abs
local math_max = math.max
local math_min = math.min
local math_tan = math.tan
local math_rad = math.rad
local math_floor = math.floor

-- Reused CET userdata scratch objects (avoids thousands of C++ __gc finalizers per second).
local camTransform = nil
local rayFromVec = nil
local rayToVec = nil
local rayDynFromVec = nil
local occFromVec = nil

local function setVec4(v, x, y, z)
    v.x = x
    v.y = y
    v.z = z
    return v
end

-- Static pcall wrappers (avoids per-call FNEW closure allocations and LuaJIT trace aborts).
local function callSyncRaycast(queries, from, to, group)
    return queries:SyncRaycastByCollisionGroup(from, to, group, false, false)
end

local function readTraceNormalZ(trace)
    return trace.normal and trace.normal.z or nil
end

local function getPlayerSafe()
    return Game.GetPlayer()
end

local function checkIndoorsInner(player)
    if IsEntityInInteriorArea then
        return IsEntityInInteriorArea(player)
    elseif Game and Game.IsEntityInInteriorArea then
        return Game.IsEntityInInteriorArea(player)
    end
    return false
end

local function readGameHourInner()
    local ts = Game.GetTimeSystem()
    if not IsDefined(ts) then return nil end
    local gt = ts:GetGameTime()
    if not gt then return nil end
    return gt:Hours() + (gt:Minutes() / 60.0)
end

local function setV3(dst, src)
    dst.x = src.x
    dst.y = src.y
    dst.z = src.z
    return dst
end

local function captureViewInner(out)
    local cs = Game.GetCameraSystem()
    if not IsDefined(cs) then return nil end
    if not camTransform then camTransform = Transform.new() end
    if not cs:GetActiveCameraWorldTransform(camTransform) then return nil end
    local w, h = GetDisplayResolution()
    if not w or w <= 0 or not h or h <= 0 then return nil end
    local fov = cs:GetActiveCameraFOV()
    if not fov or fov <= 1 then return nil end
    local aspect = cs:GetAspectRatio()
    if not aspect or aspect <= 0 then aspect = w / h end

    local pos = camTransform:GetPosition()
    local r = cs:GetActiveCameraRight()
    local u = cs:GetActiveCameraUp()
    local f = cs:GetActiveCameraForward()

    if out then
        setV3(out.origin, pos)
        setV3(out.right, r)
        setV3(out.up, u)
        setV3(out.forward, f)
        out.fov = fov
        out.aspect = aspect
        out.tanHalfFov = math_tan(math_rad(fov) * 0.5)
        out.w = w
        out.h = h
        return out
    end

    return {
        origin = { x = pos.x, y = pos.y, z = pos.z },
        right = { x = r.x, y = r.y, z = r.z },
        up = { x = u.x, y = u.y, z = u.z },
        forward = { x = f.x, y = f.y, z = f.z },
        fov = fov,
        aspect = aspect,
        tanHalfFov = math_tan(math_rad(fov) * 0.5),
        w = w,
        h = h,
    }
end

function World.newViewBuffer()
    return {
        origin = { x = 0.0, y = 0.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        fov = 80.0,
        aspect = 16.0 / 9.0,
        tanHalfFov = math_tan(math_rad(80.0) * 0.5),
        w = 1920,
        h = 1080,
    }
end

function World.captureView(out)
    local ok, view = pcall(captureViewInner, out)
    if not ok then return nil end
    return view
end

function World.project(view, p)
    local dx = p.x - view.origin.x
    local dy = p.y - view.origin.y
    local dz = p.z - view.origin.z
    local depth = dx * view.forward.x + dy * view.forward.y + dz * view.forward.z
    if depth <= World.NEAR_PLANE then
        return nil, nil, depth, false
    end
    local rx = dx * view.right.x + dy * view.right.y + dz * view.right.z
    local uy = dx * view.up.x + dy * view.up.y + dz * view.up.z
    local s = view.tanHalfFov
    local nx = rx / (s * view.aspect * depth)
    local ny = uy / (s * depth)
    local sx = (view.ox or 0.0) + (nx + 1.0) * 0.5 * view.w
    local sy = (view.oy or 0.0) + (1.0 - ny) * 0.5 * view.h
    local onScreen = math_abs(nx) <= 1.25 and math_abs(ny) <= 1.25
    return sx, sy, depth, onScreen
end

-- Clip against NEAR_PLANE so segments passing behind the camera do not invert.
function World.clipSegment(view, a, b)
    local da = (a.x - view.origin.x) * view.forward.x
             + (a.y - view.origin.y) * view.forward.y
             + (a.z - view.origin.z) * view.forward.z
    local db = (b.x - view.origin.x) * view.forward.x
             + (b.y - view.origin.y) * view.forward.y
             + (b.z - view.origin.z) * view.forward.z

    local near = World.NEAR_PLANE
    if da <= near and db <= near then
        return nil, nil
    end
    if da > near and db > near then
        return a, b
    end
    local t = (near - da) / (db - da)
    local clipped = {
        x = a.x + (b.x - a.x) * t,
        y = a.y + (b.y - a.y) * t,
        z = a.z + (b.z - a.z) * t,
    }
    if da <= near then
        return clipped, b
    else
        return a, clipped
    end
end

-- Downward Static raycast; returns (hitZ, startedInside, hitAnyStatic).
local function castDownwardGround(x, y, fromZ, toZ, minNormalZ, queries)
    if not rayFromVec then
        rayFromVec = Vector4.new(x, y, fromZ, 1.0)
        rayToVec = Vector4.new(x, y, toZ, 1.0)
    else
        setVec4(rayFromVec, x, y, fromZ)
        setVec4(rayToVec, x, y, toZ)
    end
    if Perf.enabled then Perf.curRayGround = Perf.curRayGround + 1 end
    local ok, hit, trace = pcall(callSyncRaycast, queries, rayFromVec, rayToVec, "Static")
    if not (ok and hit and trace and trace.position) then
        return nil, false, false
    end
    local hz = trace.position.z
    if not hz or hz ~= hz then
        return nil, false, false
    end
    -- Immediate hit at origin means fromZ started inside solid geometry.
    if hz >= (fromZ - 0.05) then
        return nil, true, true
    end
    -- Reject steep walls, railings, and poles.
    local okN, nz = pcall(readTraceNormalZ, trace)
    if okN and type(nz) == "number" and nz == nz and nz < minNormalZ then
        return nil, false, true
    end
    return hz, false, true
end

-- Two-stage neighbor-chained ground snap; returns (snappedZ, didHit, blocked).
-- Stage A starts at seedZ + 1.35m (under doorways/overpasses) and recovers to refZ on ramp drift.
-- Stage B handles hill crests; walking (maxDrift <= 2.0) stays capped at rise. blocked = true on any
-- Static hit so refreshUnsnapped only retries unstreamed chunks.
function World.snapGroundPoint(x, y, refZ, anchorZ, maxRise, maxDrop, queries, maxDrift)
    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then
        return refZ, false, false
    end

    local rise = maxRise or 1.25
    local drop = maxDrop or 1.80
    local driftLimit = maxDrift or 3.2
    local isWalking = (driftLimit <= 2.0)
    local hasAnchor = (anchorZ ~= nil) and (math_abs(anchorZ - refZ) <= driftLimit)
    local seedZ = hasAnchor and anchorZ or refZ

    local fromA = seedZ + 1.35
    local toA = seedZ - math_max(2.6, drop + 0.6)
    local hzA, insideA, hitAnyA = castDownwardGround(x, y, fromA, toA, 0.50, queries)
    if hzA and hzA <= (seedZ + rise) and hzA >= (seedZ - drop) then
        if hasAnchor and driftLimit <= 6.0 then
            local errA = math_abs(hzA - refZ)
            local recoverThresh = isWalking and math_min(driftLimit * 0.65, 1.15) or 2.0
            if errA > recoverThresh then
                local hzRef = castDownwardGround(x, y, refZ + 1.15, refZ - 1.40, 0.55, queries)
                local smoothCont = math_abs(hzA - seedZ) <= (isWalking and 0.40 or 0.65)
                local refReachable = hzRef and hzRef >= (seedZ - drop) and hzRef <= (seedZ + rise)
                -- Never teleport off a continuous bridge/overpass deck onto a lower surface below drop.
                if hzRef and (refReachable or not smoothCont) and (math_abs(hzRef - refZ) + 0.45) < errA then
                    return hzRef, true, false
                end
            end
        end
        return hzA, true, false
    end

    -- Stage B: hill-crest recovery when seedZ was buried >1.35m underground (insideA == true).
    -- Do not cast high into overhead bridge/overpass decks when Stage A missed in open air.
    local hitAnyB = false
    if (not hzA) and insideA then
        local upSpan = isWalking and math_max(1.8, rise + 0.6) or (hasAnchor and math_max(2.4, rise + 0.6) or 3.6)
        local hzB
        hzB, _, hitAnyB = castDownwardGround(x, y, seedZ + upSpan, seedZ - 0.5, 0.58, queries)
        local maxAllowed = (hasAnchor or isWalking) and (seedZ + rise) or (refZ + 3.2)
        if hzB and hzB <= maxAllowed and hzB >= (seedZ - drop) then
            return hzB, true, false
        end
    end

    return refZ, false, (hitAnyA or hitAnyB)
end

-- Distance past the player/vehicle exclusion sphere so Vehicle/Dynamic rays do not self-occlude.
local function computeSelfClearT(camOrigin, dirX, dirY, dirZ, center, radius)
    if not center or not radius or radius <= 0.0 then return 0.0 end
    local ocX = camOrigin.x - center.x
    local ocY = camOrigin.y - center.y
    local ocZ = camOrigin.z - center.z
    local b = ocX * dirX + ocY * dirY + ocZ * dirZ
    local c = (ocX * ocX + ocY * ocY + ocZ * ocZ) - (radius * radius)
    local disc = b * b - c
    if disc <= 0.0 then
        return 0.0
    end
    local tExit = -b + math_sqrt(disc) + 0.25
    return tExit > 0.0 and tExit or 0.0
end

local function isOccludedXYZ(camOrigin, tx, ty, tz, queries, dynOpts, fromStaticCached)
    local cx, cy, cz = camOrigin.x, camOrigin.y, camOrigin.z
    local dx = tx - cx
    local dy = ty - cy
    local dz = tz - cz
    local dist2 = dx * dx + dy * dy + dz * dz
    if dist2 < 0.4225 then return false end -- 0.65^2
    local dist = math_sqrt(dist2)

    local pullback = dist * 0.14
    if pullback > 0.20 then pullback = 0.20 end
    local endDist = dist - pullback
    local stopFrac = endDist / dist
    local toX, toY, toZ = cx + dx * stopFrac, cy + dy * stopFrac, cz + dz * stopFrac
    if not rayToVec then
        rayToVec = Vector4.new(toX, toY, toZ, 1.0)
    else
        setVec4(rayToVec, toX, toY, toZ)
    end
    local fromStatic = fromStaticCached
    if not fromStatic then
        if not rayFromVec then
            rayFromVec = Vector4.new(cx, cy, cz, 1.0)
        else
            setVec4(rayFromVec, cx, cy, cz)
        end
        fromStatic = rayFromVec
    end
    if Perf.enabled then Perf.curRayOccS = Perf.curRayOccS + 1 end
    local okS, hitS = pcall(callSyncRaycast, queries, fromStatic, rayToVec, "Static")
    if okS and hitS == true then
        return true
    end

    if dynOpts and dynOpts.enabled and dist <= dynOpts.maxDist then
        local invD = 1.0 / dist
        local ux, uy, uz = dx * invD, dy * invD, dz * invD
        local tStart = computeSelfClearT(camOrigin, ux, uy, uz, dynOpts.selfCenter, dynOpts.selfRadius)
        if tStart < (endDist - 0.15) then
            local fromDyn
            if tStart > 0.01 then
                local fx, fy, fz = cx + ux * tStart, cy + uy * tStart, cz + uz * tStart
                if not rayDynFromVec then
                    rayDynFromVec = Vector4.new(fx, fy, fz, 1.0)
                else
                    setVec4(rayDynFromVec, fx, fy, fz)
                end
                fromDyn = rayDynFromVec
            else
                fromDyn = fromStatic
            end
            if Perf.enabled then Perf.curRayOccV = Perf.curRayOccV + 1 end
            local okV, hitV = pcall(callSyncRaycast, queries, fromDyn, rayToVec, "Vehicle")
            if okV and hitV == true then
                return true
            end
            if Perf.enabled then Perf.curRayOccD = Perf.curRayOccD + 1 end
            local okD, hitD = pcall(callSyncRaycast, queries, fromDyn, rayToVec, "Dynamic")
            if okD and hitD == true then
                return true
            end
        end
    end

    return false
end

-- Static LOS from camOrigin (pulled back up to 0.20m to avoid pavement self-hit),
-- plus optional Vehicle/Dynamic checks starting outside V's exclusion sphere.
function World.isOccluded(camOrigin, target, queries, dynOpts)
    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then return false end
    return isOccludedXYZ(camOrigin, target.x, target.y, target.z, queries, dynOpts)
end

function World.hasClearLOS(a, b, queries)
    local dx = b.x - a.x
    local dy = b.y - a.y
    local dz = b.z - a.z
    if (dx * dx + dy * dy + dz * dz) < 0.16 then return true end -- 0.4^2

    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then return true end

    if not rayFromVec then
        rayFromVec = Vector4.new(a.x, a.y, a.z, 1.0)
        rayToVec = Vector4.new(b.x, b.y, b.z, 1.0)
    else
        setVec4(rayFromVec, a.x, a.y, a.z)
        setVec4(rayToVec, b.x, b.y, b.z)
    end
    if Perf.enabled then Perf.curRayLos = Perf.curRayLos + 1 end
    local ok, hit = pcall(callSyncRaycast, queries, rayFromVec, rayToVec, "Static")
    return not (ok and hit == true)
end

-- Reused occlusion scratch buffers (zero per-tick table allocations).
local occMapBuf = {}
local occEdgesBuf = {}
local occIntervalsBuf = {}
local occMergedBuf = {}
local occIvPool = {}
local occSelfCenter = { x = 0.0, y = 0.0, z = 0.0 }
local occDynOpts = { enabled = true, maxDist = 90.0, selfCenter = occSelfCenter, selfRadius = 3.25 }
local lastOccMaxIdx = 0

local function clearOccBuffers()
    for i = 1, lastOccMaxIdx do
        occMapBuf[i] = nil
        occEdgesBuf[i] = nil
    end
    lastOccMaxIdx = 0
    occMapBuf.edges = occEdgesBuf
    occMapBuf.intervals = nil
end

local function isSampleNearFrustum(view, x, y, z, limitXScale, limitYScale)
    local dx = x - view.origin.x
    local dy = y - view.origin.y
    local dz = z - view.origin.z
    local depth = dx * view.forward.x + dy * view.forward.y + dz * view.forward.z
    if depth <= -1.5 then
        return false
    end
    if depth > 0.25 then
        local rx = dx * view.right.x + dy * view.right.y + dz * view.right.z
        if math_abs(rx) > depth * limitXScale then
            return false
        end
        local uy = dx * view.up.x + dy * view.up.y + dz * view.up.z
        if math_abs(uy) > depth * limitYScale then
            return false
        end
    end
    return true
end

local function refineOccEdge(viewOrigin, samples, idxA, occA, lift, queries, dynOpts, steps, fromStatic)
    local a, b = samples[idxA], samples[idxA + 1]
    if not a or not b then return end
    local ax, ay, az = a.x, a.y, a.z + lift
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local lo, hi = 0.0, 1.0
    for _ = 1, steps do
        local mid = (lo + hi) * 0.5
        local occMid = isOccludedXYZ(viewOrigin, ax + dx * mid, ay + dy * mid, az + dz * mid, queries, dynOpts, fromStatic)
        if occMid == occA then
            lo = mid
        else
            hi = mid
        end
    end
    occEdgesBuf[idxA] = (lo + hi) * 0.5
end

local function resolveOccSpan(camOrigin, samples, iA, occA, iB, occB, lift, queries, dynOpts, bisectSteps, fromStatic)
    if occA == occB then
        for k = iA + 1, iB - 1 do
            occMapBuf[k] = occA
        end
        return
    end
    if (iB - iA) == 1 then
        refineOccEdge(camOrigin, samples, iA, occA, lift, queries, dynOpts, bisectSteps, fromStatic)
        return
    end
    local mid = math_floor((iA + iB) * 0.5)
    local ms = samples[mid]
    local occM = isOccludedXYZ(camOrigin, ms.x, ms.y, ms.z + lift, queries, dynOpts, fromStatic)
    occMapBuf[mid] = occM
    resolveOccSpan(camOrigin, samples, iA, occA, mid, occM, lift, queries, dynOpts, bisectSteps, fromStatic)
    resolveOccSpan(camOrigin, samples, mid, occM, iB, occB, lift, queries, dynOpts, bisectSteps, fromStatic)
end

-- Per-sample route occlusion with frustum culling, hidden-beam narrowing,
-- distance-adaptive stride (stride 4 beyond 95m driving), bisected edge fractions, and dilated arc intervals.
function World.computeRouteOcclusion(view, route, state, pulse, cfg)
    clearOccBuffers()
    if cfg.occlusionMode == "off" or not view or not route or not route.samples then
        return occMapBuf
    end
    local queries = Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then
        return occMapBuf
    end

    local samples = route.samples
    local n = #samples
    if n < 2 then
        return occMapBuf
    end

    local isDriving = state.isDriving
    local isFlight = (route.isFlight == true)
    local prof = isDriving and cfg.driving or cfg.walking
    local flightZ = Config.flightZOffset(cfg)
    local zOff = isFlight and flightZ or (prof.groundOffset or (isDriving and 0.14 or 0.08))
    local lift = isFlight and flightZ or (zOff + 0.05)
    local stride = 2

    local maxFar = Config.maxFarFade(prof, isDriving)
    local minCheckS = isDriving and -3.5 or -2.0
    local maxCheckS = math_max(state.horizon or 0.0, maxFar) + 30.0
    if pulse and pulse.active then
        maxCheckS = math_max(maxCheckS, (pulse.reach or 0.0) + 5.0)
    elseif not Config.hasVisibleSteady(prof, isDriving) then
        -- Beam is hidden at rest: only check around the active callout/ring, or skip entirely.
        local m = state.activeManeuver
        if not m then
            return occMapBuf
        end
        local padBefore = isDriving and 26.0 or 8.0
        local padAfter = isDriving and 16.0 or 6.0
        local endS = (state.chainedManeuver and state.chainedManeuver.s) or m.s
        minCheckS = math_max(minCheckS, m.s - padBefore)
        maxCheckS = math_min(maxCheckS, endS + padAfter)
    end
    if isFlight and maxCheckS > 320.0 then
        maxCheckS = 320.0
    end

    local camOrigin = view.origin
    local dynOpts = nil
    if cfg.occlusionDynamic == true then
        local selfRad = isDriving and 3.25 or 0.85
        if state and state.playerPos then
            local fx = (state.forward2D and state.forward2D.x) or 0.0
            local fy = (state.forward2D and state.forward2D.y) or 0.0
            local fwdBias = isDriving and 0.35 or 0.0
            occSelfCenter.x = state.playerPos.x + fx * fwdBias
            occSelfCenter.y = state.playerPos.y + fy * fwdBias
            occSelfCenter.z = state.playerPos.z + (isDriving and 0.75 or 0.90)
            occDynOpts.selfCenter = occSelfCenter
            -- In 3rd-person driving the camera sits outside the vehicle hull, so allow Vehicle
            -- raycasts to occlude segments hidden behind V's own car; keep the sphere in 1st-person
            -- so the cockpit/windshield does not self-occlude.
            if isDriving then
                local cdx = camOrigin.x - occSelfCenter.x
                local cdy = camOrigin.y - occSelfCenter.y
                local cdz = camOrigin.z - occSelfCenter.z
                if (cdx * cdx + cdy * cdy + cdz * cdz) > 5.76 then -- > 2.4m
                    selfRad = 0.0
                end
            end
        else
            occDynOpts.selfCenter = nil
        end
        occDynOpts.maxDist = isDriving and 90.0 or 32.0
        occDynOpts.selfRadius = selfRad
        dynOpts = occDynOpts
    end

    local occFade = cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade
    local bisectSteps = (occFade < 0.10) and 4 or ((occFade < 0.25) and 3 or 2)
    local tanHalf = view.tanHalfFov or 0.84
    local aspect = view.aspect or 1.7777
    local limitXScale = tanHalf * aspect * 1.65
    local limitYScale = tanHalf * 1.55
    if not occFromVec then
        occFromVec = Vector4.new(camOrigin.x, camOrigin.y, camOrigin.z, 1.0)
    else
        setVec4(occFromVec, camOrigin.x, camOrigin.y, camOrigin.z)
    end
    local fromStatic = occFromVec

    local firstIdx = nil
    local lastIdx = nil
    local prevIdx = nil
    local prevOcc = nil

    local i = 1
    while i <= n do
        local s = samples[i]
        local step = (isDriving and s.s > 95.0) and 4 or stride
        if s.s >= minCheckS then
            if s.s > maxCheckS then break end
            if isSampleNearFrustum(view, s.x, s.y, s.z + lift, limitXScale, limitYScale) then
                if not firstIdx then firstIdx = i end
                lastIdx = i
                local occ = isOccludedXYZ(camOrigin, s.x, s.y, s.z + lift, queries, dynOpts, fromStatic)
                occMapBuf[i] = occ

                if prevIdx ~= nil then
                    resolveOccSpan(camOrigin, samples, prevIdx, prevOcc, i, occ, lift, queries, dynOpts, bisectSteps, fromStatic)
                end
                prevIdx = i
                prevOcc = occ
            else
                prevIdx = nil
                prevOcc = nil
            end
        end
        i = i + step
    end

    -- Cover final sample if stride stepped past n.
    if prevIdx ~= nil and prevIdx < n and samples[n].s <= maxCheckS then
        local sn = samples[n]
        if isSampleNearFrustum(view, sn.x, sn.y, sn.z + lift, limitXScale, limitYScale) then
            local lastOcc = isOccludedXYZ(camOrigin, sn.x, sn.y, sn.z + lift, queries, dynOpts, fromStatic)
            occMapBuf[n] = lastOcc
            lastIdx = n
            resolveOccSpan(camOrigin, samples, prevIdx, prevOcc, n, lastOcc, lift, queries, dynOpts, bisectSteps, fromStatic)
        end
    end

    if lastIdx and lastIdx > lastOccMaxIdx then
        lastOccMaxIdx = lastIdx
    end

    -- Occluded arc-length intervals dilated by occlusionMargin.
    local margin = math_max(0.0, cfg.occlusionMargin or 0.0)
    local mergedCount = 0
    if firstIdx and lastIdx and lastIdx > firstIdx then
        local ivCount = 0
        local openStart = nil
        if occMapBuf[firstIdx] == true then
            openStart = samples[firstIdx].s - margin - 1.0
        end
        for i = firstIdx, lastIdx - 1 do
            local o0 = occMapBuf[i] == true
            local o1 = occMapBuf[i + 1] == true
            if o0 ~= o1 then
                local t = occEdgesBuf[i] or 0.5
                local sEdge = samples[i].s + (samples[i + 1].s - samples[i].s) * t
                if not o0 and o1 then
                    openStart = sEdge
                elseif o0 and not o1 and openStart ~= nil then
                    ivCount = ivCount + 1
                    local pair = occIvPool[ivCount]
                    if not pair then
                        pair = { 0.0, 0.0 }
                        occIvPool[ivCount] = pair
                    end
                    pair[1] = openStart - margin
                    pair[2] = sEdge + margin
                    occIntervalsBuf[ivCount] = pair
                    openStart = nil
                end
            end
        end
        if openStart ~= nil then
            ivCount = ivCount + 1
            local pair = occIvPool[ivCount]
            if not pair then
                pair = { 0.0, 0.0 }
                occIvPool[ivCount] = pair
            end
            pair[1] = openStart - margin
            pair[2] = samples[lastIdx].s + margin + 1.0
            occIntervalsBuf[ivCount] = pair
        end

        if ivCount > 0 then
            mergedCount = 1
            occMergedBuf[1] = occIntervalsBuf[1]
            for k = 2, ivCount do
                local cur = occIntervalsBuf[k]
                local top = occMergedBuf[mergedCount]
                if cur[1] <= top[2] then
                    if cur[2] > top[2] then top[2] = cur[2] end
                else
                    mergedCount = mergedCount + 1
                    occMergedBuf[mergedCount] = cur
                end
            end
            for k = mergedCount + 1, #occMergedBuf do
                occMergedBuf[k] = nil
            end

            if margin > 0.005 then
                -- Re-project dilated intervals onto sample flags and sub-segment edges.
                for i = firstIdx, lastIdx do occEdgesBuf[i] = nil end
                local mIdx = 1
                for i = firstIdx, lastIdx do
                    local si = samples[i].s
                    while mIdx <= mergedCount and occMergedBuf[mIdx][2] < si do
                        mIdx = mIdx + 1
                    end
                    occMapBuf[i] = (mIdx <= mergedCount and si >= occMergedBuf[mIdx][1] and si <= occMergedBuf[mIdx][2])
                end

                mIdx = 1
                for i = firstIdx, lastIdx - 1 do
                    local o0 = occMapBuf[i] == true
                    local o1 = occMapBuf[i + 1] == true
                    if o0 ~= o1 then
                        local sa, sb = samples[i].s, samples[i + 1].s
                        local span = sb - sa
                        if span > 1e-4 then
                            while mIdx <= mergedCount and occMergedBuf[mIdx][2] < sa do
                                mIdx = mIdx + 1
                            end
                            local bnd = nil
                            if not o0 and o1 then
                                for k = mIdx, mergedCount do
                                    if occMergedBuf[k][1] >= sa - 1e-4 and occMergedBuf[k][1] <= sb + 1e-4 then
                                        bnd = occMergedBuf[k][1]
                                        break
                                    end
                                end
                            else
                                for k = mIdx, mergedCount do
                                    if occMergedBuf[k][2] >= sa - 1e-4 and occMergedBuf[k][2] <= sb + 1e-4 then
                                        bnd = occMergedBuf[k][2]
                                        break
                                    end
                                end
                            end
                            if bnd then
                                local t = (bnd - sa) / span
                                if t < 0.01 then t = 0.01 elseif t > 0.99 then t = 0.99 end
                                occEdgesBuf[i] = t
                            else
                                occEdgesBuf[i] = 0.5
                            end
                        end
                    end
                end
            end
        end
    end

    occMapBuf.edges = occEdgesBuf
    occMapBuf.intervals = mergedCount > 0 and occMergedBuf or nil

    return occMapBuf
end

function World.isPlayerIndoors(player)
    if not player then
        local okP, p = pcall(getPlayerSafe)
        player = okP and p or nil
    end
    if not IsDefined(player) then return false end
    local okIn, inArea = pcall(checkIndoorsInner, player)
    return okIn and inArea == true
end

-- Daylight factor in [0, 1] from the in-game clock, dampened indoors.
function World.getDaylightFactor(isDriving)
    local ok, hour = pcall(readGameHourInner)
    if not ok or type(hour) ~= "number" then
        return 0.0
    end

    -- 0.0 from 20:30-05:30, smoothstep dawn (05:30-09:30) and dusk (16:30-20:30), 1.0 midday.
    local factor = 0.0
    if hour >= 9.5 and hour <= 16.5 then
        factor = 1.0
    elseif hour > 5.5 and hour < 9.5 then
        local t = (hour - 5.5) / 4.0
        factor = t * t * (3.0 - 2.0 * t)
    elseif hour > 16.5 and hour < 20.5 then
        local t = (20.5 - hour) / 4.0
        factor = t * t * (3.0 - 2.0 * t)
    end

    if factor > 0.001 and World.isPlayerIndoors() then
        factor = isDriving and (factor * 0.25) or 0.0
    end
    return factor
end

local icChecked = false
local icInstalled = false
local icRadarStat = nil

function World.resetImmersiveCyberwareCache()
    icChecked = false
    icInstalled = false
    icRadarStat = nil
end

local function callGetRadarRecord()
    return TweakDB:GetRecord("BaseStats.RadarEquipped")
end

local function callResolveRadarStat(rec)
    if rec.StatType then
        local st = rec:StatType()
        if st ~= nil then return st end
    end
    if gamedataStatType and gamedataStatType.RadarEquipped ~= nil then
        return gamedataStatType.RadarEquipped
    end
    if Enum and Enum.new then
        return Enum.new("gamedataStatType", "RadarEquipped")
    end
    return nil
end

local function callIsReplacer(player)
    return player.IsReplacer and player:IsReplacer() or false
end

local function callReadIcRadarSetting()
    local ic = NewObject("ImmersiveCyberware.Settings.ICSettings")
    if ic and type(ic.radar) == "boolean" then
        return ic.radar
    end
    return true
end

local function callGetPlayerStat(player, statEnum)
    local stats = Game.GetStatsSystem()
    if not IsDefined(stats) then return nil end
    return stats:GetStatValue(player:GetEntityID(), statEnum)
end

-- Detects Immersive Cyberware via its TweakXL BaseStats.RadarEquipped record.
function World.isImmersiveCyberwareInstalled()
    if icChecked then return icInstalled end
    if not TweakDB or not TweakDB.GetRecord then return false end

    local okRec, rec = pcall(callGetRadarRecord)
    if not okRec then return false end

    icChecked = true
    if rec == nil then
        icInstalled = false
        return false
    end

    local okStat, statEnum = pcall(callResolveRadarStat, rec)
    if okStat and statEnum ~= nil then
        icInstalled = true
        icRadarStat = statEnum
    else
        icInstalled = false
    end
    return icInstalled
end

-- Returns true when navigation is allowed under Immersive Cyberware's Radar lens rule:
-- mod absent, IC's Radar toggle off, replacer sequence (e.g. Johnny), or RadarEquipped > 0.
function World.hasRadarLens(player)
    if not World.isImmersiveCyberwareInstalled() or icRadarStat == nil then
        return true
    end
    if not player then
        local okP, p = pcall(getPlayerSafe)
        player = okP and p or nil
    end
    if not IsDefined(player) then return true end

    local okRep, isRep = pcall(callIsReplacer, player)
    if okRep and isRep == true then
        return true
    end

    if NewObject then
        local okCfg, radarReq = pcall(callReadIcRadarSetting)
        if okCfg and radarReq == false then
            return true
        end
    end

    local okVal, val = pcall(callGetPlayerStat, player, icRadarStat)
    if not okVal or type(val) ~= "number" then
        return true
    end
    return val > 0.0
end

return World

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
local occFilterStatic = nil
local occFilterTerrain = nil
local occFilterGround = nil
local occFilterStaticAll = nil
local occFilterVehOnly = nil
local occFilterVehDyn = nil
local occFilterStaticVeh = nil
local occFilterAll = nil

local function setVec4(v, x, y, z)
    v.x = x
    v.y = y
    v.z = z
    return v
end

-- Static pcall wrappers (avoids per-call FNEW closure allocations and LuaJIT trace aborts).
local function callSyncRaycast(queries, from, to, group, staticOnly, dynamicOnly)
    return queries:SyncRaycastByCollisionGroup(from, to, group, staticOnly == true, dynamicOnly == true)
end

local function callSyncRaycastFilter(queries, from, to, filter, staticOnly, dynamicOnly)
    return queries:SyncRaycastByQueryFilter(from, to, filter, staticOnly == true, dynamicOnly == true)
end

local function buildOccFiltersInner()
    local fS = QueryFilter.AddGroup("Static")
    local fV = QueryFilter.AddGroup("Vehicle")
    local fD = QueryFilter.AddGroup("Dynamic")
    if not fS or not fV or not fD then return nil end
    local fT = QueryFilter.AddGroup("Terrain")
    local fDest = QueryFilter.AddGroup("Destructible")

    local fGround = QueryFilter.ZERO()
    fGround.mask1 = fS.mask1 + (fT and fT.mask1 or 0)
    fGround.mask2 = fS.mask2 + (fT and fT.mask2 or 0)

    local fStatAll = QueryFilter.ZERO()
    fStatAll.mask1 = fGround.mask1 + (fDest and fDest.mask1 or 0)
    fStatAll.mask2 = fGround.mask2 + (fDest and fDest.mask2 or 0)

    local fVD = QueryFilter.ZERO()
    fVD.mask1 = fV.mask1 + fD.mask1 + (fDest and fDest.mask1 or 0)
    fVD.mask2 = fV.mask2 + fD.mask2 + (fDest and fDest.mask2 or 0)

    local fStatVeh = QueryFilter.ZERO()
    fStatVeh.mask1 = fGround.mask1 + fV.mask1
    fStatVeh.mask2 = fGround.mask2 + fV.mask2

    local fAll = QueryFilter.ZERO()
    fAll.mask1 = fGround.mask1 + fVD.mask1
    fAll.mask2 = fGround.mask2 + fVD.mask2
    return fS, fT, fGround, fStatAll, fV, fVD, fStatVeh, fAll
end

-- Lazily caches combined physicsQueryFilter bitmasks so occlusion collapses 3-5 groups into 1-2 PhysX rays.
local function ensureOccFilters(queries)
    if not queries or not queries.SyncRaycastByQueryFilter then
        return false
    end
    if occFilterAll ~= nil then
        return true
    end
    if not QueryFilter or not QueryFilter.AddGroup or not QueryFilter.ZERO then
        return false
    end
    local ok, fS, fT, fGround, fStatAll, fV, fVD, fStatVeh, fAll = pcall(buildOccFiltersInner)
    if ok and fS and fGround and fStatAll and fV and fVD and fStatVeh and fAll then
        occFilterStatic = fS
        occFilterTerrain = fT
        occFilterGround = fGround
        occFilterStaticAll = fStatAll
        occFilterVehOnly = fV
        occFilterVehDyn = fVD
        occFilterStaticVeh = fStatVeh
        occFilterAll = fAll
        return true
    end
    return false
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

-- Short-TTL caches for engine singletons and display geometry (wiped on session transitions).
local cachedCamSys = nil
local cachedCamSysAge = 99.0
local cachedSpatialQueries = nil
local cachedSpatialAge = 99.0
local cachedStatsSys = nil
local cachedStatsAge = 99.0
local cachedIcRadarReq = nil -- nil=uncached, boolean=cached ICSettings.radar
local cachedIcRadarAge = 99.0
local IC_RADAR_SETTING_TTL = 10.0
local cachedResW, cachedResH, cachedAspect = 0, 0, 0.0
local cachedResAge = 99.0
local cachedFov = -1.0
local cachedTanHalfFov = 0.83909963
local quatBasisVerified = nil -- nil=untested, true=matches GetActiveCamera*, false=fallback

function World.resetSessionCaches()
    cachedCamSys = nil
    cachedCamSysAge = 99.0
    cachedSpatialQueries = nil
    cachedSpatialAge = 99.0
    cachedStatsSys = nil
    cachedStatsAge = 99.0
    cachedIcRadarReq = nil
    cachedIcRadarAge = 99.0
    cachedResAge = 99.0
    quatBasisVerified = nil
end

function World.invalidateDisplayCache()
    cachedResAge = 99.0
end

function World.invalidateImmersiveCyberwareSetting()
    cachedIcRadarReq = nil
    cachedIcRadarAge = 99.0
end

function World.tickCaches(dt)
    if not dt or dt <= 0.0 then return end
    cachedCamSysAge = cachedCamSysAge + dt
    cachedSpatialAge = cachedSpatialAge + dt
    cachedStatsAge = cachedStatsAge + dt
    cachedIcRadarAge = cachedIcRadarAge + dt
    cachedResAge = cachedResAge + dt
end

local function getCameraSystemCached()
    if cachedCamSys == nil or cachedCamSysAge >= 0.50 then
        local cs = Game.GetCameraSystem()
        if not IsDefined(cs) then
            cachedCamSys = nil
            return nil
        end
        cachedCamSys = cs
        cachedCamSysAge = 0.0
    end
    return cachedCamSys
end

local function getSpatialQueriesCached()
    if cachedSpatialQueries == nil or cachedSpatialAge >= 0.50 then
        local q = Game.GetSpatialQueriesSystem()
        if not IsDefined(q) then
            cachedSpatialQueries = nil
            return nil
        end
        cachedSpatialQueries = q
        cachedSpatialAge = 0.0
    end
    return cachedSpatialQueries
end

-- REDengine Quaternion::AxisX/Y/Z basis extraction (Right=+X, Forward=+Y, Up=+Z).
local function extractQuatBasis(q)
    if q == nil then return nil end
    local qi, qj, qk, qr = q.i, q.j, q.k, q.r
    if qi == nil or qj == nil or qk == nil or qr == nil then return nil end
    local mag2 = qi * qi + qj * qj + qk * qk + qr * qr
    if mag2 <= 1e-6 then return nil end
    if math_abs(mag2 - 1.0) > 1e-4 then
        local inv = 1.0 / math_sqrt(mag2)
        qi, qj, qk, qr = qi * inv, qj * inv, qk * inv, qr * inv
    end
    local twoI, twoJ, twoK = qi + qi, qj + qj, qk + qk
    local ii, jj, kk = qi * twoI, qj * twoJ, qk * twoK
    local ij, ik, jk = qi * twoJ, qi * twoK, qj * twoK
    local ri, rj, rk = qr * twoI, qr * twoJ, qr * twoK
    return 1.0 - (jj + kk), ij + rk, ik - rj,
           ij - rk, 1.0 - (ii + kk), jk + ri,
           ik + rj, jk - ri, 1.0 - (ii + jj)
end

local function captureViewInner(out)
    local cs = getCameraSystemCached()
    if not cs then return nil end
    if not camTransform then camTransform = Transform.new() end
    if not cs:GetActiveCameraWorldTransform(camTransform) then
        cachedCamSys = nil
        return nil
    end

    if cachedResW <= 0 or cachedResH <= 0 or cachedResAge >= 1.0 then
        local w, h = GetDisplayResolution()
        if not w or w <= 0 or not h or h <= 0 then return nil end
        local aspect = cs:GetAspectRatio()
        if not aspect or aspect <= 0 then aspect = w / h end
        cachedResW, cachedResH, cachedAspect = w, h, aspect
        cachedResAge = 0.0
    end
    local w, h, aspect = cachedResW, cachedResH, cachedAspect

    local fov = cs:GetActiveCameraFOV()
    if not fov or fov <= 1 then return nil end
    if fov ~= cachedFov then
        cachedFov = fov
        cachedTanHalfFov = math_tan(math_rad(fov) * 0.5)
    end
    local tanHalfFov = cachedTanHalfFov

    local pos = nil
    local rx, ry, rz, fx, fy, fz, ux, uy, uz
    if quatBasisVerified == true then
        pos = camTransform.position
        rx, ry, rz, fx, fy, fz, ux, uy, uz = extractQuatBasis(camTransform.orientation)
    elseif quatBasisVerified == nil then
        rx, ry, rz, fx, fy, fz, ux, uy, uz = extractQuatBasis(camTransform.orientation)
        if rx ~= nil then
            -- Self-verify Transform.position and orientation basis once per session against engine getters.
            local posRef = camTransform:GetPosition()
            local posField = camTransform.position
            local rRef = cs:GetActiveCameraRight()
            local uRef = cs:GetActiveCameraUp()
            local fRef = cs:GetActiveCameraForward()
            local posOk = (posField ~= nil and posRef ~= nil)
                and (math_abs(posField.x - posRef.x) < 1e-3)
                and (math_abs(posField.y - posRef.y) < 1e-3)
                and (math_abs(posField.z - posRef.z) < 1e-3)
            local dotR = rx * rRef.x + ry * rRef.y + rz * rRef.z
            local dotF = fx * fRef.x + fy * fRef.y + fz * fRef.z
            local dotU = ux * uRef.x + uy * uRef.y + uz * uRef.z
            if posOk and dotR > 0.999 and dotF > 0.999 and dotU > 0.999 then
                quatBasisVerified = true
                pos = posField
            else
                quatBasisVerified = false
                pos = posRef
                rx, ry, rz = rRef.x, rRef.y, rRef.z
                ux, uy, uz = uRef.x, uRef.y, uRef.z
                fx, fy, fz = fRef.x, fRef.y, fRef.z
            end
        end
    end
    if pos == nil then
        pos = camTransform:GetPosition()
    end
    if rx == nil then
        local r = cs:GetActiveCameraRight()
        local u = cs:GetActiveCameraUp()
        local f = cs:GetActiveCameraForward()
        rx, ry, rz = r.x, r.y, r.z
        ux, uy, uz = u.x, u.y, u.z
        fx, fy, fz = f.x, f.y, f.z
    end

    if out then
        setV3(out.origin, pos)
        out.right.x, out.right.y, out.right.z = rx, ry, rz
        out.up.x, out.up.y, out.up.z = ux, uy, uz
        out.forward.x, out.forward.y, out.forward.z = fx, fy, fz
        out.fov = fov
        out.aspect = aspect
        out.tanHalfFov = tanHalfFov
        out.w = w
        out.h = h
        return out
    end

    return {
        origin = { x = pos.x, y = pos.y, z = pos.z },
        right = { x = rx, y = ry, z = rz },
        up = { x = ux, y = uy, z = uz },
        forward = { x = fx, y = fy, z = fz },
        fov = fov,
        aspect = aspect,
        tanHalfFov = tanHalfFov,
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
    if ok then return view end
    if cachedCamSys ~= nil then
        cachedCamSys = nil
        cachedCamSysAge = 99.0
        local ok2, view2 = pcall(captureViewInner, out)
        if ok2 then return view2 end
    end
    return nil
end

local function camForwardInner()
    local cs = getCameraSystemCached()
    if not cs then return nil end
    return cs:GetActiveCameraForward()
end

function World.getCameraForward()
    local ok, f = pcall(camForwardInner)
    if ok then return f end
    if cachedCamSys ~= nil then
        cachedCamSys = nil
        cachedCamSysAge = 99.0
        local ok2, f2 = pcall(camForwardInner)
        if ok2 then return f2 end
    end
    return nil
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
    local onScreen = math_max(math_abs(nx), math_abs(ny)) <= 1.25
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

-- Downward ground raycast (Static first, optional Terrain fallback on open-air miss).
-- Returns (hitZ, startedInside, obstacleHit, fromTerrain) where obstacleHit is true only
-- for startedInside or steep wall/pole normals (not benign lower floors below maxDrop).
local occInBisect = false
local occInNear = false

local function readTraceNormal3(trace)
    local n = trace and trace.normal
    if n then return n.x, n.y, n.z end
    return 0.0, 0.0, 1.0
end

local function castDownwardGround(x, y, fromZ, toZ, minNormalZ, queries, allowTerrain)
    if not rayFromVec then
        rayFromVec = Vector4.new(x, y, fromZ, 1.0)
        rayToVec = Vector4.new(x, y, toZ, 1.0)
    else
        setVec4(rayFromVec, x, y, fromZ)
        setVec4(rayToVec, x, y, toZ)
    end
    local dev = Perf.dev
    if Perf.enabled then Perf.curRayGround = Perf.curRayGround + 1 end
    local ok, hit, trace
    local fromTerrain = false
    if ensureOccFilters(queries) then
        if dev then dev.prof.rayGroundBegin() end
        ok, hit, trace = pcall(callSyncRaycastFilter, queries, rayFromVec, rayToVec, occFilterStatic, true, false)
        local staticHit = (ok and hit and trace and trace.position) ~= nil and (ok and hit and trace and trace.position) ~= false
        if dev then dev.prof.rayGroundEnd(false, staticHit, false) end
        if not (ok and hit and trace and trace.position) and (allowTerrain ~= false) and occFilterTerrain ~= nil then
            if Perf.enabled then Perf.curRayGround = Perf.curRayGround + 1 end
            if dev then dev.prof.rayGroundBegin() end
            ok, hit, trace = pcall(callSyncRaycastFilter, queries, rayFromVec, rayToVec, occFilterTerrain, true, false)
            local terrHit = (ok and hit and trace and trace.position) ~= nil and (ok and hit and trace and trace.position) ~= false
            if dev then dev.prof.rayGroundEnd(true, terrHit, false) end
            if ok and hit and trace and trace.position then
                fromTerrain = true
            end
        end
    else
        if dev then dev.prof.rayGroundBegin() end
        ok, hit, trace = pcall(callSyncRaycast, queries, rayFromVec, rayToVec, "Static", true, false)
        if dev then dev.prof.rayGroundEnd(false, (ok and hit and trace and trace.position) and true or false, false) end
    end
    if not (ok and hit and trace and trace.position) then
        if dev and dev.shouldCaptureGroundRays() then
            dev.recordGroundRay(x, y, fromZ, toZ, toZ, false, false, false, 0, 0, 1)
        end
        return nil, false, false, false
    end
    local hz = trace.position.z
    if not hz or hz ~= hz then
        return nil, false, false, false
    end
    -- Immediate hit at origin means fromZ started inside solid geometry.
    if hz >= (fromZ - 0.05) then
        if dev and dev.shouldCaptureGroundRays() then
            dev.recordGroundRay(x, y, fromZ, toZ, hz, false, true, fromTerrain, 0, 0, 1)
        end
        return nil, true, true, fromTerrain
    end
    -- Reject steep walls, railings, and poles.
    local okN, nz = pcall(readTraceNormalZ, trace)
    if okN and type(nz) == "number" and nz == nz and nz < minNormalZ then
        if dev and dev.shouldCaptureGroundRays() then
            local okN3, nx3, ny3, nz3 = pcall(readTraceNormal3, trace)
            dev.recordGroundRay(x, y, fromZ, toZ, hz, false, true, fromTerrain, okN3 and nx3 or 0, okN3 and ny3 or 0, okN3 and nz3 or nz)
        end
        return nil, false, true, fromTerrain
    end
    if dev and dev.shouldCaptureGroundRays() then
        local okN3, nx3, ny3, nz3 = pcall(readTraceNormal3, trace)
        dev.recordGroundRay(x, y, fromZ, toZ, hz, true, false, fromTerrain, okN3 and nx3 or 0, okN3 and ny3 or 0, okN3 and nz3 or 1)
    end
    return hz, false, false, fromTerrain
end

-- Two-stage neighbor-chained ground snap; returns (snappedZ, didHit, blocked, fromTerrain).
-- Driving chains continuously from anchorZ without a rawZ drift cliff (decimated highway chords
-- can sit 6-10m off arched decks or sunken tunnel floors), with a bounded deck re-entry window
-- when refZ sits 0.30..1.85m above seedZ (safely below >=3.0m tunnel ceilings/overpasses).
-- Walking keeps a rawZ drift leash and caps Stage B at rise so paths do not climb walls or boxes.
function World.snapGroundPoint(x, y, refZ, anchorZ, maxRise, maxDrop, queries, maxDrift, skipTerrain)
    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then
        return refZ, false, false, false
    end

    local rise = maxRise or 1.25
    local drop = maxDrop or 1.80
    local driftLimit = maxDrift or 3.2
    local isWalking = (driftLimit <= 2.0)
    local allowTerrain = (skipTerrain ~= true)
    -- Walking keeps chaining across coarse stair/landing GPS chords up to a full story (3.8m)
    -- instead of dropping anchorZ into mid-air at refZ; recovery below still switches floors if
    -- a real walkable surface exists near refZ.
    local anchorBreak = isWalking and math_max(driftLimit, 3.8) or driftLimit
    local hasAnchor = (anchorZ ~= nil) and ((not isWalking) or (math_abs(anchorZ - refZ) <= anchorBreak))
    local seedZ = hasAnchor and anchorZ or refZ

    local baseFromA = seedZ + ((not isWalking and hasAnchor) and 1.15 or 1.35)
    local fromA = baseFromA
    local maxUp = seedZ + rise
    if (not isWalking) and hasAnchor and refZ > (seedZ + 0.30) and refZ <= (seedZ + 1.85) then
        local reentryFrom = math_min(seedZ + 2.10, refZ + 0.60)
        if reentryFrom > fromA then fromA = reentryFrom end
        local reentryUp = math_min(seedZ + 1.85, refZ + 0.40)
        if reentryUp > maxUp then maxUp = reentryUp end
    end
    local toA = seedZ - math_max(2.6, drop + 0.6)
    local hzA, insideA, obstacleA, terrainA = castDownwardGround(x, y, fromA, toA, 0.50, queries, allowTerrain)
    if fromA > baseFromA and not (hzA and hzA <= maxUp and hzA >= (seedZ - drop))
        and (insideA or obstacleA or (hzA ~= nil and hzA > maxUp)) then
        -- Raised deck re-entry probe hit a low overhang (e.g. 1.86..2.09m lip/beam) above maxUp;
        -- retry from normal baseFromA so the actual road surface underneath still snaps cleanly.
        hzA, insideA, obstacleA, terrainA = castDownwardGround(x, y, baseFromA, toA, 0.50, queries, allowTerrain)
        maxUp = seedZ + rise
    end
    if hzA and hzA <= maxUp and hzA >= (seedZ - drop) then
        if isWalking and hasAnchor then
            local errA = math_abs(hzA - refZ)
            local recoverThresh = math_min(driftLimit * 0.65, 1.15)
            if errA > recoverThresh then
                local hzRef, _, _, terrainRef = castDownwardGround(x, y, refZ + 1.15, refZ - 1.40, 0.55, queries, allowTerrain)
                local refReachable = hzRef and hzRef >= (seedZ - drop) and hzRef <= maxUp
                if hzRef and refReachable and (math_abs(hzRef - refZ) + 0.45) < errA then
                    return hzRef, true, false, terrainRef
                end
            end
        end
        return hzA, true, false, terrainA
    end

    -- Stage B: hill-crest recovery when seedZ was buried >1.35m underground (insideA == true).
    -- Do not cast high into overhead bridge/overpass decks when Stage A missed in open air.
    local blockedB = false
    if (not hzA) and insideA then
        local upSpan = isWalking and math_max(1.8, rise + 0.6) or (hasAnchor and math_max(2.4, rise + 0.6) or 3.6)
        local hzB, _, obstacleB, terrainB = castDownwardGround(x, y, seedZ + upSpan, seedZ - 0.5, 0.58, queries, allowTerrain)
        local maxAllowed = isWalking and (seedZ + rise) or (hasAnchor and maxUp or (refZ + 3.2))
        if hzB and hzB <= maxAllowed and hzB >= (seedZ - drop) then
            return hzB, true, false, terrainB
        end
        blockedB = obstacleB or (hzB ~= nil and hzB > maxAllowed)
    end

    -- If walking missed around a drifted anchor (> driftLimit from refZ), probe refZ before giving up
    -- so a genuine multi-story step still snaps when an actual floor exists at refZ.
    if isWalking and hasAnchor and math_abs(anchorZ - refZ) > driftLimit then
        local hzFallback, _, _, terrainFallback = castDownwardGround(x, y, refZ + 1.15, refZ - 1.40, 0.55, queries, allowTerrain)
        if hzFallback and hzFallback <= (refZ + rise) and hzFallback >= (refZ - drop) then
            return hzFallback, true, false, terrainFallback
        end
    end

    local blockedA = obstacleA or (hzA ~= nil and hzA > maxUp)
    return refZ, false, (blockedA or blockedB), false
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

local function preallocNilArray(n)
    local t = {}
    for i = 1, n do t[i] = false end
    for i = 1, n do t[i] = nil end
    return t
end

local function isOccludedXYZ(camOrigin, tx, ty, tz, queries, dynOpts, fromStaticCached, useQF)
    local cx, cy, cz = camOrigin.x, camOrigin.y, camOrigin.z
    local dist, endDist
    do
        local dx = tx - cx
        local dy = ty - cy
        local dz = tz - cz
        local dist2 = dx * dx + dy * dy + dz * dz
        if dist2 < 0.4225 then return false end -- 0.65^2
        dist = math_sqrt(dist2)
        local pullback = math_min(0.20, dist * 0.14)
        endDist = dist - pullback
        local stopFrac = endDist / dist
        local toX, toY, toZ = cx + dx * stopFrac, cy + dy * stopFrac, cz + dz * stopFrac
        if not rayToVec then
            rayToVec = Vector4.new(toX, toY, toZ, 1.0)
        else
            setVec4(rayToVec, toX, toY, toZ)
        end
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

    local dev = Perf.dev
    local capOcc = dev and dev.shouldCaptureOccRays()
    if dynOpts and dynOpts.enabled and dist <= dynOpts.maxDist then
        local tStart
        do
            local invD = 1.0 / dist
            tStart = computeSelfClearT(camOrigin, (tx - cx) * invD, (ty - cy) * invD, (tz - cz) * invD, dynOpts.selfCenter, dynOpts.selfRadius)
        end
        local includeProps = (dynOpts.includeProps == true)
        if useQF and tStart <= 0.01 then
            -- No self-exclusion offset needed (e.g. 3rd-person driving): test static + vehicles (+ props) in 1 ray.
            if Perf.enabled then Perf.curRayOccS = Perf.curRayOccS + 1 end
            local fCombined = includeProps and occFilterAll or occFilterStaticVeh
            if dev then dev.prof.rayOccBegin() end
            local okA, hitA, trA = pcall(callSyncRaycastFilter, queries, fromStatic, rayToVec, fCombined, false, false)
            local isHitA = (okA and hitA == true)
            if dev then
                dev.prof.rayOccEnd("combined", isHitA, occInBisect, occInNear)
                if capOcc then
                    local tp = isHitA and trA and trA.position or nil
                    dev.recordOccRay(cx, cy, cz, rayToVec.x, rayToVec.y, rayToVec.z, isHitA, "combined", occInBisect, occInNear, tp and tp.x, tp and tp.y, tp and tp.z)
                end
            end
            return isHitA
        end

        if Perf.enabled then Perf.curRayOccS = Perf.curRayOccS + 1 end
        local okS, hitS, trS
        if dev then dev.prof.rayOccBegin() end
        if useQF then
            local fStatic = includeProps and occFilterStaticAll or occFilterGround
            okS, hitS, trS = pcall(callSyncRaycastFilter, queries, fromStatic, rayToVec, fStatic, true, false)
        else
            okS, hitS, trS = pcall(callSyncRaycast, queries, fromStatic, rayToVec, "Static", true, false)
        end
        local isHitS = (okS and hitS == true)
        if dev then
            dev.prof.rayOccEnd("static", isHitS, occInBisect, occInNear)
            if capOcc then
                local tp = isHitS and trS and trS.position or nil
                dev.recordOccRay(cx, cy, cz, rayToVec.x, rayToVec.y, rayToVec.z, isHitS, "static", occInBisect, occInNear, tp and tp.x, tp and tp.y, tp and tp.z)
            end
        end
        if isHitS then
            return true
        end

        if tStart < (endDist - 0.15) then
            local fromDyn
            local dfx, dfy, dfz = cx, cy, cz
            if tStart > 0.01 then
                local sc = tStart / dist
                dfx, dfy, dfz = cx + (tx - cx) * sc, cy + (ty - cy) * sc, cz + (tz - cz) * sc
                if not rayDynFromVec then
                    rayDynFromVec = Vector4.new(dfx, dfy, dfz, 1.0)
                else
                    setVec4(rayDynFromVec, dfx, dfy, dfz)
                end
                fromDyn = rayDynFromVec
            else
                fromDyn = fromStatic
            end
            if useQF then
                -- Self-exclusion active (1st-person / walking): test Vehicle (+ Dynamic|Destructible) in 1 dynamicOnly ray.
                if Perf.enabled then Perf.curRayOccV = Perf.curRayOccV + 1 end
                local fDyn = includeProps and occFilterVehDyn or occFilterVehOnly
                if dev then dev.prof.rayOccBegin() end
                local okVD, hitVD, trVD = pcall(callSyncRaycastFilter, queries, fromDyn, rayToVec, fDyn, false, true)
                local isHitVD = (okVD and hitVD == true)
                if dev then
                    dev.prof.rayOccEnd("vehicle", isHitVD, occInBisect, occInNear)
                    if capOcc then
                        local tp = isHitVD and trVD and trVD.position or nil
                        dev.recordOccRay(dfx, dfy, dfz, rayToVec.x, rayToVec.y, rayToVec.z, isHitVD, "vehicle", occInBisect, occInNear, tp and tp.x, tp and tp.y, tp and tp.z)
                    end
                end
                if isHitVD then
                    return true
                end
            else
                if Perf.enabled then Perf.curRayOccV = Perf.curRayOccV + 1 end
                if dev then dev.prof.rayOccBegin() end
                local okV, hitV, trV = pcall(callSyncRaycast, queries, fromDyn, rayToVec, "Vehicle", false, true)
                local isHitV = (okV and hitV == true)
                if dev then
                    dev.prof.rayOccEnd("vehicle", isHitV, occInBisect, occInNear)
                    if capOcc then
                        local tp = isHitV and trV and trV.position or nil
                        dev.recordOccRay(dfx, dfy, dfz, rayToVec.x, rayToVec.y, rayToVec.z, isHitV, "vehicle", occInBisect, occInNear, tp and tp.x, tp and tp.y, tp and tp.z)
                    end
                end
                if isHitV then
                    return true
                end
                if includeProps then
                    if Perf.enabled then Perf.curRayOccD = Perf.curRayOccD + 1 end
                    if dev then dev.prof.rayOccBegin() end
                    local okD, hitD, trD = pcall(callSyncRaycast, queries, fromDyn, rayToVec, "Dynamic", false, true)
                    local isHitD = (okD and hitD == true)
                    if dev then
                        dev.prof.rayOccEnd("dynamic", isHitD, occInBisect, occInNear)
                        if capOcc then
                            local tp = isHitD and trD and trD.position or nil
                            dev.recordOccRay(dfx, dfy, dfz, rayToVec.x, rayToVec.y, rayToVec.z, isHitD, "dynamic", occInBisect, occInNear, tp and tp.x, tp and tp.y, tp and tp.z)
                        end
                    end
                    if isHitD then
                        return true
                    end
                end
            end
        end
        return false
    end

    if Perf.enabled then Perf.curRayOccS = Perf.curRayOccS + 1 end
    local okS, hitS, trS
    if dev then dev.prof.rayOccBegin() end
    if useQF then
        okS, hitS, trS = pcall(callSyncRaycastFilter, queries, fromStatic, rayToVec, occFilterGround, true, false)
    else
        okS, hitS, trS = pcall(callSyncRaycast, queries, fromStatic, rayToVec, "Static", true, false)
    end
    local isHitS = (okS and hitS == true)
    if dev then
        dev.prof.rayOccEnd("static", isHitS, occInBisect, occInNear)
        if capOcc then
            local tp = isHitS and trS and trS.position or nil
            dev.recordOccRay(cx, cy, cz, rayToVec.x, rayToVec.y, rayToVec.z, isHitS, "static", occInBisect, occInNear, tp and tp.x, tp and tp.y, tp and tp.z)
        end
    end
    return isHitS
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
    if Perf.dev then Perf.dev.prof.countLosRay() end
    local ok, hit
    if ensureOccFilters(queries) then
        ok, hit = pcall(callSyncRaycastFilter, queries, rayFromVec, rayToVec, occFilterGround, true, false)
    else
        ok, hit = pcall(callSyncRaycast, queries, rayFromVec, rayToVec, "Static", true, false)
    end
    return not (ok and hit == true)
end

-- Reused occlusion scratch buffers (pre-sized array parts avoid NEWREF/HSTORE growth traps).
local NEAR_OCC_S = 12.0
local NEAR_OCC_S_FLIGHT = 18.0
local occLastWas3pp = true
local occMapBuf = preallocNilArray(512)
local occEdgesBuf = preallocNilArray(512)
local occSubA = preallocNilArray(512)
local occSubB = preallocNilArray(512)
local occIntervalsBuf = preallocNilArray(64)
local occMergedBuf = preallocNilArray(64)
local occIvPool = {}
local occFarArcPool = {}
local occFarArcCount = 0
local occFarRoute = nil
local occSelfCenter = { x = 0.0, y = 0.0, z = 0.0 }
local occDynOpts = { enabled = true, includeProps = true, maxDist = 90.0, selfCenter = occSelfCenter, selfRadius = 3.25 }
local lastOccMaxIdx = 0

local function resolveOccTargets(cfg)
    local t = cfg and cfg.occlusionTargets
    if t == "static" or t == "vehicles" then return t end
    return "all"
end

local function clearOccBuffers()
    for i = 1, lastOccMaxIdx do
        occMapBuf[i] = nil
        occEdgesBuf[i] = nil
        occSubA[i] = nil
        occSubB[i] = nil
    end
    lastOccMaxIdx = 0
    occMapBuf.edges = occEdgesBuf
    occMapBuf.intervals = nil
end

local function prepareOccDynOpts(camOrigin, state, cfg, maxCheckS)
    local targets = resolveOccTargets(cfg)
    if targets == "static" then return nil end
    occDynOpts.includeProps = (targets == "all")
    local isDriving = state.isDriving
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
    -- Cover the full visible occlusion span (+15m for 3rd-person camera offset) so a mid-distance
    -- car's road shadow never cuts off at 90m and lets the beam reappear behind its roof.
    local baseMax = isDriving and 90.0 or 32.0
    occDynOpts.maxDist = (maxCheckS and maxCheckS > 0.0) and math_max(baseMax, maxCheckS + 15.0) or baseMax
    occDynOpts.selfRadius = selfRad
    return occDynOpts
end

local function pushOccInterval(ivCount, a, b)
    ivCount = ivCount + 1
    local pair = occIvPool[ivCount]
    if not pair then
        pair = { 0.0, 0.0 }
        occIvPool[ivCount] = pair
    end
    pair[1] = a
    pair[2] = b
    occIntervalsBuf[ivCount] = pair
    return ivCount
end

local function mergeOccIntervals(ivCount)
    if ivCount <= 0 then
        for k = 1, #occMergedBuf do occMergedBuf[k] = nil end
        return 0
    end
    local mergedCount = 1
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
    return mergedCount
end

local function probeMidpointCarHull(camOrigin, samples, idxA, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
    local a, b = samples[idxA], samples[idxA + 1]
    if not a or not b then return end
    local ax, ay, az = a.x, a.y, a.z + lift
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local hitT = nil
    if isOccludedXYZ(camOrigin, ax + dx * 0.5, ay + dy * 0.5, az + dz * 0.5, queries, dynOpts, fromStatic, useQF) then
        hitT = 0.5
    elseif a.s >= -2.0 and b.s <= 14.0 then
        -- Narrow motorcycle silhouettes can sit inside a 1.75m half-span; probe quarters near the vehicle.
        if isOccludedXYZ(camOrigin, ax + dx * 0.25, ay + dy * 0.25, az + dz * 0.25, queries, dynOpts, fromStatic, useQF) then
            hitT = 0.25
        elseif isOccludedXYZ(camOrigin, ax + dx * 0.75, ay + dy * 0.75, az + dz * 0.75, queries, dynOpts, fromStatic, useQF) then
            hitT = 0.75
        end
    end
    if not hitT then return end
    local loIn, hiIn = 0.0, hitT
    local loOut, hiOut = hitT, 1.0
    for _ = 1, bisectSteps do
        local mIn = (loIn + hiIn) * 0.5
        if isOccludedXYZ(camOrigin, ax + dx * mIn, ay + dy * mIn, az + dz * mIn, queries, dynOpts, fromStatic, useQF) then
            hiIn = mIn
        else
            loIn = mIn
        end
        local mOut = (loOut + hiOut) * 0.5
        if isOccludedXYZ(camOrigin, ax + dx * mOut, ay + dy * mOut, az + dz * mOut, queries, dynOpts, fromStatic, useQF) then
            loOut = mOut
        else
            hiOut = mOut
        end
    end
    local span = b.s - a.s
    occSubA[idxA] = a.s + span * ((loIn + hiIn) * 0.5)
    occSubB[idxA] = a.s + span * ((loOut + hiOut) * 0.5)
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

local function refineOccEdge(viewOrigin, samples, idxA, occA, lift, queries, dynOpts, steps, fromStatic, useQF)
    local a, b = samples[idxA], samples[idxA + 1]
    if not a or not b then return end
    local ax, ay, az = a.x, a.y, a.z + lift
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local lo, hi = 0.0, 1.0
    occInBisect = true
    for _ = 1, steps do
        local mid = (lo + hi) * 0.5
        local occMid = isOccludedXYZ(viewOrigin, ax + dx * mid, ay + dy * mid, az + dz * mid, queries, dynOpts, fromStatic, useQF)
        if occMid == occA then
            lo = mid
        else
            hi = mid
        end
    end
    occInBisect = false
    occEdgesBuf[idxA] = (lo + hi) * 0.5
end

local function resolveOccSpan(camOrigin, samples, iA, occA, iB, occB, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
    if occA == occB then
        for k = iA + 1, iB - 1 do
            occMapBuf[k] = occA
        end
        return
    end
    if (iB - iA) == 1 then
        refineOccEdge(camOrigin, samples, iA, occA, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
        return
    end
    local mid = math_floor((iA + iB) * 0.5)
    local ms = samples[mid]
    local occM = isOccludedXYZ(camOrigin, ms.x, ms.y, ms.z + lift, queries, dynOpts, fromStatic, useQF)
    occMapBuf[mid] = occM
    resolveOccSpan(camOrigin, samples, iA, occA, mid, occM, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
    resolveOccSpan(camOrigin, samples, mid, occM, iB, occB, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
end

-- Earliest arc distance (s) where any visible beam, live pulse wave, ground callout, or destination ring
-- can appear; skips invisible nearOffset lead-in and faded pulse tails without clipping live waves or close callouts.
local function computeOccMinS(prof, isDriving, isFlight, state, route, pulse, occFade, margin, steadyFull, steadyTurns)
    local baseMin = isDriving and -6.0 or -2.0
    local spd = 0.0
    if isDriving then
        spd = (state.smoothSpeed ~= nil) and state.smoothSpeed or (state.speed or 0.0)
        if spd < 0.0 then spd = 0.0 end
    end
    local effNear = Config.effectiveNearOffset(prof, isDriving, spd, isFlight)
    local pad = math_max(2.0, (occFade or 0.65) + (margin or 0.0))
    local minS = steadyFull and math_max(baseMin, effNear - pad) or 1e9

    if pulse and pulse.active then
        local waves = pulse.waves
        if waves and #waves > 0 then
            local pArc = (route and route.playerArc) or 0.0
            local chassisLo = (isDriving and effNear > 0.45) and math_min(math_min(effNear, 3.5) * 0.55, 2.0) or 0.10
            for wi = 1, #waves do
                local w = waves[wi]
                local wStartS
                if w.route == route and w.startArc ~= nil then
                    wStartS = w.startArc - pArc
                else
                    wStartS = w.startS or 0.5
                end
                if w.maxDecay ~= nil then
                    local v = math_max(2.0, w.speed or 30.0)
                    local el = math_max(0.0, w.elapsed or 0.0)
                    local tailS = (wStartS + el * v) - (w.maxDecay + 0.08) * v
                    if tailS > wStartS then
                        wStartS = tailS
                    end
                end
                if wStartS < chassisLo then wStartS = chassisLo end
                local wMin = wStartS - pad
                if wMin < minS then minS = wMin end
            end
        else
            minS = baseMin
        end
    end

    local m = state.activeManeuver
    if m and m.s ~= nil then
        local mPad = isDriving and 26.0 or 8.0
        if steadyTurns then
            local li = (prof.turnLeadIn or (isDriving and 18.0 or 3.8)) + 4.0
            if li > mPad then mPad = li end
        end
        if (m.s - mPad) < minS then
            minS = m.s - mPad
        end
    end
    if route and route.maneuvers and #route.maneuvers > 0 then
        local destM = route.maneuvers[#route.maneuvers]
        if destM and destM.s ~= nil and (destM.kind == "dest" or destM.kind == "portal") then
            if (destM.s - 4.0) < minS then
                minS = destM.s - 4.0
            end
        end
    end

    if minS < baseMin then minS = baseMin end
    return minS
end

local function computeBisectSteps(occFade)
    if occFade < 0.10 then return 4 end
    if occFade < 0.25 then return 3 end
    if occFade < 0.65 then return 2 end
    return 1
end

local occScanCtx = {
    stride = 2, lift = 0.2,
    isDriving = true, isFlight = false,
    minCheckS = 0.0, maxCheckS = 100.0, nearLimit = NEAR_OCC_S,
    useQF = false, useNearStep1 = false, checkFlightMid = false,
    bisectSteps = 2, limitXScale = 1.5, limitYScale = 1.3,
}

-- Dedicated low-register occlusion scan loop (isolates raycast side exits from setup locals).
local function scanOcclusionSamples(samples, n, view, queries, camOrigin, dynOpts, fromStatic)
    local ctx = occScanCtx
    local firstIdx = nil
    local lastIdx = nil
    local prevIdx = nil
    local prevOcc = nil

    local i = 1
    while i <= n do
        local s = samples[i]
        local ss = s.s
        local step = ctx.stride
        if ctx.useNearStep1 and ss >= (ctx.minCheckS - 8.0) and ss <= ctx.nearLimit then
            step = 1
        elseif ctx.isFlight then
            if ss > 420.0 then
                step = 8
            elseif ss > 140.0 then
                step = 4
            end
        elseif ctx.isDriving then
            if ss > 200.0 then
                step = 8
            elseif ss > 120.0 then
                step = 6
            elseif ss > 45.0 then
                step = 4
            end
        elseif not ctx.isDriving then
            if ss > 55.0 then
                step = 8
            elseif ss > 24.0 then
                step = 4
            end
        end
        if ss >= ctx.minCheckS then
            if ss > ctx.maxCheckS then break end
            local sz = s.z + ctx.lift
            if isSampleNearFrustum(view, s.x, s.y, sz, ctx.limitXScale, ctx.limitYScale) then
                if not firstIdx then firstIdx = i end
                lastIdx = i
                local occ = isOccludedXYZ(camOrigin, s.x, s.y, sz, queries, dynOpts, fromStatic, ctx.useQF)
                occMapBuf[i] = occ

                if prevIdx ~= nil then
                    if ctx.checkFlightMid and (i == prevIdx + 1) and (not prevOcc) and (not occ) and ss <= 32.0 then
                        probeMidpointCarHull(camOrigin, samples, prevIdx, ctx.lift, queries, dynOpts, ctx.bisectSteps, fromStatic, ctx.useQF)
                    else
                        resolveOccSpan(camOrigin, samples, prevIdx, prevOcc, i, occ, ctx.lift, queries, dynOpts, ctx.bisectSteps, fromStatic, ctx.useQF)
                    end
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
    if prevIdx ~= nil and prevIdx < n and samples[n].s <= ctx.maxCheckS then
        local sn = samples[n]
        local sz = sn.z + ctx.lift
        if isSampleNearFrustum(view, sn.x, sn.y, sz, ctx.limitXScale, ctx.limitYScale) then
            local lastOcc = isOccludedXYZ(camOrigin, sn.x, sn.y, sz, queries, dynOpts, fromStatic, ctx.useQF)
            occMapBuf[n] = lastOcc
            lastIdx = n
            resolveOccSpan(camOrigin, samples, prevIdx, prevOcc, n, lastOcc, ctx.lift, queries, dynOpts, ctx.bisectSteps, fromStatic, ctx.useQF)
        end
    end

    return firstIdx, lastIdx
end

-- Per-sample route occlusion with frustum culling, hidden-beam narrowing,
-- dense near-vehicle sampling + flight midpoint car-hull guard, distance-adaptive far stride,
-- bisected edge fractions, and dilated arc intervals.
function World.computeRouteOcclusion(view, route, state, pulse, cfg)
    clearOccBuffers()
    if Perf.dev then Perf.dev.beginOccPass() end
    occFarArcCount = 0
    occFarRoute = nil
    if cfg.occlusionMode == "off" or not view or not route or not route.samples then
        return occMapBuf
    end
    local queries = getSpatialQueriesCached()
    if not queries then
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
    if isFlight then
        local flSpd = math_max(state.speed or 0.0, state.smoothSpeed or 0.0)
        maxFar = maxFar * Config.flightFarScale(cfg, flSpd)
    end
    local occFade = cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade
    local margin = math_max(0.0, cfg.occlusionMargin or 0.0)
    local steadyVis = Config.hasVisibleSteady(prof, isDriving)
    local steadyFull = steadyVis and (prof.steadyScope ~= "turns")
    local steadyTurns = steadyVis and (prof.steadyScope == "turns")
    local minCheckS = computeOccMinS(prof, isDriving, isFlight, state, route, pulse, occFade, margin, steadyFull, steadyTurns)
    local maxCheckS = maxFar + 5.0

    local m = state.activeManeuver
    local turnPadBefore = isDriving and 26.0 or 8.0
    local turnPadAfter = isDriving and 16.0 or 6.0
    if steadyTurns then
        local li = (prof.turnLeadIn or (isDriving and 18.0 or 3.8)) + 4.0
        local lo = (prof.turnLeadOut or (isDriving and 12.0 or 2.6)) + 4.0
        if li > turnPadBefore then turnPadBefore = li end
        if lo > turnPadAfter then turnPadAfter = lo end
    end
    local maneuverEndS = m and ((state.chainedManeuver and state.chainedManeuver.s) or m.s) or nil
    if maneuverEndS and (maneuverEndS + turnPadAfter) > maxCheckS then
        maxCheckS = maneuverEndS + turnPadAfter
    end
    if route.maneuvers and #route.maneuvers > 0 then
        local destM = route.maneuvers[#route.maneuvers]
        if destM and destM.s ~= nil and (destM.kind == "dest" or destM.kind == "portal")
            and destM.s <= ((state.horizon or 0.0) + 4.0) and (destM.s + 4.0) > maxCheckS then
            maxCheckS = destM.s + 4.0
        end
    end

    if pulse and pulse.active then
        if steadyFull then
            maxCheckS = math_max(maxCheckS, (pulse.reach or 0.0) + 5.0)
        else
            -- Hidden-at-rest or turn-only steady beam: bound occlusion to live pulse waves (+ tick lookahead) and active callouts/turn windows.
            local pulseMaxS = 0.0
            local waves = pulse.waves
            if waves and #waves > 0 then
                local pArc = route.playerArc or 0.0
                for wi = 1, #waves do
                    local w = waves[wi]
                    local v = math_max(2.0, w.speed or 30.0)
                    local el = math_max(0.0, w.elapsed or 0.0)
                    local lead = v * 0.16 + 6.0
                    local wReachS, wFrontS
                    if w.route == route and w.startArc ~= nil then
                        local reachArc = w.reachArc or (w.startArc + (w.reach or 0.0))
                        wReachS = reachArc - pArc
                        wFrontS = (w.startArc + el * v) - pArc
                    else
                        wReachS = w.reach or (pulse.reach or 0.0)
                        wFrontS = (w.startS or 0.5) + el * v
                    end
                    local capS = math_min(wReachS + 5.0, wFrontS + lead)
                    if capS > pulseMaxS then
                        pulseMaxS = capS
                    end
                end
            else
                pulseMaxS = (pulse.reach or 0.0) + 5.0
            end
            if maneuverEndS and (maneuverEndS + turnPadAfter) > pulseMaxS then
                pulseMaxS = maneuverEndS + turnPadAfter
            end
            maxCheckS = math_min(math_max(maxCheckS, (pulse.reach or 0.0) + 5.0), math_max(pulseMaxS, 0.0))
        end
    elseif not steadyFull then
        -- Beam is hidden at rest or turn-only: only check around the active callout/turn window/ring, or skip entirely.
        if not m then
            return occMapBuf
        end
        minCheckS = math_max(minCheckS, m.s - turnPadBefore)
        maxCheckS = math_min(maxCheckS, maneuverEndS + turnPadAfter)
    end
    if isFlight and maxCheckS > 1400.0 then
        maxCheckS = 1400.0
    end
    if minCheckS > maxCheckS then
        return occMapBuf
    end

    local camOrigin = view.origin
    local dynOpts = prepareOccDynOpts(camOrigin, state, cfg, maxCheckS)
    local useQF = ensureOccFilters(queries)
    local useNearStep1 = isDriving and dynOpts ~= nil and (dynOpts.selfRadius == 0.0)
    if isDriving and dynOpts ~= nil then
        occLastWas3pp = (dynOpts.selfRadius == 0.0)
    end
    local checkFlightMid = isFlight and useNearStep1
    local nearLimit = isFlight and NEAR_OCC_S_FLIGHT or NEAR_OCC_S

    local bisectSteps = computeBisectSteps(occFade)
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

    local ctx = occScanCtx
    ctx.stride = stride
    ctx.lift = lift
    ctx.isDriving = isDriving
    ctx.isFlight = isFlight
    ctx.minCheckS = minCheckS
    ctx.maxCheckS = maxCheckS
    ctx.nearLimit = nearLimit
    ctx.useQF = useQF
    ctx.useNearStep1 = useNearStep1
    ctx.checkFlightMid = checkFlightMid
    ctx.bisectSteps = bisectSteps
    ctx.limitXScale = limitXScale
    ctx.limitYScale = limitYScale

    local firstIdx, lastIdx = scanOcclusionSamples(samples, n, view, queries, camOrigin, dynOpts, fromStatic)

    if lastIdx and lastIdx > lastOccMaxIdx then
        lastOccMaxIdx = lastIdx
    end

    -- Occluded arc-length intervals dilated by occlusionMargin.
    local mergedCount = 0
    if firstIdx and lastIdx and lastIdx > firstIdx then
        local ivCount = 0
        local openStart = nil
        if occMapBuf[firstIdx] == true then
            openStart = samples[firstIdx].s - margin - 1.0
        end
        for idx = firstIdx, lastIdx - 1 do
            local o0 = occMapBuf[idx] == true
            local o1 = occMapBuf[idx + 1] == true
            if o0 ~= o1 then
                local t = occEdgesBuf[idx] or 0.5
                local sEdge = samples[idx].s + (samples[idx + 1].s - samples[idx].s) * t
                if not o0 and o1 then
                    openStart = sEdge
                elseif o0 and not o1 and openStart ~= nil then
                    ivCount = pushOccInterval(ivCount, openStart - margin, sEdge + margin)
                    openStart = nil
                end
            elseif (not o0) and (not o1) and occSubA[idx] ~= nil then
                ivCount = pushOccInterval(ivCount, occSubA[idx] - margin, occSubB[idx] + margin)
            end
        end
        if openStart ~= nil then
            ivCount = pushOccInterval(ivCount, openStart - margin, samples[lastIdx].s + margin + 1.0)
        end

        if ivCount > 0 then
            mergedCount = mergeOccIntervals(ivCount)

            if margin > 0.005 then
                -- Re-project dilated intervals onto sample flags and sub-segment edges.
                for idx = firstIdx, lastIdx do occEdgesBuf[idx] = nil end
                local mIdx = 1
                for idx = firstIdx, lastIdx do
                    local si = samples[idx].s
                    while mIdx <= mergedCount and occMergedBuf[mIdx][2] < si do
                        mIdx = mIdx + 1
                    end
                    occMapBuf[idx] = (mIdx <= mergedCount and si >= occMergedBuf[mIdx][1] and si <= occMergedBuf[mIdx][2])
                end

                mIdx = 1
                for idx = firstIdx, lastIdx - 1 do
                    local o0 = occMapBuf[idx] == true
                    local o1 = occMapBuf[idx + 1] == true
                    if o0 ~= o1 then
                        local sa, sb = samples[idx].s, samples[idx + 1].s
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
                                occEdgesBuf[idx] = t
                            else
                                occEdgesBuf[idx] = 0.5
                            end
                        end
                    end
                end
            end
        end
    end

    -- Cache world-locked far intervals (> nearLimit) in arc space so per-frame near refreshes
    -- keep distant building shadows glued to buildings instead of sliding with the vehicle.
    occFarRoute = route
    if mergedCount > 0 then
        local pArc = route.playerArc or 0.0
        for k = 1, mergedCount do
            local iv = occMergedBuf[k]
            if iv[2] > nearLimit then
                occFarArcCount = occFarArcCount + 1
                local slot = occFarArcPool[occFarArcCount]
                if not slot then
                    slot = { 0.0, 0.0 }
                    occFarArcPool[occFarArcCount] = slot
                end
                slot[1] = math_max(nearLimit, iv[1]) + pArc
                slot[2] = iv[2] + pArc
            end
        end
    end

    occMapBuf.edges = occEdgesBuf
    occMapBuf.intervals = mergedCount > 0 and occMergedBuf or nil

    return occMapBuf
end

-- Pure-Lua pre-check before captureView so 1st-person or high-nearOffset frames skip Sol2 camera reads.
function World.canRunNearOcclusion(route, state, cfg, pulse)
    if (not occLastWas3pp) or cfg.occlusionMode == "off" or resolveOccTargets(cfg) == "static"
        or (not state.isDriving) or (not route) or (not route.samples) or #route.samples < 2 then
        return false
    end
    local isFlight = (route.isFlight == true)
    local nearLimit = isFlight and NEAR_OCC_S_FLIGHT or NEAR_OCC_S
    local prof = cfg.driving
    local occFade = cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade
    local margin = math_max(0.0, cfg.occlusionMargin or 0.0)
    local steadyVis = Config.hasVisibleSteady(prof, true)
    local steadyFull = steadyVis and (prof.steadyScope ~= "turns")
    local steadyTurns = steadyVis and (prof.steadyScope == "turns")
    local minCheckS = computeOccMinS(prof, true, isFlight, state, route, pulse, occFade, margin, steadyFull, steadyTurns)
    return minCheckS <= nearLimit
end

-- Fast per-frame near-vehicle occlusion refresh synced to camera view (3rd-person driving/flight only).
-- Eliminates 30Hz car-hull strobe at high speeds while preserving world-locked far shadows.
function World.refreshNearOcclusion(view, route, state, cfg, pulse)
    if cfg.occlusionMode == "off" or resolveOccTargets(cfg) == "static" or not state.isDriving
        or not view or not route or not route.samples then
        return occMapBuf
    end
    local samples = route.samples
    local n = #samples
    if n < 2 then return occMapBuf end
    local queries = getSpatialQueriesCached()
    if not queries then return occMapBuf end

    local isFlight = (route.isFlight == true)
    local nearLimit = isFlight and NEAR_OCC_S_FLIGHT or NEAR_OCC_S
    local camOrigin = view.origin
    local dynOpts = prepareOccDynOpts(camOrigin, state, cfg, nearLimit)
    -- Skip per-frame car-hull refresh in 1st-person (selfRadius > 0 excludes V's cockpit already).
    if (not dynOpts) or (dynOpts.selfRadius and dynOpts.selfRadius > 0.0) then
        occLastWas3pp = false
        return occMapBuf
    end
    occLastWas3pp = true
    occInNear = true

    local prof = cfg.driving
    local flightZ = Config.flightZOffset(cfg)
    local zOff = isFlight and flightZ or (prof.groundOffset or 0.14)
    local lift = isFlight and flightZ or (zOff + 0.05)
    local occFade = cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade
    local margin = math_max(0.0, cfg.occlusionMargin or 0.0)
    local steadyVis = Config.hasVisibleSteady(prof, true)
    local steadyFull = steadyVis and (prof.steadyScope ~= "turns")
    local steadyTurns = steadyVis and (prof.steadyScope == "turns")
    local minCheckS = computeOccMinS(prof, true, isFlight, state, route, pulse, occFade, margin, steadyFull, steadyTurns)
    local maxCheckS = nearLimit

    local useQF = ensureOccFilters(queries)
    local checkFlightMid = isFlight and (dynOpts.selfRadius == 0.0)
    local bisectSteps = computeBisectSteps(occFade)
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

    local firstIdx, lastIdx = nil, nil
    local prevIdx, prevOcc = nil, nil
    if minCheckS <= maxCheckS then
        local startIdx = math_max(1, (route.lastPlayerIdx or 1) - 12)
        while startIdx > 1 and samples[startIdx].s > minCheckS do
            startIdx = startIdx - 1
        end

        for i = startIdx, n do
            local s = samples[i]
            if s.s > maxCheckS then break end
            if s.s >= minCheckS then
                occEdgesBuf[i] = nil
                occSubA[i] = nil
                occSubB[i] = nil
                if isSampleNearFrustum(view, s.x, s.y, s.z + lift, limitXScale, limitYScale) then
                    if not firstIdx then firstIdx = i end
                    lastIdx = i
                    local occ = isOccludedXYZ(camOrigin, s.x, s.y, s.z + lift, queries, dynOpts, fromStatic, useQF)
                    occMapBuf[i] = occ
                    if prevIdx ~= nil then
                        if checkFlightMid and (i == prevIdx + 1) and (not prevOcc) and (not occ) and s.s <= 32.0 then
                            probeMidpointCarHull(camOrigin, samples, prevIdx, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
                        else
                            resolveOccSpan(camOrigin, samples, prevIdx, prevOcc, i, occ, lift, queries, dynOpts, bisectSteps, fromStatic, useQF)
                        end
                    end
                    prevIdx = i
                    prevOcc = occ
                else
                    occMapBuf[i] = false
                    prevIdx = nil
                    prevOcc = nil
                end
            end
        end
    end

    if lastIdx and lastIdx > lastOccMaxIdx then
        lastOccMaxIdx = lastIdx
    end

    local ivCount = 0
    if firstIdx and lastIdx and lastIdx > firstIdx then
        local openStart = nil
        if occMapBuf[firstIdx] == true then
            openStart = samples[firstIdx].s - margin - 1.0
        end
        for idx = firstIdx, lastIdx - 1 do
            local o0 = occMapBuf[idx] == true
            local o1 = occMapBuf[idx + 1] == true
            if o0 ~= o1 then
                local t = occEdgesBuf[idx] or 0.5
                local sEdge = samples[idx].s + (samples[idx + 1].s - samples[idx].s) * t
                if not o0 and o1 then
                    openStart = sEdge
                elseif o0 and not o1 and openStart ~= nil then
                    ivCount = pushOccInterval(ivCount, openStart - margin, sEdge + margin)
                    openStart = nil
                end
            elseif (not o0) and (not o1) and occSubA[idx] ~= nil then
                ivCount = pushOccInterval(ivCount, occSubA[idx] - margin, occSubB[idx] + margin)
            end
        end
        if openStart ~= nil then
            local openEnd = (lastIdx < n and samples[lastIdx + 1].s > nearLimit)
                and math_max(samples[lastIdx].s, nearLimit)
                or samples[lastIdx].s
            ivCount = pushOccInterval(ivCount, openStart - margin, openEnd + margin)
        end
    end

    -- Re-attach cached world-locked far intervals converted to current s = arc - playerArc.
    if occFarRoute == route and occFarArcCount > 0 then
        local pArc = route.playerArc or 0.0
        for k = 1, occFarArcCount do
            local slot = occFarArcPool[k]
            local a = slot[1] - pArc
            local b = slot[2] - pArc
            if b > nearLimit then
                if a < nearLimit then a = nearLimit end
                ivCount = pushOccInterval(ivCount, a, b)
            end
        end
    end

    occInNear = false
    local mergedCount = mergeOccIntervals(ivCount)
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
    cachedStatsSys = nil
    cachedStatsAge = 99.0
    cachedIcRadarReq = nil
    cachedIcRadarAge = 99.0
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
    if Perf.dev then Perf.dev.prof.countIcNewObject() end
    local ic = NewObject("ImmersiveCyberware.Settings.ICSettings")
    if ic and type(ic.radar) == "boolean" then
        return ic.radar
    end
    return true
end

local function getStatsSystemCached()
    if cachedStatsSys == nil or cachedStatsAge >= 0.50 then
        local stats = Game.GetStatsSystem()
        if not IsDefined(stats) then
            cachedStatsSys = nil
            return nil
        end
        cachedStatsSys = stats
        cachedStatsAge = 0.0
    end
    return cachedStatsSys
end

local function callGetPlayerStat(player, statEnum)
    local stats = getStatsSystemCached()
    if not stats then return nil end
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
        if cachedIcRadarReq == nil or cachedIcRadarAge >= IC_RADAR_SETTING_TTL then
            local okCfg, radarReq = pcall(callReadIcRadarSetting)
            if okCfg then
                cachedIcRadarReq = (radarReq ~= false)
                cachedIcRadarAge = 0.0
            end
        end
        if cachedIcRadarReq == false then
            return true
        end
    end

    local okVal, val = pcall(callGetPlayerStat, player, icRadarStat)
    if (not okVal) and cachedStatsSys ~= nil then
        cachedStatsSys = nil
        cachedStatsAge = 99.0
        okVal, val = pcall(callGetPlayerStat, player, icRadarStat)
    end
    if not okVal or type(val) ~= "number" then
        return true
    end
    return val > 0.0
end

return World

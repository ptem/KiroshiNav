local Config = require("config")
local Perf = require("perf")

local World = {}

World.NEAR_PLANE = 0.25

local function v3(v)
    return { x = v.x, y = v.y, z = v.z }
end

function World.captureView()
    local ok, view = pcall(function()
        local cs = Game.GetCameraSystem()
        if not IsDefined(cs) then return nil end
        local t = Transform.new()
        if not cs:GetActiveCameraWorldTransform(t) then return nil end
        local w, h = GetDisplayResolution()
        if not w or w <= 0 or not h or h <= 0 then return nil end
        local fov = cs:GetActiveCameraFOV()
        if not fov or fov <= 1 then return nil end
        local aspect = cs:GetAspectRatio()
        if not aspect or aspect <= 0 then aspect = w / h end
        return {
            origin = v3(t:GetPosition()),
            right = v3(cs:GetActiveCameraRight()),
            up = v3(cs:GetActiveCameraUp()),
            forward = v3(cs:GetActiveCameraForward()),
            fov = fov,
            aspect = aspect,
            tanHalfFov = math.tan(math.rad(fov) * 0.5),
            w = w,
            h = h,
        }
    end)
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
    local onScreen = math.abs(nx) <= 1.25 and math.abs(ny) <= 1.25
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

-- Downward Static raycast; returns (hitZ, startedInside).
local function castDownwardGround(x, y, fromZ, toZ, minNormalZ, queries)
    local from = Vector4.new(x, y, fromZ, 1.0)
    local to = Vector4.new(x, y, toZ, 1.0)
    if Perf.enabled then Perf.curRayGround = Perf.curRayGround + 1 end
    local ok, hit, trace = pcall(function()
        return queries:SyncRaycastByCollisionGroup(from, to, "Static", false, false)
    end)
    if not (ok and hit and trace and trace.position) then
        return nil, false
    end
    local hz = trace.position.z
    if not hz or hz ~= hz then
        return nil, false
    end
    -- Immediate hit at origin means fromZ started inside solid geometry.
    if hz >= (fromZ - 0.05) then
        return nil, true
    end
    -- Reject steep walls, railings, and poles.
    local okN, nz = pcall(function()
        return trace.normal and trace.normal.z or nil
    end)
    if okN and type(nz) == "number" and nz == nz and nz < minNormalZ then
        return nil, false
    end
    return hz, false
end

-- Two-stage neighbor-chained ground snap; returns (snappedZ, didHit).
-- Stage A starts at seedZ + 1.35m (under doorways/overpasses) and recovers to refZ if chained Z
-- drifts off a ramp or bridge. Stage B probes higher only if Stage A missed or started inside terrain.
-- Misses return didHit = false so unloaded streaming sectors can snap once loaded.
function World.snapGroundPoint(x, y, refZ, anchorZ, maxRise, maxDrop, queries, maxDrift)
    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then
        return refZ, false
    end

    local rise = maxRise or 1.25
    local drop = maxDrop or 1.80
    local driftLimit = maxDrift or 3.2
    local hasAnchor = (anchorZ ~= nil) and (math.abs(anchorZ - refZ) <= driftLimit)
    local seedZ = hasAnchor and anchorZ or refZ

    local fromA = seedZ + 1.35
    local toA = seedZ - math.max(2.6, drop + 0.6)
    local hzA, insideA = castDownwardGround(x, y, fromA, toA, 0.50, queries)
    if hzA and hzA <= (seedZ + rise) and hzA >= (seedZ - drop) then
        if hasAnchor and driftLimit <= 4.0 then
            local errA = math.abs(hzA - refZ)
            local recoverThresh = math.min(driftLimit * 0.65, 1.25)
            if errA > recoverThresh then
                local hzRef = castDownwardGround(x, y, refZ + 1.15, refZ - 1.40, 0.55, queries)
                if hzRef and (math.abs(hzRef - refZ) + 0.45) < errA then
                    return hzRef, true
                end
            end
        end
        return hzA, true
    end

    -- Stage B: hill-crest recovery when seedZ was buried >1.35m underground.
    if (not hzA) and (insideA or not hasAnchor) then
        local upSpan = hasAnchor and math.max(2.4, rise + 0.6) or 3.6
        local fromB = seedZ + upSpan
        local toB = seedZ - 0.5
        local hzB = castDownwardGround(x, y, fromB, toB, 0.58, queries)
        local maxAllowed = hasAnchor and (seedZ + rise) or (refZ + 3.2)
        if hzB and hzB <= maxAllowed and hzB >= (seedZ - drop) then
            return hzB, true
        end
    end

    return refZ, false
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
    local tExit = -b + math.sqrt(disc) + 0.25
    return tExit > 0.0 and tExit or 0.0
end

-- Static LOS from camOrigin (pulled back up to 0.20m to avoid pavement self-hit),
-- plus optional Vehicle/Dynamic checks starting outside V's exclusion sphere.
function World.isOccluded(camOrigin, target, queries, dynOpts)
    local dx = target.x - camOrigin.x
    local dy = target.y - camOrigin.y
    local dz = target.z - camOrigin.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist < 0.65 then return false end

    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then return false end

    local pullback = math.min(0.20, dist * 0.14)
    local endDist = dist - pullback
    local stopFrac = endDist / dist
    local to = Vector4.new(
        camOrigin.x + dx * stopFrac,
        camOrigin.y + dy * stopFrac,
        camOrigin.z + dz * stopFrac,
        1.0
    )
    local fromStatic = Vector4.new(camOrigin.x, camOrigin.y, camOrigin.z, 1.0)
    if Perf.enabled then Perf.curRayOccS = Perf.curRayOccS + 1 end
    local okS, hitS = pcall(function()
        return queries:SyncRaycastByCollisionGroup(fromStatic, to, "Static", false, false)
    end)
    if okS and hitS == true then
        return true
    end

    if dynOpts and dynOpts.enabled and dist <= dynOpts.maxDist then
        local invD = 1.0 / dist
        local ux, uy, uz = dx * invD, dy * invD, dz * invD
        local tStart = computeSelfClearT(camOrigin, ux, uy, uz, dynOpts.selfCenter, dynOpts.selfRadius)
        if tStart < (endDist - 0.15) then
            local fromDyn = (tStart > 0.01)
                and Vector4.new(camOrigin.x + ux * tStart, camOrigin.y + uy * tStart, camOrigin.z + uz * tStart, 1.0)
                or fromStatic
            if Perf.enabled then Perf.curRayOccV = Perf.curRayOccV + 1 end
            local okV, hitV = pcall(function()
                return queries:SyncRaycastByCollisionGroup(fromDyn, to, "Vehicle", false, false)
            end)
            if okV and hitV == true then
                return true
            end
            if Perf.enabled then Perf.curRayOccD = Perf.curRayOccD + 1 end
            local okD, hitD = pcall(function()
                return queries:SyncRaycastByCollisionGroup(fromDyn, to, "Dynamic", false, false)
            end)
            if okD and hitD == true then
                return true
            end
        end
    end

    return false
end

function World.hasClearLOS(a, b, queries)
    local dx = b.x - a.x
    local dy = b.y - a.y
    local dz = b.z - a.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist < 0.4 then return true end

    queries = queries or Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then return true end

    local from = Vector4.new(a.x, a.y, a.z, 1.0)
    local to = Vector4.new(b.x, b.y, b.z, 1.0)
    if Perf.enabled then Perf.curRayLos = Perf.curRayLos + 1 end
    local ok, hit = pcall(function()
        return queries:SyncRaycastByCollisionGroup(from, to, "Static", false, false)
    end)
    return not (ok and hit == true)
end

-- Per-sample route occlusion with bisected edge fractions (occMap.edges) and dilated arc intervals (occMap.intervals).
function World.computeRouteOcclusion(view, route, state, pulse, cfg)
    local occMap = {}
    if cfg.occlusionMode == "off" or not view or not route or not route.samples then
        return occMap
    end
    local queries = Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then
        return occMap
    end

    local samples = route.samples
    local n = #samples
    if n < 2 then
        return occMap
    end

    local isDriving = state.isDriving
    local prof = isDriving and cfg.driving or cfg.walking
    local zOff = prof.groundOffset or (isDriving and 0.14 or 0.08)
    local lift = zOff + 0.05
    local stride = isDriving and 2 or 1

    local maxFar = Config.maxFarFade(prof, isDriving)
    local maxCheckS = math.max(state.horizon or 0.0, maxFar) + 30.0
    if pulse and pulse.active then
        maxCheckS = math.max(maxCheckS, (pulse.reach or 0.0) + 5.0)
    end

    local dynOpts = nil
    if cfg.occlusionDynamic == true then
        local selfCenter = nil
        if state and state.playerPos then
            local fx = (state.forward2D and state.forward2D.x) or 0.0
            local fy = (state.forward2D and state.forward2D.y) or 0.0
            local fwdBias = isDriving and 0.35 or 0.0
            selfCenter = {
                x = state.playerPos.x + fx * fwdBias,
                y = state.playerPos.y + fy * fwdBias,
                z = state.playerPos.z + (isDriving and 0.75 or 0.90),
            }
        end
        dynOpts = {
            enabled = true,
            maxDist = isDriving and 90.0 or 32.0,
            selfCenter = selfCenter,
            selfRadius = isDriving and 3.25 or 0.85,
        }
    end

    local function checkSample(idx)
        local s = samples[idx]
        return World.isOccluded(view.origin, { x = s.x, y = s.y, z = s.z + lift }, queries, dynOpts)
    end

    local edges = {}
    local function refineEdge(idxA, occA)
        local a, b = samples[idxA], samples[idxA + 1]
        if not a or not b then return end
        local lo, hi = 0.0, 1.0
        for _ = 1, 4 do
            local mid = (lo + hi) * 0.5
            local occMid = World.isOccluded(view.origin, {
                x = a.x + (b.x - a.x) * mid,
                y = a.y + (b.y - a.y) * mid,
                z = a.z + (b.z - a.z) * mid + lift,
            }, queries, dynOpts)
            if occMid == occA then
                lo = mid
            else
                hi = mid
            end
        end
        edges[idxA] = (lo + hi) * 0.5
    end

    local firstIdx = nil
    local lastIdx = nil
    local prevIdx = nil
    local prevOcc = nil

    for i = 1, n, stride do
        local s = samples[i]
        if s.s >= -2.0 then
            if s.s > maxCheckS then break end
            if not firstIdx then firstIdx = i end
            lastIdx = i
            local occ = checkSample(i)
            occMap[i] = occ

            if prevIdx ~= nil then
                if stride == 1 then
                    if occ ~= prevOcc then
                        refineEdge(prevIdx, prevOcc)
                    end
                else
                    -- Stride 2: only check midpoint and bisect when endpoints disagree.
                    local midIdx = prevIdx + 1
                    if occ == prevOcc then
                        occMap[midIdx] = occ
                    else
                        local midOcc = checkSample(midIdx)
                        occMap[midIdx] = midOcc
                        if midOcc ~= prevOcc then
                            refineEdge(prevIdx, prevOcc)
                        end
                        if occ ~= midOcc then
                            refineEdge(midIdx, midOcc)
                        end
                    end
                end
            end
            prevIdx = i
            prevOcc = occ
        end
    end

    -- Cover final sample if stride 2 stopped at n - 1.
    if stride == 2 and prevIdx == n - 1 and samples[n].s <= maxCheckS then
        local lastOcc = checkSample(n)
        occMap[n] = lastOcc
        lastIdx = n
        if lastOcc ~= prevOcc then
            refineEdge(n - 1, prevOcc)
        end
    end

    -- Occluded arc-length intervals dilated by occlusionMargin.
    local margin = math.max(0.0, cfg.occlusionMargin or 0.0)
    local merged = nil
    if firstIdx and lastIdx and lastIdx > firstIdx then
        local intervals = {}
        local openStart = nil
        if occMap[firstIdx] == true then
            openStart = samples[firstIdx].s - margin - 1.0
        end
        for i = firstIdx, lastIdx - 1 do
            local o0 = occMap[i] == true
            local o1 = occMap[i + 1] == true
            if o0 ~= o1 then
                local t = edges[i] or 0.5
                local sEdge = samples[i].s + (samples[i + 1].s - samples[i].s) * t
                if not o0 and o1 then
                    openStart = sEdge
                elseif o0 and not o1 and openStart ~= nil then
                    intervals[#intervals + 1] = { openStart - margin, sEdge + margin }
                    openStart = nil
                end
            end
        end
        if openStart ~= nil then
            intervals[#intervals + 1] = { openStart - margin, samples[lastIdx].s + margin + 1.0 }
        end

        if #intervals > 0 then
            merged = { intervals[1] }
            for k = 2, #intervals do
                local cur = intervals[k]
                local top = merged[#merged]
                if cur[1] <= top[2] then
                    if cur[2] > top[2] then top[2] = cur[2] end
                else
                    merged[#merged + 1] = cur
                end
            end

            if margin > 0.005 then
                -- Re-project dilated intervals onto sample flags and sub-segment edges.
                edges = {}
                local mIdx = 1
                local mCount = #merged
                for i = firstIdx, lastIdx do
                    local si = samples[i].s
                    while mIdx <= mCount and merged[mIdx][2] < si do
                        mIdx = mIdx + 1
                    end
                    occMap[i] = (mIdx <= mCount and si >= merged[mIdx][1] and si <= merged[mIdx][2])
                end

                mIdx = 1
                for i = firstIdx, lastIdx - 1 do
                    local o0 = occMap[i] == true
                    local o1 = occMap[i + 1] == true
                    if o0 ~= o1 then
                        local sa, sb = samples[i].s, samples[i + 1].s
                        local span = sb - sa
                        if span > 1e-4 then
                            while mIdx <= mCount and merged[mIdx][2] < sa do
                                mIdx = mIdx + 1
                            end
                            local bnd = nil
                            if not o0 and o1 then
                                for k = mIdx, mCount do
                                    if merged[k][1] >= sa - 1e-4 and merged[k][1] <= sb + 1e-4 then
                                        bnd = merged[k][1]
                                        break
                                    end
                                end
                            else
                                for k = mIdx, mCount do
                                    if merged[k][2] >= sa - 1e-4 and merged[k][2] <= sb + 1e-4 then
                                        bnd = merged[k][2]
                                        break
                                    end
                                end
                            end
                            if bnd then
                                local t = (bnd - sa) / span
                                if t < 0.01 then t = 0.01 elseif t > 0.99 then t = 0.99 end
                                edges[i] = t
                            else
                                edges[i] = 0.5
                            end
                        end
                    end
                end
            end
        end
    end

    occMap.edges = edges
    occMap.intervals = merged

    return occMap
end

function World.isPlayerIndoors(player)
    if not player then
        local okP, p = pcall(function() return Game.GetPlayer() end)
        player = okP and p or nil
    end
    if not IsDefined(player) then return false end
    local okIn, inArea = pcall(function()
        if IsEntityInInteriorArea then
            return IsEntityInInteriorArea(player)
        elseif Game and Game.IsEntityInInteriorArea then
            return Game.IsEntityInInteriorArea(player)
        end
        return false
    end)
    return okIn and inArea == true
end

-- Daylight factor in [0, 1] from the in-game clock, dampened indoors.
function World.getDaylightFactor(isDriving)
    local ok, hour = pcall(function()
        local ts = Game.GetTimeSystem()
        if not IsDefined(ts) then return nil end
        local gt = ts:GetGameTime()
        if not gt then return nil end
        return gt:Hours() + (gt:Minutes() / 60.0)
    end)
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

-- Detects Immersive Cyberware via its TweakXL BaseStats.RadarEquipped record.
function World.isImmersiveCyberwareInstalled()
    if icChecked then return icInstalled end
    if not TweakDB or not TweakDB.GetRecord then return false end

    local okRec, rec = pcall(function()
        return TweakDB:GetRecord("BaseStats.RadarEquipped")
    end)
    if not okRec then return false end

    icChecked = true
    if rec == nil then
        icInstalled = false
        return false
    end

    local okStat, statEnum = pcall(function()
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
    end)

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
        local okP, p = pcall(function() return Game.GetPlayer() end)
        player = okP and p or nil
    end
    if not IsDefined(player) then return true end

    local okRep, isRep = pcall(function()
        return player.IsReplacer and player:IsReplacer() or false
    end)
    if okRep and isRep == true then
        return true
    end

    if NewObject then
        local okCfg, radarReq = pcall(function()
            local ic = NewObject("ImmersiveCyberware.Settings.ICSettings")
            if ic and type(ic.radar) == "boolean" then
                return ic.radar
            end
            return true
        end)
        if okCfg and radarReq == false then
            return true
        end
    end

    local okVal, val = pcall(function()
        local stats = Game.GetStatsSystem()
        if not IsDefined(stats) then return nil end
        return stats:GetStatValue(player:GetEntityID(), icRadarStat)
    end)
    if not okVal or type(val) ~= "number" then
        return true
    end
    return val > 0.0
end

return World

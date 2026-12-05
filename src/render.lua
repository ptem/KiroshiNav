local World = require("world")
local Config = require("config")
local Perf = require("perf")

local Render = {}

local math_sqrt = math.sqrt
local math_floor = math.floor
local math_abs = math.abs
local math_max = math.max
local math_min = math.min
local math_exp = math.exp

local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

local function smoothstep(edge0, edge1, x)
    if edge1 == edge0 then return x >= edge1 and 1.0 or 0.0 end
    local t = (x - edge0) / (edge1 - edge0)
    if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
    return t * t * (3.0 - 2.0 * t)
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

-- ImGui DrawList expects 0xAABBGGRR
local function abgrRGB(rIn, gIn, bIn, alpha01)
    if alpha01 <= 0.0 then return 0 end
    if alpha01 > 1.0 then alpha01 = 1.0 end
    local a = math_floor(alpha01 * 255.0 + 0.5)
    if a <= 0 then return 0 end
    local r = math_floor(rIn + 0.5)
    if r < 0 then r = 0 elseif r > 255 then r = 255 end
    local g = math_floor(gIn + 0.5)
    if g < 0 then g = 0 elseif g > 255 then g = 255 end
    local b = math_floor(bIn + 0.5)
    if b < 0 then b = 0 elseif b > 255 then b = 255 end
    return a * 0x1000000 + b * 0x10000 + g * 0x100 + r
end

local function abgr(rgb, alpha01)
    return abgrRGB(rgb[1], rgb[2], rgb[3], alpha01)
end

local function brightenRGB(r, g, b, factor)
    return r + (255 - r) * factor,
           g + (255 - g) * factor,
           b + (255 - b) * factor
end

local function brighten(rgb, factor)
    local r, g, b = brightenRGB(rgb[1], rgb[2], rgb[3], factor)
    return { r, g, b }
end

local function drawWorldLine(list, view, a, b, col, thickness)
    if col == 0 then return end
    local ca, cb = World.clipSegment(view, a, b)
    if not ca or not cb then return end
    local x1, y1, _, ok1 = World.project(view, ca)
    local x2, y2, _, ok2 = World.project(view, cb)
    if not (x1 and x2) then return end
    if not (ok1 or ok2) then return end
    ImGui.ImDrawListAddLine(list, x1, y1, x2, y2, col, thickness)
    if Perf.enabled then Perf.curDrawOps = Perf.curDrawOps + 1 end
end

local function drawShadowText(list, x, y, text, col, shadowAlpha, fontSize)
    local sCol = abgrRGB(6, 10, 14, shadowAlpha)
    if fontSize and fontSize > 0 then
        ImGui.ImDrawListAddText(list, fontSize, x + 1, y + 1, sCol, text)
        ImGui.ImDrawListAddText(list, fontSize, x - 1, y, sCol, text)
        ImGui.ImDrawListAddText(list, fontSize, x, y - 1, sCol, text)
        ImGui.ImDrawListAddText(list, fontSize, x, y, col, text)
    else
        ImGui.ImDrawListAddText(list, x + 1, y + 1, sCol, text)
        ImGui.ImDrawListAddText(list, x - 1, y, sCol, text)
        ImGui.ImDrawListAddText(list, x, y - 1, sCol, text)
        ImGui.ImDrawListAddText(list, x, y, col, text)
    end
    if Perf.enabled then Perf.curDrawOps = Perf.curDrawOps + 4 end
end

-- CET's ImGui.GetFontSize may be nil; CalcTextSize lineHeight matches g.FontSize.
local function getBaseFontSize()
    if ImGui.GetFontSize then
        local ok, sz = pcall(ImGui.GetFontSize)
        if ok and type(sz) == "number" and sz > 1.0 then
            return sz
        end
    end
    if ImGui.CalcTextSize then
        local ok, _, ch = pcall(ImGui.CalcTextSize, "Hg")
        if ok and type(ch) == "number" and ch > 1.0 then
            return ch
        end
    end
    return 18.0
end

local function estimateTextWidth(label, fontSize)
    if ImGui.CalcTextSize then
        local ok, cw, ch = pcall(ImGui.CalcTextSize, label)
        if ok and type(cw) == "number" and cw > 0 then
            local refH = (type(ch) == "number" and ch > 1.0) and ch or getBaseFontSize()
            return cw * (fontSize / math_max(1.0, refH))
        end
    end
    return #label * fontSize * 0.56
end

local function drawCornerBrackets(list, x0, y0, x1, y1, len, thick, col)
    ImGui.ImDrawListAddLine(list, x0, y0, x0 + len, y0, col, thick)
    ImGui.ImDrawListAddLine(list, x0, y0, x0, y0 + len, col, thick)
    ImGui.ImDrawListAddLine(list, x1, y0, x1 - len, y0, col, thick)
    ImGui.ImDrawListAddLine(list, x1, y0, x1, y0 + len, col, thick)
    ImGui.ImDrawListAddLine(list, x0, y1, x0 + len, y1, col, thick)
    ImGui.ImDrawListAddLine(list, x0, y1, x0, y1 - len, col, thick)
    ImGui.ImDrawListAddLine(list, x1, y1, x1 - len, y1, col, thick)
    ImGui.ImDrawListAddLine(list, x1, y1, x1, y1 - len, col, thick)
    if Perf.enabled then Perf.curDrawOps = Perf.curDrawOps + 8 end
end

Render.clamp = clamp
Render.smoothstep = smoothstep
Render.abgr = abgr
Render.brighten = brighten
Render.drawWorldLine = drawWorldLine
Render.drawShadowText = drawShadowText
Render.getBaseFontSize = getBaseFontSize
Render.estimateTextWidth = estimateTextWidth
Render.drawCornerBrackets = drawCornerBrackets

-- Constant shell glow profile (5 concentric strips).
local SHELL_WFRAC   = { 1.00,  0.76,  0.56,  0.38,  0.22 }
local SHELL_AWEIGHT = { 0.055, 0.072, 0.090, 0.110, 0.130 }
local SHELL_COUNT   = 5

-- Reused flat Structure-of-Arrays scratch buffers (eliminates per-frame GC churn).
local sCx, sCy, sCz = {}, {}, {}
local sLx, sLy, sRx, sRy = {}, {}, {}, {}
local sCoreA, sCorePb, sCoreSmRaw = {}, {}, {}
local sShellA, sShellPb, sShellSmRaw = {}, {}, {}
local sRibA, sRibPb = {}, {}
local sRibSmRaw, sRibOcc, sRibNx, sRibNy = {}, {}, {}, {}
local sSampleOcc = {}

local runX, runY, runD, runA, runPb, runS, runDh = {}, {}, {}, {}, {}, {}, {}
local runStarts, runEnds = {}, {}

local polyX, polyY, polyD, polyA, polyPb, polyNx, polyNy = {}, {}, {}, {}, {}, {}, {}
local polyStarts, polyEnds = {}, {}

local stLx, stLy, stRx, stRy, stHw, stA = {}, {}, {}, {}, {}, {}
local shBaseHw, shBaseA = {}, {}

-- Precomputed per-wave parameters for multi-wave pulse evaluation (max 6 concurrent waves).
local pwCount = 0
local pwWorld = {}
local pwStart = {}
local pwCallStart = {}
local pwReach = {}
local pwFront = {}
local pwCallFront = {}
local pwInvV = {}
local pwElapsed = {}
local pwLead = {}
local pwInvLead = {}
local pwFarStart = {}
local pwSpawn = {}

local function evalOccMult(s, intervals, nIntervals, fade, ghostMult)
    if nIntervals == 0 then return 1.0 end
    local minDist = 1e9
    for k = 1, nIntervals do
        local iv = intervals[k]
        local a, b = iv[1], iv[2]
        if s >= a and s <= b then
            return ghostMult
        elseif s < a then
            local d = a - s
            if d < minDist then minDist = d end
            break
        else
            local d = s - b
            if d < minDist then minDist = d end
        end
    end
    if fade <= 0.01 or minDist >= fade then
        return 1.0
    end
    return ghostMult + (1.0 - ghostMult) * smoothstep(0.0, fade, minDist)
end

local function evalSteadyScalar(s, h, band, endCap, endFade, backFade)
    if s < -backFade or s > h or s > endCap then return 0.0 end
    local back = (s < 0.0) and smoothstep(-backFade, 0.0, s) or 1.0
    local farH = 1.0 - smoothstep(math_max(0.0, h - band), h, s)
    local farEnd = 1.0
    if endCap < h then
        farEnd = 1.0 - smoothstep(math_max(0.0, endCap - endFade), endCap, s)
    end
    return back * (farH < farEnd and farH or farEnd)
end

local function evalTurnScalar(s, d)
    if s < d.sStart or s > d.sEnd then return 0.0 end
    local aIn = smoothstep(d.sStart, d.fadeInEnd, s)
    local aOut = 1.0 - smoothstep(d.fadeOutStart, d.sEnd, s)
    local z = (s - d.midApex) * d.invApexSpan
    local apexBoost = 0.85 + 0.15 * math_exp(-(z * z))
    return d.masterAlpha * aIn * aOut * apexBoost
end

local function evalPulseScalar(s, arc, D, ramp, isCallout, backFade)
    local bf = isCallout and 0.5 or (backFade or 0.5)
    if s < -bf or pwCount == 0 then return 0.0, 0.0 end
    local bestA = 0.0
    local bestEnv = 0.0
    for i = 1, pwCount do
        local wl = pwWorld[i] and (arc ~= nil)
        local coord, startC, callStartC, frontC
        if wl then
            coord = arc
            callStartC = pwCallStart[i]
            startC = isCallout and callStartC or pwStart[i]
            frontC = isCallout and pwCallFront[i] or pwFront[i]
        else
            coord = s
            callStartC = 0.0
            startC = isCallout and 0.0 or pwStart[i]
            frontC = isCallout and pwCallFront[i] or pwFront[i]
        end
        local reachC = pwReach[i]
        local minEnvC = isCallout and callStartC or (callStartC - bf)
        if (not wl or coord >= minEnvC) and coord <= reachC then
            local env = 0.0
            if coord <= frontC then
                local tHit = (coord - startC) * pwInvV[i]
                if tHit < 0.0 then tHit = 0.0 end
                local age = pwElapsed[i] - tHit
                if age >= 0.0 and age < D then
                    env = 1.0 - smoothstep(0.0, D, age)
                end
            else
                local ahead = coord - frontC
                if ahead < pwLead[i] then
                    local z = ahead * pwInvLead[i]
                    env = math_exp(-(z * z))
                end
            end
            if env > 0.004 then
                local far = 1.0 - smoothstep(pwFarStart[i], reachC, coord)
                local envF = env * far * pwSpawn[i]
                if envF > bestEnv then bestEnv = envF end
                if (not wl) or coord >= startC then
                    local near = (ramp > 0.0) and smoothstep(startC, startC + ramp, coord) or 1.0
                    local val = envF * near
                    if val > bestA then bestA = val end
                end
            end
        end
    end
    return bestA, bestEnv
end

local function sideVector(samples, n, idx)
    local a = samples[idx > 1 and (idx - 1) or 1]
    local b = samples[idx < n and (idx + 1) or n]
    local tx = b.x - a.x
    local ty = b.y - a.y
    local len = math_sqrt(tx * tx + ty * ty)
    if len < 1e-4 then return 1.0, 0.0 end
    -- cross(T, Up(0,0,1)) = (ty, -tx, 0)
    return ty / len, -tx / len
end

-- Clips and projects segment (ax,ay,az)-(bx,by,bz) directly into scalars with zero allocations.
-- Returns x1, y1, d1, x2, y2, d2, clippedA, clippedB, caX, caY, caZ, cbX, cbY, cbZ (or nil if culled).
local function clipAndProjectSeg(view, ax, ay, az, bx, by, bz)
    local ox, oy, oz = view.origin.x, view.origin.y, view.origin.z
    local fx, fy, fz = view.forward.x, view.forward.y, view.forward.z

    local dax, day, daz = ax - ox, ay - oy, az - oz
    local dbx, dby, dbz = bx - ox, by - oy, bz - oz
    local da = dax * fx + day * fy + daz * fz
    local db = dbx * fx + dby * fy + dbz * fz

    local near = World.NEAR_PLANE
    if da <= near and db <= near then
        return nil
    end

    local cax, cay, caz = ax, ay, az
    local cbx, cby, cbz = bx, by, bz
    local clippedA, clippedB = false, false

    if da <= near then
        local t = (near - da) / (db - da)
        cax = ax + (bx - ax) * t
        cay = ay + (by - ay) * t
        caz = az + (bz - az) * t
        dax, day, daz = cax - ox, cay - oy, caz - oz
        da = near
        clippedA = true
    elseif db <= near then
        local t = (near - da) / (db - da)
        cbx = ax + (bx - ax) * t
        cby = ay + (by - ay) * t
        cbz = az + (bz - az) * t
        dbx, dby, dbz = cbx - ox, cby - oy, cbz - oz
        db = near
        clippedB = true
    end

    local rx, ry, rz = view.right.x, view.right.y, view.right.z
    local ux, uy, uz = view.up.x, view.up.y, view.up.z
    local invSy = 1.0 / view.tanHalfFov
    local invSx = invSy / view.aspect

    local nx1 = (dax * rx + day * ry + daz * rz) * invSx / da
    local ny1 = (dax * ux + day * uy + daz * uz) * invSy / da
    local nx2 = (dbx * rx + dby * ry + dbz * rz) * invSx / db
    local ny2 = (dbx * ux + dby * uy + dbz * uz) * invSy / db

    local ok1 = math_abs(nx1) <= 1.25 and math_abs(ny1) <= 1.25
    local ok2 = math_abs(nx2) <= 1.25 and math_abs(ny2) <= 1.25
    if not (ok1 or ok2) then
        return nil
    end

    local vox = view.ox or 0.0
    local voy = view.oy or 0.0
    local halfW = 0.5 * view.w
    local halfH = 0.5 * view.h
    local x1 = vox + (nx1 + 1.0) * halfW
    local y1 = voy + (1.0 - ny1) * halfH
    local x2 = vox + (nx2 + 1.0) * halfW
    local y2 = voy + (1.0 - ny2) * halfH

    return x1, y1, da, x2, y2, db, clippedA, clippedB, cax, cay, caz, cbx, cby, cbz
end

local runCount = 0
local runPts = 0
local runCurStart = 0
local curRefZ = nil

local function flushRun()
    if runCurStart > 0 then
        if (runPts - runCurStart + 1) >= 2 then
            runCount = runCount + 1
            runStarts[runCount] = runCurStart
            runEnds[runCount] = runPts
        else
            runPts = runCurStart - 1
        end
        runCurStart = 0
    end
end

local function pushRunSeg(view, ax, ay, az, bx, by, bz, a0, a1, pb0, pb1, s0, s1, refX, refY)
    if a0 <= 0.008 and a1 <= 0.008 then
        flushRun()
        return
    end
    local x1, y1, d1, x2, y2, d2, clipA, clipB, cax, cay, caz, cbx, cby, cbz =
        clipAndProjectSeg(view, ax, ay, az, bx, by, bz)
    if not x1 then
        flushRun()
        return
    end

    local sa, sb = s0, s1
    if s0 and s1 and (clipA or clipB) then
        local dx, dy, dz = bx - ax, by - ay, bz - az
        local len2 = dx * dx + dy * dy + dz * dz
        if len2 > 1e-6 then
            if clipA then
                local ta = clamp(((cax - ax) * dx + (cay - ay) * dy + (caz - az) * dz) / len2, 0.0, 1.0)
                sa = lerp(s0, s1, ta)
            end
            if clipB then
                local tb = clamp(((cbx - ax) * dx + (cby - ay) * dy + (cbz - az) * dz) / len2, 0.0, 1.0)
                sb = lerp(s0, s1, tb)
            end
        end
    end

    local dx1, dy1 = cax - refX, cay - refY
    local dx2, dy2 = cbx - refX, cby - refY
    local dh1, dh2
    if curRefZ then
        local dz1, dz2 = caz - curRefZ, cbz - curRefZ
        dh1 = math_sqrt(dx1 * dx1 + dy1 * dy1 + dz1 * dz1)
        dh2 = math_sqrt(dx2 * dx2 + dy2 * dy2 + dz2 * dz2)
    else
        dh1 = math_sqrt(dx1 * dx1 + dy1 * dy1)
        dh2 = math_sqrt(dx2 * dx2 + dy2 * dy2)
    end

    if runCurStart == 0 or clipA then
        flushRun()
        runPts = runPts + 1
        runCurStart = runPts
        runX[runPts] = x1
        runY[runPts] = y1
        runD[runPts] = d1
        runA[runPts] = a0
        runPb[runPts] = pb0
        runS[runPts] = sa
        runDh[runPts] = dh1
    end
    runPts = runPts + 1
    runX[runPts] = x2
    runY[runPts] = y2
    runD[runPts] = d2
    runA[runPts] = a1
    runPb[runPts] = pb1
    runS[runPts] = sb
    runDh[runPts] = dh2

    if clipB then
        flushRun()
    end
end

local function evalLayerAlpha(sm, pm, pmEnv, occ, masterOp)
    local effVis = sm * (1.0 - pm) + pm
    if effVis > 0.008 then
        local a = effVis * masterOp * occ
        if a > 0.008 then
            return a, pmEnv
        end
    end
    return 0.0, 0.0
end

local function segOverlapsNearBand(sp0, sp1, cz0, cz1, refX, refY, nearLo, nearHi)
    local dx0, dy0 = sp0.x - refX, sp0.y - refY
    local dx1, dy1 = sp1.x - refX, sp1.y - refY
    local d0, d1
    if curRefZ then
        local dz0, dz1 = cz0 - curRefZ, cz1 - curRefZ
        d0 = math_sqrt(dx0 * dx0 + dy0 * dy0 + dz0 * dz0)
        d1 = math_sqrt(dx1 * dx1 + dy1 * dy1 + dz1 * dz1)
    else
        d0 = math_sqrt(dx0 * dx0 + dy0 * dy0)
        d1 = math_sqrt(dx1 * dx1 + dy1 * dy1)
    end
    if d0 > d1 then d0, d1 = d1, d0 end
    return d1 >= (nearLo - 0.5) and d0 <= (nearHi + 0.5)
end

-- Module-level near-band subdivision context for projectLayerRuns during world-locked pulses.
local nsActive = false
local nsLo, nsHi = 0.0, 0.0
local nsSmRaw = nil
local nsD, nsRamp, nsMasterOp, nsBackFade = 1.2, 0.0, 1.0, 3.0
local nsWantPulse = false
local nsZOff = 0.0

-- Projects 3D sample arrays (ptsX, ptsY, ptsZ) into flat run arrays runX..runDh / runStarts / runEnds.
local function projectLayerRuns(view, ptsX, ptsY, ptsZ, alphas, blends, hardOcc, occEdges, ghostMult, samples, n, refX, refY)
    runCount = 0
    runPts = 0
    runCurStart = 0

    for i = 1, n - 1 do
        local a0, a1 = alphas[i], alphas[i + 1]
        if a0 > 0.008 or a1 > 0.008 then
            local ax, ay, az = ptsX[i], ptsY[i], ptsZ[i]
            local bx, by, bz = ptsX[i + 1], ptsY[i + 1], ptsZ[i + 1]
            if ax and bx then
                local pb0 = blends[i] or 0.0
                local pb1 = blends[i + 1] or 0.0
                local sp0, sp1 = samples[i], samples[i + 1]
                local s0, s1 = sp0.s, sp1.s
                local tEdge = occEdges and occEdges[i] or nil
                if nsActive and (not tEdge) and segOverlapsNearBand(sp0, sp1, sp0.z + nsZOff, sp1.z + nsZOff, refX, refY, nsLo, nsHi) then
                    local subN = 8
                    local invSub = 1.0 / subN
                    local sm0, sm1 = nsSmRaw[i] or 0.0, nsSmRaw[i + 1] or 0.0
                    local occ0, occ1 = sSampleOcc[i] or 1.0, sSampleOcc[i + 1] or 1.0
                    local arc0, arc1 = sp0.arc, sp1.arc
                    local cz0, cz1 = sp0.z + nsZOff, sp1.z + nsZOff
                    local px0, py0, pz0, pa0, ppb0, ps0 = ax, ay, az, a0, pb0, s0
                    for step = 1, subN do
                        local px1, py1, pz1, pa1, ppb1, ps1
                        if step == subN then
                            px1, py1, pz1, pa1, ppb1, ps1 = bx, by, bz, a1, pb1, s1
                        else
                            local t = step * invSub
                            px1 = ax + (bx - ax) * t
                            py1 = ay + (by - ay) * t
                            pz1 = az + (bz - az) * t
                            ps1 = s0 + (s1 - s0) * t
                            local sx = sp0.x + (sp1.x - sp0.x) * t
                            local sy = sp0.y + (sp1.y - sp0.y) * t
                            local sz = cz0 + (cz1 - cz0) * t
                            local ddx, ddy = sx - refX, sy - refY
                            local dNear
                            if curRefZ then
                                local ddz = sz - curRefZ
                                dNear = math_sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
                            else
                                dNear = math_sqrt(ddx * ddx + ddy * ddy)
                            end
                            local sm = (ps1 <= -nsBackFade) and 0.0 or ((sm0 + (sm1 - sm0) * t) * smoothstep(nsLo, nsHi, dNear))
                            local pm, pmEnv = 0.0, 0.0
                            if nsWantPulse then
                                local arcV = (arc0 and arc1) and (arc0 + (arc1 - arc0) * t) or nil
                                pm, pmEnv = evalPulseScalar(ps1, arcV, nsD, nsRamp, false, nsBackFade)
                            end
                            local occV = occ0 + (occ1 - occ0) * t
                            pa1, ppb1 = evalLayerAlpha(sm, pm, pmEnv, occV, nsMasterOp)
                        end
                        pushRunSeg(view, px0, py0, pz0, px1, py1, pz1, pa0, pa1, ppb0, ppb1, ps0, ps1, refX, refY)
                        px0, py0, pz0, pa0, ppb0, ps0 = px1, py1, pz1, pa1, ppb1, ps1
                    end
                elseif tEdge then
                    local occ0 = hardOcc[i] == true
                    local occ1 = hardOcc[i + 1] == true
                    if occ0 ~= occ1 then
                        local mult0 = occ0 and ghostMult or 1.0
                        local mult1 = occ1 and ghostMult or 1.0
                        local base0 = (mult0 > 1e-4) and (a0 / mult0) or 0.0
                        local base1 = (mult1 > 1e-4) and (a1 / mult1) or 0.0
                        if mult0 <= 1e-4 then base0 = base1 end
                        if mult1 <= 1e-4 then base1 = base0 end
                        local baseEdge = lerp(base0, base1, tEdge)
                        local aBefore = baseEdge * mult0
                        local aAfter  = baseEdge * mult1
                        local pbEdge  = lerp(pb0, pb1, tEdge)
                        local sEdge   = (s0 and s1) and lerp(s0, s1, tEdge) or nil
                        local ex = lerp(ax, bx, tEdge)
                        local ey = lerp(ay, by, tEdge)
                        local ez = lerp(az, bz, tEdge)
                        if a0 > 0.008 or aBefore > 0.008 then
                            pushRunSeg(view, ax, ay, az, ex, ey, ez, a0, aBefore, pb0, pbEdge, s0, sEdge, refX, refY)
                        end
                        flushRun()
                        if aAfter > 0.008 or a1 > 0.008 then
                            pushRunSeg(view, ex, ey, ez, bx, by, bz, aAfter, a1, pbEdge, pb1, sEdge, s1, refX, refY)
                        end
                    else
                        pushRunSeg(view, ax, ay, az, bx, by, bz, a0, a1, pb0, pb1, s0, s1, refX, refY)
                    end
                else
                    pushRunSeg(view, ax, ay, az, bx, by, bz, a0, a1, pb0, pb1, s0, s1, refX, refY)
                end
            else
                flushRun()
            end
        else
            flushRun()
        end
    end
    flushRun()
    return runCount
end

-- Returns true if segment [s0..s1] / [arc0..arc1] overlaps any active pulse wavefront transition.
local function segOverlapsPulseFront(s0, s1, arc0, arc1)
    if pwCount == 0 then return false end
    for i = 1, pwCount do
        local wl = pwWorld[i] and (arc0 ~= nil) and (arc1 ~= nil)
        local c0 = wl and arc0 or s0
        local c1 = wl and arc1 or s1
        if c0 > c1 then c0, c1 = c1, c0 end
        local pad = pwLead[i] * 1.25
        local lo = pwFront[i] - pad
        local hi = pwFront[i] + pad
        if c1 >= lo and c0 <= hi then
            return true
        end
    end
    return false
end

-- Subdivides only ribbon segments straddling a morphing pulse wavefront so rail radius
-- glides smoothly across sparse route vertices instead of stutter-stepping per sample.
local function projectMorphingRibbonRuns(
    view, sideSign, ptsX, ptsY, ptsZ, alphas, blends, hardOcc, occEdges, ghostMult,
    samples, n, refX, refY, zOffset, sRibR, pRibR, pDRib, pRampRib,
    hasWorldPulse, hasRibNear, ribNearLo, ribNearHi, masterOp, isDriving, backFade
)
    runCount = 0
    runPts = 0
    runCurStart = 0
    local baseStep = isDriving and 0.16 or 0.08
    local radSpan = pRibR - sRibR
    local absRadSpan = math_abs(radSpan)
    local camX, camY = view.origin.x, view.origin.y
    local pxPerM = view.h / (2.0 * view.tanHalfFov)

    for i = 1, n - 1 do
        local a0, a1 = alphas[i], alphas[i + 1]
        if a0 > 0.008 or a1 > 0.008 then
            local ax, ay, az = ptsX[i], ptsY[i], ptsZ[i]
            local bx, by, bz = ptsX[i + 1], ptsY[i + 1], ptsZ[i + 1]
            if ax and bx then
                local pb0 = blends[i] or 0.0
                local pb1 = blends[i + 1] or 0.0
                local sp0, sp1 = samples[i], samples[i + 1]
                local s0, s1 = sp0.s, sp1.s
                local tEdge = occEdges and occEdges[i] or nil
                local segArc = math_abs((sp1.arc or s1) - (sp0.arc or s0))
                local nearHit = hasWorldPulse and hasRibNear
                    and segOverlapsNearBand(sp0, sp1, sp0.z + zOffset, sp1.z + zOffset, refX, refY, ribNearLo, ribNearHi)
                local dcx = sp0.x - camX
                local dcy = sp0.y - camY
                local dCam = math_sqrt(dcx * dcx + dcy * dcy)
                if dCam < 4.0 then dCam = 4.0 end
                local distScale = dCam * (1.0 / 18.0)
                if distScale < 1.0 then distScale = 1.0 elseif distScale > 6.0 then distScale = 6.0 end
                local effStep = baseStep * distScale
                local dPb = math_abs(pb1 - pb0)
                local overFront = segOverlapsPulseFront(s0, s1, sp0.arc, sp1.arc)
                local morphPx = absRadSpan * (overFront and 1.0 or dPb) * (pxPerM / dCam)
                local pulseHit = (morphPx >= 0.75) and (overFront or dPb > 0.035)
                local needsSub = (not tEdge) and segArc > effStep * 1.25 and (pulseHit or nearHit)

                if needsSub then
                    local subN = pulseHit and math_floor(segArc / effStep + 0.5) or 8
                    if subN < 2 then subN = 2 elseif subN > 16 then subN = 16 end
                    local invSub = 1.0 / subN
                    local smR0, smR1 = sRibSmRaw[i] or 0.0, sRibSmRaw[i + 1] or 0.0
                    local occ0, occ1 = sRibOcc[i] or 1.0, sRibOcc[i + 1] or 1.0
                    local nx0, ny0 = sRibNx[i] or 1.0, sRibNy[i] or 0.0
                    local nx1, ny1 = sRibNx[i + 1] or nx0, sRibNy[i + 1] or ny0
                    local arc0, arc1 = sp0.arc, sp1.arc
                    local cz0, cz1 = sp0.z + zOffset, sp1.z + zOffset

                    local px0, py0, pz0, pa0, ppb0, ps0 = ax, ay, az, a0, pb0, s0
                    for step = 1, subN do
                        local px1, py1, pz1, pa1, ppb1, ps1
                        if step == subN then
                            px1, py1, pz1, pa1, ppb1, ps1 = bx, by, bz, a1, pb1, s1
                        else
                            local t = step * invSub
                            local sx = sp0.x + (sp1.x - sp0.x) * t
                            local sy = sp0.y + (sp1.y - sp0.y) * t
                            local sz = cz0 + (cz1 - cz0) * t
                            ps1 = s0 + (s1 - s0) * t
                            local arcV = (arc0 and arc1) and (arc0 + (arc1 - arc0) * t) or nil
                            local smRaw = (ps1 <= -backFade) and 0.0 or (smR0 + (smR1 - smR0) * t)
                            local sm = smRaw
                            if hasWorldPulse and hasRibNear and sm > 0.0 then
                                local ddx, ddy = sx - refX, sy - refY
                                local dNear
                                if curRefZ then
                                    local ddz = sz - curRefZ
                                    dNear = math_sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
                                else
                                    dNear = math_sqrt(ddx * ddx + ddy * ddy)
                                end
                                sm = sm * smoothstep(ribNearLo, ribNearHi, dNear)
                            end
                            local pm, pmEnv = evalPulseScalar(ps1, arcV, pDRib, pRampRib, false, backFade)
                            local occV = occ0 + (occ1 - occ0) * t
                            pa1, ppb1 = evalLayerAlpha(sm, pm, pmEnv, occV, masterOp)
                            if pa1 <= 0.008 then
                                ppb1 = (pmEnv > 0.0) and pmEnv or (a1 > a0 and pb1 or pb0)
                            end

                            local rnx = nx0 + (nx1 - nx0) * t
                            local rny = ny0 + (ny1 - ny0) * t
                            local rnl = math_sqrt(rnx * rnx + rny * rny)
                            if rnl > 1e-4 then rnx, rny = rnx / rnl, rny / rnl else rnx, rny = nx0, ny0 end
                            local rad = sRibR + radSpan * ppb1
                            px1 = sx + sideSign * rnx * rad
                            py1 = sy + sideSign * rny * rad
                            pz1 = sz
                        end
                        if pa0 > 0.008 or pa1 > 0.008 then
                            pushRunSeg(view, px0, py0, pz0, px1, py1, pz1, pa0, pa1, ppb0, ppb1, ps0, ps1, refX, refY)
                        else
                            flushRun()
                        end
                        px0, py0, pz0, pa0, ppb0, ps0 = px1, py1, pz1, pa1, ppb1, ps1
                    end
                elseif tEdge then
                    local occ0 = hardOcc[i] == true
                    local occ1 = hardOcc[i + 1] == true
                    if occ0 ~= occ1 then
                        local mult0 = occ0 and ghostMult or 1.0
                        local mult1 = occ1 and ghostMult or 1.0
                        local base0 = (mult0 > 1e-4) and (a0 / mult0) or 0.0
                        local base1 = (mult1 > 1e-4) and (a1 / mult1) or 0.0
                        if mult0 <= 1e-4 then base0 = base1 end
                        if mult1 <= 1e-4 then base1 = base0 end
                        local baseEdge = lerp(base0, base1, tEdge)
                        local aBefore = baseEdge * mult0
                        local aAfter  = baseEdge * mult1
                        local pbEdge  = lerp(pb0, pb1, tEdge)
                        local sEdge   = (s0 and s1) and lerp(s0, s1, tEdge) or nil
                        local ex = lerp(ax, bx, tEdge)
                        local ey = lerp(ay, by, tEdge)
                        local ez = lerp(az, bz, tEdge)
                        if a0 > 0.008 or aBefore > 0.008 then
                            pushRunSeg(view, ax, ay, az, ex, ey, ez, a0, aBefore, pb0, pbEdge, s0, sEdge, refX, refY)
                        end
                        flushRun()
                        if aAfter > 0.008 or a1 > 0.008 then
                            pushRunSeg(view, ex, ey, ez, bx, by, bz, aAfter, a1, pbEdge, pb1, sEdge, s1, refX, refY)
                        end
                    else
                        pushRunSeg(view, ax, ay, az, bx, by, bz, a0, a1, pb0, pb1, s0, s1, refX, refY)
                    end
                else
                    pushRunSeg(view, ax, ay, az, bx, by, bz, a0, a1, pb0, pb1, s0, s1, refX, refY)
                end
            else
                flushRun()
            end
        else
            flushRun()
        end
    end
    flushRun()
    return runCount
end

local function computePolyNormals(pStart, pEnd)
    local n = pEnd - pStart + 1
    if n < 2 then return end
    for idx = pStart, pEnd do
        local nx, ny, mScale = 0.0, -1.0, 1.0
        if idx == pStart then
            local dx = polyX[pStart + 1] - polyX[pStart]
            local dy = polyY[pStart + 1] - polyY[pStart]
            local l = math_sqrt(dx * dx + dy * dy)
            if l > 1e-4 then nx, ny = -dy / l, dx / l end
        elseif idx == pEnd then
            local dx = polyX[pEnd] - polyX[pEnd - 1]
            local dy = polyY[pEnd] - polyY[pEnd - 1]
            local l = math_sqrt(dx * dx + dy * dy)
            if l > 1e-4 then nx, ny = -dy / l, dx / l end
        else
            local e1x = polyX[idx] - polyX[idx - 1]
            local e1y = polyY[idx] - polyY[idx - 1]
            local l1 = math_sqrt(e1x * e1x + e1y * e1y)
            local e2x = polyX[idx + 1] - polyX[idx]
            local e2y = polyY[idx + 1] - polyY[idx]
            local l2 = math_sqrt(e2x * e2x + e2y * e2y)
            if l1 > 1e-4 then e1x, e1y = e1x / l1, e1y / l1 else e1x, e1y = 1.0, 0.0 end
            if l2 > 1e-4 then e2x, e2y = e2x / l2, e2y / l2 else e2x, e2y = e1x, e1y end
            local n1x, n1y = -e1y, e1x
            local n2x, n2y = -e2y, e2x
            local bx, by = n1x + n2x, n1y + n2y
            local bl = math_sqrt(bx * bx + by * by)
            if bl > 1e-4 then
                bx, by = bx / bl, by / bl
                local denom = bx * n1x + by * n1y
                mScale = (denom > 0.50) and math_min(1.0 / denom, 1.45) or 1.25
                nx, ny = bx, by
            else
                nx, ny = n1x, n1y
            end
        end
        polyNx[idx] = nx * mScale
        polyNy[idx] = ny * mScale
    end
end

-- Module-level fade parameters read by evalVertexFade (reduces live registers in Bezier loops).
local fadeIntervals = nil
local fadeOccCount = 0
local fadeOccFade = 0.0
local fadeGhostMult = 0.0
local fadeHasNear = false
local fadeNearLo = 0.0
local fadeNearHi = 0.0

local function evalVertexFade(sVal, dhVal)
    local k = 1.0
    if fadeOccCount > 0 and sVal ~= nil then
        k = k * evalOccMult(sVal, fadeIntervals, fadeOccCount, fadeOccFade, fadeGhostMult)
    end
    if fadeHasNear and dhVal ~= nil then
        k = k * smoothstep(fadeNearLo, fadeNearHi, dhVal)
    end
    return k
end

-- Subdivides projected runs [1..runCount] into flat dense Bezier polylines in polyX..polyNy.
local function buildDensePolysFromRuns(rc, occIntervals, occCount, occFade, ghostMult, hasNear, nearLo, nearHi)
    fadeIntervals = occIntervals
    fadeOccCount = occCount
    fadeOccFade = occFade
    fadeGhostMult = ghostMult
    fadeHasNear = hasNear
    fadeNearLo = nearLo
    fadeNearHi = nearHi

    local polyCount = 0
    local pCursor = 0
    local hasFade = (occCount > 0) or hasNear

    for r = 1, rc do
        local rStart = runStarts[r]
        local rEnd = runEnds[r]
        local m = rEnd - rStart + 1
        if m >= 2 then
            local pStart = pCursor + 1
            pCursor = pStart
            local m0 = hasFade and evalVertexFade(runS[rStart], runDh[rStart]) or 1.0
            polyX[pCursor]  = runX[rStart]
            polyY[pCursor]  = runY[rStart]
            polyD[pCursor]  = runD[rStart]
            polyA[pCursor]  = runA[rStart] * m0
            polyPb[pCursor] = runPb[rStart]

            if m == 2 then
                local i1, i2 = rStart, rStart + 1
                local steps = 1
                if hasFade then
                    local m2 = evalVertexFade(runS[i2], runDh[i2])
                    if math_abs(m0 - m2) > 0.02 then steps = 8 end
                end
                local x1, y1, d1, a1, pb1, s1, dh1 = runX[i1], runY[i1], runD[i1], runA[i1], runPb[i1], runS[i1], runDh[i1]
                local x2, y2, d2, a2, pb2, s2, dh2 = runX[i2], runY[i2], runD[i2], runA[i2], runPb[i2], runS[i2], runDh[i2]
                for step = 1, steps do
                    local t = step / steps
                    local sVal = (s1 and s2) and (s1 + (s2 - s1) * t) or nil
                    local dhVal = (dh1 and dh2) and (dh1 + (dh2 - dh1) * t) or nil
                    local mk = hasFade and evalVertexFade(sVal, dhVal) or 1.0
                    pCursor = pCursor + 1
                    polyX[pCursor]  = x1 + (x2 - x1) * t
                    polyY[pCursor]  = y1 + (y2 - y1) * t
                    polyD[pCursor]  = d1 + (d2 - d1) * t
                    polyA[pCursor]  = (a1 + (a2 - a1) * t) * mk
                    polyPb[pCursor] = pb1 + (pb2 - pb1) * t
                end
            else
                local prevFade = m0
                for k = rStart, rEnd - 1 do
                    local i0 = (k > rStart) and (k - 1) or rStart
                    local i1 = k
                    local i2 = k + 1
                    local i3 = (k + 2 <= rEnd) and (k + 2) or rEnd

                    local x1, y1 = runX[i1], runY[i1]
                    local x2, y2 = runX[i2], runY[i2]
                    local segDx, segDy = x2 - x1, y2 - y1
                    local segLen = math_sqrt(segDx * segDx + segDy * segDy)

                    local h1x = (x2 - runX[i0]) * (1.0 / 6.0)
                    local h1y = (y2 - runY[i0]) * (1.0 / 6.0)
                    local h2x = (runX[i3] - x1) * (1.0 / 6.0)
                    local h2y = (runY[i3] - y1) * (1.0 / 6.0)
                    local maxH = segLen * 0.45
                    local l1 = math_sqrt(h1x * h1x + h1y * h1y)
                    if l1 > maxH and l1 > 1e-4 then
                        local sc = maxH / l1
                        h1x, h1y = h1x * sc, h1y * sc
                    end
                    local l2 = math_sqrt(h2x * h2x + h2y * h2y)
                    if l2 > maxH and l2 > 1e-4 then
                        local sc = maxH / l2
                        h2x, h2y = h2x * sc, h2y * sc
                    end
                    local c1x, c1y = x1 + h1x, y1 + h1y
                    local c2x, c2y = x2 - h2x, y2 - h2y

                    local maxDev = 0.0
                    local steps = 1
                    if segLen > 2.0 then
                        local ux, uy = segDx / segLen, segDy / segLen
                        local dev1 = math_abs((c1x - x1) * (-uy) + (c1y - y1) * ux)
                        local dev2 = math_abs((c2x - x1) * (-uy) + (c2y - y1) * ux)
                        maxDev = dev1 > dev2 and dev1 or dev2
                        if maxDev < 0.20 then
                            steps = 1
                        elseif maxDev < 0.85 then
                            steps = 4
                        elseif maxDev < 2.2 then
                            steps = 6
                        else
                            steps = 8
                        end
                    end

                    local s1, s2 = runS[i1], runS[i2]
                    local dh1, dh2 = runDh[i1], runDh[i2]
                    local a1, a2 = runA[i1], runA[i2]
                    local pb1, pb2 = runPb[i1], runPb[i2]

                    if steps == 1 and (math_abs(a1 - a2) > 0.08 or math_abs(pb1 - pb2) > 0.08) then
                        steps = 2
                    end

                    if hasFade then
                        local m2 = evalVertexFade(s2, dh2)
                        if steps < 8 then
                            local sMid = (s1 and s2) and ((s1 + s2) * 0.5) or nil
                            local dhMid = (dh1 and dh2) and ((dh1 + dh2) * 0.5) or nil
                            local mM = evalVertexFade(sMid, dhMid)
                            if math_abs(prevFade - m2) > 0.02 or math_abs(prevFade - mM) > 0.02 or math_abs(m2 - mM) > 0.02 then
                                local fadeSteps = math_floor(segLen * 0.34 + 0.5)
                                if fadeSteps < 2 then fadeSteps = 2 elseif fadeSteps > 8 then fadeSteps = 8 end
                                if fadeSteps > steps then steps = fadeSteps end
                            end
                        end
                        prevFade = m2
                    end

                    local d1, d2 = runD[i1], runD[i2]
                    local dMid = (d1 + d2) * 0.5
                    local minDist2 = (dMid > 60.0 and maxDev < 0.5) and 4.0 or 1.44
                    local isLastSeg = (k == rEnd - 1)

                    if steps == 1 then
                        local a2F = a2 * prevFade
                        local isCollin = false
                        if segLen > 2.0 and maxDev < 0.05
                            and math_abs(a2F - polyA[pCursor]) < 0.04
                            and math_abs(pb2 - polyPb[pCursor]) < 0.04 then
                            local ax, ay = x2 - polyX[pCursor], y2 - polyY[pCursor]
                            local bx, by = runX[i3] - x2, runY[i3] - y2
                            local la2, lb2 = ax * ax + ay * ay, bx * bx + by * by
                            if la2 > 1e-4 and lb2 > 1e-4 then
                                local dot = ax * bx + ay * by
                                isCollin = (dot > 0.0) and (dot * dot >= 0.997 * la2 * lb2)
                            end
                        end
                        if isCollin then
                            if dMid > 100.0 then
                                minDist2 = 36.0
                            elseif dMid > 55.0 then
                                minDist2 = 20.25
                            elseif dMid > 20.0 then
                                minDist2 = 9.0
                            else
                                minDist2 = 2.25
                            end
                        end
                        local ddx = x2 - polyX[pCursor]
                        local ddy = y2 - polyY[pCursor]
                        if (ddx * ddx + ddy * ddy) >= minDist2 or isLastSeg then
                            pCursor = pCursor + 1
                            polyX[pCursor]  = x2
                            polyY[pCursor]  = y2
                            polyD[pCursor]  = d2
                            polyA[pCursor]  = a2F
                            polyPb[pCursor] = pb2
                        end
                    else
                        local invSteps = 1.0 / steps
                        for step = 1, steps do
                            local t = step * invSteps
                            local mt = 1.0 - t
                            local mt2 = mt * mt
                            local t2 = t * t
                            local nx = mt2 * mt * x1 + 3.0 * mt2 * t * c1x + 3.0 * mt * t2 * c2x + t2 * t * x2
                            local ny = mt2 * mt * y1 + 3.0 * mt2 * t * c1y + 3.0 * mt * t2 * c2y + t2 * t * y2
                            local ddx = nx - polyX[pCursor]
                            local ddy = ny - polyY[pCursor]
                            if (ddx * ddx + ddy * ddy) >= minDist2 or (isLastSeg and step == steps) then
                                local mk = 1.0
                                if hasFade then
                                    if step == steps then
                                        mk = prevFade
                                    else
                                        local sVal = (s1 and s2) and (s1 + (s2 - s1) * t) or nil
                                        local dhVal = (dh1 and dh2) and (dh1 + (dh2 - dh1) * t) or nil
                                        mk = evalVertexFade(sVal, dhVal)
                                    end
                                end
                                pCursor = pCursor + 1
                                polyX[pCursor]  = nx
                                polyY[pCursor]  = ny
                                polyD[pCursor]  = d1 + (d2 - d1) * t
                                polyA[pCursor]  = (a1 + (a2 - a1) * t) * mk
                                polyPb[pCursor] = pb1 + (pb2 - pb1) * t
                            end
                        end
                    end
                end
            end

            if (pCursor - pStart + 1) >= 2 then
                computePolyNormals(pStart, pCursor)
                polyCount = polyCount + 1
                polyStarts[polyCount] = pStart
                polyEnds[polyCount] = pCursor
            else
                pCursor = pStart - 1
            end
        end
    end

    return polyCount
end

local function segIntersect2D(ax, ay, bx, by, cx, cy, dx, dy)
    local r1x, r1y = bx - ax, by - ay
    local r2x, r2y = dx - cx, dy - cy
    local denom = r1x * r2y - r1y * r2x
    if math_abs(denom) < 1e-5 then return nil end
    local qpx, qpy = cx - ax, cy - ay
    local t = (qpx * r2y - qpy * r2x) / denom
    local u = (qpx * r1y - qpy * r1x) / denom
    if t >= -0.05 and t <= 1.05 and u >= -0.05 and u <= 1.05 then
        if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        return ax + r1x * t, ay + r1y * t
    end
    return nil
end

-- Collapses parallel-curve swallowtail loops on offset strip edge (ex[1..n], ey[1..n]).
local function collapseSwallowtails(pStart, n, ex, ey)
    if n < 3 then return end
    local dev = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.beam_swallow) end
    local off = pStart - 1
    local i = 1
    local checks = 0
    local maxChecks = 240
    while i <= n - 1 do
        local tx = polyX[off + i + 1] - polyX[off + i]
        local ty = polyY[off + i + 1] - polyY[off + i]
        if (ex[i + 1] - ex[i]) * tx + (ey[i + 1] - ey[i]) * ty < 0.0 then
            local s = i
            local e = i + 1
            while e < n do
                local ntx = polyX[off + e + 1] - polyX[off + e]
                local nty = polyY[off + e + 1] - polyY[off + e]
                if (ex[e + 1] - ex[e]) * ntx + (ey[e + 1] - ey[e]) * nty < 0.0 then
                    e = e + 1
                else
                    break
                end
            end
            local bestA, bestB, mx, my = nil, nil, nil, nil
            if checks < maxChecks then
                local maxWin = 14
                local loMin = (s - maxWin > 1) and (s - maxWin) or 1
                local hiMax = (e + maxWin < n - 1) and (e + maxWin) or (n - 1)
                local bestDist = 1e9
                for a = s - 1, loMin, -1 do
                    local da = (s - 1) - a
                    if da >= bestDist or checks >= maxChecks then break end
                    for b = e, hiMax do
                        local dSum = da + (b - e)
                        if dSum >= bestDist or checks >= maxChecks then break end
                        checks = checks + 1
                        local ix, iy = segIntersect2D(ex[a], ey[a], ex[a + 1], ey[a + 1], ex[b], ey[b], ex[b + 1], ey[b + 1])
                        if ix then
                            bestA, bestB, mx, my = a, b, ix, iy
                            bestDist = dSum
                            break
                        end
                    end
                end
            end
            if bestA then
                for k = bestA + 1, bestB do
                    ex[k] = mx
                    ey[k] = my
                end
                i = bestB + 1
            else
                local px, py = (ex[s] + ex[e]) * 0.5, (ey[s] + ey[e]) * 0.5
                for k = s, e do
                    ex[k] = px
                    ey[k] = py
                end
                i = e + 1
            end
        else
            i = i + 1
        end
    end
    if dev then dev.scopeEnd(dev.SLOT.beam_swallow) end
end

-- Emits a mitered quad/triangle strip from stHw[1..n] (half-widths) and stA[1..n] (alphas).
local function emitMiteredStrip(list, pStart, n, r, g, b)
    if n < 2 then return end

    -- Trim to the active visible vertex span so fading/LOD strips skip inactive tails.
    local firstSeg, lastSeg = 0, 0
    for i = 1, n - 1 do
        if (stA[i] + stA[i + 1]) > 0.008 and (stHw[i] > 0.05 or stHw[i + 1] > 0.05) then
            if firstSeg == 0 then firstSeg = i end
            lastSeg = i
        end
    end
    if firstSeg == 0 then return end

    local vStart = firstSeg
    local spanN = (lastSeg + 1) - vStart + 1
    local subPStart = pStart + vStart - 1
    local off = subPStart - 1
    local srcOff = vStart - 1
    local maxHw = 0.0
    for j = 1, spanN do
        local idx = off + j
        local px, py = polyX[idx], polyY[idx]
        local hw = stHw[srcOff + j]
        if hw > maxHw then maxHw = hw end
        local ox = polyNx[idx] * hw
        local oy = polyNy[idx] * hw
        stLx[j] = px + ox
        stLy[j] = py + oy
        stRx[j] = px - ox
        stRy[j] = py - oy
    end

    if maxHw >= 1.8 then
        collapseSwallowtails(subPStart, spanN, stLx, stLy)
        collapseSwallowtails(subPStart, spanN, stRx, stRy)
    end

    local track = Perf.enabled
    local emitted = 0
    for j = 1, spanN - 1 do
        local si = srcOff + j
        local a = (stA[si] + stA[si + 1]) * 0.5
        if a > 0.004 and (stHw[si] > 0.05 or stHw[si + 1] > 0.05) then
            local col = abgrRGB(r, g, b, a)
            if col ~= 0 then
                local dlx, dly = stLx[j + 1] - stLx[j], stLy[j + 1] - stLy[j]
                local drx, dry = stRx[j + 1] - stRx[j], stRy[j + 1] - stRy[j]
                local sameL = (dlx * dlx + dly * dly) < 0.04
                local sameR = (drx * drx + dry * dry) < 0.04
                if sameL and sameR then
                    -- Collapsed zero-area segment
                elseif sameR then
                    ImGui.ImDrawListAddTriangleFilled(list,
                        stLx[j], stLy[j], stRx[j], stRy[j], stLx[j + 1], stLy[j + 1], col)
                    if track then emitted = emitted + 1 end
                elseif sameL then
                    ImGui.ImDrawListAddTriangleFilled(list,
                        stLx[j], stLy[j], stRx[j], stRy[j], stRx[j + 1], stRy[j + 1], col)
                    if track then emitted = emitted + 1 end
                else
                    ImGui.ImDrawListAddQuadFilled(list,
                        stLx[j], stLy[j], stRx[j], stRy[j],
                        stRx[j + 1], stRy[j + 1], stLx[j + 1], stLy[j + 1], col)
                    if track then emitted = emitted + 1 end
                end
            end
        end
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
end

-- Uses AddLine below 2.4px and switches to mitered quads when wider to prevent corner notches.
-- Reads full widths in stHw[1..n] (converted to half-widths if mitered) and alphas in stA[1..n].
local function emitFilamentPoly(list, pStart, n, maxW, r, g, b)
    if n < 2 or maxW <= 0.1 then return end
    if maxW > 2.4 then
        for i = 1, n do
            local hw = stHw[i] * 0.5
            stHw[i] = hw >= 0.05 and hw or 0.0
        end
        emitMiteredStrip(list, pStart, n, r, g, b)
        return
    end

    local off = pStart - 1
    local track = Perf.enabled
    local emitted = 0
    for i = 1, n - 1 do
        local a = (stA[i] + stA[i + 1]) * 0.5
        local w = (stHw[i] + stHw[i + 1]) * 0.5
        if a > 0.004 and w > 0.1 then
            local col = abgrRGB(r, g, b, a)
            if col ~= 0 then
                local i1 = off + i
                local i2 = i1 + 1
                ImGui.ImDrawListAddLine(list, polyX[i1], polyY[i1], polyX[i2], polyY[i2], col, w)
                if track then emitted = emitted + 1 end
            end
        end
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
end

local function drawShellPolys(list, polyCount, r, g, b, sShellW, pShellW, sShellL, pShellL, refPx, shellMinPx, shellMaxPx)
    local sr, sg, sb = brightenRGB(r, g, b, 0.04)
    local maxCapBase = shellMaxPx * 1.8
    local wA2 = SHELL_AWEIGHT[2]
    local wA4 = SHELL_AWEIGHT[4]

    for p = 1, polyCount do
        local pStart = polyStarts[p]
        local pEnd = polyEnds[p]
        local n = pEnd - pStart + 1
        local off = pStart - 1
        local anyVis = false
        local maxBaseW = 0.0

        -- Precompute base width and base alpha once per vertex for concentric shell strips.
        for i = 1, n do
            local idx = off + i
            local pb = polyPb[idx]
            local wParam = sShellW + (pShellW - sShellW) * pb
            local lParam = sShellL + (pShellL - sShellL) * pb
            if wParam <= 0.01 or lParam <= 0.01 then
                shBaseHw[i] = 0.0
                shBaseA[i] = 0.0
            else
                local a = polyA[idx]
                local d = polyD[idx]
                local ca = a < 0.0 and 0.0 or (a > 1.0 and 1.0 or a)
                local depth = d > 1.2 and d or 1.2
                local ppx = (refPx / depth) * (0.24 + 0.76 * ca) * 0.85
                if ppx < shellMinPx then ppx = shellMinPx elseif ppx > shellMaxPx then ppx = shellMaxPx end
                local bw = ppx * wParam
                if bw > maxCapBase then bw = maxCapBase end
                shBaseHw[i] = bw
                if bw > maxBaseW then maxBaseW = bw end
                local ba = a * smoothstep(0.0, 0.25, wParam) * lParam
                shBaseA[i] = ba
                if ba > 0.001 then anyVis = true end
            end
        end

        -- Smoothly fold intermediate strips 2 & 4 into {1, 3, 5} over 10..15 px (conserves radial energy within ~2%).
        if anyVis then
            for L = 1, SHELL_COUNT do
                if not ((L == 2 or L == 4) and maxBaseW <= 10.0) then
                    local wFrac = SHELL_WFRAC[L]
                    local aWeight = SHELL_AWEIGHT[L]
                    for i = 1, n do
                        local bw = shBaseHw[i]
                        local hw = bw * wFrac * 0.5
                        stHw[i] = hw >= 0.05 and hw or 0.0
                        local ba = shBaseA[i]
                        local a = ba * aWeight
                        if a < 0.0 then a = 0.0 elseif a > 0.22 then a = 0.22 end
                        if bw < 15.0 and a > 0.0 then
                            local t5 = smoothstep(10.0, 15.0, bw)
                            if L == 2 or L == 4 then
                                a = a * t5
                            else
                                local k = 1.0 - t5
                                if L == 1 then
                                    local a2 = ba * wA2
                                    if a2 > 0.22 then a2 = 0.22 end
                                    a = 1.0 - (1.0 - a) * (1.0 - k * a2 * 0.30)
                                elseif L == 3 then
                                    local a2 = ba * wA2
                                    if a2 > 0.22 then a2 = 0.22 end
                                    local a4 = ba * wA4
                                    if a4 > 0.22 then a4 = 0.22 end
                                    a = 1.0 - (1.0 - a) * (1.0 - k * a2 * 0.70) * (1.0 - k * a4 * 0.50)
                                else
                                    local a4 = ba * wA4
                                    if a4 > 0.22 then a4 = 0.22 end
                                    a = 1.0 - (1.0 - a) * (1.0 - k * a4 * 0.50)
                                end
                            end
                        end
                        stA[i] = a
                    end
                    emitMiteredStrip(list, pStart, n, sr, sg, sb)
                end
            end
        end
    end
end

local function drawCorePolys(list, polyCount, r, g, b, sCoreW, pCoreW, sCoreL, pCoreL, refPx, coreLo, coreHi)
    local maxLum = sCoreL > pCoreL and sCoreL or pCoreL
    local maxOver = maxLum > 1.0 and (maxLum - 1.0) or 0.0
    local cr, cg, cb = brightenRGB(r, g, b, clamp(0.14 + maxOver * 0.65, 0.14, 0.85))
    local wantHot = maxOver > 0.02
    local hr, hg, hb
    if wantHot then
        hr, hg, hb = brightenRGB(r, g, b, clamp(0.62 + maxOver * 0.45, 0.62, 0.96))
    end

    for p = 1, polyCount do
        local pStart = polyStarts[p]
        local pEnd = polyEnds[p]
        local n = pEnd - pStart + 1
        local off = pStart - 1
        local maxW = 0.0

        for i = 1, n do
            local idx = off + i
            local pb = polyPb[idx]
            local wParam = sCoreW + (pCoreW - sCoreW) * pb
            local lParam = sCoreL + (pCoreL - sCoreL) * pb
            if wParam <= 0.01 then
                stHw[i] = 0.0
                stA[i] = 0.0
            else
                local a = polyA[idx]
                local d = polyD[idx]
                local ca = a < 0.0 and 0.0 or (a > 1.0 and 1.0 or a)
                local depth = d > 1.2 and d or 1.2
                local base = (refPx / depth) * (0.24 + 0.76 * ca) * 0.115
                if base < coreLo then base = coreLo elseif base > coreHi then base = coreHi end
                local minW = 0.45 * (wParam < 1.0 and wParam or 1.0)
                local w = clamp(base * wParam, minW, 11.0)
                stHw[i] = w
                if w > maxW then maxW = w end
                if lParam <= 0.01 then
                    stA[i] = 0.0
                else
                    local lm = lParam < 1.0 and lParam or 1.0
                    stA[i] = clamp(a * 0.95 * lm, 0.0, 1.0)
                end
            end
        end

        -- Save full widths for optional white-hot inner pass before emitFilamentPoly mutates stHw.
        if wantHot and maxW > 0.2 then
            for i = 1, n do shBaseHw[i] = stHw[i] end
        end

        emitFilamentPoly(list, pStart, n, maxW, cr, cg, cb)

        if wantHot and maxW > 0.2 then
            local hotMaxW = 0.0
            for i = 1, n do
                local idx = off + i
                local pb = polyPb[idx]
                local lParam = sCoreL + (pCoreL - sCoreL) * pb
                local ov = lParam - 1.0
                local cw = shBaseHw[i]
                if ov > 0.02 and cw > 0.2 then
                    local hw = cw * 0.50
                    if hw < 0.75 then hw = 0.75 end
                    stHw[i] = hw
                    if hw > hotMaxW then hotMaxW = hw end
                    stA[i] = clamp(polyA[idx] * ov * 1.35, 0.0, 0.94)
                else
                    stHw[i] = 0.0
                    stA[i] = 0.0
                end
            end
            emitFilamentPoly(list, pStart, n, hotMaxW, hr, hg, hb)
        end
    end
end

local function drawRibbonPolys(list, polyCount, r, g, b, sRibW, pRibW, sRibL, pRibL, refPx, ribLo, ribHi)
    local maxRibLum = sRibL > pRibL and sRibL or pRibL
    local maxOver = maxRibLum > 1.0 and (maxRibLum - 1.0) or 0.0
    local rr, rg, rb = brightenRGB(r, g, b, clamp(0.12 + maxOver * 0.60, 0.12, 0.82))

    for p = 1, polyCount do
        local pStart = polyStarts[p]
        local pEnd = polyEnds[p]
        local n = pEnd - pStart + 1
        local off = pStart - 1
        local maxCoreW = 0.0
        local maxGlowA = 0.0
        local maxGlowHw = 0.0
        local anyVis = false

        for i = 1, n do
            local idx = off + i
            local pb = polyPb[idx]
            local wParam = sRibW + (pRibW - sRibW) * pb
            local lParam = sRibL + (pRibL - sRibL) * pb
            if wParam <= 0.01 or lParam <= 0.01 then
                shBaseHw[i] = 0.0
                stHw[i] = 0.0
                stA[i] = 0.0
                shBaseA[i] = 0.0
            else
                local a = polyA[idx]
                local d = polyD[idx]
                local ca = a < 0.0 and 0.0 or (a > 1.0 and 1.0 or a)
                local depth = d > 1.2 and d or 1.2
                local base = (refPx / depth) * (0.24 + 0.76 * ca) * 0.085
                if base < ribLo then base = ribLo elseif base > ribHi then base = ribHi end
                local minW = 0.45 * (wParam < 1.0 and wParam or 1.0)
                local cw = clamp(base * wParam, minW, 8.5)
                shBaseHw[i] = cw
                if cw > maxCoreW then maxCoreW = cw end
                local gw = cw > 0.1 and (cw * 1.2) or 0.0 -- half-width of (cw * 2.4)
                local glowHw = gw >= 0.05 and gw or 0.0
                local glowA = clamp(a * 0.11 * lParam, 0.0, 0.20)
                stHw[i] = glowHw
                stA[i] = glowA
                if glowHw > maxGlowHw then maxGlowHw = glowHw end
                if glowA > maxGlowA then maxGlowA = glowA end
                shBaseA[i] = clamp(a * 0.62 * lParam, 0.0, 0.96)
                anyVis = true
            end
        end

        if anyVis then
            if maxGlowA > 0.006 and maxGlowHw >= 0.75 then
                emitMiteredStrip(list, pStart, n, r, g, b)
            end
            for i = 1, n do
                stHw[i] = shBaseHw[i]
                stA[i] = shBaseA[i]
            end
            emitFilamentPoly(list, pStart, n, maxCoreW, rr, rg, rb)
        end
    end
end

local function resolveNearParams(ignoreNear, effOffset, nf)
    if ignoreNear then return false, 0.0, 0.0 end
    if effOffset <= 0.01 and nf <= 0.05 then
        return true, 0.10, 0.45
    end
    local ramp = (nf <= 0.05) and 0.45 or nf
    return true, effOffset, effOffset + ramp
end

-- Draws Core (center line), Shell (concentric glow strips), and Ribbon (twin outer rails),
-- blending per-sample between steady-state and pulse masks.
function Render.drawSplineBeam(list, view, samples, opts)
    local n = #samples
    if n < 2 or not opts or not opts.profile then return end

    local steadyMaskFn = opts.steadyMaskFn
    local pulseMaskFn = opts.pulseMaskFn
    if not (steadyMaskFn or pulseMaskFn) then return end

    local profile = opts.profile
    local isDriving = opts.isDriving
    local visMult = clamp(opts.alphaMult == nil and 1.0 or opts.alphaMult, 0.0, 1.0)
    if visMult <= 0.005 then return end

    local expMult = clamp(opts.lumBoost or 1.0, 0.5, 1.65)
    local sepLum = (profile.separateLayerLuminosity == true)
    local sharedSL = clamp((profile.steadyLuminosity == nil and (isDriving and 0.75 or 0.60) or profile.steadyLuminosity) * expMult, 0.0, 1.6)
    local sharedPL = clamp((profile.pulseLuminosity == nil and (isDriving and 1.10 or 1.00) or profile.pulseLuminosity) * expMult, 0.0, 1.6)

    local sCoreW = clamp(profile.coreWidth == nil and 1.0 or profile.coreWidth, 0.0, 4.0)
    local sCoreL = sepLum and clamp((profile.coreLuminosity == nil and 0.90 or profile.coreLuminosity) * expMult, 0.0, 1.6) or sharedSL
    local pCoreW = clamp(profile.pulseCoreWidth == nil and 1.30 or profile.pulseCoreWidth, 0.0, 4.0)
    local pCoreL = sepLum and clamp((profile.pulseCoreLuminosity == nil and 1.15 or profile.pulseCoreLuminosity) * expMult, 0.0, 1.6) or sharedPL

    local sShellW = clamp(profile.shellWidth == nil and 0.45 or profile.shellWidth, 0.0, 4.0)
    local sShellL = sepLum and clamp((profile.shellLuminosity == nil and 0.50 or profile.shellLuminosity) * expMult, 0.0, 1.6) or sharedSL
    local pShellW = clamp(profile.pulseShellWidth == nil and 1.10 or profile.pulseShellWidth, 0.0, 4.0)
    local pShellL = sepLum and clamp((profile.pulseShellLuminosity == nil and 1.00 or profile.pulseShellLuminosity) * expMult, 0.0, 1.6) or sharedPL

    local sRibW = clamp(profile.ribbonWidth == nil and (isDriving and 0.80 or 0.0) or profile.ribbonWidth, 0.0, 4.0)
    local sRibR = clamp(profile.ribbonRadius == nil and (isDriving and 0.58 or 0.22) or profile.ribbonRadius, 0.04, 3.0)
    local sRibL = sepLum and clamp((profile.ribbonLuminosity == nil and 0.65 or profile.ribbonLuminosity) * expMult, 0.0, 1.6) or sharedSL
    local pRibW = clamp(profile.pulseRibbonWidth == nil and (isDriving and 1.15 or 0.55) or profile.pulseRibbonWidth, 0.0, 4.0)
    local pRibR = clamp(profile.pulseRibbonRadius == nil and (isDriving and 0.72 or 0.26) or profile.pulseRibbonRadius, 0.04, 3.0)
    local pRibL = sepLum and clamp((profile.pulseRibbonLuminosity == nil and 1.00 or profile.pulseRibbonLuminosity) * expMult, 0.0, 1.6) or sharedPL

    local hasSteady = (steadyMaskFn ~= nil)
    local hasPulse = (pulseMaskFn ~= nil)
    local wantCoreSteady   = hasSteady and (sCoreW > 0.01 and sCoreL > 0.01)
    local wantShellSteady  = hasSteady and (sShellW > 0.01 and sShellL > 0.01)
    local wantRibbonSteady = hasSteady and (sRibW > 0.01 and sRibL > 0.01)
    local wantCorePulse    = hasPulse and (pCoreW > 0.01 and pCoreL > 0.01)
    local wantShellPulse   = hasPulse and (pShellW > 0.01 and pShellL > 0.01)
    local wantRibbonPulse  = hasPulse and (pRibW > 0.01 and pRibL > 0.01)

    local wantCore   = wantCoreSteady or wantCorePulse
    local wantShell  = wantShellSteady or wantShellPulse
    local wantRibbon = wantRibbonSteady or wantRibbonPulse
    if not (wantCore or wantShell or wantRibbon) then return end

    local rgb = opts.rgb
    local rgbR, rgbG, rgbB = rgb[1], rgb[2], rgb[3]
    local zOffset = opts.zOffset or 0.0
    local cfg = opts.cfg
    local occlusionMap = opts.occlusionMap
    local refPos = opts.playerPos or view.origin
    local refX, refY = refPos.x, refPos.y
    curRefZ = opts.isFlight and refPos.z or nil

    local opBoost = 1.0 + math_max(0.0, expMult - 1.0) * 0.35
    local masterOp = clamp((cfg.opacity or 0.88) * opBoost, 0.0, 1.0) * visMult
    local ghostMult = cfg.occlusionMode == "ghost" and (cfg.ghostAlpha or 0.16) or 0.0
    local refPx = (isDriving and 0.42 or 0.15) * (view.h / (2.0 * view.tanHalfFov))

    local ignoreNear = (cfg.ignoreNearFade == true)
    local nearMax = isDriving and 100.0 or 30.0
    local effOffset = ignoreNear and 0.0 or Config.effectiveNearOffset(profile, isDriving, opts.speed or 0.0, opts.isFlight == true)
    local sepFades = (profile.separateLayerFades == true)
    local sharedNear = clamp(profile.nearFade == nil and 0.0 or profile.nearFade, 0.0, nearMax)
    local coreNear  = ignoreNear and 0.0 or (sepFades and clamp(profile.coreNearFade == nil and sharedNear or profile.coreNearFade, 0.0, nearMax) or sharedNear)
    local shellNear = ignoreNear and 0.0 or (sepFades and clamp(profile.shellNearFade == nil and sharedNear or profile.shellNearFade, 0.0, nearMax) or sharedNear)
    local ribNear   = ignoreNear and 0.0 or (sepFades and clamp(profile.ribbonNearFade == nil and sharedNear or profile.ribbonNearFade, 0.0, nearMax) or sharedNear)

    local hasCoreNear, coreNearLo, coreNearHi = resolveNearParams(ignoreNear, effOffset, coreNear)
    local hasShellNear, shellNearLo, shellNearHi = resolveNearParams(ignoreNear, effOffset, shellNear)
    local hasRibNear, ribNearLo, ribNearHi = resolveNearParams(ignoreNear, effOffset, ribNear)

    local hasWorldPulse = (type(pulseMaskFn) == "table" and pulseMaskFn.worldLocked == true)
    local hasChassisNear, chassisLo, chassisHi = false, 0.0, 0.0
    if not ignoreNear then
        hasChassisNear = true
        if isDriving and effOffset > 0.45 then
            chassisHi = math_min(effOffset, 3.5)
            chassisLo = math_min(chassisHi * 0.55, 2.0)
        else
            chassisLo, chassisHi = 0.10, 0.45
        end
    end

    -- Identify fast-path descriptors vs generic function/table masks.
    local steadyKind = type(steadyMaskFn) == "table" and steadyMaskFn.kind or nil
    local coreSteadyFn, shellSteadyFn, ribSteadyFn
    if not steadyKind then
        if type(steadyMaskFn) == "table" then
            coreSteadyFn = steadyMaskFn.core
            shellSteadyFn = steadyMaskFn.shell
            ribSteadyFn = steadyMaskFn.ribbon
        else
            coreSteadyFn = steadyMaskFn
            shellSteadyFn = steadyMaskFn
            ribSteadyFn = steadyMaskFn
        end
    end

    local pulseKind = type(pulseMaskFn) == "table" and pulseMaskFn.kind or nil
    local corePulseFn, shellPulseFn, ribPulseFn
    if not pulseKind then
        if type(pulseMaskFn) == "table" then
            corePulseFn = pulseMaskFn.core
            shellPulseFn = pulseMaskFn.shell
            ribPulseFn = pulseMaskFn.ribbon
        else
            corePulseFn = pulseMaskFn
            shellPulseFn = pulseMaskFn
            ribPulseFn = pulseMaskFn
        end
    end

    local activeOcc = (cfg.occlusionMode ~= "off") and occlusionMap or nil
    local occIntervals = activeOcc and activeOcc.intervals or nil
    local occCount = occIntervals and #occIntervals or 0
    local occFade = clamp(cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade, 0.0, 2.5)
    local useSmoothOcc = (occCount > 0 and occFade > 0.01)
    local occEdges = (not useSmoothOcc and activeOcc) and activeOcc.edges or nil
    local hardOcc = (not useSmoothOcc) and activeOcc or nil

    -- Check whether core & shell share identical per-sample visibility masks.
    local sameCenterMask = wantCore and wantShell
        and (wantCoreSteady == wantShellSteady) and (wantCorePulse == wantShellPulse)
    if sameCenterMask then
        if wantCoreSteady then
            if steadyKind == "steady_layers" then
                sameCenterMask = (math_abs(steadyMaskFn.coreH - steadyMaskFn.shellH) < 1e-3)
            elseif steadyKind ~= "turn" then
                sameCenterMask = (coreSteadyFn == shellSteadyFn)
            end
        end
        if sameCenterMask and wantCorePulse then
            if pulseKind == "pulse_layers" then
                sameCenterMask = (math_abs(pulseMaskFn.dCore - pulseMaskFn.dShell) < 1e-3)
                    and (math_abs(pulseMaskFn.rampCore - pulseMaskFn.rampShell) < 1e-3)
            else
                sameCenterMask = (corePulseFn == shellPulseFn)
            end
        end
        if sameCenterMask and hasWorldPulse then
            sameCenterMask = (coreNearLo == shellNearLo and coreNearHi == shellNearHi)
        end
    end

    local anyCore, anyShell, anyRib = false, false, false
    local needSdh = hasWorldPulse and (not ignoreNear) and (wantCoreSteady or wantShellSteady or wantRibbonSteady)

    -- Unpack descriptor scalars into locals for tight JIT compilation.
    local stBackFade = steadyKind == "steady_layers" and steadyMaskFn.backFade or 0.0
    local stEndFade  = steadyKind == "steady_layers" and steadyMaskFn.endFade or 0.0
    local stEndCap   = steadyKind == "steady_layers" and steadyMaskFn.endCap or 0.0
    local stCoreH    = steadyKind == "steady_layers" and steadyMaskFn.coreH or 0.0
    local stCoreBand = steadyKind == "steady_layers" and steadyMaskFn.coreBand or 0.0
    local stShellH   = steadyKind == "steady_layers" and steadyMaskFn.shellH or 0.0
    local stShellBand = steadyKind == "steady_layers" and steadyMaskFn.shellBand or 0.0
    local stRibH     = steadyKind == "steady_layers" and steadyMaskFn.ribH or 0.0
    local stRibBand  = steadyKind == "steady_layers" and steadyMaskFn.ribBand or 0.0

    local pDCore     = pulseKind == "pulse_layers" and pulseMaskFn.dCore or 1.2
    local pDShell    = pulseKind == "pulse_layers" and pulseMaskFn.dShell or 1.2
    local pDRib      = pulseKind == "pulse_layers" and pulseMaskFn.dRib or 1.2
    local pRampCore  = pulseKind == "pulse_layers" and pulseMaskFn.rampCore or 0.0
    local pRampShell = pulseKind == "pulse_layers" and pulseMaskFn.rampShell or 0.0
    local pRampRib   = pulseKind == "pulse_layers" and pulseMaskFn.rampRib or 0.0
    local pBackFade  = (stBackFade > 0.0) and stBackFade or (isDriving and 3.0 or 1.2)
    local wipeDir    = opts.wipeDir or 0
    local wipeFront  = opts.wipeFront or 0.0
    local wipeLo     = wipeFront - math_max(0.5, opts.wipeBand or 24.0)
    local dev        = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.beam_mask) end

    for i = 1, n do
        local s = samples[i]
        local sv = s.s
        local arc = s.arc
        local occ = useSmoothOcc and 1.0 or ((activeOcc and activeOcc[i]) and ghostMult or 1.0)
        if wipeDir ~= 0 then
            local w = smoothstep(wipeLo, wipeFront, sv)
            if wipeDir > 0 then w = 1.0 - w end
            occ = occ * w
        end
        local onOccEdge = occEdges ~= nil and (occEdges[i] ~= nil or occEdges[i - 1] ~= nil)
        local cz = s.z + zOffset
        sCx[i] = s.x
        sCy[i] = s.y
        sCz[i] = cz
        sSampleOcc[i] = occ
        local sdh = nil
        if needSdh then
            local sdx, sdy = s.x - refX, s.y - refY
            if curRefZ then
                local sdz = cz - curRefZ
                sdh = math_sqrt(sdx * sdx + sdy * sdy + sdz * sdz)
            else
                sdh = math_sqrt(sdx * sdx + sdy * sdy)
            end
        end

        local ca, cpb = 0.0, 0.0
        local smCRaw = 0.0
        if wantCore then
            if wantCoreSteady then
                if steadyKind == "steady_layers" then
                    smCRaw = evalSteadyScalar(sv, stCoreH, stCoreBand, stEndCap, stEndFade, stBackFade)
                elseif steadyKind == "turn" then
                    smCRaw = evalTurnScalar(sv, steadyMaskFn)
                elseif coreSteadyFn then
                    smCRaw = coreSteadyFn(s)
                end
            end
            sCoreSmRaw[i] = smCRaw
            local smC = smCRaw
            if hasWorldPulse and hasCoreNear and sdh and smC > 0.0 then
                smC = smC * smoothstep(coreNearLo, coreNearHi, sdh)
            end
            local pmC, pmCEnv = 0.0, 0.0
            if wantCorePulse then
                if pulseKind == "pulse_layers" then
                    pmC, pmCEnv = evalPulseScalar(sv, arc, pDCore, pRampCore, false, pBackFade)
                elseif corePulseFn then
                    pmC = corePulseFn(s)
                    pmCEnv = pmC
                end
            end
            ca, cpb = evalLayerAlpha(smC, pmC, pmCEnv, occ, masterOp)
            sCoreA[i] = ca
            sCorePb[i] = cpb
            if ca > 0.0 then anyCore = true end
        end

        if wantShell then
            local sa, spb
            if sameCenterMask then
                sa, spb = ca, cpb
                sShellSmRaw[i] = smCRaw
            else
                local smSRaw = 0.0
                if wantShellSteady then
                    if steadyKind == "steady_layers" then
                        smSRaw = evalSteadyScalar(sv, stShellH, stShellBand, stEndCap, stEndFade, stBackFade)
                    elseif steadyKind == "turn" then
                        smSRaw = evalTurnScalar(sv, steadyMaskFn)
                    elseif shellSteadyFn then
                        smSRaw = shellSteadyFn(s)
                    end
                end
                sShellSmRaw[i] = smSRaw
                local smS = smSRaw
                if hasWorldPulse and hasShellNear and sdh and smS > 0.0 then
                    smS = smS * smoothstep(shellNearLo, shellNearHi, sdh)
                end
                local pmS, pmSEnv = 0.0, 0.0
                if wantShellPulse then
                    if pulseKind == "pulse_layers" then
                        pmS, pmSEnv = evalPulseScalar(sv, arc, pDShell, pRampShell, false, pBackFade)
                    elseif shellPulseFn then
                        pmS = shellPulseFn(s)
                        pmSEnv = pmS
                    end
                end
                sa, spb = evalLayerAlpha(smS, pmS, pmSEnv, occ, masterOp)
            end
            sShellA[i] = sa
            sShellPb[i] = spb
            if sa > 0.0 then anyShell = true end
        end

        if wantRibbon then
            local smRRaw = 0.0
            if wantRibbonSteady then
                if steadyKind == "steady_layers" then
                    smRRaw = evalSteadyScalar(sv, stRibH, stRibBand, stEndCap, stEndFade, stBackFade)
                elseif steadyKind == "turn" then
                    smRRaw = evalTurnScalar(sv, steadyMaskFn)
                elseif ribSteadyFn then
                    smRRaw = ribSteadyFn(s)
                end
            end
            sRibSmRaw[i] = smRRaw
            sRibOcc[i] = occ
            local smR = smRRaw
            if hasWorldPulse and hasRibNear and sdh and smR > 0.0 then
                smR = smR * smoothstep(ribNearLo, ribNearHi, sdh)
            end
            local pmR, pmREnv = 0.0, 0.0
            if wantRibbonPulse then
                if pulseKind == "pulse_layers" then
                    pmR, pmREnv = evalPulseScalar(sv, arc, pDRib, pRampRib, false, pBackFade)
                elseif ribPulseFn then
                    pmR = ribPulseFn(s)
                    pmREnv = pmR
                end
            end
            local ra, rpb = evalLayerAlpha(smR, pmR, pmREnv, occ, masterOp)
            sRibA[i] = ra
            sRibPb[i] = rpb
            if ra > 0.0 or onOccEdge then
                if ra > 0.0 then anyRib = true end
                local rx, ry = sideVector(samples, n, i)
                local rad = sRibR + (pRibR - sRibR) * rpb
                sLx[i] = s.x - rx * rad
                sLy[i] = s.y - ry * rad
                sRx[i] = s.x + rx * rad
                sRy[i] = s.y + ry * rad
                sRibNx[i] = rx
                sRibNy[i] = ry
            else
                sLx[i] = nil
                sRx[i] = nil
            end
        end
    end

    if dev then dev.scopeEnd(dev.SLOT.beam_mask) end
    if not (anyCore or anyShell or anyRib) then return end

    -- Populate 1-sample boundary ribbon coordinates around every fade-in/out edge so
    -- segments transitioning 0 -> visible never drop and pop at spline vertex spacing.
    if anyRib then
        for i = 1, n do
            if sLx[i] == nil then
                local prevVis = (i > 1 and sRibA[i - 1] > 0.008)
                local nextVis = (i < n and sRibA[i + 1] > 0.008)
                if prevVis or nextVis then
                    local s = samples[i]
                    local rx, ry = sideVector(samples, n, i)
                    local adjPb = prevVis and (sRibPb[i - 1] or 0.0) or (sRibPb[i + 1] or 0.0)
                    sRibPb[i] = adjPb
                    local rad = sRibR + (pRibR - sRibR) * adjPb
                    sLx[i] = s.x - rx * rad
                    sLy[i] = s.y - ry * rad
                    sRx[i] = s.x + rx * rad
                    sRy[i] = s.y + ry * rad
                    sRibNx[i] = rx
                    sRibNy[i] = ry
                end
            end
        end
    end

    local smoothCount = useSmoothOcc and occCount or 0
    local coreHasNear, coreLo, coreHi
    local shellHasNear, shellLo, shellHi
    local ribHasNear, ribLo, ribHi
    if hasWorldPulse then
        coreHasNear, coreLo, coreHi = hasChassisNear, chassisLo, chassisHi
        shellHasNear, shellLo, shellHi = hasChassisNear, chassisLo, chassisHi
        ribHasNear, ribLo, ribHi = hasChassisNear, chassisLo, chassisHi
    else
        coreHasNear, coreLo, coreHi = hasCoreNear, coreNearLo, coreNearHi
        shellHasNear, shellLo, shellHi = hasShellNear, shellNearLo, shellNearHi
        ribHasNear, ribLo, ribHi = hasRibNear, ribNearLo, ribNearHi
    end

    nsZOff = zOffset
    nsMasterOp = masterOp
    nsBackFade = pBackFade
    local pulseIsDesc = (pulseKind == "pulse_layers")

    -- 1. Shell (5 concentric mitered strips)
    local shellPolyCount = 0
    if anyShell then
        nsActive = hasWorldPulse and hasShellNear and wantShellSteady and (pulseIsDesc or not wantShellPulse)
        if nsActive then
            nsLo, nsHi = shellNearLo, shellNearHi
            nsSmRaw = sShellSmRaw
            nsD, nsRamp = pDShell, pRampShell
            nsWantPulse = wantShellPulse
        end
        if dev then dev.scopeBegin(dev.SLOT.beam_proj) end
        local rc = projectLayerRuns(view, sCx, sCy, sCz, sShellA, sShellPb, hardOcc, occEdges, ghostMult, samples, n, refX, refY)
        if dev then dev.scopeEnd(dev.SLOT.beam_proj) end
        if rc > 0 then
            if dev then dev.scopeBegin(dev.SLOT.beam_dense) end
            shellPolyCount = buildDensePolysFromRuns(rc, occIntervals, smoothCount, occFade, ghostMult, shellHasNear, shellLo, shellHi)
            if dev then dev.scopeEnd(dev.SLOT.beam_dense) end
            if shellPolyCount > 0 then
                local shellMaxPx = isDriving and 26.0 or 14.0
                local shellMinPx = isDriving and 2.4 or 1.8
                local effShellSL = wantShellSteady and sShellL or pShellL
                if dev then dev.setDrawLayer("shell"); dev.scopeBegin(dev.SLOT.beam_submit) end
                drawShellPolys(list, shellPolyCount, rgbR, rgbG, rgbB, sShellW, pShellW, effShellSL, pShellL, refPx, shellMinPx, shellMaxPx)
                if dev then dev.scopeEnd(dev.SLOT.beam_submit) end
            end
        end
    end

    -- 2. Core (reuses Shell's dense polylines directly when masks and near-fades match)
    if anyCore then
        local corePolyCount
        if sameCenterMask and anyShell and (coreHasNear == shellHasNear) and (coreLo == shellLo) and (coreHi == shellHi) then
            corePolyCount = shellPolyCount
        else
            nsActive = hasWorldPulse and hasCoreNear and wantCoreSteady and (pulseIsDesc or not wantCorePulse)
            if nsActive then
                nsLo, nsHi = coreNearLo, coreNearHi
                nsSmRaw = sCoreSmRaw
                nsD, nsRamp = pDCore, pRampCore
                nsWantPulse = wantCorePulse
            end
            if dev then dev.scopeBegin(dev.SLOT.beam_proj) end
            local rc = projectLayerRuns(view, sCx, sCy, sCz, sCoreA, sCorePb, hardOcc, occEdges, ghostMult, samples, n, refX, refY)
            if dev then dev.scopeEnd(dev.SLOT.beam_proj) end
            if rc > 0 then
                if dev then dev.scopeBegin(dev.SLOT.beam_dense) end
                corePolyCount = buildDensePolysFromRuns(rc, occIntervals, smoothCount, occFade, ghostMult, coreHasNear, coreLo, coreHi)
                if dev then dev.scopeEnd(dev.SLOT.beam_dense) end
            else
                corePolyCount = 0
            end
        end
        if corePolyCount > 0 then
            local cLo = isDriving and 0.95 or 0.75
            local cHi = isDriving and 2.80 or 2.15
            local effCoreSL = wantCoreSteady and sCoreL or pCoreL
            if dev then dev.setDrawLayer("core"); dev.scopeBegin(dev.SLOT.beam_submit) end
            drawCorePolys(list, corePolyCount, rgbR, rgbG, rgbB, sCoreW, pCoreW, effCoreSL, pCoreL, refPx, cLo, cHi)
            if dev then dev.scopeEnd(dev.SLOT.beam_submit) end
        end
    end

    -- 3. Ribbon (twin outer rails)
    if anyRib then
        local rLo = isDriving and 0.72 or 0.58
        local rHi = isDriving and 2.10 or 1.55
        local effRibSL = wantRibbonSteady and sRibL or pRibL
        local morphRib = wantRibbonPulse and pulseIsDesc and (math_abs(pRibR - sRibR) > 0.01)
        if not morphRib then
            nsActive = hasWorldPulse and hasRibNear and wantRibbonSteady and (pulseIsDesc or not wantRibbonPulse)
            if nsActive then
                nsLo, nsHi = ribNearLo, ribNearHi
                nsSmRaw = sRibSmRaw
                nsD, nsRamp = pDRib, pRampRib
                nsWantPulse = wantRibbonPulse
            end
        end
        if dev then dev.scopeBegin(dev.SLOT.beam_proj) end
        local rcL = morphRib
            and projectMorphingRibbonRuns(view, -1.0, sLx, sLy, sCz, sRibA, sRibPb, hardOcc, occEdges, ghostMult,
                samples, n, refX, refY, zOffset, sRibR, pRibR, pDRib, pRampRib,
                hasWorldPulse, hasRibNear, ribNearLo, ribNearHi, masterOp, isDriving, pBackFade)
            or projectLayerRuns(view, sLx, sLy, sCz, sRibA, sRibPb, hardOcc, occEdges, ghostMult, samples, n, refX, refY)
        if dev then dev.scopeEnd(dev.SLOT.beam_proj) end
        if rcL > 0 then
            if dev then dev.scopeBegin(dev.SLOT.beam_dense) end
            local pcL = buildDensePolysFromRuns(rcL, occIntervals, smoothCount, occFade, ghostMult, ribHasNear, ribLo, ribHi)
            if dev then dev.scopeEnd(dev.SLOT.beam_dense) end
            if pcL > 0 then
                if dev then dev.setDrawLayer("ribbon"); dev.scopeBegin(dev.SLOT.beam_submit) end
                drawRibbonPolys(list, pcL, rgbR, rgbG, rgbB, sRibW, pRibW, effRibSL, pRibL, refPx, rLo, rHi)
                if dev then dev.scopeEnd(dev.SLOT.beam_submit) end
            end
        end
        if dev then dev.scopeBegin(dev.SLOT.beam_proj) end
        local rcR = morphRib
            and projectMorphingRibbonRuns(view, 1.0, sRx, sRy, sCz, sRibA, sRibPb, hardOcc, occEdges, ghostMult,
                samples, n, refX, refY, zOffset, sRibR, pRibR, pDRib, pRampRib,
                hasWorldPulse, hasRibNear, ribNearLo, ribNearHi, masterOp, isDriving, pBackFade)
            or projectLayerRuns(view, sRx, sRy, sCz, sRibA, sRibPb, hardOcc, occEdges, ghostMult, samples, n, refX, refY)
        if dev then dev.scopeEnd(dev.SLOT.beam_proj) end
        if rcR > 0 then
            if dev then dev.scopeBegin(dev.SLOT.beam_dense) end
            local pcR = buildDensePolysFromRuns(rcR, occIntervals, smoothCount, occFade, ghostMult, ribHasNear, ribLo, ribHi)
            if dev then dev.scopeEnd(dev.SLOT.beam_dense) end
            if pcR > 0 then
                if dev then dev.setDrawLayer("ribbon"); dev.scopeBegin(dev.SLOT.beam_submit) end
                drawRibbonPolys(list, pcR, rgbR, rgbG, rgbB, sRibW, pRibW, effRibSL, pRibL, refPx, rLo, rHi)
                if dev then dev.scopeEnd(dev.SLOT.beam_submit) end
            end
        end
    end
    if dev then dev.setDrawLayer("other") end
    nsActive = false
end

-- Reusable mask descriptors (zero per-frame table/closure allocations).
local turnAlphaDesc = {
    kind = "turn",
    sStart = 0.0,
    sEnd = 0.0,
    fadeInEnd = 0.0,
    fadeOutStart = 0.0,
    midApex = 0.0,
    invApexSpan = 1.0,
    masterAlpha = 1.0,
}

-- Alpha profile for a turn-only ribbon centered on maneuver.s (spanning both bends for S-curves)
function Render.makeTurnAlphaFn(maneuver, leadIn, leadOut, masterAlpha)
    local sEndApex = maneuver.sEndApex or maneuver.s
    local sStart = math_max(0.0, maneuver.s - leadIn)
    local sEnd = sEndApex + leadOut
    local spanIn = math_max(1.0, maneuver.s - sStart)
    local spanOut = math_max(1.0, sEnd - sEndApex)
    local apexSpan = math_max(spanIn * 0.35, (sEndApex - maneuver.s) * 0.65)

    turnAlphaDesc.sStart = sStart
    turnAlphaDesc.sEnd = sEnd
    turnAlphaDesc.fadeInEnd = sStart + spanIn * 0.42
    turnAlphaDesc.fadeOutStart = sEnd - spanOut * 0.48
    turnAlphaDesc.midApex = (maneuver.s + sEndApex) * 0.5
    turnAlphaDesc.invApexSpan = 1.0 / math_max(1e-4, apexSpan)
    turnAlphaDesc.masterAlpha = masterAlpha
    return turnAlphaDesc
end

local steadyLayerDesc = {
    kind = "steady_layers",
    backFade = 3.0,
    endFade = 3.0,
    endCap = 90.0,
    coreH = 90.0,
    coreBand = 20.0,
    shellH = 90.0,
    shellBand = 20.0,
    ribH = 90.0,
    ribBand = 20.0,
}

function Render.makeLayerSteadyMasks(profile, totalDist, isDriving, farScale)
    if not profile then return nil end
    local scale = (farScale and farScale > 1.0) and farScale or 1.0
    local baseFar = profile.farFade or (isDriving and 90.0 or 28.0)
    local sep = (profile.separateLayerFades == true)
    local fCore  = (sep and (profile.coreFarFade or baseFar) or baseFar) * scale
    local fShell = (sep and (profile.shellFarFade or baseFar) or baseFar) * scale
    local fRib   = (sep and (profile.ribbonFarFade or baseFar) or baseFar) * scale

    local hCore  = math_max(3.0, fCore)
    local hShell = math_max(3.0, fShell)
    local hRib   = math_max(3.0, fRib)

    local maxBand = 25.0 * clamp(scale, 1.0, 6.0)
    steadyLayerDesc.backFade  = isDriving and 3.0 or 1.2
    steadyLayerDesc.endFade   = isDriving and 3.0 or 1.2
    steadyLayerDesc.endCap    = (totalDist and totalDist > 0.0) and totalDist or math_max(hCore, hShell, hRib)
    steadyLayerDesc.coreH     = hCore
    steadyLayerDesc.coreBand  = clamp(hCore * 0.24, 2.0, maxBand)
    steadyLayerDesc.shellH    = hShell
    steadyLayerDesc.shellBand = clamp(hShell * 0.24, 2.0, maxBand)
    steadyLayerDesc.ribH      = hRib
    steadyLayerDesc.ribBand   = clamp(hRib * 0.24, 2.0, maxBand)
    return steadyLayerDesc
end

local pulseLayerDesc = {
    kind = "pulse_layers",
    worldLocked = false,
    dCore = 1.2,
    dShell = 1.2,
    dRib = 1.2,
    dCallout = 1.2,
    rampCore = 0.0,
    rampShell = 0.0,
    rampRib = 0.0,
}

pulseLayerDesc.callout = function(sample)
    if not sample then return 0.0 end
    local a = evalPulseScalar(sample.s or 0.0, sample.arc, pulseLayerDesc.dCallout, 0.0, true)
    return a
end

function Render.makeLayerPulseMasks(waves, profile, defaultStartS, route, isDriving)
    if not waves or #waves == 0 or not profile then return nil end
    local sharedD = math_max(0.12, profile.pulseDecay or 1.2)
    local dCallout = math_max(0.12, profile.calloutPulseDecay or sharedD)
    local nearMax = isDriving and 100.0 or 30.0
    local sepFades = (profile.separateLayerFades == true)
    local sharedNF = clamp(profile.nearFade == nil and 0.0 or profile.nearFade, 0.0, nearMax)
    local nfCore  = sepFades and clamp(profile.coreNearFade == nil and sharedNF or profile.coreNearFade, 0.0, nearMax) or sharedNF
    local nfShell = sepFades and clamp(profile.shellNearFade == nil and sharedNF or profile.shellNearFade, 0.0, nearMax) or sharedNF
    local nfRib   = sepFades and clamp(profile.ribbonNearFade == nil and sharedNF or profile.ribbonNearFade, 0.0, nearMax) or sharedNF

    local dCore  = profile.separateLayerDecay and math_max(0.12, profile.pulseCoreDecay or sharedD) or sharedD
    local dShell = profile.separateLayerDecay and math_max(0.12, profile.pulseShellDecay or sharedD) or sharedD
    local dRib   = profile.separateLayerDecay and math_max(0.12, profile.pulseRibbonDecay or sharedD) or sharedD

    local hasRoute = (route ~= nil)
    pulseLayerDesc.worldLocked = hasRoute
    pulseLayerDesc.dCore = dCore
    pulseLayerDesc.dShell = dShell
    pulseLayerDesc.dRib = dRib
    pulseLayerDesc.dCallout = dCallout
    pulseLayerDesc.rampCore  = hasRoute and (nfCore > 0.05 and nfCore or 0.45) or 0.0
    pulseLayerDesc.rampShell = hasRoute and (nfShell > 0.05 and nfShell or 0.45) or 0.0
    pulseLayerDesc.rampRib   = hasRoute and (nfRib > 0.05 and nfRib or 0.45) or 0.0

    local fallbackStart = defaultStartS or 0.5
    local nW = #waves
    pwCount = nW
    for i = 1, nW do
        local w = waves[i]
        local wl = hasRoute and (w.route == route) and (w.startArc ~= nil)
        local startC, callStartC, reachC
        if wl then
            startC = w.startArc
            callStartC = w.originArc or w.startArc
            reachC = w.reachArc or (startC + w.reach)
        else
            startC = w.startS or fallbackStart
            callStartC = 0.0
            reachC = w.reach
        end
        local v = math_max(2.0, w.speed)
        local span = math_max(1.0, reachC - startC)
        local leadLen = clamp(v * 0.042, 1.4, math_min(10.0, span * 0.08))
        pwWorld[i]     = wl
        pwStart[i]     = startC
        pwCallStart[i] = callStartC
        pwReach[i]     = reachC
        pwFront[i]     = startC + w.elapsed * v
        pwCallFront[i] = callStartC + w.elapsed * v
        pwInvV[i]      = 1.0 / v
        pwElapsed[i]   = w.elapsed
        pwLead[i]      = leadLen
        pwInvLead[i]   = 1.0 / (leadLen * 0.42)
        pwFarStart[i]  = reachC - span * 0.18
        pwSpawn[i]     = smoothstep(0.0, 0.06, w.elapsed)
    end

    return pulseLayerDesc
end

return Render

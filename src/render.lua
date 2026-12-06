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
    return math_min(hi, math_max(lo, x))
end

local function smoothstep(edge0, edge1, x)
    if edge1 == edge0 then return x >= edge1 and 1.0 or 0.0 end
    local t = math_min(1.0, math_max(0.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

-- ImGui DrawList expects 0xAABBGGRR
local function abgrRGB(rIn, gIn, bIn, alpha01)
    if alpha01 <= 0.0 then return 0 end
    local a = math_floor(math_min(1.0, alpha01) * 255.0 + 0.5)
    if a <= 0 then return 0 end
    local r = math_min(255, math_max(0, math_floor(rIn + 0.5)))
    local g = math_min(255, math_max(0, math_floor(gIn + 0.5)))
    local b = math_min(255, math_max(0, math_floor(bIn + 0.5)))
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
-- Cache font metrics across frames (ImGui font size is fixed per session).
local cachedBaseFontSize = nil
local textWidthRatioCache = {}
local textWidthRatioCount = 0

local function getBaseFontSize()
    if cachedBaseFontSize then
        return cachedBaseFontSize
    end
    if ImGui.GetFontSize then
        local ok, sz = pcall(ImGui.GetFontSize)
        if ok and type(sz) == "number" and sz > 1.0 then
            cachedBaseFontSize = sz
            return sz
        end
    end
    if ImGui.CalcTextSize then
        local ok, _, ch = pcall(ImGui.CalcTextSize, "Hg")
        if ok and type(ch) == "number" and ch > 1.0 then
            cachedBaseFontSize = ch
            return ch
        end
    end
    return 18.0
end

local function estimateTextWidth(label, fontSize)
    local ratio = textWidthRatioCache[label]
    if ratio then
        return ratio * fontSize
    end
    if ImGui.CalcTextSize then
        local ok, cw, ch = pcall(ImGui.CalcTextSize, label)
        if ok and type(cw) == "number" and cw > 0 then
            local refH = (type(ch) == "number" and ch > 1.0) and ch or getBaseFontSize()
            ratio = cw / math_max(1.0, refH)
            if textWidthRatioCount >= 128 then
                textWidthRatioCache = {}
                textWidthRatioCount = 0
            end
            textWidthRatioCache[label] = ratio
            textWidthRatioCount = textWidthRatioCount + 1
            return ratio * fontSize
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

-- Pre-size reusable SoA tables so LuaJIT allocates their array parts up front and records
-- pure ASTORE instead of NEWREF/HSTORE growth guards on early frames.
local function preallocArray(n, clearNil)
    local t = {}
    for i = 1, n do t[i] = 0.0 end
    if clearNil then
        for i = 1, n do t[i] = nil end
    end
    return t
end

-- Reused flat Structure-of-Arrays scratch buffers (eliminates per-frame GC churn).
local sCx, sCy, sCz = preallocArray(512), preallocArray(512), preallocArray(512)
local sLx, sLy, sRx, sRy = preallocArray(512, true), preallocArray(512), preallocArray(512, true), preallocArray(512)
local sCoreA, sCorePb, sCoreSmRaw = preallocArray(512), preallocArray(512), preallocArray(512)
local sShellA, sShellPb, sShellSmRaw = preallocArray(512), preallocArray(512), preallocArray(512)
local sRibA, sRibPb = preallocArray(512), preallocArray(512)
local sRibSmRaw, sRibNx, sRibNy = preallocArray(512), preallocArray(512), preallocArray(512)
local sSampleOcc = preallocArray(512)

local runX, runY, runD = preallocArray(1024), preallocArray(1024), preallocArray(1024)
local runA, runPb = preallocArray(1024), preallocArray(1024)
local runS, runDh = preallocArray(1024, true), preallocArray(1024, true)
local runStarts, runEnds = preallocArray(128), preallocArray(128)

local polyX, polyY, polyD = preallocArray(2048), preallocArray(2048), preallocArray(2048)
local polyA, polyPb = preallocArray(2048), preallocArray(2048)
local polyNx, polyNy = preallocArray(2048), preallocArray(2048)
local polyStarts, polyEnds = preallocArray(128), preallocArray(128)

local stLx, stLy, stRx, stRy = preallocArray(2048), preallocArray(2048), preallocArray(2048), preallocArray(2048)
local stHw, stA = preallocArray(2048), preallocArray(2048)
local shBaseHw, shBaseA = preallocArray(2048), preallocArray(2048)

-- Precomputed per-wave parameters for multi-wave pulse evaluation (max 6 concurrent waves).
local pwCount = 0
local pwWorld = preallocArray(16, true)
local pwStart = preallocArray(16)
local pwCallStart = preallocArray(16)
local pwReach = preallocArray(16)
local pwFront = preallocArray(16)
local pwCallFront = preallocArray(16)
local pwInvV = preallocArray(16)
local pwElapsed = preallocArray(16)
local pwLead = preallocArray(16)
local pwInvLead = preallocArray(16)
local pwFarStart = preallocArray(16)
local pwSpawn = preallocArray(16)

-- Flat occlusion interval arrays and branchless distance evaluator (avoids inner-loop trace
-- aborts and nested table indexing inside buildDensePolysFromRuns).
local occIvA, occIvB = preallocArray(32), preallocArray(32)
local fadeState = {
    occCount = 0,
    occFade = 0.0,
    invOccFade = 0.0,
    ghostMult = 0.0,
    hasNear = false,
    nearLo = 0.0,
    nearHi = 0.0,
    invNearSpan = 0.0,
}

local function evalOccMultFlat(s)
    local n = fadeState.occCount
    if n == 0 then return 1.0 end
    local minDist
    if n == 1 then
        minDist = math_max(occIvA[1] - s, math_max(s - occIvB[1], 0.0))
    elseif n == 2 then
        local d1 = math_max(occIvA[1] - s, math_max(s - occIvB[1], 0.0))
        local d2 = math_max(occIvA[2] - s, math_max(s - occIvB[2], 0.0))
        minDist = math_min(d1, d2)
    else
        minDist = 1e9
        for k = 1, n do
            local d = math_max(occIvA[k] - s, math_max(s - occIvB[k], 0.0))
            minDist = math_min(minDist, d)
        end
    end
    local invF = fadeState.invOccFade
    if invF <= 0.0 then
        return (minDist <= 0.0) and fadeState.ghostMult or 1.0
    end
    local t = math_min(1.0, minDist * invF)
    local gm = fadeState.ghostMult
    return gm + (1.0 - gm) * (t * t * (3.0 - 2.0 * t))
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

local function evalOnePulseWave(i, s, arc, D, ramp, isCallout, bf)
    local wl = pwWorld[i] and (arc ~= nil)
    local coord = wl and arc or s
    local startC, envF
    do
        local callStartC = wl and pwCallStart[i] or 0.0
        startC = isCallout and callStartC or pwStart[i]
        local reachC = pwReach[i]
        local minEnvC = isCallout and callStartC or (callStartC - bf)
        if (wl and coord < minEnvC) or coord > reachC then
            return 0.0, 0.0
        end
        local frontC = isCallout and pwCallFront[i] or pwFront[i]
        local env = 0.0
        if coord <= frontC then
            local tHit = math_max(0.0, (coord - startC) * pwInvV[i])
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
        if env <= 0.004 then
            return 0.0, 0.0
        end
        local far = 1.0 - smoothstep(pwFarStart[i], reachC, coord)
        envF = env * far * pwSpawn[i]
    end
    local val = 0.0
    if (not wl) or coord >= startC then
        local near = (ramp > 0.0) and smoothstep(startC, startC + ramp, coord) or 1.0
        val = envF * near
    end
    return val, envF
end

local function evalPulseScalar(s, arc, D, ramp, isCallout, backFade)
    local bf = isCallout and 0.5 or (backFade or 0.5)
    local n = pwCount
    if s < -bf or n == 0 then return 0.0, 0.0 end
    if n == 1 then
        return evalOnePulseWave(1, s, arc, D, ramp, isCallout, bf)
    end
    if n == 2 then
        local v1, e1 = evalOnePulseWave(1, s, arc, D, ramp, isCallout, bf)
        local v2, e2 = evalOnePulseWave(2, s, arc, D, ramp, isCallout, bf)
        return math_max(v1, v2), math_max(e1, e2)
    end
    if n == 3 then
        local v1, e1 = evalOnePulseWave(1, s, arc, D, ramp, isCallout, bf)
        do
            local v2, e2 = evalOnePulseWave(2, s, arc, D, ramp, isCallout, bf)
            v1 = math_max(v1, v2)
            e1 = math_max(e1, e2)
        end
        local v3, e3 = evalOnePulseWave(3, s, arc, D, ramp, isCallout, bf)
        return math_max(v1, v3), math_max(e1, e3)
    end
    local bestA = 0.0
    local bestEnv = 0.0
    for i = 1, n do
        local val, envF = evalOnePulseWave(i, s, arc, D, ramp, isCallout, bf)
        bestEnv = math_max(bestEnv, envF)
        bestA = math_max(bestA, val)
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

-- Cached view projection constants for the active drawSplineBeam call (keeps pushRunSeg
-- compact and cuts repeated table lookups + live register pressure in projection loops).
local viewCache = {
    ox = 0.0, oy = 0.0, oz = 0.0,
    fx = 0.0, fy = 1.0, fz = 0.0,
    rx = 1.0, ry = 0.0, rz = 0.0,
    ux = 0.0, uy = 0.0, uz = 1.0,
    invSx = 1.0, invSy = 1.0,
    vox = 0.0, voy = 0.0,
    halfW = 960.0, halfH = 540.0,
    refX = 0.0, refY = 0.0,
}

local function cacheViewProj(view, refX, refY)
    local o, f, r, u = view.origin, view.forward, view.right, view.up
    viewCache.ox, viewCache.oy, viewCache.oz = o.x, o.y, o.z
    viewCache.fx, viewCache.fy, viewCache.fz = f.x, f.y, f.z
    viewCache.rx, viewCache.ry, viewCache.rz = r.x, r.y, r.z
    viewCache.ux, viewCache.uy, viewCache.uz = u.x, u.y, u.z
    local invSy = 1.0 / view.tanHalfFov
    viewCache.invSy = invSy
    viewCache.invSx = invSy / view.aspect
    viewCache.vox = view.ox or 0.0
    viewCache.voy = view.oy or 0.0
    viewCache.halfW = 0.5 * view.w
    viewCache.halfH = 0.5 * view.h
    viewCache.refX = refX or 0.0
    viewCache.refY = refY or 0.0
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

-- Scratch staging table for pushRunSeg so clip/projection/append branches keep <= 8 live FP
-- slots instead of holding all 14 endpoint scalars across side exits (avoids LJ_TRERR_NYICOAL).
local segStage = {
    sx1 = 0.0, sy1 = 0.0, sd1 = 0.0,
    sx2 = 0.0, sy2 = 0.0, sd2 = 0.0,
    a0 = 0.0, a1 = 0.0, pb0 = 0.0, pb1 = 0.0,
    s0 = nil, s1 = nil, dh1 = 0.0, dh2 = 0.0,
}

-- Clips, projects, and appends segment (ax,ay,az)-(bx,by,bz) directly into flat run arrays.
local function pushRunSeg(ax, ay, az, bx, by, bz, a0, a1, pb0, pb1, s0, s1)
    if a0 <= 0.008 and a1 <= 0.008 then
        flushRun()
        return
    end
    local sg = segStage
    sg.a0, sg.a1 = a0, a1
    sg.pb0, sg.pb1 = pb0, pb1
    sg.s0, sg.s1 = s0, s1

    local minEdge, clipA, clipB
    do
        local vc = viewCache
        local da = (ax - vc.ox) * vc.fx + (ay - vc.oy) * vc.fy + (az - vc.oz) * vc.fz
        local db = (bx - vc.ox) * vc.fx + (by - vc.oy) * vc.fy + (bz - vc.oz) * vc.fz
        if math_max(da, db) <= World.NEAR_PLANE then
            flushRun()
            return
        end

        clipA, clipB = false, false
        if da <= World.NEAR_PLANE then
            local t = (World.NEAR_PLANE - da) / (db - da)
            ax = ax + (bx - ax) * t
            ay = ay + (by - ay) * t
            az = az + (bz - az) * t
            if sg.s0 and sg.s1 then
                sg.s0 = sg.s0 + (sg.s1 - sg.s0) * math_min(1.0, math_max(0.0, t))
            end
            da = World.NEAR_PLANE
            clipA = true
        elseif db <= World.NEAR_PLANE then
            local t = (World.NEAR_PLANE - da) / (db - da)
            bx = ax + (bx - ax) * t
            by = ay + (by - ay) * t
            bz = az + (bz - az) * t
            if sg.s0 and sg.s1 then
                sg.s1 = sg.s0 + (sg.s1 - sg.s0) * math_min(1.0, math_max(0.0, t))
            end
            db = World.NEAR_PLANE
            clipB = true
        end

        do
            local dx1, dy1 = ax - vc.refX, ay - vc.refY
            local dx2, dy2 = bx - vc.refX, by - vc.refY
            if curRefZ then
                local dz1, dz2 = az - curRefZ, bz - curRefZ
                sg.dh1 = math_sqrt(dx1 * dx1 + dy1 * dy1 + dz1 * dz1)
                sg.dh2 = math_sqrt(dx2 * dx2 + dy2 * dy2 + dz2 * dz2)
            else
                sg.dh1 = math_sqrt(dx1 * dx1 + dy1 * dy1)
                sg.dh2 = math_sqrt(dx2 * dx2 + dy2 * dy2)
            end
        end

        local m1, m2
        do
            local dax, day, daz = ax - vc.ox, ay - vc.oy, az - vc.oz
            local invDa = 1.0 / da
            local nx1 = (dax * vc.rx + day * vc.ry + daz * vc.rz) * vc.invSx * invDa
            local ny1 = (dax * vc.ux + day * vc.uy + daz * vc.uz) * vc.invSy * invDa
            m1 = math_max(math_abs(nx1), math_abs(ny1))
            sg.sx1 = vc.vox + (nx1 + 1.0) * vc.halfW
            sg.sy1 = vc.voy + (1.0 - ny1) * vc.halfH
            sg.sd1 = da
        end
        do
            local dbx, dby, dbz = bx - vc.ox, by - vc.oy, bz - vc.oz
            local invDb = 1.0 / db
            local nx2 = (dbx * vc.rx + dby * vc.ry + dbz * vc.rz) * vc.invSx * invDb
            local ny2 = (dbx * vc.ux + dby * vc.uy + dbz * vc.uz) * vc.invSy * invDb
            m2 = math_max(math_abs(nx2), math_abs(ny2))
            sg.sx2 = vc.vox + (nx2 + 1.0) * vc.halfW
            sg.sy2 = vc.voy + (1.0 - ny2) * vc.halfH
            sg.sd2 = db
        end
        minEdge = math_min(m1, m2)
    end
    if minEdge > 1.25 then
        flushRun()
        return
    end

    if runCurStart == 0 or clipA then
        flushRun()
        runPts = runPts + 1
        runCurStart = runPts
        runX[runPts] = sg.sx1
        runY[runPts] = sg.sy1
        runD[runPts] = sg.sd1
        runA[runPts] = sg.a0
        runPb[runPts] = sg.pb0
        runS[runPts] = sg.s0
        runDh[runPts] = sg.dh1
    end
    runPts = runPts + 1
    runX[runPts] = sg.sx2
    runY[runPts] = sg.sy2
    runD[runPts] = sg.sd2
    runA[runPts] = sg.a1
    runPb[runPts] = sg.pb1
    runS[runPts] = sg.s1
    runDh[runPts] = sg.dh2

    if clipB then
        flushRun()
    end
end

local function evalLayerAlpha(sm, pm, pmEnv, occ, masterOp)
    local a = (sm * (1.0 - pm) + pm) * masterOp * occ
    if a > 0.008 then
        return a, pmEnv
    end
    return 0.0, 0.0
end

-- Module-level projection & morphing context (keeps outer projection loops under 8 live
-- variables so side traces never overflow LuaJIT's asm_head_side register coalescer).
local projCtx = {
    ptsX = nil, ptsY = nil, ptsZ = nil,
    alphas = nil, blends = nil,
    hardOcc = nil, occEdges = nil, ghostMult = 0.0,
    samples = nil, refX = 0.0, refY = 0.0,
    sideSign = 1.0, zOffset = 0.0,
    sRibR = 0.0, radSpan = 0.0, absRadSpan = 0.0,
    baseStep = 0.16, camX = 0.0, camY = 0.0, pxPerM = 1000.0,
    pDRib = 1.2, pRampRib = 0.0,
    hasWorldPulse = false, hasRibNear = false,
    ribNearLo = 0.0, ribNearHi = 0.0,
    masterOp = 1.0, backFade = 3.0,
    subS = preallocArray(20),
    subArc = preallocArray(20, true),
    subPm = preallocArray(20),
    subEnv = preallocArray(20),
    subX = preallocArray(20),
    subY = preallocArray(20),
    subZ = preallocArray(20),
    subA = preallocArray(20),
    subPb = preallocArray(20),
    subPs = preallocArray(20),
}

local function emitSubRunChain(subN, checkVis)
    local pc = projCtx
    local sx, sy, sz = pc.subX, pc.subY, pc.subZ
    local sa, spb, sps = pc.subA, pc.subPb, pc.subPs
    for k = 1, subN do
        local k2 = k + 1
        local a0, a1 = sa[k], sa[k2]
        if (not checkVis) or a0 > 0.008 or a1 > 0.008 then
            pushRunSeg(sx[k], sy[k], sz[k], sx[k2], sy[k2], sz[k2], a0, a1, spb[k], spb[k2], sps[k], sps[k2])
        else
            flushRun()
        end
    end
end

-- Evaluates all active pulse waves over count (<= 16) subdivided interior coordinates
-- (wave-outer loop keeps XMM pressure low and avoids calling evalPulseScalar inside
-- subdivideNearSeg / subdivideMorphSeg projection loops).
local function evalSubPulseCoords(count, D, ramp, bf, subS, subArc, outPm, outEnv)
    for k = 1, count do
        outPm[k] = 0.0
        outEnv[k] = 0.0
    end
    local nw = pwCount
    if nw <= 0 then return end
    local hasRamp = ramp > 0.0
    for w = 1, nw do
        local wlWave = pwWorld[w]
        local startC = pwStart[w]
        local callStartC = wlWave and pwCallStart[w] or 0.0
        local minEnvC = callStartC - bf
        local reachC = pwReach[w]
        local frontC = pwFront[w]
        local invV = pwInvV[w]
        local elapsed = pwElapsed[w]
        local lead = pwLead[w]
        local invLead = pwInvLead[w]
        local farStart = pwFarStart[w]
        local spawn = pwSpawn[w]
        local rampEnd = startC + ramp
        for k = 1, count do
            local sv = subS[k]
            if sv >= -bf then
                local arc = subArc[k]
                local wl = wlWave and (arc ~= nil)
                local coord = wl and arc or sv
                if (not wl or coord >= minEnvC) and coord <= reachC then
                    local env = 0.0
                    if coord <= frontC then
                        local tHit = math_max(0.0, (coord - startC) * invV)
                        local age = elapsed - tHit
                        if age >= 0.0 and age < D then
                            env = 1.0 - smoothstep(0.0, D, age)
                        end
                    else
                        local ahead = coord - frontC
                        if ahead < lead then
                            local z = ahead * invLead
                            env = math_exp(-(z * z))
                        end
                    end
                    if env > 0.004 then
                        local far = 1.0 - smoothstep(farStart, reachC, coord)
                        local envF = env * far * spawn
                        local val = 0.0
                        if (not wl) or coord >= startC then
                            local near = hasRamp and smoothstep(startC, rampEnd, coord) or 1.0
                            val = envF * near
                        end
                        if envF > outEnv[k] then outEnv[k] = envF end
                        if val > outPm[k] then outPm[k] = val end
                    end
                end
            end
        end
    end
end

local function segOverlapsNearBand(sp0, sp1, zOff, nearLo, nearHi)
    local lo, hi
    do
        local pc = projCtx
        local dx0, dy0 = sp0.x - pc.refX, sp0.y - pc.refY
        local dx1, dy1 = sp1.x - pc.refX, sp1.y - pc.refY
        local d0, d1
        if curRefZ then
            local dz0, dz1 = (sp0.z + zOff) - curRefZ, (sp1.z + zOff) - curRefZ
            d0 = math_sqrt(dx0 * dx0 + dy0 * dy0 + dz0 * dz0)
            d1 = math_sqrt(dx1 * dx1 + dy1 * dy1 + dz1 * dz1)
        else
            d0 = math_sqrt(dx0 * dx0 + dy0 * dy0)
            d1 = math_sqrt(dx1 * dx1 + dy1 * dy1)
        end
        lo = math_min(d0, d1)
        hi = math_max(d0, d1)
    end
    return math_min(hi - (nearLo - 0.5), (nearHi + 0.5) - lo) >= 0.0
end

-- Module-level near-band subdivision context for projectLayerRuns during world-locked pulses.
local nsActive = false
local nsLo, nsHi = 0.0, 0.0
local nsSmRaw = nil
local nsD, nsRamp, nsMasterOp, nsBackFade = 1.2, 0.0, 1.0, 3.0
local nsWantPulse = false
local nsZOff = 0.0

local function pushDirectSeg(i)
    local pc = projCtx
    local ptsX, ptsY, ptsZ = pc.ptsX, pc.ptsY, pc.ptsZ
    local alphas, blends, samples = pc.alphas, pc.blends, pc.samples
    local i2 = i + 1
    pushRunSeg(
        ptsX[i], ptsY[i], ptsZ[i], ptsX[i2], ptsY[i2], ptsZ[i2],
        alphas[i], alphas[i2], blends[i] or 0.0, blends[i2] or 0.0,
        samples[i].s, samples[i2].s
    )
end

local function pushOccSplitSeg(i, tEdge)
    local pc = projCtx
    local i2 = i + 1
    local hardOcc = pc.hardOcc
    local occ0 = hardOcc[i] == true
    local occ1 = hardOcc[i2] == true
    if occ0 == occ1 then
        pushDirectSeg(i)
        return
    end
    local ptsX, ptsY, ptsZ = pc.ptsX, pc.ptsY, pc.ptsZ
    local alphas, blends, samples = pc.alphas, pc.blends, pc.samples
    local ax, ay, az = ptsX[i], ptsY[i], ptsZ[i]
    local bx, by, bz = ptsX[i2], ptsY[i2], ptsZ[i2]
    local a0, a1 = alphas[i], alphas[i2]
    local pb0, pb1 = blends[i] or 0.0, blends[i2] or 0.0
    local s0, s1 = samples[i].s, samples[i2].s
    local gm = pc.ghostMult
    local aBefore, aAfter, pbEdge, sEdge, ex, ey, ez
    do
        local mult0 = occ0 and gm or 1.0
        local mult1 = occ1 and gm or 1.0
        local base0 = (mult0 > 1e-4) and (a0 / mult0) or 0.0
        local base1 = (mult1 > 1e-4) and (a1 / mult1) or 0.0
        if mult0 <= 1e-4 then base0 = base1 end
        if mult1 <= 1e-4 then base1 = base0 end
        local baseEdge = lerp(base0, base1, tEdge)
        aBefore = baseEdge * mult0
        aAfter  = baseEdge * mult1
        pbEdge  = lerp(pb0, pb1, tEdge)
        sEdge   = (s0 and s1) and lerp(s0, s1, tEdge) or nil
        ex = lerp(ax, bx, tEdge)
        ey = lerp(ay, by, tEdge)
        ez = lerp(az, bz, tEdge)
    end
    if a0 > 0.008 or aBefore > 0.008 then
        pushRunSeg(ax, ay, az, ex, ey, ez, a0, aBefore, pb0, pbEdge, s0, sEdge)
    end
    flushRun()
    if aAfter > 0.008 or a1 > 0.008 then
        pushRunSeg(ex, ey, ez, bx, by, bz, aAfter, a1, pbEdge, pb1, sEdge, s1)
    end
end

local function subdivideNearSeg(i)
    local pc = projCtx
    local i2 = i + 1
    local ptsX, ptsY, ptsZ = pc.ptsX, pc.ptsY, pc.ptsZ
    local alphas, blends, samples = pc.alphas, pc.blends, pc.samples
    local sp0, sp1 = samples[i], samples[i2]
    local subN = 8
    local invSub = 0.125
    local subS, subArc, subPm, subEnv = pc.subS, pc.subArc, pc.subPm, pc.subEnv
    if nsWantPulse then
        local s0, s1 = sp0.s, sp1.s
        local arc0, arc1 = sp0.arc, sp1.arc
        local hasArc = (arc0 ~= nil and arc1 ~= nil)
        for step = 1, subN - 1 do
            local t = step * invSub
            subS[step] = s0 + (s1 - s0) * t
            subArc[step] = hasArc and (arc0 + (arc1 - arc0) * t) or nil
        end
        evalSubPulseCoords(subN - 1, nsD, nsRamp, nsBackFade, subS, subArc, subPm, subEnv)
    end

    local subX, subY, subZ = pc.subX, pc.subY, pc.subZ
    local subA, subPb, subPs = pc.subA, pc.subPb, pc.subPs
    subX[1], subY[1], subZ[1] = ptsX[i], ptsY[i], ptsZ[i]
    subA[1], subPb[1], subPs[1] = alphas[i], blends[i] or 0.0, sp0.s
    local lastK = subN + 1
    subX[lastK], subY[lastK], subZ[lastK] = ptsX[i2], ptsY[i2], ptsZ[i2]
    subA[lastK], subPb[lastK], subPs[lastK] = alphas[i2], blends[i2] or 0.0, sp1.s

    local ax, ay, az = ptsX[i], ptsY[i], ptsZ[i]
    local dx, dy, dz = ptsX[i2] - ax, ptsY[i2] - ay, ptsZ[i2] - az
    local s0, ds = sp0.s, sp1.s - sp0.s
    local sm0, dsm = nsSmRaw[i] or 0.0, (nsSmRaw[i2] or 0.0) - (nsSmRaw[i] or 0.0)
    local occ0, docc = sSampleOcc[i] or 1.0, (sSampleOcc[i2] or 1.0) - (sSampleOcc[i] or 1.0)
    for step = 1, subN - 1 do
        local t = step * invSub
        local k = step + 1
        subX[k] = ax + dx * t
        subY[k] = ay + dy * t
        subZ[k] = az + dz * t
        local ps1 = s0 + ds * t
        subPs[k] = ps1
        local dNear
        do
            local ddx = (sp0.x + (sp1.x - sp0.x) * t) - pc.refX
            local ddy = (sp0.y + (sp1.y - sp0.y) * t) - pc.refY
            if curRefZ then
                local ddz = ((sp0.z + nsZOff) + (sp1.z - sp0.z) * t) - curRefZ
                dNear = math_sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
            else
                dNear = math_sqrt(ddx * ddx + ddy * ddy)
            end
        end
        local sm = (ps1 <= -nsBackFade) and 0.0 or ((sm0 + dsm * t) * smoothstep(nsLo, nsHi, dNear))
        local pm = nsWantPulse and subPm[step] or 0.0
        local pmEnv = nsWantPulse and subEnv[step] or 0.0
        local av = (sm * (1.0 - pm) + pm) * nsMasterOp * (occ0 + docc * t)
        if av > 0.008 then
            subA[k] = av
            subPb[k] = pmEnv
        else
            subA[k] = 0.0
            subPb[k] = 0.0
        end
    end
    emitSubRunChain(subN, false)
end

local function runLayerProjectionLoop(iLo, iHi)
    local pc = projCtx
    local alphas = pc.alphas
    local ptsX = pc.ptsX
    local occEdges = pc.occEdges
    local samples = pc.samples
    for i = iLo, iHi - 1 do
        if alphas[i] > 0.008 or alphas[i + 1] > 0.008 then
            if ptsX[i] and ptsX[i + 1] then
                local tEdge = occEdges and occEdges[i] or nil
                if tEdge then
                    pushOccSplitSeg(i, tEdge)
                elseif nsActive and segOverlapsNearBand(samples[i], samples[i + 1], nsZOff, nsLo, nsHi) then
                    subdivideNearSeg(i)
                else
                    pushDirectSeg(i)
                end
            else
                flushRun()
            end
        else
            flushRun()
        end
    end
    flushRun()
end

-- Projects 3D sample arrays (ptsX, ptsY, ptsZ) into flat run arrays runX..runDh / runStarts / runEnds.
local function projectLayerRuns(view, ptsX, ptsY, ptsZ, alphas, blends, hardOcc, occEdges, ghostMult, samples, iLo, iHi, refX, refY)
    runCount = 0
    runPts = 0
    runCurStart = 0
    local pc = projCtx
    pc.ptsX, pc.ptsY, pc.ptsZ = ptsX, ptsY, ptsZ
    pc.alphas, pc.blends = alphas, blends
    pc.hardOcc, pc.occEdges, pc.ghostMult = hardOcc, occEdges, ghostMult
    pc.samples, pc.refX, pc.refY = samples, refX, refY
    runLayerProjectionLoop(iLo, iHi)
    return runCount
end

-- Returns true if segment [s0..s1] / [arc0..arc1] overlaps any active pulse wavefront transition.
local function segOverlapsOnePulseFront(i, s0, s1, arc0, arc1)
    local wl = pwWorld[i] and (arc0 ~= nil) and (arc1 ~= nil)
    local a = wl and arc0 or s0
    local b = wl and arc1 or s1
    local c0 = math_min(a, b)
    local c1 = math_max(a, b)
    local pad = pwLead[i] * 1.25
    local fr = pwFront[i]
    return math_min(c1 - (fr - pad), (fr + pad) - c0) >= 0.0
end

local function segOverlapsPulseFront(s0, s1, arc0, arc1)
    local n = pwCount
    if n == 0 then return false end
    if n == 1 then
        return segOverlapsOnePulseFront(1, s0, s1, arc0, arc1)
    end
    if n == 2 then
        return segOverlapsOnePulseFront(1, s0, s1, arc0, arc1)
            or segOverlapsOnePulseFront(2, s0, s1, arc0, arc1)
    end
    if n == 3 then
        return segOverlapsOnePulseFront(1, s0, s1, arc0, arc1)
            or segOverlapsOnePulseFront(2, s0, s1, arc0, arc1)
            or segOverlapsOnePulseFront(3, s0, s1, arc0, arc1)
    end
    for i = 1, n do
        if segOverlapsOnePulseFront(i, s0, s1, arc0, arc1) then
            return true
        end
    end
    return false
end

local function calcMorphSubN(i)
    local pc = projCtx
    local i2 = i + 1
    local sp0, sp1 = pc.samples[i], pc.samples[i2]
    do
        local s0, s1 = sp0.s, sp1.s
        local segArc = math_abs((sp1.arc or s1) - (sp0.arc or s0))
        local dcx = sp0.x - pc.camX
        local dcy = sp0.y - pc.camY
        local dCam = math_max(4.0, math_sqrt(dcx * dcx + dcy * dcy))
        local distScale = math_min(6.0, math_max(1.0, dCam * (1.0 / 18.0)))
        local effStep = pc.baseStep * distScale
        if segArc <= effStep * 1.25 then return 0 end
        local dPb = math_abs((pc.blends[i2] or 0.0) - (pc.blends[i] or 0.0))
        local overFront = segOverlapsPulseFront(s0, s1, sp0.arc, sp1.arc)
        local morphPx = pc.absRadSpan * (overFront and 1.0 or dPb) * (pc.pxPerM / dCam)
        if (morphPx >= 0.75) and (overFront or dPb > 0.035) then
            return math_min(16, math_max(2, math_floor(segArc / effStep + 0.5)))
        end
    end
    if pc.hasWorldPulse and pc.hasRibNear
        and segOverlapsNearBand(sp0, sp1, pc.zOffset, pc.ribNearLo, pc.ribNearHi) then
        return 8
    end
    return 0
end

local function subdivideMorphSeg(i, subN)
    local pc = projCtx
    local i2 = i + 1
    local ptsX, ptsY, ptsZ = pc.ptsX, pc.ptsY, pc.ptsZ
    local alphas, blends, samples = pc.alphas, pc.blends, pc.samples
    local sp0, sp1 = samples[i], samples[i2]
    local invSub = 1.0 / subN
    local subS, subArc, subPm, subEnv = pc.subS, pc.subArc, pc.subPm, pc.subEnv
    do
        local s0, s1 = sp0.s, sp1.s
        local arc0, arc1 = sp0.arc, sp1.arc
        local hasArc = (arc0 ~= nil and arc1 ~= nil)
        for step = 1, subN - 1 do
            local t = step * invSub
            subS[step] = s0 + (s1 - s0) * t
            subArc[step] = hasArc and (arc0 + (arc1 - arc0) * t) or nil
        end
        evalSubPulseCoords(subN - 1, pc.pDRib, pc.pRampRib, pc.backFade, subS, subArc, subPm, subEnv)
    end

    local subX, subY, subZ = pc.subX, pc.subY, pc.subZ
    local subA, subPb, subPs = pc.subA, pc.subPb, pc.subPs
    subX[1], subY[1], subZ[1] = ptsX[i], ptsY[i], ptsZ[i]
    subA[1], subPb[1], subPs[1] = alphas[i], blends[i] or 0.0, sp0.s
    local lastK = subN + 1
    subX[lastK], subY[lastK], subZ[lastK] = ptsX[i2], ptsY[i2], ptsZ[i2]
    subA[lastK], subPb[lastK], subPs[lastK] = alphas[i2], blends[i2] or 0.0, sp1.s

    local fallbackPb = (alphas[i2] > alphas[i]) and (blends[i2] or 0.0) or (blends[i] or 0.0)
    local smR0, dsmR = sRibSmRaw[i] or 0.0, (sRibSmRaw[i2] or 0.0) - (sRibSmRaw[i] or 0.0)
    local occ0, docc = sSampleOcc[i] or 1.0, (sSampleOcc[i2] or 1.0) - (sSampleOcc[i] or 1.0)
    local nx0, ny0 = sRibNx[i] or 1.0, sRibNy[i] or 0.0
    local dnx, dny = (sRibNx[i2] or nx0) - nx0, (sRibNy[i2] or ny0) - ny0
    local applyNear = pc.hasWorldPulse and pc.hasRibNear

    for step = 1, subN - 1 do
        local t = step * invSub
        local k = step + 1
        local ps1 = subS[step]
        local sx = sp0.x + (sp1.x - sp0.x) * t
        local sy = sp0.y + (sp1.y - sp0.y) * t
        local sz = (sp0.z + pc.zOffset) + (sp1.z - sp0.z) * t
        local sm = (ps1 <= -pc.backFade) and 0.0 or (smR0 + dsmR * t)
        if applyNear and sm > 0.0 then
            local ddx, ddy = sx - pc.refX, sy - pc.refY
            local dNear
            if curRefZ then
                local ddz = sz - curRefZ
                dNear = math_sqrt(ddx * ddx + ddy * ddy + ddz * ddz)
            else
                dNear = math_sqrt(ddx * ddx + ddy * ddy)
            end
            sm = sm * smoothstep(pc.ribNearLo, pc.ribNearHi, dNear)
        end
        local pm, pmEnv = subPm[step], subEnv[step]
        local av = (sm * (1.0 - pm) + pm) * pc.masterOp * (occ0 + docc * t)
        local pa1, ppb1
        if av > 0.008 then
            pa1, ppb1 = av, pmEnv
        else
            pa1 = 0.0
            ppb1 = (pmEnv > 0.0) and pmEnv or fallbackPb
        end
        local rnx = nx0 + dnx * t
        local rny = ny0 + dny * t
        local rnl = math_sqrt(rnx * rnx + rny * rny)
        if rnl > 1e-4 then rnx, rny = rnx / rnl, rny / rnl else rnx, rny = nx0, ny0 end
        local rad = pc.sRibR + pc.radSpan * ppb1
        subX[k] = sx + pc.sideSign * rnx * rad
        subY[k] = sy + pc.sideSign * rny * rad
        subZ[k] = sz
        subA[k] = pa1
        subPb[k] = ppb1
        subPs[k] = ps1
    end
    emitSubRunChain(subN, true)
end

local function runMorphProjectionLoop(iLo, iHi)
    local pc = projCtx
    local alphas = pc.alphas
    local ptsX = pc.ptsX
    local occEdges = pc.occEdges
    for i = iLo, iHi - 1 do
        if alphas[i] > 0.008 or alphas[i + 1] > 0.008 then
            if ptsX[i] and ptsX[i + 1] then
                local tEdge = occEdges and occEdges[i] or nil
                if tEdge then
                    pushOccSplitSeg(i, tEdge)
                else
                    local subN = calcMorphSubN(i)
                    if subN > 0 then
                        subdivideMorphSeg(i, subN)
                    else
                        pushDirectSeg(i)
                    end
                end
            else
                flushRun()
            end
        else
            flushRun()
        end
    end
    flushRun()
end

-- Subdivides only ribbon segments straddling a morphing pulse wavefront so rail radius
-- glides smoothly across sparse route vertices instead of stutter-stepping per sample.
local function projectMorphingRibbonRuns(
    view, sideSign, ptsX, ptsY, ptsZ, alphas, blends, hardOcc, occEdges, ghostMult,
    samples, iLo, iHi, refX, refY, zOffset, sRibR, pRibR, pDRib, pRampRib,
    hasWorldPulse, hasRibNear, ribNearLo, ribNearHi, masterOp, isDriving, backFade
)
    runCount = 0
    runPts = 0
    runCurStart = 0
    local pc = projCtx
    pc.ptsX, pc.ptsY, pc.ptsZ = ptsX, ptsY, ptsZ
    pc.alphas, pc.blends = alphas, blends
    pc.hardOcc, pc.occEdges, pc.ghostMult = hardOcc, occEdges, ghostMult
    pc.samples, pc.refX, pc.refY = samples, refX, refY
    pc.sideSign, pc.zOffset = sideSign, zOffset
    pc.sRibR = sRibR
    pc.radSpan = pRibR - sRibR
    pc.absRadSpan = math_abs(pRibR - sRibR)
    pc.baseStep = isDriving and 0.16 or 0.08
    pc.camX, pc.camY = view.origin.x, view.origin.y
    pc.pxPerM = view.h / (2.0 * view.tanHalfFov)
    pc.pDRib, pc.pRampRib = pDRib, pRampRib
    pc.hasWorldPulse, pc.hasRibNear = hasWorldPulse, hasRibNear
    pc.ribNearLo, pc.ribNearHi = ribNearLo, ribNearHi
    pc.masterOp, pc.backFade = masterOp, backFade
    runMorphProjectionLoop(iLo, iHi)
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

-- Exact branchless lookup tables for Bezier subdivision and collinear thinning thresholds
-- (eliminates 4-way if/elseif side-trace chains inside buildDensePolysFromRuns).
local DEV_STEPS = {}
for idx = 0, 45 do
    if idx < 4 then
        DEV_STEPS[idx] = 1
    elseif idx < 17 then
        DEV_STEPS[idx] = 4
    elseif idx < 44 then
        DEV_STEPS[idx] = 6
    else
        DEV_STEPS[idx] = 8
    end
end

local COLLIN_DIST2 = {}
for idx = 0, 21 do
    if idx < 4 then
        COLLIN_DIST2[idx] = 2.25
    elseif idx < 11 then
        COLLIN_DIST2[idx] = 9.0
    elseif idx < 20 then
        COLLIN_DIST2[idx] = 20.25
    else
        COLLIN_DIST2[idx] = 36.0
    end
end

local function evalVertexFade(sVal, dhVal)
    local k = 1.0
    if fadeState.occCount > 0 and sVal ~= nil then
        k = k * evalOccMultFlat(sVal)
    end
    if fadeState.hasNear and dhVal ~= nil then
        local invS = fadeState.invNearSpan
        if invS > 0.0 then
            local t = math_min(1.0, math_max(0.0, (dhVal - fadeState.nearLo) * invS))
            k = k * (t * t * (3.0 - 2.0 * t))
        elseif dhVal < fadeState.nearHi then
            k = 0.0
        end
    end
    return k
end

local polyCursor = 0
local segBuf = {
    c1x = preallocArray(1024), c1y = preallocArray(1024),
    c2x = preallocArray(1024), c2y = preallocArray(1024),
    len = preallocArray(1024), dev = preallocArray(1024),
    steps = preallocArray(1024), fade = preallocArray(1024),
}

local function computeRunBezier(rStart, rEnd)
    local c1xA, c1yA = segBuf.c1x, segBuf.c1y
    local c2xA, c2yA = segBuf.c2x, segBuf.c2y
    local lenA, devA, stepA = segBuf.len, segBuf.dev, segBuf.steps
    for k = rStart, rEnd - 1 do
        local i2 = k + 1
        local segLen, maxDev, steps
        do
            local x1, y1 = runX[k], runY[k]
            local x2, y2 = runX[i2], runY[i2]
            local segDx, segDy = x2 - x1, y2 - y1
            segLen = math_sqrt(segDx * segDx + segDy * segDy)

            local c1x, c1y, c2x, c2y
            do
                local i0 = (k > rStart) and (k - 1) or rStart
                local i3 = (i2 < rEnd) and (k + 2) or rEnd
                local h1x = (x2 - runX[i0]) * (1.0 / 6.0)
                local h1y = (y2 - runY[i0]) * (1.0 / 6.0)
                local h2x = (runX[i3] - x1) * (1.0 / 6.0)
                local h2y = (runY[i3] - y1) * (1.0 / 6.0)
                local maxH = segLen * 0.45
                local l1 = math_sqrt(h1x * h1x + h1y * h1y)
                local sc1 = math_min(1.0, maxH / math_max(l1, 1e-4))
                local l2 = math_sqrt(h2x * h2x + h2y * h2y)
                local sc2 = math_min(1.0, maxH / math_max(l2, 1e-4))
                c1x, c1y = x1 + h1x * sc1, y1 + h1y * sc1
                c2x, c2y = x2 - h2x * sc2, y2 - h2y * sc2
                c1xA[k], c1yA[k], c2xA[k], c2yA[k] = c1x, c1y, c2x, c2y
            end

            maxDev = 0.0
            steps = 1
            if segLen > 2.0 then
                local invLen = 1.0 / segLen
                local ux, uy = segDx * invLen, segDy * invLen
                local dev1 = math_abs((c1x - x1) * (-uy) + (c1y - y1) * ux)
                local dev2 = math_abs((c2x - x1) * (-uy) + (c2y - y1) * ux)
                maxDev = math_max(dev1, dev2)
                steps = DEV_STEPS[math_min(45, math_floor(maxDev * 20.0))]
            end
        end
        if steps == 1 and math_max(math_abs(runA[k] - runA[i2]), math_abs(runPb[k] - runPb[i2])) > 0.08 then
            steps = 2
        end
        lenA[k] = segLen
        devA[k] = maxDev
        stepA[k] = steps
    end
end

local function applyRunFadeSteps(rStart, rEnd)
    local fadeA = segBuf.fade
    for i = rStart, rEnd do
        fadeA[i] = evalVertexFade(runS[i], runDh[i])
    end
    local lenA, stepA = segBuf.len, segBuf.steps
    for k = rStart, rEnd - 1 do
        local steps = stepA[k]
        if steps < 8 then
            local i2 = k + 1
            local s1, s2 = runS[k], runS[i2]
            local dh1, dh2 = runDh[k], runDh[i2]
            local sMid = (s1 and s2) and ((s1 + s2) * 0.5) or nil
            local dhMid = (dh1 and dh2) and ((dh1 + dh2) * 0.5) or nil
            local mM = evalVertexFade(sMid, dhMid)
            local f1, f2 = fadeA[k], fadeA[i2]
            local fd = math_max(math_abs(f1 - f2), math_max(math_abs(f1 - mM), math_abs(f2 - mM)))
            if fd > 0.02 then
                local fadeSteps = math_min(8, math_max(2, math_floor(lenA[k] * 0.34 + 0.5)))
                stepA[k] = math_max(steps, fadeSteps)
            end
        end
    end
end

local function emitBezierSubsteps(k, minDist2, isLastSeg, hasFade)
    local i2 = k + 1
    local steps = segBuf.steps[k]
    local invSteps = 1.0 / steps
    local pc = polyCursor
    for step = 1, steps do
        local t = step * invSteps
        local nx, ny
        do
            local mt = 1.0 - t
            local mt2 = mt * mt
            local t2 = t * t
            local w0 = mt2 * mt
            local w1 = 3.0 * mt2 * t
            local w2 = 3.0 * mt * t2
            local w3 = t2 * t
            nx = w0 * runX[k] + w1 * segBuf.c1x[k] + w2 * segBuf.c2x[k] + w3 * runX[i2]
            ny = w0 * runY[k] + w1 * segBuf.c1y[k] + w2 * segBuf.c2y[k] + w3 * runY[i2]
        end
        local keep
        do
            local ddx = nx - polyX[pc]
            local ddy = ny - polyY[pc]
            keep = (ddx * ddx + ddy * ddy) >= minDist2 or (isLastSeg and step == steps)
        end
        if keep then
            local mk = 1.0
            if hasFade then
                if step == steps then
                    mk = segBuf.fade[i2]
                else
                    local s1, s2 = runS[k], runS[i2]
                    local dh1, dh2 = runDh[k], runDh[i2]
                    local sVal = (s1 and s2) and (s1 + (s2 - s1) * t) or nil
                    local dhVal = (dh1 and dh2) and (dh1 + (dh2 - dh1) * t) or nil
                    mk = evalVertexFade(sVal, dhVal)
                end
            end
            local d1, a1, pb1 = runD[k], runA[k], runPb[k]
            pc = pc + 1
            polyX[pc]  = nx
            polyY[pc]  = ny
            polyD[pc]  = d1 + (runD[i2] - d1) * t
            polyA[pc]  = (a1 + (runA[i2] - a1) * t) * mk
            polyPb[pc] = pb1 + (runPb[i2] - pb1) * t
        end
    end
    polyCursor = pc
end

local function emitSingleSeg(k, rEnd, dMid, minDist2, hasFade)
    local i2 = k + 1
    local pc = polyCursor
    local x2, y2 = runX[i2], runY[i2]
    local a2F = runA[i2] * (hasFade and segBuf.fade[i2] or 1.0)
    local pb2 = runPb[i2]
    if segBuf.len[k] > 2.0 and segBuf.dev[k] < 0.05
        and math_abs(a2F - polyA[pc]) < 0.04
        and math_abs(pb2 - polyPb[pc]) < 0.04 then
        local i3 = (i2 < rEnd) and (k + 2) or rEnd
        local ax, ay = x2 - polyX[pc], y2 - polyY[pc]
        local bx, by = runX[i3] - x2, runY[i3] - y2
        local la2, lb2 = ax * ax + ay * ay, bx * bx + by * by
        if la2 > 1e-4 and lb2 > 1e-4 then
            local dot = ax * bx + ay * by
            if dot > 0.0 and (dot * dot >= 0.997 * la2 * lb2) then
                local bucket = math_min(21, math_max(0, math_floor((dMid - 1e-4) * 0.2)))
                minDist2 = COLLIN_DIST2[bucket]
            end
        end
    end
    local ddx = x2 - polyX[pc]
    local ddy = y2 - polyY[pc]
    if (ddx * ddx + ddy * ddy) >= minDist2 or (i2 == rEnd) then
        pc = pc + 1
        polyX[pc]  = x2
        polyY[pc]  = y2
        polyD[pc]  = runD[i2]
        polyA[pc]  = a2F
        polyPb[pc] = pb2
        polyCursor = pc
    end
end

local function emitRunPolys(rStart, rEnd, hasFade)
    local devA, stepA = segBuf.dev, segBuf.steps
    for k = rStart, rEnd - 1 do
        local i2 = k + 1
        local dMid = (runD[k] + runD[i2]) * 0.5
        local minDist2 = (dMid > 60.0 and devA[k] < 0.5) and 4.0 or 1.44
        if stepA[k] == 1 then
            emitSingleSeg(k, rEnd, dMid, minDist2, hasFade)
        else
            emitBezierSubsteps(k, minDist2, i2 == rEnd, hasFade)
        end
    end
end

-- Single-pass O(n) corridor coalescer (Reumann-Witkam): collapses redundant near-collinear
-- vertices in one flat loop (low register pressure, zero JIT coalescing aborts) while
-- guaranteeing <=0.22px corridor error, smooth alpha/pulse fades, and exact corner entry vertices.
local function coalescePolyline(pStart, pEnd)
    if (pEnd - pStart) < 2 then return pEnd end
    local write = pStart
    local ax, ay = polyX[pStart], polyY[pStart]
    local ux, uy = 0.0, 0.0
    local hasDir = false
    local prevAlong = 0.0

    for i = pStart + 1, pEnd - 1 do
        local keep = false
        local bx, by = polyX[i], polyY[i]
        do
            local dx, dy = bx - ax, by - ay
            local dist2 = dx * dx + dy * dy
            if not hasDir and dist2 > 1e-4 then
                local inv = 1.0 / math_sqrt(dist2)
                ux, uy = dx * inv, dy * inv
                prevAlong = dist2 * inv
                hasDir = true
            end
            if dist2 > 6400.0 then
                keep = true
            elseif hasDir then
                local perpCap = 0.22 + math_min(0.14, math_max(0.0, (polyD[write] - 20.0) * 0.005))
                local along = dx * ux + dy * uy
                local perp = dx * uy - dy * ux
                if along < prevAlong or math_abs(perp) > perpCap then
                    keep = true
                else
                    local nx, ny = polyX[i + 1] - ax, polyY[i + 1] - ay
                    local nAlong = nx * ux + ny * uy
                    local nPerp = nx * uy - ny * ux
                    if nAlong < along or math_abs(nPerp) > perpCap then
                        keep = true
                    else
                        prevAlong = along
                    end
                end
            end
        end

        if not keep then
            local aa = polyA[write]
            local aVis = (aa > 0.004)
            local ba, na = polyA[i], polyA[i + 1]
            if (ba > 0.004) ~= aVis or (na > 0.004) ~= aVis
                or math_abs(ba - aa) > 0.045 or math_abs(na - aa) > 0.055 then
                keep = true
            else
                local apb = polyPb[write]
                if math_abs(polyPb[i] - apb) > 0.06 or math_abs(polyPb[i + 1] - apb) > 0.07 then
                    keep = true
                else
                    local ad = polyD[write]
                    -- Past 25-65m perspective width hits its minimum pixel floor; relax depth splits branchlessly.
                    local dFrac = math_min(0.32, 0.12 + math_max(0.0, (ad - 25.0) * 0.005))
                    local dCap = (ad > 1.2 and ad or 1.2) * dFrac
                    if math_abs(polyD[i] - ad) > dCap or math_abs(polyD[i + 1] - ad) > dCap then
                        keep = true
                    end
                end
            end
        end

        if keep then
            write = write + 1
            if write ~= i then
                polyX[write]  = bx
                polyY[write]  = by
                polyD[write]  = polyD[i]
                polyA[write]  = polyA[i]
                polyPb[write] = polyPb[i]
            end
            ax, ay = bx, by
            hasDir = false
            prevAlong = 0.0
        end
    end

    write = write + 1
    if write ~= pEnd then
        polyX[write]  = polyX[pEnd]
        polyY[write]  = polyY[pEnd]
        polyD[write]  = polyD[pEnd]
        polyA[write]  = polyA[pEnd]
        polyPb[write] = polyPb[pEnd]
    end
    return write
end

-- Subdivides projected runs [1..runCount] into flat dense Bezier polylines in polyX..polyNy.
local function buildDensePolysFromRuns(rc, occIntervals, occCount, occFade, ghostMult, hasNear, nearLo, nearHi)
    fadeState.occCount = occCount
    fadeState.occFade = occFade
    fadeState.invOccFade = (occFade > 0.01) and (1.0 / occFade) or 0.0
    fadeState.ghostMult = ghostMult
    fadeState.hasNear = hasNear
    fadeState.nearLo = nearLo
    fadeState.nearHi = nearHi
    fadeState.invNearSpan = (nearHi > nearLo) and (1.0 / (nearHi - nearLo)) or 0.0
    if occCount > 0 and occIntervals then
        for k = 1, occCount do
            local iv = occIntervals[k]
            occIvA[k] = iv[1]
            occIvB[k] = iv[2]
        end
    end

    local polyCount = 0
    polyCursor = 0
    local hasFade = (occCount > 0) or hasNear

    for r = 1, rc do
        local rStart = runStarts[r]
        local rEnd = runEnds[r]
        local m = rEnd - rStart + 1
        if m >= 2 then
            local pStart = polyCursor + 1
            polyCursor = pStart
            local m0 = hasFade and evalVertexFade(runS[rStart], runDh[rStart]) or 1.0
            polyX[pStart]  = runX[rStart]
            polyY[pStart]  = runY[rStart]
            polyD[pStart]  = runD[rStart]
            polyA[pStart]  = runA[rStart] * m0
            polyPb[pStart] = runPb[rStart]

            if m == 2 then
                local i1, i2 = rStart, rStart + 1
                local steps = 1
                if hasFade then
                    local m2 = evalVertexFade(runS[i2], runDh[i2])
                    if math_abs(m0 - m2) > 0.02 then steps = 8 end
                end
                local x1, y1, d1, a1, pb1, s1, dh1 = runX[i1], runY[i1], runD[i1], runA[i1], runPb[i1], runS[i1], runDh[i1]
                local x2, y2, d2, a2, pb2, s2, dh2 = runX[i2], runY[i2], runD[i2], runA[i2], runPb[i2], runS[i2], runDh[i2]
                local pc = polyCursor
                for step = 1, steps do
                    local t = step / steps
                    local sVal = (s1 and s2) and (s1 + (s2 - s1) * t) or nil
                    local dhVal = (dh1 and dh2) and (dh1 + (dh2 - dh1) * t) or nil
                    local mk = hasFade and evalVertexFade(sVal, dhVal) or 1.0
                    pc = pc + 1
                    polyX[pc]  = x1 + (x2 - x1) * t
                    polyY[pc]  = y1 + (y2 - y1) * t
                    polyD[pc]  = d1 + (d2 - d1) * t
                    polyA[pc]  = (a1 + (a2 - a1) * t) * mk
                    polyPb[pc] = pb1 + (pb2 - pb1) * t
                end
                polyCursor = pc
            else
                computeRunBezier(rStart, rEnd)
                if hasFade then
                    applyRunFadeSteps(rStart, rEnd)
                end
                emitRunPolys(rStart, rEnd, hasFade)
            end

            if (polyCursor - pStart + 1) >= 2 then
                polyCursor = coalescePolyline(pStart, polyCursor)
                computePolyNormals(pStart, polyCursor)
                polyCount = polyCount + 1
                polyStarts[polyCount] = pStart
                polyEnds[polyCount] = polyCursor
            else
                polyCursor = pStart - 1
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
    local invD = 1.0 / denom
    local qpx, qpy = cx - ax, cy - ay
    local t = (qpx * r2y - qpy * r2x) * invD
    local u = (qpx * r1y - qpy * r1x) * invD
    if math_max(math_abs(t - 0.5), math_abs(u - 0.5)) <= 0.55 then
        t = math_min(1.0, math_max(0.0, t))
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

-- Populates stHw[1..n] and stA[1..n] for shell strip L with branchless 5->3->1 energy-conserving LOD.
-- Splitting per-L loops keeps each inner loop branch-free so LuaJIT emits straight-line traces.
local function fillShellStripBuffers(L, n, wFrac, aWeight, wA1, wA2, wA4, wA5)
    local halfWFrac = wFrac * 0.5
    if L == 2 or L == 4 then
        for i = 1, n do
            local bw = shBaseHw[i]
            local hw = bw * halfWFrac
            stHw[i] = hw >= 0.05 and hw or 0.0
            local a = math_min(0.22, math_max(0.0, shBaseA[i] * aWeight))
            local u5 = math_min(1.0, math_max(0.0, (bw - 10.0) * 0.2))
            stA[i] = a * (u5 * u5 * (3.0 - 2.0 * u5))
        end
    elseif L == 1 then
        for i = 1, n do
            local bw = shBaseHw[i]
            local hw = bw * halfWFrac
            stHw[i] = hw >= 0.05 and hw or 0.0
            local ba = shBaseA[i]
            local a = math_min(0.22, math_max(0.0, ba * aWeight))
            local u5 = math_min(1.0, math_max(0.0, (bw - 10.0) * 0.2))
            local k5 = 1.0 - (u5 * u5 * (3.0 - 2.0 * u5))
            local a2 = math_min(0.22, math_max(0.0, ba * wA2))
            a = 1.0 - (1.0 - a) * (1.0 - k5 * a2 * 0.30)
            local u3 = math_min(1.0, math_max(0.0, (bw - 3.5) * (1.0 / 3.0)))
            stA[i] = a * (u3 * u3 * (3.0 - 2.0 * u3))
        end
    elseif L == 5 then
        for i = 1, n do
            local bw = shBaseHw[i]
            local hw = bw * halfWFrac
            stHw[i] = hw >= 0.05 and hw or 0.0
            local ba = shBaseA[i]
            local a = math_min(0.22, math_max(0.0, ba * aWeight))
            local u5 = math_min(1.0, math_max(0.0, (bw - 10.0) * 0.2))
            local k5 = 1.0 - (u5 * u5 * (3.0 - 2.0 * u5))
            local a4 = math_min(0.22, math_max(0.0, ba * wA4))
            a = 1.0 - (1.0 - a) * (1.0 - k5 * a4 * 0.50)
            local u3 = math_min(1.0, math_max(0.0, (bw - 3.5) * (1.0 / 3.0)))
            stA[i] = a * (u3 * u3 * (3.0 - 2.0 * u3))
        end
    else -- L == 3 (always kept; absorbs 2 & 4 over 10..15px, then 1 & 5 over 3.5..6.5px)
        for i = 1, n do
            local bw = shBaseHw[i]
            local ba = shBaseA[i]
            local a = math_min(0.22, math_max(0.0, ba * aWeight))
            local u5 = math_min(1.0, math_max(0.0, (bw - 10.0) * 0.2))
            local k5 = 1.0 - (u5 * u5 * (3.0 - 2.0 * u5))
            local a2 = math_min(0.22, math_max(0.0, ba * wA2))
            local a4 = math_min(0.22, math_max(0.0, ba * wA4))
            a = 1.0 - (1.0 - a) * (1.0 - k5 * a2 * 0.70) * (1.0 - k5 * a4 * 0.50)
            local u3 = math_min(1.0, math_max(0.0, (bw - 3.5) * (1.0 / 3.0)))
            local k3 = 1.0 - (u3 * u3 * (3.0 - 2.0 * u3))
            local a1 = math_min(0.22, math_max(0.0, ba * wA1))
            local a1Eff = 1.0 - (1.0 - a1) * (1.0 - a2 * 0.30)
            local a5 = math_min(0.22, math_max(0.0, ba * wA5))
            local a5Eff = 1.0 - (1.0 - a5) * (1.0 - a4 * 0.50)
            stA[i] = 1.0 - (1.0 - a) * (1.0 - k3 * a1Eff * 0.50) * (1.0 - k3 * a5Eff * 0.65)
            local hw = bw * (wFrac + 0.16 * k3) * 0.5
            stHw[i] = hw >= 0.05 and hw or 0.0
        end
    end
end

local function drawShellPolys(list, polyCount, r, g, b, sShellW, pShellW, sShellL, pShellL, refPx, shellMinPx, shellMaxPx)
    local sr, sg, sb = brightenRGB(r, g, b, 0.04)
    local maxCapBase = shellMaxPx * 1.8
    local wA1 = SHELL_AWEIGHT[1]
    local wA2 = SHELL_AWEIGHT[2]
    local wA4 = SHELL_AWEIGHT[4]
    local wA5 = SHELL_AWEIGHT[5]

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

        -- Smoothly fold intermediate strips 2 & 4 into {1, 3, 5} over 10..15 px, then fold outer
        -- strips 1 & 5 into center strip 3 over 3.5..6.5 px (conserves radial energy within ~2%).
        if anyVis then
            for L = 1, SHELL_COUNT do
                local skipStrip = ((L == 2 or L == 4) and maxBaseW <= 10.0)
                    or ((L == 1 or L == 5) and maxBaseW <= 3.5)
                if not skipStrip then
                    fillShellStripBuffers(L, n, SHELL_WFRAC[L], SHELL_AWEIGHT[L], wA1, wA2, wA4, wA5)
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
                local glowA = math_min(0.20, math_max(0.0, a * 0.11 * lParam))
                -- Drop only visually imperceptible far ribbon halos (<0.5px overhang or <=4/255 alpha), branchless.
                local uCw = math_min(1.0, math_max(0.0, (cw - 0.65) * (1.0 / 0.30)))
                local uGa = math_min(1.0, math_max(0.0, (glowA - 0.010) * (1.0 / 0.012)))
                glowA = glowA * (uCw * uCw * (3.0 - 2.0 * uCw)) * (uGa * uGa * (3.0 - 2.0 * uGa))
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

-- Module-level sample-mask evaluation context and lean per-layer loops (isolates
-- evalPulseScalar / smoothstep side exits from Render.drawSplineBeam's 100+ locals).
local maskCtx = {
    sdh = preallocArray(512),
    tmpPm = preallocArray(512),
    tmpEnv = preallocArray(512),
    needSdh = false,
    useSmoothOcc = true,
    activeOcc = nil,
    ghostMult = 0.0,
    zOffset = 0.0,
    refX = 0.0, refY = 0.0,
    wipeDir = 0, wipeLo = 0.0, wipeFront = 0.0,
    masterOp = 1.0,
    steadyKind = nil, steadyMaskFn = nil,
    stBackFade = 0.0, stEndFade = 0.0, stEndCap = 0.0,
    pulseKind = nil, pBackFade = 3.0,
    hasWorldPulse = false,
    wantSteady = false, wantPulse = false,
    stH = 0.0, stBand = 0.0, steadyFn = nil,
    hasNear = false, nearLo = 0.0, nearHi = 0.0,
    pD = 1.2, pRamp = 0.0, pulseFn = nil,
}

local function fillSampleBase(samples, iLo, iHi)
    local mc = maskCtx
    local useSmoothOcc = mc.useSmoothOcc
    local activeOcc = mc.activeOcc
    local ghostMult = mc.ghostMult
    local zOffset = mc.zOffset
    local wipeDir = mc.wipeDir
    local wipeLo, wipeFront = mc.wipeLo, mc.wipeFront
    local needSdh = mc.needSdh
    local refX, refY = mc.refX, mc.refY
    local sdhArr = mc.sdh
    for i = iLo, iHi do
        local s = samples[i]
        local occ = useSmoothOcc and 1.0 or ((activeOcc and activeOcc[i]) and ghostMult or 1.0)
        if wipeDir ~= 0 then
            local w = smoothstep(wipeLo, wipeFront, s.s)
            if wipeDir > 0 then w = 1.0 - w end
            occ = occ * w
        end
        local cz = s.z + zOffset
        sCx[i] = s.x
        sCy[i] = s.y
        sCz[i] = cz
        sSampleOcc[i] = occ
        if needSdh then
            local sdx, sdy = s.x - refX, s.y - refY
            if curRefZ then
                local sdz = cz - curRefZ
                sdhArr[i] = math_sqrt(sdx * sdx + sdy * sdy + sdz * sdz)
            else
                sdhArr[i] = math_sqrt(sdx * sdx + sdy * sdy)
            end
        end
    end
end

local function evalLayerSteadyPass(samples, iLo, iHi, outSmRaw)
    local mc = maskCtx
    if not mc.wantSteady then
        for i = iLo, iHi do
            outSmRaw[i] = 0.0
        end
        return
    end
    local kind = mc.steadyKind
    if kind == "steady_layers" then
        local stH, stBand = mc.stH, mc.stBand
        local stEndCap, stEndFade, stBackFade = mc.stEndCap, mc.stEndFade, mc.stBackFade
        for i = iLo, iHi do
            outSmRaw[i] = evalSteadyScalar(samples[i].s, stH, stBand, stEndCap, stEndFade, stBackFade)
        end
    elseif kind == "turn" then
        local td = mc.steadyMaskFn
        for i = iLo, iHi do
            outSmRaw[i] = evalTurnScalar(samples[i].s, td)
        end
    elseif mc.steadyFn then
        local fn = mc.steadyFn
        for i = iLo, iHi do
            outSmRaw[i] = fn(samples[i])
        end
    else
        for i = iLo, iHi do
            outSmRaw[i] = 0.0
        end
    end
end

-- Evaluates a single pulse wave across samples[iLo..iHi], accumulating max into outPm/outEnv.
-- Keeping wave index as the outer loop prevents N-way unrolling inside evalLayerMaskSamples
-- (which otherwise overflows x86-64's 16 XMM registers on 3+ overlapping waves).
local function accumPulseWaveSamples(samples, iLo, iHi, w, D, ramp, bf, outPm, outEnv)
    local wlWave = pwWorld[w]
    local startC = pwStart[w]
    local callStartC = wlWave and pwCallStart[w] or 0.0
    local minEnvC = callStartC - bf
    local reachC = pwReach[w]
    local frontC = pwFront[w]
    local invV = pwInvV[w]
    local elapsed = pwElapsed[w]
    local lead = pwLead[w]
    local invLead = pwInvLead[w]
    local farStart = pwFarStart[w]
    local spawn = pwSpawn[w]
    local hasRamp = ramp > 0.0
    local rampEnd = startC + ramp

    for i = iLo, iHi do
        local s = samples[i]
        local sv = s.s
        if sv >= -bf then
            local arc = s.arc
            local wl = wlWave and (arc ~= nil)
            local coord = wl and arc or sv
            if (not wl or coord >= minEnvC) and coord <= reachC then
                local env = 0.0
                if coord <= frontC then
                    local tHit = math_max(0.0, (coord - startC) * invV)
                    local age = elapsed - tHit
                    if age >= 0.0 and age < D then
                        env = 1.0 - smoothstep(0.0, D, age)
                    end
                else
                    local ahead = coord - frontC
                    if ahead < lead then
                        local z = ahead * invLead
                        env = math_exp(-(z * z))
                    end
                end
                if env > 0.004 then
                    local far = 1.0 - smoothstep(farStart, reachC, coord)
                    local envF = env * far * spawn
                    local val = 0.0
                    if (not wl) or coord >= startC then
                        local near = hasRamp and smoothstep(startC, rampEnd, coord) or 1.0
                        val = envF * near
                    end
                    if envF > outEnv[i] then outEnv[i] = envF end
                    if val > outPm[i] then outPm[i] = val end
                end
            end
        end
    end
end

local function evalLayerPulsePass(samples, iLo, iHi, outPm, outEnv)
    local mc = maskCtx
    for i = iLo, iHi do
        outPm[i] = 0.0
        outEnv[i] = 0.0
    end
    if not mc.wantPulse then return false end
    if mc.pulseKind == "pulse_layers" then
        local nw = pwCount
        if nw <= 0 then return false end
        local D = mc.pD
        local ramp = mc.pRamp
        local bf = mc.pBackFade or 0.5
        for w = 1, nw do
            accumPulseWaveSamples(samples, iLo, iHi, w, D, ramp, bf, outPm, outEnv)
        end
        return true
    elseif mc.pulseFn then
        local fn = mc.pulseFn
        for i = iLo, iHi do
            local p = fn(samples[i])
            outPm[i] = p
            outEnv[i] = p
        end
        return true
    end
    return false
end

local function evalLayerMaskSamples(samples, iLo, iHi, outSmRaw, outA, outPb)
    evalLayerSteadyPass(samples, iLo, iHi, outSmRaw)
    local mc = maskCtx
    local tmpPm = mc.tmpPm
    local tmpEnv = mc.tmpEnv
    local hasP = evalLayerPulsePass(samples, iLo, iHi, tmpPm, tmpEnv)
    local sdhArr = mc.sdh
    local applyNear = mc.hasWorldPulse and mc.hasNear and mc.needSdh
    local nearLo, nearHi = mc.nearLo, mc.nearHi
    local masterOp = mc.masterOp
    local anyVis = false
    if hasP then
        for i = iLo, iHi do
            local sm = outSmRaw[i]
            if applyNear and sm > 0.0 then
                sm = sm * smoothstep(nearLo, nearHi, sdhArr[i])
            end
            local a, pb = evalLayerAlpha(sm, tmpPm[i], tmpEnv[i], sSampleOcc[i], masterOp)
            outA[i] = a
            outPb[i] = pb
            if a > 0.0 then anyVis = true end
        end
    else
        for i = iLo, iHi do
            local sm = outSmRaw[i]
            if applyNear and sm > 0.0 then
                sm = sm * smoothstep(nearLo, nearHi, sdhArr[i])
            end
            local a = 0.0
            if sm > 0.008 then
                local av = sm * masterOp * sSampleOcc[i]
                if av > 0.008 then a = av end
            end
            outA[i] = a
            outPb[i] = 0.0
            if a > 0.0 then anyVis = true end
        end
    end
    return anyVis
end

local function copyCenterMaskToShell(iLo, iHi)
    local anyShell = false
    for i = iLo, iHi do
        local a = sCoreA[i]
        sShellSmRaw[i] = sCoreSmRaw[i]
        sShellA[i] = a
        sShellPb[i] = sCorePb[i]
        if a > 0.0 then anyShell = true end
    end
    return anyShell
end

local function buildRibbonSides(samples, n, iLo, iHi, occEdges, sRibR, pRibR)
    local radSpan = pRibR - sRibR
    for i = iLo, iHi do
        local ra = sRibA[i]
        local onOccEdge = occEdges ~= nil and (occEdges[i] ~= nil or occEdges[i - 1] ~= nil)
        if ra > 0.0 or onOccEdge then
            local s = samples[i]
            local rx, ry = sideVector(samples, n, i)
            local rad = sRibR + radSpan * sRibPb[i]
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

-- Narrows [1..n] to the smallest monotonic sample span overlapping active steady/pulse descriptors
-- (padded by 2 samples on each end so fade transitions and ribbon boundaries stay exact).
local function computeActiveSampleWindow(samples, n, anySteady, anyPulse, steadyKind, steadyMaskFn, pulseKind, pBackFade, stBackFade, stEndCap, maxStH)
    if n < 8 or samples[1].s > samples[n].s then
        return 1, n
    end
    if anySteady and steadyKind ~= "steady_layers" and steadyKind ~= "turn" then
        return 1, n
    end
    if anyPulse and pulseKind ~= "pulse_layers" then
        return 1, n
    end

    local minS, maxS = 1e9, -1e9
    if anySteady then
        if steadyKind == "steady_layers" then
            if -stBackFade < minS then minS = -stBackFade end
            local hi = math_min(maxStH, stEndCap)
            if hi > maxS then maxS = hi end
        elseif steadyKind == "turn" then
            if steadyMaskFn.sStart < minS then minS = steadyMaskFn.sStart end
            if steadyMaskFn.sEnd > maxS then maxS = steadyMaskFn.sEnd end
        end
    end
    if anyPulse and pwCount > 0 then
        local hasArc = (samples[1].arc ~= nil)
        local pArc = hasArc and (samples[1].arc - samples[1].s) or 0.0
        for w = 1, pwCount do
            local wMin, wMax
            if pwWorld[w] and hasArc then
                wMin = math_max(-pBackFade, math_min(pwStart[w], pwCallStart[w] - pBackFade) - pArc)
                wMax = math_min(pwReach[w], pwFront[w] + pwLead[w]) - pArc
            else
                wMin = -pBackFade
                wMax = math_min(pwReach[w], pwFront[w] + pwLead[w])
            end
            if wMin < minS then minS = wMin end
            if wMax > maxS then maxS = wMax end
        end
    end
    if minS > maxS or samples[n].s < minS or samples[1].s > maxS then
        return 0, 0
    end

    -- Lower bound: first index with samples[i].s >= minS, padded -2.
    local lo, hi = 1, n
    while lo < hi do
        local mid = math_floor((lo + hi) * 0.5)
        if samples[mid].s < minS then lo = mid + 1 else hi = mid end
    end
    local iLo = math_max(1, lo - 2)

    -- Upper bound: last index with samples[i].s <= maxS, padded +2.
    lo, hi = iLo, n
    while lo < hi do
        local mid = math_floor((lo + hi + 1) * 0.5)
        if samples[mid].s > maxS then hi = mid - 1 else lo = mid end
    end
    local iHi = math_min(n, lo + 2)
    return iLo, iHi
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
    local dev = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.beam_mask) end

    local mc = maskCtx
    mc.needSdh = needSdh
    mc.useSmoothOcc = useSmoothOcc
    mc.activeOcc = activeOcc
    mc.ghostMult = ghostMult
    mc.zOffset = zOffset
    mc.refX = refX
    mc.refY = refY
    mc.wipeDir = wipeDir
    mc.wipeLo = wipeLo
    mc.wipeFront = wipeFront
    mc.masterOp = masterOp
    mc.steadyKind = steadyKind
    mc.steadyMaskFn = steadyMaskFn
    mc.stBackFade = stBackFade
    mc.stEndFade = stEndFade
    mc.stEndCap = stEndCap
    mc.pulseKind = pulseKind
    mc.pBackFade = pBackFade
    mc.hasWorldPulse = hasWorldPulse

    local iLo, iHi = computeActiveSampleWindow(
        samples, n,
        wantCoreSteady or wantShellSteady or wantRibbonSteady,
        wantCorePulse or wantShellPulse or wantRibbonPulse,
        steadyKind, steadyMaskFn, pulseKind, pBackFade, stBackFade, stEndCap,
        math_max(wantCoreSteady and stCoreH or 0.0, math_max(wantShellSteady and stShellH or 0.0, wantRibbonSteady and stRibH or 0.0))
    )
    if iLo <= 0 or iHi <= iLo then
        if dev then dev.scopeEnd(dev.SLOT.beam_mask) end
        return
    end

    fillSampleBase(samples, iLo, iHi)

    if wantCore then
        mc.wantSteady = wantCoreSteady
        mc.wantPulse = wantCorePulse
        mc.stH = stCoreH
        mc.stBand = stCoreBand
        mc.steadyFn = coreSteadyFn
        mc.hasNear = hasCoreNear
        mc.nearLo = coreNearLo
        mc.nearHi = coreNearHi
        mc.pD = pDCore
        mc.pRamp = pRampCore
        mc.pulseFn = corePulseFn
        anyCore = evalLayerMaskSamples(samples, iLo, iHi, sCoreSmRaw, sCoreA, sCorePb)
    end

    if wantShell then
        if sameCenterMask then
            anyShell = copyCenterMaskToShell(iLo, iHi)
        else
            mc.wantSteady = wantShellSteady
            mc.wantPulse = wantShellPulse
            mc.stH = stShellH
            mc.stBand = stShellBand
            mc.steadyFn = shellSteadyFn
            mc.hasNear = hasShellNear
            mc.nearLo = shellNearLo
            mc.nearHi = shellNearHi
            mc.pD = pDShell
            mc.pRamp = pRampShell
            mc.pulseFn = shellPulseFn
            anyShell = evalLayerMaskSamples(samples, iLo, iHi, sShellSmRaw, sShellA, sShellPb)
        end
    end

    if wantRibbon then
        mc.wantSteady = wantRibbonSteady
        mc.wantPulse = wantRibbonPulse
        mc.stH = stRibH
        mc.stBand = stRibBand
        mc.steadyFn = ribSteadyFn
        mc.hasNear = hasRibNear
        mc.nearLo = ribNearLo
        mc.nearHi = ribNearHi
        mc.pD = pDRib
        mc.pRamp = pRampRib
        mc.pulseFn = ribPulseFn
        anyRib = evalLayerMaskSamples(samples, iLo, iHi, sRibSmRaw, sRibA, sRibPb)
        buildRibbonSides(samples, n, iLo, iHi, occEdges, sRibR, pRibR)
    end

    if dev then dev.scopeEnd(dev.SLOT.beam_mask) end
    if not (anyCore or anyShell or anyRib) then return end

    -- Populate 1-sample boundary ribbon coordinates around every fade-in/out edge so
    -- segments transitioning 0 -> visible never drop and pop at spline vertex spacing.
    if anyRib then
        for i = iLo, iHi do
            if sLx[i] == nil then
                local prevVis = (i > iLo and sRibA[i - 1] > 0.008)
                local nextVis = (i < iHi and sRibA[i + 1] > 0.008)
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

    cacheViewProj(view, refX, refY)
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
        local rc = projectLayerRuns(view, sCx, sCy, sCz, sShellA, sShellPb, hardOcc, occEdges, ghostMult, samples, iLo, iHi, refX, refY)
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
            local rc = projectLayerRuns(view, sCx, sCy, sCz, sCoreA, sCorePb, hardOcc, occEdges, ghostMult, samples, iLo, iHi, refX, refY)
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
                samples, iLo, iHi, refX, refY, zOffset, sRibR, pRibR, pDRib, pRampRib,
                hasWorldPulse, hasRibNear, ribNearLo, ribNearHi, masterOp, isDriving, pBackFade)
            or projectLayerRuns(view, sLx, sLy, sCz, sRibA, sRibPb, hardOcc, occEdges, ghostMult, samples, iLo, iHi, refX, refY)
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
                samples, iLo, iHi, refX, refY, zOffset, sRibR, pRibR, pDRib, pRampRib,
                hasWorldPulse, hasRibNear, ribNearLo, ribNearHi, masterOp, isDriving, pBackFade)
            or projectLayerRuns(view, sRx, sRy, sCz, sRibA, sRibPb, hardOcc, occEdges, ghostMult, samples, iLo, iHi, refX, refY)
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

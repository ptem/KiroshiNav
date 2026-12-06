local Config = require("config")
local World = require("world")
local Render = require("render")
local Perf = require("perf")

local math_sqrt = math.sqrt
local math_min = math.min
local math_max = math.max
local math_abs = math.abs
local math_floor = math.floor

local Callouts = {}

local clamp = Render.clamp
local smoothstep = Render.smoothstep
local abgr = Render.abgr
local brighten = Render.brighten
local drawWorldLine = Render.drawWorldLine
local drawShadowText = Render.drawShadowText
local getBaseFontSize = Render.getBaseFontSize
local estimateTextWidth = Render.estimateTextWidth

local ringP0 = { x = 0.0, y = 0.0, z = 0.0 }
local ringP1 = { x = 0.0, y = 0.0, z = 0.0 }
local ringQ0 = { x = 0.0, y = 0.0, z = 0.0 }
local ringQ1 = { x = 0.0, y = 0.0, z = 0.0 }

function Callouts.drawDestinationRing(list, view, pos, opts)
    if not opts then return end
    local alpha = opts.alpha or 0.0
    local radius = opts.radius
    if alpha <= 0.01 or not radius or radius <= 0.01 then return end
    local zOffset = opts.zOffset or 0.0
    local rgb = opts.rgb
    local timeSec = opts.timeSec or 0.0
    local pulse = 0.88 + 0.12 * math.sin(timeSec * 3.0)
    local rOuter = radius * (1.0 + 0.08 * math.sin(timeSec * 3.0))
    local segs = 24
    local coreCol = abgr(brighten(rgb, 0.14), alpha * 0.76 * pulse)
    local outerCol = abgr(rgb, alpha * 0.26 * pulse)
    local px, py, pz = pos.x, pos.y, pos.z + zOffset
    ringP0.z, ringP1.z, ringQ0.z, ringQ1.z = pz, pz, pz, pz
    local stepA = (math.pi * 2.0) / segs
    local c0, s0 = 1.0, 0.0

    for i = 1, segs do
        local a1 = i * stepA
        local c1, s1 = math.cos(a1), math.sin(a1)
        ringP0.x, ringP0.y = px + c0 * radius, py + s0 * radius
        ringP1.x, ringP1.y = px + c1 * radius, py + s1 * radius
        drawWorldLine(list, view, ringP0, ringP1, coreCol, 1.8)

        ringQ0.x, ringQ0.y = px + c0 * rOuter, py + s0 * rOuter
        ringQ1.x, ringQ1.y = px + c1 * rOuter, py + s1 * rOuter
        drawWorldLine(list, view, ringQ0, ringQ1, outerCol, 3.0)
        c0, s0 = c1, s1
    end
end

-- Open ground threshold for continuation waypoints (doors, elevators, portals).
function Callouts.drawPortalThreshold(list, view, maneuver, opts)
    if not maneuver or not opts then return end
    local alpha = opts.alpha or 0.0
    local radius = opts.radius
    if alpha <= 0.01 or not radius or radius <= 0.01 then return end
    local pos = maneuver.pos
    local zOffset = opts.zOffset or 0.0
    local rgb = opts.rgb
    local timeSec = opts.timeSec or 0.0
    local fx, fy = maneuver.tx or 0.0, maneuver.ty or 1.0
    local fl = math.sqrt(fx * fx + fy * fy)
    if fl < 1e-4 then fx, fy = 0.0, 1.0 else fx, fy = fx / fl, fy / fl end
    local rx, ry = fy, -fx

    local function toW(u, v)
        return {
            x = pos.x + rx * (u * radius) + fx * (v * radius),
            y = pos.y + ry * (u * radius) + fy * (v * radius),
            z = pos.z + zOffset,
        }
    end

    local wave = 0.5 + 0.5 * math.sin(timeSec * 3.4)
    local coreCol = abgr(brighten(rgb, 0.16), alpha * (0.70 + 0.22 * wave))
    local softCol = abgr(rgb, alpha * (0.32 + 0.16 * (1.0 - wave)))

    drawWorldLine(list, view, toW(-0.95, 0.0), toW(-0.45, 0.22), softCol, 2.2)
    drawWorldLine(list, view, toW(0.95, 0.0), toW(0.45, 0.22), softCol, 2.2)

    local shift = wave * 0.14
    drawWorldLine(list, view, toW(-0.48, -0.32 + shift), toW(0.0, 0.08 + shift), softCol, 2.0)
    drawWorldLine(list, view, toW(0.0, 0.08 + shift), toW(0.48, -0.32 + shift), softCol, 2.0)
    drawWorldLine(list, view, toW(-0.42, 0.04 + shift), toW(0.0, 0.44 + shift), coreCol, 2.2)
    drawWorldLine(list, view, toW(0.0, 0.44 + shift), toW(0.42, 0.04 + shift), coreCol, 2.2)
end

local function formatDistance(meters)
    if meters >= 995 then
        return string.format("%.1fkm", meters / 1000.0)
    elseif meters >= 50 then
        return string.format("%dm", math.floor((meters + 2.5) / 5.0) * 5)
    else
        return string.format("%dm", math.max(1, math.floor(meters + 0.5)))
    end
end

local function drawElevationChevron(list, cx, cy, size, goingUp, col, shadowCol)
    local dir = goingUp and -1.0 or 1.0
    local w = size * 0.52
    local h = size * 0.32
    local yTip = cy + dir * h
    local yBase = cy - dir * h
    ImGui.ImDrawListAddLine(list, cx - w + 1, yBase + 1, cx + 1, yTip + 1, shadowCol, 2.4)
    ImGui.ImDrawListAddLine(list, cx + 1, yTip + 1, cx + w + 1, yBase + 1, shadowCol, 2.4)
    ImGui.ImDrawListAddLine(list, cx - w, yBase, cx, yTip, col, 1.6)
    ImGui.ImDrawListAddLine(list, cx, yTip, cx + w, yBase, col, 1.6)
    if Perf.enabled then Perf.curDrawOps = Perf.curDrawOps + 4 end
end

local function appendArcUV(pts, cx, cy, R, ang0, ang1, segs, skipFirst)
    local startI = skipFirst and 1 or 0
    for i = startI, segs do
        local t = i / segs
        local a = ang0 + (ang1 - ang0) * t
        pts[#pts + 1] = { u = cx + math.cos(a) * R, v = cy + math.sin(a) * R }
    end
end

-- Centerline spine C[1..K] and exit tangent (tx, ty) in normalized UV space (u = right, v = up).
-- Matches road deflection angle (22..180 deg) and bend tightness (0 = wide ramp, 1 = tight corner).
local function buildManeuverSpine(maneuver, isIcon)
    local s = (maneuver.dir == "right") and 1.0 or -1.0
    local tight = clamp(maneuver.tightness == nil and 0.55 or maneuver.tightness, 0.0, 1.0)
    local pts = {}

    if maneuver.severity == "sbend" then
        local R = 0.38 - 0.07 * tight
        local sweep = math.rad(48.0 + 12.0 * tight)
        local x0 = -s * 0.34
        pts[#pts + 1] = { u = x0, v = -0.68 }
        pts[#pts + 1] = { u = x0, v = -0.34 }
        local c1x, c1y = x0 + s * R, -0.34
        local a0 = (s > 0) and math.pi or 0.0
        local a1 = (s > 0) and (math.pi - sweep) or sweep
        appendArcUV(pts, c1x, c1y, R, a0, a1, 7, true)
        local dux, duy = s * math.sin(sweep), math.cos(sweep)
        local mid = pts[#pts]
        local bEnd = { u = mid.u + dux * 0.22, v = mid.v + duy * 0.22 }
        pts[#pts + 1] = bEnd
        local n2x, n2y = -s * math.cos(sweep), math.sin(sweep)
        local c2x, c2y = bEnd.u + n2x * R, bEnd.v + n2y * R
        local b0 = (s > 0) and (-sweep) or (-math.pi + sweep)
        local b1 = (s > 0) and 0.0 or -math.pi
        appendArcUV(pts, c2x, c2y, R, b0, b1, 7, true)
        local last = pts[#pts]
        pts[#pts + 1] = { u = last.u, v = last.v + 0.16 }
        return pts, 0.0, 1.0, 90.0
    end

    local fallbackDeg = 90.0
    if maneuver.severity == "slight" then fallbackDeg = 42.0
    elseif maneuver.severity == "sharp" then fallbackDeg = 128.0
    elseif maneuver.severity == "uturn" then fallbackDeg = 180.0 end

    local deg = clamp(maneuver.displayAngle or maneuver.absAngle or fallbackDeg, 22.0, 180.0)
    local sweep = math.rad(deg)
    local highAngle = smoothstep(105.0, 165.0, deg)

    -- Keep minR >= 0.27 on Icon so inner fillet (R - hw) stays >= 0.09 and does not self-intersect.
    local minR = isIcon and (0.27 + 0.05 * highAngle) or (0.14 + 0.12 * highAngle)
    local maxR = 0.64 - 0.22 * highAngle
    local R = maxR - (maxR - minR) * tight

    local stemLen = (0.28 + 0.36 * tight) * (1.0 - 0.18 * highAngle)
    local neckLen = (0.16 + 0.15 * tight) * (1.0 - 0.15 * highAngle)
    if deg >= 165.0 then
        stemLen = math.max(stemLen, 0.56)
        neckLen = math.max(neckLen, 0.26)
    end

    pts[#pts + 1] = { u = 0.0, v = -stemLen }
    pts[#pts + 1] = { u = 0.0, v = 0.0 }

    local cx, cy = s * R, 0.0
    local ang0 = (s > 0) and math.pi or 0.0
    local ang1 = (s > 0) and (math.pi - sweep) or sweep
    local segs = math.max(6, math.floor(deg / 10.0 + 0.5))
    appendArcUV(pts, cx, cy, R, ang0, ang1, segs, true)

    local tx = s * math.sin(sweep)
    local ty = math.cos(sweep)
    local last = pts[#pts]
    pts[#pts + 1] = { u = last.u + tx * neckLen, v = last.v + ty * neckLen }

    return pts, tx, ty, deg
end

local function centerAndNormalizeUV(pts, maxSpan)
    local minU, maxU, minV, maxV = 1e9, -1e9, 1e9, -1e9
    for i = 1, #pts do
        local p = pts[i]
        if p.u < minU then minU = p.u end
        if p.u > maxU then maxU = p.u end
        if p.v < minV then minV = p.v end
        if p.v > maxV then maxV = p.v end
    end
    local midU = (minU + maxU) * 0.5
    local midV = (minV + maxV) * 0.5
    local span = math.max(maxU - minU, maxV - minV, 1e-4)
    local k = (span > maxSpan) and (maxSpan / span) or 1.0
    for i = 1, #pts do
        pts[i].u = (pts[i].u - midU) * k
        pts[i].v = (pts[i].v - midV) * k
    end
    return pts
end

local function computeSpineNormals(pts)
    local n = #pts
    local norms = {}
    for i = 1, n do
        local ax, ay
        if i == 1 then
            ax, ay = pts[2].u - pts[1].u, pts[2].v - pts[1].v
        elseif i == n then
            ax, ay = pts[n].u - pts[n - 1].u, pts[n].v - pts[n - 1].v
        else
            local x1, y1 = pts[i].u - pts[i - 1].u, pts[i].v - pts[i - 1].v
            local l1 = math.sqrt(x1 * x1 + y1 * y1)
            local x2, y2 = pts[i + 1].u - pts[i].u, pts[i + 1].v - pts[i].v
            local l2 = math.sqrt(x2 * x2 + y2 * y2)
            if l1 > 1e-5 then x1, y1 = x1 / l1, y1 / l1 end
            if l2 > 1e-5 then x2, y2 = x2 / l2, y2 / l2 end
            ax, ay = x1 + x2, y1 + y2
        end
        local len = math.sqrt(ax * ax + ay * ay)
        if len < 1e-5 then
            norms[i] = { nx = -1.0, ny = 0.0 }
        else
            ax, ay = ax / len, ay / len
            norms[i] = { nx = -ay, ny = ax }
        end
    end
    return norms
end

local function buildBlockArrowPoly(maneuver)
    local spine, tx, ty, deg = buildManeuverSpine(maneuver, true)
    local norms = computeSpineNormals(spine)
    local highA = (maneuver.severity == "sbend") and 0.85 or smoothstep(105.0, 155.0, deg)
    local hw    = 0.180 - 0.042 * highA
    local headW = 0.365 - 0.070 * highA
    local headL = 0.390 - 0.065 * highA

    local poly = {}
    local n = #spine
    for i = 1, n do
        local p, nm = spine[i], norms[i]
        poly[#poly + 1] = { u = p.u + nm.nx * hw, v = p.v + nm.ny * hw }
    end

    local headBase = spine[n]
    local hnx, hny = -ty, tx
    poly[#poly + 1] = { u = headBase.u + hnx * headW, v = headBase.v + hny * headW }
    poly[#poly + 1] = { u = headBase.u + tx * headL,  v = headBase.v + ty * headL }
    poly[#poly + 1] = { u = headBase.u - hnx * headW, v = headBase.v - hny * headW }

    for i = n, 1, -1 do
        local p, nm = spine[i], norms[i]
        poly[#poly + 1] = { u = p.u - nm.nx * hw, v = p.v - nm.ny * hw }
    end
    return centerAndNormalizeUV(poly, 1.48)
end

local function buildDiamondPoly(r)
    return {
        { u = 0.0, v = r },
        { u = r, v = 0.0 },
        { u = 0.0, v = -r },
        { u = -r, v = 0.0 },
    }
end

local function buildPortalChevronPoly(centerV, scale)
    local s = scale or 1.0
    local halfW = 0.44 * s
    local rise  = 0.28 * s
    local thick = 0.14 * s
    return {
        { u = 0.0,    v = centerV + rise * 0.5 },
        { u = halfW,  v = centerV - rise * 0.5 },
        { u = halfW,  v = centerV - rise * 0.5 - thick },
        { u = 0.0,    v = centerV + rise * 0.5 - thick },
        { u = -halfW, v = centerV - rise * 0.5 - thick },
        { u = -halfW, v = centerV - rise * 0.5 },
    }
end

local DIAMOND_POLY = buildDiamondPoly(0.62)
local PORTAL_CHEV_1 = buildPortalChevronPoly(-0.22, 1.08)
local PORTAL_CHEV_2 = buildPortalChevronPoly( 0.24, 1.08)

local arrowPolyCache = {}
local arrowPolyCacheCount = 0

local function getBlockArrowPolyCached(maneuver)
    local sev = maneuver.severity or "medium"
    local dir = maneuver.dir or "left"
    local tight = clamp(maneuver.tightness == nil and 0.55 or maneuver.tightness, 0.0, 1.0)
    local tightQ = math.floor(tight * 50.0 + 0.5)
    local key
    if sev == "sbend" then
        key = "sb:" .. dir .. ":" .. tightQ
    else
        local fallbackDeg = (sev == "slight" and 42.0) or (sev == "sharp" and 128.0) or (sev == "uturn" and 180.0) or 90.0
        local deg = clamp(maneuver.displayAngle or maneuver.absAngle or fallbackDeg, 22.0, 180.0)
        local degQ = math.floor(deg * 2.0 + 0.5)
        key = dir .. ":" .. degQ .. ":" .. tightQ
    end
    local cached = arrowPolyCache[key]
    if cached then return cached end
    local poly = buildBlockArrowPoly(maneuver)
    if arrowPolyCacheCount >= 64 then
        arrowPolyCache = {}
        arrowPolyCacheCount = 0
    end
    arrowPolyCache[key] = poly
    arrowPolyCacheCount = arrowPolyCacheCount + 1
    return poly
end

local function preallocArray(n)
    local t = {}
    for i = 1, n do t[i] = 0.0 end
    return t
end

local fillXsScratch = preallocArray(64)
local miterInX, miterInY, miterOutX, miterOutY = preallocArray(64), preallocArray(64), preallocArray(64), preallocArray(64)
local aaEY0, aaEY1, aaEX0, aaEDxDy = preallocArray(64), preallocArray(64), preallocArray(64), preallocArray(64)
local aaEAbs, aaEMinX, aaEMaxX = preallocArray(64), preallocArray(64), preallocArray(64)
local aaIx, aaIl, aaIr = preallocArray(64), preallocArray(64), preallocArray(64)

-- Preserves RGB at alpha == 0 so bilinear gradients fade in alpha instead of toward black.
local function abgrKeepRgb(rgb, alpha01)
    local a = math.floor(clamp(alpha01, 0.0, 1.0) * 255.0 + 0.5)
    local r = clamp(math.floor(rgb[1] + 0.5), 0, 255)
    local g = clamp(math.floor(rgb[2] + 0.5), 0, 255)
    local b = clamp(math.floor(rgb[3] + 0.5), 0, 255)
    return a * 0x1000000 + b * 0x10000 + g * 0x100 + r
end

local fillPolygonSolid

-- 2-quad chevron fill + alpha-compensated 1px centerline stitch along FT->BT
-- (compensates Dear ImGui's 0.5px AA fringe dip a_eff = a - 0.25*a^2 at shared edges;
-- cuts fill ops by ~98% vs scanlines with zero visible seam).
local function fillChevronQuad2(list, sPts, rgb, baseAlpha)
    if #sPts ~= 6 or baseAlpha <= 0.004 then return end
    local a = clamp(baseAlpha, 0.0, 1.0)
    local fillCol = abgrKeepRgb(rgb, a)
    if fillCol == 0 then return end
    local dev = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.call_fill) end

    local p1, p2, p3, p4, p5, p6 = sPts[1], sPts[2], sPts[3], sPts[4], sPts[5], sPts[6]
    ImGui.ImDrawListAddQuadFilled(list, p1.x, p1.y, p2.x, p2.y, p5.x, p5.y, p6.x, p6.y, fillCol)
    ImGui.ImDrawListAddQuadFilled(list, p2.x, p2.y, p3.x, p3.y, p4.x, p4.y, p5.x, p5.y, fillCol)
    local emitted = 2

    local dx, dy = p5.x - p2.x, p5.y - p2.y
    local len = math_sqrt(dx * dx + dy * dy)
    if len > 1.5 and a > 0.04 and ImGui.ImDrawListAddLine then
        local denom = 1.0 - a + 0.25 * a * a
        local fixA = denom > 1e-3 and clamp((0.25 * a * a) / denom, 0.0, 1.0) or 0.0
        local stitchCol = abgrKeepRgb(rgb, fixA)
        if stitchCol ~= 0 then
            local inset = math_min(0.5, len * 0.25) / len
            local sx0, sy0 = p2.x + dx * inset, p2.y + dy * inset
            local sx1, sy1 = p5.x - dx * inset, p5.y - dy * inset
            ImGui.ImDrawListAddLine(list, sx0, sy0, sx1, sy1, stitchCol, 1.0)
            emitted = 3
        end
    end
    if Perf.enabled then Perf.curDrawOps = Perf.curDrawOps + emitted end
    if dev then dev.scopeEnd(dev.SLOT.call_fill) end
end

-- Anti-aliased scanline fill kept for dev A/B comparison (calloutMode == "ground_aa").
local function fillPolygonAA(list, sPts, rgb, baseAlpha, hasOutline)
    local dev = Perf.dev
    local m = #sPts
    if m < 3 or baseAlpha <= 0.004 then return end
    if math.floor(clamp(baseAlpha, 0.0, 1.0) * 255.0 + 0.5) <= 0 then return end
    if dev then dev.scopeBegin(dev.SLOT.call_fill) end

    local minY, maxY = 1e9, -1e9
    local eCount = 0
    local j = m
    for i = 1, m do
        local a, b = sPts[j], sPts[i]
        local ay, by = a.y, b.y
        if by < minY then minY = by end
        if by > maxY then maxY = by end
        local dy = by - ay
        if math.abs(dy) > 1e-4 then
            local x0, y0, x1, y1 = a.x, ay, b.x, by
            if y0 > y1 then
                x0, y0, x1, y1 = x1, y1, x0, y0
                dy = -dy
            end
            eCount = eCount + 1
            local dxdy = (x1 - x0) / dy
            aaEY0[eCount] = y0
            aaEY1[eCount] = y1
            aaEX0[eCount] = x0
            aaEDxDy[eCount] = dxdy
            aaEAbs[eCount] = math.abs(dxdy)
            aaEMinX[eCount] = x0 < x1 and x0 or x1
            aaEMaxX[eCount] = x0 > x1 and x0 or x1
        end
        j = i
    end
    local spanY = maxY - minY
    if eCount < 2 or spanY < 0.75 then
        if dev then dev.scopeEnd(dev.SLOT.call_fill) end
        return
    end

    local step
    if spanY < 2.0 then
        step = spanY * 0.5
    elseif hasOutline and spanY >= 6.0 then
        if spanY > 180.0 then
            step = math_max(3.0, math.ceil(spanY / 90.0))
        else
            step = spanY >= 12.0 and 2.0 or (spanY / 6.0)
        end
    elseif spanY > 180.0 then
        step = math_max(2.0, math.ceil(spanY / 120.0))
    else
        step = 1.0
    end
    local colSolid = abgrKeepRgb(rgb, baseAlpha)
    local colZero  = abgrKeepRgb(rgb, 0.0)
    local useMulti = (ImGui.ImDrawListAddRectFilledMultiColor ~= nil)
    local useRect  = (ImGui.ImDrawListAddRectFilled ~= nil)
    local track = Perf.enabled
    local emitted = 0

    local y0 = minY
    while y0 < maxY - 1e-4 do
        local y1 = y0 + step
        if y1 > maxY then y1 = maxY end
        local rowH = y1 - y0
        local ym = (y0 + y1) * 0.5
        local count = 0
        for e = 1, eCount do
            local ey0, ey1 = aaEY0[e], aaEY1[e]
            if ey0 <= ym and ey1 > ym then
                local x = aaEX0[e] + (ym - ey0) * aaEDxDy[e]
                local hw = aaEAbs[e] * rowH * 0.5
                if hw < 0.5 then hw = 0.5 end
                local lo = x - hw
                local hi = x + hw
                local eMin = aaEMinX[e] - 0.5
                local eMax = aaEMaxX[e] + 0.5
                if lo < eMin then lo = eMin end
                if hi > eMax then hi = eMax end
                count = count + 1
                aaIx[count] = x
                aaIl[count] = lo
                aaIr[count] = hi
            end
        end
        if count >= 2 then
            for a = 2, count do
                local kx, kl, kr = aaIx[a], aaIl[a], aaIr[a]
                local b = a - 1
                while b >= 1 and aaIx[b] > kx do
                    aaIx[b + 1] = aaIx[b]
                    aaIl[b + 1] = aaIl[b]
                    aaIr[b + 1] = aaIr[b]
                    b = b - 1
                end
                aaIx[b + 1] = kx
                aaIl[b + 1] = kl
                aaIr[b + 1] = kr
            end
            for k = 1, count - 1, 2 do
                local xL, l0, l1 = aaIx[k], aaIl[k], aaIr[k]
                local xR, r0, r1 = aaIx[k + 1], aaIl[k + 1], aaIr[k + 1]
                if k > 1 then
                    local midPrev = (aaIx[k - 1] + xL) * 0.5
                    if l0 < midPrev then l0 = midPrev end
                end
                if k + 2 <= count then
                    local midNext = (xR + aaIx[k + 2]) * 0.5
                    if r1 > midNext then r1 = midNext end
                end
                if useMulti and useRect then
                    if l1 < r0 then
                        if l1 - l0 > 0.05 then
                            ImGui.ImDrawListAddRectFilledMultiColor(list, l0, y0, l1, y1, colZero, colSolid, colSolid, colZero)
                            if track then emitted = emitted + 1 end
                        end
                        if r0 - l1 > 0.05 then
                            ImGui.ImDrawListAddRectFilled(list, l1, y0, r0, y1, colSolid, 0.0)
                            if track then emitted = emitted + 1 end
                        end
                        if r1 - r0 > 0.05 then
                            ImGui.ImDrawListAddRectFilledMultiColor(list, r0, y0, r1, y1, colSolid, colZero, colZero, colSolid)
                            if track then emitted = emitted + 1 end
                        end
                    else
                        local xMid = (xL + xR) * 0.5
                        local wSum = math.max(1.0, (l1 - l0) + (r1 - r0))
                        local cov = clamp((xR - xL) / (0.5 * wSum), 0.0, 1.0)
                        local peakA = baseAlpha * cov
                        if peakA > 0.004 then
                            local colPeak = abgrKeepRgb(rgb, peakA)
                            if xMid - l0 > 0.05 then
                                ImGui.ImDrawListAddRectFilledMultiColor(list, l0, y0, xMid, y1, colZero, colPeak, colPeak, colZero)
                                if track then emitted = emitted + 1 end
                            end
                            if r1 - xMid > 0.05 then
                                ImGui.ImDrawListAddRectFilledMultiColor(list, xMid, y0, r1, y1, colPeak, colZero, colZero, colPeak)
                                if track then emitted = emitted + 1 end
                            end
                        end
                    end
                elseif xR - xL > 0.4 then
                    if useRect then
                        ImGui.ImDrawListAddRectFilled(list, xL, y0, xR, y1, colSolid, 0.0)
                    else
                        ImGui.ImDrawListAddLine(list, xL, ym, xR, ym, colSolid, rowH)
                    end
                    if track then emitted = emitted + 1 end
                end
            end
        end
        y0 = y1
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
    if dev then dev.scopeEnd(dev.SLOT.call_fill) end
end

-- Scanline-fills concave or convex 2D polygons with 2.6px overlapping row spans (step 2.0px)
-- to avoid ImGui's 0.5px AA edge inset and internal triangulation seams.
fillPolygonSolid = function(list, sPts, rgb, baseAlpha, gradTopBoost)
    local m = #sPts
    if m < 3 or baseAlpha <= 0.005 then return end
    local dev = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.call_fill) end

    local minY, maxY = 1e9, -1e9
    for i = 1, m do
        local y = sPts[i].y
        if y < minY then minY = y end
        if y > maxY then maxY = y end
    end
    local spanY = maxY - minY
    if spanY < 1.5 then
        if dev then dev.scopeEnd(dev.SLOT.call_fill) end
        return
    end

    local boost = gradTopBoost or 0.0
    local xs = fillXsScratch
    local step = 2.0
    local y = minY + step * 0.5

    local track = Perf.enabled
    local emitted = 0
    while y < maxY do
        local count = 0
        local j = m
        for i = 1, m do
            local yi, yj = sPts[i].y, sPts[j].y
            if (yi <= y and yj > y) or (yj <= y and yi > y) then
                count = count + 1
                xs[count] = sPts[i].x + (y - yi) * (sPts[j].x - sPts[i].x) / (yj - yi)
            end
            j = i
        end
        if count >= 2 then
            for a = 2, count do
                local key = xs[a]
                local b = a - 1
                while b >= 1 and xs[b] > key do
                    xs[b + 1] = xs[b]
                    b = b - 1
                end
                xs[b + 1] = key
            end
            local frac = clamp(1.0 - (y - minY) / spanY, 0.0, 1.0)
            local rowA = baseAlpha * (1.0 - boost * 0.22 + boost * 0.34 * frac)
            local col = abgr(rgb, rowA)
            if col ~= 0 then
                local y0 = math.max(minY, y - 1.0)
                local y1 = math.min(maxY, y + 1.0)
                if y1 - y0 > 0.5 then
                    for k = 1, count - 1, 2 do
                        local x0, x1 = xs[k], xs[k + 1]
                        if x1 - x0 > 0.6 then
                            if ImGui.ImDrawListAddRectFilled then
                                ImGui.ImDrawListAddRectFilled(list, x0, y0, x1, y1, col, 0.0)
                            else
                                ImGui.ImDrawListAddLine(list, x0, y, x1, y, col, y1 - y0)
                            end
                            if track then emitted = emitted + 1 end
                        end
                    end
                end
            end
        end
        y = y + step
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
    if dev then dev.scopeEnd(dev.SLOT.call_fill) end
end

local function signedArea2D(sPts)
    local m = #sPts
    local area = 0.0
    for i = 1, m do
        local a = sPts[i]
        local b = sPts[(i % m) + 1]
        area = area + (a.x * b.y - b.x * a.y)
    end
    return area * 0.5
end

local function computeClosedMiter(sPts, m, outW, inW, nSign)
    for i = 1, m do
        local curr = sPts[i]
        local bx, by, effOut, effIn
        do
            local prev = sPts[((i - 2) % m) + 1]
            local nxt  = sPts[(i % m) + 1]

            local e1x, e1y = curr.x - prev.x, curr.y - prev.y
            local l1 = math_sqrt(e1x * e1x + e1y * e1y)
            local e2x, e2y = nxt.x - curr.x, nxt.y - curr.y
            local l2 = math_sqrt(e2x * e2x + e2y * e2y)

            if l1 > 1e-4 then e1x, e1y = e1x / l1, e1y / l1 else e1x, e1y = 1.0, 0.0 end
            if l2 > 1e-4 then e2x, e2y = e2x / l2, e2y / l2 else e2x, e2y = e1x, e1y end

            local n1x, n1y = e1y * nSign, -e1x * nSign
            bx, by = n1x + e2y * nSign, n1y - e2x * nSign
            local bl = math_sqrt(bx * bx + by * by)
            local scale = 1.0
            if bl > 1e-4 then
                bx, by = bx / bl, by / bl
                local denom = bx * n1x + by * n1y
                scale = (denom > 0.35) and math_min(1.0 / denom, 1.95) or 1.35
            else
                bx, by = n1x, n1y
            end

            local maxSafeBend = math_max(0.45, math_min(l1, l2) * 0.45)
            local turnCross = (e1x * e2y - e1y * e2x) * nSign
            effOut = outW * scale
            effIn  = inW * scale
            if turnCross < -0.02 then
                effOut = math_min(effOut, maxSafeBend)
            elseif turnCross > 0.02 then
                effIn = math_min(effIn, maxSafeBend)
            end
        end

        miterOutX[i] = curr.x + bx * effOut
        miterOutY[i] = curr.y + by * effOut
        miterInX[i]  = curr.x - bx * effIn
        miterInY[i]  = curr.y - by * effIn
    end
end

-- Clamped-miter closed polygon stroke; outwardOnly = true avoids bowtie folds on concave elbows.
-- Optional maxEdges limits emitted edge quads to the first N edges while preserving full-polygon miters.
local function strokeClosedPolyMitered(list, sPts, col, width, outwardOnly, maxEdges)
    local m = #sPts
    if m < 3 or col == 0 or width <= 0.1 then return end
    local dev = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.call_stroke) end

    local outW = outwardOnly and width or (width * 0.5)
    local inW  = outwardOnly and 0.0   or (width * 0.5)
    local nSign = (signedArea2D(sPts) >= 0.0) and 1.0 or -1.0
    computeClosedMiter(sPts, m, outW, inW, nSign)

    local emitCount = (maxEdges and maxEdges < m) and maxEdges or m
    for i = 1, emitCount do
        local j = (i % m) + 1
        ImGui.ImDrawListAddQuadFilled(list,
            miterInX[i], miterInY[i], miterOutX[i], miterOutY[i],
            miterOutX[j], miterOutY[j], miterInX[j], miterInY[j], col)
    end
    if Perf.enabled then Perf.curDrawOps = Perf.curDrawOps + emitCount end
    if dev then dev.scopeEnd(dev.SLOT.call_stroke) end
end

local function strokeClosedNeon(list, sPts, rgb, coreRgb, effAlpha, coreW, bloomScale)
    local bloomCol = abgr(rgb, effAlpha * 0.14)
    local bodyCol  = abgr(rgb, effAlpha * 0.42)
    local coreCol  = abgr(coreRgb, effAlpha * 0.96)
    if bloomCol ~= 0 then strokeClosedPolyMitered(list, sPts, bloomCol, coreW * ((bloomScale or 2.6) * 0.55), true) end
    if bodyCol ~= 0  then strokeClosedPolyMitered(list, sPts, bodyCol,  coreW * 0.85, true) end
    if coreCol ~= 0  then strokeClosedPolyMitered(list, sPts, coreCol,  coreW * 0.92, false) end
end

local function evalPointOccMult(sVal, idx, occMap, cfg)
    if not occMap or cfg.occlusionMode == "off" then return 1.0 end
    local ghostMult = cfg.occlusionMode == "ghost" and math.max((cfg.ghostAlpha or 0.10) * 1.4, 0.22) or 0.0
    local intervals = occMap.intervals
    if intervals and #intervals > 0 and sVal ~= nil then
        local fade = clamp(cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade, 0.0, 2.5)
        local minDist = 1e9
        for k = 1, #intervals do
            local iv = intervals[k]
            if sVal >= iv[1] and sVal <= iv[2] then
                return ghostMult
            elseif sVal < iv[1] then
                local d = iv[1] - sVal
                if d < minDist then minDist = d end
                break
            else
                local d = sVal - iv[2]
                if d < minDist then minDist = d end
            end
        end
        if fade <= 0.01 or minDist >= fade then
            return 1.0
        end
        return ghostMult + (1.0 - ghostMult) * smoothstep(0.0, fade, minDist)
    end
    if idx and occMap[idx] == true then
        return ghostMult
    end
    return 1.0
end

local function interpSplineAt(samples, n, sVal)
    if sVal <= samples[1].s then return samples[1].x, samples[1].y, samples[1].z, 1 end
    if sVal >= samples[n].s then return samples[n].x, samples[n].y, samples[n].z, n end
    for i = 1, n - 1 do
        local a, b = samples[i], samples[i + 1]
        if sVal >= a.s and sVal <= b.s then
            local span = b.s - a.s
            local t = span > 1e-4 and ((sVal - a.s) / span) or 0.0
            return a.x + (b.x - a.x) * t,
                   a.y + (b.y - a.y) * t,
                   a.z + (b.z - a.z) * t,
                   (t < 0.5) and i or (i + 1)
        end
    end
    return samples[n].x, samples[n].y, samples[n].z, n
end

local function sampleSplinePoseInto(out, samples, targetS, isDriving, isFlight)
    if not samples or #samples < 2 then return nil end
    local n = #samples
    if targetS < samples[1].s or targetS > samples[n].s then return nil end

    local x, y, z, idx = interpSplineAt(samples, n, targetS)
    local tanSpan = isDriving and 2.6 or 0.9
    local sB = math.max(samples[1].s, targetS - tanSpan)
    local sF = math.min(samples[n].s, targetS + tanSpan)
    local bx, by, bz = interpSplineAt(samples, n, sB)
    local fx, fy, fz = interpSplineAt(samples, n, sF)
    local tx, ty = fx - bx, fy - by
    local tLen = math.sqrt(tx * tx + ty * ty)
    if tLen < 1e-4 then
        return nil
    end
    local sSpan = sF - sB
    local maxPitch = isFlight and 1.2 or 0.6
    out.x = x
    out.y = y
    out.z = z
    out.tx = tx / tLen
    out.ty = ty / tLen
    out.tz = (sSpan > 0.1) and clamp((fz - bz) / sSpan, -maxPitch, maxPitch) or 0.0
    out.s = targetS
    out.idx = idx
    return out
end

local chevPoseMain = { x = 0, y = 0, z = 0, tx = 0, ty = 1, tz = 0, s = 0, idx = 1 }
local chevProjPt   = { x = 0, y = 0, z = 0 }
local chevFillRgb  = { 0, 0, 0 }
local chevRidgeRgb = { 0, 0, 0 }
-- Closed 6-vertex perimeter ordered { FL, FT, FR, BR, BT, BL } so edges 1..2 are the leading V.
local chevPoly = {
    { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 0, y = 0 },
    { x = 0, y = 0 }, { x = 0, y = 0 }, { x = 0, y = 0 },
}
local chevWX, chevWY, chevWZ = preallocArray(6), preallocArray(6), preallocArray(6)

local function fillGroundChevronWorld(geom)
    local pose = geom.pose
    local px, py = pose.x, pose.y
    local tx, ty = pose.tx, pose.ty
    local tz = pose.tz or 0.0
    local halfW = geom.halfW
    local sweepBack = geom.sweepBack
    local bandDepth = geom.bandDepth
    local baseZ = pose.z + geom.zLift
    local rx, ry = ty * halfW, -tx * halfW

    local dFront = bandDepth * 0.55
    local dBack = -bandDepth * 0.45
    local dWFront = -sweepBack + dFront
    local dWBack = -sweepBack + dBack

    local wfx, wfy, wfz = px + tx * dWFront, py + ty * dWFront, baseZ + tz * dWFront
    local wbx, wby, wbz = px + tx * dWBack, py + ty * dWBack, baseZ + tz * dWBack

    chevWX[1], chevWY[1], chevWZ[1] = wfx - rx, wfy - ry, wfz
    chevWX[2], chevWY[2], chevWZ[2] = px + tx * dFront, py + ty * dFront, baseZ + tz * dFront
    chevWX[3], chevWY[3], chevWZ[3] = wfx + rx, wfy + ry, wfz
    chevWX[4], chevWY[4], chevWZ[4] = wbx + rx, wby + ry, wbz
    chevWX[5], chevWY[5], chevWZ[5] = px + tx * dBack, py + ty * dBack, baseZ + tz * dBack
    chevWX[6], chevWY[6], chevWZ[6] = wbx - rx, wby - ry, wbz
end

-- Projects all 6 chevron vertices into chevPoly[1..6] via a short loop (3 live scalars across
-- World.project, eliminating NYI: register coalescing aborts). Returns dFT or nil if clipped.
local function projectGroundChevronPoly(view, geom)
    fillGroundChevronWorld(geom)
    local anyOn = false
    local dFT = nil
    for k = 1, 6 do
        chevProjPt.x = chevWX[k]
        chevProjPt.y = chevWY[k]
        chevProjPt.z = chevWZ[k]
        local x, y, d, ok = World.project(view, chevProjPt)
        if not x then return nil end
        local dst = chevPoly[k]
        dst.x, dst.y = x, y
        if k == 2 then dFT = d end
        if ok then anyOn = true end
    end
    if not anyOn then return nil end
    return dFT
end

-- Projects a rigid, slope-aligned ground chevron with mitered perimeter strokes so tight turns
-- and spline boundaries never pinch wings, invert quads, or leave butt-joint corner seams.
local function drawGroundChevron(list, view, geom, style)
    local alpha = style.alpha
    if alpha <= 0.015 then return end

    if not geom.pose then return end
    local dFT = projectGroundChevronPoly(view, geom)
    if not dFT then return end

    local rgb = style.rgb
    local coreRgb = style.coreRgb

    local outLum = style.outlineLum == nil and 1.00 or style.outlineLum
    local fillLum = style.fillLum == nil and 0.60 or style.fillLum
    if fillLum > 0.005 then
        local fillOver = fillLum > 1.0 and clamp((fillLum - 1.0) / 0.60, 0.0, 1.0) or 0.0
        local fillLift = 0.10 + fillOver * 0.42
        chevFillRgb[1] = rgb[1] + (255 - rgb[1]) * fillLift
        chevFillRgb[2] = rgb[2] + (255 - rgb[2]) * fillLift
        chevFillRgb[3] = rgb[3] + (255 - rgb[3]) * fillLift
        local fillA = clamp(alpha * (0.60 * math.min(fillLum, 1.0) + fillOver * 0.32), 0.0, 0.94)
        local dev = Perf.dev
        local cMode = dev and dev.override.calloutMode or "normal"
        if cMode == "ground_aa" then
            fillPolygonAA(list, chevPoly, chevFillRgb, fillA, outLum > 0.05)
        elseif cMode == "ground_solid" then
            fillPolygonSolid(list, chevPoly, chevFillRgb, fillA, 0.0)
        else
            fillChevronQuad2(list, chevPoly, chevFillRgb, fillA)
        end
    end

    if outLum > 0.005 then
        local outOver = outLum > 1.0 and clamp((outLum - 1.0) / 0.60, 0.0, 1.0) or 0.0
        local outScale = math.min(outLum, 1.0) + outOver * 0.25
        local distScale = clamp(22.0 / math.max(6.0, dFT), 0.72, 1.50)
        local bloomCol = abgr(rgb, alpha * 0.18 * outScale)
        local rimCol   = abgr(rgb, alpha * 0.62 * outScale)
        local ridgeLift = outOver * 0.45
        chevRidgeRgb[1] = coreRgb[1] + (255 - coreRgb[1]) * ridgeLift
        chevRidgeRgb[2] = coreRgb[2] + (255 - coreRgb[2]) * ridgeLift
        chevRidgeRgb[3] = coreRgb[3] + (255 - coreRgb[3]) * ridgeLift
        local ridgeCol = abgr(chevRidgeRgb, alpha * 0.96 * outScale)
        if bloomCol ~= 0 then
            strokeClosedPolyMitered(list, chevPoly, bloomCol, 3.6 * distScale, true)
        end
        if rimCol ~= 0 then
            strokeClosedPolyMitered(list, chevPoly, rimCol, 1.25 * distScale, false)
        end
        if ridgeCol ~= 0 then
            strokeClosedPolyMitered(list, chevPoly, ridgeCol, 1.85 * distScale, false, 2)
        end
    end
end

local chevronGeom = {}
local chevronStyle = {}
local CHEV_OFF_DRV = { -17.0, -9.2, -1.6, 5.8 }
local CHEV_OFF_WLK = { -3.6, -1.9, -0.35, 1.25 }
local chevOffSBend = { 0, 0, 0, 0, 0 }
local chevCoreRgb = { 0, 0, 0 }

local function drawTurnChevronsAt(list, view, m, baseA, isDriving, iconScale, urg, tNow, samples, occMap, cfg, playerPos, isFlight, minS)
    if iconScale <= 0.02 or baseA <= 0.01 then return end
    local halfW = (isDriving and 1.45 or 0.44) * iconScale
    local sweep = (isDriving and 1.95 or 0.60) * iconScale
    local depth = (isDriving and 0.72 or 0.22) * iconScale
    local tailSpan = sweep + depth * 0.45

    local offsets, count
    if m.severity == "sbend" and m.sEndApex then
        local lead = isDriving and 12.0 or 2.8
        local exit = isDriving and 6.0 or 1.4
        local s0 = m.s - lead
        local s1 = m.sEndApex + exit
        count = 5
        for k = 1, count do
            chevOffSBend[k] = (s0 + (s1 - s0) * ((k - 1) / (count - 1))) - m.s
        end
        offsets = chevOffSBend
    else
        offsets = isDriving and CHEV_OFF_DRV or CHEV_OFF_WLK
        count = 4
    end

    -- Fade chevrons out before their swept-back wing tips reach the front bumper / feet.
    local bumpClear = isDriving and 2.8 or 0.55
    local fadeBand  = isDriving and 2.0 or 0.60
    local profile = isDriving and cfg.driving or cfg.walking
    local strobe = (profile and profile.chevronStrobe == true)
    local wavePos = 0.0
    if strobe then
        local cascadeHz = (isDriving and 1.85 or 1.45) + 3.4 * urg
        wavePos = (tNow * cascadeHz) % 1.0
    end

    for k = 1, count do
        local targetS = m.s + offsets[k]
        local rearEdgeS = targetS - tailSpan
        if rearEdgeS > bumpClear and ((not minS) or targetS >= minS) then
            local pose = samples and sampleSplinePoseInto(chevPoseMain, samples, targetS, isDriving, isFlight) or nil
            if not pose and k == math.min(3, count) then
                chevPoseMain.x = m.pos.x
                chevPoseMain.y = m.pos.y
                chevPoseMain.z = m.pos.z
                chevPoseMain.tx = m.tx or 0.0
                chevPoseMain.ty = m.ty or 1.0
                chevPoseMain.tz = 0.0
                chevPoseMain.s = m.s
                chevPoseMain.idx = m.idx
                pose = chevPoseMain
            end
            if pose then
                local clearDist = rearEdgeS
                if playerPos then
                    local rx = (pose.x - pose.tx * tailSpan) - playerPos.x
                    local ry = (pose.y - pose.ty * tailSpan) - playerPos.y
                    local dRear
                    if isFlight then
                        local rz = (pose.z + (chevronGeom.zLift or 0.0) - (pose.tz or 0.0) * tailSpan) - playerPos.z
                        dRear = math.sqrt(rx * rx + ry * ry + rz * rz)
                    else
                        dRear = math.sqrt(rx * rx + ry * ry)
                    end
                    if dRear < clearDist then clearDist = dRear end
                end
                local nearA = smoothstep(bumpClear, bumpClear + fadeBand, clearDist)
                if nearA > 0.01 then
                    local occCenter = evalPointOccMult(pose.s, pose.idx, occMap, cfg)
                    local occRear   = evalPointOccMult(rearEdgeS, nil, occMap, cfg)
                    local occMult   = occCenter < occRear and occCenter or occRear
                    if occMult > 0.01 then
                        local waveA = 1.0
                        if strobe then
                            local slot = (count > 1) and ((k - 1) / (count - 1)) or 0.5
                            local dWave = math.abs(wavePos - slot)
                            if dWave > 0.5 then dWave = 1.0 - dWave end
                            local crest = math.exp(-((dWave / (0.22 + 0.06 * urg)) ^ 2))
                            waveA = (0.52 + (0.48 + 0.14 * urg) * crest)
                        end
                        local chevA = clamp(baseA * nearA * waveA * occMult, 0.0, 1.0)
                        chevronGeom.pose = pose
                        chevronGeom.halfW = halfW
                        chevronGeom.sweepBack = sweep
                        chevronGeom.bandDepth = depth
                        chevronStyle.alpha = chevA
                        drawGroundChevron(list, view, chevronGeom, chevronStyle)
                    end
                end
            end
        end
    end
end

local function drawGroundChevronCallout(list, view, maneuver, rgb, effAlpha, opts)
    local chainedNext = opts.chainedNext
    local isDriving = opts.isDriving
    local isFlight = (opts.isFlight == true)
    local playerPos = opts.playerPos
    local cfg = opts.cfg
    local samples = opts.samples
    local occMap = opts.occMap
    local timeSec = opts.timeSec
    local urgency = opts.urgency

    local profile = isDriving and cfg.driving or cfg.walking
    local iconScale = clamp(profile.calloutIconScale == nil and 1.0 or profile.calloutIconScale, 0.0, 3.0)
    local textScale = clamp(profile.calloutTextScale == nil and 1.0 or profile.calloutTextScale, 0.0, 3.0)
    if iconScale <= 0.02 and textScale <= 0.02 then return end

    local zLift = isFlight
        and Config.flightZOffset(cfg)
        or ((profile.groundOffset or (isDriving and 0.09 or 0.04)) + 0.03)
    chevCoreRgb[1] = rgb[1] + (255 - rgb[1]) * 0.16
    chevCoreRgb[2] = rgb[2] + (255 - rgb[2]) * 0.16
    chevCoreRgb[3] = rgb[3] + (255 - rgb[3]) * 0.16
    local urg = clamp(urgency or 0.0, 0.0, 1.0)
    local tNow = timeSec or 0.0
    local strobe = (profile.chevronStrobe == true)
    chevronGeom.zLift = zLift
    chevronStyle.rgb = rgb
    chevronStyle.coreRgb = chevCoreRgb
    chevronStyle.fillLum = clamp(profile.chevronFillLuminosity == nil and 0.60 or profile.chevronFillLuminosity, 0.0, 1.60)
    chevronStyle.outlineLum = clamp(profile.chevronOutlineLuminosity == nil and 1.00 or profile.chevronOutlineLuminosity, 0.0, 1.60)

    if maneuver.kind == "dest" then
        if iconScale > 0.02 then
            local occMult = evalPointOccMult(maneuver.s, maneuver.idx, occMap, cfg)
            local a = effAlpha * occMult
            if a > 0.015 then
                local r = (isDriving and 1.45 or 0.50) * iconScale
                local pulse = 0.85 + 0.15 * math.sin(tNow * 3.2)
                local z = maneuver.pos.z + zLift
                local p0 = { x = maneuver.pos.x,     y = maneuver.pos.y + r, z = z }
                local p1 = { x = maneuver.pos.x + r, y = maneuver.pos.y,     z = z }
                local p2 = { x = maneuver.pos.x,     y = maneuver.pos.y - r, z = z }
                local p3 = { x = maneuver.pos.x - r, y = maneuver.pos.y,     z = z }
                local bloomC = abgr(rgb, a * 0.28 * pulse)
                local coreC  = abgr(chevCoreRgb, a * 0.92 * pulse)
                drawWorldLine(list, view, p0, p1, bloomC, 4.2)
                drawWorldLine(list, view, p1, p2, bloomC, 4.2)
                drawWorldLine(list, view, p2, p3, bloomC, 4.2)
                drawWorldLine(list, view, p3, p0, bloomC, 4.2)
                drawWorldLine(list, view, p0, p1, coreC, 2.0)
                drawWorldLine(list, view, p1, p2, coreC, 2.0)
                drawWorldLine(list, view, p2, p3, coreC, 2.0)
                drawWorldLine(list, view, p3, p0, coreC, 2.0)

                local ri = r * 0.52
                local q0 = { x = maneuver.pos.x,      y = maneuver.pos.y + ri, z = z }
                local q1 = { x = maneuver.pos.x + ri, y = maneuver.pos.y,      z = z }
                local q2 = { x = maneuver.pos.x,      y = maneuver.pos.y - ri, z = z }
                local q3 = { x = maneuver.pos.x - ri, y = maneuver.pos.y,      z = z }
                local innerC = abgr(chevCoreRgb, a * 0.65 * pulse)
                drawWorldLine(list, view, q0, q1, innerC, 1.4)
                drawWorldLine(list, view, q1, q2, innerC, 1.4)
                drawWorldLine(list, view, q2, q3, innerC, 1.4)
                drawWorldLine(list, view, q3, q0, innerC, 1.4)
            end
        end
    elseif maneuver.kind == "portal" then
        if iconScale > 0.02 then
            local occMult = evalPointOccMult(maneuver.s, maneuver.idx, occMap, cfg)
            local a = effAlpha * occMult
            if a > 0.015 then
                local halfW = (isDriving and 1.15 or 0.44) * iconScale
                local sweep = (isDriving and 1.50 or 0.50) * iconScale
                local depth = (isDriving and 0.52 or 0.18) * iconScale
                local step = isDriving and 2.2 or 0.72
                local fx, fy = maneuver.tx or 0.0, maneuver.ty or 1.0
                local fl = math.sqrt(fx * fx + fy * fy)
                if fl < 1e-4 then fx, fy = 0.0, 1.0 else fx, fy = fx / fl, fy / fl end
                local tailSpan = sweep + depth * 0.45
                local bumpClear = isDriving and 2.8 or 0.55
                local fadeBand  = isDriving and 2.0 or 0.60
                local wave = strobe and ((tNow * 1.9) % 1.0) or 0.0
                for k = 0, 2 do
                    local off = (k - 1.2) * step
                    local rearEdgeS = (maneuver.s + off) - tailSpan
                    if rearEdgeS > bumpClear then
                        local pose = {
                            x = maneuver.pos.x + fx * off,
                            y = maneuver.pos.y + fy * off,
                            z = maneuver.pos.z,
                            tx = fx, ty = fy,
                        }
                        local nearA = smoothstep(bumpClear, bumpClear + fadeBand, rearEdgeS)
                        local chevA = a * nearA
                        if strobe then
                            local slot = k / 2.0
                            local dW = math.abs(wave - slot)
                            if dW > 0.5 then dW = 1.0 - dW end
                            local crest = math.exp(-((dW / 0.26) ^ 2))
                            chevA = chevA * (0.48 + 0.52 * crest)
                        end
                        if chevA > 0.015 then
                            chevronGeom.pose = pose
                            chevronGeom.halfW = halfW
                            chevronGeom.sweepBack = sweep
                            chevronGeom.bandDepth = depth
                            chevronStyle.alpha = chevA
                            drawGroundChevron(list, view, chevronGeom, chevronStyle)
                        end
                    end
                end
            end
        end
    else
        drawTurnChevronsAt(list, view, maneuver, effAlpha, isDriving, iconScale, urg, tNow, samples, occMap, cfg, playerPos, isFlight, nil)
        if chainedNext and chainedNext.kind == "turn" then
            local secA = effAlpha * 0.78
            if opts.chainedAlpha ~= nil then
                local ratio = (opts.alpha and opts.alpha > 1e-4) and (effAlpha / opts.alpha) or 1.0
                secA = clamp(opts.chainedAlpha * ratio, 0.0, 1.0)
            end
            local minSecS = (maneuver.sEndApex or maneuver.s) + (isDriving and 8.0 or 2.0)
            drawTurnChevronsAt(list, view, chainedNext, secA, isDriving, iconScale, 0.0, tNow, samples, occMap, cfg, playerPos, isFlight, minSecS)
        end
    end

    if textScale > 0.02 then
        local occMult = evalPointOccMult(maneuver.s, maneuver.idx, occMap, cfg)
        local txtA = effAlpha * occMult
        if txtA > 0.02 then
            local sx, sy, _, onScreen = projectChevPt(view, maneuver.pos.x, maneuver.pos.y, maneuver.pos.z + zLift + (isDriving and 0.42 or 0.26))
            if sx and onScreen then
                local uiScale = math.max(0.75, view.h / 1440.0)
                local baseFont = getBaseFontSize()
                local fontSize = baseFont * (isDriving and 1.05 or 0.92) * uiScale * textScale
                local label = formatDistance(maneuver.s)
                local textW = estimateTextWidth(label, fontSize)
                local coreCol = abgr(chevCoreRgb, txtA * 0.94)
                local shadowCol = abgr({ 5, 9, 14 }, txtA * 0.84)
                local tx = sx - textW * 0.5
                local ty = sy - fontSize * 0.9
                drawShadowText(list, tx, ty, label, coreCol, txtA * 0.86, fontSize)

                local elevDz = (maneuver.kind == "portal" and maneuver.mappinDz) or (playerPos and (maneuver.pos.z - playerPos.z) or 0.0)
                local elevThresh = maneuver.kind == "portal" and 4.0 or (cfg.walking.elevationThreshold or 2.5)
                if (not isDriving or maneuver.kind == "portal") and math.abs(elevDz) >= elevThresh then
                    drawElevationChevron(list, tx - 10.0 * uiScale * math.max(0.7, textScale), ty + fontSize * 0.5, 9.0 * uiScale * math.max(0.7, textScale), elevDz > 0, coreCol, shadowCol)
                end
            end
        end
    end
end

local DARK_BEVEL_RGB = { 6, 10, 16 }
local SHADOW_RGB = { 5, 9, 14 }
local floatAnchorBuf = { x = 0.0, y = 0.0, z = 0.0 }
local floatCoreRgbBuf = { 0, 0, 0 }
local floatFillRgbBuf = { 0, 0, 0 }
local floatFrontPool, floatBackPool = {}, {}
local floatFrontPts, floatBackPts = {}, {}
local floatLastPolyN = 0
for i = 1, 80 do
    floatFrontPool[i] = { x = 0.0, y = 0.0 }
    floatBackPool[i]  = { x = 0.0, y = 0.0 }
end

local function drawFloatingHoloPoly(list, sx, sy, halfPx, bxOff, byOff, poly, rgb, coreRgb, effAlpha)
    local n = #poly
    local minX, maxX, maxY = 1e9, -1e9, -1e9
    for i = 1, n do
        local fx = sx + poly[i].u * halfPx
        local fy = sy - poly[i].v * halfPx
        local fp = floatFrontPool[i]
        if not fp then
            fp = { x = fx, y = fy }
            floatFrontPool[i] = fp
        else
            fp.x, fp.y = fx, fy
        end
        local bp = floatBackPool[i]
        if not bp then
            bp = { x = fx + bxOff, y = fy + byOff }
            floatBackPool[i] = bp
        else
            bp.x, bp.y = fx + bxOff, fy + byOff
        end
        floatFrontPts[i] = fp
        floatBackPts[i] = bp
        if fx < minX then minX = fx end
        if fx > maxX then maxX = fx end
        if fy > maxY then maxY = fy end
    end
    for i = n + 1, floatLastPolyN do
        floatFrontPts[i] = nil
        floatBackPts[i] = nil
    end
    floatLastPolyN = n

    floatFillRgbBuf[1] = rgb[1] + (255 - rgb[1]) * 0.06
    floatFillRgbBuf[2] = rgb[2] + (255 - rgb[2]) * 0.06
    floatFillRgbBuf[3] = rgb[3] + (255 - rgb[3]) * 0.06
    fillPolygonSolid(list, floatBackPts, DARK_BEVEL_RGB, effAlpha * 0.34, 0.0)
    fillPolygonSolid(list, floatFrontPts, floatFillRgbBuf, effAlpha * 0.66, 0.24)
    local rimW = math.max(1.8, halfPx * 0.052)
    strokeClosedNeon(list, floatFrontPts, rgb, coreRgb, effAlpha, rimW, 2.7)
    return minX, maxX, maxY
end

local function drawFloatingIconCallout(list, view, maneuver, rgb, effAlpha, opts)
    local chainedNext = opts.chainedNext
    local isDriving = opts.isDriving
    local playerPos = opts.playerPos
    local cfg = opts.cfg
    local profile = isDriving and cfg.driving or cfg.walking
    local iconScale = clamp(profile.calloutIconScale == nil and 1.0 or profile.calloutIconScale, 0.0, 3.0)
    local textScale = clamp(profile.calloutTextScale == nil and 1.0 or profile.calloutTextScale, 0.0, 3.0)
    if iconScale <= 0.02 and textScale <= 0.02 then return end

    local zBase = maneuver.pos.z + (opts.isFlight and Config.flightZOffset(cfg) or 0.0)
    floatAnchorBuf.x = maneuver.pos.x
    floatAnchorBuf.y = maneuver.pos.y
    floatAnchorBuf.z = zBase + (profile.calloutHeight or (isDriving and 1.85 or 1.05))

    local sx, sy, depth, onScreen = World.project(view, floatAnchorBuf)
    if not sx or not onScreen then return end

    local uiScale = math.max(0.75, view.h / 1440.0)
    local pxScale = view.h / (2.0 * view.tanHalfFov)
    local worldHalf = isDriving and 1.32 or 0.40
    local rawPx = (worldHalf * pxScale) / math.max(2.5, depth)
    local baseHalfPx = clamp(rawPx, (isDriving and 30.0 or 18.0) * uiScale, (isDriving and 68.0 or 38.0) * uiScale)
    local halfPx = baseHalfPx * iconScale

    floatCoreRgbBuf[1] = rgb[1] + (255 - rgb[1]) * 0.16
    floatCoreRgbBuf[2] = rgb[2] + (255 - rgb[2]) * 0.16
    floatCoreRgbBuf[3] = rgb[3] + (255 - rgb[3]) * 0.16
    local coreCol = abgr(floatCoreRgbBuf, effAlpha * 0.98)
    local shadowCol = abgr(SHADOW_RGB, effAlpha * 0.84)

    local minX, maxX, maxY = sx - 16.0 * uiScale, sx + 16.0 * uiScale, sy
    if iconScale > 0.02 then
        local bevelPx = clamp(halfPx * 0.06, 1.5, 4.0)
        local bxOff = (maneuver.dir == "right" and -1.0 or 1.0) * bevelPx
        local byOff = bevelPx * 0.85

        local dev = Perf.dev
        if maneuver.kind == "dest" then
            minX, maxX, maxY = drawFloatingHoloPoly(list, sx, sy, halfPx, bxOff, byOff, DIAMOND_POLY, rgb, floatCoreRgbBuf, effAlpha)
        elseif maneuver.kind == "portal" then
            local l1, r1, b1 = drawFloatingHoloPoly(list, sx, sy, halfPx, bxOff, byOff, PORTAL_CHEV_1, rgb, floatCoreRgbBuf, effAlpha * 0.72)
            local l2, r2, b2 = drawFloatingHoloPoly(list, sx, sy, halfPx, bxOff, byOff, PORTAL_CHEV_2, rgb, floatCoreRgbBuf, effAlpha)
            minX, maxX, maxY = math.min(l1, l2), math.max(r1, r2), math.max(b1, b2)
        else
            if dev then dev.scopeBegin(dev.SLOT.call_arrow) end
            local poly = getBlockArrowPolyCached(maneuver)
            if dev then dev.scopeEnd(dev.SLOT.call_arrow) end
            minX, maxX, maxY = drawFloatingHoloPoly(list, sx, sy, halfPx, bxOff, byOff, poly, rgb, floatCoreRgbBuf, effAlpha)
        end
    end

    local baseFont = getBaseFontSize()
    local fontSize = baseFont * (isDriving and 1.18 or 1.00) * uiScale * math.max(0.01, textScale)
    local label = formatDistance(maneuver.s)
    local textW = textScale > 0.02 and estimateTextWidth(label, fontSize) or 0.0

    if textScale > 0.02 then
        local textTopY = maxY + 5.0 * uiScale
        drawShadowText(list, sx - textW * 0.5, textTopY, label, coreCol, effAlpha * 0.88, fontSize)

        local elevDz = (maneuver.kind == "portal" and maneuver.mappinDz) or (playerPos and (maneuver.pos.z - playerPos.z) or 0.0)
        local elevThresh = maneuver.kind == "portal" and 4.0 or (cfg.walking.elevationThreshold or 2.5)
        if (not isDriving or maneuver.kind == "portal") and math.abs(elevDz) >= elevThresh then
            drawElevationChevron(list, sx - textW * 0.5 - 11.0 * uiScale * math.max(0.7, textScale), textTopY + fontSize * 0.5, 9.5 * uiScale * math.max(0.7, textScale), elevDz > 0, coreCol, shadowCol)
        end
    end

    local chainedGapOk = chainedNext and ((chainedNext.s - maneuver.s) <= (cfg.driving.chainedMaxGap or 42.0))
    if iconScale > 0.02 and isDriving and cfg.driving.showChainedHint and chainedGapOk and chainedNext.kind == "turn" then
        local secHalfPx = clamp(halfPx * 0.44, 13.0 * uiScale, 32.0 * uiScale)
        local rightEdge = math.max(maxX, sx + textW * 0.5)
        local secX = rightEdge + secHalfPx * 0.92 + 10.0 * uiScale
        local secBevel = clamp(secHalfPx * 0.06, 1.0, 2.5)
        local secBx = (chainedNext.dir == "right" and -1.0 or 1.0) * secBevel
        local secBy = secBevel * 0.85
        drawFloatingHoloPoly(list, secX, sy, secHalfPx, secBx, secBy, getBlockArrowPolyCached(chainedNext), rgb, floatCoreRgbBuf, effAlpha * 0.58)
    end
end

function Callouts.drawTurnCallout(list, view, maneuver, opts)
    if not opts then return end
    local alpha = opts.alpha or 0.0
    if alpha <= 0.02 then return end

    local cfg = opts.cfg
    local isDriving = opts.isDriving
    local rgb = opts.rgb
    local timeSec = opts.timeSec
    local profile = isDriving and cfg.driving or cfg.walking
    local steadyLum = clamp(profile.calloutLuminosity == nil and 1.0 or profile.calloutLuminosity, 0.0, 1.60)
    local pulseLum  = clamp(profile.calloutPulseLuminosity == nil and 1.20 or profile.calloutPulseLuminosity, 0.0, 1.60)
    local p = clamp(opts.pulseBoost or 0.0, 0.0, 1.0)
    local urg = clamp(opts.urgency or 0.0, 0.0, 1.0)
    local expMult = clamp(opts.lumBoost or 1.0, 0.5, 1.65)
    local lum = (steadyLum + (pulseLum - steadyLum) * p) * expMult
    -- Lift pulse-only callouts slightly on overspeed approach so sharp turns show early.
    if urg > 0.05 and steadyLum < 0.02 and pulseLum > 0.05 then
        lum = math.max(lum, pulseLum * (0.45 + 0.45 * urg) * expMult)
    end
    if lum <= 0.005 then return end

    local effAlpha = clamp(alpha * math.min(lum, 1.0), 0.0, 1.0)
    local drawRgb = rgb
    if lum > 1.0 then
        local overdrive = clamp((lum - 1.0) / 0.60, 0.0, 1.0)
        drawRgb = brighten(rgb, overdrive * 0.55)
        effAlpha = clamp(effAlpha * (1.0 + overdrive * 0.18), 0.0, 1.0)
    end

    local dev = Perf.dev
    local cMode = dev and dev.override.calloutMode or "normal"
    if cMode == "off" then return end
    local wantIcon = (cMode == "float_icon")
        or (cMode == "normal" and profile.calloutStyle == "icon")

    if wantIcon then
        if urg > 0.05 and timeSec then
            local cadenceHz = 2.6 + 5.2 * urg
            local wave = 0.5 + 0.5 * math.sin(timeSec * cadenceHz * math.pi * 2.0)
            effAlpha = clamp(effAlpha * (0.76 + 0.32 * wave), 0.0, 1.0)
        end
        if effAlpha <= 0.01 then return end
        if dev then dev.setDrawLayer("call_flt") end
        drawFloatingIconCallout(list, view, maneuver, drawRgb, effAlpha, opts)
        if dev then dev.setDrawLayer("other") end
    else
        if effAlpha <= 0.01 then return end
        if dev then dev.setDrawLayer("call_gnd") end
        drawGroundChevronCallout(list, view, maneuver, drawRgb, effAlpha, opts)
        if dev then dev.setDrawLayer("other") end
    end
end

local washXs, washYs = {}, {}
local washCols, washWs = {}, {}
for iy = 0, 8 do
    washCols[iy] = {}
    washWs[iy] = {}
end

local function evalWashWeight(ux, vy)
    local r2 = ux * ux + vy * vy
    if r2 >= 1.0 then return 0.0 end
    local k = 1.0 - r2
    return k * k
end

-- Per-vertex bilinear radial wash using a (1 - r^2)^2 kernel to avoid banding.
local function drawSoftRimWash(list, cx, washY, maxRx, maxRy, rgb, effAlpha, halfDir)
    if effAlpha <= 0.005 or not ImGui.ImDrawListAddRectFilledMultiColor then return end

    local peakA = effAlpha * 0.21
    if peakA <= 0.003 then return end

    local nx = 10
    local ny = (halfDir == 0) and 4 or 3
    local yStart, yEnd
    if halfDir == -1 then
        -- Bottom visor edge: y0 = washY - maxRy (top, vy=1) .. y1 = washY (bottom, vy=0)
        yStart = washY - maxRy
        yEnd   = washY
    elseif halfDir == 1 then
        -- Top visor edge: y0 = washY (top, vy=0) .. y1 = washY + maxRy (bottom, vy=1)
        yStart = washY
        yEnd   = washY + maxRy
    else
        yStart = washY - maxRy
        yEnd   = washY + maxRy
    end

    -- Integer-snapped grid vertices so adjacent MultiColor rects share pixel boundaries without AA seams.
    for ix = 0, nx do
        local u = (ix / nx) * 2.0 - 1.0
        washXs[ix] = math.floor(cx + u * maxRx + 0.5)
    end
    for iy = 0, ny do
        local t = iy / ny
        washYs[iy] = math.floor(yStart + (yEnd - yStart) * t + 0.5)
        local vy
        if halfDir == -1 then
            vy = 1.0 - t
        elseif halfDir == 1 then
            vy = t
        else
            vy = t * 2.0 - 1.0
        end
        local colRow = washCols[iy]
        local wRow = washWs[iy]
        for ix = 0, nx do
            local ux = (ix / nx) * 2.0 - 1.0
            local w = evalWashWeight(ux, vy)
            wRow[ix] = w
            colRow[ix] = abgrKeepRgb(rgb, peakA * w)
        end
    end

    local track = Perf.enabled
    local emitted = 0
    for iy = 0, ny - 1 do
        local y0, y1 = washYs[iy], washYs[iy + 1]
        local rowTop, rowBot = washCols[iy], washCols[iy + 1]
        local wTop, wBot = washWs[iy], washWs[iy + 1]
        for ix = 0, nx - 1 do
            if wTop[ix] > 0.001 or wTop[ix + 1] > 0.001 or wBot[ix] > 0.001 or wBot[ix + 1] > 0.001 then
                ImGui.ImDrawListAddRectFilledMultiColor(
                    list,
                    washXs[ix], y0, washXs[ix + 1], y1,
                    rowTop[ix], rowTop[ix + 1], rowBot[ix + 1], rowBot[ix]
                )
                if track then emitted = emitted + 1 end
            end
        end
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
end

-- Cached analytical SDF spans for the U-turn visor indicator.
-- ImGui AddLine/AddQuadFilled add a 0.5px AA fringe per segment that notches curved strokes;
-- AddRectFilled and AddRectFilledMultiColor emit raw PrimRect quads without AA inset.
local uTurnCache = {
    loopScale = nil,
    loopData  = nil,
    rimKey    = nil,
    rimCols   = nil,
}
local uTurnHaloPal = {}
local uTurnCorePal = {}

local function abgrKeepRgb3(r, g, b, alpha01)
    local a = math.floor(clamp(alpha01, 0.0, 1.0) * 255.0 + 0.5)
    return a * 0x1000000
         + clamp(math.floor(b + 0.5), 0, 255) * 0x10000
         + clamp(math.floor(g + 0.5), 0, 255) * 0x100
         + clamp(math.floor(r + 0.5), 0, 255)
end

local function sdSegment2D(px, py, ax, ay, bx, by)
    local pax, pay = px - ax, py - ay
    local bax, bay = bx - ax, by - ay
    local denom = bax * bax + bay * bay
    local h = denom > 1e-8 and clamp((pax * bax + pay * bay) / denom, 0.0, 1.0) or 0.0
    local dx = pax - bax * h
    local dy = pay - bay * h
    return math.sqrt(dx * dx + dy * dy)
end

local function sdUpperSemicircle2D(px, py, cx, cy, r)
    local dx, dy = px - cx, py - cy
    if dy <= 0.0 then
        return math.abs(math.sqrt(dx * dx + dy * dy) - r)
    end
    local ex = math.abs(dx) - r
    return math.sqrt(ex * ex + dy * dy)
end

local function sdDownTriangle2D(px, py, tx, yBase, hw, yTip)
    local qx = math.abs(px - tx)
    local h = yTip - yBase
    local qy = py - yBase
    local dTop = sdSegment2D(qx, qy, 0.0, 0.0, hw, 0.0)
    local dSide = sdSegment2D(qx, qy, hw, 0.0, 0.0, h)
    local d = math.min(dTop, dSide)
    if qy >= 0.0 and qy <= h and qx <= hw * (1.0 - qy / h) then
        return -d
    end
    return d
end

local function packStrokeComposite(wS, wG, wC, effAlpha, r1, g1, b1, cr1, cg1, cb1)
    local aS = wS * effAlpha
    local aG = wG * effAlpha
    local aC = wC * effAlpha

    local pr = 6.0 * aS
    local pg = 10.0 * aS
    local pb = 14.0 * aS
    local pa = aS

    local invG = 1.0 - aG
    pr = r1 * aG + pr * invG
    pg = g1 * aG + pg * invG
    pb = b1 * aG + pb * invG
    pa = aG + pa * invG

    local invC = 1.0 - aC
    pr = cr1 * aC + pr * invC
    pg = cg1 * aC + pg * invC
    pb = cb1 * aC + pb * invC
    pa = aC + pa * invC

    if pa <= 0.002 then
        return abgrKeepRgb3(r1, g1, b1, 0.0), false
    end
    return abgrKeepRgb3(pr / pa, pg / pa, pb / pa, pa), true
end

local function buildULoopLayer(evalD, xMin, xMax, yMin, yMax, thresh, edgeHalfW, dyStep, quantInv)
    local spans = {}
    local prevRow = {}
    local outerT = thresh + edgeHalfW
    local innerT = thresh - edgeHalfW
    local invSpan = 1.0 / math.max(1e-4, 2.0 * edgeHalfW)

    local function qCoord(v)
        return math.floor(v * quantInv + 0.5) / quantInv
    end
    local function qLevel(v)
        return math.floor(clamp(v, 0.0, 1.0) * 16.0 + 0.5)
    end
    local function emit(x0, x1, y0, y1, kL, kR, nextRow)
        x0, x1 = qCoord(x0), qCoord(x1)
        if x1 - x0 <= 0.12 or (kL <= 0 and kR <= 0) then return end
        local key = x0 .. ":" .. x1 .. ":" .. kL .. ":" .. kR
        local prev = prevRow[key]
        if prev and prev[4] == y0 then
            prev[4] = y1
            nextRow[key] = prev
        else
            local rec = { x0, x1, y0, y1, kL, kR }
            spans[#spans + 1] = rec
            nextRow[key] = rec
        end
    end

    local y = yMin
    while y < yMax do
        local y2 = math.min(yMax, y + dyStep)
        local ym = (y + y2) * 0.5
        local nextRow = {}
        local knots = {}
        local function addKnot(x, f)
            local kCount = #knots
            if kCount > 0 and math.abs(x - knots[kCount][1]) < 0.08 then
                if f > knots[kCount][2] then
                    knots[kCount][2] = f
                end
            else
                knots[kCount + 1] = { x, f }
            end
        end

        local dPrev = evalD(xMin, ym)
        local dPrev2 = dPrev
        if dPrev < outerT then
            addKnot(xMin, clamp((outerT - dPrev) * invSpan, 0.0, 1.0))
        end
        for xi = xMin + 1, xMax do
            local dCur = evalD(xi, ym)
            if xi >= xMin + 2 and dPrev > innerT and dPrev < outerT then
                if (dPrev <= dPrev2 and dPrev < dCur) or (dPrev >= dPrev2 and dPrev > dCur) then
                    addKnot(xi - 1, clamp((outerT - dPrev) * invSpan, 0.0, 1.0))
                end
            end
            if (dPrev < outerT) ~= (dCur < outerT) then
                local t = (outerT - dPrev) / (dCur - dPrev)
                addKnot((xi - 1) + t, 0.0)
            end
            if (dPrev < innerT) ~= (dCur < innerT) then
                local t = (innerT - dPrev) / (dCur - dPrev)
                addKnot((xi - 1) + t, 1.0)
            end
            dPrev2 = dPrev
            dPrev = dCur
        end
        if dPrev < outerT then
            addKnot(xMax, clamp((outerT - dPrev) * invSpan, 0.0, 1.0))
        end

        for i = 1, #knots - 1 do
            local a, b = knots[i], knots[i + 1]
            local kL, kR = qLevel(a[2]), qLevel(b[2])
            if kL > 0 or kR > 0 then
                emit(a[1], b[1], y, y2, kL, kR, nextRow)
            end
        end
        prevRow = nextRow
        y = y2
    end
    return spans
end

local function getULoopData(uiScale)
    local scaleKey = math.floor(uiScale * 200.0 + 0.5)
    if uTurnCache.loopScale == scaleKey and uTurnCache.loopData then
        return uTurnCache.loopData
    end

    local r = 17.5 * uiScale
    local hw = 2.4 * uiScale
    local archCy = -5.0 * uiScale
    local leftBotY = 19.0 * uiScale
    local tipY = 19.5 * uiScale
    local headW = 9.2 * uiScale
    local headH = 10.5 * uiScale
    local headBaseY = tipY - headH

    local pad = math.ceil(5.5 * uiScale)
    local xMin = math.floor(-r - hw - pad)
    local xMax = math.ceil(r + headW + pad)
    local yMin = math.floor(archCy - r - hw - pad)
    local yMax = math.ceil(tipY + pad)

    local function evalD(px, py)
        local dLeft  = sdSegment2D(px, py, -r, leftBotY, -r, archCy) - hw
        local dArc   = sdUpperSemicircle2D(px, py, 0.0, archCy, r) - hw
        local dRight = sdSegment2D(px, py, r, archCy, r, headBaseY + 1.0) - hw
        local dTri   = sdDownTriangle2D(px, py, r, headBaseY, headW, tipY)
        return math.min(dLeft, dArc, dRight, dTri)
    end

    -- Two analytical PrimRect layers (soft shadow+glow halo + 1px crisp AA core) using
    -- exact SDF knot crossings and 17-level precomputed color LUTs.
    local dyHalo = math.max(2, math.floor(2.5 * uiScale + 0.5))
    local dyCore = math.max(1, math.floor(uiScale + 0.25))
    local data = {
        halo = buildULoopLayer(evalD, xMin, xMax, yMin, yMax, 1.6 * uiScale, 2.2 * uiScale, dyHalo, 2.0),
        core = buildULoopLayer(evalD, xMin, xMax, yMin, yMax, 0.0, 0.65, dyCore, 4.0),
    }

    uTurnCache.loopScale = scaleKey
    uTurnCache.loopData = data
    return data
end

local RIM_Y_OFFSETS = { -4.4, -1.6, 0.0, 1.6, 4.4 }

local function getRimCols(uiScale, curveSign)
    local key = math.floor(uiScale * 200.0 + 0.5) * 4 + (curveSign > 0.0 and 1 or 2)
    if uTurnCache.rimKey == key and uTurnCache.rimCols then
        return uTurnCache.rimCols
    end

    local gapX = 48.0 * uiScale
    local endX = 365.0 * uiScale
    local baseY = 11.0 * uiScale * (-curveSign)
    local endY  = 24.0 * uiScale * curveSign
    local spanX = endX - gapX
    local dx = math.max(20, math.floor(30.0 * uiScale + 0.5))
    local glowSigma = 2.4 * uiScale
    local shadowBlur = 1.4 * uiScale
    local coreBlur = 0.70

    local cols = {}
    for _, side in ipairs({ -1.0, 1.0 }) do
        local xStart = math.floor(side * gapX + 0.5)
        local xEnd   = math.floor(side * endX + 0.5)
        local xMin = math.min(xStart, xEnd)
        local xMax = math.max(xStart, xEnd)

        local function evalW(x, y)
            local distFromCenter = x * side
            local u = (distFromCenter - gapX) / spanX
            if u < -0.02 or u > 1.02 then return 0.0, 0.0, 0.0 end
            local uc = clamp(u, 0.0, 1.0)
            local yCurve = baseY + (endY - baseY) * (uc ^ 1.85)
            local dydu = (endY - baseY) * 1.85 * (math.max(uc, 1e-4) ^ 0.85)
            local dydx = dydu / spanX
            local perpDist = math.abs(y - yCurve) / math.sqrt(1.0 + dydx * dydx)
            local innerAA = smoothstep(-0.8, 2.2, distFromCenter - gapX)
            local taper = ((1.0 - uc) ^ 1.35) * innerAA
            if taper <= 0.004 then return 0.0, 0.0, 0.0 end
            local hw = (1.55 * uiScale) * (1.0 - 0.62 * uc)
            local dCore = perpDist - hw
            local dShadow = perpDist - (hw + 1.3 * uiScale)
            local wS = 0.52 * taper * (1.0 - smoothstep(-shadowBlur * 0.5, shadowBlur, dShadow))
            local gT = math.max(0.0, dCore) / glowSigma
            local wG = 0.18 * taper * math.exp(-gT * gT)
            local wC = 0.86 * taper * (1.0 - smoothstep(-coreBlur, coreBlur, dCore))
            return wS, wG, wC
        end

        local x = xMin
        while x < xMax do
            local xNext = math.min(xMax, x + dx)
            local xMid = (x + xNext) * 0.5
            local uMid = clamp((xMid * side - gapX) / spanX, 0.0, 1.0)
            local yMid = baseY + (endY - baseY) * (uMid ^ 1.85)

            local rows = {}
            local anyActive = false
            for k = 1, #RIM_Y_OFFSETS do
                local y = yMid + RIM_Y_OFFSETS[k] * uiScale
                local lS, lG, lC = evalW(x, y)
                local rS, rG, rC = evalW(xNext, y)
                if lS > 0.002 or lG > 0.002 or lC > 0.002 or rS > 0.002 or rG > 0.002 or rC > 0.002 then
                    anyActive = true
                end
                rows[k] = { y, lS, lG, lC, rS, rG, rC }
            end
            if anyActive then
                cols[#cols + 1] = { x, xNext, rows }
            end
            x = xNext
        end
    end

    uTurnCache.rimKey = key
    uTurnCache.rimCols = cols
    return cols
end

local function drawULoopLayer(list, cx, cy, spans, pal, useMulti)
    local count = #spans
    for i = 1, count do
        local s = spans[i]
        local kL, kR = s[5], s[6]
        if kL == kR then
            ImGui.ImDrawListAddRectFilled(list, cx + s[1], cy + s[3], cx + s[2], cy + s[4], pal[kL], 0.0)
        elseif useMulti then
            local cL, cR = pal[kL], pal[kR]
            ImGui.ImDrawListAddRectFilledMultiColor(list, cx + s[1], cy + s[3], cx + s[2], cy + s[4], cL, cR, cR, cL)
        else
            local cM = pal[math.floor((kL + kR) * 0.5 + 0.5)]
            ImGui.ImDrawListAddRectFilled(list, cx + s[1], cy + s[3], cx + s[2], cy + s[4], cM, 0.0)
        end
    end
    return count
end

function Callouts.drawUTurnIndicator(list, view, opts)
    if not opts or not view then return end
    local alpha = opts.alpha or 0.0
    if alpha <= 0.02 then return end
    local rgb = opts.rgb
    local pulseBoost = opts.pulseBoost
    local timeSec = opts.timeSec
    local lumBoost = opts.lumBoost
    local cfg = opts.cfg

    local lum = clamp((cfg and cfg.uTurnLuminosity) == nil and 1.0 or cfg.uTurnLuminosity, 0.0, 1.60)
    if lum <= 0.01 then return end

    local uiScale = math.max(0.75, view.h / 1440.0)
    local cx, cy = Config.resolveUTurnPos(cfg, view.w, view.h)
    local fracY = (view.h > 0) and (cy / view.h) or 0.945
    local showRim  = (not cfg) or (cfg.uTurnShowRim ~= false)
    local showGlow = (not cfg) or (cfg.uTurnShowGlow ~= false)
    local tNow = timeSec or 0.0

    local expMult = clamp(lumBoost or 1.0, 0.5, 1.65)
    local breathe = 0.84 + 0.16 * math.sin(tNow * (pulseBoost and 5.2 or 2.8))
    local rawAlpha = alpha * breathe * lum * (1.0 + math.max(0.0, expMult - 1.0) * 0.35)
    local effAlpha = clamp(rawAlpha, 0.0, 1.0)
    local glowAlpha = clamp(rawAlpha, 0.0, 1.60)
    local r1, g1, b1 = rgb[1], rgb[2], rgb[3]
    local brightF = clamp(0.20 + math.max(0.0, expMult - 1.0) * 0.35 + math.max(0.0, lum - 1.0) * 0.45, 0.08, 0.68)
    local cr1 = r1 + (255 - r1) * brightF
    local cg1 = g1 + (255 - g1) * brightF
    local cb1 = b1 + (255 - b1) * brightF

    if showGlow then
        local washY, halfDir
        if fracY >= 0.72 then
            washY, halfDir = view.h, -1
        elseif fracY <= 0.28 then
            washY, halfDir = 0.0, 1
        else
            washY, halfDir = cy, 0
        end
        drawSoftRimWash(list, cx, washY, 480.0 * uiScale, 145.0 * uiScale, rgb, glowAlpha, halfDir)
    end

    local track = Perf.enabled
    local emitted = 0
    local useMulti = (ImGui.ImDrawListAddRectFilledMultiColor ~= nil)
    if showRim then
        local curveSign = (fracY < 0.50) and 1.0 or -1.0
        local rimCols = getRimCols(uiScale, curveSign)
        local rimZero = abgrKeepRgb3(r1, g1, b1, 0.0)
        for i = 1, #rimCols do
            local colData = rimCols[i]
            local x0, x1, rows = cx + colData[1], cx + colData[2], colData[3]
            local prevY, prevL, prevR, prevAct
            for j = 1, #rows do
                local r = rows[j]
                local curY = cy + r[1]
                local colL, actL
                if r[2] <= 0.002 and r[3] <= 0.002 and r[4] <= 0.002 then
                    colL, actL = rimZero, false
                else
                    colL, actL = packStrokeComposite(r[2], r[3], r[4], effAlpha, r1, g1, b1, cr1, cg1, cb1)
                end
                local colR, actR
                if r[5] <= 0.002 and r[6] <= 0.002 and r[7] <= 0.002 then
                    colR, actR = rimZero, false
                else
                    colR, actR = packStrokeComposite(r[5], r[6], r[7], effAlpha, r1, g1, b1, cr1, cg1, cb1)
                end
                local act = actL or actR
                if j > 1 and (act or prevAct) then
                    if useMulti then
                        ImGui.ImDrawListAddRectFilledMultiColor(list, x0, prevY, x1, curY, prevL, prevR, colR, colL)
                    else
                        ImGui.ImDrawListAddRectFilled(list, x0, prevY, x1, curY, prevL, 0.0)
                    end
                    if track then emitted = emitted + 1 end
                end
                prevY, prevL, prevR, prevAct = curY, colL, colR, act
            end
        end
    end

    local loopData = getULoopData(uiScale)
    -- Precompute 17-level (0..16) halo and core color LUTs once per frame.
    local aS = 0.68 * effAlpha
    local aG = 0.18 * effAlpha
    local invG = 1.0 - aG
    local hPa = aG + aS * invG
    local hR, hG, hB = r1, g1, b1
    if hPa > 0.002 then
        hR = (r1 * aG + 6.0 * aS * invG) / hPa
        hG = (g1 * aG + 10.0 * aS * invG) / hPa
        hB = (b1 * aG + 14.0 * aS * invG) / hPa
    end
    local coreBaseA = 0.96 * effAlpha
    for k = 0, 16 do
        local frac = k / 16.0
        uTurnHaloPal[k] = abgrKeepRgb3(hR, hG, hB, hPa * frac)
        uTurnCorePal[k] = abgrKeepRgb3(cr1, cg1, cb1, coreBaseA * frac)
    end

    if hPa > 0.002 then
        local n = drawULoopLayer(list, cx, cy, loopData.halo, uTurnHaloPal, useMulti)
        if track then emitted = emitted + n end
    end
    if coreBaseA > 0.002 then
        local n = drawULoopLayer(list, cx, cy, loopData.core, uTurnCorePal, useMulti)
        if track then emitted = emitted + n end
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
end

return Callouts

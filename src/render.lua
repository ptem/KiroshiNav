local World = require("world")
local Config = require("config")
local Perf = require("perf")

local Render = {}

local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

local function smoothstep(edge0, edge1, x)
    if edge1 == edge0 then return x >= edge1 and 1.0 or 0.0 end
    local t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)
end

-- ImGui DrawList expects 0xAABBGGRR
local function abgr(rgb, alpha01)
    local a = math.floor(clamp(alpha01, 0.0, 1.0) * 255.0 + 0.5)
    if a <= 0 then return 0 end
    local r = clamp(math.floor(rgb[1] + 0.5), 0, 255)
    local g = clamp(math.floor(rgb[2] + 0.5), 0, 255)
    local b = clamp(math.floor(rgb[3] + 0.5), 0, 255)
    return a * 0x1000000 + b * 0x10000 + g * 0x100 + r
end

local function brighten(rgb, factor)
    return {
        rgb[1] + (255 - rgb[1]) * factor,
        rgb[2] + (255 - rgb[2]) * factor,
        rgb[3] + (255 - rgb[3]) * factor,
    }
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
    local sCol = abgr({ 6, 10, 14 }, shadowAlpha)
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
            return cw * (fontSize / math.max(1.0, refH))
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

local function sideVector(samples, idx)
    local a = samples[math.max(1, idx - 1)]
    local b = samples[math.min(#samples, idx + 1)]
    local tx = b.x - a.x
    local ty = b.y - a.y
    local len = math.sqrt(tx * tx + ty * ty)
    if len < 1e-4 then return 1.0, 0.0 end
    -- cross(T, Up(0,0,1)) = (ty, -tx, 0)
    return ty / len, -tx / len
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

-- Subdivides a screen-space run along Catmull-Rom cubic Beziers into { x, y, d, a, pb } with miter normals.
-- Optional occFn(s) and nearFn(dist2D) apply per-subvertex fade.
local function buildDenseBezierPolyline(run, occFn, nearFn)
    local m = #run
    if m < 2 then return nil end

    local function evalMask(sVal, dhVal)
        local k = 1.0
        if occFn and sVal ~= nil then k = k * occFn(sVal) end
        if nearFn and dhVal ~= nil then k = k * nearFn(dhVal) end
        return k
    end

    local poly = { {
        x = run[1].x, y = run[1].y, d = run[1].d,
        a = run[1].a * evalMask(run[1].s, run[1].dh),
        pb = run[1].pb or 0.0,
    } }
    if m == 2 then
        local p1, p2 = run[1], run[2]
        local steps = 1
        if occFn or nearFn then
            local m1 = evalMask(p1.s, p1.dh)
            local m2 = evalMask(p2.s, p2.dh)
            if math.abs(m1 - m2) > 0.02 then steps = 8 end
        end
        for step = 1, steps do
            local t = step / steps
            local sVal = (p1.s and p2.s) and lerp(p1.s, p2.s, t) or nil
            local dhVal = (p1.dh and p2.dh) and lerp(p1.dh, p2.dh, t) or nil
            poly[#poly + 1] = {
                x = lerp(p1.x, p2.x, t),
                y = lerp(p1.y, p2.y, t),
                d = lerp(p1.d, p2.d, t),
                a = lerp(p1.a, p2.a, t) * evalMask(sVal, dhVal),
                pb = lerp(p1.pb or 0.0, p2.pb or 0.0, t),
            }
        end
    else
        for k = 1, m - 1 do
            local p0 = run[math.max(1, k - 1)]
            local p1 = run[k]
            local p2 = run[k + 1]
            local p3 = run[math.min(m, k + 2)]

            local segDx, segDy = p2.x - p1.x, p2.y - p1.y
            local segLen = math.sqrt(segDx * segDx + segDy * segDy)

            -- Clamp handles to <= 45% of segment length to avoid cusps under heavy foreshortening.
            local h1x, h1y = (p2.x - p0.x) / 6.0, (p2.y - p0.y) / 6.0
            local h2x, h2y = (p3.x - p1.x) / 6.0, (p3.y - p1.y) / 6.0
            local maxH = segLen * 0.45
            local l1 = math.sqrt(h1x * h1x + h1y * h1y)
            if l1 > maxH and l1 > 1e-4 then
                local s1h = maxH / l1
                h1x, h1y = h1x * s1h, h1y * s1h
            end
            local l2 = math.sqrt(h2x * h2x + h2y * h2y)
            if l2 > maxH and l2 > 1e-4 then
                local s2h = maxH / l2
                h2x, h2y = h2x * s2h, h2y * s2h
            end
            local c1x, c1y = p1.x + h1x, p1.y + h1y
            local c2x, c2y = p2.x - h2x, p2.y - h2y

            local steps = 2
            if segLen > 2.0 then
                local ux, uy = segDx / segLen, segDy / segLen
                local dev1 = math.abs((c1x - p1.x) * (-uy) + (c1y - p1.y) * ux)
                local dev2 = math.abs((c2x - p1.x) * (-uy) + (c2y - p1.y) * ux)
                local maxDev = math.max(dev1, dev2)
                if maxDev < 0.20 then
                    steps = 2
                elseif maxDev < 0.85 then
                    steps = 4
                elseif maxDev < 2.2 then
                    steps = 6
                else
                    steps = 8
                end
            end

            -- Subdivide straight segments where occlusion or near fade crosses them.
            if (occFn or nearFn) and steps < 8 then
                local m1 = evalMask(p1.s, p1.dh)
                local m2 = evalMask(p2.s, p2.dh)
                local sMid = (p1.s and p2.s) and ((p1.s + p2.s) * 0.5) or nil
                local dhMid = (p1.dh and p2.dh) and ((p1.dh + p2.dh) * 0.5) or nil
                local mM = evalMask(sMid, dhMid)
                if math.abs(m1 - m2) > 0.02 or math.abs(m1 - mM) > 0.02 or math.abs(m2 - mM) > 0.02 then
                    steps = 8
                end
            end

            local pb1, pb2 = p1.pb or 0.0, p2.pb or 0.0
            local s1, s2 = p1.s, p2.s
            local dh1, dh2 = p1.dh, p2.dh
            for step = 1, steps do
                local t = step / steps
                local mt = 1.0 - t
                local nx = mt*mt*mt*p1.x + 3*mt*mt*t*c1x + 3*mt*t*t*c2x + t*t*t*p2.x
                local ny = mt*mt*mt*p1.y + 3*mt*mt*t*c1y + 3*mt*t*t*c2y + t*t*t*p2.y
                local prev = poly[#poly]
                local ddx, ddy = nx - prev.x, ny - prev.y
                -- Always keep endpoint; skip sub-pixel vertices that destabilize miter normals.
                if (ddx * ddx + ddy * ddy) >= 1.44 or (k == m - 1 and step == steps) then
                    local sVal = (s1 and s2) and lerp(s1, s2, t) or nil
                    local dhVal = (dh1 and dh2) and lerp(dh1, dh2, t) or nil
                    poly[#poly + 1] = {
                        x  = nx,
                        y  = ny,
                        d  = lerp(p1.d, p2.d, t),
                        a  = lerp(p1.a, p2.a, t) * evalMask(sVal, dhVal),
                        pb = lerp(pb1, pb2, t),
                    }
                end
            end
        end
    end

    local n = #poly
    if n < 2 then return nil end

    for i = 1, n do
        local nx, ny, mScale = 0.0, -1.0, 1.0
        if i == 1 then
            local dx, dy = poly[2].x - poly[1].x, poly[2].y - poly[1].y
            local l = math.sqrt(dx * dx + dy * dy)
            if l > 1e-4 then nx, ny = -dy / l, dx / l end
        elseif i == n then
            local dx, dy = poly[n].x - poly[n - 1].x, poly[n].y - poly[n - 1].y
            local l = math.sqrt(dx * dx + dy * dy)
            if l > 1e-4 then nx, ny = -dy / l, dx / l end
        else
            local e1x, e1y = poly[i].x - poly[i - 1].x, poly[i].y - poly[i - 1].y
            local l1 = math.sqrt(e1x * e1x + e1y * e1y)
            local e2x, e2y = poly[i + 1].x - poly[i].x, poly[i + 1].y - poly[i].y
            local l2 = math.sqrt(e2x * e2x + e2y * e2y)
            if l1 > 1e-4 then e1x, e1y = e1x / l1, e1y / l1 else e1x, e1y = 1.0, 0.0 end
            if l2 > 1e-4 then e2x, e2y = e2x / l2, e2y / l2 else e2x, e2y = e1x, e1y end
            local n1x, n1y = -e1y, e1x
            local n2x, n2y = -e2y, e2x
            local bx, by = n1x + n2x, n1y + n2y
            local bl = math.sqrt(bx * bx + by * by)
            if bl > 1e-4 then
                bx, by = bx / bl, by / bl
                local denom = bx * n1x + by * n1y
                mScale = (denom > 0.50) and math.min(1.0 / denom, 1.45) or 1.25
                nx, ny = bx, by
            else
                nx, ny = n1x, n1y
            end
        end
        poly[i].nx = nx * mScale
        poly[i].ny = ny * mScale
    end

    return poly
end

local function segIntersect2D(ax, ay, bx, by, cx, cy, dx, dy)
    local r1x, r1y = bx - ax, by - ay
    local r2x, r2y = dx - cx, dy - cy
    local denom = r1x * r2y - r1y * r2x
    if math.abs(denom) < 1e-5 then return nil end
    local qpx, qpy = cx - ax, cy - ay
    local t = (qpx * r2y - qpy * r2x) / denom
    local u = (qpx * r1y - qpy * r1x) / denom
    if t >= -0.05 and t <= 1.05 and u >= -0.05 and u <= 1.05 then
        t = clamp(t, 0.0, 1.0)
        return ax + r1x * t, ay + r1y * t
    end
    return nil
end

-- Collapses parallel-curve swallowtail loops on an offset strip edge (ex, ey) to the
-- incoming/outgoing edge intersection so tight inner corners do not fold into bowties.
local function collapseSwallowtails(poly, ex, ey)
    local n = #poly
    if n < 3 then return end
    local i = 1
    while i <= n - 1 do
        local tx = poly[i + 1].x - poly[i].x
        local ty = poly[i + 1].y - poly[i].y
        if (ex[i + 1] - ex[i]) * tx + (ey[i + 1] - ey[i]) * ty < 0.0 then
            local s = i
            local e = i + 1
            while e < n do
                local ntx = poly[e + 1].x - poly[e].x
                local nty = poly[e + 1].y - poly[e].y
                if (ex[e + 1] - ex[e]) * ntx + (ey[e + 1] - ey[e]) * nty < 0.0 then
                    e = e + 1
                else
                    break
                end
            end
            local maxWin = 24
            local loMin = math.max(1, s - maxWin)
            local hiMax = math.min(n - 1, e + maxWin)
            local bestA, bestB, mx, my = nil, nil, nil, nil
            local bestDist = 1e9
            for a = s - 1, loMin, -1 do
                local da = (s - 1) - a
                if da >= bestDist then break end
                for b = e, hiMax do
                    local dSum = da + (b - e)
                    if dSum >= bestDist then break end
                    local ix, iy = segIntersect2D(ex[a], ey[a], ex[a + 1], ey[a + 1], ex[b], ey[b], ex[b + 1], ey[b + 1])
                    if ix then
                        bestA, bestB, mx, my = a, b, ix, iy
                        bestDist = dSum
                        break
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
end

local function drawMiteredStrip(list, poly, rgb, widthAtVertexFn, alphaAtVertexFn)
    local n = #poly
    if n < 2 then return end

    local lx, ly, rx, ry = {}, {}, {}, {}
    local hws, colA = {}, {}
    for i = 1, n do
        local p = poly[i]
        local hw = widthAtVertexFn(p) * 0.5
        if hw < 0.05 then hw = 0.0 end
        hws[i] = hw
        lx[i] = p.x + p.nx * hw
        ly[i] = p.y + p.ny * hw
        rx[i] = p.x - p.nx * hw
        ry[i] = p.y - p.ny * hw
        colA[i] = alphaAtVertexFn(p)
    end

    collapseSwallowtails(poly, lx, ly)
    collapseSwallowtails(poly, rx, ry)

    local track = Perf.enabled
    local emitted = 0
    for i = 1, n - 1 do
        local a = (colA[i] + colA[i + 1]) * 0.5
        if a > 0.004 and (hws[i] > 0.05 or hws[i + 1] > 0.05) then
            local col = abgr(rgb, a)
            if col ~= 0 then
                local dlx, dly = lx[i + 1] - lx[i], ly[i + 1] - ly[i]
                local drx, dry = rx[i + 1] - rx[i], ry[i + 1] - ry[i]
                local sameL = (dlx * dlx + dly * dly) < 0.04
                local sameR = (drx * drx + dry * dry) < 0.04
                if sameL and sameR then
                    -- Collapsed zero-area segment
                elseif sameR then
                    ImGui.ImDrawListAddTriangleFilled(list,
                        lx[i], ly[i], rx[i], ry[i], lx[i + 1], ly[i + 1], col)
                    if track then emitted = emitted + 1 end
                elseif sameL then
                    ImGui.ImDrawListAddTriangleFilled(list,
                        lx[i], ly[i], rx[i], ry[i], rx[i + 1], ry[i + 1], col)
                    if track then emitted = emitted + 1 end
                else
                    ImGui.ImDrawListAddQuadFilled(list,
                        lx[i], ly[i], rx[i], ry[i],
                        rx[i + 1], ry[i + 1], lx[i + 1], ly[i + 1], col)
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
local function drawFilamentPoly(list, poly, rgb, widthAtVertexFn, alphaAtVertexFn)
    local n = #poly
    if n < 2 then return end

    local maxW = 0.0
    for i = 1, n do
        local w = widthAtVertexFn(poly[i])
        if w > maxW then maxW = w end
    end
    if maxW <= 0.1 then return end

    if maxW > 2.4 then
        drawMiteredStrip(list, poly, rgb, widthAtVertexFn, alphaAtVertexFn)
        return
    end

    local track = Perf.enabled
    local emitted = 0
    for i = 1, n - 1 do
        local p1, p2 = poly[i], poly[i + 1]
        local a = (alphaAtVertexFn(p1) + alphaAtVertexFn(p2)) * 0.5
        local w = (widthAtVertexFn(p1) + widthAtVertexFn(p2)) * 0.5
        if a > 0.004 and w > 0.1 then
            local col = abgr(rgb, a)
            if col ~= 0 then
                ImGui.ImDrawListAddLine(list, p1.x, p1.y, p2.x, p2.y, col, w)
                if track then emitted = emitted + 1 end
            end
        end
    end
    if track and emitted > 0 then
        Perf.curDrawOps = Perf.curDrawOps + emitted
    end
end

local function evalOccMult(s, intervals, fade, ghostMult)
    if not intervals or #intervals == 0 then return 1.0 end
    local minDist = 1e9
    for k = 1, #intervals do
        local iv = intervals[k]
        if s >= iv[1] and s <= iv[2] then
            return ghostMult
        elseif s < iv[1] then
            local d = iv[1] - s
            if d < minDist then minDist = d end
            break
        else
            local d = s - iv[2]
            if d < minDist then minDist = d end
        end
    end
    if fade <= 0.01 or minDist >= fade then
        return 1.0
    end
    return ghostMult + (1.0 - ghostMult) * smoothstep(0.0, fade, minDist)
end

-- Projects 3D world samples into on-screen runs with near-plane clipping.
-- In hard-cut occlusion mode (fade == 0), splits runs at occMap bisected edge fractions.
local function projectPointRuns(view, pts, alphas, pulseBlends, occMap, ghostMult, samples, refPos)
    local runs = {}
    local curr = nil
    local n = samples and #samples or #alphas
    local occEdges = occMap and occMap.edges or nil
    local origin = refPos or view.origin

    local function flush()
        if curr and #curr >= 2 then
            runs[#runs + 1] = curr
        end
        curr = nil
    end

    local function pushSegment(p0, p1, a0, a1, pb0, pb1, s0, s1, idx0, idx1)
        if not (p0 and p1) or (a0 <= 0.008 and a1 <= 0.008) then
            flush()
            return
        end
        local ca, cb = World.clipSegment(view, p0, p1)
        if not (ca and cb) then
            flush()
            return
        end
        local x1, y1, d1, ok1 = World.project(view, ca)
        local x2, y2, d2, ok2 = World.project(view, cb)
        if not (x1 and x2 and (ok1 or ok2)) then
            flush()
            return
        end
        local sa, sb = s0, s1
        if s0 and s1 and (ca ~= p0 or cb ~= p1) then
            local dx, dy, dz = p1.x - p0.x, p1.y - p0.y, p1.z - p0.z
            local len2 = dx * dx + dy * dy + dz * dz
            if len2 > 1e-6 then
                if ca ~= p0 then
                    local ta = clamp(((ca.x - p0.x) * dx + (ca.y - p0.y) * dy + (ca.z - p0.z) * dz) / len2, 0.0, 1.0)
                    sa = lerp(s0, s1, ta)
                end
                if cb ~= p1 then
                    local tb = clamp(((cb.x - p0.x) * dx + (cb.y - p0.y) * dy + (cb.z - p0.z) * dz) / len2, 0.0, 1.0)
                    sb = lerp(s0, s1, tb)
                end
            end
        end
        local dx1, dy1 = ca.x - origin.x, ca.y - origin.y
        local dx2, dy2 = cb.x - origin.x, cb.y - origin.y
        local dh1 = math.sqrt(dx1 * dx1 + dy1 * dy1)
        local dh2 = math.sqrt(dx2 * dx2 + dy2 * dy2)
        local clippedStart = (ca ~= p0)
        if not curr or clippedStart then
            flush()
            curr = { { x = x1, y = y1, d = d1, a = a0, pb = pb0, s = sa, dh = dh1, idx = idx0 } }
        end
        curr[#curr + 1] = { x = x2, y = y2, d = d2, a = a1, pb = pb1, s = sb, dh = dh2, idx = idx1 }
        if cb ~= p1 then
            flush()
        end
    end

    for i = 1, n - 1 do
        local a0, a1 = alphas[i], alphas[i + 1]
        if a0 > 0.008 or a1 > 0.008 then
            local p0, p1 = pts[i], pts[i + 1]
            local pb0 = pulseBlends and pulseBlends[i] or 0.0
            local pb1 = pulseBlends and pulseBlends[i + 1] or 0.0
            local s0 = samples and samples[i] and samples[i].s or nil
            local s1 = samples and samples[i + 1] and samples[i + 1].s or nil
            local tEdge = occEdges and occEdges[i] or nil
            if tEdge and p0 and p1 then
                local occ0 = occMap[i] == true
                local occ1 = occMap[i + 1] == true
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
                    local pEdge = {
                        x = lerp(p0.x, p1.x, tEdge),
                        y = lerp(p0.y, p1.y, tEdge),
                        z = lerp(p0.z, p1.z, tEdge),
                    }
                    if a0 > 0.008 or aBefore > 0.008 then
                        pushSegment(p0, pEdge, a0, aBefore, pb0, pbEdge, s0, sEdge, i, i)
                    end
                    flush()
                    if aAfter > 0.008 or a1 > 0.008 then
                        pushSegment(pEdge, p1, aAfter, a1, pbEdge, pb1, sEdge, s1, i + 1, i + 1)
                    end
                else
                    pushSegment(p0, p1, a0, a1, pb0, pb1, s0, s1, i, i + 1)
                end
            else
                pushSegment(p0, p1, a0, a1, pb0, pb1, s0, s1, i, i + 1)
            end
        else
            flush()
        end
    end
    flush()
    return runs
end

-- Draws Core (center line), Shell (concentric glow strips), and Ribbon (twin outer rails),
-- blending per-sample between steady-state and pulse masks.
function Render.drawSplineBeam(list, view, samples, opts)
    local n = #samples
    if n < 2 or not opts or not opts.profile then return end

    local rgb = opts.rgb
    local zOffset = opts.zOffset or 0.0
    local steadyMaskFn = opts.steadyMaskFn
    local pulseMaskFn = opts.pulseMaskFn
    local occlusionMap = opts.occlusionMap
    local cfg = opts.cfg
    local profile = opts.profile
    local isDriving = opts.isDriving
    local lumBoost = opts.lumBoost
    local alphaMult = opts.alphaMult
    local playerPos = opts.playerPos
    local speed = opts.speed

    local expMult = clamp(lumBoost or 1.0, 0.5, 1.65)
    local visMult = clamp(alphaMult == nil and 1.0 or alphaMult, 0.0, 1.0)
    if visMult <= 0.005 then return end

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

    local wantCore   = (sCoreW > 0.01 and sCoreL > 0.01) or (pCoreW > 0.01 and pCoreL > 0.01)
    local wantShell  = (sShellW > 0.01 and sShellL > 0.01) or (pShellW > 0.01 and pShellL > 0.01)
    local wantRibbon = (sRibW > 0.01 and sRibL > 0.01) or (pRibW > 0.01 and pRibL > 0.01)
    if not (wantCore or wantShell or wantRibbon) then return end

    local opBoost = 1.0 + math.max(0.0, expMult - 1.0) * 0.35
    local masterOp = clamp((cfg.opacity or 0.88) * opBoost, 0.0, 1.0) * visMult
    local ghostMult = cfg.occlusionMode == "ghost" and (cfg.ghostAlpha or 0.16) or 0.0
    local pxScale = view.h / (2.0 * view.tanHalfFov)
    local refWorld = isDriving and 0.42 or 0.15

    local ignoreNear = (cfg.ignoreNearFade == true)
    local nearMax = isDriving and 100.0 or 30.0
    local effOffset = ignoreNear and 0.0 or Config.effectiveNearOffset(profile, isDriving, speed or 0.0)
    local sepFades = (profile.separateLayerFades == true)
    local sharedNear = clamp(profile.nearFade == nil and 0.0 or profile.nearFade, 0.0, nearMax)
    local coreNear  = ignoreNear and 0.0 or (sepFades and clamp(profile.coreNearFade == nil and sharedNear or profile.coreNearFade, 0.0, nearMax) or sharedNear)
    local shellNear = ignoreNear and 0.0 or (sepFades and clamp(profile.shellNearFade == nil and sharedNear or profile.shellNearFade, 0.0, nearMax) or sharedNear)
    local ribNear   = ignoreNear and 0.0 or (sepFades and clamp(profile.ribbonNearFade == nil and sharedNear or profile.ribbonNearFade, 0.0, nearMax) or sharedNear)

    -- Horizontal clearance from V: 0% visibility up to effOffset, then linear ramp over nf meters.
    local function makeNearFn(nf)
        if ignoreNear then return nil end
        if effOffset <= 0.01 and nf <= 0.05 then
            return function(dh) return smoothstep(0.10, 0.45, dh) end
        end
        local ramp = (nf <= 0.05) and 0.45 or nf
        return function(dh) return smoothstep(effOffset, effOffset + ramp, dh) end
    end
    local coreNearFn  = makeNearFn(coreNear)
    local shellNearFn = (math.abs(shellNear - coreNear) < 1e-3) and coreNearFn or makeNearFn(shellNear)
    local ribNearFn   = (math.abs(ribNear - coreNear) < 1e-3) and coreNearFn
        or ((math.abs(ribNear - shellNear) < 1e-3) and shellNearFn or makeNearFn(ribNear))

    -- World-locked pulse waves freeze their startArc at spawn so moving toward a pulse does not
    -- push its leading edge ahead of V; keep only a small body/bumper clip right at playerPos.
    local hasWorldPulse = (type(pulseMaskFn) == "table" and pulseMaskFn.worldLocked == true)
    local chassisNearFn = nil
    if not ignoreNear then
        if isDriving and effOffset > 0.45 then
            local cHi = math.min(effOffset, 3.5)
            local cLo = math.min(cHi * 0.55, 2.0)
            chassisNearFn = function(dh) return smoothstep(cLo, cHi, dh) end
        else
            chassisNearFn = function(dh) return smoothstep(0.10, 0.45, dh) end
        end
    end

    local coreSteadyFn, shellSteadyFn, ribSteadyFn
    if type(steadyMaskFn) == "table" then
        coreSteadyFn = steadyMaskFn.core
        shellSteadyFn = steadyMaskFn.shell
        ribSteadyFn = steadyMaskFn.ribbon
    else
        coreSteadyFn = steadyMaskFn
        shellSteadyFn = steadyMaskFn
        ribSteadyFn = steadyMaskFn
    end

    local corePulseFn, shellPulseFn, ribPulseFn
    if type(pulseMaskFn) == "table" then
        corePulseFn = pulseMaskFn.core
        shellPulseFn = pulseMaskFn.shell
        ribPulseFn = pulseMaskFn.ribbon
    else
        corePulseFn = pulseMaskFn
        shellPulseFn = pulseMaskFn
        ribPulseFn = pulseMaskFn
    end

    local centers = {}
    local coreAlphas = wantCore and {} or nil
    local corePulseBlends = wantCore and {} or nil
    local shellAlphas = wantShell and {} or nil
    local shellPulseBlends = wantShell and {} or nil
    local ribAlphas = wantRibbon and {} or nil
    local ribPulseBlends = wantRibbon and {} or nil
    local leftRail = wantRibbon and {} or nil
    local rightRail = wantRibbon and {} or nil
    local anyCore, anyShell, anyRib = false, false, false
    local sameCenterMask = (corePulseFn == shellPulseFn) and (coreSteadyFn == shellSteadyFn)
        and ((not hasWorldPulse) or (coreNearFn == shellNearFn))
    local ribMatchesCore = (ribPulseFn == corePulseFn) and (ribSteadyFn == coreSteadyFn)
        and ((not hasWorldPulse) or (ribNearFn == coreNearFn))
    local ribMatchesShell = (ribPulseFn == shellPulseFn) and (ribSteadyFn == shellSteadyFn)
        and ((not hasWorldPulse) or (ribNearFn == shellNearFn))

    local function evalLayer(sm, pm, occ)
        local wSteady = sm * (1.0 - pm)
        local effVis = wSteady + pm -- smooth union: sm when pm=0, 1 when pm=1, pm when sm=0
        if effVis > 0.008 then
            local a = effVis * masterOp * occ
            if a > 0.008 then
                return a, pm / effVis
            end
        end
        return 0.0, 0.0
    end

    local refPos = playerPos or view.origin
    local activeOcc = (cfg.occlusionMode ~= "off") and occlusionMap or nil
    local occIntervals = activeOcc and activeOcc.intervals or nil
    local occFade = clamp(cfg.occlusionFade == nil and 0.65 or cfg.occlusionFade, 0.0, 2.5)
    local useSmoothOcc = (occIntervals ~= nil and #occIntervals > 0 and occFade > 0.01)
    local occFn = useSmoothOcc and function(sVal)
        return evalOccMult(sVal, occIntervals, occFade, ghostMult)
    end or nil
    local occEdges = (not useSmoothOcc and activeOcc) and activeOcc.edges or nil

    for i = 1, n do
        local s = samples[i]
        local occ = useSmoothOcc and 1.0 or ((activeOcc and activeOcc[i]) and ghostMult or 1.0)
        local onOccEdge = occEdges ~= nil and (occEdges[i] ~= nil or occEdges[i - 1] ~= nil)
        local cz = s.z + zOffset
        local needCenter = false
        local sdh = nil
        if hasWorldPulse and (not ignoreNear) then
            local sdx, sdy = s.x - refPos.x, s.y - refPos.y
            sdh = math.sqrt(sdx * sdx + sdy * sdy)
        end

        local rawSmC = coreSteadyFn and coreSteadyFn(s) or 0.0
        local smC = (hasWorldPulse and coreNearFn and sdh and rawSmC > 0.0) and (rawSmC * coreNearFn(sdh)) or rawSmC
        local ca, cpb = 0.0, 0.0
        if wantCore then
            local pmC = corePulseFn and corePulseFn(s) or 0.0
            ca, cpb = evalLayer(smC, pmC, occ)
            coreAlphas[i] = ca
            corePulseBlends[i] = cpb
            if ca > 0.0 then anyCore = true; needCenter = true elseif onOccEdge then needCenter = true end
        end

        local rawSmS = (shellSteadyFn == coreSteadyFn) and rawSmC or (shellSteadyFn and shellSteadyFn(s) or 0.0)
        local smS = (hasWorldPulse and shellNearFn and sdh and rawSmS > 0.0) and (rawSmS * shellNearFn(sdh)) or rawSmS
        if wantShell then
            local sa, spb
            if sameCenterMask and wantCore then
                sa, spb = ca, cpb
            else
                local pmS = shellPulseFn and shellPulseFn(s) or 0.0
                sa, spb = evalLayer(smS, pmS, occ)
            end
            shellAlphas[i] = sa
            shellPulseBlends[i] = spb
            if sa > 0.0 then anyShell = true; needCenter = true elseif onOccEdge then needCenter = true end
        end

        if needCenter then
            centers[i] = { x = s.x, y = s.y, z = cz }
        end

        if wantRibbon then
            local ra, rpb
            if ribMatchesCore and wantCore then
                ra, rpb = ca, cpb
            elseif ribMatchesShell and wantShell then
                ra, rpb = shellAlphas[i], shellPulseBlends[i]
            else
                local rawSmR
                if ribSteadyFn == coreSteadyFn then
                    rawSmR = rawSmC
                elseif ribSteadyFn == shellSteadyFn then
                    rawSmR = rawSmS
                else
                    rawSmR = ribSteadyFn and ribSteadyFn(s) or 0.0
                end
                local smR = (hasWorldPulse and ribNearFn and sdh and rawSmR > 0.0) and (rawSmR * ribNearFn(sdh)) or rawSmR
                local pmR = ribPulseFn and ribPulseFn(s) or 0.0
                ra, rpb = evalLayer(smR, pmR, occ)
            end
            ribAlphas[i] = ra
            ribPulseBlends[i] = rpb
            if ra > 0.0 or onOccEdge then
                if ra > 0.0 then anyRib = true end
                local rx, ry = sideVector(samples, i)
                local rad = lerp(sRibR, pRibR, rpb)
                leftRail[i]  = { x = s.x - rx * rad, y = s.y - ry * rad, z = cz }
                rightRail[i] = { x = s.x + rx * rad, y = s.y + ry * rad, z = cz }
            end
        end
    end

    if not (anyCore or anyShell or anyRib) then return end

    local corePolyNearFn  = hasWorldPulse and chassisNearFn or coreNearFn
    local shellPolyNearFn = hasWorldPulse and chassisNearFn or shellNearFn
    local ribPolyNearFn   = hasWorldPulse and chassisNearFn or ribNearFn

    local hardOcc = (not useSmoothOcc) and activeOcc or nil
    local function buildPolys(pts, alphas, blends, nearFn)
        local runs = projectPointRuns(view, pts, alphas, blends, hardOcc, ghostMult, samples, refPos)
        local out = {}
        for idx = 1, #runs do
            local poly = buildDenseBezierPolyline(runs[idx], occFn, nearFn)
            if poly then out[#out + 1] = poly end
        end
        return out
    end

    local corePolys = anyCore and buildPolys(centers, coreAlphas, corePulseBlends, corePolyNearFn) or nil
    local shellPolys
    if anyShell then
        if sameCenterMask and corePolyNearFn == shellPolyNearFn and corePolys then
            shellPolys = corePolys
        else
            shellPolys = buildPolys(centers, shellAlphas, shellPulseBlends, shellPolyNearFn)
        end
    end

    local function perspPx(depth, vis)
        local ca = clamp(vis, 0.0, 1.0)
        return (refWorld * pxScale / math.max(1.2, depth)) * (0.24 + 0.76 * ca)
    end

    -- Shell: 5 concentric mitered quad strips
    if shellPolys and #shellPolys > 0 then
        local shellLayers = {
            { wFrac = 1.00, aWeight = 0.055 },
            { wFrac = 0.76, aWeight = 0.072 },
            { wFrac = 0.56, aWeight = 0.090 },
            { wFrac = 0.38, aWeight = 0.110 },
            { wFrac = 0.22, aWeight = 0.130 },
        }
        local shellMaxPx = isDriving and 26.0 or 14.0
        local shellMinPx = isDriving and 2.4 or 1.8
        local shellRgb = brighten(rgb, 0.04)

        for _, layer in ipairs(shellLayers) do
            local wFrac = layer.wFrac
            local aWeight = layer.aWeight
            local function shellW(p)
                local wParam = lerp(sShellW, pShellW, p.pb)
                if wParam <= 0.01 then return 0.0 end
                local base = clamp(perspPx(p.d, p.a) * 0.85, shellMinPx, shellMaxPx)
                return clamp(base * wParam * wFrac, 0.0, shellMaxPx * 1.8 * wFrac)
            end
            local function shellA(p)
                local wParam = lerp(sShellW, pShellW, p.pb)
                local lParam = lerp(sShellL, pShellL, p.pb)
                if wParam <= 0.01 or lParam <= 0.01 then return 0.0 end
                local wFade = smoothstep(0.0, 0.25, wParam)
                -- Cap each concentric layer at 0.22 alpha so layer seams stay hidden.
                return clamp(p.a * aWeight * wFade * lParam, 0.0, 0.22)
            end
            for _, poly in ipairs(shellPolys) do
                drawMiteredStrip(list, poly, shellRgb, shellW, shellA)
            end
        end
    end

    -- Core: center line (+ white-hot inner line when luminosity > 1.0)
    if corePolys and #corePolys > 0 then
        local maxLum = math.max(sCoreL, pCoreL)
        local maxOver = math.max(0.0, maxLum - 1.0)
        local coreRgb = brighten(rgb, clamp(0.14 + maxOver * 0.65, 0.14, 0.85))
        local hotRgb = maxOver > 0.02 and brighten(rgb, clamp(0.62 + maxOver * 0.45, 0.62, 0.96)) or nil
        local coreLo = isDriving and 0.95 or 0.75
        local coreHi = isDriving and 2.80 or 2.15

        local function coreW(p)
            local wParam = lerp(sCoreW, pCoreW, p.pb)
            if wParam <= 0.01 then return 0.0 end
            local base = clamp(perspPx(p.d, p.a) * 0.115, coreLo, coreHi)
            return clamp(base * wParam, 0.45 * math.min(1.0, wParam), 11.0)
        end
        local function coreA(p)
            local wParam = lerp(sCoreW, pCoreW, p.pb)
            local lParam = lerp(sCoreL, pCoreL, p.pb)
            if wParam <= 0.01 or lParam <= 0.01 then return 0.0 end
            return clamp(p.a * 0.95 * math.min(1.0, lParam), 0.0, 1.0)
        end

        for _, poly in ipairs(corePolys) do
            drawFilamentPoly(list, poly, coreRgb, coreW, coreA)
        end

        if hotRgb then
            local function hotW(p)
                local w = coreW(p)
                return w > 0.2 and math.max(0.75, w * 0.50) or 0.0
            end
            local function hotA(p)
                local lParam = lerp(sCoreL, pCoreL, p.pb)
                local ov = math.max(0.0, lParam - 1.0)
                if ov <= 0.02 then return 0.0 end
                return clamp(p.a * ov * 1.35, 0.0, 0.94)
            end
            for _, poly in ipairs(corePolys) do
                drawFilamentPoly(list, poly, hotRgb, hotW, hotA)
            end
        end
    end

    -- Ribbon: twin outer rails
    if anyRib then
        local maxRibOver = math.max(0.0, math.max(sRibL, pRibL) - 1.0)
        local ribCoreRgb = brighten(rgb, clamp(0.12 + maxRibOver * 0.60, 0.12, 0.82))
        local ribLo = isDriving and 0.72 or 0.58
        local ribHi = isDriving and 2.10 or 1.55

        local function ribCoreW(p)
            local wParam = lerp(sRibW, pRibW, p.pb)
            if wParam <= 0.01 then return 0.0 end
            local base = clamp(perspPx(p.d, p.a) * 0.085, ribLo, ribHi)
            return clamp(base * wParam, 0.45 * math.min(1.0, wParam), 8.5)
        end
        local function ribGlowW(p)
            local w = ribCoreW(p)
            return w > 0.1 and (w * 2.4) or 0.0
        end
        local function ribGlowA(p)
            local wParam = lerp(sRibW, pRibW, p.pb)
            local lParam = lerp(sRibL, pRibL, p.pb)
            if wParam <= 0.01 or lParam <= 0.01 then return 0.0 end
            return clamp(p.a * 0.11 * lParam, 0.0, 0.20)
        end
        local function ribCoreA(p)
            local wParam = lerp(sRibW, pRibW, p.pb)
            local lParam = lerp(sRibL, pRibL, p.pb)
            if wParam <= 0.01 or lParam <= 0.01 then return 0.0 end
            return clamp(p.a * 0.62 * lParam, 0.0, 0.96)
        end

        local lPolys = buildPolys(leftRail, ribAlphas, ribPulseBlends, ribPolyNearFn)
        local rPolys = buildPolys(rightRail, ribAlphas, ribPulseBlends, ribPolyNearFn)
        for _, poly in ipairs(lPolys) do
            drawMiteredStrip(list, poly, rgb, ribGlowW, ribGlowA)
            drawFilamentPoly(list, poly, ribCoreRgb, ribCoreW, ribCoreA)
        end
        for _, poly in ipairs(rPolys) do
            drawMiteredStrip(list, poly, rgb, ribGlowW, ribGlowA)
            drawFilamentPoly(list, poly, ribCoreRgb, ribCoreW, ribCoreA)
        end
    end
end

-- Alpha profile for a turn-only ribbon centered on maneuver.s (spanning both bends for S-curves)
function Render.makeTurnAlphaFn(maneuver, leadIn, leadOut, masterAlpha)
    local sEndApex = maneuver.sEndApex or maneuver.s
    local sStart = math.max(0.0, maneuver.s - leadIn)
    local sEnd = sEndApex + leadOut
    local spanIn = math.max(1.0, maneuver.s - sStart)
    local spanOut = math.max(1.0, sEnd - sEndApex)
    local fadeInBand = spanIn * 0.42
    local fadeOutBand = spanOut * 0.48
    local midApex = (maneuver.s + sEndApex) * 0.5
    local apexSpan = math.max(spanIn * 0.35, (sEndApex - maneuver.s) * 0.65)

    return function(sample)
        local s = sample.s
        if s < sStart or s > sEnd then return 0.0 end
        local aIn = smoothstep(sStart, sStart + fadeInBand, s)
        local aOut = 1.0 - smoothstep(sEnd - fadeOutBand, sEnd, s)
        local apexBoost = 0.85 + 0.15 * math.exp(-((s - midApex) / apexSpan) ^ 2)
        return masterAlpha * aIn * aOut * apexBoost
    end
end

-- Far horizon and endpoint taper; near fade is applied per-layer in drawSplineBeam.
local function makeSteadyHorizonMaskFn(farDist, totalDist, isDriving)
    local h = math.max(3.0, farDist or (isDriving and 90.0 or 28.0))
    local endCap = (totalDist and totalDist > 0.0) and totalDist or h
    local farBand = clamp(h * 0.24, 2.0, 25.0)
    local endFadeLen = isDriving and 3.0 or 1.2
    local backFade = isDriving and 3.0 or 1.2

    return function(sample)
        local s = sample.s
        if s < -backFade or s > h or s > endCap then return 0.0 end
        local back = (s < 0.0) and smoothstep(-backFade, 0.0, s) or 1.0
        local farH = 1.0 - smoothstep(math.max(0.0, h - farBand), h, s)
        local farEnd = 1.0
        if endCap < h then
            farEnd = 1.0 - smoothstep(math.max(0.0, endCap - endFadeLen), endCap, s)
        end
        return back * math.min(farH, farEnd)
    end
end

function Render.makeLayerSteadyMasks(profile, totalDist, isDriving)
    if not profile then return nil end
    local defFar = isDriving and 90.0 or 28.0
    local sharedFar = profile.farFade or defFar
    if not profile.separateLayerFades then
        return makeSteadyHorizonMaskFn(sharedFar, totalDist, isDriving)
    end
    local fCore  = profile.coreFarFade or sharedFar
    local fShell = profile.shellFarFade or sharedFar
    local fRib   = profile.ribbonFarFade or sharedFar

    local fnCore = makeSteadyHorizonMaskFn(fCore, totalDist, isDriving)
    local fnShell = (math.abs(fShell - fCore) < 1e-3) and fnCore or makeSteadyHorizonMaskFn(fShell, totalDist, isDriving)
    local fnRib
    if math.abs(fRib - fCore) < 1e-3 then
        fnRib = fnCore
    elseif math.abs(fRib - fShell) < 1e-3 then
        fnRib = fnShell
    else
        fnRib = makeSteadyHorizonMaskFn(fRib, totalDist, isDriving)
    end
    return { core = fnCore, shell = fnShell, ribbon = fnRib }
end

-- Per-sample pulse energy [0..1] across concurrent waves.
-- Waves anchored to the current route use world-locked sample.arc so their trails stay fixed on the road.
local function makeMultiPulseMaskFn(waves, decayTime, defaultStartS, route, nearFade, isCallout)
    if not waves or #waves == 0 then return nil end
    local D = math.max(0.12, decayTime or 1.2)
    local fallbackStart = defaultStartS or 0.5
    local ramp = (route ~= nil and not isCallout) and ((nearFade and nearFade > 0.05) and nearFade or 0.45) or 0.0

    return function(sample)
        local s = sample.s
        if s < -0.5 then return 0.0 end
        local best = 0.0

        for i = 1, #waves do
            local w = waves[i]
            local worldLocked = (route ~= nil and w.route == route and w.startArc ~= nil and sample.arc ~= nil)
            local coord, startC, reachC
            if worldLocked then
                coord = sample.arc
                startC = isCallout and (w.originArc or w.startArc) or w.startArc
                reachC = w.reachArc or (startC + w.reach)
            else
                coord = s
                startC = isCallout and 0.0 or (w.startS or fallbackStart)
                reachC = w.reach
            end

            if (not worldLocked or coord >= startC) and coord <= reachC then
                local v = math.max(2.0, w.speed)
                local frontC = startC + w.elapsed * v
                local span = math.max(1.0, reachC - startC)
                local leadLen = clamp(v * 0.042, 1.4, math.min(10.0, span * 0.08))
                local env = 0.0
                if coord <= frontC then
                    local tHit = math.max(0.0, (coord - startC) / v)
                    local age = w.elapsed - tHit
                    if age >= 0.0 and age < D then
                        env = 1.0 - smoothstep(0.0, D, age)
                    end
                else
                    local ahead = coord - frontC
                    if ahead < leadLen then
                        env = math.exp(-((ahead / (leadLen * 0.42)) ^ 2))
                    end
                end
                if env > 0.004 then
                    local near = (ramp > 0.0) and smoothstep(startC, startC + ramp, coord) or 1.0
                    local far = 1.0 - smoothstep(reachC - span * 0.18, reachC, coord)
                    local spawn = smoothstep(0.0, 0.06, w.elapsed)
                    local val = env * near * far * spawn
                    if val > best then best = val end
                end
            end
        end

        return best
    end
end

function Render.makeLayerPulseMasks(waves, profile, defaultStartS, route, isDriving)
    if not waves or #waves == 0 or not profile then return nil end
    local sharedD = math.max(0.12, profile.pulseDecay or 1.2)
    local dCallout = math.max(0.12, profile.calloutPulseDecay or sharedD)
    local nearMax = isDriving and 100.0 or 30.0
    local sepFades = (profile.separateLayerFades == true)
    local sharedNF = clamp(profile.nearFade == nil and 0.0 or profile.nearFade, 0.0, nearMax)
    local nfCore  = sepFades and clamp(profile.coreNearFade == nil and sharedNF or profile.coreNearFade, 0.0, nearMax) or sharedNF
    local nfShell = sepFades and clamp(profile.shellNearFade == nil and sharedNF or profile.shellNearFade, 0.0, nearMax) or sharedNF
    local nfRib   = sepFades and clamp(profile.ribbonNearFade == nil and sharedNF or profile.ribbonNearFade, 0.0, nearMax) or sharedNF

    local dCore  = profile.separateLayerDecay and math.max(0.12, profile.pulseCoreDecay or sharedD) or sharedD
    local dShell = profile.separateLayerDecay and math.max(0.12, profile.pulseShellDecay or sharedD) or sharedD
    local dRib   = profile.separateLayerDecay and math.max(0.12, profile.pulseRibbonDecay or sharedD) or sharedD

    local fnCore = makeMultiPulseMaskFn(waves, dCore, defaultStartS, route, nfCore, false)
    local fnShell = (math.abs(dShell - dCore) < 1e-3 and math.abs(nfShell - nfCore) < 1e-3)
        and fnCore
        or makeMultiPulseMaskFn(waves, dShell, defaultStartS, route, nfShell, false)
    local fnRib
    if math.abs(dRib - dCore) < 1e-3 and math.abs(nfRib - nfCore) < 1e-3 then
        fnRib = fnCore
    elseif math.abs(dRib - dShell) < 1e-3 and math.abs(nfRib - nfShell) < 1e-3 then
        fnRib = fnShell
    else
        fnRib = makeMultiPulseMaskFn(waves, dRib, defaultStartS, route, nfRib, false)
    end
    local fnCallout = makeMultiPulseMaskFn(waves, dCallout, defaultStartS, route, 0.0, true)

    return {
        core = fnCore,
        shell = fnShell,
        ribbon = fnRib,
        callout = fnCallout,
        worldLocked = (route ~= nil),
    }
end

return Render

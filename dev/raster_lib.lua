-- Fast LuaJIT FFI software ImDrawList rasterizer, overdraw heatmap generator,
-- geometry invariant checker, and pixel-diff utility for KiroshiNav offline tools.
-- Renders KiroshiNav's exact 2D ImGui DrawList stream to RGBA buffers -> PPM -> PNG.

local ffi = require("ffi")

local M = {}

local math_min, math_max, math_floor, math_ceil, math_abs, math_sqrt =
    math.min, math.max, math.floor, math.ceil, math.abs, math.sqrt
local bit = require("bit")
local band, rshift = bit.band, bit.rshift

local function unpackAbgr(col)
    local c = tonumber(col) or 0
    local r = band(c, 0xFF)
    local g = band(rshift(c, 8), 0xFF)
    local b = band(rshift(c, 16), 0xFF)
    local a = band(rshift(c, 24), 0xFF)
    return r, g, b, a
end

local function isFinite(x)
    return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- Tests whether quad (x1,y1)-(x2,y2)-(x3,y3)-(x4,y4) has self-intersecting opposite edges (bowtie).
local function segCross(ax, ay, bx, by, cx, cy, dx, dy)
    local function orient(px, py, qx, qy, rx, ry)
        return (qx - px) * (ry - py) - (qy - py) * (rx - px)
    end
    local o1 = orient(ax, ay, bx, by, cx, cy)
    local o2 = orient(ax, ay, bx, by, dx, dy)
    local o3 = orient(cx, cy, dx, dy, ax, ay)
    local o4 = orient(cx, cy, dx, dy, bx, by)
    return (o1 * o2 < -1e-3) and (o3 * o4 < -1e-3)
end

local function isBowtieQuad(x1, y1, x2, y2, x3, y3, x4, y4)
    return segCross(x1, y1, x2, y2, x3, y3, x4, y4)
        or segCross(x2, y2, x3, y3, x4, y4, x1, y1)
end

-- Creates a canvas + ImGui DrawList recorder at resolution (w, h), optionally scaled by `scale`
-- (e.g. render 2560x1440 coords into a 1280x720 buffer with scale=0.5 for fast visual inspection).
function M.newCanvas(srcW, srcH, scale)
    scale = scale or 1.0
    local w = math_max(16, math_floor(srcW * scale + 0.5))
    local h = math_max(16, math_floor(srcH * scale + 0.5))
    local nPx = w * h
    local rgbF = ffi.new("float[?]", nPx * 3)
    local rgba = ffi.new("uint8_t[?]", nPx * 3)
    local wire = ffi.new("uint8_t[?]", nPx * 3)
    local ov = ffi.new("uint16_t[?]", nPx)

    local c = {
        srcW = srcW, srcH = srcH, scale = scale,
        w = w, h = h, nPx = nPx,
        rgbF = rgbF, rgba = rgba, wire = wire, ov = ov,
        stats = {
            ops = 0, quad = 0, tri = 0, line = 0, rect = 0, rect_mc = 0, text = 0,
            nanCount = 0, zeroAlpha = 0, bowtieQuads = 0, offscreen = 0,
            maxOverdraw = 0, coveredPx = 0, totalOverdrawPx = 0,
        },
    }

    -- Clear to dark Night City slate background with subtle perspective reference grid.
    function c:clear()
        for y = 0, h - 1 do
            local bgR = math_floor(10 + (y / h) * 8)
            local bgG = math_floor(13 + (y / h) * 10)
            local bgB = math_floor(19 + (y / h) * 14)
            local gridY = (y % 64 == 0)
            local row = y * w * 3
            for x = 0, w - 1 do
                local idx = row + x * 3
                local g = (gridY or (x % 64 == 0)) and 10 or 0
                rgbF[idx]     = bgR + g
                rgbF[idx + 1] = bgG + g
                rgbF[idx + 2] = bgB + g
                wire[idx]     = 8
                wire[idx + 1] = 10
                wire[idx + 2] = 14
            end
        end
        ffi.fill(ov, nPx * 2, 0)
        for k in pairs(self.stats) do self.stats[k] = 0 end
    end

    local function blendPx(px, py, r, g, b, a)
        if px < 0 or px >= w or py < 0 or py >= h or a <= 0 then return end
        local p = py * w + px
        local idx = p * 3
        local af = a * (1.0 / 255.0)
        local inv = 1.0 - af
        rgbF[idx]     = rgbF[idx]     * inv + r * af
        rgbF[idx + 1] = rgbF[idx + 1] * inv + g * af
        rgbF[idx + 2] = rgbF[idx + 2] * inv + b * af
        local o = ov[p] + 1
        ov[p] = o
        if o > c.stats.maxOverdraw then c.stats.maxOverdraw = o end
    end

    local function setWirePx(px, py, r, g, b)
        if px < 0 or px >= w or py < 0 or py >= h then return end
        local idx = (py * w + px) * 3
        wire[idx] = r
        wire[idx + 1] = g
        wire[idx + 2] = b
    end

    local function drawWireSeg(x0, y0, x1, y1, r, g, b)
        local dx, dy = x1 - x0, y1 - y0
        local steps = math_max(1, math_ceil(math_max(math_abs(dx), math_abs(dy))))
        if steps > 4000 then steps = 4000 end
        local ix, iy = dx / steps, dy / steps
        local x, y = x0, y0
        for _ = 0, steps do
            setWirePx(math_floor(x + 0.5), math_floor(y + 0.5), r, g, b)
            x = x + ix
            y = y + iy
        end
    end

    -- Exact D3D/ImGui top-left edge fill rule so shared quad diagonals and adjacent ribbon
    -- quads never double-blend or falsely inflate overdraw counts.
    local function isTopLeftEdge(x0, y0, x1, y1)
        return (y1 < y0) or (y1 == y0 and x1 > x0)
    end

    local function rasterTri(ax, ay, bx, by, cx, cy, r, g, b, a)
        local minX = math_max(0, math_floor(math_min(ax, bx, cx)))
        local maxX = math_min(w - 1, math_ceil(math_max(ax, bx, cx)))
        local minY = math_max(0, math_floor(math_min(ay, by, cy)))
        local maxY = math_min(h - 1, math_ceil(math_max(ay, by, cy)))
        if minX > maxX or minY > maxY then return end
        local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if math_abs(area) < 1e-4 then return end
        if area < 0.0 then
            bx, by, cx, cy = cx, cy, bx, by
        end
        local abx, aby = bx - ax, by - ay
        local bcx, bcy = cx - bx, cy - by
        local cax, cay = ax - cx, ay - cy
        local tl0 = isTopLeftEdge(ax, ay, bx, by)
        local tl1 = isTopLeftEdge(bx, by, cx, cy)
        local tl2 = isTopLeftEdge(cx, cy, ax, ay)
        for py = minY, maxY do
            local y = py + 0.5
            for px = minX, maxX do
                local x = px + 0.5
                local w0 = abx * (y - ay) - aby * (x - ax)
                local w1 = bcx * (y - by) - bcy * (x - bx)
                local w2 = cax * (y - cy) - cay * (x - cx)
                if (tl0 and w0 >= 0.0 or w0 > 0.0)
                    and (tl1 and w1 >= 0.0 or w1 > 0.0)
                    and (tl2 and w2 >= 0.0 or w2 > 0.0) then
                    blendPx(px, py, r, g, b, a)
                end
            end
        end
    end

    local function checkBoxOffscreen(minX, minY, maxX, maxY)
        if maxX < 0 or minX > srcW or maxY < 0 or minY > srcH then
            c.stats.offscreen = c.stats.offscreen + 1
            return true
        end
        return false
    end

    function c:addTri(x1, y1, x2, y2, x3, y3, col)
        self.stats.ops = self.stats.ops + 1
        self.stats.tri = self.stats.tri + 1
        if not (isFinite(x1) and isFinite(y1) and isFinite(x2) and isFinite(y2) and isFinite(x3) and isFinite(y3)) then
            self.stats.nanCount = self.stats.nanCount + 1
            return
        end
        local r, g, b, a = unpackAbgr(col)
        if a <= 0 then self.stats.zeroAlpha = self.stats.zeroAlpha + 1; return end
        if checkBoxOffscreen(math_min(x1, x2, x3), math_min(y1, y2, y3), math_max(x1, x2, x3), math_max(y1, y2, y3)) then
            return
        end
        local s = self.scale
        rasterTri(x1 * s, y1 * s, x2 * s, y2 * s, x3 * s, y3 * s, r, g, b, a)
        drawWireSeg(x1 * s, y1 * s, x2 * s, y2 * s, 90, 230, 255)
        drawWireSeg(x2 * s, y2 * s, x3 * s, y3 * s, 90, 230, 255)
        drawWireSeg(x3 * s, y3 * s, x1 * s, y1 * s, 90, 230, 255)
    end

    function c:addQuad(x1, y1, x2, y2, x3, y3, x4, y4, col)
        self.stats.ops = self.stats.ops + 1
        self.stats.quad = self.stats.quad + 1
        if not (isFinite(x1) and isFinite(y1) and isFinite(x2) and isFinite(y2)
            and isFinite(x3) and isFinite(y3) and isFinite(x4) and isFinite(y4)) then
            self.stats.nanCount = self.stats.nanCount + 1
            return
        end
        local r, g, b, a = unpackAbgr(col)
        if a <= 0 then self.stats.zeroAlpha = self.stats.zeroAlpha + 1; return end
        if isBowtieQuad(x1, y1, x2, y2, x3, y3, x4, y4) then
            self.stats.bowtieQuads = self.stats.bowtieQuads + 1
        end
        if checkBoxOffscreen(math_min(x1, x2, x3, x4), math_min(y1, y2, y3, y4),
            math_max(x1, x2, x3, x4), math_max(y1, y2, y3, y4)) then
            return
        end
        local s = self.scale
        local sx1, sy1, sx2, sy2, sx3, sy3, sx4, sy4 =
            x1 * s, y1 * s, x2 * s, y2 * s, x3 * s, y3 * s, x4 * s, y4 * s
        rasterTri(sx1, sy1, sx2, sy2, sx3, sy3, r, g, b, a)
        rasterTri(sx1, sy1, sx3, sy3, sx4, sy4, r, g, b, a)
        drawWireSeg(sx1, sy1, sx2, sy2, 80, 255, 160)
        drawWireSeg(sx2, sy2, sx3, sy3, 80, 255, 160)
        drawWireSeg(sx3, sy3, sx4, sy4, 80, 255, 160)
        drawWireSeg(sx4, sy4, sx1, sy1, 80, 255, 160)
    end

    function c:addLine(x1, y1, x2, y2, col, thick)
        self.stats.ops = self.stats.ops + 1
        self.stats.line = self.stats.line + 1
        if not (isFinite(x1) and isFinite(y1) and isFinite(x2) and isFinite(y2)) then
            self.stats.nanCount = self.stats.nanCount + 1
            return
        end
        local r, g, b, a = unpackAbgr(col)
        if a <= 0 then self.stats.zeroAlpha = self.stats.zeroAlpha + 1; return end
        local hw = math_max(0.5, (thick or 1.0) * 0.5)
        if checkBoxOffscreen(math_min(x1, x2) - hw, math_min(y1, y2) - hw,
            math_max(x1, x2) + hw, math_max(y1, y2) + hw) then
            return
        end
        local dx, dy = x2 - x1, y2 - y1
        local len = math_sqrt(dx * dx + dy * dy)
        if len < 1e-4 then return end
        local nx, ny = (-dy / len) * hw, (dx / len) * hw
        local s = self.scale
        local ax, ay = (x1 + nx) * s, (y1 + ny) * s
        local bx, by = (x2 + nx) * s, (y2 + ny) * s
        local cx_, cy_ = (x2 - nx) * s, (y2 - ny) * s
        local dx_, dy_ = (x1 - nx) * s, (y1 - ny) * s
        rasterTri(ax, ay, bx, by, cx_, cy_, r, g, b, a)
        rasterTri(ax, ay, cx_, cy_, dx_, dy_, r, g, b, a)
        drawWireSeg(x1 * s, y1 * s, x2 * s, y2 * s, 255, 220, 80)
    end

    function c:addRect(x0, y0, x1, y1, col)
        self.stats.ops = self.stats.ops + 1
        self.stats.rect = self.stats.rect + 1
        if not (isFinite(x0) and isFinite(y0) and isFinite(x1) and isFinite(y1)) then
            self.stats.nanCount = self.stats.nanCount + 1
            return
        end
        local r, g, b, a = unpackAbgr(col)
        if a <= 0 then self.stats.zeroAlpha = self.stats.zeroAlpha + 1; return end
        if x0 > x1 then x0, x1 = x1, x0 end
        if y0 > y1 then y0, y1 = y1, y0 end
        if checkBoxOffscreen(x0, y0, x1, y1) then return end
        local s = self.scale
        local px0 = math_max(0, math_floor(x0 * s))
        local px1 = math_min(w - 1, math_ceil(x1 * s) - 1)
        local py0 = math_max(0, math_floor(y0 * s))
        local py1 = math_min(h - 1, math_ceil(y1 * s) - 1)
        if px1 < px0 then px1 = px0 end
        if py1 < py0 then py1 = py0 end
        for py = py0, py1 do
            for px = px0, px1 do
                blendPx(px, py, r, g, b, a)
            end
        end
        drawWireSeg(px0, py0, px1, py0, 255, 130, 60)
        drawWireSeg(px0, py1, px1, py1, 255, 130, 60)
    end

    function c:addRectMC(x0, y0, x1, y1, cUL, cUR, cBR, cBL)
        self.stats.ops = self.stats.ops + 1
        self.stats.rect_mc = self.stats.rect_mc + 1
        if not (isFinite(x0) and isFinite(y0) and isFinite(x1) and isFinite(y1)) then
            self.stats.nanCount = self.stats.nanCount + 1
            return
        end
        local r00, g00, b00, a00 = unpackAbgr(cUL)
        local r10, g10, b10, a10 = unpackAbgr(cUR)
        local r11, g11, b11, a11 = unpackAbgr(cBR)
        local r01, g01, b01, a01 = unpackAbgr(cBL)
        if a00 == 0 and a10 == 0 and a11 == 0 and a01 == 0 then
            self.stats.zeroAlpha = self.stats.zeroAlpha + 1
            return
        end
        if x0 > x1 then x0, x1 = x1, x0 end
        if y0 > y1 then y0, y1 = y1, y0 end
        if checkBoxOffscreen(x0, y0, x1, y1) then return end
        local s = self.scale
        local fx0, fy0, fx1, fy1 = x0 * s, y0 * s, x1 * s, y1 * s
        local px0 = math_max(0, math_floor(fx0))
        local px1 = math_min(w - 1, math_ceil(fx1) - 1)
        local py0 = math_max(0, math_floor(fy0))
        local py1 = math_min(h - 1, math_ceil(fy1) - 1)
        if px1 < px0 then px1 = px0 end
        if py1 < py0 then py1 = py0 end
        local spanX = math_max(1e-4, fx1 - fx0)
        local spanY = math_max(1e-4, fy1 - fy0)
        for py = py0, py1 do
            local v = math_min(1.0, math_max(0.0, (py + 0.5 - fy0) / spanY))
            local iv = 1.0 - v
            for px = px0, px1 do
                local u = math_min(1.0, math_max(0.0, (px + 0.5 - fx0) / spanX))
                local iu = 1.0 - u
                local r = (r00 * iu + r10 * u) * iv + (r01 * iu + r11 * u) * v
                local g = (g00 * iu + g10 * u) * iv + (g01 * iu + g11 * u) * v
                local b = (b00 * iu + b10 * u) * iv + (b01 * iu + b11 * u) * v
                local a = (a00 * iu + a10 * u) * iv + (a01 * iu + a11 * u) * v
                blendPx(px, py, r, g, b, math_floor(a + 0.5))
            end
        end
        drawWireSeg(px0, py0, px1, py0, 255, 90, 220)
    end

    -- Minimal 3x5 bitmap font so callout distances and U-turn text render into rgba PNGs.
    local FONT_3X5 = {
        ["0"] = { 7, 5, 5, 5, 7 }, ["1"] = { 2, 6, 2, 2, 7 }, ["2"] = { 7, 1, 7, 4, 7 },
        ["3"] = { 7, 1, 7, 1, 7 }, ["4"] = { 5, 5, 7, 1, 1 }, ["5"] = { 7, 4, 7, 1, 7 },
        ["6"] = { 7, 4, 7, 5, 7 }, ["7"] = { 7, 1, 2, 2, 2 }, ["8"] = { 7, 5, 7, 5, 7 },
        ["9"] = { 7, 5, 7, 1, 7 }, ["A"] = { 2, 5, 7, 5, 5 }, ["B"] = { 6, 5, 6, 5, 6 },
        ["C"] = { 7, 4, 4, 4, 7 }, ["D"] = { 6, 5, 5, 5, 6 }, ["E"] = { 7, 4, 6, 4, 7 },
        ["F"] = { 7, 4, 6, 4, 4 }, ["G"] = { 7, 4, 5, 5, 7 }, ["H"] = { 5, 5, 7, 5, 5 },
        ["I"] = { 7, 2, 2, 2, 7 }, ["J"] = { 1, 1, 1, 5, 7 }, ["K"] = { 5, 5, 6, 5, 5 },
        ["L"] = { 4, 4, 4, 4, 7 }, ["M"] = { 5, 7, 7, 5, 5 }, ["N"] = { 5, 7, 7, 7, 5 },
        ["O"] = { 7, 5, 5, 5, 7 }, ["P"] = { 7, 5, 7, 4, 4 }, ["Q"] = { 7, 5, 5, 7, 1 },
        ["R"] = { 6, 5, 6, 5, 5 }, ["S"] = { 7, 4, 7, 1, 7 }, ["T"] = { 7, 2, 2, 2, 2 },
        ["U"] = { 5, 5, 5, 5, 7 }, ["V"] = { 5, 5, 5, 5, 2 }, ["W"] = { 5, 5, 7, 7, 5 },
        ["X"] = { 5, 5, 2, 5, 5 }, ["Y"] = { 5, 5, 2, 2, 2 }, ["Z"] = { 7, 1, 2, 4, 7 },
        ["."] = { 0, 0, 0, 0, 2 }, ["-"] = { 0, 0, 7, 0, 0 }, ["+"] = { 0, 2, 7, 2, 0 },
        ["!"] = { 2, 2, 2, 0, 2 }, ["%"] = { 5, 1, 2, 4, 5 }, [":"] = { 0, 2, 0, 2, 0 },
    }

    function c:addText(a1, a2, a3, a4, a5)
        self.stats.ops = self.stats.ops + 1
        self.stats.text = self.stats.text + 1
        -- Support both (x, y, col, text) and (fontSize, x, y, col, text)
        local x, y, col, txt, fontSize
        if type(a5) == "string" then
            fontSize, x, y, col, txt = a1, a2, a3, a4, a5
        else
            fontSize, x, y, col, txt = 16.0, a1, a2, a3, a4
        end
        if not (isFinite(x) and isFinite(y)) then
            self.stats.nanCount = self.stats.nanCount + 1
            return
        end
        local r, g, b, a = unpackAbgr(col)
        if a <= 0 then self.stats.zeroAlpha = self.stats.zeroAlpha + 1; return end
        local s = self.scale
        local str = tostring(txt or ""):upper()
        local pxStep = math_max(1, math_floor(((fontSize or 16.0) / 7.5) * s + 0.5))
        local baseX, baseY = math_floor(x * s + 0.5), math_floor(y * s + 0.5)
        local curX = baseX
        for ci = 1, #str do
            local gDef = FONT_3X5[str:sub(ci, ci)]
            if gDef then
                for gy = 1, 5 do
                    local bits = gDef[gy]
                    for gx = 0, 2 do
                        if band(rshift(bits, 2 - gx), 1) == 1 then
                            for dy = 0, pxStep - 1 do
                                for dx = 0, pxStep - 1 do
                                    blendPx(curX + gx * pxStep + dx, baseY + (gy - 1) * pxStep + dy, r, g, b, a)
                                end
                            end
                        end
                    end
                end
            end
            curX = curX + pxStep * 4
        end
        local px0, py0 = baseX, baseY
        local px1, py1 = math_max(baseX + pxStep * 3, curX - pxStep), baseY + pxStep * 5
        drawWireSeg(px0, py0, px1, py0, r, g, b)
        drawWireSeg(px0, py1, px1, py1, r, g, b)
        drawWireSeg(px0, py0, px0, py1, r, g, b)
        drawWireSeg(px1, py0, px1, py1, r, g, b)
    end

    function c:finalizeOverdrawStats()
        local cov, sumOv = 0, 0
        for p = 0, nPx - 1 do
            local idx = p * 3
            local r = rgbF[idx]
            local g = rgbF[idx + 1]
            local b = rgbF[idx + 2]
            rgba[idx]     = r < 0 and 0 or (r > 255 and 255 or math_floor(r + 0.5))
            rgba[idx + 1] = g < 0 and 0 or (g > 255 and 255 or math_floor(g + 0.5))
            rgba[idx + 2] = b < 0 and 0 or (b > 255 and 255 or math_floor(b + 0.5))
            local o = ov[p]
            if o > 0 then
                cov = cov + 1
                sumOv = sumOv + o
            end
        end
        self.stats.coveredPx = cov
        self.stats.totalOverdrawPx = sumOv
    end

    function c:makeImGuiMock()
        return setmetatable({
            Begin = function() return true end,
            End = function() end,
            SetNextWindowPos = function() end,
            SetNextWindowSize = function() end,
            GetWindowDrawList = function() return {} end,
            GetBackgroundDrawList = function() return {} end,
            ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4, col)
                c:addQuad(x1, y1, x2, y2, x3, y3, x4, y4, col)
            end,
            ImDrawListAddTriangleFilled = function(_, x1, y1, x2, y2, x3, y3, col)
                c:addTri(x1, y1, x2, y2, x3, y3, col)
            end,
            ImDrawListAddLine = function(_, x1, y1, x2, y2, col, thick)
                c:addLine(x1, y1, x2, y2, col, thick)
            end,
            ImDrawListAddRectFilled = function(_, x0, y0, x1, y1, col)
                c:addRect(x0, y0, x1, y1, col)
            end,
            ImDrawListAddRectFilledMultiColor = function(_, x0, y0, x1, y1, cUL, cUR, cBR, cBL)
                c:addRectMC(x0, y0, x1, y1, cUL, cUR, cBR, cBL)
            end,
            ImDrawListAddText = function(_, a1, a2, a3, a4, a5)
                c:addText(a1, a2, a3, a4, a5)
            end,
            CalcTextSize = function(s) return #tostring(s) * 9.0, 18.0 end,
            GetFontSize = function() return 18.0 end,
        }, { __index = function() return function() end end })
    end

    function c:buildHeatmapRgb()
        local out = ffi.new("uint8_t[?]", nPx * 3)
        -- 0=dark, 1=blue, 2=cyan, 3=green, 4=yellow, 5=orange, 6..9=red, 10+=magenta
        local pal = {
            [0] = { 10, 12, 16 },
            [1] = { 35, 90, 210 },
            [2] = { 40, 210, 235 },
            [3] = { 60, 235, 110 },
            [4] = { 245, 230, 50 },
            [5] = { 255, 145, 30 },
            [6] = { 255, 55, 55 },
        }
        for p = 0, nPx - 1 do
            local o = ov[p]
            local col
            if o <= 6 then
                col = pal[o]
            elseif o < 10 then
                col = pal[6]
            else
                col = { 255, 40, 230 }
            end
            local idx = p * 3
            out[idx], out[idx + 1], out[idx + 2] = col[1], col[2], col[3]
        end
        return out
    end

    c:clear()
    return c
end

function M.saveRgbPng(rgbBuf, w, h, pngPath)
    local ppmPath = pngPath .. ".tmp.ppm"
    local f = assert(io.open(ppmPath, "wb"))
    f:write(string.format("P6\n%d %d\n255\n", w, h))
    f:write(ffi.string(rgbBuf, w * h * 3))
    f:close()
    local ok = os.execute(string.format("magick %q %q 2>/dev/null || convert %q %q 2>/dev/null", ppmPath, pngPath, ppmPath, pngPath))
    os.remove(ppmPath)
    return ok == 0 or ok == true
end

function M.diffRgb(bufA, bufB, w, h)
    local nPx = w * h
    local out = ffi.new("uint8_t[?]", nPx * 3)
    local changed = 0
    local maxDiff = 0
    local sumDiff = 0
    for p = 0, nPx - 1 do
        local idx = p * 3
        local dr = math_abs(bufA[idx]     - bufB[idx])
        local dg = math_abs(bufA[idx + 1] - bufB[idx + 1])
        local db = math_abs(bufA[idx + 2] - bufB[idx + 2])
        local m = math_max(dr, dg, db)
        sumDiff = sumDiff + m
        if m > maxDiff then maxDiff = m end
        if m > 2 then
            changed = changed + 1
            local amp = math_min(255, 70 + m * 4)
            out[idx] = amp
            out[idx + 1] = math_floor(amp * 0.25)
            out[idx + 2] = math_floor(amp * 0.45)
        else
            out[idx]     = math_floor(bufB[idx] * 0.35)
            out[idx + 1] = math_floor(bufB[idx + 1] * 0.35)
            out[idx + 2] = math_floor(bufB[idx + 2] * 0.35)
        end
    end
    return out, {
        changedPx = changed,
        changedPct = (changed / math_max(1, nPx)) * 100.0,
        maxDiff = maxDiff,
        meanDiff = sumDiff / math_max(1, nPx),
    }
end

return M

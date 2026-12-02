local Render = require("render")
local Audio = require("audio")

local Previews = {}

local clamp = Render.clamp
local smoothstep = Render.smoothstep
local abgr = Render.abgr
local brighten = Render.brighten
local drawWorldLine = Render.drawWorldLine
local drawShadowText = Render.drawShadowText
local getBaseFontSize = Render.getBaseFontSize
local estimateTextWidth = Render.estimateTextWidth
local drawCornerBrackets = Render.drawCornerBrackets

-- opts: { rgb, profile, cfg, isDriving, previewMode (0=steady, 1=pulse, 2=animated), timeSec }
function Previews.drawBeamPreview(list, x0, y0, w, h, opts)
    if not list or w < 40 or h < 30 or not opts then return end
    local rgb = opts.rgb
    local profile = opts.profile
    local cfg = opts.cfg
    local isDriving = opts.isDriving
    local previewMode = opts.previewMode
    local timeSec = opts.timeSec or 0.0
    local x1, y1 = x0 + w, y0 + h

    if ImGui.PushClipRect then
        ImGui.PushClipRect(x0, y0, x1, y1, true)
    end

    if ImGui.ImDrawListAddRectFilled then
        ImGui.ImDrawListAddRectFilled(list, x0, y0, x1, y1, abgr({ 9, 13, 20 }, 0.94), 4.0)
        ImGui.ImDrawListAddRectFilled(list, x0, y0, x1, y0 + h * 0.34, abgr({ 15, 22, 34 }, 0.85), 4.0)
    end
    local horizY = y0 + h * 0.32
    ImGui.ImDrawListAddLine(list, x0, horizY, x1, horizY, abgr(rgb, 0.16), 1.0)

    local pView = {
        ox = x0, oy = y0, w = w, h = h,
        origin  = { x = -0.6, y = 0.0, z = isDriving and 2.55 or 1.35 },
        forward = { x = 0.08, y = 0.916, z = -0.393 },
        right   = { x = 0.996, y = -0.087, z = 0.0 },
        up      = { x = 0.034, y = 0.391, z = 0.919 },
        aspect  = w / math.max(1.0, h),
        tanHalfFov = 0.48,
    }

    local gridCol = abgr({ 140, 165, 195 }, 0.11)
    local roadHalf = isDriving and 2.8 or 1.05
    local minGridY = isDriving and 4.2 or 2.0
    local maxGridY = isDriving and 36.0 or 15.0
    drawWorldLine(list, pView, { x = -roadHalf, y = minGridY, z = 0 }, { x = -roadHalf, y = maxGridY, z = 0 }, gridCol, 1.0)
    drawWorldLine(list, pView, { x =  roadHalf, y = minGridY, z = 0 }, { x =  roadHalf, y = maxGridY, z = 0 }, gridCol, 1.0)

    local samples = {}
    local arc = 0.0
    local prev = nil
    local steps = 38
    local maxS = isDriving and 32.0 or 12.5
    for i = 0, steps do
        local t = i / steps
        local d = (isDriving and 2.8 or 1.2) + t * maxS
        local bend = smoothstep(0.18, 0.95, t)
        local sx = bend * bend * (isDriving and 10.5 or 3.8)
        local sy = d - bend * bend * (isDriving and 3.5 or 1.2)
        local pt = { x = sx, y = sy, z = 0.0, s = 0.0 }
        if prev then
            local dx, dy = pt.x - prev.x, pt.y - prev.y
            arc = arc + math.sqrt(dx * dx + dy * dy)
        end
        pt.s = arc
        samples[#samples + 1] = pt
        prev = pt
    end

    local previewCfg = { occlusionMode = "off", ghostAlpha = 0.16, opacity = cfg.opacity, ignoreNearFade = true }
    local nearS = isDriving and 1.0 or 0.4
    local endS = samples[#samples].s

    local function baseEnv(sample)
        local near = smoothstep(nearS * 0.5, nearS * 2.2, sample.s)
        local far = 1.0 - smoothstep(endS * 0.74, endS, sample.s)
        return near * far
    end

    local steadyFn, pulseFn
    local tag
    if previewMode == 1 then
        steadyFn = nil
        pulseFn = baseEnv
        tag = "PREVIEW: INITIAL PULSE (click)"
    elseif previewMode == 2 then
        local sharedD = profile.pulseDecay or 1.2
        local maxDecay = clamp(profile.separateLayerDecay
            and math.max(profile.pulseCoreDecay or sharedD, profile.pulseShellDecay or sharedD, profile.pulseRibbonDecay or sharedD)
            or sharedD, 0.15, 5.0)
        local scaleSpeed = (profile.pulseSpeed or (isDriving and 125.0 or 30.0)) * (endS / math.max(20.0, profile.pulseReach or 120.0))
        scaleSpeed = math.max(6.0, scaleSpeed)
        local cycleLen = (endS / scaleSpeed) + maxDecay + 0.55
        local cyc = timeSec % cycleLen
        steadyFn = baseEnv
        pulseFn = Render.makeLayerPulseMasks({ { elapsed = cyc, speed = scaleSpeed, reach = endS } }, profile, nearS)
        tag = "PREVIEW: PULSE -> DECAY (click)"
    else
        steadyFn = baseEnv
        pulseFn = nil
        tag = "PREVIEW: STEADY-STATE (click)"
    end

    local sepLum = (profile.separateLayerLuminosity == true)
    local shSL = profile.steadyLuminosity == nil and (isDriving and 0.75 or 0.60) or profile.steadyLuminosity
    local shPL = profile.pulseLuminosity == nil and (isDriving and 1.10 or 1.00) or profile.pulseLuminosity
    local cSL = sepLum and (profile.coreLuminosity or 0) or shSL
    local sSL = sepLum and (profile.shellLuminosity or 0) or shSL
    local rSL = sepLum and (profile.ribbonLuminosity or 0) or shSL
    local cPL = sepLum and (profile.pulseCoreLuminosity or 0) or shPL
    local sPL = sepLum and (profile.pulseShellLuminosity or 0) or shPL
    local rPL = sepLum and (profile.pulseRibbonLuminosity or 0) or shPL
    local anySteady = ((profile.coreWidth or 0) > 0.01 and cSL > 0.01)
        or ((profile.shellWidth or 0) > 0.01 and sSL > 0.01)
        or ((profile.ribbonWidth or 0) > 0.01 and rSL > 0.01)
    local anyPulse = ((profile.pulseCoreWidth or 0) > 0.01 and cPL > 0.01)
        or ((profile.pulseShellWidth or 0) > 0.01 and sPL > 0.01)
        or ((profile.pulseRibbonWidth or 0) > 0.01 and rPL > 0.01)
    if (not anySteady) and (not anyPulse) then
        local msg = "Beam off (Turn Indicators Only)"
        local fs = math.max(12.0, getBaseFontSize() * 0.82)
        local tw = estimateTextWidth(msg, fs)
        drawShadowText(list, x0 + (w - tw) * 0.5, y0 + (h - fs) * 0.5, msg, abgr({ 175, 195, 215 }, 0.72), 0.7, fs)
    elseif previewMode == 0 and not anySteady then
        local msg = "Steady-state off (pulses only)"
        local fs = math.max(12.0, getBaseFontSize() * 0.82)
        local tw = estimateTextWidth(msg, fs)
        drawShadowText(list, x0 + (w - tw) * 0.5, y0 + (h - fs) * 0.5, msg, abgr({ 175, 195, 215 }, 0.72), 0.7, fs)
    else
        Render.drawSplineBeam(list, pView, samples, {
            rgb = rgb,
            zOffset = 0.05,
            steadyMaskFn = steadyFn,
            pulseMaskFn = pulseFn,
            cfg = previewCfg,
            profile = profile,
            isDriving = isDriving,
        })
    end

    drawCornerBrackets(list, x0 + 1, y0 + 1, x1 - 1, y1 - 1, 8.0, 1.5, abgr(rgb, 0.52))
    if ImGui.ImDrawListAddRect then
        ImGui.ImDrawListAddRect(list, x0, y0, x1, y1, abgr(rgb, 0.22), 4.0, 0, 1.0)
    end

    drawShadowText(list, x0 + 8.0, y0 + 5.0, tag, abgr(brighten(rgb, 0.35), 0.78), 0.75, math.max(11.0, getBaseFontSize() * 0.72))

    if ImGui.PopClipRect then
        ImGui.PopClipRect()
    end
end

-- Envelope preview; shares Audio.readADSR and Audio.evalEnvelope so timing matches playback.
-- opts: { rgb, cueCfg, patchTag, showFinalGhost, playAge, playIsFinal }
function Previews.drawEnvelopePreview(list, x0, y0, w, h, opts)
    if not list or w < 60 or h < 44 or not opts or not opts.cueCfg then return end
    local rgb = opts.rgb
    local cueCfg = opts.cueCfg
    local playAge = opts.playAge
    local playIsFinal = opts.playIsFinal
    local x1, y1 = x0 + w, y0 + h

    if ImGui.PushClipRect then
        ImGui.PushClipRect(x0, y0, x1, y1, true)
    end

    if ImGui.ImDrawListAddRectFilled then
        ImGui.ImDrawListAddRectFilled(list, x0, y0, x1, y1, abgr({ 9, 13, 20 }, 0.94), 4.0)
    end

    local padL, padR = 10.0, 10.0
    local padT, padB = 20.0, 16.0
    local gx0, gx1 = x0 + padL, x1 - padR
    local gy0, gy1 = y0 + padT, y1 - padB
    local gw = math.max(20.0, gx1 - gx0)
    local gh = math.max(16.0, gy1 - gy0)

    local adsr = Audio.readADSR(cueCfg)
    local atk = adsr.attack
    local peakHold = adsr.peakHold
    local dec = adsr.decay
    local hold = adsr.hold
    local rel = adsr.release
    local useDecay = adsr.useDecay
    local decayStart = adsr.decayStart

    local baseGate = decayStart + (useDecay and dec or 0.0) + hold
    local baseTotal = baseGate + rel
    local finalGate = decayStart + (useDecay and dec or 0.0) + hold * 2.8
    local finalRel = clamp(rel * 1.75, 0.02, 1.4)
    local finalTotal = finalGate + finalRel
    local maxTime = opts.showFinalGhost and math.max(0.55, finalTotal * 1.06) or math.max(0.45, baseTotal * 1.10)

    local function tx(t) return gx0 + clamp(t / maxTime, 0.0, 1.0) * gw end
    local function ty(a) return gy1 - clamp(a, 0.0, 1.0) * gh end

    local gridCol = abgr({ 140, 165, 195 }, 0.13)
    ImGui.ImDrawListAddLine(list, gx0, gy0, gx1, gy0, gridCol, 1.0)
    ImGui.ImDrawListAddLine(list, gx0, gy0 + gh * 0.5, gx1, gy0 + gh * 0.5, abgr({ 140, 165, 195 }, 0.09), 1.0)
    ImGui.ImDrawListAddLine(list, gx0, gy1, gx1, gy1, abgr({ 160, 185, 210 }, 0.22), 1.0)

    local divCol = abgr(rgb, 0.18)
    if atk > 0.002 then
        local ax = tx(atk)
        ImGui.ImDrawListAddLine(list, ax, gy0, ax, gy1, divCol, 1.0)
    end
    local hx = tx(decayStart)
    ImGui.ImDrawListAddLine(list, hx, gy0, hx, gy1, divCol, 1.0)
    if useDecay then
        local dx = tx(decayStart + dec)
        ImGui.ImDrawListAddLine(list, dx, gy0, dx, gy1, divCol, 1.0)
    end
    local rx = tx(baseGate)
    ImGui.ImDrawListAddLine(list, rx, gy0, rx, gy1, divCol, 1.0)

    -- Arrival final-note ghost (2.8x hold, 1.75x release)
    local steps = math.max(48, math.floor(gw / 3.0))
    if opts.showFinalGhost then
        local ghostCol = abgr(brighten(rgb, 0.25), 0.34)
        local prevX, prevY = nil, nil
        for i = 0, steps do
            local t = (i / steps) * finalTotal
            local px, py = tx(t), ty(Audio.evalEnvelope(adsr, t, 2.8, 1.75))
            if prevX then
                ImGui.ImDrawListAddLine(list, prevX, prevY, px, py, ghostCol, 1.2)
            end
            prevX, prevY = px, py
        end
    end

    local harmony = cueCfg.harmony or "none"
    local hMode = cueCfg.harmonyMode or "chord"
    local arpStep = clamp(cueCfg.arpStep or 0.055, 0.020, 0.200)
    if harmony ~= "none" and hMode == "strum" then
        local nVoices = (harmony == "fifth" or harmony == "octave") and 2 or 3
        for v = 2, nVoices do
            local offset = (v - 1) * arpStep
            local gCol = abgr(rgb, 0.30 - 0.06 * (v - 2))
            local prevX, prevY = nil, nil
            for i = 0, steps do
                local t = (i / steps) * baseTotal
                local tt = t + offset
                if tt <= maxTime then
                    local px, py = tx(tt), ty(Audio.evalEnvelope(adsr, t, 1.0, 1.0) * 0.82)
                    if prevX then
                        ImGui.ImDrawListAddLine(list, prevX, prevY, px, py, gCol, 1.2)
                    end
                    prevX, prevY = px, py
                end
            end
        end
    end

    if ImGui.ImDrawListAddRectFilled then
        local fillCols = math.max(36, math.floor((tx(baseTotal) - gx0) / 2.5))
        local barW = math.max(1.5, (tx(baseTotal) - gx0) / fillCols)
        local fillCol = abgr(rgb, 0.19)
        for i = 0, fillCols - 1 do
            local u = (i + 0.5) / fillCols
            local t = u * baseTotal
            local amp = Audio.evalEnvelope(adsr, t, 1.0, 1.0)
            if amp > 0.008 then
                local bx0 = gx0 + i * barW
                ImGui.ImDrawListAddRectFilled(list, bx0, ty(amp), bx0 + barW + 0.4, gy1, fillCol, 0.0)
            end
        end
    end

    local haloCol = abgr(rgb, 0.34)
    local lineCol = abgr(brighten(rgb, 0.45), 0.96)
    local prevX, prevY = gx0, gy1
    if atk <= 0.001 then
        ImGui.ImDrawListAddLine(list, gx0, gy1, gx0, gy0, haloCol, 4.0)
        ImGui.ImDrawListAddLine(list, gx0, gy1, gx0, gy0, lineCol, 1.9)
        prevX, prevY = gx0, gy0
    end
    for i = 1, steps do
        local t = (i / steps) * baseTotal
        local px, py = tx(t), ty(Audio.evalEnvelope(adsr, t, 1.0, 1.0))
        ImGui.ImDrawListAddLine(list, prevX, prevY, px, py, haloCol, 4.0)
        ImGui.ImDrawListAddLine(list, prevX, prevY, px, py, lineCol, 1.9)
        prevX, prevY = px, py
    end

    if harmony ~= "none" and hMode == "arp" then
        local tickCol = abgr(brighten(rgb, 0.65), 0.85)
        local t = arpStep
        local maxArpT = opts.showFinalGhost and finalTotal or baseTotal
        local guard = 0
        while t < maxArpT and guard < 40 do
            guard = guard + 1
            local amp = Audio.evalEnvelope(adsr, t, opts.showFinalGhost and 2.8 or 1.0, opts.showFinalGhost and 1.75 or 1.0)
            if amp > 0.02 then
                local px, py = tx(t), ty(amp)
                ImGui.ImDrawListAddLine(list, px, py - 2.5, px, py + 2.5, tickCol, 1.6)
            end
            t = t + arpStep
        end
    end

    if playAge and playAge >= 0.0 then
        local hm = playIsFinal and 2.8 or 1.0
        local rm = playIsFinal and 1.75 or 1.0
        local curEnd = playIsFinal and finalTotal or baseTotal
        if playAge <= curEnd then
            local px = tx(playAge)
            local py = ty(Audio.evalEnvelope(adsr, playAge, hm, rm))
            ImGui.ImDrawListAddLine(list, px, gy0, px, gy1, abgr({ 255, 255, 255 }, 0.65), 1.4)
            if ImGui.ImDrawListAddRectFilled then
                ImGui.ImDrawListAddRectFilled(list, px - 3.0, py - 3.0, px + 3.0, py + 3.0, abgr({ 255, 255, 255 }, 0.95), 2.0)
            end
        end
    end

    local fs = math.max(10.5, getBaseFontSize() * 0.68)
    local topCol = abgr(brighten(rgb, 0.35), 0.84)
    local dimCol = abgr({ 175, 195, 215 }, 0.62)

    local patchTag = opts.patchTag or "ADSR ENVELOPE"
    drawShadowText(list, x0 + 8.0, y0 + 3.0, patchTag, topCol, 0.7, fs)

    local durTag = opts.showFinalGhost
        and string.format("%dms  (final %dms)", math.floor(baseTotal * 1000 + 0.5), math.floor(finalTotal * 1000 + 0.5))
        or string.format("%dms", math.floor(baseTotal * 1000 + 0.5))
    local durW = estimateTextWidth(durTag, fs)
    drawShadowText(list, x1 - durW - 8.0, y0 + 3.0, durTag, dimCol, 0.7, fs)

    local phaseY = gy1 + 2.0
    local lastLblX = gx0 - 20.0
    local function drawPhaseLbl(x, text)
        if x >= lastLblX + 12.0 and x < gx1 - 8.0 then
            drawShadowText(list, x, phaseY, text, dimCol, 0.6, fs * 0.92)
            lastLblX = x
        end
    end
    drawPhaseLbl(gx0, atk <= 0.001 and "ON" or "A")
    drawPhaseLbl(tx(atk + peakHold * 0.45) - 3.0, "H")
    if useDecay then
        drawPhaseLbl(tx(decayStart + dec * 0.45) - 3.0, "D")
    end
    local sStart = decayStart + (useDecay and dec or 0.0)
    drawPhaseLbl(tx(sStart + hold * 0.45) - 3.0, "S")
    drawPhaseLbl(tx(baseGate + rel * 0.45) - 3.0, "R")

    drawCornerBrackets(list, x0 + 1, y0 + 1, x1 - 1, y1 - 1, 7.0, 1.5, abgr(rgb, 0.50))
    if ImGui.ImDrawListAddRect then
        ImGui.ImDrawListAddRect(list, x0, y0, x1, y1, abgr(rgb, 0.22), 4.0, 0, 1.0)
    end

    if ImGui.PopClipRect then
        ImGui.PopClipRect()
    end
end

return Previews

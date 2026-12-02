local Config = require("config")

local Profiles = {}

-- Keys preserved across profile loads.
local PROTECTED_KEYS = {
    driving = {
        enabled = true,
        calloutStyle = true,
        showCallout = true,
        calloutTextScale = true,
        destinationRadius = true,
    },
    walking = {
        enabled = true,
        calloutStyle = true,
        showCallout = true,
        calloutTextScale = true,
        destinationRadius = true,
    },
    audio = {
        enabled = true,
        masterVolume = true,
        drivingEnabled = true,
        drivingVolume = true,
        walkingEnabled = true,
        walkingVolume = true,
    },
}

local VALID_SCOPES = {
    driving = true,
    walking = true,
    audio = true,
}

local deepCopy = Config.deepCopy
local mergeTyped = Config.mergeTyped

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function slugify(s)
    local slug = trim(s):lower():gsub("[^a-z0-9]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if slug == "" then slug = "profile" end
    return slug:sub(1, 32)
end

local function buildScopeTemplate(scope)
    local def = Config.DEFAULTS[scope]
    if type(def) ~= "table" then return {} end
    local prot = PROTECTED_KEYS[scope] or {}
    local tpl = {}
    for k, v in pairs(def) do
        if not prot[k] then
            tpl[k] = deepCopy(v)
        end
    end
    return tpl
end

local function sanitizeScopeData(scope, raw)
    local tpl = buildScopeTemplate(scope)
    if type(raw) == "table" then
        mergeTyped(tpl, raw)
    end
    return tpl
end

local function approxEqual(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return false end
    if ta == "number" then
        return math.abs(a - b) <= 1e-3
    elseif ta == "table" then
        for k, va in pairs(a) do
            if not approxEqual(va, b[k]) then return false end
        end
        for k, _ in pairs(b) do
            if a[k] == nil then return false end
        end
        return true
    end
    return a == b
end

local BUILTINS = {
    driving = {
        {
            id = "builtin_drv_default",
            name = "Default",
            description = "Hidden beam at rest; pulses show a center line, soft glow, and narrow rails.",
            builtin = true,
            data = sanitizeScopeData("driving", Config.DEFAULTS.driving),
        },
        {
            id = "builtin_drv_retinal_glint",
            name = "Thin Thread",
            description = "Minimal always-on center line along the full route with a crisp pulse highlight.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 5.2, minHorizon = 55.0, maxHorizon = 160.0,
                turnAngleThreshold = 30.0, turnLeadIn = 18.0, turnLeadOut = 12.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 12.0, farFade = 135.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.50, pulseLuminosity = 0.90,
                separateLayerDecay = true, pulseDecay = 0.65,
                coreWidth = 0.48, coreLuminosity = 0.55, coreNearFade = 12.0, coreFarFade = 140.0,
                pulseCoreWidth = 0.88, pulseCoreLuminosity = 1.15, pulseCoreDecay = 0.72,
                shellWidth = 0.28, shellLuminosity = 0.16, shellNearFade = 14.0, shellFarFade = 105.0,
                pulseShellWidth = 0.58, pulseShellLuminosity = 0.48, pulseShellDecay = 0.58,
                ribbonWidth = 0.0, ribbonRadius = 0.36, ribbonLuminosity = 0.0, ribbonNearFade = 16.0, ribbonFarFade = 85.0,
                pulseRibbonWidth = 0.38, pulseRibbonRadius = 0.24, pulseRibbonLuminosity = 0.45, pulseRibbonDecay = 0.50,
                groundOffset = 0.09, calloutStyle = "ground", calloutHeight = 0.80,
                calloutIconScale = 0.85, calloutTextScale = 0.64,
                calloutLuminosity = 0.45, calloutPulseLuminosity = 0.90, calloutPulseDecay = 0.80,
                chevronStrobe = false, chevronFillLuminosity = 0.18, chevronOutlineLuminosity = 0.95,
                showCallout = true, showChainedHint = true, chainedMaxGap = 42.0,
                destinationRadius = 1.40, pulseReach = 155.0, pulseSpeed = 145.0,
            }),
        },
        {
            id = "builtin_drv_rayfield_silk",
            name = "Wide Glow",
            description = "Luminous multi-strip ground wash that swells wide on pulse with a slow afterglow.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 7.5, minHorizon = 85.0, maxHorizon = 270.0,
                turnAngleThreshold = 25.0, turnLeadIn = 30.0, turnLeadOut = 18.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 10.0, farFade = 230.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.55, pulseLuminosity = 1.08,
                separateLayerDecay = true, pulseDecay = 2.40,
                coreWidth = 0.34, coreLuminosity = 0.38, coreNearFade = 12.0, coreFarFade = 165.0,
                pulseCoreWidth = 0.62, pulseCoreLuminosity = 1.05, pulseCoreDecay = 1.10,
                shellWidth = 2.65, shellLuminosity = 0.50, shellNearFade = 8.0, shellFarFade = 255.0,
                pulseShellWidth = 3.75, pulseShellLuminosity = 1.08, pulseShellDecay = 2.85,
                ribbonWidth = 0.28, ribbonRadius = 1.35, ribbonLuminosity = 0.32, ribbonNearFade = 14.0, ribbonFarFade = 195.0,
                pulseRibbonWidth = 0.52, pulseRibbonRadius = 1.85, pulseRibbonLuminosity = 0.88, pulseRibbonDecay = 2.20,
                groundOffset = 0.14, calloutStyle = "icon", calloutHeight = 1.45,
                calloutIconScale = 1.05, calloutTextScale = 0.85,
                calloutLuminosity = 0.58, calloutPulseLuminosity = 1.18, calloutPulseDecay = 3.00,
                chevronStrobe = false, chevronFillLuminosity = 1.10, chevronOutlineLuminosity = 0.00,
                showCallout = true, showChainedHint = true, chainedMaxGap = 60.0,
                destinationRadius = 2.20, pulseReach = 245.0, pulseSpeed = 82.0,
            }),
        },
        {
            id = "builtin_drv_daemon_trace",
            name = "Twin Rails",
            description = "Steady open-center outer rails; fast pulses flash the center line and pull rails inward.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 6.8, minHorizon = 60.0, maxHorizon = 245.0,
                turnAngleThreshold = 26.0, turnLeadIn = 24.0, turnLeadOut = 14.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 6.0, farFade = 165.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.72, pulseLuminosity = 1.35,
                separateLayerDecay = true, pulseDecay = 1.05,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 4.0, coreFarFade = 235.0,
                pulseCoreWidth = 0.72, pulseCoreLuminosity = 1.55, pulseCoreDecay = 0.65,
                shellWidth = 0.0, shellLuminosity = 0.0, shellNearFade = 6.0, shellFarFade = 120.0,
                pulseShellWidth = 0.0, pulseShellLuminosity = 0.0, pulseShellDecay = 0.45,
                ribbonWidth = 0.48, ribbonRadius = 1.55, ribbonLuminosity = 0.72, ribbonNearFade = 7.5, ribbonFarFade = 155.0,
                pulseRibbonWidth = 0.68, pulseRibbonRadius = 0.85, pulseRibbonLuminosity = 1.22, pulseRibbonDecay = 1.45,
                groundOffset = 0.08, calloutStyle = "icon", calloutHeight = 1.10,
                calloutIconScale = 0.90, calloutTextScale = 0.90,
                calloutLuminosity = 0.52, calloutPulseLuminosity = 1.40, calloutPulseDecay = 2.10,
                chevronStrobe = false, chevronFillLuminosity = 0.00, chevronOutlineLuminosity = 1.15,
                showCallout = true, showChainedHint = true, chainedMaxGap = 55.0,
                destinationRadius = 2.00, pulseReach = 265.0, pulseSpeed = 290.0,
            }),
        },
        {
            id = "builtin_drv_dustline_radar",
            name = "Heavy Rails",
            description = "Bold high-brightness dual rails with a steady center spine and higher ground clearance.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 8.5, minHorizon = 85.0, maxHorizon = 260.0,
                turnAngleThreshold = 26.0, turnLeadIn = 32.0, turnLeadOut = 16.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 7.0, farFade = 190.0,
                separateLayerLuminosity = true, steadyLuminosity = 1.05, pulseLuminosity = 1.45,
                separateLayerDecay = true, pulseDecay = 1.20,
                coreWidth = 0.75, coreLuminosity = 0.55, coreNearFade = 11.0, coreFarFade = 145.0,
                pulseCoreWidth = 1.85, pulseCoreLuminosity = 1.55, pulseCoreDecay = 0.55,
                shellWidth = 1.50, shellLuminosity = 0.32, shellNearFade = 14.0, shellFarFade = 120.0,
                pulseShellWidth = 2.60, pulseShellLuminosity = 0.95, pulseShellDecay = 1.05,
                ribbonWidth = 1.95, ribbonRadius = 1.55, ribbonLuminosity = 1.15, ribbonNearFade = 6.0, ribbonFarFade = 210.0,
                pulseRibbonWidth = 2.75, pulseRibbonRadius = 1.90, pulseRibbonLuminosity = 1.50, pulseRibbonDecay = 1.65,
                groundOffset = 0.21, calloutStyle = "icon", calloutHeight = 1.55,
                calloutIconScale = 1.35, calloutTextScale = 1.20,
                calloutLuminosity = 1.00, calloutPulseLuminosity = 1.52, calloutPulseDecay = 2.20,
                chevronStrobe = false, chevronFillLuminosity = 1.10, chevronOutlineLuminosity = 1.35,
                showCallout = true, showChainedHint = true, chainedMaxGap = 65.0,
                destinationRadius = 2.50, pulseReach = 240.0, pulseSpeed = 115.0,
            }),
        },
        {
            id = "builtin_drv_shockwave",
            name = "Shockwave",
            description = "Whisper-faint at rest; pulses hit with a hot center flash, outward-sweeping rails, and a trailing glow.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 6.5, minHorizon = 65.0, maxHorizon = 225.0,
                turnAngleThreshold = 26.0, turnLeadIn = 24.0, turnLeadOut = 14.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 6.0, farFade = 185.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.06, pulseLuminosity = 1.40,
                separateLayerDecay = true, pulseDecay = 1.85,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 4.0, coreFarFade = 210.0,
                pulseCoreWidth = 1.40, pulseCoreLuminosity = 1.58, pulseCoreDecay = 0.45,
                shellWidth = 0.55, shellLuminosity = 0.05, shellNearFade = 6.0, shellFarFade = 185.0,
                pulseShellWidth = 3.30, pulseShellLuminosity = 0.80, pulseShellDecay = 2.85,
                ribbonWidth = 0.14, ribbonRadius = 1.95, ribbonLuminosity = 0.06, ribbonNearFade = 6.0, ribbonFarFade = 180.0,
                pulseRibbonWidth = 1.20, pulseRibbonRadius = 0.18, pulseRibbonLuminosity = 1.42, pulseRibbonDecay = 1.85,
                groundOffset = 0.10, calloutStyle = "icon", calloutHeight = 1.15,
                calloutIconScale = 1.00, calloutTextScale = 0.90,
                calloutLuminosity = 0.18, calloutPulseLuminosity = 1.45, calloutPulseDecay = 2.40,
                chevronStrobe = false, chevronFillLuminosity = 0.85, chevronOutlineLuminosity = 0.45,
                showCallout = true, showChainedHint = true, chainedMaxGap = 52.0,
                destinationRadius = 2.00, pulseReach = 245.0, pulseSpeed = 165.0,
            }),
        },
        {
            id = "builtin_drv_tracer_dart",
            name = "Tracer Dart",
            description = "Hidden at rest; pulses fire a fast center-line dart that vanishes behind a narrow glow blooming wide to zero.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 6.5, minHorizon = 65.0, maxHorizon = 240.0,
                turnAngleThreshold = 26.0, turnLeadIn = 22.0, turnLeadOut = 14.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 0.0, farFade = 280.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.0, pulseLuminosity = 1.60,
                separateLayerDecay = true, pulseDecay = 0.15,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 0.0, coreFarFade = 300.0,
                pulseCoreWidth = 3.80, pulseCoreLuminosity = 1.60, pulseCoreDecay = 0.15,
                shellWidth = 4.00, shellLuminosity = 0.0, shellNearFade = 0.0, shellFarFade = 300.0,
                pulseShellWidth = 0.12, pulseShellLuminosity = 1.60, pulseShellDecay = 3.60,
                ribbonWidth = 0.0, ribbonRadius = 0.58, ribbonLuminosity = 0.0, ribbonNearFade = 0.0, ribbonFarFade = 280.0,
                pulseRibbonWidth = 0.0, pulseRibbonRadius = 0.58, pulseRibbonLuminosity = 0.0, pulseRibbonDecay = 0.15,
                groundOffset = 0.10, calloutStyle = "icon", calloutHeight = 1.10,
                calloutIconScale = 1.00, calloutTextScale = 0.0,
                calloutLuminosity = 0.00, calloutPulseLuminosity = 1.45, calloutPulseDecay = 3.20,
                chevronStrobe = false, chevronFillLuminosity = 1.15, chevronOutlineLuminosity = 0.00,
                showCallout = true, showChainedHint = true, chainedMaxGap = 52.0,
                destinationRadius = 2.00, pulseReach = 260.0, pulseSpeed = 180.0,
            }),
        },
        {
            id = "builtin_drv_framed_turns",
            name = "Framed Turns",
            description = "Empty straightaways at rest with outer rails framing upcoming turns; pulses sweep the full lane.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 5.8, minHorizon = 52.0, maxHorizon = 215.0,
                turnAngleThreshold = 25.0, turnLeadIn = 28.0, turnLeadOut = 16.0,
                steadyScope = "turns", separateLayerFades = true, nearFade = 6.0, farFade = 175.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.62, pulseLuminosity = 1.05,
                separateLayerDecay = true, pulseDecay = 1.05,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 5.0, coreFarFade = 190.0,
                pulseCoreWidth = 0.72, pulseCoreLuminosity = 1.12, pulseCoreDecay = 0.62,
                shellWidth = 0.75, shellLuminosity = 0.18, shellNearFade = 8.0, shellFarFade = 140.0,
                pulseShellWidth = 1.45, pulseShellLuminosity = 0.45, pulseShellDecay = 1.10,
                ribbonWidth = 0.68, ribbonRadius = 1.60, ribbonLuminosity = 0.68, ribbonNearFade = 6.0, ribbonFarFade = 175.0,
                pulseRibbonWidth = 0.98, pulseRibbonRadius = 1.32, pulseRibbonLuminosity = 1.18, pulseRibbonDecay = 1.35,
                groundOffset = 0.09, calloutStyle = "icon", calloutHeight = 1.05,
                calloutIconScale = 0.95, calloutTextScale = 0.85,
                calloutLuminosity = 0.58, calloutPulseLuminosity = 1.15, calloutPulseDecay = 1.50,
                chevronStrobe = false, chevronFillLuminosity = 0.40, chevronOutlineLuminosity = 0.95,
                showCallout = true, showChainedHint = true, chainedMaxGap = 50.0,
                destinationRadius = 1.80, pulseReach = 205.0, pulseSpeed = 145.0,
            }),
        },
        {
            id = "builtin_drv_callouts_only",
            name = "Turn Indicators Only",
            description = "No road beam at rest or during pulses; shows only turn indicators, destination markers, and wrong-way cues.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 6.0, minHorizon = 55.0, maxHorizon = 185.0,
                turnAngleThreshold = 28.0, turnLeadIn = 18.0, turnLeadOut = 12.0,
                steadyScope = "turns", separateLayerFades = false, nearFade = 0.0, farFade = 130.0,
                separateLayerLuminosity = false, steadyLuminosity = 0.0, pulseLuminosity = 0.0,
                separateLayerDecay = false, pulseDecay = 0.70,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 0.0, coreFarFade = 130.0,
                pulseCoreWidth = 0.0, pulseCoreLuminosity = 0.0, pulseCoreDecay = 0.70,
                shellWidth = 0.0, shellLuminosity = 0.0, shellNearFade = 0.0, shellFarFade = 130.0,
                pulseShellWidth = 0.0, pulseShellLuminosity = 0.0, pulseShellDecay = 0.70,
                ribbonWidth = 0.0, ribbonRadius = 0.40, ribbonLuminosity = 0.0, ribbonNearFade = 0.0, ribbonFarFade = 130.0,
                pulseRibbonWidth = 0.0, pulseRibbonRadius = 0.40, pulseRibbonLuminosity = 0.0, pulseRibbonDecay = 0.70,
                groundOffset = 0.09, calloutStyle = "ground", calloutHeight = 1.05,
                calloutIconScale = 1.15, calloutTextScale = 1.00,
                calloutLuminosity = 0.72, calloutPulseLuminosity = 1.30, calloutPulseDecay = 1.60,
                chevronStrobe = false, chevronFillLuminosity = 1.05, chevronOutlineLuminosity = 0.35,
                showCallout = true, showChainedHint = true, chainedMaxGap = 48.0,
                destinationRadius = 2.00, pulseReach = 175.0, pulseSpeed = 140.0,
            }),
        },
        {
            id = "builtin_drv_ridiculous_jellyfish",
            name = "Ridiculous Jellyfish",
            description = "Maxed-out neon carpet, strobe center flash, subtle turn cues, and wide rails that slam inward and billow out like a swimming jellyfish.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 12.0, minHorizon = 150.0, maxHorizon = 350.0,
                turnAngleThreshold = 15.0, turnLeadIn = 45.0, turnLeadOut = 35.0,
                steadyScope = "full", nearOffset = 0.0, nearOffsetSpeedMult = 0.0,
                separateLayerFades = true, nearFade = 0.0, farFade = 300.0,
                separateLayerLuminosity = true, steadyLuminosity = 1.45, pulseLuminosity = 1.60,
                separateLayerDecay = true, pulseDecay = 5.00,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 0.0, coreFarFade = 300.0,
                pulseCoreWidth = 4.0, pulseCoreLuminosity = 1.60, pulseCoreDecay = 0.15,
                shellWidth = 4.0, shellLuminosity = 1.20, shellNearFade = 0.0, shellFarFade = 300.0,
                pulseShellWidth = 4.0, pulseShellLuminosity = 1.60, pulseShellDecay = 4.80,
                ribbonWidth = 4.0, ribbonRadius = 2.50, ribbonLuminosity = 1.45, ribbonNearFade = 0.0, ribbonFarFade = 300.0,
                pulseRibbonWidth = 4.0, pulseRibbonRadius = 0.10, pulseRibbonLuminosity = 1.60, pulseRibbonDecay = 5.00,
                groundOffset = 0.35, calloutStyle = "icon", calloutHeight = 1.15,
                calloutIconScale = 0.80, calloutTextScale = 0.0,
                calloutLuminosity = 0.25, calloutPulseLuminosity = 0.75, calloutPulseDecay = 1.60,
                chevronStrobe = false, chevronFillLuminosity = 0.45, chevronOutlineLuminosity = 0.35,
                showCallout = true, showChainedHint = true, chainedMaxGap = 90.0,
                destinationRadius = 5.00, pulseReach = 320.0, pulseSpeed = 30.0,
            }),
        },
    },

    walking = {
        {
            id = "builtin_wlk_default",
            name = "Default",
            description = "Hidden at rest; pulses show a center line and wide soft glow.",
            builtin = true,
            data = sanitizeScopeData("walking", Config.DEFAULTS.walking),
        },
        {
            id = "builtin_wlk_retinal_glint",
            name = "Thin Thread",
            description = "Minimal always-on center line along the walkway with a crisp pulse highlight.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.0, minHorizon = 18.0, maxHorizon = 48.0,
                turnAngleThreshold = 34.0, turnLeadIn = 3.8, turnLeadOut = 2.6,
                steadyScope = "full", separateLayerFades = true, nearFade = 3.5, farFade = 40.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.48, pulseLuminosity = 0.88,
                separateLayerDecay = true, pulseDecay = 0.65,
                coreWidth = 0.42, coreLuminosity = 0.52, coreNearFade = 3.5, coreFarFade = 42.0,
                pulseCoreWidth = 0.78, pulseCoreLuminosity = 1.08, pulseCoreDecay = 0.72,
                shellWidth = 0.28, shellLuminosity = 0.14, shellNearFade = 4.2, shellFarFade = 30.0,
                pulseShellWidth = 0.52, pulseShellLuminosity = 0.42, pulseShellDecay = 0.58,
                ribbonWidth = 0.0, ribbonRadius = 0.22, ribbonLuminosity = 0.0, ribbonNearFade = 5.0, ribbonFarFade = 24.0,
                pulseRibbonWidth = 0.34, pulseRibbonRadius = 0.12, pulseRibbonLuminosity = 0.40, pulseRibbonDecay = 0.52,
                groundOffset = 0.05, calloutStyle = "ground", calloutHeight = 0.55,
                calloutIconScale = 0.85, calloutTextScale = 0.58,
                calloutLuminosity = 0.45, calloutPulseLuminosity = 0.88, calloutPulseDecay = 0.76,
                chevronStrobe = false, chevronFillLuminosity = 0.18, chevronOutlineLuminosity = 0.95,
                showCallout = true, elevationThreshold = 2.6,
                destinationRadius = 0.65, pulseReach = 48.0, pulseSpeed = 32.0,
            }),
        },
        {
            id = "builtin_wlk_velvet_phosphor",
            name = "Wide Glow",
            description = "Luminous multi-strip ground wash that swells wide on pulse with a slow afterglow.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 5.2, minHorizon = 22.0, maxHorizon = 50.0,
                turnAngleThreshold = 30.0, turnLeadIn = 4.0, turnLeadOut = 3.2,
                steadyScope = "full", separateLayerFades = true, nearFade = 2.0, farFade = 38.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.62, pulseLuminosity = 1.15,
                separateLayerDecay = true, pulseDecay = 2.40,
                coreWidth = 0.38, coreLuminosity = 0.42, coreNearFade = 1.8, coreFarFade = 28.0,
                pulseCoreWidth = 0.75, pulseCoreLuminosity = 1.12, pulseCoreDecay = 0.95,
                shellWidth = 2.50, shellLuminosity = 0.58, shellNearFade = 2.0, shellFarFade = 44.0,
                pulseShellWidth = 3.65, pulseShellLuminosity = 1.14, pulseShellDecay = 3.00,
                ribbonWidth = 0.26, ribbonRadius = 0.38, ribbonLuminosity = 0.28, ribbonNearFade = 3.0, ribbonFarFade = 30.0,
                pulseRibbonWidth = 0.58, pulseRibbonRadius = 0.56, pulseRibbonLuminosity = 0.86, pulseRibbonDecay = 2.00,
                groundOffset = 0.06, calloutStyle = "icon", calloutHeight = 0.95,
                calloutIconScale = 1.05, calloutTextScale = 0.85,
                calloutLuminosity = 0.62, calloutPulseLuminosity = 1.25, calloutPulseDecay = 3.00,
                chevronStrobe = false, chevronFillLuminosity = 1.10, chevronOutlineLuminosity = 0.00,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.90, pulseReach = 68.0, pulseSpeed = 24.0,
            }),
        },
        {
            id = "builtin_wlk_breach_corridor",
            name = "Twin Rails",
            description = "Steady open-center outer rails; fast pulses flash the center line and pull rails inward.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.5, minHorizon = 18.0, maxHorizon = 44.0,
                turnAngleThreshold = 28.0, turnLeadIn = 4.0, turnLeadOut = 3.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 1.8, farFade = 40.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.78, pulseLuminosity = 1.35,
                separateLayerDecay = true, pulseDecay = 1.50,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 1.2, coreFarFade = 56.0,
                pulseCoreWidth = 1.35, pulseCoreLuminosity = 1.55, pulseCoreDecay = 0.85,
                shellWidth = 0.0, shellLuminosity = 0.0, shellNearFade = 1.5, shellFarFade = 44.0,
                pulseShellWidth = 0.0, pulseShellLuminosity = 0.0, pulseShellDecay = 0.50,
                ribbonWidth = 0.72, ribbonRadius = 0.56, ribbonLuminosity = 0.76, ribbonNearFade = 1.8, ribbonFarFade = 36.0,
                pulseRibbonWidth = 1.05, pulseRibbonRadius = 0.34, pulseRibbonLuminosity = 1.25, pulseRibbonDecay = 1.75,
                groundOffset = 0.06, calloutStyle = "icon", calloutHeight = 0.85,
                calloutIconScale = 1.00, calloutTextScale = 0.85,
                calloutLuminosity = 0.55, calloutPulseLuminosity = 1.40, calloutPulseDecay = 2.20,
                chevronStrobe = false, chevronFillLuminosity = 0.00, chevronOutlineLuminosity = 1.15,
                showCallout = true, elevationThreshold = 2.2,
                destinationRadius = 0.85, pulseReach = 66.0, pulseSpeed = 44.0,
            }),
        },
        {
            id = "builtin_wlk_heavy_rails",
            name = "Heavy Rails",
            description = "Bold high-brightness dual rails with a steady center spine and higher ground clearance.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.8, minHorizon = 22.0, maxHorizon = 62.0,
                turnAngleThreshold = 28.0, turnLeadIn = 5.0, turnLeadOut = 3.2,
                steadyScope = "full", separateLayerFades = true, nearFade = 1.8, farFade = 44.0,
                separateLayerLuminosity = true, steadyLuminosity = 1.00, pulseLuminosity = 1.45,
                separateLayerDecay = true, pulseDecay = 1.20,
                coreWidth = 0.80, coreLuminosity = 0.62, coreNearFade = 2.0, coreFarFade = 42.0,
                pulseCoreWidth = 1.65, pulseCoreLuminosity = 1.52, pulseCoreDecay = 0.60,
                shellWidth = 1.35, shellLuminosity = 0.30, shellNearFade = 2.5, shellFarFade = 34.0,
                pulseShellWidth = 2.35, pulseShellLuminosity = 0.88, pulseShellDecay = 1.15,
                ribbonWidth = 1.55, ribbonRadius = 0.58, ribbonLuminosity = 1.10, ribbonNearFade = 1.6, ribbonFarFade = 46.0,
                pulseRibbonWidth = 2.25, pulseRibbonRadius = 0.72, pulseRibbonLuminosity = 1.48, pulseRibbonDecay = 1.65,
                groundOffset = 0.08, calloutStyle = "icon", calloutHeight = 1.05,
                calloutIconScale = 1.20, calloutTextScale = 0.95,
                calloutLuminosity = 0.95, calloutPulseLuminosity = 1.50, calloutPulseDecay = 2.10,
                chevronStrobe = false, chevronFillLuminosity = 1.10, chevronOutlineLuminosity = 1.35,
                showCallout = true, elevationThreshold = 2.0,
                destinationRadius = 0.95, pulseReach = 68.0, pulseSpeed = 34.0,
            }),
        },
        {
            id = "builtin_wlk_shockwave",
            name = "Shockwave",
            description = "Whisper-faint at rest; pulses hit with a hot center flash, outward-sweeping rails, and a trailing glow.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.5, minHorizon = 20.0, maxHorizon = 54.0,
                turnAngleThreshold = 30.0, turnLeadIn = 4.0, turnLeadOut = 2.8,
                steadyScope = "full", separateLayerFades = true, nearFade = 1.6, farFade = 44.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.06, pulseLuminosity = 1.35,
                separateLayerDecay = true, pulseDecay = 1.80,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 1.2, coreFarFade = 48.0,
                pulseCoreWidth = 1.25, pulseCoreLuminosity = 1.55, pulseCoreDecay = 0.45,
                shellWidth = 0.48, shellLuminosity = 0.05, shellNearFade = 1.6, shellFarFade = 42.0,
                pulseShellWidth = 3.00, pulseShellLuminosity = 0.78, pulseShellDecay = 2.75,
                ribbonWidth = 0.14, ribbonRadius = 0.78, ribbonLuminosity = 0.06, ribbonNearFade = 1.6, ribbonFarFade = 42.0,
                pulseRibbonWidth = 1.05, pulseRibbonRadius = 0.08, pulseRibbonLuminosity = 1.38, pulseRibbonDecay = 1.80,
                groundOffset = 0.05, calloutStyle = "icon", calloutHeight = 0.85,
                calloutIconScale = 0.95, calloutTextScale = 0.75,
                calloutLuminosity = 0.15, calloutPulseLuminosity = 1.38, calloutPulseDecay = 2.30,
                chevronStrobe = false, chevronFillLuminosity = 0.85, chevronOutlineLuminosity = 0.45,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.80, pulseReach = 64.0, pulseSpeed = 36.0,
            }),
        },
        {
            id = "builtin_wlk_tracer_dart",
            name = "Tracer Dart",
            description = "Hidden at rest; pulses fire a fast center-line dart that vanishes behind a narrow glow blooming wide to zero.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.5, minHorizon = 20.0, maxHorizon = 56.0,
                turnAngleThreshold = 30.0, turnLeadIn = 4.0, turnLeadOut = 2.8,
                steadyScope = "full", separateLayerFades = true, nearFade = 0.0, farFade = 100.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.0, pulseLuminosity = 1.60,
                separateLayerDecay = true, pulseDecay = 0.15,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 0.0, coreFarFade = 120.0,
                pulseCoreWidth = 3.20, pulseCoreLuminosity = 1.60, pulseCoreDecay = 0.15,
                shellWidth = 3.60, shellLuminosity = 0.0, shellNearFade = 0.0, shellFarFade = 120.0,
                pulseShellWidth = 0.10, pulseShellLuminosity = 1.60, pulseShellDecay = 3.20,
                ribbonWidth = 0.0, ribbonRadius = 0.24, ribbonLuminosity = 0.0, ribbonNearFade = 0.0, ribbonFarFade = 100.0,
                pulseRibbonWidth = 0.0, pulseRibbonRadius = 0.24, pulseRibbonLuminosity = 0.0, pulseRibbonDecay = 0.15,
                groundOffset = 0.05, calloutStyle = "icon", calloutHeight = 0.80,
                calloutIconScale = 0.95, calloutTextScale = 0.0,
                calloutLuminosity = 0.00, calloutPulseLuminosity = 1.40, calloutPulseDecay = 2.80,
                chevronStrobe = false, chevronFillLuminosity = 1.15, chevronOutlineLuminosity = 0.00,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.80, pulseReach = 72.0, pulseSpeed = 42.0,
            }),
        },
        {
            id = "builtin_wlk_framed_turns",
            name = "Framed Turns",
            description = "Empty walkways at rest with outer rails framing upcoming corners; pulses sweep the full path.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.2, minHorizon = 16.0, maxHorizon = 46.0,
                turnAngleThreshold = 30.0, turnLeadIn = 4.8, turnLeadOut = 2.8,
                steadyScope = "turns", separateLayerFades = true, nearFade = 1.8, farFade = 36.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.56, pulseLuminosity = 0.98,
                separateLayerDecay = true, pulseDecay = 0.95,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 1.4, coreFarFade = 42.0,
                pulseCoreWidth = 0.65, pulseCoreLuminosity = 1.05, pulseCoreDecay = 0.58,
                shellWidth = 0.65, shellLuminosity = 0.16, shellNearFade = 2.0, shellFarFade = 30.0,
                pulseShellWidth = 1.35, pulseShellLuminosity = 0.42, pulseShellDecay = 1.00,
                ribbonWidth = 0.62, ribbonRadius = 0.54, ribbonLuminosity = 0.62, ribbonNearFade = 1.8, ribbonFarFade = 36.0,
                pulseRibbonWidth = 0.88, pulseRibbonRadius = 0.42, pulseRibbonLuminosity = 1.08, pulseRibbonDecay = 1.25,
                groundOffset = 0.05, calloutStyle = "icon", calloutHeight = 0.72,
                calloutIconScale = 0.90, calloutTextScale = 0.70,
                calloutLuminosity = 0.52, calloutPulseLuminosity = 1.05, calloutPulseDecay = 1.40,
                chevronStrobe = false, chevronFillLuminosity = 0.40, chevronOutlineLuminosity = 0.95,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.75, pulseReach = 52.0, pulseSpeed = 32.0,
            }),
        },
        {
            id = "builtin_wlk_callouts_only",
            name = "Turn Indicators Only",
            description = "No ground beam at rest or during pulses; shows only turn indicators, destination markers, and wrong-way cues.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.5, minHorizon = 20.0, maxHorizon = 52.0,
                turnAngleThreshold = 30.0, turnLeadIn = 3.8, turnLeadOut = 2.6,
                steadyScope = "turns", separateLayerFades = false, nearFade = 0.0, farFade = 44.0,
                separateLayerLuminosity = false, steadyLuminosity = 0.0, pulseLuminosity = 0.0,
                separateLayerDecay = false, pulseDecay = 0.75,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 0.0, coreFarFade = 44.0,
                pulseCoreWidth = 0.0, pulseCoreLuminosity = 0.0, pulseCoreDecay = 0.75,
                shellWidth = 0.0, shellLuminosity = 0.0, shellNearFade = 0.0, shellFarFade = 44.0,
                pulseShellWidth = 0.0, pulseShellLuminosity = 0.0, pulseShellDecay = 0.75,
                ribbonWidth = 0.0, ribbonRadius = 0.20, ribbonLuminosity = 0.0, ribbonNearFade = 0.0, ribbonFarFade = 44.0,
                pulseRibbonWidth = 0.0, pulseRibbonRadius = 0.20, pulseRibbonLuminosity = 0.0, pulseRibbonDecay = 0.75,
                groundOffset = 0.04, calloutStyle = "ground", calloutHeight = 0.75,
                calloutIconScale = 1.05, calloutTextScale = 0.75,
                calloutLuminosity = 0.65, calloutPulseLuminosity = 1.22, calloutPulseDecay = 1.45,
                chevronStrobe = false, chevronFillLuminosity = 1.05, chevronOutlineLuminosity = 0.35,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.75, pulseReach = 48.0, pulseSpeed = 28.0,
            }),
        },
        {
            id = "builtin_wlk_ridiculous_jellyfish",
            name = "Ridiculous Jellyfish",
            description = "Maxed-out neon carpet, strobe center flash, subtle turn cues, and wide rails that slam inward and billow out like a swimming jellyfish.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 10.0, minHorizon = 60.0, maxHorizon = 120.0,
                turnAngleThreshold = 18.0, turnLeadIn = 10.0, turnLeadOut = 10.0,
                steadyScope = "full", nearOffset = 0.0,
                separateLayerFades = true, nearFade = 0.0, farFade = 120.0,
                separateLayerLuminosity = true, steadyLuminosity = 1.45, pulseLuminosity = 1.60,
                separateLayerDecay = true, pulseDecay = 5.00,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 0.0, coreFarFade = 120.0,
                pulseCoreWidth = 4.0, pulseCoreLuminosity = 1.60, pulseCoreDecay = 0.15,
                shellWidth = 4.0, shellLuminosity = 1.20, shellNearFade = 0.0, shellFarFade = 120.0,
                pulseShellWidth = 4.0, pulseShellLuminosity = 1.60, pulseShellDecay = 4.80,
                ribbonWidth = 4.0, ribbonRadius = 1.00, ribbonLuminosity = 1.45, ribbonNearFade = 0.0, ribbonFarFade = 120.0,
                pulseRibbonWidth = 4.0, pulseRibbonRadius = 0.05, pulseRibbonLuminosity = 1.60, pulseRibbonDecay = 5.00,
                groundOffset = 0.25, calloutStyle = "icon", calloutHeight = 0.85,
                calloutIconScale = 0.80, calloutTextScale = 0.0,
                calloutLuminosity = 0.22, calloutPulseLuminosity = 0.70, calloutPulseDecay = 1.60,
                chevronStrobe = false, chevronFillLuminosity = 0.45, chevronOutlineLuminosity = 0.35,
                showCallout = true, elevationThreshold = 1.5,
                destinationRadius = 3.00, pulseReach = 120.0, pulseSpeed = 8.0,
            }),
        },
    },

    audio = {
        {
            id = "builtin_aud_default",
            name = "Default",
            description = "Balanced C#4 power-chord double-pips with moderate reverb.",
            builtin = true,
            data = sanitizeScopeData("audio", Config.DEFAULTS.audio),
        },
        {
            id = "builtin_aud_minimal_pulse",
            name = "Minimal Pulse",
            description = "Short, clean single-pip cues that replay on every pulse.",
            builtin = true,
            data = sanitizeScopeData("audio", {
                drivingLeadTime = 4.5, walkingLeadTime = 2.5, occlusion = false,
                turn = {
                    enabled = true, volume = 0.92, cooldown = 4.0, syncWithPulse = true, playOnEveryPulse = true,
                    segDuration = 0.13, pipsPerSeg = 1, sBendPipsPerSeg = 1, reverb = 0.30,
                    note = 2, octave = 4, melody = "sus2_3", extraTone = "oct", melodyDir = "up",
                    harmony = "none", harmonyMode = "strum", arpStep = 0.035,
                    attack = 0.004, peakHold = 0.085, decay = 0.055, sustain = 0.55, hold = 0.025, release = 0.120,
                },
                uTurn = {
                    enabled = true, volume = 0.95, cooldown = 6.0,
                    segDuration = 0.17, pipsPerSeg = 1, reverb = 0.28,
                    note = 2, octave = 4, melody = "fourth_2", melodyDir = "down",
                    harmony = "none", harmonyMode = "chord", arpStep = 0.045,
                    attack = 0.004, peakHold = 0.095, decay = 0.055, sustain = 0.60, hold = 0.030, release = 0.130,
                },
                arrive = {
                    enabled = true, volume = 0.90, cooldown = 8.0,
                    segDuration = 0.13, pipsPerSeg = 1, reverb = 0.38,
                    note = 2, octave = 4, melody = "resolve_3", extraTone = "none", melodyDir = "up",
                    harmony = "sus2", harmonyMode = "strum", arpStep = 0.030,
                    attack = 0.006, peakHold = 0.090, decay = 0.065, sustain = 0.65, hold = 0.045, release = 0.210,
                },
            }),
        },
        {
            id = "builtin_aud_deep_reverb",
            name = "Deep Reverb",
            description = "Low octave-2 cues with heavy reverb and wall muffling.",
            builtin = true,
            data = sanitizeScopeData("audio", {
                drivingLeadTime = 4.6,
                walkingLeadTime = 3.6,
                occlusion = true,
                turn = {
                    enabled = true, volume = 1.18, cooldown = 4.5, syncWithPulse = true, playOnEveryPulse = false,
                    segDuration = 0.19, pipsPerSeg = 1, sBendPipsPerSeg = 1, reverb = 0.76,
                    note = 9, octave = 2, melody = "minor_3", extraTone = "min7", melodyDir = "up",
                    harmony = "fifth", harmonyMode = "strum", arpStep = 0.030,
                    attack = 0.004, peakHold = 0.105, decay = 0.085, sustain = 0.58, hold = 0.030, release = 0.300,
                },
                uTurn = {
                    enabled = true, volume = 1.25, cooldown = 6.0,
                    segDuration = 0.22, pipsPerSeg = 1, reverb = 0.70,
                    note = 4, octave = 2, melody = "tritone_2", melodyDir = "down",
                    harmony = "octave", harmonyMode = "chord", arpStep = 0.035,
                    attack = 0.003, peakHold = 0.115, decay = 0.090, sustain = 0.62, hold = 0.035, release = 0.280,
                },
                arrive = {
                    enabled = true, volume = 1.12, cooldown = 8.0,
                    segDuration = 0.14, pipsPerSeg = 1, reverb = 0.82,
                    note = 9, octave = 3, melody = "minor_3", extraTone = "add9", melodyDir = "down",
                    harmony = "sus2", harmonyMode = "strum", arpStep = 0.036,
                    attack = 0.006, peakHold = 0.105, decay = 0.090, sustain = 0.60, hold = 0.040, release = 0.300,
                },
            }),
        },
        {
            id = "builtin_aud_dry_radar",
            name = "Dry Radar",
            description = "Zero-decay tactical sonar pings with almost no reverb.",
            builtin = true,
            data = sanitizeScopeData("audio", {
                drivingLeadTime = 3.2,
                walkingLeadTime = 2.0,
                occlusion = false,
                turn = {
                    enabled = true, volume = 1.00, cooldown = 3.0, syncWithPulse = true, playOnEveryPulse = false,
                    segDuration = 0.14, pipsPerSeg = 2, sBendPipsPerSeg = 1, reverb = 0.06,
                    note = 4, octave = 3, melody = "fifth_2", extraTone = "oct", melodyDir = "up",
                    harmony = "none", harmonyMode = "chord", arpStep = 0.030,
                    attack = 0.000, peakHold = 0.080, decay = 0.000, sustain = 1.00, hold = 0.025, release = 0.065,
                },
                uTurn = {
                    enabled = true, volume = 1.08, cooldown = 4.0,
                    segDuration = 0.18, pipsPerSeg = 2, reverb = 0.05,
                    note = 4, octave = 3, melody = "tritone_2", melodyDir = "down",
                    harmony = "octave", harmonyMode = "chord", arpStep = 0.030,
                    attack = 0.000, peakHold = 0.090, decay = 0.000, sustain = 1.00, hold = 0.030, release = 0.065,
                },
                arrive = {
                    enabled = true, volume = 1.02, cooldown = 5.0,
                    segDuration = 0.12, pipsPerSeg = 1, reverb = 0.10,
                    note = 4, octave = 3, melody = "octave_2", extraTone = "none", melodyDir = "up",
                    harmony = "none", harmonyMode = "chord", arpStep = 0.030,
                    attack = 0.000, peakHold = 0.085, decay = 0.000, sustain = 1.00, hold = 0.025, release = 0.080,
                },
            }),
        },
    },
}

local function emptyStore()
    return {
        version = 1,
        driving = {},
        walking = {},
        audio = {},
    }
end

function Profiles.loadStore(path)
    local store = emptyStore()
    local f = io.open(path, "r")
    if not f then return store end
    local raw = f:read("*a")
    f:close()
    if not raw or raw == "" then return store end

    local ok, decoded = pcall(json.decode, raw)
    if not ok or type(decoded) ~= "table" then
        spdlog.warning("[KiroshiNav] Failed to parse profiles.json; starting with empty custom profile list.")
        return store
    end

    for scope, _ in pairs(VALID_SCOPES) do
        local srcList = decoded[scope]
        if type(srcList) == "table" then
            local seenIds = {}
            for _, item in ipairs(srcList) do
                if type(item) == "table" and type(item.name) == "string" and type(item.data) == "table" then
                    local cleanName = trim(item.name):sub(1, 48)
                    if cleanName ~= "" then
                        local id = (type(item.id) == "string" and trim(item.id) ~= "")
                            and trim(item.id)
                            or ("custom_" .. scope .. "_" .. slugify(cleanName))
                        if id:sub(1, 8) == "builtin_" then
                            id = "custom_" .. id
                        end
                        while seenIds[id] do
                            id = id .. "_2"
                        end
                        seenIds[id] = true
                        local desc = type(item.description) == "string" and trim(item.description):sub(1, 140) or ""
                        if desc == "" then desc = "Custom saved " .. scope .. " setup." end
                        store[scope][#store[scope] + 1] = {
                            id = id,
                            name = cleanName,
                            description = desc,
                            builtin = false,
                            data = sanitizeScopeData(scope, item.data),
                        }
                    end
                end
            end
        end
    end
    return store
end

local function saveStore(path, store)
    if type(store) ~= "table" then return false end
    local payload = {
        version = 1,
        driving = {},
        walking = {},
        audio = {},
    }
    for scope, _ in pairs(VALID_SCOPES) do
        local list = store[scope]
        if type(list) == "table" then
            for _, item in ipairs(list) do
                if type(item) == "table" and not item.builtin then
                    payload[scope][#payload[scope] + 1] = {
                        id = item.id,
                        name = item.name,
                        description = item.description,
                        data = sanitizeScopeData(scope, item.data),
                    }
                end
            end
        end
    end
    local ok, encoded = pcall(json.encode, payload)
    if not ok or not encoded then return false end
    local f = io.open(path, "w")
    if not f then return false end
    f:write(encoded)
    f:close()
    return true
end

function Profiles.list(scope, store)
    if not VALID_SCOPES[scope] then return {} end
    local out = {}
    for _, entry in ipairs(BUILTINS[scope] or {}) do
        out[#out + 1] = entry
    end
    if type(store) == "table" and type(store[scope]) == "table" then
        for _, entry in ipairs(store[scope]) do
            out[#out + 1] = entry
        end
    end
    return out
end

function Profiles.captureSnapshot(scope, cfg)
    if not VALID_SCOPES[scope] or type(cfg) ~= "table" or type(cfg[scope]) ~= "table" then
        return nil
    end
    return sanitizeScopeData(scope, cfg[scope])
end

function Profiles.applySnapshot(scope, snapshot, cfg)
    if not VALID_SCOPES[scope] or type(snapshot) ~= "table" or type(cfg) ~= "table" or type(cfg[scope]) ~= "table" then
        return false
    end
    local clean = sanitizeScopeData(scope, snapshot)
    local prot = PROTECTED_KEYS[scope] or {}
    local target = cfg[scope]
    for k, v in pairs(clean) do
        if not prot[k] then
            target[k] = deepCopy(v)
        end
    end
    return true
end

function Profiles.apply(scope, entry, cfg)
    if not VALID_SCOPES[scope] or type(entry) ~= "table" or type(entry.data) ~= "table" then
        return false, nil
    end
    local prevSnapshot = Profiles.captureSnapshot(scope, cfg)
    if not Profiles.applySnapshot(scope, entry.data, cfg) then
        return false, nil
    end
    return true, prevSnapshot
end

function Profiles.detectMatch(scope, cfg, store)
    local current = Profiles.captureSnapshot(scope, cfg)
    if not current then return nil end
    -- Check custom profiles before built-ins so a saved setup keeps its own label.
    if type(store) == "table" and type(store[scope]) == "table" then
        for _, entry in ipairs(store[scope]) do
            if approxEqual(current, entry.data) then
                return entry
            end
        end
    end
    for _, entry in ipairs(BUILTINS[scope] or {}) do
        if approxEqual(current, entry.data) then
            return entry
        end
    end
    return nil
end

function Profiles.saveCustom(scope, name, description, cfg, store, path)
    if not VALID_SCOPES[scope] then return nil, "Invalid profile scope." end
    if type(store) ~= "table" then return nil, "Profile store unavailable." end
    local cleanName = trim(name):sub(1, 48)
    if cleanName == "" then
        return nil, "Enter a profile name first."
    end

    local lowerName = cleanName:lower()
    for _, existing in ipairs(Profiles.list(scope, store)) do
        if existing.name:lower() == lowerName then
            if existing.builtin then
                return nil, "Name matches a built-in preset; pick a different name."
            else
                return nil, "A custom profile with that name already exists (use Update instead)."
            end
        end
    end

    local snap = Profiles.captureSnapshot(scope, cfg)
    if not snap then return nil, "Could not snapshot current settings." end

    local baseId = "custom_" .. scope .. "_" .. slugify(cleanName)
    local id = baseId
    local suffix = 2
    local used = {}
    for _, e in ipairs(store[scope] or {}) do used[e.id] = true end
    while used[id] do
        id = baseId .. "_" .. tostring(suffix)
        suffix = suffix + 1
    end

    local cleanDesc = trim(description):sub(1, 140)
    if cleanDesc == "" then
        cleanDesc = "Custom saved " .. scope .. " setup."
    end

    local entry = {
        id = id,
        name = cleanName,
        description = cleanDesc,
        builtin = false,
        data = snap,
    }
    store[scope][#store[scope] + 1] = entry
    if path then
        saveStore(path, store)
    end
    return entry, nil
end

function Profiles.overwriteCustom(scope, id, cfg, store, path, newDesc)
    if not VALID_SCOPES[scope] or type(store) ~= "table" or type(store[scope]) ~= "table" then
        return false
    end
    local snap = Profiles.captureSnapshot(scope, cfg)
    if not snap then return false end
    for _, entry in ipairs(store[scope]) do
        if entry.id == id and not entry.builtin then
            entry.data = snap
            if type(newDesc) == "string" and trim(newDesc) ~= "" then
                entry.description = trim(newDesc):sub(1, 140)
            end
            if path then
                saveStore(path, store)
            end
            return true
        end
    end
    return false
end

function Profiles.deleteCustom(scope, id, store, path)
    if not VALID_SCOPES[scope] or type(store) ~= "table" or type(store[scope]) ~= "table" then
        return false
    end
    for i, entry in ipairs(store[scope]) do
        if entry.id == id and not entry.builtin then
            table.remove(store[scope], i)
            if path then
                saveStore(path, store)
            end
            return true
        end
    end
    return false
end

return Profiles

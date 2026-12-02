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
            description = "Always-on thin center line with subtle glow and pulse highlight.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 5.2, minHorizon = 55.0, maxHorizon = 155.0,
                turnAngleThreshold = 30.0, turnLeadIn = 18.0, turnLeadOut = 12.0,
                steadyScope = "full", separateLayerFades = true, nearFade = 14.0, farFade = 130.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.42, pulseLuminosity = 0.82,
                separateLayerDecay = true, pulseDecay = 0.70,
                coreWidth = 0.52, coreLuminosity = 0.42, coreNearFade = 14.0, coreFarFade = 135.0,
                pulseCoreWidth = 0.85, pulseCoreLuminosity = 0.92, pulseCoreDecay = 0.80,
                shellWidth = 0.30, shellLuminosity = 0.18, shellNearFade = 16.0, shellFarFade = 105.0,
                pulseShellWidth = 0.55, pulseShellLuminosity = 0.52, pulseShellDecay = 0.62,
                ribbonWidth = 0.18, ribbonRadius = 0.42, ribbonLuminosity = 0.08, ribbonNearFade = 18.0, ribbonFarFade = 85.0,
                pulseRibbonWidth = 0.44, pulseRibbonRadius = 0.24, pulseRibbonLuminosity = 0.48, pulseRibbonDecay = 0.55,
                groundOffset = 0.09, calloutStyle = "ground", calloutHeight = 0.85,
                calloutIconScale = 0.85, calloutTextScale = 0.64,
                calloutLuminosity = 0.45, calloutPulseLuminosity = 0.88, calloutPulseDecay = 0.78,
                showCallout = true, showChainedHint = true, chainedMaxGap = 42.0,
                destinationRadius = 1.40, pulseReach = 145.0, pulseSpeed = 135.0,
            }),
        },
        {
            id = "builtin_drv_rayfield_silk",
            name = "Soft Glow",
            description = "Full-route wide ground glow with thin outer rails and slow pulse decay.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 8.5,
                minHorizon = 95.0,
                maxHorizon = 290.0,
                turnAngleThreshold = 24.0,
                turnLeadIn = 32.0,
                turnLeadOut = 20.0,
                steadyScope = "full",
                separateLayerFades = true,
                separateLayerLuminosity = true,
                separateLayerDecay = true,
                nearFade = 11.0,
                farFade = 220.0,
                steadyLuminosity = 0.58,
                pulseLuminosity = 1.05,
                pulseDecay = 2.20,
                coreWidth = 0.48,
                coreLuminosity = 0.52,
                coreNearFade = 12.5,
                coreFarFade = 175.0,
                pulseCoreWidth = 0.72,
                pulseCoreLuminosity = 1.08,
                pulseCoreDecay = 1.35,
                shellWidth = 2.65,
                shellLuminosity = 0.42,
                shellNearFade = 9.5,
                shellFarFade = 255.0,
                pulseShellWidth = 3.25,
                pulseShellLuminosity = 0.86,
                pulseShellDecay = 2.65,
                ribbonWidth = 0.45,
                ribbonRadius = 1.28,
                ribbonLuminosity = 0.66,
                ribbonNearFade = 14.5,
                ribbonFarFade = 215.0,
                pulseRibbonWidth = 0.65,
                pulseRibbonRadius = 1.78,
                pulseRibbonLuminosity = 1.16,
                pulseRibbonDecay = 3.30,
                groundOffset = 0.15,
                showCallout = true,
                calloutStyle = "icon",
                calloutHeight = 1.65,
                calloutIconScale = 0.95,
                calloutTextScale = 0.85,
                calloutLuminosity = 0.58,
                calloutPulseLuminosity = 1.18,
                calloutPulseDecay = 3.60,
                showChainedHint = true,
                chainedMaxGap = 62.0,
                destinationRadius = 2.20,
                pulseReach = 245.0,
                pulseSpeed = 78.0,
            }),
        },
        {
            id = "builtin_drv_daemon_trace",
            name = "Twin Rails",
            description = "Steady twin outer rails with no center glow; fast pulses highlight the center and narrow the rails.",
            builtin = true,
            data = sanitizeScopeData("driving", {
                timeHorizon = 6.8,
                minHorizon = 60.0,
                maxHorizon = 245.0,
                turnAngleThreshold = 26.0,
                turnLeadIn = 24.0,
                turnLeadOut = 14.0,
                steadyScope = "full",
                separateLayerFades = true,
                separateLayerLuminosity = true,
                separateLayerDecay = true,
                nearFade = 6.0,
                farFade = 165.0,
                steadyLuminosity = 0.72,
                pulseLuminosity = 1.35,
                pulseDecay = 1.05,
                coreWidth = 0.0,
                coreLuminosity = 0.0,
                coreNearFade = 4.0,
                coreFarFade = 235.0,
                pulseCoreWidth = 0.70,
                pulseCoreLuminosity = 1.55,
                pulseCoreDecay = 0.65,
                shellWidth = 0.0,
                shellLuminosity = 0.0,
                shellNearFade = 6.0,
                shellFarFade = 120.0,
                pulseShellWidth = 0.0,
                pulseShellLuminosity = 0.0,
                pulseShellDecay = 0.45,
                ribbonWidth = 0.48,
                ribbonRadius = 1.55,
                ribbonLuminosity = 0.72,
                ribbonNearFade = 7.5,
                ribbonFarFade = 155.0,
                pulseRibbonWidth = 0.68,
                pulseRibbonRadius = 0.88,
                pulseRibbonLuminosity = 1.18,
                pulseRibbonDecay = 1.45,
                groundOffset = 0.08,
                showCallout = true,
                calloutStyle = "icon",
                calloutHeight = 1.15,
                calloutIconScale = 0.80,
                calloutTextScale = 0.90,
                calloutLuminosity = 0.52,
                calloutPulseLuminosity = 1.42,
                calloutPulseDecay = 2.10,
                showChainedHint = true,
                chainedMaxGap = 55.0,
                destinationRadius = 2.00,
                pulseReach = 265.0,
                pulseSpeed = 295.0,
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
            id = "builtin_wlk_asphalt_ripple",
            name = "Pulse Glow",
            description = "Hidden at rest; pulses show a soft ground glow and brief center line.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.5, minHorizon = 22.0, maxHorizon = 52.0,
                turnAngleThreshold = 30.0, turnLeadIn = 3.8, turnLeadOut = 2.6,
                steadyScope = "turns", separateLayerFades = true, nearFade = 1.2, farFade = 44.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.0, pulseLuminosity = 0.54,
                separateLayerDecay = true, pulseDecay = 1.45,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 1.8, coreFarFade = 34.0,
                pulseCoreWidth = 0.45, pulseCoreLuminosity = 0.46, pulseCoreDecay = 0.65,
                shellWidth = 0.0, shellLuminosity = 0.0, shellNearFade = 1.0, shellFarFade = 46.0,
                pulseShellWidth = 1.90, pulseShellLuminosity = 0.56, pulseShellDecay = 1.65,
                ribbonWidth = 0.0, ribbonRadius = 0.20, ribbonLuminosity = 0.0, ribbonNearFade = 1.8, ribbonFarFade = 34.0,
                pulseRibbonWidth = 0.0, pulseRibbonRadius = 0.20, pulseRibbonLuminosity = 0.0, pulseRibbonDecay = 0.35,
                groundOffset = 0.04, calloutStyle = "icon", calloutHeight = 0.78,
                calloutIconScale = 0.72, calloutTextScale = 0.70,
                calloutLuminosity = 0.0, calloutPulseLuminosity = 0.62, calloutPulseDecay = 2.60,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.70, pulseReach = 48.0, pulseSpeed = 26.0,
            }),
        },
        {
            id = "builtin_wlk_curbside_whisper",
            name = "Subtle Curbs",
            description = "Turns only at rest with faint outer rails; pulses add a brief center line.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.0, minHorizon = 14.0, maxHorizon = 42.0,
                turnAngleThreshold = 32.0, turnLeadIn = 4.2, turnLeadOut = 2.4,
                steadyScope = "turns", separateLayerFades = true, nearFade = 2.2, farFade = 26.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.22, pulseLuminosity = 0.48,
                separateLayerDecay = true, pulseDecay = 0.70,
                coreWidth = 0.0, coreLuminosity = 0.0, coreNearFade = 1.2, coreFarFade = 38.0,
                pulseCoreWidth = 0.45, pulseCoreLuminosity = 0.50, pulseCoreDecay = 0.50,
                shellWidth = 0.0, shellLuminosity = 0.0, shellNearFade = 2.0, shellFarFade = 24.0,
                pulseShellWidth = 0.0, pulseShellLuminosity = 0.0, pulseShellDecay = 0.35,
                ribbonWidth = 0.52, ribbonRadius = 0.58, ribbonLuminosity = 0.23, ribbonNearFade = 2.4, ribbonFarFade = 24.0,
                pulseRibbonWidth = 0.72, pulseRibbonRadius = 0.48, pulseRibbonLuminosity = 0.46, pulseRibbonDecay = 0.88,
                groundOffset = 0.05, calloutStyle = "icon", calloutHeight = 0.55,
                calloutIconScale = 0.64, calloutTextScale = 0.52,
                calloutLuminosity = 0.22, calloutPulseLuminosity = 0.52, calloutPulseDecay = 1.05,
                showCallout = true, elevationThreshold = 2.4,
                destinationRadius = 0.70, pulseReach = 45.0, pulseSpeed = 28.0,
            }),
        },
        {
            id = "builtin_wlk_retinal_glint",
            name = "Thin Thread",
            description = "Always-on thin center line with subtle glow along the walkway.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.0, minHorizon = 18.0, maxHorizon = 48.0,
                turnAngleThreshold = 34.0, turnLeadIn = 3.8, turnLeadOut = 2.6,
                steadyScope = "full", separateLayerFades = true, nearFade = 4.0, farFade = 40.0,
                separateLayerLuminosity = true, steadyLuminosity = 0.42, pulseLuminosity = 0.78,
                separateLayerDecay = true, pulseDecay = 0.65,
                coreWidth = 0.44, coreLuminosity = 0.42, coreNearFade = 4.0, coreFarFade = 42.0,
                pulseCoreWidth = 0.74, pulseCoreLuminosity = 0.86, pulseCoreDecay = 0.76,
                shellWidth = 0.30, shellLuminosity = 0.15, shellNearFade = 4.8, shellFarFade = 32.0,
                pulseShellWidth = 0.48, pulseShellLuminosity = 0.44, pulseShellDecay = 0.60,
                ribbonWidth = 0.15, ribbonRadius = 0.22, ribbonLuminosity = 0.06, ribbonNearFade = 5.5, ribbonFarFade = 24.0,
                pulseRibbonWidth = 0.36, pulseRibbonRadius = 0.11, pulseRibbonLuminosity = 0.42, pulseRibbonDecay = 0.55,
                groundOffset = 0.05, calloutStyle = "ground", calloutHeight = 0.55,
                calloutIconScale = 0.85, calloutTextScale = 0.58,
                calloutLuminosity = 0.42, calloutPulseLuminosity = 0.82, calloutPulseDecay = 0.74,
                showCallout = true, elevationThreshold = 2.6,
                destinationRadius = 0.65, pulseReach = 46.0, pulseSpeed = 32.0,
            }),
        },
        {
            id = "builtin_wlk_breach_corridor",
            name = "Twin Rails",
            description = "Steady twin outer rails with an open center; pulses add a center line and pull rails inward.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 4.5,
                minHorizon = 18.0,
                maxHorizon = 42.0,
                turnAngleThreshold = 28.0,
                turnLeadIn = 4.0,
                turnLeadOut = 3.0,
                steadyScope = "full",
                separateLayerFades = true,
                separateLayerLuminosity = true,
                separateLayerDecay = true,
                nearFade = 1.8,
                farFade = 40.0,
                steadyLuminosity = 0.80,
                pulseLuminosity = 1.35,
                pulseDecay = 1.60,
                coreWidth = 0.0,
                coreLuminosity = 0.0,
                coreNearFade = 1.2,
                coreFarFade = 58.0,
                pulseCoreWidth = 1.65,
                pulseCoreLuminosity = 1.55,
                pulseCoreDecay = 1.35,
                shellWidth = 0.0,
                shellLuminosity = 0.0,
                shellNearFade = 1.5,
                shellFarFade = 46.0,
                pulseShellWidth = 1.15,
                pulseShellLuminosity = 0.55,
                pulseShellDecay = 0.85,
                ribbonWidth = 1.35,
                ribbonRadius = 0.58,
                ribbonLuminosity = 0.82,
                ribbonNearFade = 1.8,
                ribbonFarFade = 36.0,
                pulseRibbonWidth = 1.85,
                pulseRibbonRadius = 0.42,
                pulseRibbonLuminosity = 1.25,
                pulseRibbonDecay = 2.20,
                groundOffset = 0.06,
                showCallout = true,
                calloutStyle = "icon",
                calloutHeight = 0.95,
                calloutIconScale = 1.15,
                calloutTextScale = 0.90,
                calloutLuminosity = 0.55,
                calloutPulseLuminosity = 1.50,
                calloutPulseDecay = 3.20,
                elevationThreshold = 2.2,
                destinationRadius = 0.90,
                pulseReach = 70.0,
                pulseSpeed = 32.0,
            }),
        },
        {
            id = "builtin_wlk_velvet_phosphor",
            name = "Wide Glow",
            description = "Full-route wide ground glow with bright pulses and slow decay.",
            builtin = true,
            data = sanitizeScopeData("walking", {
                timeHorizon = 5.5,
                minHorizon = 22.0,
                maxHorizon = 48.0,
                turnAngleThreshold = 30.0,
                turnLeadIn = 4.0,
                turnLeadOut = 3.5,
                steadyScope = "full",
                separateLayerFades = true,
                separateLayerLuminosity = true,
                separateLayerDecay = true,
                nearFade = 2.0,
                farFade = 36.0,
                steadyLuminosity = 0.78,
                pulseLuminosity = 1.25,
                pulseDecay = 2.20,
                coreWidth = 0.85,
                coreLuminosity = 0.95,
                coreNearFade = 1.6,
                coreFarFade = 28.0,
                pulseCoreWidth = 1.45,
                pulseCoreLuminosity = 1.55,
                pulseCoreDecay = 0.85,
                shellWidth = 2.45,
                shellLuminosity = 0.62,
                shellNearFade = 2.4,
                shellFarFade = 44.0,
                pulseShellWidth = 3.35,
                pulseShellLuminosity = 1.12,
                pulseShellDecay = 3.25,
                ribbonWidth = 0.65,
                ribbonRadius = 0.36,
                ribbonLuminosity = 0.52,
                ribbonNearFade = 3.0,
                ribbonFarFade = 32.0,
                pulseRibbonWidth = 1.10,
                pulseRibbonRadius = 0.52,
                pulseRibbonLuminosity = 1.18,
                pulseRibbonDecay = 1.75,
                groundOffset = 0.07,
                showCallout = true,
                calloutStyle = "icon",
                calloutHeight = 1.15,
                calloutIconScale = 1.15,
                calloutTextScale = 0.95,
                calloutLuminosity = 0.72,
                calloutPulseLuminosity = 1.38,
                calloutPulseDecay = 3.40,
                elevationThreshold = 2.6,
                destinationRadius = 0.95,
                pulseReach = 72.0,
                pulseSpeed = 24.0,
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

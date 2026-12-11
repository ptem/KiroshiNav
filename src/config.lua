local Config = {}

Config.DEFAULTS = {
    enabled = true,
    showWindow = true,
    followMinimapColor = true,
    prioritizePoi = true,
    customColor = { 96, 220, 245 },
    markerColors = {
        quest      = { 255, 204, 42 },
        gig        = { 56, 232, 186 },
        ncpd       = { 94, 226, 238 },
        race       = { 255, 118, 36 },
        waypoint   = { 232, 236, 240 },
        fastTravel = { 58, 168, 255 },
        metro      = { 196, 122, 255 },
        relic      = { 56, 232, 186 },
        service    = { 82, 236, 255 },
        other      = { 96, 220, 245 },
    },
    opacity = 0.88,
    smoothFade = true,
    recalcCrossFade = true,          -- cross-fade route beam on rebuilds instead of hard-cutting
    recalcCrossFadeDuration = 0.28,  -- seconds (0.10..0.60)
    autoExposure = true,
    daylightBoost = 0.28,
    offRoadFallback = true,
    followFlightRoute = true,
    flightZOffset = -1.25,
    flightRangeScale = 4.0,
    overspeedWarn = true,
    curveSparseChords = true,
    pruneSpurs = true,
    occlusionMode = "ghost", -- "ghost" | "hide" | "off"
    occlusionTargets = "all", -- "all" | "vehicles" | "static"
    ghostAlpha = 0.15,
    occlusionMargin = 0.0,
    occlusionFade = 1.00,
    showUTurnDriving = true,
    showUTurnWalking = true,
    uTurnSuppressWhenClosing = true,
    uTurnShowRim = true,
    uTurnShowGlow = true,
    uTurnLuminosity = 1.0,
    uTurnPosX = -1, -- pixels; -1 = auto center
    uTurnPosY = -1, -- pixels; -1 = auto lower rim
    uTurnDelay = 0.55,
    uTurnWalkDelay = 1.6,

    hideInCombat = false,
    hideInAds = true,
    hideInDialogue = true,
    hideIndoors = false,
    hideInAutodrive = true,
    hideAsPassenger = true,
    hideOnMetro = true,
    hideOnPhone = true,
    hideOnRadialWheel = true,
    hideWhenVehicleOff = true,
    hideWithoutRadarLens = true,
    raceMode = "track", -- "track" | "hide"
    raceIgnoreCombat = true,
    raceHideVanillaChevrons = false,

    driving = {
        enabled = true,
        timeHorizon = 6.0,
        minHorizon = 55.0,
        maxHorizon = 176.0,
        turnAngleThreshold = 30.0,
        turnLeadIn = 18.0,
        turnLeadOut = 12.0,
        steadyScope = "full", -- "full" | "turns"
        nearOffset = 8.0,
        nearOffsetSpeedMult = 0.45,
        separateLayerFades = true,
        nearFade = 0.0,
        farFade = 130.0,
        separateLayerLuminosity = true,
        steadyLuminosity = 0.42,
        pulseLuminosity = 0.82,
        separateLayerDecay = true,
        pulseDecay = 0.70,

        coreWidth = 0.52,
        coreLuminosity = 0.0,
        coreNearFade = 0.0,
        coreFarFade = 135.0,
        pulseCoreWidth = 0.85,
        pulseCoreLuminosity = 1.00,
        pulseCoreDecay = 0.80,

        shellWidth = 0.30,
        shellLuminosity = 0.0,
        shellNearFade = 0.0,
        shellFarFade = 105.0,
        pulseShellWidth = 0.55,
        pulseShellLuminosity = 0.52,
        pulseShellDecay = 0.62,

        ribbonWidth = 0.18,
        ribbonRadius = 0.24,
        ribbonLuminosity = 0.0,
        ribbonNearFade = 0.0,
        ribbonFarFade = 85.0,
        pulseRibbonWidth = 0.44,
        pulseRibbonRadius = 0.24,
        pulseRibbonLuminosity = 0.48,
        pulseRibbonDecay = 0.55,

        groundOffset = 0.09,
        calloutStyle = "icon", -- "ground" | "icon"
        calloutHeight = 0.95,
        calloutIconScale = 1.00,
        calloutTextScale = 0.00,
        calloutLuminosity = 0.45,
        calloutPulseLuminosity = 1.00,
        calloutPulseDecay = 1.00,
        chevronStrobe = false,
        chevronFillLuminosity = 0.60,
        chevronOutlineLuminosity = 0.85,
        showCallout = true,
        showDestinationCallout = true,
        showChainedHint = false,
        chainedMaxGap = 42.0,
        destinationRadius = 2.20,
        pulseReach = 166.0,
        pulseSpeed = 135.0,
    },

    walking = {
        enabled = true,
        timeHorizon = 4.5,
        minHorizon = 22.0,
        maxHorizon = 52.0,
        turnAngleThreshold = 30.0,
        turnLeadIn = 3.8,
        turnLeadOut = 2.6,
        steadyScope = "full", -- "full" | "turns"
        nearOffset = 2.0,
        separateLayerFades = false,
        nearFade = 8.0,
        farFade = 44.0,
        separateLayerLuminosity = false,
        steadyLuminosity = 0.0,
        pulseLuminosity = 0.54,
        separateLayerDecay = false,
        pulseDecay = 0.75,

        coreWidth = 0.0,
        coreLuminosity = 0.23,
        coreNearFade = 0.0,
        coreFarFade = 20.0,
        pulseCoreWidth = 1.00,
        pulseCoreLuminosity = 0.82,
        pulseCoreDecay = 0.65,

        shellWidth = 0.0,
        shellLuminosity = 0.0,
        shellNearFade = 0.0,
        shellFarFade = 46.0,
        pulseShellWidth = 1.90,
        pulseShellLuminosity = 0.56,
        pulseShellDecay = 1.65,

        ribbonWidth = 0.0,
        ribbonRadius = 0.20,
        ribbonLuminosity = 0.0,
        ribbonNearFade = 0.0,
        ribbonFarFade = 34.0,
        pulseRibbonWidth = 0.0,
        pulseRibbonRadius = 0.20,
        pulseRibbonLuminosity = 0.0,
        pulseRibbonDecay = 0.35,

        groundOffset = 0.04,
        calloutStyle = "icon", -- "ground" | "icon"
        calloutHeight = 0.50,
        calloutIconScale = 1.00,
        calloutTextScale = 0.00,
        calloutLuminosity = 0.0,
        calloutPulseLuminosity = 0.50,
        calloutPulseDecay = 1.00,
        chevronStrobe = false,
        chevronFillLuminosity = 0.60,
        chevronOutlineLuminosity = 0.85,
        showCallout = true,
        showDestinationCallout = true,
        elevationThreshold = 2.4,
        destinationRadius = 0.0,
        pulseReach = 48.0,
        pulseSpeed = 26.0,
    },

    pulse = {
        enabled = true,
        onScanner = true,
        onNewRoute = true,
        onRecalc = true,
        onMount = true,
        onTurn = true,
        onTrajectoryShift = true,
        onDestination = false,
        autoCooldown = 1.5,
        independentEventTimers = false,
        intermittentEnabled = false,
        intermittentMovingOnly = true,
        intermittentMode = "both", -- "both" | "driving" | "walking"
        intermittentInterval = 5.0,
        intermittentResetOnPulse = true,
        intermittentResetsAutoCd = true,
    },

    audio = {
        enabled = false,
        masterVolume = 0.70,
        drivingEnabled = true,
        drivingVolume = 0.85,
        drivingLeadTime = 4.5,
        walkingEnabled = true,
        walkingVolume = 0.45,
        walkingLeadTime = 4.0,
        occlusion = false,

        turn = {
            enabled = true,
            volume = 1.00,
            cooldown = 6.0,
            syncWithPulse = true,
            playOnEveryPulse = false,
            segDuration = 0.36,
            pipsPerSeg = 2,
            sBendPipsPerSeg = 2,
            reverb = 0.38,
            note = 1, -- 0=C .. 11=B
            octave = 4,
            melody = "power_3",
            extraTone = "oct",
            melodyDir = "up", -- "up" | "down"
            harmony = "none", -- "none" | "fifth" | "octave" | "major" | "minor" | "sus2" | "sus4"
            harmonyMode = "chord", -- "chord" | "strum" | "arp"
            arpStep = 0.055,
            attack = 0.000,
            peakHold = 0.035,
            decay = 0.080,
            sustain = 0.65,
            hold = 0.070,
            release = 0.240,
        },

        uTurn = {
            enabled = true,
            volume = 0.75,
            cooldown = 8.0,
            segDuration = 0.28,
            pipsPerSeg = 1,
            reverb = 0.42,
            note = 1,
            octave = 3,
            melody = "fifth_2",
            melodyDir = "down",
            harmony = "none",
            harmonyMode = "chord",
            arpStep = 0.055,
            attack = 0.000,
            peakHold = 0.035,
            decay = 0.080,
            sustain = 0.65,
            hold = 0.080,
            release = 0.260,
        },

        arrive = {
            enabled = true,
            volume = 0.65,
            cooldown = 10.0,
            segDuration = 0.16,
            pipsPerSeg = 1,
            reverb = 0.50,
            note = 1,
            octave = 4,
            melody = "resolve_3",
            extraTone = "none",
            melodyDir = "up",
            harmony = "fifth",
            harmonyMode = "chord",
            arpStep = 0.055,
            attack = 0.000,
            peakHold = 0.035,
            decay = 0.090,
            sustain = 0.70,
            hold = 0.080,
            release = 0.280,
        },
    },

    input = {
        pulseKey = "IK_None",
        pulseMode = "tap", -- "tap" | "hold" | "chord"
        pulseModifier = "IK_None",
        toggleKey = "IK_None",
        toggleMode = "hold", -- "tap" | "hold" | "chord"
        toggleModifier = "IK_None",
        holdDuration = 0.35,
    },
}

function Config.deepCopy(src)
    if type(src) ~= "table" then return src end
    local out = {}
    for k, v in pairs(src) do
        out[k] = Config.deepCopy(v)
    end
    return out
end

function Config.mergeTyped(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then return dst end
    for k, v in pairs(dst) do
        local sv = src[k]
        if sv ~= nil then
            if type(v) == "table" and type(sv) == "table" then
                if #v > 0 and #sv == #v then
                    for i = 1, #v do
                        if type(sv[i]) == type(v[i]) then
                            v[i] = sv[i]
                        end
                    end
                else
                    Config.mergeTyped(v, sv)
                end
            elseif type(sv) == type(v) then
                dst[k] = sv
            end
        end
    end
    return dst
end

function Config.maxFarFade(profile, isDriving)
    local defFar = isDriving and 90.0 or 28.0
    if not profile then return defFar end
    if profile.separateLayerFades then
        return math.max(
            profile.coreFarFade or defFar,
            profile.shellFarFade or defFar,
            profile.ribbonFarFade or defFar
        )
    end
    return profile.farFade or defFar
end

-- Returns true when at least one steady-state beam layer has non-zero width and luminosity.
function Config.hasVisibleSteady(profile, isDriving)
    if not profile then return false end
    local sepLum = (profile.separateLayerLuminosity == true)
    local sharedSL = profile.steadyLuminosity == nil and (isDriving and 0.75 or 0.60) or profile.steadyLuminosity

    local sCoreW = profile.coreWidth == nil and 1.0 or profile.coreWidth
    local sCoreL = sepLum and (profile.coreLuminosity == nil and 0.90 or profile.coreLuminosity) or sharedSL
    if sCoreW > 0.01 and sCoreL > 0.01 then return true end

    local sShellW = profile.shellWidth == nil and 0.45 or profile.shellWidth
    local sShellL = sepLum and (profile.shellLuminosity == nil and 0.50 or profile.shellLuminosity) or sharedSL
    if sShellW > 0.01 and sShellL > 0.01 then return true end

    local sRibW = profile.ribbonWidth == nil and (isDriving and 0.80 or 0.0) or profile.ribbonWidth
    local sRibL = sepLum and (profile.ribbonLuminosity == nil and 0.65 or profile.ribbonLuminosity) or sharedSL
    return sRibW > 0.01 and sRibL > 0.01
end

-- Effective beam start clearance (m) from V, adding speed scaling while driving.
function Config.effectiveNearOffset(profile, isDriving, speed, isFlight)
    if not profile then return 0.0 end
    local maxCap = isFlight and 32.0 or (isDriving and 100.0 or 30.0)
    local base = profile.nearOffset or 0.0
    if base < 0.0 then base = 0.0 elseif base > maxCap then base = maxCap end
    if not isDriving then
        return base
    end
    local spd = speed or 0.0
    local mult = profile.nearOffsetSpeedMult or 0.0
    if spd <= 0.0 or mult <= 0.0 then
        return base
    end
    if mult > 2.5 then mult = 2.5 end
    if isFlight then
        mult = mult * 0.35
    end
    local maxReach = math.max(Config.maxFarFade(profile, true), profile.pulseReach or 0.0)
    local dynCap = math.min(maxCap, math.max(base, maxReach - 15.0))
    local eff = base + spd * mult
    if eff > dynCap then eff = dynCap end
    return eff
end

function Config.flightZOffset(cfg)
    if cfg and cfg.flightZOffset ~= nil then
        return cfg.flightZOffset
    end
    return Config.DEFAULTS.flightZOffset
end

function Config.flightRangeScale(cfg)
    local v = (cfg and cfg.flightRangeScale ~= nil) and cfg.flightRangeScale or Config.DEFAULTS.flightRangeScale
    if v < 1.0 then return 1.0 elseif v > 10.0 then return 10.0 end
    return v
end

-- Effective steady/pulse range multiplier while flying (baseline scale + high-speed boost).
function Config.flightFarScale(cfg, speed)
    local base = Config.flightRangeScale(cfg)
    local spd = speed or 0.0
    local boost = 1.0 + math.max(0.0, math.min(0.65, (spd - 45.0) / 140.0))
    return base * boost
end

-- Resolves U-turn screen position in integer pixels; negative/nil uses defaults.
function Config.resolveUTurnPos(cfg, w, h)
    local sw = math.max(1, math.floor((w or 1920) + 0.5))
    local sh = math.max(1, math.floor((h or 1080) + 0.5))
    local defX = math.floor(sw * 0.50 + 0.5)
    local defY = math.floor(sh * 0.945 + 0.5)

    local rx = cfg and cfg.uTurnPosX or -1
    local ry = cfg and cfg.uTurnPosY or -1

    local px = (rx < 0) and defX or math.floor(rx + 0.5)
    local py = (ry < 0) and defY or math.floor(ry + 0.5)

    if px < 0 then px = 0 elseif px > sw then px = sw end
    if py < 0 then py = 0 elseif py > sh then py = sh end
    return px, py, defX, defY
end

function Config.load(path)
    local cfg = Config.deepCopy(Config.DEFAULTS)
    local f = io.open(path, "r")
    if not f then return cfg end
    local raw = f:read("*a")
    f:close()
    if not raw or raw == "" then return cfg end
    local ok, decoded = pcall(json.decode, raw)
    if ok and type(decoded) == "table" then
        Config.mergeTyped(cfg, decoded)
        if cfg.raceMode ~= "track" and cfg.raceMode ~= "hide" then
            cfg.raceMode = Config.DEFAULTS.raceMode
        end
        if decoded.occlusionTargets == nil and decoded.occlusionDynamic == false then
            cfg.occlusionTargets = "static"
        end
        if cfg.occlusionTargets ~= "all" and cfg.occlusionTargets ~= "vehicles" and cfg.occlusionTargets ~= "static" then
            cfg.occlusionTargets = Config.DEFAULTS.occlusionTargets
        end
        if cfg.input then
            local validModes = { tap = true, hold = true, chord = true }
            if not validModes[cfg.input.pulseMode] then
                cfg.input.pulseMode = Config.DEFAULTS.input.pulseMode
            end
            if not validModes[cfg.input.toggleMode] then
                cfg.input.toggleMode = Config.DEFAULTS.input.toggleMode
            end
            if type(cfg.input.pulseKey) ~= "string" or cfg.input.pulseKey == "" then
                cfg.input.pulseKey = "IK_None"
            end
            if type(cfg.input.pulseModifier) ~= "string" or cfg.input.pulseModifier == "" then
                cfg.input.pulseModifier = "IK_None"
            end
            if type(cfg.input.toggleKey) ~= "string" or cfg.input.toggleKey == "" then
                cfg.input.toggleKey = "IK_None"
            end
            if type(cfg.input.toggleModifier) ~= "string" or cfg.input.toggleModifier == "" then
                cfg.input.toggleModifier = "IK_None"
            end
            local hd = tonumber(cfg.input.holdDuration)
            if not hd or hd < 0.15 or hd > 1.50 then
                cfg.input.holdDuration = Config.DEFAULTS.input.holdDuration
            end
        end
    else
        spdlog.warning("[KiroshiNav] Failed to parse config.json; using defaults.")
    end
    return cfg
end

function Config.save(path, cfg)
    local ok, encoded = pcall(json.encode, cfg)
    if not ok or not encoded then return false end
    local f = io.open(path, "w")
    if not f then return false end
    f:write(encoded)
    f:close()
    return true
end

function Config.reset()
    return Config.deepCopy(Config.DEFAULTS)
end

return Config

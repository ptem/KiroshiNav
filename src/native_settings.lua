-- Optional Native Settings UI (Settings -> Mods -> KiroshiNav) integration.
-- Pure CET Lua: no-op when Native Settings UI is absent; degrades cleanly when
-- Codeware is absent (hides raw gamepad bindings and directs keyboard users to CET).
-- Audio is intentionally omitted pending the Audio Presets Overhaul.

local Config = require("config")
local Profiles = require("profiles")

local NativeSettings = {}

local TAB_PATH     = "/kiroshinav"
local SUB_GENERAL  = "/kiroshinav/general"
local SUB_PERF     = "/kiroshinav/perf"
local SUB_CONTROLS = "/kiroshinav/controls"
local SUB_AUTOHIDE = "/kiroshinav/autohide"
local SUB_PULSE    = "/kiroshinav/pulse"
local SUB_ROUTE    = "/kiroshinav/route"
local SUB_TUNING   = "/kiroshinav/tuning"

local SUBCATEGORIES = {
    { SUB_GENERAL,  "General & Styles" },
    { SUB_PERF,     "Performance & Occlusion" },
    { SUB_CONTROLS, "Controller & Controls" },
    { SUB_AUTOHIDE, "Auto-Hide Contexts" },
    { SUB_PULSE,    "Pulse Triggers" },
    { SUB_ROUTE,    "Route, Flight & Races" },
    { SUB_TUNING,   "Advanced Tuning" },
}

local OCC_MODES = { "ghost", "hide", "off" }
local OCC_LABELS = { "Ghost (dim behind)", "Hide behind", "Off (fastest)" }

local OCC_TARGET_MODES = { "all", "vehicles", "static" }
local OCC_TARGET_LABELS = {
    "All (Buildings, Cars & Props)",
    "Buildings & Vehicles",
    "Buildings & Terrain Only",
}

local INPUT_MODES = { "tap", "hold", "chord" }
local INPUT_MODE_LABELS = { "Tap", "Hold (0.35s)", "Modifier + Button" }

local INTERMITTENT_MODES = { "both", "driving", "walking" }
local INTERMITTENT_LABELS = { "Driving + Walking", "Driving only", "Walking only" }

local RACE_MODES = { "track", "hide" }
local RACE_LABELS = { "Follow Track", "Hide" }

local AUTOHIDE_DEFS = {
    { "hideInCombat",         "Hide in Combat",                "Hide navigation during active combat." },
    { "hideInDialogue",       "Hide in Dialogue",              "Hide navigation during dialogue scenes and cutscenes." },
    { "hideInAds",            "Hide in ADS (Foot)",            "Hide walking navigation while aiming down sights." },
    { "hideIndoors",          "Hide Indoors (Foot)",           "Hide walking navigation inside interiors. Does not affect driving in tunnels or garages." },
    { "hideInAutodrive",      "Hide in Autodrive",             "Hide navigation during Autodrive, Free Roam, or Delamain Taxi rides." },
    { "hideAsPassenger",      "Hide as Passenger",             "Hide navigation when riding as a passenger." },
    { "hideOnMetro",          "Hide on Metro",                 "Hide navigation on the NCART metro." },
    { "hideOnPhone",          "Hide on Phone",                 "Hide navigation when the phone contacts or SMS overlay is open. Turn off for mods like Walk and Talk." },
    { "hideOnRadialWheel",    "Hide on Radial Wheel",          "Hide navigation while the weapon/quickslot radial wheel is open." },
    { "hideWhenVehicleOff",   "(EVS) Hide When Vehicle Off",   "Hide driving navigation until vehicle power/ignition turns on (Enhanced Vehicle System)." },
    { "hideWithoutRadarLens", "(IC) Hide Without Radar Lens",  "Hide navigation when Immersive Cyberware is installed and the Kiroshi Radar lens is unequipped." },
}

local PULSE_TRIGGER_DEFS = {
    { "onTurn",            "Pulse: Approaching Turn",      "Pulse once when approaching an upcoming turn, S-bend, or U-turn (when Event-Based Auto-Pulse is on)." },
    { "onTrajectoryShift", "Pulse: Forks, Exits & Ramps",  "Visual pulse for 12-29 deg forks, highway off-ramps, and steep ramps or stairs." },
    { "onDestination",     "Pulse: Destination / Portal",  "Pulse once on final approach to the destination or door threshold." },
    { "onScanner",         "Pulse: Activating Scanner",    "Pulse when opening the Kiroshi scanner." },
    { "onNewRoute",        "Pulse: New Waypoint / Quest",  "Pulse when selecting a new destination or switching tracked quests." },
    { "onRecalc",          "Pulse: Route Recalculation",   "Pulse when the route recalculates after leaving the path." },
    { "onMount",           "Pulse: Mounting Vehicle",      "Pulse once when entering a vehicle." },
}

local ROUTE_TOGGLE_DEFS = {
    { "prioritizePoi",     "Prioritize Custom Waypoint",   "Track a custom map pin instead of the active quest when both are set." },
    { "offRoadFallback",   "Off-Road Direct Bearing",      "Draw a terrain-following straight bearing when far off the road network." },
    { "followFlightRoute", "Follow Flight Route (LTBF)",   "Follow Let There Be Flight's 3D aerial route while flying." },
    { "overspeedWarn",     "High-Speed Turn Warning",      "Show sharp turns earlier when approaching faster than braking distance." },
    { "curveSparseChords", "Curve Sparse GPS Segments",    "Fit a smooth curve across long (>18m) sparse GPS segments on curving roads." },
    { "pruneSpurs",        "Prune GPS Spurs & Loops",      "Collapse narrow out-and-back GPS spikes and detour loops when line-of-sight is clear." },
}

local runtime = {
    ns = nil,
    active = false,
    codewareAvailable = false,
    getCfg = nil,
    getProfileStore = nil,
    onMutated = nil,
    onTabClosed = nil,
    suppress = false,
}

-- Preserved values when toggling unified Distance Text / Destination Ring off and back on.
local savedTextScale = { driving = nil, walking = nil }
local savedDestRadius = { driving = nil, walking = nil }

-- Static sync list ({ opt, get(cfg) }) plus handles for the 3 dynamic-label selectors.
local syncList = {}
local dyn = {
    driving = { opt = nil, labels = nil, entries = nil },
    walking = { opt = nil, labels = nil, entries = nil },
    turnOpt = nil,
    turnCustom = false,
}

local function clearState()
    for i = #syncList, 1, -1 do syncList[i] = nil end
    dyn.driving.opt, dyn.driving.labels, dyn.driving.entries = nil, nil, nil
    dyn.walking.opt, dyn.walking.labels, dyn.walking.entries = nil, nil, nil
    dyn.turnOpt = nil
    dyn.turnCustom = false
    savedTextScale.driving, savedTextScale.walking = nil, nil
    savedDestRadius.driving, savedDestRadius.walking = nil, nil
end

local function nsRefresh()
    if runtime.ns and runtime.ns.refresh and type(runtime.ns.version) == "number" and runtime.ns.version < 1.4 then
        pcall(runtime.ns.refresh)
    end
end

local function removeOpt(opt)
    if opt and runtime.ns and runtime.ns.removeOption then
        pcall(runtime.ns.removeOption, opt)
    end
end

local function setOpt(opt, val)
    if opt and runtime.ns and runtime.ns.setOption then
        pcall(runtime.ns.setOption, opt, val)
    end
end

local function notifyChanged()
    if runtime.onMutated then
        runtime.onMutated()
    end
end

local function idxOf(arr, val, fallback)
    for i = 1, #arr do
        if arr[i] == val then return i end
    end
    return fallback or 1
end

local function sameStringList(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then
        return false
    end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function sanitizeKey(key)
    return (type(key) == "string" and key ~= "") and key or "IK_None"
end

-- Registration helpers that wire the suppress guard, onMutated callback, and syncList in one place.
local function registerSync(opt, getter)
    if opt and getter then
        syncList[#syncList + 1] = { opt = opt, get = getter }
    end
    return opt
end

local function bindSwitch(sub, label, desc, defVal, getter, setter, optIdx)
    local cfg = runtime.getCfg()
    local opt = runtime.ns.addSwitch(sub, label, desc, getter(cfg) == true, defVal == true, function(val)
        if runtime.suppress then return end
        setter(runtime.getCfg(), val == true)
        notifyChanged()
    end, optIdx)
    return registerSync(opt, function(c) return getter(c) == true end)
end

local function bindFloat(sub, label, desc, lo, hi, step, fmt, defVal, getter, setter, optIdx)
    local cfg = runtime.getCfg()
    local opt = runtime.ns.addRangeFloat(sub, label, desc, lo, hi, step, fmt, getter(cfg), defVal, function(val)
        if runtime.suppress then return end
        setter(runtime.getCfg(), val)
        notifyChanged()
    end, optIdx)
    return registerSync(opt, getter)
end

local function bindInt(sub, label, desc, lo, hi, step, defVal, getter, setter, optIdx)
    local cfg = runtime.getCfg()
    local opt = runtime.ns.addRangeInt(sub, label, desc, lo, hi, step, getter(cfg), defVal, function(val)
        if runtime.suppress then return end
        setter(runtime.getCfg(), val)
        notifyChanged()
    end, optIdx)
    return registerSync(opt, getter)
end

local function bindSelector(sub, label, desc, labels, values, defVal, fallbackIdx, getter, setter, optIdx)
    local cfg = runtime.getCfg()
    local curIdx = idxOf(values, getter(cfg), fallbackIdx)
    local defIdx = idxOf(values, defVal, fallbackIdx)
    local opt = runtime.ns.addSelectorString(sub, label, desc, labels, curIdx, defIdx, function(idx)
        if runtime.suppress then return end
        setter(runtime.getCfg(), values[idx] or values[fallbackIdx])
        notifyChanged()
    end, optIdx)
    return registerSync(opt, function(c) return idxOf(values, getter(c), fallbackIdx) end)
end

local function bindKey(sub, label, desc, defKey, isHold, getter, setter, optIdx)
    local cfg = runtime.getCfg()
    local opt = runtime.ns.addKeyBinding(sub, label, desc, sanitizeKey(getter(cfg)), defKey, isHold, function(key)
        if runtime.suppress then return end
        setter(runtime.getCfg(), sanitizeKey(key))
        notifyChanged()
    end, optIdx)
    return registerSync(opt, function(c) return sanitizeKey(getter(c)) end)
end

local function addResetButton(sub, label, desc, resetFn, optIdx)
    local ns = runtime.ns
    if not (ns and ns.addButton) then return nil end
    return ns.addButton(sub, label, desc, "Reset", 40, function()
        if runtime.suppress then return end
        local c = runtime.getCfg()
        resetFn(c, Config.DEFAULTS)
        notifyChanged()
        NativeSettings.syncFromConfig(c, runtime.getProfileStore())
    end, optIdx)
end

local function buildProfileSelectorModel(scope, cfg, store)
    local entries = Profiles.list(scope, store)
    local matched = Profiles.detectMatch(scope, cfg, store)
    local labels, map = {}, {}
    local curIdx, defIdx = 1, 1
    local defaultId = "builtin_" .. (scope == "driving" and "drv" or "wlk") .. "_default"
    local offset = matched and 0 or 1

    if not matched then
        labels[1] = "Custom (unsaved)"
        map[1] = nil
    end
    for i, e in ipairs(entries) do
        local pos = i + offset
        labels[pos] = e.builtin and e.name or (e.name .. " (Custom)")
        map[pos] = e
        if matched and e.id == matched.id then curIdx = pos end
        if e.id == defaultId then defIdx = pos end
    end
    return labels, map, curIdx, defIdx
end

local function getUnifiedTurnState(cfg)
    local d, wk = cfg.driving, cfg.walking
    if (not d.showCallout) and (not wk.showCallout) then
        return "off"
    elseif d.showCallout and wk.showCallout and d.calloutStyle == wk.calloutStyle then
        return (d.calloutStyle == "ground") and "ground" or "icon"
    end
    return "custom"
end

local function rebuildProfileWidget(scope, cfg, store, doRefresh)
    local ns = runtime.ns
    if not ns then return end
    local slot = dyn[scope]
    local labels, map, curIdx, defIdx = buildProfileSelectorModel(scope, cfg, store)

    if slot.opt and sameStringList(slot.labels, labels) then
        slot.entries = map
        setOpt(slot.opt, curIdx)
        return
    end

    removeOpt(slot.opt)
    local isDrv = (scope == "driving")
    local label = isDrv and "Driving Style" or "Walking Style"
    local desc = isDrv
        and "Select a driving beam preset (includes custom profiles from profiles.json). Preserves turn indicator, distance text, and destination ring."
        or "Select a walking beam preset (includes custom profiles from profiles.json). Preserves turn indicator, distance text, and destination ring."

    slot.labels = labels
    slot.entries = map
    slot.opt = ns.addSelectorString(SUB_GENERAL, label, desc, labels, curIdx, defIdx, function(idx)
        if runtime.suppress then return end
        local c = runtime.getCfg()
        local picked = slot.entries and slot.entries[idx]
        if picked and Profiles.apply(scope, picked, c) then
            notifyChanged()
            runtime.suppress = true
            rebuildProfileWidget(scope, c, runtime.getProfileStore(), true)
            runtime.suppress = false
        end
    end, isDrv and 3 or 5)

    if doRefresh then nsRefresh() end
end

local function rebuildTurnIndicatorWidget(cfg, doRefresh)
    local ns = runtime.ns
    if not ns then return end
    local uState = getUnifiedTurnState(cfg)
    local wantCustom = (uState == "custom")

    if dyn.turnOpt and dyn.turnCustom == wantCustom then
        local idx = wantCustom and 1 or (uState == "icon" and 1 or (uState == "ground" and 2 or 3))
        setOpt(dyn.turnOpt, idx)
        return
    end

    removeOpt(dyn.turnOpt)
    local labels, values, curIdx, defIdx
    if wantCustom then
        labels = { "Custom (per-mode in CET)", "Floating Turn Icon", "Ground Chevrons", "Off" }
        values = { nil, "icon", "ground", "off" }
        curIdx, defIdx = 1, 2
    else
        labels = { "Floating Turn Icon", "Ground Chevrons", "Off" }
        values = { "icon", "ground", "off" }
        curIdx = uState == "icon" and 1 or (uState == "ground" and 2 or 3)
        defIdx = 1
    end

    dyn.turnCustom = wantCustom
    dyn.turnOpt = ns.addSelectorString(
        SUB_GENERAL,
        "Turn Indicator",
        "Applies to both Driving and Walking (preserved when switching styles). Override per mode in CET.",
        labels, curIdx, defIdx,
        function(idx)
            if runtime.suppress then return end
            local c = runtime.getCfg()
            local picked = values[idx]
            if picked == "off" then
                c.driving.showCallout = false
                c.walking.showCallout = false
                notifyChanged()
            elseif picked == "icon" or picked == "ground" then
                c.driving.showCallout = true
                c.walking.showCallout = true
                c.driving.calloutStyle = picked
                c.walking.calloutStyle = picked
                notifyChanged()
            else
                return
            end
            if wantCustom then
                runtime.suppress = true
                rebuildTurnIndicatorWidget(c, true)
                runtime.suppress = false
            end
        end, 7
    )
    if doRefresh then nsRefresh() end
end

local function buildAllWidgets(cfg, store)
    local ns = runtime.ns
    local DEF = Config.DEFAULTS

    -- nativeSettings.pathExists("/tab/sub") indexes data[tab].subcategories without
    -- checking data[tab], so always check TAB_PATH before probing subcategories.
    local tabExists = (ns.pathExists ~= nil) and (ns.pathExists(TAB_PATH) == true)
    if tabExists then
        for _, sub in ipairs(SUBCATEGORIES) do
            if ns.pathExists(sub[1]) and ns.removeSubcategory then
                pcall(ns.removeSubcategory, sub[1])
            end
        end
    end
    clearState()

    if not tabExists then
        ns.addTab(TAB_PATH, "KiroshiNav", function()
            if runtime.onTabClosed then runtime.onTabClosed() end
        end)
    end
    for _, sub in ipairs(SUBCATEGORIES) do
        ns.addSubcategory(sub[1], sub[2])
    end

    -- 1. General & Styles (indices 1..10 fixed so dynamic style/turn rebuilds stay in place)
    bindSwitch(SUB_GENERAL, "Enable KiroshiNav",
        "Master switch for all AR navigation visuals and pulses.",
        DEF.enabled,
        function(c) return c.enabled end,
        function(c, v) c.enabled = v end, 1)

    bindSwitch(SUB_GENERAL, "Driving Navigation",
        "Enable AR route guidance while driving.",
        DEF.driving.enabled,
        function(c) return c.driving.enabled end,
        function(c, v) c.driving.enabled = v end, 2)

    rebuildProfileWidget("driving", cfg, store, false)

    bindSwitch(SUB_GENERAL, "Walking Navigation",
        "Enable AR route guidance while on foot.",
        DEF.walking.enabled,
        function(c) return c.walking.enabled end,
        function(c, v) c.walking.enabled = v end, 4)

    rebuildProfileWidget("walking", cfg, store, false)

    bindFloat(SUB_GENERAL, "Master Opacity",
        "Overall opacity of the route beam, callouts, and wrong-way indicator.",
        0.15, 1.0, 0.01, "%.2f", DEF.opacity,
        function(c) return c.opacity end,
        function(c, v) c.opacity = v end, 6)

    rebuildTurnIndicatorWidget(cfg, false)

    bindSwitch(SUB_GENERAL, "Distance Text",
        "Show distance in meters on upcoming turn indicators (preserved when switching styles).",
        false,
        function(c) return ((c.driving.calloutTextScale or 0.0) > 0.01) or ((c.walking.calloutTextScale or 0.0) > 0.01) end,
        function(c, v)
            local dd, wd = DEF.driving, DEF.walking
            if v then
                c.driving.calloutTextScale = (savedTextScale.driving and savedTextScale.driving > 0.01)
                    and savedTextScale.driving or (dd.calloutTextScale > 0.01 and dd.calloutTextScale or 1.00)
                c.walking.calloutTextScale = (savedTextScale.walking and savedTextScale.walking > 0.01)
                    and savedTextScale.walking or (wd.calloutTextScale > 0.01 and wd.calloutTextScale or 0.75)
            else
                if (c.driving.calloutTextScale or 0.0) > 0.01 then savedTextScale.driving = c.driving.calloutTextScale end
                if (c.walking.calloutTextScale or 0.0) > 0.01 then savedTextScale.walking = c.walking.calloutTextScale end
                c.driving.calloutTextScale = 0.0
                c.walking.calloutTextScale = 0.0
            end
        end, 8)

    bindSwitch(SUB_GENERAL, "Wrong-Way Arrow",
        "Show an on-screen turn-around indicator when heading away from the route.",
        true,
        function(c) return (c.showUTurnDriving or c.showUTurnWalking) == true end,
        function(c, v) c.showUTurnDriving = v; c.showUTurnWalking = v end, 9)

    bindSwitch(SUB_GENERAL, "Destination Ring",
        "Draw a ground circle around the final destination or portal threshold (preserved when switching styles).",
        true,
        function(c) return ((c.driving.destinationRadius or 0.0) > 0.01) or ((c.walking.destinationRadius or 0.0) > 0.01) end,
        function(c, v)
            local dd, wd = DEF.driving, DEF.walking
            if v then
                c.driving.destinationRadius = (savedDestRadius.driving and savedDestRadius.driving > 0.01)
                    and savedDestRadius.driving or (dd.destinationRadius > 0.01 and dd.destinationRadius or 2.20)
                c.walking.destinationRadius = (savedDestRadius.walking and savedDestRadius.walking > 0.01)
                    and savedDestRadius.walking or (wd.destinationRadius > 0.01 and wd.destinationRadius or 0.70)
            else
                if (c.driving.destinationRadius or 0.0) > 0.01 then savedDestRadius.driving = c.driving.destinationRadius end
                if (c.walking.destinationRadius or 0.0) > 0.01 then savedDestRadius.walking = c.walking.destinationRadius end
                c.driving.destinationRadius = 0.0
                c.walking.destinationRadius = 0.0
            end
        end, 10)

    addResetButton(SUB_GENERAL, "Reset General & Styles",
        "Reset General & Styles (enable toggles, driving/walking presets, opacity, turn indicators, wrong-way arrow, and destination ring) to defaults.",
        function(c, d)
            c.enabled = d.enabled
            c.opacity = d.opacity
            c.showUTurnDriving = d.showUTurnDriving
            c.showUTurnWalking = d.showUTurnWalking
            c.driving = Config.deepCopy(d.driving)
            c.walking = Config.deepCopy(d.walking)
            savedTextScale.driving, savedTextScale.walking = nil, nil
            savedDestRadius.driving, savedDestRadius.walking = nil, nil
        end, 11)

    -- 2. Performance & Occlusion
    bindSelector(SUB_PERF, "Obstacle Occlusion",
        "How ground-projected beams and chevrons behave behind walls and terrain. Off skips all occlusion raycasts.",
        OCC_LABELS, OCC_MODES, DEF.occlusionMode, 1,
        function(c) return c.occlusionMode end,
        function(c, v) c.occlusionMode = v end)

    bindSelector(SUB_PERF, "Occlude Behind",
        "Biggest CPU/FPS setting (applies when Obstacle Occlusion is Ghost or Hide). Buildings & Terrain Only skips dynamic raycasts and per-frame car-hull refresh.",
        OCC_TARGET_LABELS, OCC_TARGET_MODES, DEF.occlusionTargets, 1,
        function(c) return c.occlusionTargets end,
        function(c, v) c.occlusionTargets = v end)

    bindFloat(SUB_PERF, "Ghost Alpha",
        "Opacity multiplier for occluded segments when Obstacle Occlusion is set to Ghost.",
        0.04, 0.40, 0.01, "%.2f", DEF.ghostAlpha,
        function(c) return c.ghostAlpha end,
        function(c, v) c.ghostAlpha = v end)

    bindSwitch(SUB_PERF, "Smooth Visibility Fade",
        "Fade navigation in and out over ~0.2s on ADS, dialogue, combat, and vehicle transitions.",
        DEF.smoothFade,
        function(c) return c.smoothFade end,
        function(c, v) c.smoothFade = v end)

    bindSwitch(SUB_PERF, "Smooth Route Transitions",
        "Sweep a smooth dissolve wave from the old route to the new route when GPS recalculates.",
        DEF.recalcCrossFade,
        function(c) return c.recalcCrossFade ~= false end,
        function(c, v) c.recalcCrossFade = v end)

    addResetButton(SUB_PERF, "Reset Performance & Occlusion",
        "Reset occlusion mode, occlusion targets, ghost alpha, and smooth fade/transition toggles to defaults.",
        function(c, d)
            c.occlusionMode = d.occlusionMode
            c.occlusionTargets = d.occlusionTargets
            c.ghostAlpha = d.ghostAlpha
            c.smoothFade = d.smoothFade
            c.recalcCrossFade = d.recalcCrossFade
        end)

    -- 3. Controller & Controls
    if runtime.codewareAvailable then
        local inpDef = DEF.input
        bindKey(SUB_CONTROLS, "Trigger Nav Pulse",
            "Bind any keyboard key or controller button to trigger a route pulse. Unbound by default.",
            inpDef.pulseKey, false,
            function(c) return c.input.pulseKey end,
            function(c, v) c.input.pulseKey = v end)

        bindSelector(SUB_CONTROLS, "Pulse Input Mode",
            "Choose Tap, Hold (0.35s), or Modifier + Button chord for Trigger Nav Pulse.",
            INPUT_MODE_LABELS, INPUT_MODES, inpDef.pulseMode, 1,
            function(c) return c.input.pulseMode end,
            function(c, v) c.input.pulseMode = v end)

        bindKey(SUB_CONTROLS, "Pulse Modifier Button",
            "Hold this button while pressing Trigger Nav Pulse (used when Pulse Input Mode is Modifier + Button).",
            inpDef.pulseModifier, true,
            function(c) return c.input.pulseModifier end,
            function(c, v) c.input.pulseModifier = v end)

        bindKey(SUB_CONTROLS, "Toggle KiroshiNav",
            "Bind any keyboard key or controller button to enable or disable KiroshiNav. Unbound by default.",
            inpDef.toggleKey, false,
            function(c) return c.input.toggleKey end,
            function(c, v) c.input.toggleKey = v end)

        bindSelector(SUB_CONTROLS, "Toggle Input Mode",
            "Hold (0.35s) or Modifier + Button is recommended on controller to prevent accidental toggles.",
            INPUT_MODE_LABELS, INPUT_MODES, inpDef.toggleMode, 2,
            function(c) return c.input.toggleMode end,
            function(c, v) c.input.toggleMode = v end)

        bindKey(SUB_CONTROLS, "Toggle Modifier Button",
            "Hold this button while pressing Toggle KiroshiNav (used when Toggle Input Mode is Modifier + Button).",
            inpDef.toggleModifier, true,
            function(c) return c.input.toggleModifier end,
            function(c, v) c.input.toggleModifier = v end)

        addResetButton(SUB_CONTROLS, "Reset Controller & Controls",
            "Unbind all controller/keyboard actions here and restore default input modes.",
            function(c, d)
                c.input = Config.deepCopy(d.input)
            end)
    elseif ns.addButton then
        ns.addButton(SUB_CONTROLS, "Controller Bindings Unavailable",
            "Install optional Codeware to bind controller buttons here. Keyboard binds are always available in CET -> Bindings.",
            "Needs Codeware", 40, function() end)
    end

    -- 4. Auto-Hide Contexts
    for _, item in ipairs(AUTOHIDE_DEFS) do
        local key, label, desc = item[1], item[2], item[3]
        bindSwitch(SUB_AUTOHIDE, label, desc, DEF[key],
            function(c) return c[key] end,
            function(c, v) c[key] = v end)
    end
    addResetButton(SUB_AUTOHIDE, "Reset Auto-Hide Contexts",
        "Reset all Auto-Hide Context toggles to defaults.",
        function(c, d)
            for _, item in ipairs(AUTOHIDE_DEFS) do
                c[item[1]] = d[item[1]]
            end
        end)

    -- 5. Pulse Triggers
    local pd = DEF.pulse
    bindSwitch(SUB_PULSE, "Event-Based Auto-Pulse",
        "Fire pulses automatically on navigation events below. Manual binds always work.",
        pd.enabled,
        function(c) return c.pulse.enabled end,
        function(c, v) c.pulse.enabled = v end)

    bindFloat(SUB_PULSE, "Event Cooldown (s)",
        "Minimum seconds between automatic event pulses.",
        0.5, 6.0, 0.1, "%.1f", pd.autoCooldown,
        function(c) return c.pulse.autoCooldown end,
        function(c, v) c.pulse.autoCooldown = v end)

    for _, item in ipairs(PULSE_TRIGGER_DEFS) do
        local key, label, desc = item[1], item[2], item[3]
        bindSwitch(SUB_PULSE, label, desc, pd[key],
            function(c) return c.pulse[key] end,
            function(c, v) c.pulse[key] = v end)
    end

    bindSwitch(SUB_PULSE, "Timer-Based Pulse",
        "Fire a route pulse repeatedly on a fixed timer.",
        pd.intermittentEnabled,
        function(c) return c.pulse.intermittentEnabled end,
        function(c, v) c.pulse.intermittentEnabled = v end)

    bindFloat(SUB_PULSE, "Timer Interval (s)",
        "Seconds between timer-based pulses (when Timer-Based Pulse is on).",
        0.5, 20.0, 0.5, "%.1f", pd.intermittentInterval,
        function(c) return c.pulse.intermittentInterval end,
        function(c, v) c.pulse.intermittentInterval = v end)

    bindSwitch(SUB_PULSE, "Timer Only While Moving",
        "Pause the periodic pulse timer while stopped or parked.",
        pd.intermittentMovingOnly,
        function(c) return c.pulse.intermittentMovingOnly end,
        function(c, v) c.pulse.intermittentMovingOnly = v end)

    bindSelector(SUB_PULSE, "Timer Mode",
        "Which locomotion modes run the timer-based pulse.",
        INTERMITTENT_LABELS, INTERMITTENT_MODES, pd.intermittentMode, 1,
        function(c) return c.pulse.intermittentMode end,
        function(c, v) c.pulse.intermittentMode = v end)

    addResetButton(SUB_PULSE, "Reset Pulse Triggers",
        "Reset automatic event triggers, cooldown, and periodic timer pulse settings to defaults.",
        function(c, d)
            c.pulse.enabled = d.pulse.enabled
            c.pulse.autoCooldown = d.pulse.autoCooldown
            for _, item in ipairs(PULSE_TRIGGER_DEFS) do
                c.pulse[item[1]] = d.pulse[item[1]]
            end
            c.pulse.intermittentEnabled = d.pulse.intermittentEnabled
            c.pulse.intermittentInterval = d.pulse.intermittentInterval
            c.pulse.intermittentMovingOnly = d.pulse.intermittentMovingOnly
            c.pulse.intermittentMode = d.pulse.intermittentMode
        end)

    -- 6. Route, Flight & Races
    bindSelector(SUB_ROUTE, "Street Race Mode",
        "Follow Track draws the course for official street races (and yields on quest detours). Hide turns navigation off during races.",
        RACE_LABELS, RACE_MODES, DEF.raceMode, 1,
        function(c) return c.raceMode end,
        function(c, v) c.raceMode = v end)

    bindSwitch(SUB_ROUTE, "Race: Show During Combat",
        "Ignore Auto-Hide on Combat while racing (when Street Race Mode is Follow Track).",
        DEF.raceIgnoreCombat,
        function(c) return c.raceIgnoreCombat end,
        function(c, v) c.raceIgnoreCombat = v end)

    bindSwitch(SUB_ROUTE, "(Codeware) Hide Vanilla Chevrons",
        "Hide the game's yellow road chevrons while racing (requires Codeware).",
        DEF.raceHideVanillaChevrons,
        function(c) return c.raceHideVanillaChevrons end,
        function(c, v) c.raceHideVanillaChevrons = v end)

    for _, item in ipairs(ROUTE_TOGGLE_DEFS) do
        local key, label, desc = item[1], item[2], item[3]
        bindSwitch(SUB_ROUTE, label, desc, DEF[key],
            function(c) return c[key] end,
            function(c, v) c[key] = v end)
    end

    bindSwitch(SUB_ROUTE, "Auto-Exposure (Daylight Boost)",
        "Boost brightness outdoors during midday hours; dampened automatically indoors and at night.",
        DEF.autoExposure,
        function(c) return c.autoExposure end,
        function(c, v) c.autoExposure = v end)

    bindInt(SUB_ROUTE, "Daylight Boost (%)",
        "Maximum midday brightness and opacity boost outdoors (when Auto-Exposure is on).",
        0, 60, 2, math.floor((DEF.daylightBoost * 100.0) + 0.5),
        function(c) return math.floor(((c.daylightBoost == nil and DEF.daylightBoost or c.daylightBoost) * 100.0) + 0.5) end,
        function(c, v) c.daylightBoost = v / 100.0 end)

    addResetButton(SUB_ROUTE, "Reset Route, Flight & Races",
        "Reset street race options, waypoint priority, off-road, flight route, GPS cleanup, and daylight boost to defaults.",
        function(c, d)
            c.raceMode = d.raceMode
            c.raceIgnoreCombat = d.raceIgnoreCombat
            c.raceHideVanillaChevrons = d.raceHideVanillaChevrons
            for _, item in ipairs(ROUTE_TOGGLE_DEFS) do
                c[item[1]] = d[item[1]]
            end
            c.autoExposure = d.autoExposure
            c.daylightBoost = d.daylightBoost
        end)

    -- 7. Advanced Tuning (Beam Layer Designer & Audio Synth live in CET overlay)
    bindSwitch(SUB_TUNING, "Color by Marker Type",
        "Match route color to the tracked marker category. Turn off to use your fixed CET override color.",
        DEF.followMinimapColor,
        function(c) return c.followMinimapColor end,
        function(c, v) c.followMinimapColor = v end)

    bindFloat(SUB_TUNING, "Occlusion Margin (m)",
        "Extra distance before and after an obstacle edge treated as occluded.",
        0.0, 1.50, 0.05, "%.2f", DEF.occlusionMargin,
        function(c) return c.occlusionMargin or DEF.occlusionMargin end,
        function(c, v) c.occlusionMargin = v end)

    bindFloat(SUB_TUNING, "Occlusion Fade (m)",
        "Distance over which the beam fades into occluded state before an obstacle edge (0.00 = hard cut).",
        0.0, 2.50, 0.05, "%.2f", DEF.occlusionFade,
        function(c) return c.occlusionFade or DEF.occlusionFade end,
        function(c, v) c.occlusionFade = v end)

    bindFloat(SUB_TUNING, "Route Transition Duration (s)",
        "Seconds for the smoothstep dissolve wave to sweep from near the player to the horizon on route changes.",
        0.10, 0.60, 0.02, "%.2f", DEF.recalcCrossFadeDuration,
        function(c) return c.recalcCrossFadeDuration or DEF.recalcCrossFadeDuration end,
        function(c, v) c.recalcCrossFadeDuration = v end)

    bindFloat(SUB_TUNING, "Flight Beam Z Offset (m)",
        "Vertical offset relative to Let There Be Flight's route line. Negative lowers the beam under the vehicle.",
        -4.0, 2.0, 0.05, "%.2f", DEF.flightZOffset,
        function(c) return Config.flightZOffset(c) end,
        function(c, v) c.flightZOffset = v end)

    bindFloat(SUB_TUNING, "Flight Beam Range",
        "Multiplier for steady beam distance and pulse reach while flying in Let There Be Flight.",
        1.0, 10.0, 0.5, "%.1f", DEF.flightRangeScale,
        function(c) return Config.flightRangeScale(c) end,
        function(c, v) c.flightRangeScale = v end)

    bindFloat(SUB_TUNING, "Wrong-Way Luminosity",
        "Brightness and opacity multiplier for the wrong-way turn-around indicator.",
        0.10, 1.60, 0.05, "%.2f", DEF.uTurnLuminosity,
        function(c) return c.uTurnLuminosity or DEF.uTurnLuminosity end,
        function(c, v) c.uTurnLuminosity = v end)

    addResetButton(SUB_TUNING, "Reset Advanced Tuning",
        "Reset marker color mode, occlusion margin/fade, transition duration, flight offset/range, and wrong-way luminosity to defaults.",
        function(c, d)
            c.followMinimapColor = d.followMinimapColor
            c.occlusionMargin = d.occlusionMargin
            c.occlusionFade = d.occlusionFade
            c.recalcCrossFadeDuration = d.recalcCrossFadeDuration
            c.flightZOffset = d.flightZOffset
            c.flightRangeScale = d.flightRangeScale
            c.uTurnLuminosity = d.uTurnLuminosity
        end)
end

function NativeSettings.isActive()
    return runtime.active == true
end

function NativeSettings.init(opts)
    opts = opts or {}
    runtime.getCfg = opts.getCfg
    runtime.getProfileStore = opts.getProfileStore
    runtime.onMutated = opts.onMutated
    runtime.onTabClosed = opts.onTabClosed
    runtime.codewareAvailable = (opts.codewareAvailable == true)

    local ns = opts.nativeSettings
    if not ns and GetMod then
        local ok, mod = pcall(GetMod, "nativeSettings")
        if ok and type(mod) == "table" then ns = mod end
    end

    if type(ns) ~= "table"
        or not (ns.addTab and ns.addSubcategory and ns.addSwitch and ns.addRangeFloat and ns.addRangeInt and ns.addSelectorString) then
        runtime.ns = nil
        runtime.active = false
        clearState()
        return false
    end

    runtime.ns = ns
    local cfg = runtime.getCfg and runtime.getCfg() or nil
    local store = runtime.getProfileStore and runtime.getProfileStore() or nil
    if not cfg then
        runtime.active = false
        return false
    end

    runtime.suppress = true
    local okBuild, err = pcall(buildAllWidgets, cfg, store)
    runtime.suppress = false
    if not okBuild then
        if spdlog and spdlog.warning then
            spdlog.warning("[KiroshiNav] Native Settings UI init failed: " .. tostring(err))
        end
        runtime.active = false
        return false
    end

    runtime.active = true
    return true
end

-- Synchronizes Native Settings UI widgets after external edits (CET ImGui, hotkeys, Reset All).
function NativeSettings.syncFromConfig(cfg, store)
    if not runtime.active or not runtime.ns or not cfg then return end
    runtime.suppress = true
    for i = 1, #syncList do
        local entry = syncList[i]
        setOpt(entry.opt, entry.get(cfg))
    end
    rebuildProfileWidget("driving", cfg, store, false)
    rebuildProfileWidget("walking", cfg, store, false)
    rebuildTurnIndicatorWidget(cfg, false)
    runtime.suppress = false
    nsRefresh()
end

function NativeSettings.shutdown()
    runtime.active = false
    runtime.ns = nil
    clearState()
end

return NativeSettings

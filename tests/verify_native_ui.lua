-- LuaJIT 2.1 verification harness for KiroshiNav Input (Codeware) and Native Settings UI.
-- Usage: luajit tests/verify_native_ui.lua [path/to/src]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
local MOD_DIR = arg[1] or (scriptDir .. "/../src")
package.path = MOD_DIR .. "/?.lua;" .. package.path

local Config = require("config")
local Profiles = require("profiles")
local Input = require("input")
local NativeSettings = require("native_settings")

local passed = 0
local function check(cond, msg)
    if not cond then
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
        os.exit(1)
    end
    passed = passed + 1
end

local function makeMockNativeSettings()
    local mock = {
        tabs = {},
        subOrder = {},
        subs = {},
        refreshCount = 0,
    }

    local function findSub(path)
        return mock.subs[path]
    end

    function mock.pathExists(path)
        if path:match("/.*/.*") then
            local tabPath = path:match("/.*/"):gsub("/$", "")
            -- Mirrors real Native Settings UI: indexing a subcategory before its parent tab exists throws.
            assert(mock.tabs[tabPath] ~= nil, "pathExists(" .. path .. ") called before parent tab " .. tabPath .. " exists")
            return mock.subs[path] ~= nil
        end
        return mock.tabs[path] ~= nil
    end

    function mock.addTab(path, label, closedCb)
        mock.tabs[path] = { path = path, label = label, closedCb = closedCb }
    end

    function mock.addSubcategory(path, label, optIdx)
        local sub = { path = path, label = label, options = {} }
        mock.subs[path] = sub
        if optIdx then
            table.insert(mock.subOrder, optIdx, path)
        else
            mock.subOrder[#mock.subOrder + 1] = path
        end
    end

    function mock.removeSubcategory(path)
        mock.subs[path] = nil
        for i = #mock.subOrder, 1, -1 do
            if mock.subOrder[i] == path then
                table.remove(mock.subOrder, i)
            end
        end
    end

    local function insertOpt(path, opt, optIdx)
        local sub = assert(findSub(path), "missing subcategory: " .. tostring(path))
        opt._sub = sub
        if optIdx and optIdx >= 1 and optIdx <= #sub.options + 1 then
            table.insert(sub.options, optIdx, opt)
        else
            sub.options[#sub.options + 1] = opt
        end
        return opt
    end

    function mock.addSwitch(path, label, desc, cur, def, cb, optIdx)
        return insertOpt(path, { kind = "switch", label = label, desc = desc, value = cur, default = def, cb = cb }, optIdx)
    end

    function mock.addRangeFloat(path, label, desc, min, max, step, fmt, cur, def, cb, optIdx)
        return insertOpt(path, { kind = "float", label = label, desc = desc, min = min, max = max, step = step, fmt = fmt, value = cur, default = def, cb = cb }, optIdx)
    end

    function mock.addRangeInt(path, label, desc, min, max, step, cur, def, cb, optIdx)
        return insertOpt(path, { kind = "int", label = label, desc = desc, min = min, max = max, step = step, value = cur, default = def, cb = cb }, optIdx)
    end

    function mock.addSelectorString(path, label, desc, elements, cur, def, cb, optIdx)
        return insertOpt(path, { kind = "selector", label = label, desc = desc, elements = elements, value = cur, default = def, cb = cb }, optIdx)
    end

    function mock.addKeyBinding(path, label, desc, cur, def, isHold, cb, optIdx)
        return insertOpt(path, { kind = "keybind", label = label, desc = desc, value = cur, default = def, isHold = isHold, cb = cb }, optIdx)
    end

    function mock.addButton(path, label, desc, buttonText, textSize, cb, optIdx)
        return insertOpt(path, { kind = "button", label = label, desc = desc, buttonText = buttonText, textSize = textSize, cb = cb }, optIdx)
    end

    function mock.removeOption(opt)
        if not opt or not opt._sub then return end
        local list = opt._sub.options
        for i = #list, 1, -1 do
            if list[i] == opt then
                table.remove(list, i)
                return
            end
        end
    end

    function mock.setOption(opt, val)
        if not opt then return end
        opt.value = val
    end

    function mock.refresh()
        mock.refreshCount = mock.refreshCount + 1
    end

    function mock.labels(path)
        local sub = assert(findSub(path), "missing sub: " .. tostring(path))
        local out = {}
        for i, o in ipairs(sub.options) do out[i] = o.label end
        return out
    end

    function mock.findOption(path, label)
        local sub = assert(findSub(path), "missing sub: " .. tostring(path))
        for _, o in ipairs(sub.options) do
            if o.label == label then return o end
        end
        return nil
    end

    function mock.totalOptions()
        local n = 0
        for _, path in ipairs(mock.subOrder) do
            n = n + #mock.subs[path].options
        end
        return n
    end

    function mock.trigger(opt, val)
        assert(opt and opt.cb, "option missing callback")
        opt.value = val
        opt.cb(val)
    end

    return mock
end

local function makeMockCodeware()
    local regs = {}
    local unregs = {}
    local cbSys = {
        RegisterCallback = function(_, evName, target, fnName)
            regs[evName] = { target = target, fnName = fnName }
        end,
        UnregisterCallback = function(_, evName, target, fnName)
            unregs[evName] = { target = target, fnName = fnName }
            regs[evName] = nil
        end,
    }
    local function newProxy(spec)
        local p = { spec = spec }
        function p:Target() return p end
        function p:Function(name) return name end
        return p
    end
    local function dispatchKey(keyName, actionName)
        local r = regs["Input/Key"]
        if not r then return end
        local cb = r.target.spec[r.fnName].callback
        cb({
            GetKey = function() return { value = keyName } end,
            GetAction = function() return { value = actionName } end,
        })
    end
    local function dispatchAxis(keyName, value)
        local r = regs["Input/Axis"]
        if not r then return end
        local cb = r.target.spec[r.fnName].callback
        cb({
            GetKey = function() return { value = keyName } end,
            GetValue = function() return value end,
        })
    end
    return {
        regs = regs,
        unregs = unregs,
        getCallbackSystem = function() return cbSys end,
        newProxy = newProxy,
        dispatchKey = dispatchKey,
        dispatchAxis = dispatchAxis,
    }
end

-- =============================================================================
-- 1. Input Module Tests
-- =============================================================================
do
    local cfg = Config.deepCopy(Config.DEFAULTS)

    -- Missing Codeware -> clean false & safe update
    local okAbsent = Input.init({ getCfg = function() return cfg end })
    check(okAbsent == false, "Input.init returns false without Codeware")
    check(Input.isAvailable() == false, "Input.isAvailable false without Codeware")
    Input.update(0.016, cfg) -- must not throw

    -- Mock Codeware present
    local cw = makeMockCodeware()
    local allowGameplay = true
    local pulseCount, toggleCount = 0, 0
    local okPresent = Input.init({
        getCfg = function() return cfg end,
        getCallbackSystem = cw.getCallbackSystem,
        newProxy = cw.newProxy,
        canFire = function(actionName)
            if not allowGameplay then return false end
            if actionName == "pulse" and not cfg.enabled then return false end
            return true
        end,
        onPulse = function() pulseCount = pulseCount + 1 end,
        onToggle = function()
            toggleCount = toggleCount + 1
            cfg.enabled = not cfg.enabled
        end,
    })
    check(okPresent == true and Input.isAvailable() == true, "Input.init succeeds with mock Codeware")
    check(cw.regs["Input/Key"] ~= nil and cw.regs["Input/Axis"] ~= nil, "Input registers Key and Axis callbacks")

    -- Unbound fires nothing
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 0 and toggleCount == 0, "unbound actions never fire")

    -- Tap mode
    cfg.input.pulseKey = "IK_Pad_RightThumb"
    cfg.input.pulseMode = "tap"
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press") -- duplicate press ignored
    check(pulseCount == 1, "tap fires once on press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 1, "tap does not fire on release")

    -- Menu / overlay blocks tap
    allowGameplay = false
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 1, "tap blocked when canFire returns false")
    allowGameplay = true

    -- Hold mode: early release cancels; full hold fires once; works even to re-enable when cfg.enabled == false
    cfg.input.toggleKey = "IK_Pad_DigitDown"
    cfg.input.toggleMode = "hold"
    cfg.input.holdDuration = 0.35

    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Press")
    Input.update(0.20, cfg)
    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Release")
    Input.update(0.20, cfg)
    check(toggleCount == 0, "hold canceled on early release")

    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Press")
    Input.update(0.20, cfg)
    check(toggleCount == 0, "hold does not fire before holdDuration")
    Input.update(0.20, cfg)
    check(toggleCount == 1 and cfg.enabled == false, "hold fires once at >= holdDuration")
    Input.update(0.50, cfg)
    check(toggleCount == 1, "hold does not refire while still held")
    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Release")

    -- While disabled: pulse blocked, toggle still allowed to turn back ON
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 1, "pulse blocked while cfg.enabled == false")

    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Press")
    Input.update(0.40, cfg)
    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Release")
    check(toggleCount == 2 and cfg.enabled == true, "toggle hold re-enables KiroshiNav")

    -- Hold canceled if menu opens mid-hold
    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Press")
    Input.update(0.20, cfg)
    allowGameplay = false
    Input.update(0.20, cfg)
    allowGameplay = true
    Input.update(0.40, cfg)
    cw.dispatchKey("IK_Pad_DigitDown", "IACT_Release")
    check(toggleCount == 2, "hold canceled if menu opens mid-hold")

    -- Chord mode with analog trigger modifier (LT + RightThumb)
    cfg.input.pulseMode = "chord"
    cfg.input.pulseModifier = "IK_Pad_LeftTrigger"
    cfg.input.pulseKey = "IK_Pad_RightThumb"

    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 1, "chord does not fire without modifier held")

    cw.dispatchAxis("IK_Pad_LeftTrigger", 0.75) -- above 0.50 press threshold
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    check(pulseCount == 2, "chord fires when analog trigger modifier is held")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")

    -- Hysteresis: 0.40 stays down, 0.20 releases
    cw.dispatchAxis("IK_Pad_LeftTrigger", 0.40)
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 3, "analog trigger hysteresis keeps modifier down at 0.40")

    cw.dispatchAxis("IK_Pad_LeftTrigger", 0.20)
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Press")
    cw.dispatchKey("IK_Pad_RightThumb", "IACT_Release")
    check(pulseCount == 3, "analog trigger releases at 0.20")

    Input.shutdown()
    check(Input.isAvailable() == false, "Input.shutdown marks unavailable")
    check(cw.unregs["Input/Key"] ~= nil and cw.unregs["Input/Axis"] ~= nil, "Input.shutdown unregisters callbacks")
end

-- =============================================================================
-- 2. Native Settings UI Module Tests
-- =============================================================================
do
    local cfg = Config.deepCopy(Config.DEFAULTS)
    local store = { driving = {}, walking = {}, audio = {} }

    -- Absent NSUI -> safe no-op
    check(NativeSettings.init({ getCfg = function() return cfg end, getProfileStore = function() return store end }) == false,
        "NativeSettings.init returns false when nativeSettings is nil")
    NativeSettings.syncFromConfig(cfg, store) -- must not throw

    -- Present NSUI WITHOUT Codeware
    local nsNoCw = makeMockNativeSettings()
    local okNoCw = NativeSettings.init({
        nativeSettings = nsNoCw,
        getCfg = function() return cfg end,
        getProfileStore = function() return store end,
        codewareAvailable = false,
    })
    check(okNoCw == true, "NativeSettings.init succeeds without Codeware")
    local ctrlNoCw = nsNoCw.labels("/kiroshinav/controls")
    check(#ctrlNoCw == 1 and ctrlNoCw[1] == "Controller Bindings Unavailable",
        "controls section degrades cleanly without Codeware")
    NativeSettings.shutdown()

    -- Present NSUI WITH Codeware + custom profile in store
    local customDrvData = Config.deepCopy(Config.DEFAULTS.driving)
    customDrvData.coreWidth = 1.75
    customDrvData.coreLuminosity = 1.20
    store.driving[1] = { id = "custom_drv_neon", name = "Night City Neon", description = "Custom test", builtin = false, data = customDrvData }

    local ns = makeMockNativeSettings()
    local mutatedCount = 0
    local closedCount = 0
    local okFull = NativeSettings.init({
        nativeSettings = ns,
        getCfg = function() return cfg end,
        getProfileStore = function() return store end,
        codewareAvailable = true,
        onMutated = function() mutatedCount = mutatedCount + 1 end,
        onTabClosed = function() closedCount = closedCount + 1 end,
    })
    check(okFull == true and NativeSettings.isActive() == true, "NativeSettings.init succeeds with Codeware")

    -- Verify exact 7 subcategories and no Audio subcategory
    check(#ns.subOrder == 7, "expected 7 subcategories, got " .. tostring(#ns.subOrder))
    check(ns.subOrder[1] == "/kiroshinav/general", "sub 1 is general")
    check(ns.subOrder[2] == "/kiroshinav/perf", "sub 2 is perf")
    check(ns.subOrder[3] == "/kiroshinav/controls", "sub 3 is controls")
    check(ns.subOrder[4] == "/kiroshinav/autohide", "sub 4 is autohide")
    check(ns.subOrder[5] == "/kiroshinav/pulse", "sub 5 is pulse")
    check(ns.subOrder[6] == "/kiroshinav/route", "sub 6 is route")
    check(ns.subOrder[7] == "/kiroshinav/tuning", "sub 7 is tuning")

    -- Static layout counts (including per-section Reset button): 11 + 6 + 7 + 12 + 14 + 12 + 8 = 70 rows
    check(#ns.subs["/kiroshinav/general"].options == 11, "general has 11 options")
    check(#ns.subs["/kiroshinav/perf"].options == 6, "perf has 6 options")
    check(#ns.subs["/kiroshinav/controls"].options == 7, "controls has 7 options")
    check(#ns.subs["/kiroshinav/autohide"].options == 12, "autohide has 12 options")
    check(#ns.subs["/kiroshinav/pulse"].options == 14, "pulse has 14 options")
    check(#ns.subs["/kiroshinav/route"].options == 12, "route has 12 options")
    check(#ns.subs["/kiroshinav/tuning"].options == 8, "tuning has 8 options")
    check(ns.totalOptions() == 70, "static menu has 70 rows, got " .. tostring(ns.totalOptions()))

    -- Custom profile appears in Driving Style selector
    local drvStyleOpt = ns.findOption("/kiroshinav/general", "Driving Style")
    check(drvStyleOpt ~= nil, "Driving Style selector exists")
    local foundCustomIdx = nil
    for i, lbl in ipairs(drvStyleOpt.elements) do
        if lbl == "Night City Neon (Custom)" then foundCustomIdx = i end
    end
    check(foundCustomIdx ~= nil, "custom profile from profiles.json appears in Driving Style")

    -- Selecting custom profile applies beam settings while preserving protected keys (calloutStyle, destinationRadius)
    cfg.driving.calloutStyle = "ground"
    cfg.driving.destinationRadius = 3.50
    ns.trigger(drvStyleOpt, foundCustomIdx)
    check(math.abs(cfg.driving.coreWidth - 1.75) < 1e-4, "custom profile applied coreWidth")
    check(cfg.driving.calloutStyle == "ground" and math.abs(cfg.driving.destinationRadius - 3.50) < 1e-4,
        "protected keys preserved on profile apply")

    -- External tweak -> syncFromConfig prepends "Custom (unsaved)" without firing callbacks
    local prevMut = mutatedCount
    cfg.driving.coreWidth = 2.95
    NativeSettings.syncFromConfig(cfg, store)
    check(mutatedCount == prevMut, "syncFromConfig does not trigger onMutated callback loops")
    drvStyleOpt = ns.findOption("/kiroshinav/general", "Driving Style")
    check(drvStyleOpt.elements[1] == "Custom (unsaved)" and drvStyleOpt.value == 1,
        "external slider edit switches Driving Style to Custom (unsaved)")

    -- Turn Indicator divergence -> syncFromConfig shows "Custom (per-mode in CET)", selecting Ground unifies both
    cfg.driving.calloutStyle = "ground"
    cfg.walking.calloutStyle = "icon"
    NativeSettings.syncFromConfig(cfg, store)
    local turnOpt = ns.findOption("/kiroshinav/general", "Turn Indicator")
    check(turnOpt.elements[1] == "Custom (per-mode in CET)" and turnOpt.value == 1, "diverged turn indicator shows Custom")
    ns.trigger(turnOpt, 3) -- Ground Chevrons
    check(cfg.driving.calloutStyle == "ground" and cfg.walking.calloutStyle == "ground", "selecting Ground Chevrons unifies both modes")
    turnOpt = ns.findOption("/kiroshinav/general", "Turn Indicator")
    check(turnOpt.elements[1] == "Floating Turn Icon" and turnOpt.value == 2, "unified Turn Indicator drops Custom entry")

    -- Performance & Occlusion mutations keep layout completely static (zero scroll jumps)
    local occOpt = ns.findOption("/kiroshinav/perf", "Obstacle Occlusion")
    local perfLabels = table.concat(ns.labels("/kiroshinav/perf"), "|")
    check(perfLabels == "Obstacle Occlusion|Occlude Behind|Ghost Alpha|Smooth Visibility Fade|Smooth Route Transitions|Reset Performance & Occlusion",
        "perf ordering matches")
    ns.trigger(occOpt, 3) -- Off
    check(cfg.occlusionMode == "off", "occlusionMode updated to off")
    check(table.concat(ns.labels("/kiroshinav/perf"), "|") == perfLabels, "perf layout stays static on toggle")
    ns.trigger(occOpt, 1) -- Ghost

    -- Controller bindings stay static and update cfg.input directly
    local pKeyOpt = ns.findOption("/kiroshinav/controls", "Trigger Nav Pulse")
    local pModeOpt = ns.findOption("/kiroshinav/controls", "Pulse Input Mode")
    local tKeyOpt = ns.findOption("/kiroshinav/controls", "Toggle KiroshiNav")
    local tModeOpt = ns.findOption("/kiroshinav/controls", "Toggle Input Mode")
    ns.trigger(pKeyOpt, "IK_Pad_RightThumb")
    ns.trigger(pModeOpt, 3)
    ns.trigger(tKeyOpt, "IK_Pad_DigitDown")
    ns.trigger(tModeOpt, 2)
    check(cfg.input.pulseKey == "IK_Pad_RightThumb" and cfg.input.pulseMode == "chord", "pulse bind & mode updated")
    check(cfg.input.toggleKey == "IK_Pad_DigitDown" and cfg.input.toggleMode == "hold", "toggle bind & mode updated")
    check(#ns.subs["/kiroshinav/controls"].options == 7, "controls layout stays static")

    -- Subcategory options mutate cfg and sync cleanly back from CET edits
    local hideCombat = ns.findOption("/kiroshinav/autohide", "Hide in Combat")
    local hidePhone = ns.findOption("/kiroshinav/autohide", "Hide on Phone")
    local hideRadial = ns.findOption("/kiroshinav/autohide", "Hide on Radial Wheel")
    check(hidePhone ~= nil and hideRadial ~= nil, "phone and radial wheel autohide switches registered")
    ns.trigger(hideCombat, true)
    ns.trigger(hidePhone, false)
    ns.trigger(hideRadial, false)
    check(cfg.hideInCombat == true, "autohide switch mutates cfg")
    check(cfg.hideOnPhone == false and cfg.hideOnRadialWheel == false, "phone and radial autohide switches mutate cfg")

    local tmrSwitch = ns.findOption("/kiroshinav/pulse", "Timer-Based Pulse")
    ns.trigger(tmrSwitch, true)
    check(cfg.pulse.intermittentEnabled == true, "pulse timer switch mutates cfg")

    local raceOpt = ns.findOption("/kiroshinav/route", "Street Race Mode")
    ns.trigger(raceOpt, 2)
    check(cfg.raceMode == "hide", "race mode selector mutates cfg")

    local colorOpt = ns.findOption("/kiroshinav/tuning", "Color by Marker Type")
    ns.trigger(colorOpt, false)
    check(cfg.followMinimapColor == false, "tuning color toggle mutates cfg")

    -- External CET edits sync to all subcategories via syncFromConfig
    cfg.hideInCombat = false
    cfg.hideOnPhone = true
    cfg.hideOnRadialWheel = true
    cfg.pulse.intermittentEnabled = false
    cfg.raceMode = "track"
    cfg.followMinimapColor = true
    cfg.daylightBoost = 0.40
    NativeSettings.syncFromConfig(cfg, store)
    check(hideCombat.value == false and hidePhone.value == true and hideRadial.value == true, "syncFromConfig updates autohide")
    check(tmrSwitch.value == false, "syncFromConfig updates pulse")
    check(raceOpt.value == 1, "syncFromConfig updates route")
    check(colorOpt.value == true, "syncFromConfig updates tuning")
    check(ns.findOption("/kiroshinav/route", "Daylight Boost (%)").value == 40, "syncFromConfig updates daylightBoost")

    -- All keybinding slots default to IK_None
    check(pKeyOpt.default == "IK_None" and tKeyOpt.default == "IK_None", "primary keybind defaults are IK_None")
    check(ns.findOption("/kiroshinav/controls", "Pulse Modifier Button").default == "IK_None", "pulse modifier defaults to IK_None")
    check(ns.findOption("/kiroshinav/controls", "Toggle Modifier Button").default == "IK_None", "toggle modifier defaults to IK_None")

    -- Per-section Reset buttons reset only their own section and sync widgets immediately
    cfg.opacity = 0.42
    cfg.occlusionMode = "off"
    cfg.hideInCombat = true
    cfg.hideOnPhone = false
    cfg.hideOnRadialWheel = false
    cfg.pulse.intermittentEnabled = true
    cfg.raceMode = "hide"
    cfg.uTurnLuminosity = 0.30
    NativeSettings.syncFromConfig(cfg, store)

    ns.findOption("/kiroshinav/perf", "Reset Performance & Occlusion").cb()
    check(cfg.occlusionMode == Config.DEFAULTS.occlusionMode and math.abs(cfg.opacity - 0.42) < 1e-4,
        "Reset Performance & Occlusion resets only perf section")

    ns.findOption("/kiroshinav/controls", "Reset Controller & Controls").cb()
    check(cfg.input.pulseKey == "IK_None" and cfg.input.toggleKey == "IK_None" and pKeyOpt.value == "IK_None",
        "Reset Controller & Controls unbinds all inputs and syncs widgets")

    ns.findOption("/kiroshinav/autohide", "Reset Auto-Hide Contexts").cb()
    check(cfg.hideInCombat == Config.DEFAULTS.hideInCombat and hideCombat.value == Config.DEFAULTS.hideInCombat
        and cfg.hideOnPhone == Config.DEFAULTS.hideOnPhone and hidePhone.value == Config.DEFAULTS.hideOnPhone
        and cfg.hideOnRadialWheel == Config.DEFAULTS.hideOnRadialWheel and hideRadial.value == Config.DEFAULTS.hideOnRadialWheel,
        "Reset Auto-Hide Contexts resets autohide")

    ns.findOption("/kiroshinav/pulse", "Reset Pulse Triggers").cb()
    check(cfg.pulse.intermittentEnabled == Config.DEFAULTS.pulse.intermittentEnabled,
        "Reset Pulse Triggers resets pulse")

    ns.findOption("/kiroshinav/route", "Reset Route, Flight & Races").cb()
    check(cfg.raceMode == Config.DEFAULTS.raceMode, "Reset Route, Flight & Races resets route/races")

    ns.findOption("/kiroshinav/tuning", "Reset Advanced Tuning").cb()
    check(math.abs(cfg.uTurnLuminosity - Config.DEFAULTS.uTurnLuminosity) < 1e-4,
        "Reset Advanced Tuning resets tuning")

    ns.findOption("/kiroshinav/general", "Reset General & Styles").cb()
    check(math.abs(cfg.opacity - Config.DEFAULTS.opacity) < 1e-4,
        "Reset General & Styles resets opacity & styles")

    -- Tab closed callback fires
    ns.tabs["/kiroshinav"].closedCb()
    check(closedCount == 1, "onTabClosed invoked when leaving tab")

    NativeSettings.shutdown()
end

print(string.format("OK: verify_native_ui passed (%d checks)", passed))

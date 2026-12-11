local Config = require("config")
local World = require("world")
local Route = require("route")
local Races = require("races")
local Render = require("render")
local Callouts = require("callouts")
local Audio = require("audio")
local Profiles = require("profiles")
local UI = require("ui")
local Perf = require("perf")
local Input = require("input")
local NativeSettings = require("native_settings")
local okDev, Dev = pcall(require, "kn_dev")
if not (okDev and type(Dev) == "table") then
    Dev = nil
else
    Perf.dev = Dev
end

local CONFIG_PATH = "config.json"
local PROFILES_PATH = "profiles.json"

local OVERLAY_FLAGS_NAMES = {
    "NoSavedSettings", "NoInputs", "NoNav", "NoResize", "NoMove",
    "NoDecoration", "NoBackground", "NoFocusOnAppearing",
    "NoBringToFrontOnFocus", "NoDocking",
}

local cfg = Config.load(CONFIG_PATH)
local profileStore = Profiles.loadStore(PROFILES_PATH)
local overlayOpen = false
local runtimeSec = 0.0

local routeTimer = 0.0
local occTimer = 0.0
local occNearTimer = 0.0
local occDue = true
local occNextStep = 0.035
local occSnap = {
    lastRoute = nil,
    lastPulse = false,
    lastManS = -999.0,
    lastMode = nil,
    lastTargets = nil,
    camX = 0.0, camY = 0.0, camZ = 0.0,
    fwdX = 0.0, fwdY = 1.0, fwdZ = 0.0,
    staticIdleSec = 0.0,
    defer = 0,
    carryPool = {},
    carryIntervals = {},
}
occSnap.carryMap = { intervals = occSnap.carryIntervals }
function occSnap.buildCarry(prevOccIntervals)
    local pool = occSnap.carryPool
    local ivs = occSnap.carryIntervals
    local nCarry = #prevOccIntervals
    for k = 1, nCarry do
        local iv = prevOccIntervals[k]
        local slot = pool[k]
        if not slot then
            slot = { 0.0, 0.0 }
            pool[k] = slot
        end
        slot[1] = iv[1]
        slot[2] = iv[2]
        ivs[k] = slot
    end
    for k = nCarry + 1, #ivs do
        ivs[k] = nil
    end
    return occSnap.carryMap
end
local daylightTimer = 0.5
local radarLensTimer = 0.25
local currentRoute = nil
local routeRebuilds = 0
local occlusionMap = {}
local fadeRoute = nil
local fadeElapsed = 0.0
local fadeDuration = 0.28
local fadeOccArcPool = {}
local fadeOccArcCount = 0
local fadeOccDrawPool = {}
local fadeOccIntervals = {}
local fadeOccMap = { intervals = fadeOccIntervals }
local lastError = nil
local beamDrawOpts = {}
local calloutDrawOpts = {}
local ringDrawOpts = {}
local uTurnDrawOpts = {}
local audioCtx = {}
local raceCtxBuf = { active = false, dt = 0.15, maxCheckpoints = 0 }
local perfFlags = {}
local uiDrawCtx = {}
local occViewBuf = World.newViewBuffer()
local drawViewBuf = World.newViewBuffer()
local playerPosBuf = { x = 0.0, y = 0.0, z = 0.0 }
local prevPlayerPosBuf = { x = 0.0, y = 0.0, z = 0.0 }
local cachedOverlayFlags = nil
local metroRideTag = nil
local raceHudActive = false
local raceMaxCheckpoints = 0
local loadingHoldTimer = 0.0
local loadingLockActive = false
local loadingLockTimer = 0.25
local lastUpdateWallSec = 0.0
local lastFrameDt = 0.016

-- Short-TTL cache for engine singletons/blackboards (0.50s TTL, wiped on session transitions)
-- and timestamp-throttled slow environment gates to avoid redundant per-frame sol2 handle allocations.
local sysCacheAt = -99.0
local sysCache = {
    reqHandler = nil,
    bbSys = nil,
    bbUiSystem = nil,
    bbAutodrive = nil,
    bbQuickSlots = nil,
    bbComDevice = nil,
    photoSys = nil,
    racingSys = nil,
    hudMgr = nil,
    psm = nil,
}
local slowCtx = {
    photoAt = -99.0,      photoActive = false,
    braindanceAt = -99.0, braindanceActive = false,
    metroAt = -99.0,      onMetro = false,
    driverAt = -99.0,     isDriver = true,
    raceAt = -99.0,       raceActive = false,
    combatAt = -99.0,     inCombat = false,
    indoorsAt = -99.0,    indoors = false,
    fwdAt = -99.0,
    psmHardAt = -99.0,    psmHardReason = nil,
    phoneAt = -99.0,      phoneOpen = false,
    dialogueAt = -99.0,   inDialogue = false,
    autodriveAt = -99.0,  autodrive = false,
    powerAt = -99.0,      powered = true,
}

local function clearSysHandles()
    sysCache.reqHandler = nil
    sysCache.bbSys = nil
    sysCache.bbUiSystem = nil
    sysCache.bbAutodrive = nil
    sysCache.bbQuickSlots = nil
    sysCache.bbComDevice = nil
    sysCache.photoSys = nil
    sysCache.racingSys = nil
    sysCache.hudMgr = nil
    sysCache.psm = nil
    sysCacheAt = runtimeSec
end

local function primeSlowCtx()
    slowCtx.photoAt = -99.0
    slowCtx.braindanceAt = -99.0
    slowCtx.metroAt = -99.0
    slowCtx.driverAt = -99.0
    slowCtx.raceAt = -99.0
    slowCtx.combatAt = -99.0
    slowCtx.indoorsAt = -99.0
    slowCtx.fwdAt = -99.0
    slowCtx.psmHardAt = -99.0
    slowCtx.phoneAt = -99.0
    slowCtx.dialogueAt = -99.0
    slowCtx.autodriveAt = -99.0
    slowCtx.powerAt = -99.0
end

local function resetSysCache()
    clearSysHandles()
    sysCacheAt = -99.0
    slowCtx.photoActive = false
    slowCtx.braindanceActive = false
    slowCtx.onMetro = false
    slowCtx.isDriver = true
    slowCtx.raceActive = false
    slowCtx.inCombat = false
    slowCtx.indoors = false
    slowCtx.psmHardReason = nil
    slowCtx.phoneOpen = false
    slowCtx.inDialogue = false
    slowCtx.autodrive = false
    slowCtx.powered = true
    primeSlowCtx()
    World.resetSessionCaches()
end

local state = {
    visible = false,
    hardHide = true,
    visAlpha = 0.0,
    reason = "init",
    hasRadarLens = true,
    isDriving = false,
    prevIsDriving = false,
    inRace = false,
    isSwimming = false,
    isDiving = false,
    mountInitialized = false,
    inVehicleTransition = false,
    vehiclePoweredOn = false,
    prevVehiclePoweredOn = false,
    mountPulsePending = false,
    mountWaitTimer = 0.0,
    mountSeatedTimer = 0.0,
    speed = 0.0,
    smoothSpeed = 0.0,
    moveSpeed = 0.0,
    isMoving = false,
    playerPos = nil,
    prevPlayerPos = nil,
    forward2D = { x = 0.0, y = 1.0 },
    moveDir2D = { x = 0.0, y = 1.0 },
    scannerActive = false,
    prevScannerActive = false,
    daylightFactor = 0.0,
    horizon = 0.0,
    turnUrgency = 0.0,
    movingTargetHidden = false,
    activeManeuver = nil,
    chainedManeuver = nil,
    wrongWay = false,
    wrongWayTimer = 0.0,
    prevHeadingDot = 1.0,
    lastRouteChangeAt = -10.0,
    destClosingSpeed = 0.0,
    uTurnAlpha = 0.0,
    uTurnDir = "left",
    uTurnChimed = false,
}

local pulse = {
    active = false,
    waves = {}, -- up to 6 concurrent traveling waves { elapsed, duration, speed, reach, startS }
    reach = 180.0,
    lastAutoAt = -10.0,
    lastEventAt = {},
    intermittentTimer = 0.0,
    lastReason = "none",
    pulsedAnchors = {}, -- spatial dedup memory { x, y, z, at } for smart approach pulses
}

local EVENT_REASONS = { "scanner", "new_route", "recalc", "mount", "turn", "shift", "dest" }

local function resetPulsedAnchors()
    pulse.pulsedAnchors = {}
end

local function remapPulseWaves(oldRoute, newRoute)
    if not oldRoute or not newRoute or #pulse.waves == 0 then return end
    local dArc = (newRoute.playerArc or 0.0) - (oldRoute.playerArc or 0.0)
    for i = 1, #pulse.waves do
        local w = pulse.waves[i]
        if w.route == oldRoute then
            w.route = newRoute
            if w.originArc then w.originArc = w.originArc + dArc end
            if w.startArc then w.startArc = w.startArc + dArc end
            if w.reachArc then w.reachArc = w.reachArc + dArc end
        end
    end
end

local function alreadyPulsedAnchor(pos, radius)
    if not pos then return true end
    local rSq = radius * radius
    for i = #pulse.pulsedAnchors, 1, -1 do
        local e = pulse.pulsedAnchors[i]
        if (runtimeSec - e.at) > 45.0 then
            table.remove(pulse.pulsedAnchors, i)
        else
            local dx, dy, dz = e.x - pos.x, e.y - pos.y, e.z - pos.z
            if (dx * dx + dy * dy + dz * dz) <= rSq then
                return true
            end
        end
    end
    return false
end

local function recordPulsedAnchor(pos)
    if not pos then return end
    pulse.pulsedAnchors[#pulse.pulsedAnchors + 1] = { x = pos.x, y = pos.y, z = pos.z, at = runtimeSec }
    if #pulse.pulsedAnchors > 16 then
        table.remove(pulse.pulsedAnchors, 1)
    end
end

local defs = nil
local enumCache = {}

local function getOverlayFlags()
    if cachedOverlayFlags ~= nil then return cachedOverlayFlags end
    local f = 0
    for _, name in ipairs(OVERLAY_FLAGS_NAMES) do
        local v = ImGuiWindowFlags[name]
        if v then f = f + v end
    end
    cachedOverlayFlags = f
    return f
end

local function ringOccMult(idx)
    if cfg.occlusionMode == "off" or not idx then return 1.0 end
    if occlusionMap[idx] == true then
        if cfg.occlusionMode == "hide" then return 0.0 end
        return math.max((cfg.ghostAlpha or 0.10) * 1.4, 0.25)
    end
    return 1.0
end

local function triggerPulse(reason, isManual, visualOnly)
    if not cfg.enabled or state.reason == "no_radar_lens" then return false end
    local isIntermittent = (reason == "intermittent")

    if isIntermittent then
        if not cfg.pulse.intermittentEnabled then return false end
        pulse.intermittentTimer = 0.0
        if cfg.pulse.intermittentResetsAutoCd then
            pulse.lastAutoAt = runtimeSec
            for _, k in ipairs(EVENT_REASONS) do
                pulse.lastEventAt[k] = runtimeSec
            end
        end
    elseif not isManual then
        if not cfg.pulse.enabled then return false end
        local key = reason or "event"
        local lastAt = cfg.pulse.independentEventTimers
            and (pulse.lastEventAt[key] or -10.0)
            or pulse.lastAutoAt
        if (runtimeSec - lastAt) < cfg.pulse.autoCooldown then return false end
        pulse.lastAutoAt = runtimeSec
        pulse.lastEventAt[key] = runtimeSec
        if cfg.pulse.intermittentResetOnPulse then
            pulse.intermittentTimer = 0.0
        end
    else
        if cfg.pulse.intermittentResetOnPulse then
            pulse.intermittentTimer = 0.0
        end
        if state.visible and state.wrongWay then
            Audio.playUTurn(state.uTurnDir, state.isDriving, cfg, runtimeSec, false)
        end
    end

    local prof = state.isDriving and cfg.driving or cfg.walking
    local isFlight = (currentRoute and currentRoute.isFlight == true)
    local curSpd = state.isDriving and math.max(state.speed or 0.0, state.smoothSpeed or 0.0) or 0.0
    local effOffset = Config.effectiveNearOffset(prof, state.isDriving, state.isDriving and state.smoothSpeed or 0.0, isFlight)
    local startS = math.max(0.4, effOffset)
    local sharedDecay = prof.pulseDecay or (state.isDriving and 1.2 or 1.0)
    local anyCallout = prof.showCallout or (prof.showDestinationCallout ~= false)
    local calloutDecay = anyCallout and (prof.calloutPulseDecay or sharedDecay) or 0.0
    local decayT = prof.separateLayerDecay
        and math.max(
            0.12,
            prof.pulseCoreDecay or sharedDecay,
            prof.pulseShellDecay or sharedDecay,
            prof.pulseRibbonDecay or sharedDecay,
            calloutDecay
        )
        or math.max(0.12, sharedDecay, calloutDecay)
    local spd = math.max(2.0, prof.pulseSpeed or (state.isDriving and 125.0 or 30.0))
    local reach = prof.pulseReach or (state.isDriving and 210.0 or 58.0)
    if Dev then Dev.repro.recordEvent(runtimeSec, "pulse", tostring(reason or "manual")) end
    if isFlight then
        -- Scale aerial pulses across the extended flight sightline and keep them outrunning high-speed flight.
        local fScale = Config.flightFarScale(cfg, curSpd)
        reach = math.min(2400.0, math.max(reach * fScale, curSpd * 3.5 + 360.0))
        local minSweepSpd = reach / 3.4
        spd = math.max(spd * math.min(3.2, math.max(1.0, fScale * 0.55)), curSpd * 1.55 + 140.0, minSweepSpd)
    end
    local travelT = math.max(0.05, math.max(0.0, reach - startS) / spd)
    local life = math.min(14.0, travelT + decayT + 0.08)

    local originArc = (currentRoute and currentRoute.playerArc) or nil
    pulse.waves[#pulse.waves + 1] = {
        elapsed = 0.0,
        duration = life,
        maxDecay = decayT,
        speed = spd,
        reach = reach,
        startS = startS,
        route = currentRoute,
        originArc = originArc,
        startArc = originArc and (originArc + effOffset) or nil,
        reachArc = originArc and (originArc + reach) or nil,
    }
    if #pulse.waves > 6 then
        table.remove(pulse.waves, 1)
    end
    local wasPulseActive = pulse.active
    pulse.active = true
    pulse.reach = reach
    pulse.lastReason = reason or "manual"
    if (not wasPulseActive) and not Config.hasVisibleSteady(prof, state.isDriving) then
        -- Refresh full-horizon occlusion immediately when waking a hidden-at-rest beam.
        occDue = true
        occTimer = 0.0
    end

    -- Trigger spatial audio with pulse for upcoming turns (skipped for visual-only shifts).
    if (not visualOnly) and state.visible and state.activeManeuver and not state.wrongWay then
        audioCtx.maneuver = state.activeManeuver
        audioCtx.destManeuver = nil
        audioCtx.routeSamples = currentRoute and currentRoute.samples or nil
        audioCtx.playerPos = state.playerPos
        audioCtx.isDriving = state.isDriving
        audioCtx.speed = state.isDriving and state.speed or state.moveSpeed
        audioCtx.cfg = cfg
        audioCtx.now = runtimeSec
        audioCtx.pulseReach = pulse.reach
        audioCtx.urgency = state.turnUrgency
        Audio.onPulse(audioCtx)
    end
    return true
end

local function cacheBbFields(rawDef, names)
    if not rawDef then return nil end
    local out = {}
    for i = 1, #names do
        local k = names[i]
        local ok, v = pcall(function() return rawDef[k] end)
        if ok and v ~= nil then
            out[k] = v
        end
    end
    return out
end

local function cacheBlackboardDefs()
    if defs ~= nil then return end
    local okRaw, rawDefs = pcall(Game.GetAllBlackboardDefs)
    if not (okRaw and rawDefs) then return end
    local function getDef(name)
        local ok, d = pcall(function() return rawDefs[name] end)
        return ok and d or nil
    end
    local uiSys = getDef("UI_System")
    local psm = getDef("PlayerStateMachine")
    local ad = getDef("UI_AutodriveData")
    local qs = getDef("UI_QuickSlotsData")
    local cd = getDef("UI_ComDevice")
    local veh = getDef("Vehicle")
    defs = {
        UI_SystemDef = uiSys,
        UI_System = cacheBbFields(uiSys, { "IsInMenu" }),
        PlayerStateMachine = cacheBbFields(psm, {
            "Vehicle", "Swimming", "DisplayDeathMenu",
            "IsControllingDevice", "IsControllingCamera",
            "EntityIDVehicleRemoteControlled", "IsUIZoomDevice",
            "IsInMinigame", "Vision", "SceneTier", "UpperBody",
        }),
        UI_AutodriveDataDef = ad,
        UI_AutodriveData = cacheBbFields(ad, {
            "AutoDriveEnabled", "FreeRoamEnabled",
            "AutoDriveDelamain", "CinematicCameraActive",
        }),
        UI_QuickSlotsDataDef = qs,
        UI_QuickSlotsData = cacheBbFields(qs, { "UIRadialContextRequest" }),
        UI_ComDeviceDef = cd,
        UI_ComDevice = cacheBbFields(cd, { "ContactsActive", "SmsMessengerActive" }),
        Vehicle = cacheBbFields(veh, { "RPMValue" }),
    }
end

local function initEnumsInner()
    cacheBlackboardDefs()
    enumCache.visionDefault = EnumInt(gamePSMVision.Default)
    enumCache.upperAim = EnumInt(gamePSMUpperBodyStates.Aim)
    if gamePSMVehicle and gamePSMVehicle.Transition then
        enumCache.vehicleTransition = EnumInt(gamePSMVehicle.Transition)
    end
    if vehicleEState and vehicleEState.On then
        enumCache.vehicleStateOn = EnumInt(vehicleEState.On)
    end
    if gamePSMSwimming then
        if gamePSMSwimming.Surface then
            enumCache.swimSurface = EnumInt(gamePSMSwimming.Surface)
        end
        if gamePSMSwimming.Diving then
            enumCache.swimDiving = EnumInt(gamePSMSwimming.Diving)
        end
    end
    if gameSaveLockReason and gameSaveLockReason.LoadingScreen then
        enumCache.lockLoadingScreen = EnumInt(gameSaveLockReason.LoadingScreen)
    end
    enumCache.ready = true
end

local function initEnums()
    if defs == nil then
        cacheBlackboardDefs()
    end
    if enumCache.ready then return end
    local ok = pcall(initEnumsInner)
    if not ok then
        enumCache.visionDefault = 0
        enumCache.upperAim = 6
    end
    if enumCache.swimSurface == nil then enumCache.swimSurface = 1 end
    if enumCache.swimDiving == nil then enumCache.swimDiving = 2 end
    if enumCache.lockLoadingScreen == nil then enumCache.lockLoadingScreen = 7 end
end

local function getBlackboardSystemCached()
    if sysCache.bbSys == nil then
        local bbSys = Game.GetBlackboardSystem()
        if IsDefined(bbSys) then
            sysCache.bbSys = bbSys
        end
    end
    return sysCache.bbSys
end

local function getBbCached(field, def)
    if not def then return nil end
    local bb = sysCache[field]
    if bb == nil then
        local bbSys = getBlackboardSystemCached()
        if bbSys then
            local fetched = bbSys:Get(def)
            if IsDefined(fetched) then
                sysCache[field] = fetched
                bb = fetched
            end
        end
    end
    return bb
end

local function getReqHandlerCached()
    if sysCache.reqHandler == nil then
        local h = Game.GetSystemRequestsHandler and Game.GetSystemRequestsHandler() or nil
        if IsDefined(h) then
            sysCache.reqHandler = h
        end
    end
    return sysCache.reqHandler
end

local function getPhotoSysCached()
    if sysCache.photoSys == nil then
        local p = Game.GetPhotoModeSystem and Game.GetPhotoModeSystem() or nil
        if IsDefined(p) then
            sysCache.photoSys = p
        end
    end
    return sysCache.photoSys
end

local function getRacingSysCached()
    if sysCache.racingSys == nil then
        local r = Game.GetRacingSystem and Game.GetRacingSystem() or nil
        if IsDefined(r) then
            sysCache.racingSys = r
        end
    end
    return sysCache.racingSys
end

local function getHudMgrCached(player)
    if sysCache.hudMgr == nil then
        local h = player.GetHudManager and player:GetHudManager() or nil
        if IsDefined(h) then
            sysCache.hudMgr = h
        end
    end
    return sysCache.hudMgr
end

local function getPsmCached(player)
    if sysCache.psm == nil then
        local p = player.GetPlayerStateMachineBlackboard and player:GetPlayerStateMachineBlackboard() or nil
        if IsDefined(p) then
            sysCache.psm = p
        end
    end
    return sysCache.psm
end

-- Static pcall helpers (avoids per-frame closure allocations in updateContext).
local function callVehIsTurnedOn(vehicle)
    if vehicle.IsTurnedOn then return vehicle:IsTurnedOn() end
    return nil
end

local function callVehPSIsOn(vehicle)
    local ps = vehicle.GetVehiclePS and vehicle:GetVehiclePS() or nil
    if IsDefined(ps) and ps.GetState then
        local st = ps:GetState()
        if enumCache.vehicleStateOn ~= nil then
            return EnumInt(st) == enumCache.vehicleStateOn
        end
        return tostring(st):find("On", 1, true) ~= nil
    end
    return nil
end

local function callVehRPM(vehicle)
    local bb = vehicle:GetBlackboard()
    return IsDefined(bb) and bb:GetFloat(defs.Vehicle.RPMValue) or nil
end

local function callHasMetroTag(player)
    if not metroRideTag then metroRideTag = CName.new("MetroRide") end
    return StatusEffectSystem.ObjectHasStatusEffectWithTag(player, metroRideTag)
end

local function callIsDriver(player)
    return VehicleComponent.IsDriver(player)
end

local function callIsPreGame()
    local handler = getReqHandlerCached()
    return handler ~= nil and handler.IsPreGame ~= nil and handler:IsPreGame() == true
end

local function callIsPhotoMode()
    local photo = getPhotoSysCached()
    return photo ~= nil and photo:IsPhotoModeActive() == true
end

local function callIsBraindance(player)
    local hud = getHudMgrCached(player)
    return hud ~= nil and hud:IsBraindanceActive() == true
end

local function callIsInMenu()
    local uiSys = defs and defs.UI_System
    if not (uiSys and uiSys.IsInMenu) then return false end
    local ui = getBbCached("bbUiSystem", defs.UI_SystemDef)
    return ui ~= nil and ui:GetBool(uiSys.IsInMenu) == true
end

-- Match only gameSaveLockReason.LoadingScreen (7, inkLoadingLayer active).
-- Never match MainMenu (6): UISystem::IsSavingLocked emits MainMenu ("In game menus present")
-- for every pause/map/inventory menu, which must stay on the "menu" path without wiping currentRoute.
local function isLoadingSaveLockReason(reason)
    if reason == nil then return false end
    if gameSaveLockReason then
        if gameSaveLockReason.LoadingScreen and reason == gameSaveLockReason.LoadingScreen then return true end
        if EnumInt then
            local okR, rv = pcall(EnumInt, reason)
            if okR and rv ~= nil and rv == enumCache.lockLoadingScreen then
                return true
            end
        end
    end
    return tostring(reason):find("LoadingScreen", 1, true) ~= nil
end

local function callHasLoadingSaveLock()
    if not (Game and Game.IsSavingLocked) then return false end
    local locked, locks = Game.IsSavingLocked()
    if not locked or type(locks) ~= "table" then return false end
    for i = 1, #locks do
        local lock = locks[i]
        if lock and isLoadingSaveLockReason(lock.reason) then
            return true
        end
    end
    return false
end

local function callIsPlayerAttached(player)
    if player.IsAttached == nil then return true end
    return player:IsAttached() == true
end

local function callIsAutodrive()
    local ad = defs and defs.UI_AutodriveData
    if not ad then return false end
    local bb = getBbCached("bbAutodrive", defs.UI_AutodriveDataDef)
    if not bb then return false end
    if ad.AutoDriveEnabled and bb:GetBool(ad.AutoDriveEnabled) then return true end
    if ad.FreeRoamEnabled and bb:GetBool(ad.FreeRoamEnabled) then return true end
    if ad.AutoDriveDelamain and bb:GetBool(ad.AutoDriveDelamain) then return true end
    return false
end

local function callIsCinematicCamera()
    local ad = defs and defs.UI_AutodriveData
    if not (ad and ad.CinematicCameraActive) then return false end
    local bb = getBbCached("bbAutodrive", defs.UI_AutodriveDataDef)
    return bb ~= nil and bb:GetBool(ad.CinematicCameraActive) == true
end

local function callIsRadialWheelOpen()
    local qs = defs and defs.UI_QuickSlotsData
    if not (qs and qs.UIRadialContextRequest) then return false end
    local bb = getBbCached("bbQuickSlots", defs.UI_QuickSlotsDataDef)
    return bb ~= nil and bb:GetBool(qs.UIRadialContextRequest) == true
end

local function callIsPhoneOverlayOpen()
    local cd = defs and defs.UI_ComDevice
    if not cd then return false end
    local bb = getBbCached("bbComDevice", defs.UI_ComDeviceDef)
    if not bb then return false end
    if cd.ContactsActive and bb:GetBool(cd.ContactsActive) then return true end
    if cd.SmsMessengerActive and bb:GetBool(cd.SmsMessengerActive) then return true end
    return false
end

local function callIsRemoteVehicleControlled(psm, keys)
    if not (psm and keys and keys.EntityIDVehicleRemoteControlled and psm.GetEntityID) then
        return false
    end
    local eid = psm:GetEntityID(keys.EntityIDVehicleRemoteControlled)
    if not eid then return false end
    if EntityID and EntityID.IsDefined then
        return EntityID.IsDefined(eid) == true
    end
    return (type(eid) == "table" and (eid.hash or 0) ~= 0) or (type(eid) == "number" and eid ~= 0)
end

local function callIsRaceInProgress()
    local rs = getRacingSysCached()
    return rs ~= nil and rs:IsRaceInProgress() == true
end

local function isRaceEndMode(mode)
    if mode == nil then return true end
    if vehicleRaceUI then
        if vehicleRaceUI.RaceEnd and mode == vehicleRaceUI.RaceEnd then return true end
        if vehicleRaceUI.Disable and mode == vehicleRaceUI.Disable then return true end
        if EnumInt then
            local okM, mv = pcall(EnumInt, mode)
            if okM and mv ~= nil then
                if vehicleRaceUI.RaceEnd then
                    local okE, ev = pcall(EnumInt, vehicleRaceUI.RaceEnd)
                    if okE and mv == ev then return true end
                end
                if vehicleRaceUI.Disable then
                    local okD, dv = pcall(EnumInt, vehicleRaceUI.Disable)
                    if okD and mv == dv then return true end
                end
            end
        end
    end
    local s = tostring(mode)
    return s:find("RaceEnd", 1, true) ~= nil or s:find("Disable", 1, true) ~= nil
end

local function callVehSpeed(vehicle)
    return math.abs(vehicle:GetCurrentSpeed())
end

local function callVehForward(vehicle)
    return vehicle:GetWorldForward()
end

local function callCamForward()
    return World.getCameraForward()
end

-- Probes VehicleObject / VehiclePS / Vehicle blackboard for ignition power; defaults to true if unavailable.
local function isVehiclePoweredOn(vehicle)
    if not IsDefined(vehicle) then return false end

    local okOn, turnedOn = pcall(callVehIsTurnedOn, vehicle)
    if okOn and type(turnedOn) == "boolean" then
        return turnedOn
    end

    local okSt, isOn = pcall(callVehPSIsOn, vehicle)
    if okSt and type(isOn) == "boolean" then
        return isOn
    end

    if defs and defs.Vehicle and defs.Vehicle.RPMValue then
        local okRpm, rpm = pcall(callVehRPM, vehicle)
        if okRpm and type(rpm) == "number" then
            return rpm > 50.0
        end
    end

    return true
end

local function setHidden(reason, isHard)
    state.visible = false
    state.reason = reason
    state.hardHide = (isHard == true)
    return false
end

local function readPsmBool(psm, key)
    return key ~= nil and psm.GetBool ~= nil and psm:GetBool(key) == true
end

local function clearRaceState(clearHud)
    if clearHud then
        raceHudActive = false
    end
    raceMaxCheckpoints = 0
    state.inRace = false
    Races.reset()
end

local function syncRaceChevrons()
    local wantHide = cfg.enabled and state.inRace and (cfg.raceMode == "track") and (cfg.raceHideVanillaChevrons == true)
    Races.syncVanillaChevrons(wantHide)
end

local function fillRaceCtx(elapsed)
    raceCtxBuf.active = state.inRace
    raceCtxBuf.dt = elapsed
    raceCtxBuf.maxCheckpoints = raceMaxCheckpoints
    raceCtxBuf.speed = state.speed
    return raceCtxBuf
end

local function resetOccSnapshot()
    occSnap.lastRoute = nil
    occSnap.staticIdleSec = 0.0
    occNearTimer = 0.0
    occNextStep = 0.045
end

local function occCameraUnchanged(view)
    if not view or not view.origin or not view.forward then return false end
    local dx = view.origin.x - occSnap.camX
    local dy = view.origin.y - occSnap.camY
    local dz = view.origin.z - occSnap.camZ
    if (dx * dx + dy * dy + dz * dz) > 0.0016 then -- > 0.04m
        return false
    end
    local dot = view.forward.x * occSnap.fwdX + view.forward.y * occSnap.fwdY + view.forward.z * occSnap.fwdZ
    return dot >= 0.9999 -- < ~0.8 deg
end

local function recordOccSnapshot(view, route, pulseActive, manS, mode, targets)
    occSnap.lastRoute = route
    occSnap.lastPulse = pulseActive == true
    occSnap.lastManS = manS
    occSnap.lastMode = mode
    occSnap.lastTargets = targets
    occSnap.staticIdleSec = 0.0
    if view and view.origin and view.forward then
        occSnap.camX, occSnap.camY, occSnap.camZ = view.origin.x, view.origin.y, view.origin.z
        occSnap.fwdX, occSnap.fwdY, occSnap.fwdZ = view.forward.x, view.forward.y, view.forward.z
    end
end

local function clearRouteForSessionTransition()
    resetSysCache()
    if currentRoute ~= nil then
        Audio.stopTrace(0.05, false)
        currentRoute = nil
    end
    fadeRoute = nil
    clearRaceState(false)
    if next(occlusionMap) ~= nil then
        occlusionMap = {}
    end
    resetOccSnapshot()
    occSnap.defer = 0
    routeTimer = 0.15
end

local function latchLoadingHold(duration)
    resetSysCache()
    if duration > loadingHoldTimer then
        loadingHoldTimer = duration
    end
    loadingLockTimer = 0.25
    state.visAlpha = 0.0
    state.uTurnAlpha = 0.0
end

local function checkSystemHardHide(player, dt)
    local okPre, preGame = pcall(callIsPreGame)
    if not okPre then
        sysCache.reqHandler = nil
    elseif preGame then
        loadingHoldTimer = 0.0
        loadingLockActive = false
        loadingLockTimer = 0.25
        clearRouteForSessionTransition()
        return "loading"
    end

    local okAtt, attached = pcall(callIsPlayerAttached, player)
    if okAtt and attached == false then
        loadingLockTimer = 0.25
        clearRouteForSessionTransition()
        return "loading"
    end

    if defs and defs.UI_System then
        local okMenu, inMenu = pcall(callIsInMenu)
        if not okMenu then
            sysCache.bbUiSystem = nil
            sysCache.bbSys = nil
        elseif inMenu then
            radarLensTimer = 0.25
            World.invalidateImmersiveCyberwareSetting()
            return "menu"
        end
    end

    -- GameInstance::IsSavingLocked scans every IGameSystem; throttle during normal gameplay
    -- (0.25 s) and poll fast (0.05 s) while hidden or after loading-observer transitions.
    local lockPollInterval = (loadingLockActive or loadingHoldTimer > 0.0) and 0.05 or 0.25
    if loadingLockTimer >= lockPollInterval then
        loadingLockTimer = 0.0
        local okLock, loadLock = pcall(callHasLoadingSaveLock)
        if okLock then
            loadingLockActive = (loadLock == true)
        end
    end

    -- Drain observer hold only when outside menus and inkLoadingLayer is inactive (prevents stuck-hide).
    if (not loadingLockActive) and loadingHoldTimer > 0.0 then
        loadingHoldTimer = math.max(0.0, loadingHoldTimer - dt)
    end

    if loadingLockActive or loadingHoldTimer > 0.0 then
        clearRouteForSessionTransition()
        return "loading"
    end

    if (runtimeSec - slowCtx.photoAt) >= 0.06 or state.reason == "photo_mode" then
        slowCtx.photoAt = runtimeSec
        local okPh, phAct = pcall(callIsPhotoMode)
        if not okPh then
            sysCache.photoSys = nil
            slowCtx.photoActive = false
        else
            slowCtx.photoActive = (phAct == true)
        end
    end
    if slowCtx.photoActive then
        return "photo_mode"
    end

    if (runtimeSec - slowCtx.braindanceAt) >= 0.15 or state.reason == "braindance" then
        slowCtx.braindanceAt = runtimeSec
        local okBd, bdAct = pcall(callIsBraindance, player)
        if not okBd then
            sysCache.hudMgr = nil
            slowCtx.braindanceActive = false
        else
            slowCtx.braindanceActive = (bdAct == true)
        end
    end
    if slowCtx.braindanceActive then
        return "braindance"
    end
    return nil
end

-- Resolves mount/dismount, climb-in transition, and swimming state before hide gates so early
-- returns cannot drop mount pulse triggers or leave vehicle/swim transition flags stale.
local function updateLocomotionState(vehicle, mounted, psm)
    if not state.mountInitialized then
        state.mountInitialized = true
        state.prevIsDriving = mounted
        state.vehiclePoweredOn = mounted and isVehiclePoweredOn(vehicle) or false
        state.prevVehiclePoweredOn = state.vehiclePoweredOn
        primeSlowCtx()
    elseif mounted and not state.prevIsDriving then
        state.mountWaitTimer = 0.0
        state.mountSeatedTimer = 0.0
        if cfg.pulse.onMount then
            state.mountPulsePending = true
        end
        -- Prime near threshold without firing immediately: GetMountedVehicle() goes non-nil
        -- ~1 frame before gamePSMVehicle.Transition sets "mounting" (which primes 0.15).
        routeTimer = 0.10
        primeSlowCtx()
    elseif not mounted and state.prevIsDriving then
        clearRaceState(true)
        state.mountPulsePending = false
        state.mountWaitTimer = 0.0
        state.mountSeatedTimer = 0.0
        state.vehiclePoweredOn = false
        state.prevVehiclePoweredOn = false
        routeTimer = 0.15
        primeSlowCtx()
    end
    state.prevIsDriving = mounted
    state.isDriving = mounted
    state.inVehicleTransition = false

    local wasSwimming = state.isSwimming
    local wasDiving = state.isDiving
    state.isSwimming = false
    state.isDiving = false

    if psm and defs and defs.PlayerStateMachine then
        local keys = defs.PlayerStateMachine
        if mounted and enumCache.vehicleTransition ~= nil and keys.Vehicle then
            if psm:GetInt(keys.Vehicle) == enumCache.vehicleTransition then
                state.inVehicleTransition = true
            end
        elseif (not mounted) and keys.Swimming then
            local swimVal = psm:GetInt(keys.Swimming)
            if swimVal == enumCache.swimSurface then
                state.isSwimming = true
            elseif swimVal == enumCache.swimDiving then
                state.isSwimming = true
                state.isDiving = true
            end
        end
    end

    if (state.isSwimming ~= wasSwimming) or (state.isDiving ~= wasDiving) then
        routeTimer = 0.15
    end
end

local function pollPsmHardHide(psm, mounted)
    if mounted and defs and defs.UI_AutodriveData then
        local okCin, cinActive = pcall(callIsCinematicCamera)
        if not okCin then
            sysCache.bbAutodrive = nil
            sysCache.bbSys = nil
        elseif cinActive then
            return "cinematic_cam"
        end
    end
    if not (psm and defs and defs.PlayerStateMachine) then
        return nil
    end
    local keys = defs.PlayerStateMachine
    if readPsmBool(psm, keys.DisplayDeathMenu) then
        return "death"
    end
    if readPsmBool(psm, keys.IsControllingDevice) or readPsmBool(psm, keys.IsControllingCamera) then
        return "device_control"
    end
    if not mounted then
        local okRem, isRemote = pcall(callIsRemoteVehicleControlled, psm, keys)
        if okRem and isRemote then
            return "remote_vehicle"
        end
    end
    if readPsmBool(psm, keys.IsUIZoomDevice) then
        return "ui_zoom"
    end
    if readPsmBool(psm, keys.IsInMinigame) then
        return "minigame"
    end
    return nil
end

local function checkPsmHardHide(psm, mounted)
    if (runtimeSec - slowCtx.psmHardAt) >= 0.06 or slowCtx.psmHardReason ~= nil or state.inVehicleTransition then
        slowCtx.psmHardAt = runtimeSec
        slowCtx.psmHardReason = pollPsmHardHide(psm, mounted)
    end
    return slowCtx.psmHardReason
end

local function checkOverlayHide()
    if cfg.hideOnRadialWheel and defs and defs.UI_QuickSlotsData then
        local okRad, radOpen = pcall(callIsRadialWheelOpen)
        if not okRad then
            sysCache.bbQuickSlots = nil
            sysCache.bbSys = nil
        elseif radOpen then
            return "radial_wheel"
        end
    end
    if cfg.hideOnPhone and defs and defs.UI_ComDevice then
        if (runtimeSec - slowCtx.phoneAt) >= 0.06 or state.reason == "phone" then
            slowCtx.phoneAt = runtimeSec
            local okPh, phOpen = pcall(callIsPhoneOverlayOpen)
            if not okPh then
                sysCache.bbComDevice = nil
                sysCache.bbSys = nil
                slowCtx.phoneOpen = false
            else
                slowCtx.phoneOpen = (phOpen == true)
            end
        end
        if slowCtx.phoneOpen then
            return "phone"
        end
    elseif slowCtx.phoneOpen then
        slowCtx.phoneOpen = false
    end
    return nil
end

local function updateContext(dt)
    if Dev then Dev.scopeBegin(Dev.SLOT.ctx_sys) end
    World.tickCaches(dt)
    initEnums()
    if (runtimeSec - sysCacheAt) >= 2.00 then
        clearSysHandles()
    end
    local player = Game.GetPlayer()
    if not IsDefined(player) then
        if Dev then Dev.scopeEnd(Dev.SLOT.ctx_sys) end
        raceHudActive = false
        loadingLockActive = false
        loadingLockTimer = 0.25
        state.isSwimming = false
        state.isDiving = false
        clearRouteForSessionTransition()
        return setHidden("no_player", true)
    end

    local pPos = player:GetWorldPosition()
    playerPosBuf.x, playerPosBuf.y, playerPosBuf.z = pPos.x, pPos.y, pPos.z
    state.playerPos = playerPosBuf

    if not cfg.enabled then
        if Dev then Dev.scopeEnd(Dev.SLOT.ctx_sys) end
        Races.restoreVanillaChevrons()
        return setHidden("disabled", true)
    end

    local sysHard = checkSystemHardHide(player, dt)
    if Dev then Dev.scopeEnd(Dev.SLOT.ctx_sys) end
    if sysHard then
        return setHidden(sysHard, true)
    end

    if Dev then Dev.scopeBegin(Dev.SLOT.ctx_loco_psm) end
    local vehicle = player:GetMountedVehicle()
    local mounted = IsDefined(vehicle)
    local psm = getPsmCached(player)
    updateLocomotionState(vehicle, mounted, psm)

    local psmHard = checkPsmHardHide(psm, mounted)
    if Dev then Dev.scopeEnd(Dev.SLOT.ctx_loco_psm) end
    if psmHard then
        return setHidden(psmHard, true)
    end

    if cfg.hideWithoutRadarLens then
        if radarLensTimer >= 0.25 then
            radarLensTimer = 0.0
            if Dev then Dev.scopeBegin(Dev.SLOT.ctx_ic_radar) end
            state.hasRadarLens = World.hasRadarLens(player)
            if Dev then Dev.scopeEnd(Dev.SLOT.ctx_ic_radar) end
        end
        if not state.hasRadarLens then
            return setHidden("no_radar_lens", false)
        end
    else
        state.hasRadarLens = true
    end

    if Dev then Dev.scopeBegin(Dev.SLOT.ctx_overlay) end
    local overlayHide = checkOverlayHide()
    if Dev then Dev.scopeEnd(Dev.SLOT.ctx_overlay) end
    if overlayHide then
        return setHidden(overlayHide, false)
    end

    local scannerActive = false
    if psm and defs and defs.PlayerStateMachine then
        local keys = defs.PlayerStateMachine
        local visionVal = psm:GetInt(keys.Vision)
        scannerActive = visionVal ~= enumCache.visionDefault

        if cfg.hideInDialogue then
            if (runtimeSec - slowCtx.dialogueAt) >= 0.08 or state.reason == "dialogue" then
                slowCtx.dialogueAt = runtimeSec
                local sceneTier = psm:GetInt(keys.SceneTier)
                slowCtx.inDialogue = (sceneTier ~= nil and sceneTier >= 3)
            end
            if slowCtx.inDialogue then
                return setHidden("dialogue", false)
            end
        end

        if cfg.hideInAds and not state.isDriving then
            if psm:GetInt(keys.UpperBody) == enumCache.upperAim then
                return setHidden("ads", false)
            end
        end
    end

    if scannerActive and not state.prevScannerActive and cfg.pulse.onScanner then
        triggerPulse("scanner", false)
    end
    state.prevScannerActive = scannerActive
    state.scannerActive = scannerActive

    local inRace = false
    if mounted then
        inRace = raceHudActive
        if not inRace then
            if (runtimeSec - slowCtx.raceAt) >= 0.15 or state.inRace then
                slowCtx.raceAt = runtimeSec
                local okRace, rActive = pcall(callIsRaceInProgress)
                if not okRace then
                    sysCache.racingSys = nil
                    slowCtx.raceActive = false
                else
                    slowCtx.raceActive = (rActive == true)
                end
            end
            inRace = slowCtx.raceActive
        else
            slowCtx.raceActive = true
        end
        if inRace ~= state.inRace then
            state.inRace = inRace
            routeTimer = 0.15
        end
        if not inRace then
            if raceMaxCheckpoints ~= 0 or Races.getActiveTrack() or Races.getHiddenChevronTrackId() then
                clearRaceState(false)
            end
        elseif cfg.raceMode ~= "track" and (Races.getActiveTrack() or Races.getHiddenChevronTrackId()) then
            Races.reset()
        end
    elseif state.inRace or Races.getActiveTrack() or Races.getHiddenChevronTrackId() then
        slowCtx.raceActive = false
        clearRaceState(false)
    end

    local ignoreCombatForRace = mounted and inRace and (cfg.raceMode == "track") and (cfg.raceIgnoreCombat == true)
    if cfg.hideInCombat and (not ignoreCombatForRace) then
        if (runtimeSec - slowCtx.combatAt) >= 0.10 or state.reason == "combat" then
            slowCtx.combatAt = runtimeSec
            slowCtx.inCombat = (player:IsInCombat() == true)
        end
        if slowCtx.inCombat then
            return setHidden("combat", false)
        end
    end

    if cfg.hideOnMetro then
        if (runtimeSec - slowCtx.metroAt) >= 0.15 or state.reason == "metro" then
            slowCtx.metroAt = runtimeSec
            local okMetro, onMetro = pcall(callHasMetroTag, player)
            slowCtx.onMetro = (okMetro and onMetro == true)
        end
        if slowCtx.onMetro then
            return setHidden("metro", false)
        end
    end

    local needFreshFwd = ((runtimeSec - slowCtx.fwdAt) >= 0.05) or ((routeTimer + dt) >= 0.15)
    if mounted then
        if cfg.hideAsPassenger then
            if (runtimeSec - slowCtx.driverAt) >= 0.25 or state.inVehicleTransition or state.reason == "passenger" then
                slowCtx.driverAt = runtimeSec
                local okDrv, isDriver = pcall(callIsDriver, player)
                if okDrv then
                    slowCtx.isDriver = (isDriver == true)
                end
            end
            if not slowCtx.isDriver then
                return setHidden("passenger", false)
            end
        end

        if cfg.hideInAutodrive and defs and defs.UI_AutodriveData then
            if (runtimeSec - slowCtx.autodriveAt) >= 0.10 or state.reason == "autodrive" then
                slowCtx.autodriveAt = runtimeSec
                local okAd, isAd = pcall(callIsAutodrive)
                if not okAd then
                    sysCache.bbAutodrive = nil
                    sysCache.bbSys = nil
                    slowCtx.autodrive = false
                else
                    slowCtx.autodrive = (isAd == true)
                end
            end
            if slowCtx.autodrive then
                return setHidden("autodrive", false)
            end
        end

        if inRace and cfg.raceMode == "hide" then
            return setHidden("race", false)
        end

        local okSpd, spd = pcall(callVehSpeed, vehicle)
        state.speed = (okSpd and spd) or 0.0
        if needFreshFwd then
            slowCtx.fwdAt = runtimeSec
            local okFwd, vf = pcall(callVehForward, vehicle)
            if okFwd and vf then
                state.forward2D.x, state.forward2D.y = vf.x, vf.y
            end
        end
        if not cfg.driving.enabled then
            return setHidden("driving_disabled", false)
        end

        local powered
        if state.speed > 0.8 then
            powered = true
            slowCtx.powered = true
            slowCtx.powerAt = runtimeSec
        else
            if (runtimeSec - slowCtx.powerAt) >= 0.10 or state.inVehicleTransition or state.reason == "vehicle_off" then
                slowCtx.powerAt = runtimeSec
                slowCtx.powered = isVehiclePoweredOn(vehicle)
            end
            powered = slowCtx.powered
        end
        if cfg.hideWhenVehicleOff and powered and (not state.prevVehiclePoweredOn) and (not state.inVehicleTransition) then
            -- Ignition turned on while seated (e.g. EVS manual start); re-arm mount pulse.
            state.mountWaitTimer = 0.0
            state.mountSeatedTimer = 0.0
            if cfg.pulse.onMount then
                state.mountPulsePending = true
            end
        end
        state.prevVehiclePoweredOn = powered
        state.vehiclePoweredOn = powered

        if state.inVehicleTransition then
            return setHidden("mounting", false)
        end
        if cfg.hideWhenVehicleOff and (not powered) then
            return setHidden("vehicle_off", false)
        end
    else
        state.speed = 0.0
        if cfg.hideIndoors then
            if (runtimeSec - slowCtx.indoorsAt) >= 0.15 or state.reason == "indoors" then
                slowCtx.indoorsAt = runtimeSec
                slowCtx.indoors = (World.isPlayerIndoors(player) == true)
            end
            if slowCtx.indoors then
                return setHidden("indoors", false)
            end
        end
        if needFreshFwd then
            slowCtx.fwdAt = runtimeSec
            local okCam, cf = pcall(callCamForward)
            if okCam and cf then
                state.forward2D.x, state.forward2D.y = cf.x, cf.y
            end
        end
        if not cfg.walking.enabled then
            return setHidden("walking_disabled", false)
        end
    end

    state.visible = true
    state.hardHide = false
    state.reason = "ok"
    return true
end

local function computeHorizon()
    local p = state.isDriving and cfg.driving or cfg.walking
    local spd = state.isDriving and state.speed or state.moveSpeed
    local lo = p.minHorizon or (state.isDriving and 75.0 or 24.0)
    local hi = math.max(lo, p.maxHorizon or (state.isDriving and 240.0 or 60.0))
    local dynamicH = spd * (p.timeHorizon or (state.isDriving and 6.5 or 4.5))
    return math.max(lo, math.min(hi, dynamicH))
end

local function computeOverspeedHorizon(baseHorizon)
    if not (cfg.overspeedWarn and state.isDriving and state.speed > 14.0) then
        return baseHorizon
    end
    local brakeDist = (state.speed * state.speed) / 22.0 + state.speed * 1.4
    local cap = math.max(baseHorizon, (cfg.driving.maxHorizon or 176.0) * 1.35)
    return math.max(baseHorizon, math.min(cap, brakeDist))
end

local function isSharpTurn(m)
    return m and m.kind == "turn" and ((m.absAngle or 0.0) >= 75.0 or m.severity == "sbend" or m.severity == "uturn")
end

local function selectUpcomingManeuver(route, horizon, overspeedHorizon)
    if not route or not route.maneuvers then return nil, nil end
    local isDriving = state.isDriving
    local profile = isDriving and cfg.driving or cfg.walking
    local minClear = isDriving and 2.5 or 1.0
    local extH = overspeedHorizon or horizon
    local primary, secondary = nil, nil

    for i = 1, #route.maneuvers do
        local m = route.maneuvers[i]
        if m.s >= minClear then
            local inRange = (m.s <= horizon) or (extH > horizon and m.s <= extH and isSharpTurn(m))
            if inRange then
                primary = m
                if m.kind == "turn" and i < #route.maneuvers then
                    local nxt = route.maneuvers[i + 1]
                    if nxt.kind == "turn" then
                        local gap = nxt.s - m.s
                        local inChainedGap = isDriving and (gap <= (cfg.driving.chainedMaxGap or 42.0))
                        local inGroundHorizon = (profile.calloutStyle == "ground") and (nxt.s <= horizon)
                        if inChainedGap or inGroundHorizon then
                            secondary = nxt
                        end
                    end
                end
                break
            end
        end
    end
    return primary, secondary
end

local function computeTurnUrgency(maneuver)
    if not (cfg.overspeedWarn and state.isDriving and state.speed > 14.0 and isSharpTurn(maneuver)) then
        return 0.0
    end
    local neededDist = (state.speed * state.speed) / 22.0 + state.speed * 1.1
    local warnStart = neededDist * 1.25
    if maneuver.s >= warnStart then
        return 0.0
    end
    local span = math.max(12.0, neededDist * 0.55)
    return math.max(0.0, math.min(1.0, (warnStart - maneuver.s) / span))
end

local function isUTurnEnabled()
    if state.isDriving then
        return cfg.showUTurnDriving == true
    end
    return cfg.showUTurnWalking == true
end

local function isInputMenuBlocked()
    if overlayOpen or loadingLockActive or loadingHoldTimer > 0.0 then
        return true
    end
    local r = state.reason
    if r == "no_player" or r == "menu" or r == "loading" or r == "photo_mode" or r == "braindance" or r == "init" then
        return true
    end
    if r == "disabled" then
        if defs and defs.UI_System then
            local okMenu, inMenu = pcall(callIsInMenu)
            if okMenu and inMenu then return true end
        end
        local okPh, phAct = pcall(callIsPhotoMode)
        if okPh and phAct then return true end
    end
    return false
end

local function canAcceptGameplayInput(actionName)
    if isInputMenuBlocked() then
        return false
    end
    if actionName == "pulse" and (not cfg.enabled) then
        return false
    end
    return true
end

local function syncNativeSettings()
    NativeSettings.syncFromConfig(cfg, profileStore)
end

local function toggleEnabledState()
    cfg.enabled = not cfg.enabled
    syncRaceChevrons()
    Config.save(CONFIG_PATH, cfg)
    syncNativeSettings()
    return cfg.enabled == true
end

local function onNativeSettingsMutated()
    syncRaceChevrons()
    occDue = true
    Config.save(CONFIG_PATH, cfg)
end

local function resetAllDefaults()
    cfg = Config.reset()
    syncRaceChevrons()
    Audio.stopTrace(0.05, true)
    Config.save(CONFIG_PATH, cfg)
    syncNativeSettings()
    return cfg
end

registerForEvent("onInit", function()
    cfg = Config.load(CONFIG_PATH)
    profileStore = Profiles.loadStore(PROFILES_PATH)
    clearRaceState(true)
    resetSysCache()
    resetOccSnapshot()
    routeTimer = 0.15
    loadingHoldTimer = 0.0
    loadingLockActive = false
    loadingLockTimer = 0.25
    lastUpdateWallSec = 0.0
    if Observe then
        pcall(Observe, "hudCarRaceController", "OnForwardVehicleRaceUIEvent", function(_, evt)
            if evt and evt.mode ~= nil then
                raceHudActive = not isRaceEndMode(evt.mode)
                if raceHudActive then
                    if type(evt.maxCheckpoints) == "number" and evt.maxCheckpoints > 0 then
                        raceMaxCheckpoints = evt.maxCheckpoints
                    end
                else
                    raceMaxCheckpoints = 0
                end
            end
        end)
        pcall(Observe, "hudCarRaceController", "OnUninitialize", function()
            raceHudActive = false
            raceMaxCheckpoints = 0
        end)
        pcall(Observe, "LoadingScreenProgressBarController", "SetProgress", function(_, progress)
            if type(progress) == "number" then
                if progress < 1.0 then
                    latchLoadingHold(0.50)
                else
                    resetSysCache()
                    loadingHoldTimer = 0.0
                    loadingLockTimer = 0.25
                end
            end
        end)
        pcall(Observe, "LoadingScreenProgressBarController", "OnUninitialize", function()
            resetSysCache()
            loadingHoldTimer = 0.0
            loadingLockTimer = 0.25
        end)
        pcall(Observe, "FastTravelSystem", "SetFastTravelStarted", function()
            latchLoadingHold(2.00)
        end)
        pcall(Observe, "FastTravelSystem", "OnLoadingScreenFinished", function(_, finished)
            if finished == true then
                resetSysCache()
                loadingHoldTimer = 0.0
                loadingLockTimer = 0.25
            end
        end)
    end
    Audio.stopTrace(0.05, true)
    Audio.ensureTracerReady(true)
    local codewareInputOk = Input.init({
        getCfg = function() return cfg end,
        canFire = canAcceptGameplayInput,
        onPulse = function()
            triggerPulse("hotkey", true)
        end,
        onToggle = toggleEnabledState,
    })
    NativeSettings.init({
        getCfg = function() return cfg end,
        getProfileStore = function() return profileStore end,
        codewareAvailable = codewareInputOk,
        onMutated = onNativeSettingsMutated,
        onTabClosed = function()
            Config.save(CONFIG_PATH, cfg)
        end,
    })
    if Dev then
        Dev.onInit({
            cfg = cfg,
            state = state,
            triggerPulse = triggerPulse,
            clearPulse = function()
                pulse.waves = {}
                pulse.active = false
            end,
            resetOcc = function()
                occlusionMap = {}
                resetOccSnapshot()
                occDue = true
                occTimer = 0.0
            end,
            forceRebuild = function()
                currentRoute = nil
                routeTimer = 0.15
                resetOccSnapshot()
                occDue = true
            end,
            hotFunctions = {
                Render.drawSplineBeam,
                World.computeRouteOcclusion,
                World.refreshNearOcclusion,
            },
        })
    end
    spdlog.info("[KiroshiNav] Initialized.")
end)

registerForEvent("onShutdown", function()
    Input.shutdown()
    NativeSettings.shutdown()
    resetSysCache()
    if Dev then Dev.onShutdown() end
    Races.restoreVanillaChevrons()
end)

registerForEvent("onOverlayOpen", function()
    overlayOpen = true
    World.invalidateDisplayCache()
end)

registerForEvent("onOverlayClose", function()
    overlayOpen = false
    radarLensTimer = 0.25
    World.invalidateDisplayCache()
    World.invalidateImmersiveCyberwareSetting()
    UI.onOverlayClose()
    Config.save(CONFIG_PATH, cfg)
end)

registerInput("kiroshi_nav_pulse", "Trigger Kiroshi Route Pulse", function(isDown)
    if isDown then
        triggerPulse("hotkey", true)
    end
end)

registerInput("kiroshi_nav_toggle", "Toggle KiroshiNav On/Off", function(isDown)
    if isDown then
        toggleEnabledState()
    end
end)

registerInput("kiroshi_nav_perf_record", "Record KiroshiNav Perf Trace (30s)", function(isDown)
    if isDown then
        Perf.toggleRecording(30.0)
    end
end)

if Dev then
    registerInput("kiroshi_nav_dev_repro_dump", "KiroshiNav Dev: Save Last 30s Repro", function(isDown)
        if isDown then
            Dev.repro.dump("")
        end
    end)
end

registerForEvent("onUpdate", function(dt)
    if not dt or dt <= 0 or dt > 0.5 then dt = 0.016 end
    lastFrameDt = dt
    if Dev then
        Dev.prof.beginUpdate(dt)
        if Dev.override.bypassAll then
            Dev.prof.endUpdate(nil)
            return
        end
        Dev.scopeBegin(Dev.SLOT.upd_total)
    end
    local prof = Perf.enabled
    local t0, ctxMs, audioMs, progressMs, routeMs, occMs = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
    local routeTick, routeRebuilt, occRan, occNearRan = false, false, false, false
    if prof then Perf.beginUpdate(dt) end

    runtimeSec = runtimeSec + dt
    if Dev then
        Dev.syncReproPause()
        Dev.repro.setClock(runtimeSec, dt)
    end
    radarLensTimer = radarLensTimer + dt
    loadingLockTimer = loadingLockTimer + dt
    lastUpdateWallSec = Perf.nowSec()

    if #pulse.waves > 0 then
        for i = #pulse.waves, 1, -1 do
            local w = pulse.waves[i]
            w.elapsed = w.elapsed + dt
            if w.elapsed >= w.duration then
                table.remove(pulse.waves, i)
            end
        end
        pulse.active = (#pulse.waves > 0)
    else
        pulse.active = false
    end

    -- Always update AudioXL voices (including UI auditions).
    if prof then t0 = Perf.nowSec() end
    if Dev then Dev.scopeBegin(Dev.SLOT.audio_upd) end
    Audio.update(dt, state.playerPos, cfg)
    if Dev then Dev.scopeEnd(Dev.SLOT.audio_upd) end
    if prof then audioMs = audioMs + (Perf.nowSec() - t0) * 1000.0 end

    if prof then t0 = Perf.nowSec() end
    if Dev then Dev.scopeBegin(Dev.SLOT.ctx_total) end
    local ctxOk = updateContext(dt)
    if Dev then Dev.scopeEnd(Dev.SLOT.ctx_total) end
    if prof then ctxMs = (Perf.nowSec() - t0) * 1000.0 end

    if Input.isAvailable() then
        Input.update(dt, cfg)
    end

    if Dev and Dev.override.idleCtxOnly then
        perfFlags.isDriving = state.isDriving
        perfFlags.visible = state.visible
        perfFlags.pulseActive = pulse.active
        perfFlags.pulseWaves = #pulse.waves
        perfFlags.routeTick = false
        perfFlags.routeRebuilt = false
        perfFlags.occRan = false
        perfFlags.occNearRan = false
        perfFlags.samples = (currentRoute and currentRoute.samples) and #currentRoute.samples or 0
        if prof then Perf.endUpdate(ctxMs, audioMs, progressMs, routeMs, occMs, perfFlags) end
        Dev.scopeEnd(Dev.SLOT.upd_total)
        Dev.prof.endUpdate(perfFlags)
        return
    end

    if not ctxOk then
        state.prevPlayerPos = nil
        state.isMoving = false
        state.wrongWay = false
        state.wrongWayTimer = 0.0
        state.uTurnChimed = false
        state.turnUrgency = 0.0
        if state.isDriving then
            if state.reason == "mounting" then
                -- Keep routeTimer primed without burning modeChanged on stale on-foot GPS points
                -- while V is still climbing in; GPSSystem switches to road lanes once seated.
                routeTimer = 0.15
            elseif state.reason == "vehicle_off" then
                -- Pre-build driving spline while seated with ignition off so it is ready on frame 1.
                routeTimer = routeTimer + dt
                if routeTimer >= 0.15 then
                    local elapsed = routeTimer
                    routeTimer = 0.0
                    routeTick = true
                    if prof then t0 = Perf.nowSec() end
                    local synced, _, rebuilt, err = Route.sync(cfg, state.playerPos, true, currentRoute, state.forward2D, nil, fillRaceCtx(elapsed))
                    if prof then routeMs = (Perf.nowSec() - t0) * 1000.0 end
                    lastError = err
                    currentRoute = synced
                    if rebuilt then
                        routeRebuilt = true
                        routeRebuilds = routeRebuilds + 1
                        occlusionMap = {}
                        resetOccSnapshot()
                        occDue = true
                        occTimer = 0.0
                    end
                end
            else
                state.mountWaitTimer = state.mountWaitTimer + dt
                if state.mountPulsePending and state.mountWaitTimer >= 8.0 then
                    state.mountPulsePending = false
                end
            end
        end
        if state.inRace or Races.getHiddenChevronTrackId() then
            syncRaceChevrons()
        end
        if (not cfg.smoothFade) or state.hardHide then
            state.visAlpha = 0.0
            state.uTurnAlpha = 0.0
        else
            state.visAlpha = math.max(0.0, state.visAlpha - dt / 0.18)
            state.uTurnAlpha = math.max(0.0, state.uTurnAlpha - dt / 0.14)
        end
        if state.visAlpha <= 0.005 then
            fadeRoute = nil
        end
        if Dev then
            Dev.repro.recordFrame(runtimeSec, dt, state, pulse)
        end
        if prof or Dev then
            perfFlags.isDriving = state.isDriving
            perfFlags.visible = false
            perfFlags.pulseActive = pulse.active
            perfFlags.pulseWaves = #pulse.waves
            perfFlags.routeTick = routeTick
            perfFlags.routeRebuilt = routeRebuilt
            perfFlags.occRan = false
            perfFlags.occNearRan = false
            perfFlags.samples = (currentRoute and currentRoute.samples) and #currentRoute.samples or 0
            if prof then Perf.endUpdate(ctxMs, audioMs, progressMs, routeMs, occMs, perfFlags) end
            if Dev then
                Dev.scopeEnd(Dev.SLOT.upd_total)
                Dev.prof.endUpdate(perfFlags)
            end
        end
        return
    end

    local targetPos = (currentRoute and (currentRoute.mappinPos or currentRoute.dest)) or nil
    local movingTargetClose = false
    if currentRoute and currentRoute.isMovingTarget and targetPos and state.playerPos then
        local dx = targetPos.x - state.playerPos.x
        local dy = targetPos.y - state.playerPos.y
        local dTarget = math.sqrt(dx * dx + dy * dy)
        local hideDist = state.isDriving and 85.0 or 28.0
        local showDist = state.isDriving and 105.0 or 36.0
        if state.movingTargetHidden then
            movingTargetClose = (dTarget < showDist)
        else
            movingTargetClose = (dTarget < hideDist)
        end
    end
    state.movingTargetHidden = movingTargetClose
    if movingTargetClose then
        state.visible = false
        state.reason = "moving_target"
        state.visAlpha = cfg.smoothFade and math.max(0.0, state.visAlpha - dt / 0.20) or 0.0
        if state.visAlpha <= 0.005 then
            fadeRoute = nil
        end
        state.wrongWay = false
        state.wrongWayTimer = 0.0
        state.uTurnChimed = false
        state.uTurnAlpha = math.max(0.0, state.uTurnAlpha - dt / 0.14)
        state.turnUrgency = 0.0
    elseif cfg.smoothFade then
        state.visAlpha = math.min(1.0, state.visAlpha + dt / 0.22)
    else
        state.visAlpha = 1.0
    end

    daylightTimer = daylightTimer + dt
    if daylightTimer >= 0.50 then
        daylightTimer = 0.0
        state.daylightFactor = cfg.autoExposure and World.getDaylightFactor(state.isDriving) or 0.0
    end

    -- dt-normalized horizontal speed and travel direction.
    if state.playerPos and state.prevPlayerPos then
        local dx = state.playerPos.x - state.prevPlayerPos.x
        local dy = state.playerPos.y - state.prevPlayerPos.y
        local stepDist = math.sqrt(dx * dx + dy * dy)
        local instSpeed = stepDist / math.max(dt, 0.005)
        if instSpeed < 120.0 then
            local spdAlpha = 1.0 - math.exp(-dt * 12.0)
            state.moveSpeed = state.moveSpeed + (instSpeed - state.moveSpeed) * spdAlpha
            if stepDist > 1e-4 and instSpeed > 0.45 then
                local nx, ny = dx / stepDist, dy / stepDist
                local prevDot = state.moveDir2D.x * nx + state.moveDir2D.y * ny
                if prevDot < -0.5 then
                    -- Antiparallel reversal: snap directly instead of blending through zero.
                    state.moveDir2D.x, state.moveDir2D.y = nx, ny
                else
                    local dirAlpha = 1.0 - math.exp(-dt * 18.0)
                    local mx = state.moveDir2D.x * (1.0 - dirAlpha) + nx * dirAlpha
                    local my = state.moveDir2D.y * (1.0 - dirAlpha) + ny * dirAlpha
                    local mLen = math.sqrt(mx * mx + my * my)
                    if mLen > 1e-4 then
                        state.moveDir2D.x, state.moveDir2D.y = mx / mLen, my / mLen
                    end
                end
            end
        end
    end
    if targetPos and state.playerPos and state.prevPlayerPos then
        local prevDx, prevDy = targetPos.x - state.prevPlayerPos.x, targetPos.y - state.prevPlayerPos.y
        local curDx, curDy = targetPos.x - state.playerPos.x, targetPos.y - state.playerPos.y
        local prevDist = math.sqrt(prevDx * prevDx + prevDy * prevDy)
        local curDist = math.sqrt(curDx * curDx + curDy * curDy)
        local instClose = (prevDist - curDist) / math.max(dt, 0.005)
        if math.abs(instClose) < 120.0 then
            -- Asymmetric EMA: react faster when switching from closing to receding.
            local rate = (instClose < 0.0 and state.destClosingSpeed > 0.0) and 30.0 or 14.0
            local cAlpha = 1.0 - math.exp(-dt * rate)
            state.destClosingSpeed = state.destClosingSpeed + (instClose - state.destClosingSpeed) * cAlpha
        end
    else
        state.destClosingSpeed = 0.0
    end
    if state.playerPos then
        prevPlayerPosBuf.x = state.playerPos.x
        prevPlayerPosBuf.y = state.playerPos.y
        prevPlayerPosBuf.z = state.playerPos.z
        state.prevPlayerPos = prevPlayerPosBuf
    end
    if state.isDriving then
        local sAlpha = 1.0 - math.exp(-dt * 5.0)
        state.smoothSpeed = state.smoothSpeed + (state.speed - state.smoothSpeed) * sAlpha
    else
        state.smoothSpeed = 0.0
    end
    state.isMoving = state.isDriving and (state.speed > 1.2 or state.moveSpeed > 1.2) or (state.moveSpeed > 0.75)

    if cfg.pulse.intermittentEnabled and currentRoute then
        local modeOk = (cfg.pulse.intermittentMode == "both")
            or (cfg.pulse.intermittentMode == "driving" and state.isDriving)
            or (cfg.pulse.intermittentMode == "walking" and not state.isDriving)
        local motionOk = (not cfg.pulse.intermittentMovingOnly) or state.isMoving
        if modeOk and motionOk then
            pulse.intermittentTimer = pulse.intermittentTimer + dt
            if pulse.intermittentTimer >= (cfg.pulse.intermittentInterval or 5.0) then
                triggerPulse("intermittent", false)
            end
        end
    end

    state.horizon = computeHorizon()

    if currentRoute then
        if prof then t0 = Perf.nowSec() end
        if Dev then Dev.scopeBegin(Dev.SLOT.route_prog) end
        Route.updatePlayerProgress(currentRoute, state.playerPos)
        if Dev then Dev.scopeEnd(Dev.SLOT.route_prog) end
        if prof then progressMs = progressMs + (Perf.nowSec() - t0) * 1000.0 end
    end
    if fadeRoute then
        fadeElapsed = fadeElapsed + dt
        if fadeElapsed >= fadeDuration then
            fadeRoute = nil
        else
            Route.updatePlayerProgress(fadeRoute, state.playerPos)
        end
    end

    routeTimer = routeTimer + dt
    if routeTimer >= 0.15 then
        local elapsed = routeTimer
        routeTimer = 0.0
        routeTick = true
        if prof then t0 = Perf.nowSec() end
        local prevRoute = currentRoute
        local swimMode = state.isDiving and "diving" or (state.isSwimming and "surface" or nil)
        if Dev then Dev.scopeBegin(Dev.SLOT.route_sync) end
        local synced, changeEvent, rebuilt, err = Route.sync(cfg, state.playerPos, state.isDriving, currentRoute, state.forward2D, swimMode, fillRaceCtx(elapsed))
        if Dev then Dev.scopeEnd(Dev.SLOT.route_sync) end
        lastError = err
        currentRoute = synced
        if not synced then
            fadeRoute = nil
            fadeOccArcCount = 0
            occSnap.defer = 0
        elseif rebuilt then
            routeRebuilt = true
            routeRebuilds = routeRebuilds + 1
            local prevOccIntervals = occlusionMap and occlusionMap.intervals or nil
            -- Carry player-relative occlusion intervals for 1 frame on same-road rebuilds so
            -- full occlusion (~64 rays) runs on frame N+1 instead of piling onto ground snapping.
            if prevRoute and changeEvent ~= "new_route" and prevOccIntervals and #prevOccIntervals > 0 then
                occlusionMap = occSnap.buildCarry(prevOccIntervals)
            else
                occlusionMap = {}
            end
            resetOccSnapshot()
            occDue = true
            occTimer = 0.0
            occSnap.defer = 1
            if Dev then Dev.repro.recordRouteSnapshot(runtimeSec, synced, changeEvent or "rebuild") end
            if prevRoute and changeEvent ~= "new_route" then
                remapPulseWaves(prevRoute, synced)
            end
            if prevRoute and state.visAlpha > 0.01 and Route.shouldCrossFade(prevRoute, synced, changeEvent, state.horizon, cfg) then
                fadeRoute = prevRoute
                fadeElapsed = 0.0
                local dur = cfg.recalcCrossFadeDuration or 0.28
                if dur < 0.10 then dur = 0.10 elseif dur > 0.60 then dur = 0.60 end
                fadeDuration = dur
                fadeOccArcCount = 0
                if prevOccIntervals and #prevOccIntervals > 0 then
                    local pArc = prevRoute.playerArc or 0.0
                    for k = 1, #prevOccIntervals do
                        local iv = prevOccIntervals[k]
                        local slot = fadeOccArcPool[k]
                        if not slot then
                            slot = { 0.0, 0.0 }
                            fadeOccArcPool[k] = slot
                        end
                        slot[1] = iv[1] + pArc
                        slot[2] = iv[2] + pArc
                        fadeOccArcCount = k
                    end
                end
            end
        end
        if synced then
            if not rebuilt then
                if Dev then Dev.scopeBegin(Dev.SLOT.route_refresh) end
                local refreshed = Route.refreshUnsnapped(synced, state.isDriving)
                if Dev then
                    Dev.scopeEnd(Dev.SLOT.route_refresh)
                    if refreshed then Dev.repro.recordRouteSnapshot(runtimeSec, synced, "refresh_unsnapped") end
                end
            end
            if changeEvent == "new_route" then
                state.lastRouteChangeAt = runtimeSec
                Audio.resetRouteMemory()
                resetPulsedAnchors()
                if cfg.pulse.onNewRoute then
                    triggerPulse("new_route", false)
                end
            elseif changeEvent == "recalc" then
                Audio.resetRouteMemory()
                if cfg.pulse.onRecalc then
                    triggerPulse("recalc", false)
                end
            end
        else
            Audio.resetRouteMemory()
            resetPulsedAnchors()
        end
        if prof then routeMs = (Perf.nowSec() - t0) * 1000.0 end
    end

    if state.inRace or Races.getHiddenChevronTrackId() then
        if Dev then Dev.scopeBegin(Dev.SLOT.races) end
        syncRaceChevrons()
        if Dev then Dev.scopeEnd(Dev.SLOT.races) end
    end

    if prof then t0 = Perf.nowSec() end
    if Dev then Dev.scopeBegin(Dev.SLOT.route_prog) end
    local overspeedH = computeOverspeedHorizon(state.horizon)
    state.activeManeuver, state.chainedManeuver = selectUpcomingManeuver(currentRoute, state.horizon, overspeedH)
    state.turnUrgency = computeTurnUrgency(state.activeManeuver)
    if Dev then Dev.scopeEnd(Dev.SLOT.route_prog) end
    if prof then progressMs = progressMs + (Perf.nowSec() - t0) * 1000.0 end

    -- Mount pulse: waits for climb-in (and ignition if hideWhenVehicleOff) plus a 0.15s delay unless rolling.
    if state.mountPulsePending then
        state.mountWaitTimer = state.mountWaitTimer + dt
        local powerOk = (not cfg.hideWhenVehicleOff) or state.vehiclePoweredOn
        if (not cfg.pulse.enabled) or (not cfg.pulse.onMount) or (not state.isDriving) or state.mountWaitTimer >= 8.0 then
            state.mountPulsePending = false
        elseif (not state.inVehicleTransition) and powerOk and currentRoute and currentRoute.isDriving then
            state.mountSeatedTimer = state.mountSeatedTimer + dt
            if state.mountSeatedTimer >= 0.15 or state.speed > 0.8 then
                if triggerPulse("mount", false, false) then
                    state.mountPulsePending = false
                end
            end
        end
    end

    -- Approach pulses for upcoming turns, visual-only trajectory shifts, and destination.
    if state.visible and cfg.pulse.enabled and currentRoute and not state.wrongWay then
        local effSpeed = state.isDriving and state.speed or state.moveSpeed
        local m = state.activeManeuver
        local destM = currentRoute.maneuvers and currentRoute.maneuvers[#currentRoute.maneuvers] or nil

        if cfg.pulse.onTurn and m and m.kind == "turn" then
            local minS = state.isDriving and 5.0 or 1.8
            local turnRange = state.isDriving
                and math.max(48.0, math.min(155.0, effSpeed * 5.2))
                or  math.max(11.0, math.min(30.0, math.max(effSpeed, 1.8) * 4.2))
            if state.turnUrgency > 0.05 then
                turnRange = math.max(turnRange, overspeedH)
            end
            if m.s >= minS and m.s <= turnRange then
                local dedupR = state.isDriving and 14.0 or 4.5
                if not alreadyPulsedAnchor(m.pos, dedupR) then
                    if triggerPulse("turn", false, false) then
                        recordPulsedAnchor(m.pos)
                    end
                end
            end
        end

        if cfg.pulse.onTrajectoryShift and currentRoute.pulseHints and #currentRoute.pulseHints > 0 then
            local minS = state.isDriving and 6.0 or 2.0
            local shiftRange = state.isDriving
                and math.max(42.0, math.min(125.0, effSpeed * 4.5))
                or  math.max(9.0, math.min(24.0, math.max(effSpeed, 1.8) * 3.5))
            local dedupR = state.isDriving and 22.0 or 7.0
            for i = 1, #currentRoute.pulseHints do
                local h = currentRoute.pulseHints[i]
                if h.s >= minS and h.s <= shiftRange then
                    if not alreadyPulsedAnchor(h.pos, dedupR) then
                        if triggerPulse("shift", false, true) then
                            recordPulsedAnchor(h.pos)
                        end
                    end
                    break
                end
            end
        end

        if cfg.pulse.onDestination and (not currentRoute.isMovingTarget) and destM and (destM.kind == "dest" or destM.kind == "portal") then
            local minS = state.isDriving and 4.0 or 1.5
            local destRange = state.isDriving and 65.0 or 18.0
            if destM.s >= minS and destM.s <= destRange then
                local dedupR = state.isDriving and 16.0 or 5.0
                if not alreadyPulsedAnchor(destM.pos, dedupR) then
                    if triggerPulse("dest", false, true) then
                        recordPulsedAnchor(destM.pos)
                    end
                end
            end
        end
    end

    -- Pass dest maneuver separately so a close final corner does not block arrival audio.
    if state.visible and currentRoute and not state.wrongWay then
        if prof then t0 = Perf.nowSec() end
        if Dev then Dev.scopeBegin(Dev.SLOT.audio_upd) end
        audioCtx.maneuver = state.activeManeuver
        audioCtx.destManeuver = currentRoute.maneuvers and currentRoute.maneuvers[#currentRoute.maneuvers] or nil
        audioCtx.routeSamples = currentRoute.samples
        audioCtx.playerPos = state.playerPos
        audioCtx.isDriving = state.isDriving
        audioCtx.speed = state.isDriving and state.speed or state.moveSpeed
        audioCtx.cfg = cfg
        audioCtx.now = runtimeSec
        audioCtx.pulseReach = nil
        audioCtx.urgency = state.turnUrgency
        Audio.checkManeuver(audioCtx)
        if Dev then Dev.scopeEnd(Dev.SLOT.audio_upd) end
        if prof then audioMs = audioMs + (Perf.nowSec() - t0) * 1000.0 end
    end

    -- Wrong-way detection (with reverse, hairpin, recalc-grace, and receding checks).
    if prof then t0 = Perf.nowSec() end
    local uTurnEnabled = isUTurnEnabled()
    local manualPulseActive = pulse.active and (pulse.lastReason == "hotkey" or pulse.lastReason == "button" or pulse.lastReason == "scanner")
    local routeSettled = (runtimeSec - (state.lastRouteChangeAt or -10.0)) >= 1.0

    if uTurnEnabled and currentRoute and currentRoute.samples then
        local checkDir = nil
        local requireCamWrongWay = false
        local delayReq = cfg.uTurnDelay or 0.55

        if state.isDriving then
            local fwdDotMove = state.forward2D.x * state.moveDir2D.x + state.forward2D.y * state.moveDir2D.y
            local movingForward = state.isMoving and (fwdDotMove > 0.25)
            if movingForward or manualPulseActive then
                checkDir = state.forward2D
            end
        else
            delayReq = cfg.uTurnWalkDelay or 1.6
            if manualPulseActive then
                checkDir = state.forward2D
            elseif state.isMoving then
                checkDir = state.moveDir2D
                requireCamWrongWay = true
            end
        end

        if checkDir and (routeSettled or manualPulseActive) then
            local cue = Route.computeHeadingCue(currentRoute.samples, checkDir, state.isDriving, currentRoute.maneuvers)
            local isWrong = state.wrongWay and cue.turningBack or cue.wrongWay

            if isWrong and cfg.uTurnSuppressWhenClosing then
                if manualPulseActive and not state.isMoving then
                    -- Allow manual pulse while stationary to check facing direction.
                elseif manualPulseActive then
                    if state.destClosingSpeed > (state.isDriving and 1.0 or 0.45) then
                        isWrong = false
                    end
                else
                    local minRecede = state.isDriving and 1.2 or 0.50
                    if state.destClosingSpeed > -minRecede then
                        isWrong = false
                    end
                end
            end

            if isWrong and requireCamWrongWay then
                -- Ignore backpedaling/strafing while facing the route ahead.
                local camCue = Route.computeHeadingCue(currentRoute.samples, state.forward2D, false, currentRoute.maneuvers)
                if camCue.dot > 0.15 then
                    isWrong = false
                end
            end

            local dotRate = (cue.dot - (state.prevHeadingDot or cue.dot)) / math.max(dt, 0.005)
            state.prevHeadingDot = cue.dot

            local wasWrong = state.wrongWay
            state.wrongWay = isWrong
            if isWrong then
                -- Hysteresis on turnDir so AudioXL shoulder orbit does not flip-flop near 180 deg.
                if (not wasWrong) or math.abs(cue.cross or 0.0) > 0.28 then
                    state.uTurnDir = cue.turnDir
                end
                local steeringBack = (not manualPulseActive) and (dotRate > 0.35)
                if not steeringBack then
                    state.wrongWayTimer = math.min(delayReq + 0.25, state.wrongWayTimer + dt)
                end
                local ready = manualPulseActive or state.wrongWayTimer >= delayReq
                if ready and not state.uTurnChimed then
                    state.uTurnChimed = true
                    Audio.playUTurn(state.uTurnDir, state.isDriving, cfg, runtimeSec, false)
                end
                local targetA = ready and 1.0 or 0.0
                state.uTurnAlpha = state.uTurnAlpha + (targetA - state.uTurnAlpha) * math.min(1.0, dt * 8.0)
            else
                state.wrongWayTimer = math.max(0.0, state.wrongWayTimer - dt * 3.0)
                if state.wrongWayTimer <= 0.01 then
                    state.uTurnChimed = false
                end
                state.uTurnAlpha = state.uTurnAlpha * math.max(0.0, 1.0 - dt * 10.0)
                if state.uTurnAlpha < 0.01 then state.uTurnAlpha = 0.0 end
            end
        else
            state.wrongWay = false
            state.wrongWayTimer = math.max(0.0, state.wrongWayTimer - dt * 2.0)
            state.uTurnChimed = false
            state.uTurnAlpha = state.uTurnAlpha * math.max(0.0, 1.0 - dt * 8.0)
            if state.uTurnAlpha < 0.01 then state.uTurnAlpha = 0.0 end
        end
    else
        state.wrongWay = false
        state.wrongWayTimer = 0.0
        state.uTurnChimed = false
        state.uTurnAlpha = 0.0
    end
    if prof then progressMs = progressMs + (Perf.nowSec() - t0) * 1000.0 end

    -- Run occlusion on the main game thread (onUpdate) to avoid DX12/onDraw PhysX scene lock stalls.
    -- Full horizon runs on adaptive occNextStep (fast while turning/whipping camera, relaxed when cruising straight);
    -- 3rd-person driving/flight refreshes the near-vehicle zone up to ~66 Hz (never skipping 60 FPS frames, capping 120-240 FPS).
    occTimer = occTimer + dt
    occNearTimer = occNearTimer + dt
    local occTargets = cfg.occlusionTargets or "all"
    local occDynamic = (occTargets ~= "static")
    local fastOccStep = occDynamic and 0.045 or 0.055
    local cruiseOccStep = occDynamic and 0.085 or 0.095
    local activeOccStep = occNextStep > 0.0 and occNextStep or fastOccStep
    if occTimer >= activeOccStep then
        occTimer = 0.0
        occDue = true
    end
    if currentRoute and state.visAlpha > 0.005 then
        if cfg.occlusionMode == "off" then
            if occDue then
                occDue = false
                if next(occlusionMap) ~= nil then
                    occlusionMap = {}
                end
                resetOccSnapshot()
            end
        else
            local profCur = state.isDriving and cfg.driving or cfg.walking
            local curManS = (state.activeManeuver and state.activeManeuver.s) or -999.0
            if occDue then
                if occSnap.defer > 0 then
                    occSnap.defer = occSnap.defer - 1
                else
                    occDue = false
                    occNearTimer = 0.0
                    if prof then t0 = Perf.nowSec() end
                    if Dev then Dev.scopeBegin(Dev.SLOT.view_upd) end
                    local view = World.captureView(occViewBuf)
                    if Dev then Dev.scopeEnd(Dev.SLOT.view_upd) end
                    local canSkipStatic = (not occDynamic)
                        and (not pulse.active)
                        and currentRoute == occSnap.lastRoute
                        and occSnap.lastPulse == false
                        and occSnap.lastMode == cfg.occlusionMode
                        and occSnap.lastTargets == "static"
                        and math.abs(curManS - occSnap.lastManS) < 0.25
                        and occCameraUnchanged(view)
                        and occSnap.staticIdleSec < 0.35
                    if canSkipStatic then
                        occSnap.staticIdleSec = occSnap.staticIdleSec + activeOccStep
                        occNextStep = cruiseOccStep
                    else
                        local camFastPan = (occSnap.lastRoute ~= currentRoute) or (occSnap.lastTargets ~= occTargets) or (not view) or (not view.forward)
                            or ((view.forward.x * occSnap.fwdX + view.forward.y * occSnap.fwdY + view.forward.z * occSnap.fwdZ) < 0.996)
                        occRan = true
                        if Dev then Dev.scopeBegin(Dev.SLOT.occ_full) end
                        occlusionMap = World.computeRouteOcclusion(view, currentRoute, state, pulse, cfg)
                        if Dev then
                            Dev.scopeEnd(Dev.SLOT.occ_full)
                            Dev.repro.commitOccPass(runtimeSec, false, occlusionMap)
                        end
                        recordOccSnapshot(view, currentRoute, pulse.active, curManS, cfg.occlusionMode, occTargets)
                        occNextStep = camFastPan and fastOccStep or cruiseOccStep
                    end
                    if prof then occMs = (Perf.nowSec() - t0) * 1000.0 end
                end
            elseif state.isDriving and occDynamic
                and (not (Dev and Dev.override.disableNearRefresh))
                and (pulse.active or Config.hasVisibleSteady(profCur, true)) then
                local spdNow = state.speed or 0.0
                local nearStep = (spdNow >= 12.0) and 0.0150 or ((spdNow >= 3.0) and 0.0320 or 0.0500)
                if occNearTimer >= nearStep and World.canRunNearOcclusion(currentRoute, state, cfg, pulse) then
                    occNearTimer = 0.0
                    if prof then t0 = Perf.nowSec() end
                    if Dev then Dev.scopeBegin(Dev.SLOT.view_upd) end
                    local view = World.captureView(occViewBuf)
                    if Dev then Dev.scopeEnd(Dev.SLOT.view_upd) end
                    local parkedStill = spdNow < 0.15
                        and (not pulse.active)
                        and currentRoute == occSnap.lastRoute
                        and occSnap.lastPulse == false
                        and occSnap.lastMode == cfg.occlusionMode
                        and occSnap.lastTargets == occTargets
                        and occCameraUnchanged(view)
                    if not parkedStill then
                        -- If the user whips the camera suddenly between relaxed cruise ticks, pull the next full pass forward.
                        if view and view.forward
                            and (view.forward.x * occSnap.fwdX + view.forward.y * occSnap.fwdY + view.forward.z * occSnap.fwdZ) < 0.996 then
                            occNextStep = fastOccStep
                            occDue = true
                            occTimer = 0.0
                        end
                        occNearRan = true
                        if Dev then Dev.scopeBegin(Dev.SLOT.occ_near) end
                        occlusionMap = World.refreshNearOcclusion(view, currentRoute, state, cfg, pulse)
                        if Dev then
                            Dev.scopeEnd(Dev.SLOT.occ_near)
                            Dev.repro.commitOccPass(runtimeSec, true, occlusionMap)
                        end
                    end
                    if prof then occMs = (Perf.nowSec() - t0) * 1000.0 end
                end
            end
        end
    end

    if Dev then
        Dev.updateGeom(currentRoute, state, occlusionMap, cfg)
        Dev.repro.recordFrame(runtimeSec, dt, state, pulse)
    end

    if prof or Dev then
        perfFlags.isDriving = state.isDriving
        perfFlags.visible = state.visible
        perfFlags.pulseActive = pulse.active
        perfFlags.pulseWaves = #pulse.waves
        perfFlags.routeTick = routeTick
        perfFlags.routeRebuilt = routeRebuilt
        perfFlags.occRan = occRan
        perfFlags.occNearRan = occNearRan
        perfFlags.samples = (currentRoute and currentRoute.samples) and #currentRoute.samples or 0
        if prof then Perf.endUpdate(ctxMs, audioMs, progressMs, routeMs, occMs, perfFlags) end
        if Dev then
            Dev.scopeEnd(Dev.SLOT.upd_total)
            Dev.prof.endUpdate(perfFlags)
        end
    end
end)

local function computeFarScale(isFlight)
    if not isFlight then return 1.0 end
    local flSpd = math.max(state.speed or 0.0, state.smoothSpeed or 0.0)
    return Config.flightFarScale(cfg, flSpd)
end

local function computeRouteZOffset(isFlight, profile)
    if isFlight then
        return Config.flightZOffset(cfg)
    end
    return profile.groundOffset
end

local function computeManeuverDistWeight(m, effH, isDriving, urgency)
    local approachFade = 1.0 - math.max(0.0, math.min(1.0, (m.s - effH * 0.72) / math.max(1.0, effH * 0.28)))
    if urgency and urgency > 0.05 then
        approachFade = math.max(approachFade, 0.60 + 0.40 * urgency)
    end
    local closeFade = math.max(0.0, math.min(1.0, (m.s - (isDriving and 2.5 or 1.0)) / (isDriving and 6.0 or 2.0)))
    return (0.25 + 0.75 * approachFade) * closeFade
end

local function makeTurnSteadyMask(m, profile, weight)
    if m.kind == "turn" then
        return Render.makeTurnAlphaFn(m, profile.turnLeadIn, profile.turnLeadOut, weight)
    elseif m.kind == "dest" or m.kind == "portal" then
        return Render.makeTurnAlphaFn(m, profile.turnLeadIn, 2.0, weight)
    end
    return nil
end

local function hasMatchingManeuver(route, target, isDriving)
    if not route or not route.maneuvers or not target or not target.pos then return false end
    local maxD = isDriving and 16.0 or 6.0
    local maxDSq = maxD * maxD
    for i = 1, #route.maneuvers do
        local om = route.maneuvers[i]
        if om.kind == target.kind and om.pos then
            local dx = om.pos.x - target.pos.x
            local dy = om.pos.y - target.pos.y
            if (dx * dx + dy * dy) <= maxDSq then
                return true
            end
        end
    end
    return false
end

local function drawRouteBeam(list, view, route, rgb, occMap, profile, steadyMask, pulseMask, alphaMult, lumBoost, prof, wipeDir, wipeFront, wipeBand)
    if (not steadyMask and not pulseMask) or alphaMult <= 0.005 then
        return 0.0, 0
    end
    local rFlight = (route.isFlight == true)
    beamDrawOpts.rgb = rgb
    beamDrawOpts.zOffset = computeRouteZOffset(rFlight, profile)
    beamDrawOpts.steadyMaskFn = steadyMask
    beamDrawOpts.pulseMaskFn = pulseMask
    beamDrawOpts.occlusionMap = occMap
    beamDrawOpts.cfg = cfg
    beamDrawOpts.profile = profile
    beamDrawOpts.isDriving = state.isDriving
    beamDrawOpts.isFlight = rFlight
    beamDrawOpts.lumBoost = lumBoost
    beamDrawOpts.alphaMult = alphaMult
    beamDrawOpts.playerPos = state.playerPos
    beamDrawOpts.speed = state.isDriving and state.smoothSpeed or 0.0
    beamDrawOpts.wipeDir = wipeDir or 0
    beamDrawOpts.wipeFront = wipeFront or 0.0
    beamDrawOpts.wipeBand = wipeBand or 24.0
    local tStart = prof and Perf.nowSec() or 0.0
    if prof then Perf.curDrawOps = 0 end
    if Dev and Dev.hide2dBeam() then return 0.0, 0 end
    if Dev then Dev.scopeBegin(Dev.SLOT.beam_total) end
    Render.drawSplineBeam(list, view, route.samples, beamDrawOpts)
    if Dev then Dev.scopeEnd(Dev.SLOT.beam_total) end
    if prof then
        return (Perf.nowSec() - tStart) * 1000.0, Perf.curDrawOps
    end
    return 0.0, 0
end

local function drawOverlayContent(list, view, profile, rgb, isFlight, zOff, visAlpha, lumBoost, urgency, prof, t0)
    local viewMs, beamMs, calloutMs = 0.0, 0.0, 0.0
    local drawBeam, drawCall = 0, 0

    local m = state.activeManeuver
    local steadyVisible = Config.hasVisibleSteady(profile, state.isDriving)
    local wipeActive = (fadeRoute ~= nil and fadeRoute.samples ~= nil and #fadeRoute.samples >= 2)
    local wipeFront, wipeBand, fadeOutCap = 0.0, 24.0, 0.0
    local calloutWipe = 1.0
    if wipeActive then
        local fu = math.max(0.0, math.min(1.0, fadeElapsed / math.max(0.05, fadeDuration)))
        local u = fu * fu * (3.0 - 2.0 * fu)
        local curFar = Config.maxFarFade(profile, state.isDriving) * computeFarScale(isFlight)
        local oldFar = Config.maxFarFade(profile, state.isDriving) * computeFarScale(fadeRoute.isFlight == true)
        local maxReach = math.max(curFar, oldFar, (pulse.active and pulse.reach) or (profile.pulseReach or 0.0), state.horizon or 0.0)
        local maxS = math.max(fadeRoute.samples[#fadeRoute.samples].s or 0.0, currentRoute.samples[#currentRoute.samples].s or 0.0)
        local sweepReach = math.max(18.0, math.min(maxReach, maxS))
        if isFlight or fadeRoute.isFlight then
            wipeBand = math.max(45.0, math.min(240.0, sweepReach * 0.22))
        elseif state.isDriving then
            wipeBand = math.max(16.0, math.min(36.0, sweepReach * 0.22))
        else
            wipeBand = math.max(5.0, math.min(14.0, sweepReach * 0.25))
        end
        local startS = -4.0
        local endS = sweepReach + wipeBand
        wipeFront = startS + (endS - startS) * u
        local tailT = math.max(0.0, math.min(1.0, (fu - 0.82) / 0.18))
        fadeOutCap = 1.0 - tailT * tailT * (3.0 - 2.0 * tailT)
        if m and not hasMatchingManeuver(fadeRoute, m, state.isDriving) then
            calloutWipe = 1.0 - Render.smoothstep(wipeFront - wipeBand, wipeFront, m.s or 0.0)
        end
    end

    if prof then viewMs = (Perf.nowSec() - t0) * 1000.0 end

    -- Route recalc / new waypoint spatial smoothstep wipe: outgoing beam dissolves ahead of front.
    local overspeedH = computeOverspeedHorizon(state.horizon)
    local effH = math.max(state.horizon, overspeedH)
    if wipeActive and fadeOutCap > 0.005 then
        local fSteadyMask = nil
        if steadyVisible then
            if profile.steadyScope == "turns" then
                local fm = selectUpcomingManeuver(fadeRoute, state.horizon, overspeedH)
                if fm then
                    local fWeight = computeManeuverDistWeight(fm, effH, state.isDriving, 0.0)
                    fSteadyMask = makeTurnSteadyMask(fm, profile, fWeight)
                end
            else
                fSteadyMask = Render.makeLayerSteadyMasks(profile, fadeRoute.totalDist, state.isDriving, computeFarScale(fadeRoute.isFlight == true))
            end
        end
        local fPulseMask = pulse.active and Render.makeLayerPulseMasks(pulse.waves, profile, 0.5, fadeRoute, state.isDriving) or nil
        local fOccMap = nil
        if cfg.occlusionMode ~= "off" and fadeOccArcCount > 0 then
            local fArc = fadeRoute.playerArc or 0.0
            for k = 1, fadeOccArcCount do
                local arcIv = fadeOccArcPool[k]
                local dst = fadeOccDrawPool[k]
                if not dst then
                    dst = { 0.0, 0.0 }
                    fadeOccDrawPool[k] = dst
                end
                dst[1] = arcIv[1] - fArc
                dst[2] = arcIv[2] - fArc
                fadeOccIntervals[k] = dst
            end
            for k = fadeOccArcCount + 1, #fadeOccIntervals do
                fadeOccIntervals[k] = nil
            end
            fOccMap = fadeOccMap
        end
        local ms, ops = drawRouteBeam(
            list, view, fadeRoute, Route.colorForState(fadeRoute.state, cfg),
            fOccMap, profile, fSteadyMask, fPulseMask, visAlpha * fadeOutCap, lumBoost, prof,
            -1, wipeFront, wipeBand
        )
        beamMs = beamMs + ms
        drawBeam = drawBeam + ops
    end

    local steadyMaskFn = nil
    local turnAlpha = 0.0

    if m then
        local distWeight = computeManeuverDistWeight(m, effH, state.isDriving, urgency)
        turnAlpha = cfg.opacity * visAlpha * calloutWipe * distWeight
        if not state.isDriving then
            turnAlpha = turnAlpha * 0.80
        end
        if steadyVisible and profile.steadyScope == "turns" then
            steadyMaskFn = makeTurnSteadyMask(m, profile, distWeight)
        end
    end

    if steadyVisible and profile.steadyScope ~= "turns" then
        steadyMaskFn = Render.makeLayerSteadyMasks(profile, currentRoute.totalDist, state.isDriving, computeFarScale(isFlight))
    end

    local pulseMaskFn = pulse.active and Render.makeLayerPulseMasks(pulse.waves, profile, 0.5, currentRoute, state.isDriving) or nil
    local curMs, curOps = drawRouteBeam(
        list, view, currentRoute, rgb, occlusionMap, profile, steadyMaskFn, pulseMaskFn, visAlpha, lumBoost, prof,
        wipeActive and 1 or 0, wipeFront, wipeBand
    )
    beamMs = beamMs + curMs
    drawBeam = drawBeam + curOps

    if prof then Perf.curDrawOps = 0; t0 = Perf.nowSec() end
    if m then
        local calloutPulse = (pulseMaskFn and pulseMaskFn.callout) and (pulseMaskFn.callout(m) or 0.0) or 0.0
        calloutDrawOpts.rgb = rgb
        calloutDrawOpts.isDriving = state.isDriving
        calloutDrawOpts.isFlight = isFlight
        calloutDrawOpts.playerPos = state.playerPos
        calloutDrawOpts.cfg = cfg
        calloutDrawOpts.pulseBoost = calloutPulse
        calloutDrawOpts.samples = currentRoute.samples
        calloutDrawOpts.occMap = occlusionMap
        calloutDrawOpts.timeSec = runtimeSec
        calloutDrawOpts.lumBoost = lumBoost

        if m.kind == "turn" then
            if profile.showCallout then
                local m2 = state.chainedManeuver
                calloutDrawOpts.chainedNext = m2
                if m2 and m2.kind == "turn" then
                    local w2 = computeManeuverDistWeight(m2, effH, state.isDriving, 0.0)
                    local wipe2 = (not wipeActive or hasMatchingManeuver(fadeRoute, m2, state.isDriving))
                        and 1.0
                        or (1.0 - Render.smoothstep(wipeFront - wipeBand, wipeFront, m2.s or 0.0))
                    local a2 = cfg.opacity * visAlpha * wipe2 * w2
                    if not state.isDriving then a2 = a2 * 0.80 end
                    calloutDrawOpts.chainedAlpha = a2
                else
                    calloutDrawOpts.chainedAlpha = nil
                end
                calloutDrawOpts.alpha = turnAlpha
                calloutDrawOpts.urgency = urgency
                if Dev then Dev.scopeBegin(Dev.SLOT.callouts_total) end
                Callouts.drawTurnCallout(list, view, m, calloutDrawOpts)
                if Dev then Dev.scopeEnd(Dev.SLOT.callouts_total) end
            end
        elseif m.kind == "dest" then
            local destThresh = state.isDriving and 80.0 or 25.0
            if (not currentRoute.isMovingTarget) and m.s <= destThresh then
                local ringR = profile.destinationRadius or 0.0
                local rOcc = ringOccMult(m.idx)
                if ringR > 0.01 and rOcc > 0.01 then
                    ringDrawOpts.radius = ringR
                    ringDrawOpts.zOffset = zOff
                    ringDrawOpts.rgb = rgb
                    ringDrawOpts.alpha = turnAlpha * rOcc
                    ringDrawOpts.timeSec = runtimeSec
                    if Dev then Dev.setDrawLayer("ring"); Dev.scopeBegin(Dev.SLOT.dest_ring) end
                    Callouts.drawDestinationRing(list, view, m.pos, ringDrawOpts)
                    if Dev then Dev.scopeEnd(Dev.SLOT.dest_ring); Dev.setDrawLayer("other") end
                end
                if profile.showDestinationCallout ~= false then
                    calloutDrawOpts.chainedNext = nil
                    calloutDrawOpts.chainedAlpha = nil
                    calloutDrawOpts.alpha = turnAlpha * 0.85
                    calloutDrawOpts.urgency = 0.0
                    if Dev then Dev.scopeBegin(Dev.SLOT.callouts_total) end
                    Callouts.drawTurnCallout(list, view, m, calloutDrawOpts)
                    if Dev then Dev.scopeEnd(Dev.SLOT.callouts_total) end
                end
            end
        elseif m.kind == "portal" then
            local portalThresh = state.isDriving and 70.0 or 28.0
            if m.s <= portalThresh then
                local ringR = profile.destinationRadius or 0.0
                local rOcc = ringOccMult(m.idx)
                if ringR > 0.01 and rOcc > 0.01 then
                    ringDrawOpts.radius = ringR * 0.92
                    ringDrawOpts.zOffset = zOff
                    ringDrawOpts.rgb = rgb
                    ringDrawOpts.alpha = turnAlpha * rOcc
                    ringDrawOpts.timeSec = runtimeSec
                    if Dev then Dev.setDrawLayer("ring"); Dev.scopeBegin(Dev.SLOT.dest_ring) end
                    Callouts.drawPortalThreshold(list, view, m, ringDrawOpts)
                    if Dev then Dev.scopeEnd(Dev.SLOT.dest_ring); Dev.setDrawLayer("other") end
                end
                if profile.showCallout then
                    calloutDrawOpts.chainedNext = nil
                    calloutDrawOpts.chainedAlpha = nil
                    calloutDrawOpts.alpha = turnAlpha * 0.85
                    calloutDrawOpts.urgency = 0.0
                    if Dev then Dev.scopeBegin(Dev.SLOT.callouts_total) end
                    Callouts.drawTurnCallout(list, view, m, calloutDrawOpts)
                    if Dev then Dev.scopeEnd(Dev.SLOT.callouts_total) end
                end
            end
        end
    end

    if isUTurnEnabled() and state.uTurnAlpha > 0.02 and (not (Dev and Dev.override.calloutMode == "off")) then
        uTurnDrawOpts.rgb = rgb
        uTurnDrawOpts.alpha = state.uTurnAlpha * cfg.opacity * visAlpha
        uTurnDrawOpts.pulseBoost = pulse.active
        uTurnDrawOpts.timeSec = runtimeSec
        uTurnDrawOpts.lumBoost = lumBoost
        uTurnDrawOpts.cfg = cfg
        if Dev then Dev.setDrawLayer("call_uturn"); Dev.scopeBegin(Dev.SLOT.call_uturn) end
        Callouts.drawUTurnIndicator(list, view, uTurnDrawOpts)
        if Dev then Dev.scopeEnd(Dev.SLOT.call_uturn); Dev.setDrawLayer("other") end
    end
    if prof then
        calloutMs = (Perf.nowSec() - t0) * 1000.0
        drawCall = Perf.curDrawOps
    end
    return viewMs, beamMs, calloutMs, drawBeam, drawCall
end

local function runDrawBody()
    local prof = Perf.enabled
    local uiOpen = overlayOpen and cfg.showWindow
    if prof then Perf.beginDraw() end

    if uiOpen then
        uiDrawCtx.cfg = cfg
        uiDrawCtx.onResetAll = resetAllDefaults
        uiDrawCtx.profileStore = profileStore
        uiDrawCtx.state = state
        uiDrawCtx.currentRoute = currentRoute
        uiDrawCtx.routeRebuilds = routeRebuilds
        uiDrawCtx.lastError = lastError
        uiDrawCtx.bridgeWarning = Route.getBridgeWarning()
        uiDrawCtx.runtimeSec = runtimeSec
        uiDrawCtx.configPath = CONFIG_PATH
        uiDrawCtx.profilesPath = PROFILES_PATH
        uiDrawCtx.triggerPulse = triggerPulse
        uiDrawCtx.onConfigChanged = syncNativeSettings
        if Dev then Dev.scopeBegin(Dev.SLOT.draw_ui) end
        UI.draw(uiDrawCtx)
        if Dev then Dev.scopeEnd(Dev.SLOT.draw_ui) end
    end
    if prof then Perf.markOverlayStart(uiOpen) end

    local nowWall = Perf.nowSec()
    local updateStalled = (lastUpdateWallSec > 0.0) and (nowWall > lastUpdateWallSec) and ((nowWall - lastUpdateWallSec) > 0.50)
    if loadingLockActive or loadingHoldTimer > 0.0 or updateStalled
        or state.visAlpha <= 0.005 or not currentRoute or not currentRoute.samples or #currentRoute.samples < 2 then
        if prof then Perf.endDraw(0.0, 0.0, 0.0, 0, 0, uiOpen) end
        return
    end

    local profile = state.isDriving and cfg.driving or cfg.walking
    local ovMode = Dev and Dev.override.overlayMode or "normal"
    local hasWork = Config.hasVisibleSteady(profile, state.isDriving)
        or pulse.active
        or (fadeRoute ~= nil and fadeRoute.samples ~= nil and #fadeRoute.samples >= 2)
        or (state.activeManeuver ~= nil)
        or (isUTurnEnabled() and state.uTurnAlpha > 0.02)
    local reproRec = Dev and Dev.repro and Dev.repro.isRecording and Dev.repro.isRecording() or false
    if (not hasWork) and (not reproRec) and ovMode ~= "empty_window" and ovMode ~= "window" then
        if prof then Perf.endDraw(0.0, 0.0, 0.0, 0, 0, uiOpen) end
        return
    end

    local t0, viewMs, beamMs, calloutMs = 0.0, 0.0, 0.0, 0.0
    local drawBeam, drawCall = 0, 0
    if prof then t0 = Perf.nowSec() end
    if Dev then Dev.scopeBegin(Dev.SLOT.view_draw) end
    local view = World.captureView(drawViewBuf)
    if Dev then Dev.scopeEnd(Dev.SLOT.view_draw) end
    if not view then
        if prof then Perf.endDraw((Perf.nowSec() - t0) * 1000.0, 0.0, 0.0, 0, 0, uiOpen) end
        return
    end
    if Dev then
        Dev.repro.attachView(view)
    end
    if (not hasWork) and ovMode ~= "empty_window" and ovMode ~= "window" then
        if prof then Perf.endDraw((Perf.nowSec() - t0) * 1000.0, 0.0, 0.0, 0, 0, uiOpen) end
        return
    end

    local rgb = Route.colorForState(currentRoute.state, cfg)
    local isFlight = (currentRoute.isFlight == true)
    local zOff = computeRouteZOffset(isFlight, profile)
    local visAlpha = state.visAlpha
    local lumBoost = 1.0 + (cfg.autoExposure and (state.daylightFactor * (cfg.daylightBoost or 0.28)) or 0.0)
    local urgency = state.turnUrgency or 0.0

    if ovMode == "empty_window" then
        if Dev then Dev.scopeBegin(Dev.SLOT.draw_win) end
        ImGui.SetNextWindowPos(0, 0, ImGuiCond.Always)
        ImGui.SetNextWindowSize(view.w, view.h, ImGuiCond.Always)
        if ImGui.Begin("##KiroshiNavOverlay", true, getOverlayFlags()) then
            local _ = ImGui.GetWindowDrawList()
        end
        ImGui.End()
        if Dev then Dev.scopeEnd(Dev.SLOT.draw_win) end
    elseif (ovMode == "normal" or ovMode == "bg_drawlist") and ImGui.GetBackgroundDrawList then
        if Dev then Dev.scopeBegin(Dev.SLOT.draw_win) end
        local list = ImGui.GetBackgroundDrawList()
        if Dev then Dev.scopeEnd(Dev.SLOT.draw_win) end
        if list then
            viewMs, beamMs, calloutMs, drawBeam, drawCall = drawOverlayContent(
                list, view, profile, rgb, isFlight, zOff, visAlpha, lumBoost, urgency, prof, t0
            )
        end
    else
        if Dev then Dev.scopeBegin(Dev.SLOT.draw_win) end
        ImGui.SetNextWindowPos(0, 0, ImGuiCond.Always)
        ImGui.SetNextWindowSize(view.w, view.h, ImGuiCond.Always)
        local openWin = ImGui.Begin("##KiroshiNavOverlay", true, getOverlayFlags())
        local list = openWin and ImGui.GetWindowDrawList() or nil
        if Dev then Dev.scopeEnd(Dev.SLOT.draw_win) end
        if list then
            viewMs, beamMs, calloutMs, drawBeam, drawCall = drawOverlayContent(
                list, view, profile, rgb, isFlight, zOff, visAlpha, lumBoost, urgency, prof, t0
            )
        end
        if Dev then Dev.scopeBegin(Dev.SLOT.draw_win) end
        ImGui.End()
        if Dev then Dev.scopeEnd(Dev.SLOT.draw_win) end
    end
    if prof then Perf.endDraw(viewMs, beamMs, calloutMs, drawBeam, drawCall, uiOpen) end
end

registerForEvent("onDraw", function()
    if Dev then
        Dev.prof.beginDraw()
        if not (Dev.override.bypassAll or Dev.override.skipDraw) then
            Dev.scopeBegin(Dev.SLOT.draw_total)
            runDrawBody()
            Dev.scopeEnd(Dev.SLOT.draw_total)
        end
        Dev.prof.endDraw()
        Dev.drawUi(overlayOpen)
        return
    end
    runDrawBody()
end)

-- Public CET API accessible from external mods via GetMod("KiroshiNav").
-- Accepts both dot calls (kn.triggerPulse()) and colon calls (kn:triggerPulse()).
local publicApi = { perf = Perf }

function publicApi.triggerPulse(a, b, c)
    local reason, visualOnly = a, b
    if a == publicApi then
        reason, visualOnly = b, c
    end
    if type(reason) ~= "string" or reason == "" then
        reason = "external"
    end
    return triggerPulse(reason, true, visualOnly == true)
end

function publicApi.isEnabled()
    return cfg.enabled == true
end

function publicApi.setEnabled(a, b)
    local enabled = (a == publicApi) and b or a
    if type(enabled) ~= "boolean" then
        return cfg.enabled == true
    end
    if cfg.enabled ~= enabled then
        cfg.enabled = enabled
        syncRaceChevrons()
        Config.save(CONFIG_PATH, cfg)
        syncNativeSettings()
    end
    return cfg.enabled == true
end

function publicApi.toggleEnabled()
    return toggleEnabledState()
end

return publicApi

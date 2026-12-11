-- LuaJIT 2.1 verification harness for KiroshiNav Route.sync and mount/dismount GPS handling.
-- Usage: luajit tests/verify_route.lua [path/to/src]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
local MOD_DIR = arg[1] or (scriptDir .. "/../src")
package.path = MOD_DIR .. "/?.lua;" .. package.path

-- Minimal CET globals required by config.lua, world.lua, route.lua, and init.lua.
json = {
    encode = function() return "{}" end,
    decode = function() return {} end,
}

spdlog = {
    info = function() end,
    warning = function() end,
    error = function() end,
}

function IsDefined(obj)
    return obj ~= nil
end

function NameToString(name)
    return tostring(name or "")
end

CName = {
    new = function(s) return tostring(s) end,
}

Vector4 = {
    new = function(x, y, z, w)
        return { x = x or 0.0, y = y or 0.0, z = z or 0.0, w = w or 1.0 }
    end,
}

Transform = {
    new = function()
        local pos = { x = 0.0, y = 0.0, z = 0.0 }
        return {
            GetPosition = function() return pos end,
        }
    end,
}

function EnumInt(v)
    return tonumber(v) or 0
end

gamePSMVision = { Default = 0 }
gamePSMVehicle = { Transition = 4 }
gamePSMUpperBodyStates = { Aim = 6 }
gamePSMSwimming = { Default = 0, Surface = 1, Diving = 2, Climbing = 3 }
gameSaveLockReason = { Nothing = 0, Combat = 1, MainMenu = 6, LoadingScreen = 7 }
vehicleEState = { On = 2 }
EntityID = {
    IsDefined = function(eid)
        return type(eid) == "table" and (eid.hash or 0) ~= 0
    end,
}

-- Flat ground at Z = 0.0 with unobstructed LOS.
local mockSpatialQueries = {
    SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" and from.z > 0.0 and to.z < 0.0 then
            return true, {
                position = { x = from.x, y = from.y, z = 0.0 },
                normal = { x = 0.0, y = 0.0, z = 1.0 },
            }
        end
        return false, nil
    end,
}

local mockCameraSystem = {
    GetActiveCameraWorldTransform = function() return true end,
    GetActiveCameraFOV = function() return 80.0 end,
    GetAspectRatio = function() return 16.0 / 9.0 end,
    GetActiveCameraRight = function() return { x = 1.0, y = 0.0, z = 0.0 } end,
    GetActiveCameraUp = function() return { x = 0.0, y = 0.0, z = 1.0 } end,
    GetActiveCameraForward = function() return { x = 0.0, y = 1.0, z = 0.0 } end,
}

function GetDisplayResolution()
    return 1920, 1080
end

local mockQuestMappin = {
    GetVariant = function() return "DefaultQuestVariant" end,
    GetWorldPosition = function(self) return self.pos end,
    pos = { x = 0.0, y = 235.0, z = 0.0 },
}

local function mockBridgeInfo(pin)
    if not pin then
        return { hasPin = false }
    end
    local v = pin.GetVariant and pin:GetVariant() or nil
    local ws = nil
    if v and MappinUtils and MappinUtils.GetMappinsGroup then
        local g = MappinUtils.GetMappinsGroup(v)
        if g and g.WidgetState then ws = g:WidgetState() end
    end
    local p = pin.GetWorldPosition and pin:GetWorldPosition() or nil
    return {
        hasPin = true,
        variant = v,
        widgetState = ws,
        posX = p and p.x or nil,
        posY = p and p.y or nil,
        posZ = p and p.z or nil,
    }
end

local mockMMCC = {
    questPoints = nil,
    poiPoints = nil,
    GetQuestMappin = function() return mockQuestMappin end,
    GetPOIMappin = function() return nil end,
    KiroshiNav_HasQuestMappin = function(self) return self:GetQuestMappin() ~= nil end,
    KiroshiNav_HasPOIMappin = function(self) return self:GetPOIMappin() ~= nil end,
    KiroshiNav_GetMappinInfo = function(self, isPoi)
        return mockBridgeInfo(isPoi and self:GetPOIMappin() or self:GetQuestMappin())
    end,
}

local mockIWN = {
    mmcc = mockMMCC,
    questState = "Quest",
    poiState = "Gigs",
}

InWorldNavigation = {
    GetInstance = function() return mockIWN end,
}

local mockBlackboardState = {
    inMenu = false,
    vision = 0,
    vehicle = 0,
    sceneTier = 1,
    upperBody = 0,
    swimming = 0,
    autodrive = false,
    freeRoam = false,
    delamain = false,
    cinematicCam = false,
    radialWheel = false,
    contactsActive = false,
    smsActive = false,
    deathMenu = false,
    controllingDevice = false,
    controllingCamera = false,
    uiZoomDevice = false,
    inMinigame = false,
    remoteVehicleHash = 0,
}

local mockDefs = {
    UI_System = { IsInMenu = "IsInMenu" },
    PlayerStateMachine = {
        Vision = "Vision",
        Vehicle = "Vehicle",
        SceneTier = "SceneTier",
        UpperBody = "UpperBody",
        Swimming = "Swimming",
        DisplayDeathMenu = "DisplayDeathMenu",
        IsControllingDevice = "IsControllingDevice",
        IsControllingCamera = "IsControllingCamera",
        IsUIZoomDevice = "IsUIZoomDevice",
        IsInMinigame = "IsInMinigame",
        EntityIDVehicleRemoteControlled = "EntityIDVehicleRemoteControlled",
    },
    UI_AutodriveData = {
        AutoDriveEnabled = "AutoDriveEnabled",
        FreeRoamEnabled = "FreeRoamEnabled",
        AutoDriveDelamain = "AutoDriveDelamain",
        CinematicCameraActive = "CinematicCameraActive",
    },
    UI_QuickSlotsData = {
        UIRadialContextRequest = "UIRadialContextRequest",
    },
    UI_ComDevice = {
        ContactsActive = "ContactsActive",
        SmsMessengerActive = "SmsMessengerActive",
    },
}

local mockUIBB = {
    GetBool = function(_, key)
        if key == "IsInMenu" then return mockBlackboardState.inMenu end
        if key == "AutoDriveEnabled" then return mockBlackboardState.autodrive end
        if key == "FreeRoamEnabled" then return mockBlackboardState.freeRoam end
        if key == "AutoDriveDelamain" then return mockBlackboardState.delamain end
        if key == "CinematicCameraActive" then return mockBlackboardState.cinematicCam end
        if key == "UIRadialContextRequest" then return mockBlackboardState.radialWheel end
        if key == "ContactsActive" then return mockBlackboardState.contactsActive end
        if key == "SmsMessengerActive" then return mockBlackboardState.smsActive end
        return false
    end,
}

local mockPSMBB = {
    GetInt = function(_, key)
        if key == "Vision" then return mockBlackboardState.vision end
        if key == "Vehicle" then return mockBlackboardState.vehicle end
        if key == "SceneTier" then return mockBlackboardState.sceneTier end
        if key == "UpperBody" then return mockBlackboardState.upperBody end
        if key == "Swimming" then return mockBlackboardState.swimming end
        return 0
    end,
    GetBool = function(_, key)
        if key == "DisplayDeathMenu" then return mockBlackboardState.deathMenu end
        if key == "IsControllingDevice" then return mockBlackboardState.controllingDevice end
        if key == "IsControllingCamera" then return mockBlackboardState.controllingCamera end
        if key == "IsUIZoomDevice" then return mockBlackboardState.uiZoomDevice end
        if key == "IsInMinigame" then return mockBlackboardState.inMinigame end
        return false
    end,
    GetEntityID = function(_, key)
        if key == "EntityIDVehicleRemoteControlled" then
            return { hash = mockBlackboardState.remoteVehicleHash }
        end
        return { hash = 0 }
    end,
}

local mockVehicle = {
    speed = 0.0,
    powered = true,
    GetCurrentSpeed = function(self) return self.speed end,
    GetWorldForward = function() return { x = 0.0, y = 1.0, z = 0.0 } end,
    IsEngineTurnedOn = function(self) return self.powered end,
}

local mockPlayer = {
    pos = { x = 0.0, y = 5.0, z = 0.0 },
    mounted = false,
    attached = true,
    GetWorldPosition = function(self) return self.pos end,
    GetMountedVehicle = function(self) return self.mounted and mockVehicle or nil end,
    IsAttached = function(self) return self.attached end,
    GetPlayerStateMachineBlackboard = function() return mockPSMBB end,
    GetHudManager = function()
        return { IsBraindanceActive = function() return false end }
    end,
    inCombat = false,
    IsInCombat = function(self) return self.inCombat == true end,
}

VehicleComponent = {
    IsDriver = function() return true end,
}

StatusEffectSystem = {
    ObjectHasStatusEffectWithTag = function() return false end,
}

local mockRacingInProgress = false
local mockPreGame = false
local mockSaveLocks = {}
local mockSaveLockCalls = 0

vehicleRaceUI = {
    PreRaceSetup = 0,
    CountdownStart = 1,
    RaceStart = 2,
    RaceEnd = 3,
    Disable = 4,
}

Game = {
    GetPlayer = function() return mockPlayer end,
    GetAllBlackboardDefs = function() return mockDefs end,
    GetSpatialQueriesSystem = function() return mockSpatialQueries end,
    GetCameraSystem = function() return mockCameraSystem end,
    GetBlackboardSystem = function()
        return { Get = function() return mockUIBB end }
    end,
    GetPhotoModeSystem = function()
        return { IsPhotoModeActive = function() return false end }
    end,
    GetSystemRequestsHandler = function()
        return { IsPreGame = function() return mockPreGame end }
    end,
    IsSavingLocked = function()
        mockSaveLockCalls = mockSaveLockCalls + 1
        return #mockSaveLocks > 0, mockSaveLocks
    end,
    GetRacingSystem = function()
        return { IsRaceInProgress = function() return mockRacingInProgress end }
    end,
    GetTimeSystem = function()
        return {
            GetGameTime = function()
                return { Hours = function() return 2 end, Minutes = function() return 0 end }
            end,
        }
    end,
    GetScriptableSystemsContainer = function() return nil end,
    GetAudioSystem = function() return nil end,
    IsEntityInInteriorArea = function() return false end,
}

local Config = require("config")
local World = require("world")
local Route = require("route")
local Callouts = require("callouts")

local cfg = Config.deepCopy(Config.DEFAULTS)

local function makeLine(x, ys)
    local pts = {}
    for i = 1, #ys do
        pts[i] = { x = x, y = ys[i], z = 0.0 }
    end
    return pts
end

local function avgAbsXInYRange(samples, yLo, yHi)
    local sum, cnt = 0.0, 0
    for i = 1, #samples do
        local s = samples[i]
        if s.y >= yLo and s.y <= yHi then
            sum = sum + math.abs(s.x)
            cnt = cnt + 1
        end
    end
    assert(cnt > 0, "expected samples in Y range")
    return sum / cnt
end

local function avgXInYRange(samples, yLo, yHi)
    local sum, cnt = 0.0, 0
    for i = 1, #samples do
        local s = samples[i]
        if s.y >= yLo and s.y <= yHi then
            sum = sum + s.x
            cnt = cnt + 1
        end
    end
    assert(cnt > 0, "expected samples in Y range")
    return sum / cnt
end

-- 1. Driving: parallel sidewalk (x=5.5) -> road lane (x=0.0) swap must rebuild silently.
do
    local sidewalkPts = makeLine(5.5, { 0, 25, 60, 120, 180, 228, 235 })
    sidewalkPts[#sidewalkPts].x = 0.0 -- same destination pin
    mockQuestMappin.pos = { x = 0.0, y = 235.0, z = 0.0 }
    mockMMCC.questPoints = sidewalkPts

    local playerPos = { x = 0.0, y = 5.0, z = 0.0 }
    local cached, ev0, reb0 = Route.sync(cfg, playerPos, true, nil)
    assert(cached and reb0 == true and ev0 == "new_route", "initial build should succeed")
    assert(cached.rawPoints and #cached.rawPoints == #sidewalkPts, "cached.rawPoints snapshot missing")
    assert(math.abs(avgXInYRange(cached.samples, 30, 160) - 5.5) < 0.4, "initial spline should sit on sidewalk x=5.5")

    -- Switch GPSSystem to the parallel driving lane 5.5m away (well inside old 12m recalc / 18m lateral gates).
    local roadPts = makeLine(0.0, { 0, 25, 60, 120, 180, 235 })
    mockMMCC.questPoints = roadPts

    local synced, ev1, reb1 = Route.sync(cfg, playerPos, true, cached)
    assert(reb1 == true, "5.5m sidewalk->road switch while driving must trigger rebuild")
    assert(ev1 == nil, "5.5m lane/sidewalk settle should rebuild silently without recalc event, got " .. tostring(ev1))
    assert(avgAbsXInYRange(synced.samples, 30, 160) < 0.3, "rebuilt spline must sit on road lane x=0.0")
    -- Verify pooled rawPtsBuf mutation did not alias old cached.rawPoints.
    assert(math.abs(cached.rawPoints[2].x - 5.5) < 1e-4, "old cached.rawPoints must remain immutable after pooling")
    print("[PASS] driving sidewalk -> road lane swap rebuilds silently")
end

-- 2. Walking (dismount reverse race): road lane (x=0.0) -> sidewalk (x=4.5) must rebuild silently.
do
    local roadPts = makeLine(0.0, { 0, 15, 35, 70, 120 })
    mockQuestMappin.pos = { x = 0.0, y = 120.0, z = 0.0 }
    mockMMCC.questPoints = roadPts

    local playerPos = { x = 2.0, y = 5.0, z = 0.0 }
    local cached, _, reb0 = Route.sync(cfg, playerPos, false, nil)
    assert(cached and reb0 == true, "initial walking build failed")
    assert(avgAbsXInYRange(cached.samples, 15, 60) < 0.3, "initial walking spline should start on road x=0")

    -- GPSSystem pushes on-foot sidewalk path 4.5m sideways (< 5.5m walking recalc / < 7.0m lateral).
    local sidewalkPts = makeLine(4.5, { 0, 15, 35, 70, 120 })
    sidewalkPts[#sidewalkPts].x = 0.0
    mockMMCC.questPoints = sidewalkPts

    local synced, ev1, reb1 = Route.sync(cfg, playerPos, false, cached)
    assert(reb1 == true, "4.5m road->sidewalk switch while walking must trigger rebuild")
    assert(ev1 == nil, "4.5m walking mode-settle should be silent, got " .. tostring(ev1))
    assert(math.abs(avgXInYRange(synced.samples, 15, 60) - 4.5) < 0.4, "rebuilt walking spline must sit on sidewalk x=4.5")
    print("[PASS] walking road -> sidewalk swap rebuilds silently")
end

-- 3. Same road lane: points[1] per-frame slide, unclamped overshoot fold-back, and trimmed front nodes -> NO rebuilds.
do
    local basePts = makeLine(0.0, { 0, 25, 50, 100, 160, 235 })
    mockQuestMappin.pos = { x = 0.0, y = 235.0, z = 0.0 }
    mockMMCC.questPoints = basePts

    local cached, _, reb0 = Route.sync(cfg, { x = 0.0, y = 4.0, z = 0.0 }, true, nil)
    assert(cached and reb0 == true, "baseline driving build failed")

    -- 3a: UpdateGPSPathFromPoints slides points[1] forward along segment 1.
    local slidPts = makeLine(0.0, { 12, 25, 50, 100, 160, 235 })
    mockMMCC.questPoints = slidPts
    local s1, ev1, reb1 = Route.sync(cfg, { x = 0.0, y = 12.0, z = 0.0 }, true, cached)
    assert(reb1 == false and ev1 == nil and s1 == cached, "normal points[1] slide must not trigger rebuild")

    -- 3b: Unclamped UpdateGPSPathFromPoints slides points[1] past points[2] (y=36 > y=25) -> backward fold-back spur.
    local overshotPts = makeLine(0.0, { 36, 25, 50, 100, 160, 235 })
    mockMMCC.questPoints = overshotPts
    local s2, ev2, reb2 = Route.sync(cfg, { x = 0.0, y = 36.0, z = 0.0 }, true, cached)
    assert(reb2 == false and ev2 == nil and s2 == cached, "overshot points[1] fold-back must not trigger false rebuild")

    -- 3c: GPSSystem trims passed front nodes (0, 25) on the same road lane.
    local trimmedPts = makeLine(0.0, { 38, 50, 100, 160, 235 })
    mockMMCC.questPoints = trimmedPts
    local s3, ev3, reb3 = Route.sync(cfg, { x = 0.0, y = 40.0, z = 0.0 }, true, cached)
    assert(reb3 == false and ev3 == nil and s3 == cached, "trimmed passed nodes on same lane must not trigger rebuild")

    -- 3d: Player swerving 4m sideways while raw.points stays on the same lane must not trigger rebuild.
    local s4, ev4, reb4 = Route.sync(cfg, { x = 4.0, y = 45.0, z = 0.0 }, true, cached)
    assert(reb4 == false and ev4 == nil and s4 == cached, "player lane swerve with unchanged raw.points must not rebuild")

    -- 3e: Minor 3.5m single-lane intersection jitter in raw.points while driving must not rebuild.
    local laneJitterPts = makeLine(3.5, { 45, 70, 110, 160, 235 })
    laneJitterPts[#laneJitterPts].x = 0.0
    mockMMCC.questPoints = laneJitterPts
    for tick = 1, 5 do
        local sj, evj, rebj = Route.sync(cfg, { x = 0.0, y = 45.0 + tick * 2.0, z = 0.0 }, true, cached)
        assert(rebj == false and evj == nil and sj == cached, "3.5m single-lane driving jitter must not trigger rebuild")
    end
    print("[PASS] points[1] slide, unclamped overshoot, trimmed nodes, swerve, and lane jitter do not cause false rebuilds")
end

-- 4. Transient driving overpass flickers (1..3 ticks while on cached) are ignored;
--    sustained street-level reroutes (4 ticks driving / immediate walking) emit "recalc".
do
    mockQuestMappin.pos = { x = 0.0, y = 235.0, z = 0.0 }
    local origDrv = makeLine(0.0, { 0, 30, 80, 150, 235 })
    mockMMCC.questPoints = origDrv
    local cachedDrv = Route.sync(cfg, { x = 0.0, y = 5.0, z = 0.0 }, true, nil)

    local rerouteDrv = makeLine(16.0, { 0, 30, 80, 150, 235 })
    rerouteDrv[#rerouteDrv].x = 0.0
    mockMMCC.questPoints = rerouteDrv
    -- 2-tick transient flicker while driving right on cached (x=0) must be ignored and reset when GPS snaps back.
    for tick = 1, 2 do
        local _, evTmp, rebTmp = Route.sync(cfg, { x = 0.0, y = 5.0 + tick * 2.0, z = 0.0 }, true, cachedDrv)
        assert(rebTmp == false and evTmp == nil, "transient 1..2 tick driving overpass flicker must be debounced")
    end
    mockMMCC.questPoints = origDrv
    local _, evBack, rebBack = Route.sync(cfg, { x = 0.0, y = 11.0, z = 0.0 }, true, cachedDrv)
    assert(rebBack == false and evBack == nil and (cachedDrv.rawShiftTicks or 0) == 0,
        "snapping back to original road must reset debounce counter")

    -- Sustained 4-tick (0.60s) driving reroute rebuilds and emits "recalc".
    mockMMCC.questPoints = rerouteDrv
    local evDrv, rebDrv = nil, false
    for tick = 1, 4 do
        _, evDrv, rebDrv = Route.sync(cfg, { x = 0.0, y = 12.0 + tick * 2.0, z = 0.0 }, true, cachedDrv)
        if tick < 4 then
            assert(rebDrv == false, "driving reroute while on cached should wait for 4-tick confirmation")
        end
    end
    assert(rebDrv == true and evDrv == "recalc", "sustained 16m driving reroute must emit recalc, got " .. tostring(evDrv))

    mockQuestMappin.pos = { x = 0.0, y = 100.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 15, 40, 70, 100 })
    local cachedWalk = Route.sync(cfg, { x = 0.0, y = 3.0, z = 0.0 }, false, nil)

    local rerouteWalk = makeLine(8.0, { 0, 15, 40, 70, 100 })
    rerouteWalk[#rerouteWalk].x = 0.0
    mockMMCC.questPoints = rerouteWalk
    local _, evWalk, rebWalk = Route.sync(cfg, { x = 0.0, y = 4.0, z = 0.0 }, false, cachedWalk)
    assert(rebWalk == true and evWalk == "recalc", "8m walking reroute must emit recalc, got " .. tostring(evWalk))
    print("[PASS] transient overpass flickers debounced; sustained street-level reroutes emit recalc")
end

-- 5. Short route (<22m driving) still catches sidewalk -> road swap via near probe.
do
    mockQuestMappin.pos = { x = 0.0, y = 18.0, z = 0.0 }
    local shortSidewalk = {
        { x = 5.0, y = 0.0, z = 0.0 },
        { x = 5.0, y = 14.0, z = 0.0 },
        { x = 0.0, y = 18.0, z = 0.0 },
    }
    mockMMCC.questPoints = shortSidewalk
    local cached = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil)
    assert(cached and cached.totalDist < 22.0, "expected short driving route < 22m")

    local shortRoad = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 14.0, z = 0.0 },
        { x = 0.0, y = 18.0, z = 0.0 },
    }
    mockMMCC.questPoints = shortRoad
    local synced, ev, reb = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, cached)
    assert(reb == true and ev == nil, "short driving route sidewalk->road swap must rebuild silently")
    assert(avgAbsXInYRange(synced.samples, 4, 13) < 0.3, "short rebuilt spline must sit on road x=0")
    print("[PASS] short driving route catches sidewalk -> road swap")
end

-- 6. End-to-end init.lua mount transition: do not burn modeChanged during "mounting" on stale sidewalk points.
do
    local events = {}
    local observers = {}
    function registerForEvent(name, fn)
        events[name] = fn
    end
    function registerInput() end
    function Observe(cls, method, fn)
        observers[cls .. ":" .. method] = fn
    end

    -- Spy on Route.sync calls driven by init.lua's onUpdate.
    local origSync = Route.sync
    local syncCalls = {}
    Route.sync = function(c, pos, isDrv, prev, fwd, swimMode, raceCtx)
        local r, ev, reb, err = origSync(c, pos, isDrv, prev, fwd, swimMode, raceCtx)
        syncCalls[#syncCalls + 1] = {
            isDriving = isDrv,
            swimMode = swimMode,
            rebuilt = reb,
            event = ev,
            hasFwd = (fwd ~= nil),
            avgX = (r and r.samples and not r.isRaceTrack) and avgXInYRange(r.samples, 30, 150) or nil,
        }
        return r, ev, reb, err
    end

    local okLoad, errLoad = pcall(dofile, MOD_DIR .. "/init.lua")
    assert(okLoad, "failed to load init.lua: " .. tostring(errLoad))
    assert(type(events.onInit) == "function" and type(events.onUpdate) == "function", "init.lua events missing")

    events.onInit()

    -- Start on foot with sidewalk path.
    mockPlayer.pos = { x = 5.0, y = 5.0, z = 0.0 }
    mockPlayer.mounted = false
    mockBlackboardState.vehicle = 0
    mockQuestMappin.pos = { x = 0.0, y = 235.0, z = 0.0 }
    local walkSidewalk = makeLine(5.5, { 0, 25, 60, 120, 180, 235 })
    walkSidewalk[#walkSidewalk].x = 0.0
    mockMMCC.questPoints = walkSidewalk

    events.onUpdate(0.20)
    assert(#syncCalls == 1 and syncCalls[1].isDriving == false and syncCalls[1].rebuilt == true and syncCalls[1].hasFwd,
        "initial on-foot update should build walking sidewalk route with forward2D")

    -- Frame 0 of mount: GetMountedVehicle() goes non-nil 1 frame BEFORE gamePSMVehicle.Transition.
    -- routeTimer primed to 0.10 must NOT trigger a throwaway pre-transition rebuild on this 16ms frame.
    mockPlayer.mounted = true
    mockBlackboardState.vehicle = 0
    events.onUpdate(0.016)
    assert(#syncCalls == 1,
        "init.lua must not fire a throwaway rebuild on the 1-frame pre-transition mount edge (calls=" .. #syncCalls .. ")")

    -- Climb-in animation begins while mmcc.questPoints still holds stale sidewalk points.
    mockBlackboardState.vehicle = gamePSMVehicle.Transition
    for _ = 1, 5 do
        events.onUpdate(0.20)
    end
    assert(#syncCalls == 1,
        "init.lua must not call Route.sync during mounting transition on stale on-foot points (calls=" .. #syncCalls .. ")")

    -- Finish mounting; GPSSystem switches mmcc.questPoints to the road lane.
    mockBlackboardState.vehicle = 0
    mockPlayer.pos = { x = 0.0, y = 5.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 25, 60, 120, 180, 235 })
    events.onUpdate(0.016)

    assert(#syncCalls == 2, "first seated frame must trigger immediate Route.sync (calls=" .. #syncCalls .. ")")
    assert(syncCalls[2].isDriving == true and syncCalls[2].rebuilt == true and syncCalls[2].hasFwd,
        "first seated frame must rebuild driving route with forward2D")
    assert(math.abs(syncCalls[2].avgX) < 0.3,
        "first seated driving spline must land on road x=0, got " .. tostring(syncCalls[2].avgX))

    -- Dismount while mmcc.questPoints still holds the driving road lane, then GPSSystem switches to sidewalk 0.15s later.
    mockPlayer.mounted = false
    mockPlayer.pos = { x = 5.0, y = 5.0, z = 0.0 }
    events.onUpdate(0.016)
    assert(#syncCalls == 3 and syncCalls[3].isDriving == false and syncCalls[3].rebuilt == true,
        "dismount should trigger immediate walking Route.sync")

    mockMMCC.questPoints = walkSidewalk
    events.onUpdate(0.16)
    assert(#syncCalls == 4 and syncCalls[4].isDriving == false and syncCalls[4].rebuilt == true and syncCalls[4].event == nil,
        "post-dismount GPSSystem road->sidewalk push must silently rebuild walking route")
    assert(syncCalls[4].avgX > 4.5,
        "post-dismount walking spline must move onto sidewalk, got " .. tostring(syncCalls[4].avgX))

    -- Race navigation modes ("track" default, "hide"):
    -- - "track": follows bundled official course spline while staying visible (with optional combat override).
    -- - "hide": hides while RacingSystem:IsRaceInProgress() or race HUD is active, clearing on RaceEnd/OnUninitialize/dismount.
    assert(Config.DEFAULTS.raceMode == "track", "raceMode must default to 'track'")
    assert(Config.DEFAULTS.raceIgnoreCombat == true, "raceIgnoreCombat must default to true")
    assert(Config.DEFAULTS.raceHideVanillaChevrons == false, "raceHideVanillaChevrons must default to false")
    assert(Config.DEFAULTS.hideInRaces == nil, "legacy hideInRaces default must be removed")
    assert(type(observers["hudCarRaceController:OnForwardVehicleRaceUIEvent"]) == "function",
        "init.lua must observe hudCarRaceController:OnForwardVehicleRaceUIEvent")
    assert(type(observers["hudCarRaceController:OnUninitialize"]) == "function",
        "init.lua must observe hudCarRaceController:OnUninitialize")

    -- Capture live UI draw context to inspect state.visible / state.reason and cfg.raceMode.
    local uiMod = require("ui")
    local origUIDraw = uiMod.draw
    local origConfigSave = Config.save
    local origImGui = ImGui
    local origImGuiCond = ImGuiCond
    local origImGuiWindowFlags = ImGuiWindowFlags
    local lastUIState, lastUICfg, lastUIRoute = nil, nil, nil
    uiMod.draw = function(ctx)
        lastUIState = ctx.state
        lastUICfg = ctx.cfg
        lastUIRoute = ctx.currentRoute
    end
    Config.save = function() return true end
    local overlayDrawCount = 0
    ImGuiCond = { Always = 1 }
    ImGuiWindowFlags = {}
    ImGui = {
        SetNextWindowPos = function() end,
        SetNextWindowSize = function() end,
        Begin = function(name)
            if name == "##KiroshiNavOverlay" then
                overlayDrawCount = overlayDrawCount + 1
            end
            return false
        end,
        End = function() end,
    }
    events.onOverlayOpen()

    -- Seat in vehicle on road: active normally.
    mockPlayer.mounted = true
    mockBlackboardState.vehicle = 0
    mockPlayer.pos = { x = 0.0, y = 5.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 25, 60, 120, 180, 235 })
    events.onUpdate(0.16)
    events.onDraw()
    assert(lastUIState and lastUIState.visible == true and lastUIState.reason == "ok",
        "driving outside a race must be visible")

    -- Case 1: Default raceMode = "track" stays visible during a race and acquires the matching race spline.
    mockPlayer.pos = { x = -729.8, y = -511.3, z = 9.1 }
    mockRacingInProgress = true
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "raceMode='track' must stay visible during a race, got " .. tostring(lastUIState.reason))
    assert(lastUIRoute and lastUIRoute.isRaceTrack == true and lastUIRoute.raceTrackId == "city_center"
        and lastUIRoute.state == "race" and lastUIRoute.raceTrackName == "City Center",
        "raceMode='track' at City Center grid must build the City Center race spline")

    -- Case 1b: Combat during Follow Track stays visible when raceIgnoreCombat=true, hides when false.
    lastUICfg.hideInCombat = true
    mockPlayer.inCombat = true
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "Follow Track with raceIgnoreCombat=true must override hideInCombat during a race")

    lastUICfg.raceIgnoreCombat = false
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "combat",
        "disabling raceIgnoreCombat must allow hideInCombat to hide during a race")

    mockPlayer.inCombat = false
    lastUICfg.hideInCombat = false
    lastUICfg.raceIgnoreCombat = true

    -- Case 2: Switching to raceMode = "hide" hides with reason "race" and skips Route.sync.
    lastUICfg.raceMode = "hide"
    local callsBeforeRace = #syncCalls
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "race",
        "raceMode='hide' must hide driving nav with reason='race', got " .. tostring(lastUIState.reason))
    assert(#syncCalls == callsBeforeRace, "Route.sync must not run while hidden in race")

    mockPlayer.pos = { x = 0.0, y = 5.0, z = 0.0 }
    mockRacingInProgress = false
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "ending RacingSystem race must restore navigation")

    -- Case 4: Race HUD countdown/start event hides under raceMode='hide' before IsRaceInProgress() flips,
    -- and clears cleanly on RaceEnd/OnUninitialize/dismount.
    observers["hudCarRaceController:OnForwardVehicleRaceUIEvent"](nil, { mode = vehicleRaceUI.CountdownStart, maxCheckpoints = 30 })
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "race",
        "CountdownStart race HUD event must hide driving nav in hide mode")

    observers["hudCarRaceController:OnForwardVehicleRaceUIEvent"](nil, { mode = vehicleRaceUI.RaceEnd })
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "RaceEnd event must clear race HUD hide state")

    observers["hudCarRaceController:OnForwardVehicleRaceUIEvent"](nil, { mode = vehicleRaceUI.PreRaceSetup })
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "race",
        "PreRaceSetup event must hide driving nav in hide mode")

    -- Dismounting clears stale raceHudActive so walking or next vehicle is never stuck hidden.
    mockPlayer.mounted = false
    events.onUpdate(0.20)
    mockPlayer.mounted = true
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "dismount must clear raceHudActive so next mount is not stuck hidden")

    -- PreRaceSetup arriving right before seating (while still on foot) must survive until seated.
    mockPlayer.mounted = false
    events.onUpdate(0.20)
    observers["hudCarRaceController:OnForwardVehicleRaceUIEvent"](nil, { mode = vehicleRaceUI.PreRaceSetup })
    events.onUpdate(0.016)
    mockPlayer.mounted = true
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "race",
        "PreRaceSetup received just before seating must still hide once mounted")
    observers["hudCarRaceController:OnUninitialize"](nil)
    events.onUpdate(0.20)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "hudCarRaceController:OnUninitialize must clear raceHudActive")
    lastUICfg.raceMode = "track"

    -- Hard-hides: device/camera takeover, remote-control driving (foot only), UI zoom, minigame, death, cinematic camera.
    local hardCases = {
        { field = "controllingDevice", reason = "device_control", mounted = false },
        { field = "controllingCamera", reason = "device_control", mounted = false },
        { field = "uiZoomDevice", reason = "ui_zoom", mounted = false },
        { field = "inMinigame", reason = "minigame", mounted = false },
        { field = "deathMenu", reason = "death", mounted = false },
        { field = "cinematicCam", reason = "cinematic_cam", mounted = true },
    }
    for _, hc in ipairs(hardCases) do
        mockPlayer.mounted = hc.mounted
        if hc.field == "cinematicCam" then lastUICfg.hideInAutodrive = false end
        mockBlackboardState[hc.field] = true
        events.onUpdate(0.016)
        events.onDraw()
        assert(lastUIState.visible == false and lastUIState.reason == hc.reason and lastUIState.hardHide == true and lastUIState.visAlpha == 0.0,
            "hard-hide failed for " .. hc.field .. " (reason=" .. tostring(lastUIState.reason) .. ", hard=" .. tostring(lastUIState.hardHide) .. ")")
        mockBlackboardState[hc.field] = false
        if hc.field == "cinematicCam" then lastUICfg.hideInAutodrive = true end
    end

    -- Remote-control driving quickhack hides on foot, but does not hide when mounted in a quest vehicle.
    mockPlayer.mounted = false
    mockBlackboardState.remoteVehicleHash = 42
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "remote_vehicle" and lastUIState.hardHide == true,
        "remote-control driving on foot must hard-hide")
    mockPlayer.mounted = true
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "mounted vehicle with EntityIDVehicleRemoteControlled set (quest) must stay visible")
    mockBlackboardState.remoteVehicleHash = 0

    -- Smooth overlay hides: radial wheel (every frame) and phone contacts/SMS (throttled 0.06s),
    -- plus optional disable toggles (hideOnPhone, hideOnRadialWheel).
    assert(Config.DEFAULTS.hideOnPhone == true, "hideOnPhone must default to true")
    assert(Config.DEFAULTS.hideOnRadialWheel == true, "hideOnRadialWheel must default to true")
    local overlayCases = {
        { field = "radialWheel", reason = "radial_wheel", dt = 0.016, cfgKey = "hideOnRadialWheel" },
        { field = "contactsActive", reason = "phone", dt = 0.07, cfgKey = "hideOnPhone" },
        { field = "smsActive", reason = "phone", dt = 0.07, cfgKey = "hideOnPhone" },
    }
    for _, oc in ipairs(overlayCases) do
        mockBlackboardState[oc.field] = true
        events.onUpdate(oc.dt)
        events.onDraw()
        assert(lastUIState.visible == false and lastUIState.reason == oc.reason and lastUIState.hardHide == false,
            "overlay hide failed for " .. oc.field .. " (reason=" .. tostring(lastUIState.reason) .. ")")
        -- Disabling the toggle while the overlay is active must restore visibility immediately.
        lastUICfg[oc.cfgKey] = false
        events.onUpdate(0.016)
        events.onDraw()
        assert(lastUIState.visible == true and lastUIState.reason == "ok",
            oc.cfgKey .. "=false must keep navigation visible for " .. oc.field
                .. " (reason=" .. tostring(lastUIState.reason) .. ")")
        mockBlackboardState[oc.field] = false
        lastUICfg[oc.cfgKey] = true
        -- Re-enabling after overlay closes must not leave stale phoneOpen state behind.
        events.onUpdate(0.016)
        events.onDraw()
        assert(lastUIState.visible == true and lastUIState.reason == "ok",
            "re-enabling " .. oc.cfgKey .. " while overlay is closed must stay visible")
    end

    -- Patch 2.3 Autodrive Free Roam and Delamain Taxi under hideInAutodrive (throttled 0.10s).
    mockPlayer.mounted = true
    mockBlackboardState.freeRoam = true
    events.onUpdate(0.11)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "autodrive",
        "FreeRoamEnabled must hide under Autodrive toggle")
    mockBlackboardState.freeRoam = false
    mockBlackboardState.delamain = true
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "autodrive",
        "AutoDriveDelamain must hide under Autodrive toggle")
    mockBlackboardState.delamain = false

    -- Swimming state propagation from PSM into Route.sync.
    mockPlayer.mounted = false
    mockBlackboardState.swimming = gamePSMSwimming.Surface
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.isSwimming == true and lastUIState.isDiving == false,
        "surface swimming must stay visible with isSwimming=true")
    assert(syncCalls[#syncCalls].swimMode == "surface", "Route.sync must receive swimMode='surface'")
    mockBlackboardState.swimming = gamePSMSwimming.Diving
    events.onUpdate(0.016)
    assert(syncCalls[#syncCalls].swimMode == "diving", "Route.sync must receive swimMode='diving'")
    mockBlackboardState.swimming = gamePSMSwimming.Default
    events.onUpdate(0.016)
    assert(syncCalls[#syncCalls].swimMode == nil, "exiting water must clear swimMode to nil")

    -- Loading screen hard-hides: stateless engine save-lock (LoadingScreen only; never MainMenu),
    -- LoadingScreenProgressBarController:SetProgress (< 1.0 latches & zeroes visAlpha, >= 1.0 clears & primes lock check),
    -- FastTravelSystem:SetFastTravelStarted / OnLoadingScreenFinished, IsPreGame(), IsAttached(),
    -- stuck-observer self-heal, and onDraw stall guard.
    assert(observers["InitialLoadingScreenLogicController:OnInitialize"] == nil,
        "init.lua must NOT observe InitialLoadingScreenLogicController:OnInitialize (PreSpawnInitialLoadingScreen hazard)")
    assert(type(observers["LoadingScreenProgressBarController:SetProgress"]) == "function",
        "init.lua must observe LoadingScreenProgressBarController:SetProgress")
    assert(type(observers["LoadingScreenProgressBarController:OnUninitialize"]) == "function",
        "init.lua must observe LoadingScreenProgressBarController:OnUninitialize")
    assert(type(observers["FastTravelSystem:SetFastTravelStarted"]) == "function",
        "init.lua must observe FastTravelSystem:SetFastTravelStarted")
    assert(type(observers["FastTravelSystem:OnLoadingScreenFinished"]) == "function",
        "init.lua must observe FastTravelSystem:OnLoadingScreenFinished")

    -- Ensure route is built and visible first.
    events.onUpdate(0.16)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIRoute ~= nil, "baseline must be visible with active route")

    -- Game.IsSavingLocked() must be throttled during normal gameplay (not called every 16ms frame).
    local lockCallsBefore = mockSaveLockCalls
    events.onUpdate(0.016)
    events.onUpdate(0.016)
    assert(mockSaveLockCalls == lockCallsBefore,
        "Game.IsSavingLocked() must be throttled during normal gameplay")

    -- In-game menus emit gameSaveLockReason.MainMenu (6) ("In game menus present");
    -- must stay on reason='menu' and MUST NOT wipe currentRoute.
    local routeBeforeMenu = lastUIRoute
    mockBlackboardState.inMenu = true
    mockSaveLocks = { { reason = gameSaveLockReason.MainMenu } }
    events.onUpdate(0.16)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "menu" and lastUIState.hardHide == true,
        "in-game menu with MainMenu save lock must stay reason='menu', got " .. tostring(lastUIState.reason))
    assert(lastUIRoute == routeBeforeMenu, "opening a menu must NOT wipe currentRoute")
    mockBlackboardState.inMenu = false
    -- Even if MainMenu save lock lingers for a frame after IsInMenu clears, never treat MainMenu as loading.
    events.onUpdate(0.16)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok" and lastUIRoute == routeBeforeMenu,
        "MainMenu save lock alone must NOT trigger loading hard-hide or wipe currentRoute")
    mockSaveLocks = {}

    -- Progress bar active (< 1.0) immediately zeroes visAlpha and skips onDraw even before onUpdate,
    -- then hard-hides and clears stale route on onUpdate.
    local drawsBeforeProg = overlayDrawCount
    observers["LoadingScreenProgressBarController:SetProgress"](nil, 0.5)
    events.onDraw()
    assert(overlayDrawCount == drawsBeforeProg,
        "SetProgress(< 1.0) must immediately prevent onDraw before next onUpdate")
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "loading" and lastUIState.hardHide == true and lastUIState.visAlpha == 0.0,
        "loading progress < 1.0 must hard-hide navigation")
    assert(lastUIRoute == nil, "loading screen must clear stale currentRoute")

    -- Even after progress hits 1.0 (e.g. "Press Space to continue" briefing screen), SetProgress(1.0)
    -- primes the save-lock check so LoadingScreen (7) keeps navigation hidden until inkLoadingLayer clears.
    mockSaveLocks = { { reason = gameSaveLockReason.LoadingScreen } }
    observers["LoadingScreenProgressBarController:SetProgress"](nil, 1.0)
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "loading" and lastUIState.hardHide == true,
        "LoadingScreen save lock must keep briefing screen hidden after progress=1.0")

    -- Clearing LoadingScreen lock restores navigation on the fast 0.05 s poll and rebuilds route immediately.
    mockSaveLocks = {}
    events.onUpdate(0.06)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok" and lastUIRoute ~= nil,
        "clearing LoadingScreen lock must restore navigation and rebuild fresh route immediately")

    -- Non-loading save locks (e.g. Combat) must NOT trigger the loading screen hard-hide.
    mockSaveLocks = { { reason = gameSaveLockReason.Combat } }
    events.onUpdate(0.16)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "Combat save lock must not trigger loading hard-hide")
    mockSaveLocks = {}

    -- FastTravelSystem:SetFastTravelStarted immediately blocks onDraw (no SetProgress needed!),
    -- hard-hides after map menu closes, and clears cleanly on OnLoadingScreenFinished(true).
    local drawsBeforeFT = overlayDrawCount
    observers["FastTravelSystem:SetFastTravelStarted"](nil)
    events.onDraw()
    assert(overlayDrawCount == drawsBeforeFT,
        "SetFastTravelStarted must immediately prevent onDraw before next onUpdate")
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "loading" and lastUIRoute == nil,
        "SetFastTravelStarted must hard-hide and clear stale route without SetProgress")
    observers["FastTravelSystem:OnLoadingScreenFinished"](nil, true)
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok" and lastUIRoute ~= nil,
        "FastTravelSystem:OnLoadingScreenFinished(true) must clear fast-travel loading hide")

    -- Self-heal: a stray SetProgress(< 1.0) (e.g. menu subclass) without a 1.0 or LoadingScreen lock
    -- clears automatically after 0.50 s so navigation can never get permanently stuck hidden.
    observers["LoadingScreenProgressBarController:SetProgress"](nil, 0.4)
    events.onUpdate(0.016)
    assert(lastUIState.visible == false and lastUIState.reason == "loading", "stray progress starts hidden")
    events.onUpdate(0.30)
    events.onUpdate(0.30)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "stray SetProgress without LoadingScreen save lock must self-heal after 0.50s")

    -- Self-heal: stray SetFastTravelStarted without OnLoadingScreenFinished or LoadingScreen lock
    -- clears automatically after 2.00 s.
    observers["FastTravelSystem:SetFastTravelStarted"](nil)
    events.onUpdate(0.016)
    assert(lastUIState.visible == false and lastUIState.reason == "loading", "stray fast travel starts hidden")
    for _ = 1, 6 do events.onUpdate(0.40) end
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "stray SetFastTravelStarted without LoadingScreen lock must self-heal after 2.0s")

    -- onDraw stall guard: brief hitches (<= 0.50 s) must NOT blink the overlay, while sustained
    -- main-thread load stalls (> 0.50 s without onUpdate) must suppress rendering.
    local perfMod = require("perf")
    local origNowSec = perfMod.nowSec
    local fakeWall = 100.0
    perfMod.nowSec = function() return fakeWall end
    events.onUpdate(0.16)
    local drawsNormal = overlayDrawCount
    events.onDraw()
    assert(overlayDrawCount == drawsNormal + 1, "onDraw must render overlay when onUpdate is fresh")
    fakeWall = 100.40
    events.onDraw()
    assert(overlayDrawCount == drawsNormal + 2,
        "brief 400ms stutter must not blink the overlay")
    fakeWall = 100.55
    events.onDraw()
    assert(overlayDrawCount == drawsNormal + 2,
        "onDraw must suppress overlay when onUpdate has stalled > 0.50s")
    events.onUpdate(0.016)
    events.onDraw()
    assert(overlayDrawCount == drawsNormal + 3,
        "onDraw must resume rendering overlay once onUpdate ticks again")
    perfMod.nowSec = origNowSec

    -- Stateless pre-game and detached-player checks.
    mockPreGame = true
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "loading" and lastUIState.hardHide == true,
        "IsPreGame() must hard-hide navigation")
    mockPreGame = false

    mockPlayer.attached = false
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == false and lastUIState.reason == "loading" and lastUIState.hardHide == true,
        "detached player (IsAttached == false) must hard-hide navigation")
    mockPlayer.attached = true
    events.onUpdate(0.016)
    events.onDraw()
    assert(lastUIState.visible == true and lastUIState.reason == "ok",
        "re-attaching player must restore navigation")

    events.onOverlayClose()
    uiMod.draw = origUIDraw
    Config.save = origConfigSave
    ImGui = origImGui
    ImGuiCond = origImGuiCond
    ImGuiWindowFlags = origImGuiWindowFlags
    Observe = nil

    Route.sync = origSync
    print("[PASS] init.lua avoids 1-frame pre-transition mount build, defers mounting, catches dismount swap, and handles race modes")
end

local function countTurns(maneuvers)
    local n = 0
    for _, m in ipairs(maneuvers or {}) do
        if m.kind == "turn" then n = n + 1 end
    end
    return n
end

-- 7. subdivideSparseCurves: straight street approaching a single bend must not bow; sweeping curve still curves; walking skips it.
do
    -- 7a: Straight 100m driving street ending in a single 30-deg right bend.
    mockQuestMappin.pos = { x = 30.0, y = 152.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 100.0, z = 0.0 },
        { x = 30.0, y = 152.0, z = 0.0 },
    }
    local straightApproach = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(straightApproach, "straight approach driving route build failed")
    local bowErr = avgAbsXInYRange(straightApproach.samples, 20.0, 80.0)
    assert(bowErr < 0.25, "straight street before single bend must not bow into oncoming lane, got avgAbsX=" .. tostring(bowErr))

    -- 7b: Multi-chord sweeping right highway curve (both ends bend right ~20 deg CW) must still curve smoothly.
    local curvePts = {
        { x = 14.5, y = -40.0, z = 0.0 },  -- enters toward (0,0) heading up-left
        { x = 0.0, y = 0.0, z = 0.0 },     -- bends right ~20 deg onto (0,0)->(0,40)
        { x = 0.0, y = 40.0, z = 0.0 },    -- 40m chord with same-sign right bends at both ends
        { x = 14.5, y = 80.0, z = 0.0 },   -- bends right ~20 deg
    }
    mockQuestMappin.pos = { x = 14.5, y = 80.0, z = 0.0 }
    mockMMCC.questPoints = curvePts
    local curvedDrv = Route.sync(cfg, { x = 14.5, y = -40.0, z = 0.0 }, true, nil, { x = -0.34, y = 0.94 })
    assert(curvedDrv, "sweeping curve driving route build failed")
    local midCurveX = avgXInYRange(curvedDrv.samples, 15.0, 25.0)
    assert(midCurveX < -0.5, "multi-chord sweeping right curve must still arc outward cleanly, got midCurveX=" .. tostring(midCurveX))

    -- 7c: Same multi-chord bend on a walking route must skip subdivideSparseCurves (stay on chord x=0).
    local walkCurve = Route.sync(cfg, { x = 14.5, y = -40.0, z = 0.0 }, false, nil, { x = -0.34, y = 0.94 })
    assert(walkCurve, "walking route build failed")
    local walkMidAbsX = avgAbsXInYRange(walkCurve.samples, 15.0, 25.0)
    assert(walkMidAbsX < 0.15, "walking route must skip subdivideSparseCurves and stay on chord, got avgAbsX=" .. tostring(walkMidAbsX))

    -- 7d: Straight 70m driving street with a small 3-deg same-sign entry jog before a 30-deg turn must stay straight.
    local rad3, rad30 = math.rad(3.0), math.rad(30.0)
    mockQuestMappin.pos = { x = math.sin(rad30) * 20.0, y = 70.0 + math.cos(rad30) * 20.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = math.sin(rad3) * 40.0, y = -math.cos(rad3) * 40.0, z = 0.0 },
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 70.0, z = 0.0 },
        { x = math.sin(rad30) * 20.0, y = 70.0 + math.cos(rad30) * 20.0, z = 0.0 },
    }
    local jogStraight = Route.sync(cfg, { x = math.sin(rad3) * 40.0, y = -math.cos(rad3) * 40.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(jogStraight, "jog straight driving route build failed")
    local jogBow = avgAbsXInYRange(jogStraight.samples, 15.0, 55.0)
    assert(jogBow < 0.25, "straight street with 3-deg entry jog before 30-deg turn must not bow, got avgAbsX=" .. tostring(jogBow))

    -- 7e: Short 12m lane-merge stub (+3.5m) into a 60m straight road before a 25-deg turn must stay straight
    --     (even when forward2D aligns with the stub so anchorToPlayer keeps it).
    local rad25 = math.rad(25.0)
    mockQuestMappin.pos = { x = math.sin(rad25) * 20.0, y = 60.0 + math.cos(rad25) * 20.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 3.5, y = -12.0, z = 0.0 },
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 60.0, z = 0.0 },
        { x = math.sin(rad25) * 20.0, y = 60.0 + math.cos(rad25) * 20.0, z = 0.0 },
    }
    local mergeStraight = Route.sync(cfg, { x = 3.5, y = -12.0, z = 0.0 }, true, nil, { x = -0.28, y = 0.96 })
    assert(mergeStraight, "lane-merge straight driving route build failed")
    local mergeBow = avgAbsXInYRange(mergeStraight.samples, 15.0, 45.0)
    assert(mergeBow < 0.25, "lane-merge stub into straight road before turn must not bow, got avgAbsX=" .. tostring(mergeBow))

    -- 7g: Diagonal car-to-lane connector (-3.5m over 20m) while driving straight down the road must straighten onto x=0,
    --     while a real angled on-ramp merge (forward2D aligned with s1) must stay angled.
    mockQuestMappin.pos = { x = 0.0, y = 90.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = -3.5, y = 0.0, z = 0.0 },
        { x = 0.0, y = 20.0, z = 0.0 },
        { x = 0.0, y = 90.0, z = 0.0 },
    }
    local straightLane = Route.sync(cfg, { x = -3.5, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(straightLane, "diagonal connector straightening route build failed")
    local diagErr = avgAbsXInYRange(straightLane.samples, 2.0, 18.0)
    assert(diagErr < 0.20, "diagonal car-to-lane connector while facing road must straighten onto x=0, got avgAbsX=" .. tostring(diagErr))

    local onRamp = Route.sync(cfg, { x = -3.5, y = 0.0, z = 0.0 }, true, nil, { x = 0.172, y = 0.985 })
    assert(onRamp, "angled on-ramp route build failed")
    local rampX = avgXInYRange(onRamp.samples, 2.0, 12.0)
    assert(rampX < -1.0, "real angled on-ramp (forward2D aligned with s1) must stay angled, got avgX=" .. tostring(rampX))

    -- 7f: Genuine sweeping curve must not jump sideways as player advances along lPrev (40m -> 20m).
    mockQuestMappin.pos = { x = 14.5, y = 80.0, z = 0.0 }
    mockMMCC.questPoints = curvePts
    local curvedCloser = Route.sync(cfg, { x = 7.25, y = -20.0, z = 0.0 }, true, nil, { x = -0.34, y = 0.94 })
    assert(curvedCloser, "closer sweeping curve driving route build failed")
    local midCurveCloserX = avgXInYRange(curvedCloser.samples, 15.0, 25.0)
    assert(math.abs(midCurveCloserX - midCurveX) < 0.15,
        string.format("advancing along curve entry chord must not twist curve ahead (far=%.2f close=%.2f)", midCurveX, midCurveCloserX))

    print("[PASS] straight street stays straight before single bend, jog/merge stubs stay straight, sweeping curve stays stable, walking skips curve subdivision")
end

-- 8. Walking ground snap never climbs a 2m brick wall and marks wall samples blocked (0 wasted refreshUnsnapped rays);
--    driving Stage B still recovers unanchored +2.2m hill crests.
do
    local origRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    local rayCount = 0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        rayCount = rayCount + 1
        if group == "Static" then
            -- 2.0m solid brick wall spanning y in [20, 35]: PhysX returns immediate hit at origin
            -- when ray starts inside solid (< 2.0), or roof hit at z=2.0 when starting >= 2.0.
            if math.abs(from.x) < 2.0 and from.y >= 20.0 and from.y <= 35.0 then
                if from.z >= 2.0 and to.z <= 2.0 then
                    return true, { position = { x = from.x, y = from.y, z = 2.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                elseif from.z < 2.0 and from.z > 0.0 then
                    return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                end
                return false, nil
            end
            -- 1.1m utility box at (-10, 10): Stage A starts at 1.35 above box and hits flat top at z=1.1 (> walking rise 0.75).
            if math.abs(from.x + 10.0) < 2.0 and math.abs(from.y - 10.0) < 2.0 then
                if from.z >= 1.1 and to.z <= 1.1 then
                    return true, { position = { x = from.x, y = from.y, z = 1.1 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                end
                return false, nil
            end
            -- Unstreamed chunk at (100, 100): no Static collider loaded at all.
            if math.abs(from.x - 100.0) < 2.0 and math.abs(from.y - 100.0) < 2.0 then
                return false, nil
            end
            -- 2.2m driving hill crest at (50, 50): rays starting < 2.2 start inside terrain, >= 2.2 hit z=2.2.
            if math.abs(from.x - 50.0) < 2.0 and math.abs(from.y - 50.0) < 2.0 then
                if from.z >= 2.2 and to.z <= 2.2 then
                    return true, { position = { x = from.x, y = from.y, z = 2.2 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                elseif from.z < 2.2 and from.z > 0.0 then
                    return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                end
                return false, nil
            end
            if from.z > 0.0 and to.z < 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end

    -- Direct unit checks on World.snapGroundPoint.
    local wz, wHit, wBlocked = World.snapGroundPoint(0.0, 25.0, 0.0, nil, 0.75, 1.05, mockSpatialQueries, 1.8)
    assert(wHit == false and wBlocked == true and math.abs(wz) < 1e-4,
        string.format("walking snap must reject 2m wall roof as blocked, got z=%.2f hit=%s blocked=%s", wz, tostring(wHit), tostring(wBlocked)))

    local bz, bHit, bBlocked = World.snapGroundPoint(-10.0, 10.0, 0.0, nil, 0.75, 1.05, mockSpatialQueries, 1.8)
    assert(bHit == false and bBlocked == true and math.abs(bz) < 1e-4,
        string.format("walking snap must reject 1.1m utility box as blocked, got z=%.2f hit=%s blocked=%s", bz, tostring(bHit), tostring(bBlocked)))

    local uz, uHit, uBlocked = World.snapGroundPoint(100.0, 100.0, 0.0, nil, 0.75, 1.05, mockSpatialQueries, 1.8)
    assert(uHit == false and uBlocked == false and math.abs(uz) < 1e-4,
        string.format("unstreamed chunk must remain unblocked for refreshUnsnapped, got z=%.2f hit=%s blocked=%s", uz, tostring(uHit), tostring(uBlocked)))

    local dz, dHit, dBlocked = World.snapGroundPoint(50.0, 50.0, 0.0, nil, 1.25, 1.65, mockSpatialQueries, 3.2)
    assert(dHit == true and dBlocked == false and math.abs(dz - 2.2) < 1e-4,
        string.format("driving Stage B must still recover 2.2m hill crest, got z=%.2f hit=%s blocked=%s", dz, tostring(dHit), tostring(dBlocked)))

    -- Full walking route across the 2m brick wall: samples stay at sidewalk z=0 and refreshUnsnapped fires 0 rays.
    mockQuestMappin.pos = { x = 0.0, y = 60.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 15, 30, 45, 60 })
    local walkWall = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, false, nil, { x = 0.0, y = 1.0 })
    assert(walkWall and #walkWall.samples > 20, "walking wall route build failed")
    for _, s in ipairs(walkWall.samples) do
        assert(s.z < 0.3, "walking route must never climb 2m brick wall roof, found z=" .. tostring(s.z) .. " at y=" .. tostring(s.y))
        if s.y >= 20.0 and s.y <= 35.0 then
            assert(s.unsnapped == false, "wall-blocked walking sample must not stay unsnapped at y=" .. tostring(s.y))
        end
    end
    rayCount = 0
    local refreshed = Route.refreshUnsnapped(walkWall, false)
    assert(refreshed == 0 and rayCount == 0,
        "refreshUnsnapped must fire 0 rays on blocked wall samples (refreshed=" .. refreshed .. ", rays=" .. rayCount .. ")")

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay
    print("[PASS] walking ground snap stays off 2m walls and skips refresh re-probes; driving Stage B hill crest preserved")
end

-- 9. anchorToPlayer start-entry stub trimming: trims Image 2 sideways L-hooks & >3.2m fold-backs, preserves real 90-deg corners.
do
    -- 9a: Image 2 perpendicular sideways lane-entry hook (car at x=-2.5 facing +Y, lane at x=0.5).
    mockQuestMappin.pos = { x = 0.5, y = 175.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = -2.5, y = 0.0, z = 0.0 },
        { x = 0.5, y = 0.0, z = 0.0 },
        { x = 0.5, y = 175.0, z = 0.0 },
    }
    local hook90 = Route.sync(cfg, { x = -2.5, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(hook90 and #hook90.samples > 10, "hook90 route build failed")
    assert(math.abs(hook90.samples[1].x - 0.5) < 0.25,
        "sideways L-hook must be trimmed onto lane x=0.5, got start x=" .. tostring(hook90.samples[1].x))
    assert(countTurns(hook90.maneuvers) == 0,
        "trimmed sideways L-hook must emit 0 turn maneuvers, got " .. tostring(countTurns(hook90.maneuvers)))

    -- 9b: Angled rear-bumper hook (car at (-2.0, 2.0) facing +Y, GPS node behind at (0.5, 0.0)).
    mockMMCC.questPoints = {
        { x = -2.0, y = 2.0, z = 0.0 },
        { x = 0.5, y = 0.0, z = 0.0 },
        { x = 0.5, y = 175.0, z = 0.0 },
    }
    local hookAngled = Route.sync(cfg, { x = -2.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(hookAngled and #hookAngled.samples > 10, "hookAngled route build failed")
    assert(math.abs(hookAngled.samples[1].x - 0.5) < 0.25 and hookAngled.samples[1].y >= 1.5,
        string.format("angled rear hook must project to (0.5, 2.0), got (%.2f, %.2f)", hookAngled.samples[1].x, hookAngled.samples[1].y))
    assert(countTurns(hookAngled.maneuvers) == 0,
        "trimmed angled rear hook must emit 0 turn maneuvers, got " .. tostring(countTurns(hookAngled.maneuvers)))

    -- 9c: Real 90-deg left street corner 4.0m ahead (car facing +Y along first segment) MUST be preserved.
    mockQuestMappin.pos = { x = -100.0, y = 4.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 4.0, z = 0.0 },
        { x = -100.0, y = 4.0, z = 0.0 },
    }
    local realCorner = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(realCorner and #realCorner.samples > 10, "realCorner route build failed")
    assert(math.abs(realCorner.samples[1].x) < 0.25 and math.abs(realCorner.samples[1].y) < 0.5,
        string.format("real 90-deg corner 4m ahead must keep start near (0,0), got (%.2f, %.2f)", realCorner.samples[1].x, realCorner.samples[1].y))
    assert(countTurns(realCorner.maneuvers) >= 1,
        "real 90-deg corner 4m ahead must keep its turn maneuver")

    -- 9d: >3.2m unclamped UpdateGPSPathFromPoints front fold-back overshoot (6m past points[2]).
    mockQuestMappin.pos = { x = 0.0, y = 175.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 6.0, z = 0.0 },
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 175.0, z = 0.0 },
    }
    local foldBack = Route.sync(cfg, { x = 0.0, y = 6.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(foldBack and #foldBack.samples > 10, "foldBack route build failed")
    assert(foldBack.samples[1].y >= 5.5,
        "front fold-back overshoot must start near player y=6.0, got y=" .. tostring(foldBack.samples[1].y))
    assert(countTurns(foldBack.maneuvers) == 0,
        "front fold-back overshoot must emit 0 turn maneuvers, got " .. tostring(countTurns(foldBack.maneuvers)))
    print("[PASS] sideways L-hooks and front fold-backs trimmed; real 90-deg street corners preserved")
end

-- 10. Walking occlusion uses stride 2 (probing every 2nd sample instead of every sample).
do
    local origRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    local staticRays = 0
    local totalRays = 0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, _, _, group)
        totalRays = totalRays + 1
        if group == "Static" then staticRays = staticRays + 1 end
        return false, nil
    end

    local samples = {}
    for i = 1, 40 do
        samples[i] = { x = 0.0, y = 2.0 + i * 0.45, z = 0.0, s = i * 0.45 }
    end
    local view = World.captureView()
    assert(view, "captureView failed")
    view.pos = { x = 0.0, y = 0.0, z = 1.6 }
    local occCfg = Config.deepCopy(cfg)
    occCfg.occlusionMode = "full"
    local st = { isDriving = false, horizon = 25.0, playerPos = { x = 0.0, y = 0.0, z = 0.0 } }
    local pulse = { active = true, reach = 25.0 }
    World.computeRouteOcclusion(view, { samples = samples }, st, pulse, occCfg)
    -- With stride 2, 40 visible samples probe 21 indices (1,3..39,40) instead of 40 (nearly half the rays).
    assert(staticRays == 21, "walking occlusion with stride 2 should probe 21 of 40 samples, got " .. tostring(staticRays))

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay
    print("[PASS] walking occlusion uses stride 2 (" .. staticRays .. " static / " .. totalRays .. " total rays for 40 samples)")
end

-- 11. Ground turn chevrons on a tight 90-deg corner: symmetric non-inverted wings, mitered strokes,
-- rear-wing bumper clearance fade, uniform non-strobe default, and fill/outline controls.
do
    mockQuestMappin.pos = { x = 80.0, y = 24.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 24.0, z = 0.0 },
        { x = 80.0, y = 24.0, z = 0.0 },
    }
    local cornerRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(cornerRoute and #cornerRoute.samples > 10, "tight corner route build failed")

    local turnM = nil
    for _, m in ipairs(cornerRoute.maneuvers) do
        if m.kind == "turn" then turnM = m; break end
    end
    assert(turnM, "expected a turn maneuver on tight 90-deg corner")

    local quads = {}
    local fillRects = {}
    local multiRects = {}
    local lineCalls = 0
    local origImGui = ImGui
    ImGui = {
        ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4, col)
            quads[#quads + 1] = { x1, y1, x2, y2, x3, y3, x4, y4, col }
        end,
        ImDrawListAddLine = function()
            lineCalls = lineCalls + 1
        end,
        ImDrawListAddRectFilled = function(_, x0, y0, x1, y1, col)
            fillRects[#fillRects + 1] = { x0, y0, x1, y1, col }
        end,
        ImDrawListAddRectFilledMultiColor = function(_, x0, y0, x1, y1, cUL, cUR, cBR, cBL)
            multiRects[#multiRects + 1] = { x0, y0, x1, y1, cUL, cUR, cBR, cBL }
        end,
        ImDrawListAddText = function() end,
        CalcTextSize = function() return 24, 14 end,
    }

    local chevCfg = Config.deepCopy(cfg)
    chevCfg.driving.calloutStyle = "ground"
    chevCfg.driving.calloutIconScale = 1.0
    chevCfg.driving.calloutTextScale = 0.0
    assert(chevCfg.driving.chevronStrobe == false, "chevronStrobe must default to false")

    -- Top-down camera directly above the corner looking straight down (-Z) so screen areas reflect true road symmetry.
    local topView = {
        origin = { x = 4.0, y = 18.0, z = 45.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 1.0, z = 0.0 },
        forward = { x = 0.0, y = 0.0, z = -1.0 },
        fov = 60.0,
        aspect = 16.0 / 9.0,
        tanHalfFov = math.tan(math.rad(30.0)),
        w = 1920,
        h = 1080,
    }

    local function drawChev(tSec, pPos, mOverride)
        quads, fillRects, multiRects, lineCalls = {}, {}, {}, 0
        Callouts.drawTurnCallout({}, topView, mOverride or turnM, {
            rgb = { 255, 204, 42 },
            alpha = 0.9,
            isDriving = true,
            playerPos = pPos or { x = 0.0, y = 0.0, z = 0.0 },
            cfg = chevCfg,
            samples = cornerRoute.samples,
            timeSec = tSec,
            urgency = 0.6,
        })
    end

    drawChev(1.0)
    -- Default ground chevrons emit 2 fill quads + 1 centerline stitch line + 14 mitered outline quads = 16 quads + 1 line each.
    assert(#fillRects == 0 and #multiRects == 0, "default ground chevrons should use 2-quad fill instead of scanline rects")
    assert(#quads >= 48 and (#quads % 16) == 0, "expected >= 3 chevrons (16 quads each), got " .. tostring(#quads))

    local function quadArea(q)
        local x1, y1, x2, y2, x3, y3, x4, y4 = q[1], q[2], q[3], q[4], q[5], q[6], q[7], q[8]
        local a1 = (x2 - x1) * (y3 - y1) - (y2 - y1) * (x3 - x1)
        local a2 = (x3 - x1) * (y4 - y1) - (y3 - y1) * (x4 - x1)
        -- Both triangles of a convex non-bowtie quad must share the same sign.
        assert(a1 * a2 > 0.0, string.format("bowtie/inverted chevron quad detected (a1=%.2f, a2=%.2f)", a1, a2))
        return math.abs(a1 + a2) * 0.5
    end

    local chevCount = #quads / 16
    assert(lineCalls == chevCount, "expected 1 centerline stitch line per chevron, got " .. tostring(lineCalls))
    -- Check the 3 far chevrons (all fully past bumpClear + fadeBand = 4.8m) share uniform color/alpha when strobe is off.
    local lastRidgeCol = quads[#quads - 1][9]
    for c = 0, chevCount - 1 do
        -- Leading-V ridge quads (indices 15 and 16 after 2 fill + 12 bloom/rim quads) represent left and right wings.
        local leftArea = quadArea(quads[c * 16 + 15])
        local rightArea = quadArea(quads[c * 16 + 16])
        local ratio = math.max(leftArea, rightArea) / math.max(1e-4, math.min(leftArea, rightArea))
        assert(ratio < 1.15, string.format("chevron %d wings pinched/asymmetric (left=%.1f right=%.1f ratio=%.2f)", c + 1, leftArea, rightArea, ratio))
        if c >= chevCount - 3 then
            assert(quads[c * 16 + 15][9] == lastRidgeCol, "chevron strobe off must keep uniform alpha across clear chevrons")
        end
    end

    -- Moving car right up to the turn (y=11m -> m.s=13m; offsets -17 and -9.2 sit behind/on hood)
    -- must cull both hood-overlapping chevrons while keeping the 2 clear chevrons ahead.
    local closeRoute = Route.sync(cfg, { x = 0.0, y = 11.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    local closeM = nil
    for _, m in ipairs(closeRoute.maneuvers) do
        if m.kind == "turn" then closeM = m; break end
    end
    assert(closeM, "expected close turn maneuver")
    quads, fillRects, multiRects, lineCalls = {}, {}, {}, 0
    Callouts.drawTurnCallout({}, topView, closeM, {
        rgb = { 255, 204, 42 }, alpha = 0.9, isDriving = true,
        playerPos = { x = 0.0, y = 11.0, z = 0.0 }, cfg = chevCfg,
        samples = closeRoute.samples, timeSec = 1.0, urgency = 0.6,
    })
    assert((#quads / 16) == 2, "expected hood-overlapping chevrons culled when rear wings reach bumper, got " .. tostring(#quads / 16))

    -- Strobe enabled varies chevron alpha across slots.
    chevCfg.driving.chevronStrobe = true
    drawChev(1.0)
    local distinctCols = {}
    for c = 0, (#quads / 16) - 1 do distinctCols[quads[c * 16 + 15][9]] = true end
    local nDistinct = 0
    for _ in pairs(distinctCols) do nDistinct = nDistinct + 1 end
    assert(nDistinct >= 2, "chevron strobe on should vary brightness across chevrons")

    -- Outline luminosity = 0.0 disables all outline quads while keeping the 2-quad filled shape + stitch.
    chevCfg.driving.chevronStrobe = false
    chevCfg.driving.chevronOutlineLuminosity = 0.0
    drawChev(1.0)
    assert(#quads == chevCount * 2 and lineCalls == chevCount,
        string.format("chevronOutlineLuminosity=0 must emit only 2 fill quads + 1 stitch per chevron, got q=%d l=%d", #quads, lineCalls))

    -- Fill luminosity = 0.0 disables fill quads/stitch while keeping mitered outline quads.
    chevCfg.driving.chevronOutlineLuminosity = 1.0
    chevCfg.driving.chevronFillLuminosity = 0.0
    drawChev(1.0)
    assert(#fillRects == 0 and #multiRects == 0 and lineCalls == 0, "chevronFillLuminosity=0 must emit 0 fill ops")
    assert(#quads == chevCount * 14, "chevronFillLuminosity=0 must still draw 14 outline quads per chevron")

    -- Dual upcoming turns in ground chevron mode draw full chevrons for both turns without overlapping turn 1.
    chevCfg.driving.chevronFillLuminosity = 0.65
    chevCfg.driving.showChainedHint = false
    mockQuestMappin.pos = { x = 60.0, y = 90.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 26.0, z = 0.0 },
        { x = 50.0, y = 26.0, z = 0.0 },
        { x = 50.0, y = 90.0, z = 0.0 },
    }
    local dualRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    local dualTurns = {}
    for _, m in ipairs(dualRoute.maneuvers) do
        if m.kind == "turn" then dualTurns[#dualTurns + 1] = m end
    end
    assert(#dualTurns >= 2, "expected 2 separate turns in dual-turn test route, got " .. tostring(#dualTurns))
    quads, fillRects, multiRects, lineCalls = {}, {}, {}, 0
    Callouts.drawTurnCallout({}, topView, dualTurns[1], {
        rgb = { 255, 204, 42 }, alpha = 0.9, chainedAlpha = 0.75, chainedNext = dualTurns[2],
        isDriving = true, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, cfg = chevCfg,
        samples = dualRoute.samples, timeSec = 1.0, urgency = 0.0,
    })
    assert((#quads / 16) >= 6, "dual upcoming turns must render chevrons for both turns, got " .. tostring(#quads / 16))

    ImGui = origImGui
    print("[PASS] ground chevrons keep seamless fill, rear-wing bumper clearance, non-strobe default, and fill/outline controls (" .. chevCount .. " chevrons)")
end

-- 12. 3rd-person driving self-vehicle occlusion vs 1st-person cockpit self-exclusion.
do
    local origRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    -- Simulate V's own car hull around playerPos (0, 0, 0): hood/body z<=1.05 for y in [-2.2, 2.4], cabin roof z<=1.45 for y in [-1.4, 0.7].
    local function rayHitsBox(from, to, x0, x1, y0, y1, z0, z1)
        local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
        local tMin, tMax = 0.0, 1.0
        local function slab(f, d, lo, hi)
            if math.abs(d) < 1e-6 then
                return f >= lo and f <= hi
            end
            local t1, t2 = (lo - f) / d, (hi - f) / d
            if t1 > t2 then t1, t2 = t2, t1 end
            if t1 > tMin then tMin = t1 end
            if t2 < tMax then tMax = t2 end
            return tMin <= tMax
        end
        return slab(from.x, dx, x0, x1)
            and slab(from.y, dy, y0, y1)
            and slab(from.z, dz, z0, z1)
    end
    local function rayHitsOwnCar(from, to)
        return rayHitsBox(from, to, -1.0, 1.0, -2.2, 2.4, 0.1, 1.05)
            or rayHitsBox(from, to, -0.9, 0.9, -1.4, 0.7, 0.9, 1.45)
    end

    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Vehicle" and rayHitsOwnCar(from, to) then
            return true, nil
        end
        return false, nil
    end

    local samples = {}
    for i = 0, 20 do
        local y = -2.0 + i * 1.0
        samples[#samples + 1] = { x = 0.0, y = y, z = 0.0, s = y }
    end
    local occCfg = Config.deepCopy(cfg)
    occCfg.occlusionMode = "ghost"
    occCfg.occlusionTargets = "all"
    occCfg.driving.coreLuminosity = 0.8
    local st = { isDriving = true, horizon = 30.0, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, forward2D = { x = 0.0, y = 1.0 } }
    local pulse = { active = true, reach = 30.0 }

    -- 1st-person camera inside cabin (dist ~0.55m <= 2.4m): selfRadius=3.25 must keep road ahead unoccluded.
    local fppView = {
        origin = { x = 0.0, y = 0.0, z = 1.3 },
        forward = { x = 0.0, y = 0.98, z = -0.20 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.20, z = 0.98 },
        tanHalfFov = 0.577, aspect = 16 / 9, w = 1920, h = 1080,
    }
    local fppOcc = World.computeRouteOcclusion(fppView, { samples = samples }, st, pulse, occCfg)
    assert(fppOcc[12] ~= true and fppOcc[18] ~= true, "1st-person driving must not self-occlude road ahead through windshield")

    -- 3rd-person camera behind/above car (dist > 5.5m > 2.4m): selfRadius=0 allows car hull to occlude road hidden behind hood/roof.
    local tppView = {
        origin = { x = 0.0, y = -5.5, z = 2.2 },
        forward = { x = 0.0, y = 0.96, z = -0.28 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.28, z = 0.96 },
        tanHalfFov = 0.577, aspect = 16 / 9, w = 1920, h = 1080,
    }
    local tppOcc = World.computeRouteOcclusion(tppView, { samples = samples }, st, pulse, occCfg)
    -- Sample 5 is y=2.0m (directly under/behind hood); sample 19 is y=16.0m (well past hood).
    assert(tppOcc[5] == true, "3rd-person driving should occlude road sample hidden behind own car hood")
    assert(tppOcc[19] ~= true, "3rd-person driving should keep clear road ahead of hood unoccluded")

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay
    print("[PASS] 3rd-person driving occludes behind own vehicle hull while 1st-person preserves self-exclusion")
end

-- 13. Bridge/overpass stability: no false vertical chord rebuilds, continuous arched deck lock,
--     no overhead bridge grab when driving underneath, and refreshUnsnapped miss backoff.
do
    local origRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    local groundRays = 0

    -- Arched overpass deck from y=0..100m peaking at z=4.0m (sparse GPS chord stays flat at z=0),
    -- with a lower underpass road at z=0.0m directly underneath.
    local function deckZ(y)
        if y < 0.0 or y > 100.0 then return 0.0 end
        return 4.0 * math.sin(math.pi * y / 100.0)
    end
    local streamMaxY = 100.0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            groundRays = groundRays + 1
            if from.y > streamMaxY then return false, nil end
            local dz = deckZ(from.y)
            -- Upper arched bridge deck
            if dz > 0.05 and from.z >= dz and to.z <= dz then
                return true, { position = { x = from.x, y = from.y, z = dz }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            -- Lower road underneath at z=0
            if from.z >= 0.0 and to.z <= 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end

    -- 13a: Smooth arched overpass stays locked to upper deck (z=4.0m apex) despite sparse GPS chord at z=0 and lower road underneath.
    mockQuestMappin.pos = { x = 0.0, y = 160.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 100.0, z = 0.0 },
        { x = 0.0, y = 160.0, z = 0.0 },
    }
    local bridgeRoute = Route.sync(cfg, { x = 0.0, y = 1.0, z = deckZ(1.0) }, true, nil, { x = 0.0, y = 1.0 })
    assert(bridgeRoute and #bridgeRoute.samples > 80, "bridge route build failed")
    local peakZ = 0.0
    for _, s in ipairs(bridgeRoute.samples) do
        if s.y >= 45.0 and s.y <= 55.0 then
            if s.z > peakZ then peakZ = s.z end
            assert(s.z > 3.2, string.format("overpass beam snapped down off bridge deck at y=%.1f: z=%.2f (expected ~%.2f)", s.y, s.z, deckZ(s.y)))
        end
    end
    assert(peakZ > 3.7, "overpass beam failed to ride arched deck crest, peakZ=" .. tostring(peakZ))

    -- 13a2: Bridge expansion-joint crack (1-sample ray drop hitting girder 1.1m below deck) must be flattened.
    local crackRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(self, from, to, group)
        if group == "Static" and math.abs(from.y - 29.7) < 0.65 then
            local dz = deckZ(from.y) - 1.1
            if from.z >= dz and to.z <= dz then
                return true, { position = { x = from.x, y = from.y, z = dz }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return crackRay(self, from, to, group)
    end
    local seamRoute = Route.sync(cfg, { x = 0.0, y = 1.0, z = deckZ(1.0) }, true, nil, { x = 0.0, y = 1.0 })
    mockSpatialQueries.SyncRaycastByCollisionGroup = crackRay
    for _, s in ipairs(seamRoute.samples) do
        if s.y >= 26.0 and s.y <= 34.0 then
            local expectZ = deckZ(s.y)
            assert(math.abs(s.z - expectZ) < 0.25,
                string.format("bridge expansion-joint 1-sample dip must be smoothed at y=%.1f: z=%.2f (expected %.2f)", s.y, s.z, expectZ))
        end
    end

    -- 13b: Sliding raw.points[1].z upward by 1.8m as V climbs the bridge arch must NOT trigger false rawShiftDetected rebuilds.
    mockMMCC.questPoints = {
        { x = 0.0, y = 16.0, z = 1.8 },
        { x = 0.0, y = 100.0, z = 0.0 },
        { x = 0.0, y = 160.0, z = 0.0 },
    }
    local syncedBridge, evBridge, rebBridge = Route.sync(cfg, { x = 0.0, y = 16.0, z = deckZ(16.0) }, true, bridgeRoute, { x = 0.0, y = 1.0 })
    assert(rebBridge == false and evBridge == nil and syncedBridge == bridgeRoute,
        "1.8m arched-bridge vertical chord sag must not trigger false route rebuild")

    -- Sustained genuine 6.0m vertical deck swap (upper deck <-> lower road) MUST still rebuild after confirmation.
    mockMMCC.questPoints = {
        { x = 0.0, y = 16.0, z = 6.5 },
        { x = 0.0, y = 100.0, z = 6.5 },
        { x = 0.0, y = 160.0, z = 6.5 },
    }
    local rebDeckSwap = false
    for _ = 1, 4 do
        _, _, rebDeckSwap = Route.sync(cfg, { x = 0.0, y = 16.0, z = deckZ(16.0) }, true, bridgeRoute, { x = 0.0, y = 1.0 })
    end
    assert(rebDeckSwap == true, "sustained 6.5m deck level swap must still rebuild")

    -- 13c: Driving underneath a 3.0m overpass in open air when lower road is missing must NOT grab overhead deck via Stage B.
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            -- Only overhead deck at z=3.0 exists (lower road unstreamed/gap); Stage A from 1.35 misses in open air.
            if from.z >= 3.0 and to.z <= 3.0 then
                return true, { position = { x = from.x, y = from.y, z = 3.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    local underZ, underHit, underBlocked = World.snapGroundPoint(0.0, 50.0, 0.0, nil, 1.25, 1.65, mockSpatialQueries, 5.5)
    assert(underHit == false and underBlocked == false and math.abs(underZ) < 1e-4,
        string.format("open-air Stage A miss under 3m overpass must not grab overhead deck: z=%.2f hit=%s", underZ, tostring(underHit)))

    -- 13d: refreshUnsnapped backs off on unstreamed misses instead of hammering rays every 0.15s tick.
    streamMaxY = 50.0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            groundRays = groundRays + 1
            if from.y <= streamMaxY and from.z >= 0.0 and to.z <= 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 140.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 50, 100, 140 })
    local streamRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    -- Samples 50..115m already missed during buildSpline, so immediate refreshUnsnapped must fire 0 rays.
    groundRays = 0
    Route.refreshUnsnapped(streamRoute, true)
    assert(groundRays == 0, "immediate refreshUnsnapped after buildSpline miss must fire 0 rays (backoff), got " .. tostring(groundRays))
    -- Advance 20m closer (past 16m retry threshold) while still unstreamed -> probes once (up to budget), then backs off again.
    Route.updatePlayerProgress(streamRoute, { x = 0.0, y = 20.0, z = 0.0 })
    groundRays = 0
    Route.refreshUnsnapped(streamRoute, true)
    assert(groundRays > 0, "refreshUnsnapped should re-probe after advancing >= 16m")
    -- Stream chunk in and advance another 20m -> samples snap cleanly.
    streamMaxY = 140.0
    Route.updatePlayerProgress(streamRoute, { x = 0.0, y = 40.0, z = 0.0 })
    groundRays = 0
    local snapped = Route.refreshUnsnapped(streamRoute, true)
    assert(snapped > 0 and groundRays > 0, "refreshUnsnapped must snap once chunk streams in and player approaches >= 16m")

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay
    print("[PASS] overpass deck lock, vertical chord sag stability, no overhead grab, and refreshUnsnapped backoff")
end

-- 14. Let There Be Flight (FlightGuidance): 3D aerial route skips ground snap & off-road fallback,
--     syncs by flightRevision, and respects cfg.followFlightRoute toggle + landing transition.
do
    local origRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    local groundRays = 0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            groundRays = groundRays + 1
            if from.z >= 0.0 and to.z <= 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end

    local flFlying = true
    local flRev = 1
    local flGetRouteCalls = 0
    local flPts = {
        { x = 0.0, y = 0.0, z = 60.0 },
        { x = 0.0, y = 40.0, z = 80.0 },
        { x = 0.0, y = 90.0, z = 95.0 },
        { x = 40.0, y = 130.0, z = 75.0 },
    }
    _G.FlightGuidance = {
        IsFlying = function() return flFlying end,
        HasRoute = function() return flFlying and #flPts >= 2 end,
        GetRoute = function() flGetRouteCalls = flGetRouteCalls + 1; return flPts end,
        GetRouteRevision = function() return flRev end,
    }
    mockQuestMappin.pos = { x = 40.0, y = 130.0, z = 75.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 50, 100, 140 })

    local flCfg = Config.deepCopy(cfg)
    assert(flCfg.followFlightRoute == true, "followFlightRoute must default to true")
    assert(math.abs((flCfg.flightZOffset or 0) - (-1.25)) < 1e-6,
        "flightZOffset must default to -1.25m, got " .. tostring(flCfg.flightZOffset))
    groundRays = 0
    local flRoute, flEv, flReb = Route.sync(flCfg, { x = 0.0, y = 0.0, z = 60.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(flRoute and flRoute.isFlight == true and flRoute.isOffRoad == false and flReb == true,
        "expected 3D aerial flight route when FlightGuidance is active")
    assert(groundRays == 0, "flight route build must fire 0 ground snap rays, got " .. tostring(groundRays))
    local maxZ = 0.0
    for _, s in ipairs(flRoute.samples) do
        if s.z > maxZ then maxZ = s.z end
        assert(s.z >= 55.0, "flight route sample must stay in mid-air, got z=" .. tostring(s.z))
    end
    assert(maxZ > 88.0, "flight route must preserve aerial climb altitude, maxZ=" .. tostring(maxZ))
    assert(Route.refreshUnsnapped(flRoute, true) == 0 and groundRays == 0,
        "refreshUnsnapped must skip flight routes with 0 ground rays")

    -- Flying 25m off-corridor at same flightRevision must not trigger false rebuilds or call GetRoute().
    flGetRouteCalls = 0
    local sameFl, sameEv, sameReb = Route.sync(flCfg, { x = 25.0, y = 20.0, z = 85.0 }, true, flRoute, { x = 0.0, y = 1.0 })
    assert(sameReb == false and sameEv == nil and sameFl == flRoute,
        "same flightRevision must not rebuild when straying off aerial corridor")
    assert(flGetRouteCalls == 0,
        "unchanged flightRevision must skip FlightGuidance.GetRoute() to avoid GC churn, got " .. tostring(flGetRouteCalls))

    -- Bumping flightRevision fetches GetRoute() once and rebuilds silently to the new aerial plan.
    flRev = 2
    flPts = {
        { x = 25.0, y = 20.0, z = 85.0 },
        { x = 35.0, y = 80.0, z = 82.0 },
        { x = 40.0, y = 130.0, z = 75.0 },
    }
    flGetRouteCalls = 0
    local revFl, revEv, revReb = Route.sync(flCfg, { x = 25.0, y = 20.0, z = 85.0 }, true, flRoute, { x = 0.0, y = 1.0 })
    assert(revReb == true and revEv == nil and revFl.isFlight == true and revFl.flightRevision == 2,
        "flightRevision increment must rebuild aerial route silently")
    assert(flGetRouteCalls == 1,
        "changed flightRevision should fetch GetRoute() once, got " .. tostring(flGetRouteCalls))

    -- Turning off followFlightRoute falls back to road GPS cleanly.
    flCfg.followFlightRoute = false
    local roadFl, roadEv, roadReb = Route.sync(flCfg, { x = 0.0, y = 20.0, z = 0.0 }, true, revFl, { x = 0.0, y = 1.0 })
    assert(roadReb == true and roadEv == nil and roadFl.isFlight == false,
        "disabling followFlightRoute must switch back to road GPS")

    -- Re-enabling flight while LTBF is mid-replan (IsFlying=true, HasRoute=false) must NOT flash ground road GPS.
    flCfg.followFlightRoute = true
    local savedPts = flPts
    flPts = {}
    groundRays = 0
    local planningRoute = Route.sync(flCfg, { x = 25.0, y = 20.0, z = 85.0 }, true, revFl, { x = 0.0, y = 1.0 })
    assert(planningRoute == nil and groundRays == 0,
        "mid-air LTBF planning gap (IsFlying=true, HasRoute=false) must stay blank with 0 ground rays")
    flPts = savedPts

    -- Long 2000m flight route builds a >=1400m window with coarser ~2.6m sampling and caps flight nearOffset <= 32m.
    -- Long aerial route projects out >=1900m with lean sample count, extended far-fade band,
    -- and adaptive-stride occlusion rays beyond 320m.
    local longFlPts = {}
    for i = 0, 200 do
        longFlPts[#longFlPts + 1] = { x = 0.0, y = i * 10.0, z = 80.0 }
    end
    flPts = longFlPts
    flRev = 3
    local longFl = Route.sync(flCfg, { x = 0.0, y = 0.0, z = 80.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(longFl and longFl.isFlight and longFl.cachedWindowEnd >= 1950.0 and #longFl.samples < 600,
        string.format("long flight route must cover >=1950m with <600 samples, got end=%.1fm n=%d",
            longFl and longFl.cachedWindowEnd or 0, longFl and #longFl.samples or 0))
    local flNear = Config.effectiveNearOffset(flCfg.driving, true, 180.0, true)
    assert(flNear <= 32.0, "flight nearOffset at 180 m/s must stay <= 32m, got " .. tostring(flNear))
    local hoverScale = Config.flightFarScale(flCfg, 10.0)
    local fastScale = Config.flightFarScale(flCfg, 140.0)
    assert(hoverScale >= 3.9 and fastScale > hoverScale,
        string.format("flightFarScale must project well ahead while hovering and boost at speed (hover=%.2f fast=%.2f)", hoverScale, fastScale))
    local Render = require("render")
    local flSteadyMask = Render.makeLayerSteadyMasks(flCfg.driving, longFl.totalDist, true, hoverScale)
    assert(flSteadyMask.coreH >= 500.0 and flSteadyMask.coreBand > 60.0,
        string.format("flight steady mask must project >=500m with smooth >60m fade band, got H=%.1f band=%.1f",
            flSteadyMask.coreH, flSteadyMask.coreBand))

    -- Occlusion rays during flight must target the configured flightZOffset plane and reach past 320m with lean ray count.
    flCfg.flightZOffset = -0.85
    local occTargetZs = {}
    local maxOccY = 0.0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            occTargetZs[#occTargetZs + 1] = to.z
            if to.y > maxOccY then maxOccY = to.y end
        end
        return false, nil
    end
    local flView = {
        origin = { x = 0.0, y = -2.0, z = 80.0 - 0.85 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        w = 1920, h = 1080, tanHalfFov = 0.7,
    }
    World.computeRouteOcclusion(flView, longFl, {
        isDriving = true,
        speed = 120.0,
        smoothSpeed = 120.0,
        horizon = 150.0,
        playerPos = { x = 0.0, y = 0.0, z = 80.0 },
        forward2D = { x = 0.0, y = 1.0 },
    }, { active = true, reach = 1000.0 }, flCfg)
    assert(#occTargetZs > 0 and #occTargetZs < 95 and maxOccY > 900.0,
        string.format("flight occlusion must cover >900m in <95 rays, got rays=%d maxY=%.1f", #occTargetZs, maxOccY))
    for _, tz in ipairs(occTargetZs) do
        assert(math.abs(tz - (80.0 - 0.85)) < 0.05,
            string.format("flight occlusion target Z must honor flightZOffset (-0.85), got %.3f", tz))
    end
    flCfg.flightZOffset = Config.DEFAULTS.flightZOffset

    -- 3rd-person flight car hull sitting strictly between two 3.5m samples (midpoint probe) must still occlude,
    -- and World.refreshNearOcclusion must keep distant building shadows world-locked in arc as playerArc advances.
    local hullHitCount = 0
    local origRayMid = mockSpatialQueries.SyncRaycastByCollisionGroup
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        -- Car hull straddling midpoint between sample at y=7.0 and y=10.5 (only hits y in 8.1..9.4).
        if group == "Vehicle" and to.y >= 8.1 and to.y <= 9.4 then
            hullHitCount = hullHitCount + 1
            return true, nil
        end
        -- Distant skyscraper at world y = 220..240m.
        if group == "Static" and to.y >= 220.0 and to.y <= 240.0 then
            return true, nil
        end
        return false, nil
    end
    flCfg.occlusionTargets = "all"
    local tppFlView = {
        origin = { x = 0.0, y = -6.0, z = 82.0 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        w = 1920, h = 1080, tanHalfFov = 0.7,
    }
    local flState = {
        isDriving = true,
        speed = 150.0,
        smoothSpeed = 150.0,
        horizon = 150.0,
        playerPos = { x = 0.0, y = 0.0, z = 80.0 },
        forward2D = { x = 0.0, y = 1.0 },
    }
    local midOcc = World.computeRouteOcclusion(tppFlView, longFl, flState, { active = true, reach = 900.0 }, flCfg)
    assert(hullHitCount > 0 and midOcc.intervals and #midOcc.intervals >= 2,
        "flight midpoint car-hull probe must catch narrow hull between 3.5m samples alongside distant building")
    local caughtNear, caughtFar = false, false
    for _, iv in ipairs(midOcc.intervals) do
        if iv[1] <= 9.0 and iv[2] >= 8.5 then caughtNear = true end
        if iv[1] <= 230.0 and iv[2] >= 225.0 then caughtFar = true end
    end
    assert(caughtNear and caughtFar, "expected both car-hull near interval and skyscraper far interval")
    -- Advance car +10m forward along spline and run refreshNearOcclusion: far skyscraper must stay world-locked at s=210..230m.
    Route.updatePlayerProgress(longFl, { x = 0.0, y = 10.0, z = 80.0 })
    flState.playerPos = { x = 0.0, y = 10.0, z = 80.0 }
    tppFlView.origin = { x = 0.0, y = 4.0, z = 82.0 }
    local refOcc = World.refreshNearOcclusion(tppFlView, longFl, flState, flCfg)
    local shiftedFar = false
    for _, iv in ipairs(refOcc.intervals or {}) do
        if iv[1] <= 220.0 and iv[2] >= 215.0 then shiftedFar = true end
    end
    assert(shiftedFar, "refreshNearOcclusion must preserve world-locked far building shadow shifted by -10m in s")
    Route.updatePlayerProgress(longFl, { x = 0.0, y = 0.0, z = 80.0 })
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRayMid

    -- Landing (IsFlying=false) switches cleanly back to ground road GPS.
    flFlying = false
    local landed, landEv, landReb = Route.sync(flCfg, { x = 0.0, y = 20.0, z = 0.0 }, true, longFl, { x = 0.0, y = 1.0 })
    assert(landReb == true and landEv == nil and landed.isFlight == false,
        "landing (IsFlying=false) must switch cleanly back to road GPS")

    _G.FlightGuidance = nil
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay
    print("[PASS] Let There Be Flight 3D aerial route, revision sync, toggle, and landing transition")
end

-- 15. Cross-fade gating, rebuild GC budget, sunken-tunnel continuous chaining, and stationary strayedOff stability.
do
    local function straightRoute(xOff, zOff, step, count, isDriving, isFlight)
        local samples = {}
        local arc = 0.0
        for i = 0, count do
            local x, y, z = xOff, i * step, zOff
            if i > 0 then arc = arc + step end
            samples[#samples + 1] = { x = x, y = y, z = z, arc = arc, s = arc }
        end
        return {
            isDriving = isDriving,
            isFlight = isFlight or false,
            samples = samples,
            maneuvers = {},
            baseTotalDist = arc,
            totalDist = arc,
            playerArc = 0.0,
        }
    end

    -- 15a: Route.shouldCrossFade triggers on visible shifts / new_route / flight change, skips tiny 5cm shifts & off toggle.
    local oldR = straightRoute(0.0, 0.0, 2.0, 60, true, false)
    assert(Route.shouldCrossFade(oldR, straightRoute(3.5, 0.0, 2.0, 60, true, false), nil, 150.0, cfg) == true,
        "3.5m lane shift should cross-fade")
    assert(Route.shouldCrossFade(oldR, straightRoute(0.05, 0.0, 2.0, 60, true, false), nil, 150.0, cfg) == false,
        "imperceptible 5cm rebuild should skip cross-fade")
    assert(Route.shouldCrossFade(oldR, straightRoute(0.05, 0.0, 2.0, 60, true, false), "new_route", 150.0, cfg) == true,
        "new_route should always cross-fade")
    assert(Route.shouldCrossFade(oldR, straightRoute(0.0, 0.0, 2.0, 60, true, true), nil, 150.0, cfg) == true,
        "ground <-> flight transition should cross-fade")
    assert(Route.shouldCrossFade(oldR, straightRoute(10.0, 0.0, 2.0, 60, true, false), nil, 150.0, { recalcCrossFade = false }) == false,
        "recalcCrossFade=false must disable cross-fade")

    -- 15b: Sunken tunnel dropping -8.0m below sparse GPS chord (rawZ=0.0) with overhead street deck at z=0.0
    --      must stay chained to the tunnel floor through both buildSpline and refreshUnsnapped.
    local origRay = mockSpatialQueries.SyncRaycastByCollisionGroup
    local function tunnelFloorZ(y)
        if y <= 20.0 then return 0.0 end
        if y >= 100.0 then return -8.0 end
        return -8.0 * ((y - 20.0) / 80.0)
    end
    local streamHoleY = nil
    local seamCrackY = nil
    local tunRayCount = 0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            tunRayCount = tunRayCount + 1
            if streamHoleY and from.y >= streamHoleY and from.y <= streamHoleY + 5.0 then
                -- Unstreamed tunnel floor gap, while overhead street at z=0.0 still exists.
                if from.z >= 0.0 and to.z <= 0.0 then
                    return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                end
                return false, nil
            end
            if seamCrackY and from.y >= seamCrackY and from.y <= seamCrackY + 1.0 then
                return false, nil
            end
            local fz = tunnelFloorZ(from.y)
            -- Overhead street deck at z=0.0 once tunnel is subterranean (y >= 50m).
            if from.y >= 50.0 and from.z >= 0.0 and to.z <= 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z >= fz and to.z <= fz then
                return true, { position = { x = from.x, y = from.y, z = fz }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 260.0, z = 0.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 260.0, z = 0.0 }, -- decimated chord stays at z=0.0 right on top of overhead street
    }
    local tunRoute = Route.sync(cfg, { x = 0.0, y = 1.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(tunRoute and #tunRoute.samples > 160, "tunnel route build failed")
    for _, s in ipairs(tunRoute.samples) do
        if s.y >= 100.0 and s.y <= 155.0 then
            assert(s.z < -7.4, string.format("sunken tunnel sample snapped up to overhead street at y=%.1f: z=%.2f (expected -8.0)", s.y, s.z))
        elseif s.y >= 166.0 and s.y <= 172.0 then
            -- Unsnapped tail immediately past initialSnapMax must project from frontier (-8.0) with no vertical cliff to rawZ=0.0.
            assert(s.unsnapped == true and math.abs(s.rawZ) < 0.05 and s.z < -7.2,
                string.format("unsnapped tunnel tail dropped to rawZ cliff at y=%.1f: z=%.2f rawZ=%.2f", s.y, s.z, s.rawZ or 0.0))
        end
    end
    -- Advance into tunnel so samples at y=166..195m enter refreshUnsnapped; put an unstreamed hole at y=170..175m.
    streamHoleY = 170.0
    Route.updatePlayerProgress(tunRoute, { x = 0.0, y = 100.0, z = -8.0 })
    Route.refreshUnsnapped(tunRoute, true)
    -- Subsequent ticks while hole is in 16m backoff must NOT walk past the gap or burn rays with anchorZ=nil.
    local raysBeforeBackoff = tunRayCount
    for step = 1, 5 do
        Route.updatePlayerProgress(tunRoute, { x = 0.0, y = 100.0 + step * 2.0, z = -8.0 })
        Route.refreshUnsnapped(tunRoute, true)
    end
    assert(tunRayCount == raysBeforeBackoff,
        string.format("refreshUnsnapped must fire 0 rays while unstreamed driving gap is in backoff, fired %d", tunRayCount - raysBeforeBackoff))
    for _, s in ipairs(tunRoute.samples) do
        if s.y >= 160.0 and s.y <= 195.0 and s.rawSnappedZ then
            assert(s.z < -7.4, string.format("refreshUnsnapped jumped over unstreamed gap onto overhead street at y=%.1f: z=%.2f", s.y, s.z))
        end
    end
    -- Stream floor back in with a 1-sample road seam crack at y=178..179m and advance past backoff.
    streamHoleY = nil
    seamCrackY = 178.0
    Route.updatePlayerProgress(tunRoute, { x = 0.0, y = 120.0, z = -8.0 })
    Route.refreshUnsnapped(tunRoute, true)
    Route.refreshUnsnapped(tunRoute, true)
    local deepSnapped = 0
    for _, s in ipairs(tunRoute.samples) do
        if s.y >= 170.0 and s.y <= 185.0 then
            assert(s.rawSnappedZ ~= nil, string.format("tunnel sample at y=%.1f left unsnapped after seam crack", s.y))
            assert(s.z < -7.4, string.format("resumed tunnel sample snapped to overhead street at y=%.1f: z=%.2f", s.y, s.z))
            deepSnapped = deepSnapped + 1
        end
    end
    assert(deepSnapped >= 10, "refreshUnsnapped should resume snapping and bridge 1-sample seam crack on tunnel floor")
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay

    -- 15c: Parked >18m laterally off the highway GPS (entry ramp) must NOT loop strayedOff rebuilds every tick.
    mockQuestMappin.pos = { x = 0.0, y = 180.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 60, 120, 180 })
    local rampCarPos = { x = 22.0, y = 10.0, z = 0.0 }
    local rampR1, _, rampReb1 = Route.sync(cfg, rampCarPos, true, nil, { x = 0.0, y = 1.0 })
    assert(rampReb1 == true and rampR1 ~= nil, "initial ramp build should succeed")
    -- Stay parked at exact same spot: subsequent ticks must NOT rebuild.
    local rampR2, _, rampReb2 = Route.sync(cfg, rampCarPos, true, rampR1, { x = 0.0, y = 1.0 })
    assert(rampReb2 == false and rampR2 == rampR1, "parked car 22m off highway must not enter strayedOff rebuild storm")
    -- Moving >= 12m while still off-route allows a rebuild again.
    local rampR3, _, rampReb3 = Route.sync(cfg, { x = 22.0, y = 25.0, z = 0.0 }, true, rampR1, { x = 0.0, y = 1.0 })
    assert(rampReb3 == true and rampR3 ~= rampR1, "driving >= 12m while still strayed off should allow refresh")

    -- 15d: Rebuild GC check: a 550+ sample flight spline rebuild must allocate < 450 KB (SoA Chaikin + binary-search sampleCoordsAtS).
    local gcFlPts = {}
    for i = 0, 180 do
        gcFlPts[#gcFlPts + 1] = { x = math.sin(i * 0.08) * 18.0, y = i * 10.0, z = 60.0 + math.cos(i * 0.05) * 8.0 }
    end
    local gcRev = 1
    _G.FlightGuidance = {
        IsFlying = function() return true end,
        HasRoute = function() return true end,
        GetRouteRevision = function() return gcRev end,
        GetRoute = function() return gcFlPts end,
    }
    -- Warm up SoA scratch buffers once, then measure a second rebuild cleanly.
    local gcWarm = Route.sync(cfg, { x = 0.0, y = 0.0, z = 68.0 }, true, nil, { x = 0.0, y = 1.0 })
    gcRev = 2
    collectgarbage("collect")
    collectgarbage("stop")
    local memBefore = collectgarbage("count")
    local gcRebuilt, _, didGcReb = Route.sync(cfg, { x = 0.0, y = 0.0, z = 68.0 }, true, gcWarm, { x = 0.0, y = 1.0 })
    local memDeltaKb = collectgarbage("count") - memBefore
    collectgarbage("restart")
    _G.FlightGuidance = nil
    assert(didGcReb and gcRebuilt and #gcRebuilt.samples > 500, "GC test flight rebuild must produce >500 samples")
    assert(memDeltaKb < 450.0, string.format("550-sample flight rebuild GC must stay < 450 KB, got %.1f KB", memDeltaKb))

    -- 15e: Driving curb arrival (road GPS drops out 30m from pin) stops cleanly instead of cutting across the sidewalk;
    --      genuine Badlands off-road driving (>= 65m) and walking across the lot still work.
    mockMMCC.questPoints = {}
    mockQuestMappin.pos = { x = 0.0, y = 30.0, z = 0.0 }
    local curbStop = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(curbStop == nil, "driving with no GPS path 30m from curb pin must stop cleanly instead of cutting sidewalk")
    local walkLot = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, false, nil, { x = 0.0, y = 1.0 })
    assert(walkLot and walkLot.isOffRoad == true, "walking across a 30m open lot should still get off-road bearing")
    mockQuestMappin.pos = { x = 0.0, y = 120.0, z = 0.0 }
    local badlands = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(badlands and badlands.isOffRoad == true, "driving >= 65m off-road with no GPS path should engage off-road bearing")
    local badlandsClose = Route.sync(cfg, { x = 0.0, y = 95.0, z = 0.0 }, true, badlands, { x = 0.0, y = 1.0 })
    assert(badlandsClose and badlandsClose.isOffRoad == true, "already-off-road driving should stay active while approaching pin")

    -- 15f: Driving last hop cutting through a 3m kiosk wall toward a floating (+2.5m) quest pin
    --      must truncate cleanly before the wall instead of stabbing through it and lifting into the air.
    local origRay15f = mockSpatialQueries.SyncRaycastByCollisionGroup
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            -- 3.5m tall yellow kiosk wall across y=14..19m (hits roof above from.z -> startedInside -> blocked=true).
            if from.y >= 14.0 and from.y <= 19.0 then
                return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z >= 0.0 and to.z <= 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 36.0, z = 2.5 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 36.0, z = 2.5 }, -- floating quest door behind kiosk wall
    }
    local kioskRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(kioskRoute and #kioskRoute.samples >= 5, "kiosk approach route should keep street segment before wall")
    local lastK = kioskRoute.samples[#kioskRoute.samples]
    assert(lastK.y < 14.5, string.format("driving last hop must stop before 3m kiosk wall (y<14.5), ended at y=%.1f", lastK.y))
    for _, s in ipairs(kioskRoute.samples) do
        assert(s.z < 0.35, string.format("driving last hop must not lift into air at y=%.1f: z=%.2f", s.y, s.z))
    end
    -- Open destination with floating pin (+2.5m) blocked only on final 2 samples stays flat on ground.
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            if from.y >= 34.0 then
                return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z >= 0.0 and to.z <= 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    local floatPinRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(floatPinRoute and #floatPinRoute.samples > 25, "open parking-lot route should reach door")
    for _, s in ipairs(floatPinRoute.samples) do
        assert(s.z < 0.35, string.format("floating quest pin must not lift tail into air at y=%.1f: z=%.2f", s.y, s.z))
    end
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay15f

    print(string.format("[PASS] Cross-fade gating, -8m sunken tunnel chaining, ramp/curb/kiosk guards, and rebuild GC=%.1f KB", memDeltaKb))
end

-- 16. Swimming Z-snapping (surface, shore transition, diving, depth tracking) and Patch 2.0-2.3 mappin variants.
do
    local cfg = Config.deepCopy(Config.DEFAULTS)
    local origRay16 = mockSpatialQueries.SyncRaycastByCollisionGroup

    -- 16a: Surface swimming across deep water (seabed=-10m for y<35) toward a dry beach (z=+1.0m for y>=35).
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            local surfZ = (from.y >= 35.0) and 1.0 or -10.0
            if from.z >= surfZ and to.z <= surfZ then
                return true, { position = { x = from.x, y = from.y, z = surfZ }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockMMCC.questPoints = {}
    mockQuestMappin.pos = { x = 0.0, y = 55.0, z = 1.0 }
    local swimSurf, evSurf, rebSurf = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, false, nil, { x = 0.0, y = 1.0 }, "surface")
    assert(rebSurf and swimSurf and swimSurf.snapMode == "swim" and swimSurf.swimMode == "surface",
        "surface swimming off-road route must build in swim snapMode")
    local openWaterSamples, shoreSamples = 0, 0
    for _, s in ipairs(swimSurf.samples) do
        if s.y >= 5.0 and s.y <= 30.0 then
            assert(math.abs(s.z - (-0.20)) < 0.35, string.format("open-water surface node at y=%.1f must stay near swim Z=-0.20, got %.2f", s.y, s.z))
            openWaterSamples = openWaterSamples + 1
        elseif s.y >= 40.0 and s.y <= 52.0 then
            assert(s.z > 0.70 and s.z < 1.30, string.format("shore node at y=%.1f must climb onto beach z=1.0, got %.2f", s.y, s.z))
            shoreSamples = shoreSamples + 1
        end
    end
    assert(openWaterSamples >= 20 and shoreSamples >= 10, "surface swim route must cover both water and shore")

    -- 16b: Diving underwater (player z=-9.5m just above seabed=-10.0m, rising toward underwater doorway z=-3.0m)
    --      must NOT snap down onto the seabed, and must stay >= seabed + 0.25m.
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" and from.z >= -10.0 and to.z <= -10.0 then
            return true, { position = { x = from.x, y = from.y, z = -10.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 30.0, z = -3.0 }
    local diveRoute, _, diveReb = Route.sync(cfg, { x = 0.0, y = 0.0, z = -9.5 }, false, nil, { x = 0.0, y = 1.0 }, "diving")
    assert(diveReb and diveRoute and diveRoute.snapMode == "swim" and diveRoute.swimMode == "diving",
        "diving route must build in swim/diving mode")
    for _, s in ipairs(diveRoute.samples) do
        assert(s.z >= -9.80, string.format("diving sample at y=%.1f must stay above seabed -10.0, got %.2f", s.y, s.z))
    end
    local midDive = diveRoute.samples[math.floor(#diveRoute.samples * 0.5)]
    assert(midDive.z > -7.2 and midDive.z < -5.2, string.format("mid-dive sample must smoothly rise toward target, got %.2f", midDive.z))

    -- 16c: Diving inside a flooded interior / under a bridge (Static roof blocking +6.5m/+12m corridor
    --      and low ceiling 1.1m above V) must still build and must NOT lift samples onto the ceiling.
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            -- Low roof/ceiling slab at z=-3.9..-3.7m and bridge deck at z=+2.0..+8.0m.
            if from.z >= -3.7 and to.z <= -3.7 then
                return true, { position = { x = from.x, y = from.y, z = -3.7 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z >= -3.9 and from.z <= -3.7 then
                return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z > 0.0 then
                return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockMMCC.questPoints = {}
    mockQuestMappin.pos = { x = 0.0, y = 28.0, z = -5.0 }
    local floodRoute, _, floodReb = Route.sync(cfg, { x = 0.0, y = 0.0, z = -5.0 }, false, nil, { x = 0.0, y = 1.0 }, "diving")
    assert(floodReb and floodRoute and floodRoute.snapMode == "swim",
        "diving inside a flooded interior / under a bridge must still build off-road swim route")
    for _, s in ipairs(floodRoute.samples) do
        assert(s.z < -4.5, string.format("diving sample at y=%.1f must not lift onto overhead roof -3.7, got %.2f", s.y, s.z))
    end

    -- 16d: Vertical depth shift > 1.2m while diving triggers a silent rebuild (no recalc chime/pulse).
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" and from.z >= -10.0 and to.z <= -10.0 then
            return true, { position = { x = from.x, y = from.y, z = -10.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 30.0, z = -3.0 }
    local diveShift, evDepth, rebDepth = Route.sync(cfg, { x = 0.0, y = 2.0, z = -7.8 }, false, diveRoute, { x = 0.0, y = 1.0 }, "diving")
    assert(rebDepth == true and evDepth == nil and diveShift ~= diveRoute,
        "diving depth shift >1.2m must rebuild silently without recalc event")

    -- 16e: Exiting water (swimMode=nil) silently switches back to ground snapMode.
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay16
    mockQuestMappin.pos = { x = 0.0, y = 40.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 20, 40 })
    local landRoute, evLand, rebLand = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, false, diveShift, { x = 0.0, y = 1.0 }, nil)
    assert(rebLand == true and evLand == nil and landRoute.snapMode == "ground" and landRoute.swimMode == nil,
        "exiting water must silently rebuild into ground snapMode")

    -- 16e: Patch 2.0-2.3 / Phantom Liberty mappin variant categorization.
    local origVariant = mockQuestMappin.GetVariant
    local variantExpect = {
        { variant = "Zzz18_RacingVariant", expected = "race" },
        { variant = "Zzz12_WorldEncounterVariant", expected = "gig" },
        { variant = "Zzz19_DelamainTaxiVariant", expected = "service" },
        { variant = "Zzz20_DelamainTaxiDestinationVariant", expected = "service" },
        { variant = "Zzz03_MotorcycleVariant", expected = "service" },
        { variant = "Zzz07_PlayerStashVariant", expected = "service" },
        { variant = "Zzz08_WardrobeVariant", expected = "service" },
        { variant = "Zzz13_DogtownGateVariant", expected = "service" },
        { variant = "Zzz22_CityTourLandmark", expected = "service" },
    }
    for _, vc in ipairs(variantExpect) do
        mockQuestMappin.GetVariant = function() return vc.variant end
        local rawV = Route.readRaw(cfg)
        assert(rawV and rawV.state == vc.expected,
            string.format("variant %s expected category '%s', got '%s'", vc.variant, vc.expected, tostring(rawV and rawV.state)))
    end
    mockQuestMappin.GetVariant = origVariant

    print("[PASS] Swimming snapMode (surface, shore climb, diving, silent depth shift, water exit) and 2.x mappin variants")
end

-- 17. Multi-flight stair anchor chaining and walking interior stair-gap bridging.
do
    local origRay17 = mockSpatialQueries.SyncRaycastByCollisionGroup

    -- 17a: Multi-flight stairs with flat mid-landing where linear GPS rawZ drifts +2.1m above the landing.
    --      Walking must keep chaining smoothly along the landing and upper steps without floating into mid-air
    --      or plunging back down in a V-dip.
    local function stairSurfaceZ(y)
        if y <= 8.0 then
            return math.max(0.0, (y / 8.0) * 3.0)
        elseif y <= 15.0 then
            return 3.0 -- flat mid-landing
        elseif y <= 22.0 then
            return 3.0 + ((y - 15.0) / 7.0) * 4.5 -- upper flight: 3.0 -> 7.5m
        else
            return 7.5
        end
    end
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            local surfZ = stairSurfaceZ(from.y)
            if from.z >= surfZ and to.z <= surfZ then
                return true, { position = { x = from.x, y = from.y, z = surfZ }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 30.0, z = 7.5 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 22.0, z = 7.5 }, -- coarse linear chord sits at rawZ=5.11m over y=15m landing (z=3.0m -> +2.11m drift!)
        { x = 0.0, y = 30.0, z = 7.5 },
    }
    local stairRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, false, nil, { x = 0.0, y = 1.0 })
    assert(stairRoute and #stairRoute.samples > 40, "multi-flight stair route failed to build")
    local maxStairErr = 0.0
    for _, s in ipairs(stairRoute.samples) do
        local expectZ = stairSurfaceZ(s.y)
        local err = math.abs(s.z - expectZ)
        if err > maxStairErr then maxStairErr = err end
        assert(s.rawSnappedZ ~= nil, string.format("stair sample at y=%.2f should stay snapped (not float to rawZ)", s.y))
        assert(err < 0.35, string.format("stair sample at y=%.2f floated/dipped: z=%.2f vs stair=%.2f (rawZ=%.2f)", s.y, s.z, expectZ, s.rawZ or -99))
    end

    -- 17b: Walking 5-sample interior stair/handrail clip (blocked=true while rawZ sits +2.0m above stairs)
    --      must bridge smoothly along the walkable stair slope instead of jumping up to rawZ.
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            if from.y >= 4.0 and from.y <= 6.1 then
                -- Simulate railing/open-riser miss: starts inside solid railing -> blocked=true, didHit=false.
                return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            local surfZ = math.min(4.0, math.max(0.0, (from.y / 10.0) * 4.0))
            if from.z >= surfZ and to.z <= surfZ then
                return true, { position = { x = from.x, y = from.y, z = surfZ }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 16.0, z = 4.0 }
    mockMMCC.questPoints = {
        { x = 0.0, y = 0.0, z = 0.0 },
        { x = 0.0, y = 5.0, z = 4.0 }, -- elevated rawZ=+2.0m right over the blocked 5-sample gap
        { x = 0.0, y = 10.0, z = 4.0 },
        { x = 0.0, y = 16.0, z = 4.0 },
    }
    local gapRoute = Route.sync(cfg, { x = 0.0, y = 0.0, z = 0.0 }, false, nil, { x = 0.0, y = 1.0 })
    assert(gapRoute and #gapRoute.samples > 20, "walking stair gap route failed to build")
    local gapSamplesChecked = 0
    for _, s in ipairs(gapRoute.samples) do
        if s.y >= 4.0 and s.y <= 6.1 then
            local expectZ = (s.y / 10.0) * 4.0
            assert(math.abs(s.z - expectZ) < 0.30,
                string.format("walking 5-sample stair gap at y=%.2f must bridge slope %.2f, got %.2f", s.y, expectZ, s.z))
            gapSamplesChecked = gapSamplesChecked + 1
        end
    end
    assert(gapSamplesChecked >= 4, "expected >= 4 samples inside stair gap, got " .. tostring(gapSamplesChecked))

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay17
    print(string.format("[PASS] Multi-flight stairs (maxErr=%.2fm) and 5-sample stair gap bridge", maxStairErr))
end

-- 18. Walking pulse occlusion bounds hidden-at-rest scans to live wave front + applies far stride (>24m/55m).
do
    local origRay18 = mockSpatialQueries.SyncRaycastByCollisionGroup
    local staticRays18 = 0
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then staticRays18 = staticRays18 + 1 end
        return false, nil
    end
    local longSamples = {}
    for i = 1, 312 do
        local sDist = (i - 1) * 0.45
        longSamples[i] = { x = 0.0, y = 2.0 + sDist, z = 0.0, s = sDist, arc = sDist }
    end
    local longRoute = { samples = longSamples, playerArc = 0.0 }
    local view18 = World.captureView()
    view18.pos = { x = 0.0, y = 0.0, z = 1.6 }
    local occCfg18 = Config.deepCopy(cfg)
    occCfg18.occlusionMode = "full"
    occCfg18.walking.separateLayerLuminosity = false
    occCfg18.walking.steadyLuminosity = 0.0
    occCfg18.walking.coreWidth = 0.8
    occCfg18.walking.farFade = 120.0
    occCfg18.walking.coreFarFade = 120.0
    occCfg18.walking.shellFarFade = 120.0
    occCfg18.walking.pulseReach = 72.0
    local st18 = { isDriving = false, horizon = 120.0, playerPos = { x = 0.0, y = 0.0, z = 0.0 } }

    -- Mid-travel wave (front at 21.3m, lookahead ~31m): stays tightly bounded.
    staticRays18 = 0
    local midWavePulse = {
        active = true,
        reach = 72.0,
        waves = { { elapsed = 0.8, speed = 26.0, reach = 72.0, startS = 0.5, route = longRoute, startArc = 0.5, reachArc = 72.0 } },
    }
    World.computeRouteOcclusion(view18, longRoute, st18, midWavePulse, occCfg18)
    local midRays = staticRays18
    assert(midRays > 15 and midRays <= 42, "mid-travel walking pulse should probe <= 42 static rays, got " .. tostring(midRays))

    -- Peak-reach wave (capped at 72+5=77m instead of 150m, with stride 4 > 24m and stride 8 > 55m).
    staticRays18 = 0
    local peakWavePulse = {
        active = true,
        reach = 72.0,
        waves = { { elapsed = 3.0, speed = 26.0, reach = 72.0, startS = 0.5, route = longRoute, startArc = 0.5, reachArc = 72.0 } },
    }
    World.computeRouteOcclusion(view18, longRoute, st18, peakWavePulse, occCfg18)
    local peakRays = staticRays18
    assert(peakRays > midRays and peakRays <= 62, "peak-reach walking pulse should probe <= 62 static rays (was ~167), got " .. tostring(peakRays))

    -- Steady walking beam visible across full 140m still benefits from distance-adaptive far stride (4/8).
    occCfg18.walking.steadyLuminosity = 1.0
    staticRays18 = 0
    World.computeRouteOcclusion(view18, longRoute, st18, { active = false, waves = {} }, occCfg18)
    local steadyRays = staticRays18
    assert(steadyRays > peakRays and steadyRays <= 82, "steady 140m walking occlusion with far stride should probe <= 82 static rays, got " .. tostring(steadyRays))

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay18
    print(string.format("[PASS] Walking pulse occlusion bounds and far stride (%d/%d/%d static rays)",
        midRays, peakRays, steadyRays))
end

-- 19. Street Race Track Mode: bundled 4 splines, silent rolling window, finish detection,
--     Badlands off-road guard, and The Big Race Sampson quest detour yield/resume.
do
    local Races = require("races")
    assert(#Races.TRACKS == 4, "expected 4 bundled street race tracks, got " .. tostring(#Races.TRACKS))
    for _, tr in ipairs(Races.TRACKS) do
        assert(tr.count >= 200 and tr.totalLen > 5000.0,
            "race track " .. tostring(tr.id) .. " must have >=200 pts and >5km length")
        assert(tr.startPos and tr.finishPos, "race track missing startPos/finishPos")
    end
    assert(Config.DEFAULTS.markerColors.race ~= nil, "Config.DEFAULTS.markerColors.race must exist")

    local raceCfg = Config.deepCopy(Config.DEFAULTS)
    raceCfg.raceMode = "track"
    raceCfg.prioritizePoi = true
    raceCfg.offRoadFallback = true

    -- Save/restore mock mappins and raycaster.
    local origRay19 = mockSpatialQueries.SyncRaycastByCollisionGroup
    local origGetPOI = mockMMCC.GetPOIMappin
    local origGetQuest = mockMMCC.GetQuestMappin
    local origPoiPts = mockMMCC.poiPoints
    local origQuestPts = mockMMCC.questPoints
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(self, from, to, group)
        return true, { position = { x = from.x, y = from.y, z = from.z - 1.05 }, normal = { x = 0, y = 0, z = 1 } }
    end

    -- 19a: City Center grid with an unrelated CustomPosition POI pin active -> race track takes precedence.
    local fakePoi = {
        pos = { x = 500.0, y = 500.0, z = 10.0 },
        GetVariant = function() return "CustomPositionVariant" end,
        GetWorldPosition = function(self) return self.pos end,
    }
    mockMMCC.GetPOIMappin = function() return fakePoi end
    mockMMCC.GetQuestMappin = function() return nil end
    mockMMCC.poiPoints = makeLine(500.0, { 0, 100, 300, 500 })
    mockMMCC.questPoints = nil

    Races.reset()
    local raceCtx = { active = true, dt = 0.15, maxCheckpoints = 30 }
    local gridPos = { x = -729.8, y = -511.3, z = 9.1 }
    local gridFwd = { x = 0.59, y = 0.81 }
    local r0, ev0, reb0 = Route.sync(raceCfg, gridPos, true, nil, gridFwd, nil, raceCtx)
    assert(r0 and reb0 == true and ev0 == "new_route", "initial race track build must emit new_route")
    assert(r0.isRaceTrack == true and r0.raceTrackId == "city_center" and r0.state == "race",
        "must lock onto City Center with state='race'")
    assert(r0.endIsPortal == false and r0.reachedDest == false and r0.totalDist > 5000.0,
        string.format("initial City Center route must report >5km to finish, got %.0fm (portal=%s)",
            r0.totalDist or -1, tostring(r0.endIsPortal)))

    -- Steady ticks on the same rolling window stay cached (no rebuild).
    local r1, ev1, reb1 = Route.sync(raceCfg, { x = -708.6, y = -478.2, z = 8.0 }, true, r0, gridFwd, nil, raceCtx)
    assert(r1 == r0 and reb1 == false and ev1 == nil, "normal progress on race spline must stay cached")

    -- 19b: Advancing far enough to extend the rolling window rebuilds silently (ev == nil, not new_route/recalc).
    local cc = Races.TRACKS[1]
    local midIdx = 45
    local mj = (midIdx - 1) * 3
    local midPos = { x = cc.pts[mj + 1], y = cc.pts[mj + 2], z = cc.pts[mj + 3] }
    local rCur = r1
    local sawSilentExtend = false
    for idx = 6, midIdx, 4 do
        local j = (idx - 1) * 3
        local p = { x = cc.pts[j + 1], y = cc.pts[j + 2], z = cc.pts[j + 3] }
        local rn, evn, rebn = Route.sync(raceCfg, p, true, rCur, nil, nil, raceCtx)
        assert(rn and rn.raceTrackId == "city_center", "must stay locked on city_center while advancing")
        if rebn then
            assert(evn == nil, "rolling window extension must be silent (ev==nil), got " .. tostring(evn))
            sawSilentExtend = true
        end
        rCur = rn
    end
    assert(sawSilentExtend, "advancing past initial buildWindow must trigger a silent rolling-window extension")

    -- 19c: Approaching City Center finish line sets reachedDest = true with finishPos destination.
    local finIdx = cc.count - 5
    for idx = midIdx + 5, finIdx, 10 do
        local j = (idx - 1) * 3
        local p = { x = cc.pts[j + 1], y = cc.pts[j + 2], z = cc.pts[j + 3] }
        rCur = Route.sync(raceCfg, p, true, rCur, nil, nil, raceCtx)
    end
    local fj = (finIdx - 1) * 3
    local nearFin = { x = cc.pts[fj + 1], y = cc.pts[fj + 2], z = cc.pts[fj + 3] }
    local rFin = Route.sync(raceCfg, nearFin, true, rCur, nil, nil, raceCtx)
    assert(rFin and rFin.reachedDest == true and rFin.endIsPortal == false and rFin.totalDist < 400.0,
        string.format("approaching race finish must mark reachedDest=true (dist=%.0fm)", rFin and rFin.totalDist or -1))

    -- 19d: Badlands dirt course stays on race spline (never drops to off-road straight line).
    Races.reset()
    local bl = Races.TRACKS[2]
    local blStart = { x = bl.pts[1], y = bl.pts[2], z = bl.pts[3] }
    local rBl = Route.sync(raceCfg, blStart, true, nil, nil, nil, { active = true, dt = 0.15, maxCheckpoints = 35 })
    assert(rBl and rBl.isRaceTrack == true and rBl.raceTrackId == "badlands" and rBl.isOffRoad == false,
        "Badlands race must follow the spline and never fall back to off-road straight line")

    -- 19e: The Big Race Sampson quest detour: peeling >65m off spline with active QuestMappin yields to QuestMappin
    --      (ignoring stale CustomPosition POI even when prioritizePoi=true) and resumes within <=45m.
    Races.reset()
    local br = Races.TRACKS[4]
    local brStart = { x = br.pts[1], y = br.pts[2], z = br.pts[3] }
    local sampsonQuest = {
        pos = { x = brStart.x + 260.0, y = brStart.y + 40.0, z = brStart.z },
        GetVariant = function() return "DefaultQuestVariant" end,
        GetWorldPosition = function(self) return self.pos end,
    }
    mockMMCC.GetQuestMappin = function() return sampsonQuest end
    mockMMCC.questPoints = {
        { x = brStart.x + 90.0, y = brStart.y, z = brStart.z },
        { x = brStart.x + 170.0, y = brStart.y + 20.0, z = brStart.z },
        { x = brStart.x + 260.0, y = brStart.y + 40.0, z = brStart.z },
    }

    local brCtx = { active = true, dt = 0.15, maxCheckpoints = 33 }
    local rBr = Route.sync(raceCfg, brStart, true, nil, nil, nil, brCtx)
    assert(rBr and rBr.isRaceTrack == true and rBr.raceTrackId == "big_race",
        "must acquire big_race at start line")

    local offPos = { x = brStart.x + 90.0, y = brStart.y, z = brStart.z }
    local rDetour, evDetour = Route.sync(raceCfg, offPos, true, rBr, nil, nil, brCtx)
    assert(Races.isYieldedToQuest() == true, "peeling >65m off spline with QuestMappin must yield to quest")
    assert(rDetour and rDetour.isRaceTrack ~= true and rDetour.kind == "quest" and evDetour == "new_route",
        "Sampson detour must switch cleanly to QuestMappin (not stale POI)")

    local rResume, evResume = Route.sync(raceCfg, { x = brStart.x + 15.0, y = brStart.y, z = brStart.z }, true, rDetour, nil, nil, brCtx)
    assert(Races.isYieldedToQuest() == false and rResume and rResume.isRaceTrack == true and rResume.raceTrackId == "big_race" and evResume == "new_route",
        "returning within <=45m of spline must resume the race track")

    -- 19f: Codeware WorldStateSystem vanilla race chevron hide/restore (and safe no-op when absent).
    local expectedCounts = { city_center = 1148, badlands = 1663, santo_domingo = 1249, big_race = 1679 }
    for _, tr in ipairs(Races.TRACKS) do
        local ch = tr.chevrons
        assert(ch and ch.pre and ch.suf and ch.minIdx and ch.maxIdx, "missing chevron metadata for " .. tr.id)
        local n = (ch.maxIdx - ch.minIdx + 1) + (ch.hasBase and 1 or 0)
        assert(n == expectedCounts[tr.id],
            string.format("chevron count mismatch for %s: expected %d, got %d", tr.id, expectedCounts[tr.id], n))
    end
    -- Graceful no-op without Codeware WorldStateSystem.
    assert(Races.syncVanillaChevrons(true) == false and Races.getHiddenChevronTrackId() == nil,
        "syncVanillaChevrons must degrade safely without Codeware")

    -- Mock Codeware WorldStateSystem + CreateNodeRef and verify idempotent hide + exact restore on reset.
    local origCreateNodeRef = CreateNodeRef
    local origGetWSS = Game.GetWorldStateSystem
    local toggledNodes = {}
    local hideCalls, showCalls = 0, 0
    CreateNodeRef = function(s) return s end
    local mockWSS = {
        IsReady = function() return true end,
        ToggleNode = function(_, nodeRef, visible)
            toggledNodes[nodeRef] = visible
            if visible then showCalls = showCalls + 1 else hideCalls = hideCalls + 1 end
        end,
    }
    Game.GetWorldStateSystem = function() return mockWSS end

    Races.reset()
    local rCc = Route.sync(raceCfg, gridPos, true, nil, gridFwd, nil, raceCtx)
    assert(rCc and rCc.raceTrackId == "city_center", "must acquire city_center for chevron toggle test")
    assert(Races.syncVanillaChevrons(true) == true and Races.getHiddenChevronTrackId() == "city_center",
        "syncVanillaChevrons(true) must hide active City Center chevrons")
    assert(hideCalls == 1148 and showCalls == 0,
        string.format("expected 1148 hide calls for City Center, got hide=%d show=%d", hideCalls, showCalls))
    -- Repeated tick while already hidden must be a zero-cost no-op.
    assert(Races.syncVanillaChevrons(true) == true and hideCalls == 1148,
        "repeated syncVanillaChevrons(true) must not re-toggle already hidden track")
    -- Resetting race state must restore all 1148 nodes cleanly.
    Races.reset()
    assert(Races.getHiddenChevronTrackId() == nil and showCalls == 1148,
        string.format("Races.reset() must restore all 1148 City Center chevrons, got show=%d", showCalls))
    for ref, vis in pairs(toggledNodes) do
        assert(vis == true, "chevron node left hidden after restore: " .. tostring(ref))
    end
    CreateNodeRef = origCreateNodeRef
    Game.GetWorldStateSystem = origGetWSS

    -- Restore mocks.
    Races.reset()
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay19
    mockMMCC.GetPOIMappin = origGetPOI
    mockMMCC.GetQuestMappin = origGetQuest
    mockMMCC.poiPoints = origPoiPts
    mockMMCC.questPoints = origQuestPts
    print("[PASS] Street Race Track Mode (4 splines, silent rolling window, finish line, Badlands guard, Sampson detour, vanilla chevron toggle)")
end

-- 20. Free occlusion optimizations: QueryFilter combined rays + staticOnly, 1st-person refreshNearOcclusion skip,
--     effectiveNearOffset minCheckS clip, maxFar + 5 cap, steadyScope='turns' bounding, and smooth-fade bisectSteps=1.
do
    local origRay20 = mockSpatialQueries.SyncRaycastByCollisionGroup
    local origQF = QueryFilter
    local origSyncQF = mockSpatialQueries.SyncRaycastByQueryFilter

    local drvSamples = {}
    for i = 0, 200 do
        local y = -6.0 + i * 1.15
        drvSamples[#drvSamples + 1] = { x = 0.0, y = y, z = 0.0, s = y, arc = y }
    end
    local drvRoute = { samples = drvSamples, playerArc = 0.0, lastPlayerIdx = 6 }

    local tppView = {
        origin = { x = 0.0, y = -5.5, z = 2.2 },
        forward = { x = 0.0, y = 0.96, z = -0.28 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.28, z = 0.96 },
        tanHalfFov = 0.577, aspect = 16 / 9, w = 1920, h = 1080,
    }
    local fppView = {
        origin = { x = 0.0, y = 0.0, z = 1.3 },
        forward = { x = 0.0, y = 0.98, z = -0.20 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.20, z = 0.98 },
        tanHalfFov = 0.577, aspect = 16 / 9, w = 1920, h = 1080,
    }

    local occCfg = Config.deepCopy(cfg)
    occCfg.occlusionMode = "ghost"
    occCfg.occlusionTargets = "all"
    occCfg.occlusionFade = 1.00
    occCfg.driving.coreLuminosity = 0.8
    occCfg.driving.nearOffset = 8.0
    occCfg.driving.nearOffsetSpeedMult = 0.45
    occCfg.driving.coreFarFade = 135.0
    occCfg.driving.shellFarFade = 105.0
    occCfg.driving.ribbonFarFade = 85.0

    -- Install mock QueryFilter matching real CET mask2 values (Static=4, Dynamic=8, Vehicle=16, Destructible=64, Terrain=128).
    QueryFilter = {
        ZERO = function() return { mask1 = 0, mask2 = 0 } end,
        AddGroup = function(g)
            local m2 = (g == "Static" and 4) or (g == "Dynamic" and 8) or (g == "Vehicle" and 16)
                or (g == "Destructible" and 64) or (g == "Terrain" and 128) or 0
            return { mask1 = 0, mask2 = m2 }
        end,
    }
    local qfCounts = { all = 0, statAll = 0, statVeh = 0, ground = 0, statOnly = 0, terrOnly = 0, vehOnly = 0, vd = 0, total = 0, badStaticOnly = 0, badDynamicOnly = 0, maxY = -1e9, minY = 1e9 }
    local function resetQfCounts()
        qfCounts.all, qfCounts.statAll, qfCounts.statVeh, qfCounts.ground, qfCounts.statOnly, qfCounts.terrOnly, qfCounts.vehOnly, qfCounts.vd, qfCounts.total = 0, 0, 0, 0, 0, 0, 0, 0, 0
        qfCounts.badStaticOnly, qfCounts.badDynamicOnly = 0, 0
        qfCounts.maxY, qfCounts.minY = -1e9, 1e9
    end
    local wallAtY = nil
    local staticGroundZ = nil
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter, staticOnly, dynamicOnly)
        qfCounts.total = qfCounts.total + 1
        local m2 = filter and filter.mask2 or -1
        if m2 == 220 then -- Static(4)+Dynamic(8)+Vehicle(16)+Destructible(64)+Terrain(128)
            qfCounts.all = qfCounts.all + 1
        elseif m2 == 196 then -- Static(4)+Terrain(128)+Destructible(64)
            qfCounts.statAll = qfCounts.statAll + 1
            if staticOnly ~= true then qfCounts.badStaticOnly = qfCounts.badStaticOnly + 1 end
        elseif m2 == 148 then -- Static(4)+Terrain(128)+Vehicle(16)
            qfCounts.statVeh = qfCounts.statVeh + 1
        elseif m2 == 132 then -- Static(4)+Terrain(128)
            qfCounts.ground = qfCounts.ground + 1
            if staticOnly ~= true then qfCounts.badStaticOnly = qfCounts.badStaticOnly + 1 end
        elseif m2 == 4 then -- Static(4) only
            qfCounts.statOnly = qfCounts.statOnly + 1
            if staticOnly ~= true then qfCounts.badStaticOnly = qfCounts.badStaticOnly + 1 end
            if staticGroundZ ~= nil and from.z > staticGroundZ and to.z < staticGroundZ then
                return true, { position = { x = from.x, y = from.y, z = staticGroundZ }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        elseif m2 == 128 then -- Terrain(128) only
            qfCounts.terrOnly = qfCounts.terrOnly + 1
            if staticOnly ~= true then qfCounts.badStaticOnly = qfCounts.badStaticOnly + 1 end
        elseif m2 == 88 then -- Vehicle(16)+Dynamic(8)+Destructible(64)
            qfCounts.vd = qfCounts.vd + 1
            if dynamicOnly ~= true then qfCounts.badDynamicOnly = qfCounts.badDynamicOnly + 1 end
        elseif m2 == 16 then -- Vehicle(16) only
            qfCounts.vehOnly = qfCounts.vehOnly + 1
            if dynamicOnly ~= true then qfCounts.badDynamicOnly = qfCounts.badDynamicOnly + 1 end
        end
        if to.y < qfCounts.minY then qfCounts.minY = to.y end
        if to.y > qfCounts.maxY then qfCounts.maxY = to.y end
        if wallAtY and to.y >= wallAtY then
            return true, nil
        end
        return false, nil
    end

    -- 20a: 3rd-person driving steady beam at highway speed (35 m/s -> effNear = 23.75m, minCheckS = 21.75m, maxCheckS = 140m).
    --      Dynamic occlusion covers the full visible span with 1-ray filterAll (0 extra rays vs static-only past 90m).
    local hwyState = {
        isDriving = true, horizon = 176.0, speed = 35.0, smoothSpeed = 35.0,
        playerPos = { x = 0.0, y = 0.0, z = 0.0 }, forward2D = { x = 0.0, y = 1.0 },
    }
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, hwyState, { active = false, waves = {} }, occCfg)
    assert(qfCounts.all == qfCounts.total and qfCounts.all > 0 and qfCounts.vd == 0 and qfCounts.statAll == 0,
        string.format("3rd-person driving ('all') must cover full visible span with 1-ray filterAll (all=%d statAll=%d vd=%d total=%d)",
            qfCounts.all, qfCounts.statAll, qfCounts.vd, qfCounts.total))
    assert(qfCounts.minY >= 21.0, "highway nearOffset clip must skip samples < 21m, got minY=" .. tostring(qfCounts.minY))
    assert(qfCounts.maxY <= 141.0, "maxFar + 5 cap must stop at <=140m instead of horizon+30 (206m), got maxY=" .. tostring(qfCounts.maxY))
    assert(qfCounts.total <= 44, "driving step=4 from 65m must keep 3PP hwy full pass <=44 rays, got " .. tostring(qfCounts.total))
    local tppHwyFullRays = qfCounts.total

    -- 'vehicles' target mode: 3PP uses 1-ray Static+Terrain+Vehicle (148), 1PP uses Ground(132, staticOnly) + Vehicle(16, dynamicOnly).
    local vehCfg = Config.deepCopy(occCfg)
    vehCfg.occlusionTargets = "vehicles"
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, hwyState, { active = false, waves = {} }, vehCfg)
    assert(qfCounts.statVeh == qfCounts.total and qfCounts.statVeh > 0,
        "3PP occlusionTargets='vehicles' must use 1-ray filterStaticVeh (148)")
    resetQfCounts()
    World.computeRouteOcclusion(fppView, drvRoute, hwyState, { active = false, waves = {} }, vehCfg)
    assert(qfCounts.ground > 0 and qfCounts.vehOnly > 0 and (qfCounts.ground + qfCounts.vehOnly) == qfCounts.total
        and qfCounts.badStaticOnly == 0 and qfCounts.badDynamicOnly == 0,
        "1PP occlusionTargets='vehicles' must use staticOnly filterGround + dynamicOnly filterVehOnly")

    -- LOS uses filterGround (Static+Terrain), while snapGroundPoint queries Static(4) first (1 ray on city roads)
    -- and falls back to Terrain(128) only on open-air Static miss (all staticOnly=true, excluding Destructible).
    resetQfCounts()
    staticGroundZ = 0.0
    World.hasClearLOS({ x = 0.0, y = 0.0, z = 1.0 }, { x = 0.0, y = 10.0, z = 1.0 }, mockSpatialQueries)
    local _, hitStat, _, fromTerrStat = World.snapGroundPoint(0.0, 5.0, 0.0, 0.0, 1.0, 1.2, mockSpatialQueries, 5.0)
    assert(hitStat == true and fromTerrStat == false and qfCounts.ground == 1 and qfCounts.statOnly == 1 and qfCounts.terrOnly == 0 and qfCounts.badStaticOnly == 0,
        string.format("loaded Static road must take 1 Static ray (ground=%d stat=%d terr=%d)", qfCounts.ground, qfCounts.statOnly, qfCounts.terrOnly))
    staticGroundZ = nil
    resetQfCounts()
    World.snapGroundPoint(0.0, 5.0, 0.0, 0.0, 1.0, 1.2, mockSpatialQueries, 5.0)
    assert(qfCounts.statOnly == 1 and qfCounts.terrOnly == 1 and qfCounts.badStaticOnly == 0,
        string.format("open-air Static miss must fall back to Terrain(128) (stat=%d terr=%d)", qfCounts.statOnly, qfCounts.terrOnly))

    -- 'static' target mode must use filterGround (Static+Terrain) with staticOnly=true and skip refreshNearOcclusion.
    local staticCfg = Config.deepCopy(occCfg)
    staticCfg.occlusionTargets = "static"
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, hwyState, { active = false, waves = {} }, staticCfg)
    assert(qfCounts.ground == qfCounts.total and qfCounts.ground > 0 and qfCounts.badStaticOnly == 0,
        "occlusionTargets='static' must use filterGround with staticOnly=true")
    resetQfCounts()
    World.refreshNearOcclusion(tppView, drvRoute, hwyState, staticCfg, { active = false, waves = {} })
    assert(qfCounts.total == 0, "occlusionTargets='static' must skip refreshNearOcclusion")

    -- Legacy config migration: occlusionDynamic=false without occlusionTargets migrates to 'static'.
    assert(Config.DEFAULTS.occlusionTargets == "all" and Config.DEFAULTS.occlusionDynamic == nil,
        "Config.DEFAULTS must replace occlusionDynamic with occlusionTargets='all'")
    local origJson = json
    json = { decode = function() return { occlusionDynamic = false } end }
    local migPath = "test_occ_mig.json"
    local mf = assert(io.open(migPath, "w")); mf:write("{}"); mf:close()
    local migCfg = Config.load(migPath)
    os.remove(migPath)
    json = origJson
    assert(migCfg.occlusionTargets == "static",
        "legacy occlusionDynamic=false must migrate to occlusionTargets='static', got " .. tostring(migCfg.occlusionTargets))

    -- 20g: refreshNearOcclusion closes open intervals cleanly across the ground NEAR_OCC_S (12m) seam with occFarArcPool.
    local cityState = {
        isDriving = true, horizon = 176.0, speed = 5.0, smoothSpeed = 5.0,
        playerPos = { x = 0.0, y = 0.0, z = 0.0 }, forward2D = { x = 0.0, y = 1.0 },
    }
    wallAtY = 10.0
    local seamOccFull = World.computeRouteOcclusion(tppView, drvRoute, cityState, { active = false, waves = {} }, occCfg)
    assert(seamOccFull.intervals and #seamOccFull.intervals == 1, "full pass must produce 1 continuous occluded interval")
    local seamOccNear = World.refreshNearOcclusion(tppView, drvRoute, cityState, occCfg, { active = false, waves = {} })
    assert(seamOccNear.intervals and #seamOccNear.intervals == 1,
        "refreshNearOcclusion must merge cleanly across NEAR_OCC_S=12m without a bright crack, got " .. tostring(seamOccNear.intervals and #seamOccNear.intervals))
    wallAtY = nil

    -- 20b: 1st-person driving uses filterStatic (staticOnly=true) + filterVehDyn (dynamicOnly=true) with step=2 near,
    --      and refreshNearOcclusion fires 0 rays in 1st-person (and marks canRunNearOcclusion false)!
    resetQfCounts()
    World.computeRouteOcclusion(fppView, drvRoute, hwyState, { active = false, waves = {} }, occCfg)
    assert(qfCounts.statAll > 0 and qfCounts.vd > 0 and qfCounts.all == 0 and qfCounts.badStaticOnly == 0 and qfCounts.badDynamicOnly == 0,
        string.format("1st-person driving must use staticOnly filterStaticAll + dynamicOnly filterVehDyn (all=%d statAll=%d vd=%d badSO=%d badDO=%d)",
            qfCounts.all, qfCounts.statAll, qfCounts.vd, qfCounts.badStaticOnly, qfCounts.badDynamicOnly))
    local fppHwyFullRays = qfCounts.total
    assert(not World.canRunNearOcclusion(drvRoute, cityState, occCfg, { active = false, waves = {} }),
        "canRunNearOcclusion must return false after 1st-person occlusion pass")

    resetQfCounts()
    World.refreshNearOcclusion(fppView, drvRoute, cityState, occCfg, { active = false, waves = {} })
    assert(qfCounts.total == 0, "1st-person refreshNearOcclusion must fire 0 rays, got " .. tostring(qfCounts.total))

    -- 20c: 3rd-person refreshNearOcclusion skips completely at highway speed (effNear 23.75m -> minCheckS 21.75m > NEAR_OCC_S=12m),
    --      and probes <=6 1-ray samples at city speed (5 m/s -> minCheckS 8.25..12m).
    resetQfCounts()
    World.refreshNearOcclusion(tppView, drvRoute, hwyState, occCfg, { active = false, waves = {} })
    assert(qfCounts.total == 0, "3rd-person highway refreshNearOcclusion must fire 0 rays past NEAR_OCC_S=12m, got " .. tostring(qfCounts.total))
    assert(not World.canRunNearOcclusion(drvRoute, hwyState, occCfg, { active = false, waves = {} }),
        "canRunNearOcclusion must skip highway minCheckS > 12m before captureView")

    resetQfCounts()
    World.refreshNearOcclusion(tppView, drvRoute, cityState, occCfg, { active = false, waves = {} })
    assert(qfCounts.total > 0 and qfCounts.total <= 6 and qfCounts.all == qfCounts.total and qfCounts.minY >= 8.0,
        string.format("3rd-person city refreshNearOcclusion should probe <=6 1-ray samples from >=8m, got %d (minY=%.1f)",
            qfCounts.total, qfCounts.minY))
    assert(World.canRunNearOcclusion(drvRoute, cityState, occCfg, { active = false, waves = {} }),
        "canRunNearOcclusion must return true for 3rd-person city driving inside 12m")
    local tppHwyNearRays = qfCounts.total

    -- 20d: Close ground maneuver inside nearOffset pulls minCheckS back so close callouts stay occluded.
    local closeManState = {
        isDriving = true, horizon = 176.0, speed = 35.0, smoothSpeed = 35.0,
        playerPos = { x = 0.0, y = 0.0, z = 0.0 }, forward2D = { x = 0.0, y = 1.0 },
        activeManeuver = { kind = "turn", s = 12.0 },
    }
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, closeManState, { active = false, waves = {} }, occCfg)
    assert(qfCounts.minY <= 10.0, "close maneuver inside nearOffset must pull minCheckS back, got minY=" .. tostring(qfCounts.minY))

    -- 20e: steadyScope == 'turns' (Framed Turns) skips straightaways (0 rays) and bounds to turn window.
    local turnsCfg = Config.deepCopy(occCfg)
    turnsCfg.driving.steadyScope = "turns"
    turnsCfg.driving.turnLeadIn = 18.0
    turnsCfg.driving.turnLeadOut = 12.0
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, hwyState, { active = false, waves = {} }, turnsCfg)
    assert(qfCounts.total == 0, "steadyScope='turns' with no maneuver must fire 0 rays, got " .. tostring(qfCounts.total))
    local turnState = {
        isDriving = true, horizon = 176.0, speed = 20.0, smoothSpeed = 20.0,
        playerPos = { x = 0.0, y = 0.0, z = 0.0 }, forward2D = { x = 0.0, y = 1.0 },
        activeManeuver = { kind = "turn", s = 80.0 },
    }
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, turnState, { active = false, waves = {} }, turnsCfg)
    assert(qfCounts.total > 0 and qfCounts.minY >= 52.0 and qfCounts.maxY <= 98.0,
        string.format("steadyScope='turns' must bound to turn window ~[54..96m], got [%.1f..%.1f] (%d rays)",
            qfCounts.minY, qfCounts.maxY, qfCounts.total))
    local turnsRays = qfCounts.total

    -- 20f: Smooth occlusionFade (1.00m) uses bisectSteps=1 vs sharp occlusionFade (0.05m) using bisectSteps=4.
    wallAtY = 50.0
    occCfg.occlusionFade = 1.00
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, hwyState, { active = false, waves = {} }, occCfg)
    local smoothEdgeRays = qfCounts.total
    occCfg.occlusionFade = 0.05
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, hwyState, { active = false, waves = {} }, occCfg)
    local sharpEdgeRays = qfCounts.total
    assert(sharpEdgeRays - smoothEdgeRays == 3,
        string.format("expected 3 fewer edge bisection rays at occlusionFade=1.00 vs 0.05 (smooth=%d sharp=%d)",
            smoothEdgeRays, sharpEdgeRays))
    wallAtY = nil

    -- 20h: Hidden-at-rest pulse trailing-edge clipping advances minCheckS behind faded tail and skips refreshNearOcclusion,
    --      while still pulling minCheckS back for close maneuvers.
    local pulseOnlyCfg = Config.deepCopy(occCfg)
    pulseOnlyCfg.driving.coreLuminosity = 0.0
    pulseOnlyCfg.driving.shellLuminosity = 0.0
    pulseOnlyCfg.driving.ribbonLuminosity = 0.0
    pulseOnlyCfg.driving.steadyLuminosity = 0.0
    local earlyPulse = {
        active = true, reach = 166.0,
        waves = { {
            elapsed = 0.30, duration = 2.0, maxDecay = 0.80,
            speed = 135.0, reach = 166.0, startS = 8.0,
            route = drvRoute, originArc = 0.0, startArc = 8.0, reachArc = 166.0,
        } },
    }
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, cityState, earlyPulse, pulseOnlyCfg)
    local earlyFullRays = qfCounts.total
    assert(earlyFullRays > 0 and qfCounts.minY <= 10.0,
        "early hidden-at-rest pulse must probe near startArc, got minY=" .. tostring(qfCounts.minY))
    resetQfCounts()
    World.refreshNearOcclusion(tppView, drvRoute, cityState, pulseOnlyCfg, earlyPulse)
    assert(qfCounts.total > 0, "early hidden-at-rest pulse must refresh near occlusion, got 0 rays")

    local latePulse = {
        active = true, reach = 166.0,
        waves = { {
            elapsed = 1.30, duration = 2.0, maxDecay = 0.80,
            speed = 135.0, reach = 166.0, startS = 8.0,
            route = drvRoute, originArc = 0.0, startArc = 8.0, reachArc = 166.0,
        } },
    }
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, cityState, latePulse, pulseOnlyCfg)
    local lateFullRays = qfCounts.total
    assert(lateFullRays > 0 and qfCounts.minY >= 58.0,
        string.format("late hidden-at-rest pulse must clip faded near tail (minY>=58), got minY=%.1f rays=%d",
            qfCounts.minY, lateFullRays))
    resetQfCounts()
    World.refreshNearOcclusion(tppView, drvRoute, cityState, pulseOnlyCfg, latePulse)
    assert(qfCounts.total == 0,
        "late hidden-at-rest pulse with tail past NEAR_OCC_S must fire 0 near rays, got " .. tostring(qfCounts.total))

    local lateManState = {
        isDriving = true, horizon = 176.0, speed = 5.0, smoothSpeed = 5.0,
        playerPos = { x = 0.0, y = 0.0, z = 0.0 }, forward2D = { x = 0.0, y = 1.0 },
        activeManeuver = { kind = "turn", s = 14.0 },
    }
    resetQfCounts()
    World.computeRouteOcclusion(tppView, drvRoute, lateManState, latePulse, pulseOnlyCfg)
    assert(qfCounts.minY <= 14.0,
        "late pulse with close active maneuver must still occlude callout zone, got minY=" .. tostring(qfCounts.minY))

    -- Restore mocks.
    QueryFilter = origQF
    mockSpatialQueries.SyncRaycastByQueryFilter = origSyncQF
    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay20
    print(string.format("[PASS] Free occlusion wins (3PP hwy=%d full/%d near, 1PP hwy=%d full/0 near, FramedTurns=%d, edge=%d vs %d, tailClip=%d)",
        tppHwyFullRays, tppHwyNearRays, fppHwyFullRays, turnsRays, smoothEdgeRays, sharpEdgeRays, lateFullRays))
end

-- Test Suite 21: Beam & pulse render optimizations (coalescing, 5->3 Shell LOD, span trimming, morphing ribbons)
do
    local Render = require("render")
    local Profiles = require("profiles")
    local origImGui = ImGui
    local opCounts = { q = 0, t = 0, l = 0, bad = 0 }
    local function chkFin(v)
        if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
            opCounts.bad = opCounts.bad + 1
        end
    end
    ImGui = {
        ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4, col)
            opCounts.q = opCounts.q + 1
            chkFin(x1); chkFin(y1); chkFin(x2); chkFin(y2); chkFin(x3); chkFin(y3); chkFin(x4); chkFin(y4); chkFin(col)
        end,
        ImDrawListAddTriangleFilled = function(_, x1, y1, x2, y2, x3, y3, col)
            opCounts.t = opCounts.t + 1
            chkFin(x1); chkFin(y1); chkFin(x2); chkFin(y2); chkFin(x3); chkFin(y3); chkFin(col)
        end,
        ImDrawListAddLine = function(_, x1, y1, x2, y2, col, w)
            opCounts.l = opCounts.l + 1
            chkFin(x1); chkFin(y1); chkFin(x2); chkFin(y2); chkFin(col); chkFin(w)
        end,
    }

    local bSamples = {}
    local bx, by, bz, hdg, bs = 0.0, -5.0, 0.0, 0.0, -5.0
    for i = 1, 220 do
        local tr = (bs > 25 and bs < 45) and 0.012 or ((bs > 60 and bs < 85) and -0.045 or 0.0)
        hdg = hdg + tr * 1.15
        if i > 1 then
            bx = bx + math.sin(hdg) * 1.15
            by = by + math.cos(hdg) * 1.15
            bz = math.sin(bs * 0.025) * 0.5
        end
        bSamples[i] = { x = bx, y = by, z = bz, s = bs, arc = bs + 5.0 }
        bs = bs + 1.15
    end
    local bRoute = { samples = bSamples, totalDist = bs, playerArc = 5.0 }
    local bView = {
        origin = { x = 0.0, y = -4.5, z = 2.3 },
        forward = { x = 0.0, y = math.cos(-0.09), z = math.sin(-0.09) },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = -math.sin(-0.09), z = math.cos(-0.09) },
        tanHalfFov = math.tan(math.rad(40)), aspect = 2560 / 1440, w = 2560, h = 1440, ox = 0, oy = 0,
    }
    local bOcc = { intervals = { { 18.0, 24.0 }, { 41.0, 42.5 }, { 78.0, 94.0 } } }
    local byName = {}
    for _, p in ipairs(Profiles.list("driving")) do byName[p.name] = p.data end

    local opsByProf = {}
    for _, spec in ipairs({ { "Default", 0.58 }, { "Wide Glow", 0.88 }, { "Heavy Rails", 0.62 }, { "Shockwave", 0.52 } }) do
        local prof = byName[spec[1]]
        local bCfg = Config.deepCopy(Config.DEFAULTS)
        bCfg.driving = prof
        local singleWave = {
            {
                elapsed = spec[2], duration = 4.0, maxDecay = 0.80,
                speed = prof.pulseSpeed, reach = prof.pulseReach,
                startS = 8.0, route = bRoute, originArc = 5.0,
                startArc = 13.0, reachArc = 5.0 + prof.pulseReach,
            },
        }
        opCounts.q, opCounts.t, opCounts.l, opCounts.bad = 0, 0, 0, 0
        Render.drawSplineBeam(nil, bView, bSamples, {
            rgb = { 96, 220, 245 }, zOffset = prof.groundOffset or 0.09,
            steadyMaskFn = Config.hasVisibleSteady(prof, true) and Render.makeLayerSteadyMasks(prof, bRoute.totalDist, true, 1.0) or nil,
            pulseMaskFn = Render.makeLayerPulseMasks(singleWave, prof, 0.5, bRoute, true),
            occlusionMap = bOcc, cfg = bCfg, profile = prof, isDriving = true, isFlight = false,
            lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, speed = 18.0,
        })
        local tot = opCounts.q + opCounts.t + opCounts.l
        assert(opCounts.bad == 0 and tot > 50,
            string.format("Render.drawSplineBeam %s (1-wave) emitted bad=%d tot=%d", spec[1], opCounts.bad, tot))
        opsByProf[spec[1]] = tot

        -- Also verify multi-wave pulse renders with finite output and zero errors.
        local twoWaves = {
            singleWave[1],
            {
                elapsed = spec[2] + 0.35, duration = 4.0, maxDecay = 0.80,
                speed = prof.pulseSpeed, reach = prof.pulseReach,
                startS = 8.0, route = bRoute, originArc = 5.0,
                startArc = 13.0, reachArc = 5.0 + prof.pulseReach,
            },
        }
        opCounts.q, opCounts.t, opCounts.l, opCounts.bad = 0, 0, 0, 0
        Render.drawSplineBeam(nil, bView, bSamples, {
            rgb = { 96, 220, 245 }, zOffset = prof.groundOffset or 0.09,
            steadyMaskFn = Config.hasVisibleSteady(prof, true) and Render.makeLayerSteadyMasks(prof, bRoute.totalDist, true, 1.0) or nil,
            pulseMaskFn = Render.makeLayerPulseMasks(twoWaves, prof, 0.5, bRoute, true),
            occlusionMap = bOcc, cfg = bCfg, profile = prof, isDriving = true, isFlight = false,
            lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, speed = 18.0,
        })
        assert(opCounts.bad == 0 and (opCounts.q + opCounts.t + opCounts.l) > 50,
            string.format("Render.drawSplineBeam %s (2-wave) emitted bad=%d", spec[1], opCounts.bad))
    end
    assert(opsByProf["Wide Glow"] < 1150 and opsByProf["Default"] < 460,
        string.format("beam optimizations should cap 1-wave Wide Glow (<1150) and Default (<460), got WG=%d Def=%d",
            opsByProf["Wide Glow"], opsByProf["Default"]))

    -- Verify strict collinearity coalescing never skips foreshortened curve apex vertices (screen error < 0.25 px).
    local sSamples, sx, sy, shdg, ss = {}, 0.0, 2.0, 0.0, 2.0
    for i = 1, 90 do
        local tr = (ss > 15 and ss < 25) and -0.10 or ((ss > 25 and ss < 35) and 0.09 or ((ss > 40 and ss < 65) and -0.025 or 0.0))
        shdg = shdg + tr * 1.15
        if i > 1 then sx = sx + math.sin(shdg) * 1.15; sy = sy + math.cos(shdg) * 1.15 end
        sSamples[i] = { x = sx, y = sy, z = 0.0, s = ss, arc = ss }
        ss = ss + 1.15
    end
    local sLines = {}
    ImGui.ImDrawListAddLine = function(_, x1, y1, x2, y2, col, w)
        sLines[#sLines + 1] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
        chkFin(x1); chkFin(y1); chkFin(x2); chkFin(y2); chkFin(col); chkFin(w)
    end
    local coreOnlyProf = Config.deepCopy(byName["Thin Thread"])
    coreOnlyProf.shellWidth, coreOnlyProf.pulseShellWidth, coreOnlyProf.ribbonWidth, coreOnlyProf.pulseRibbonWidth = 0.0, 0.0, 0.0, 0.0
    local sCfg = Config.deepCopy(Config.DEFAULTS)
    sCfg.driving = coreOnlyProf
    Render.drawSplineBeam(nil, bView, sSamples, {
        rgb = { 255, 204, 42 }, zOffset = 0.09,
        steadyMaskFn = Render.makeLayerSteadyMasks(coreOnlyProf, ss, true, 1.0),
        pulseMaskFn = nil, occlusionMap = { intervals = { { 35.0, 85.0 } } },
        cfg = sCfg, profile = coreOnlyProf, isDriving = true, isFlight = false,
        lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, speed = 5.0,
    })
    assert(#sLines >= 20, "expected projected S-bend core lines, got " .. tostring(#sLines))
    local maxCurveErrPx = 0.0
    for i = 10, 65 do
        local sp = sSamples[i]
        local px, py, _, ok = World.project(bView, { x = sp.x, y = sp.y, z = sp.z + 0.09 })
        if ok and px then
            local best = 1e9
            for _, ln in ipairs(sLines) do
                local vx, vy = ln.x2 - ln.x1, ln.y2 - ln.y1
                local l2 = vx * vx + vy * vy
                local t = l2 > 1e-6 and math.max(0.0, math.min(1.0, ((px - ln.x1) * vx + (py - ln.y1) * vy) / l2)) or 0.0
                local d = math.sqrt((px - (ln.x1 + vx * t))^2 + (py - (ln.y1 + vy * t))^2)
                if d < best then best = d end
            end
            if best > maxCurveErrPx then maxCurveErrPx = best end
        end
    end
    assert(maxCurveErrPx < 0.40,
        string.format("foreshortened S-bend core must stay within 0.40 px of projected samples (06441ab=0.34px), got %.2f px", maxCurveErrPx))

    ImGui = origImGui
    print(string.format("[PASS] Beam & pulse render optimizations (Def=%d, WideGlow=%d, HeavyRails=%d, Shockwave=%d ops, curveErr=%.2fpx)",
        opsByProf["Default"], opsByProf["Wide Glow"], opsByProf["Heavy Rails"], opsByProf["Shockwave"], maxCurveErrPx))
end

-- 22. Underground pathing regressions: Static-first + upgradeable Terrain fallback, below-drop unblocked,
--     under-slab pier deck re-entry, and refreshUnsnapped lookback across blocked obstacles.
do
    local origRay22 = mockSpatialQueries.SyncRaycastByCollisionGroup
    local origQF22 = QueryFilter
    local origSyncQF22 = mockSpatialQueries.SyncRaycastByQueryFilter

    QueryFilter = {
        ZERO = function() return { mask1 = 0, mask2 = 0 } end,
        AddGroup = function(g)
            local m2 = (g == "Static" and 4) or (g == "Dynamic" and 8) or (g == "Vehicle" and 16)
                or (g == "Destructible" and 64) or (g == "Terrain" and 128) or 0
            return { mask1 = 0, mask2 = m2 }
        end,
    }

    -- 22a: Unstreamed Static intersection (y=110..135m) and late-streaming Static tile (y=155..175m) over Terrain(-0.5m),
    --      plus pure Badlands Terrain stretch (y=195..220m) that must stop re-probing after Stage 1.
    local staticStreamedA = false
    local staticStreamedB = false
    local raysStat, raysTerr = 0, 0
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter)
        local m2 = filter and filter.mask2 or 0
        local isStatic = (m2 == 4 or m2 == 132)
        local isTerrain = (m2 == 128 or m2 == 132)
        local y = from.y
        if isStatic then
            raysStat = raysStat + 1
            local hasStatic = (y < 110.0)
                or (y >= 110.0 and y <= 135.0 and staticStreamedA)
                or (y > 135.0 and y < 155.0)
                or (y >= 155.0 and y <= 175.0 and staticStreamedB)
                or (y > 175.0 and y < 195.0)
            if hasStatic and from.z > 0.0 and to.z < 0.0 then
                return true, { position = { x = from.x, y = y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        if isTerrain then
            raysTerr = raysTerr + 1
            local tz = -0.50
            if from.z > tz and to.z < tz then
                return true, { position = { x = from.x, y = y, z = tz }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end

    mockQuestMappin.pos = { x = 0.0, y = 260.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 60, 120, 180, 260 })
    local r22a = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(r22a and #r22a.samples > 180, "22a route build failed")
    local terrFlagged = 0
    for _, s in ipairs(r22a.samples) do
        if s.y >= 112.0 and s.y <= 133.0 then
            assert(s.terrainFallback == true and s.z < -0.35,
                string.format("unstreamed intersection at y=%.1f must temporarily hold Terrain(-0.5m) with terrainFallback=true, got z=%.2f fb=%s",
                    s.y, s.z, tostring(s.terrainFallback)))
            terrFlagged = terrFlagged + 1
        end
    end
    assert(terrFlagged >= 15, "expected intersection samples flagged terrainFallback")

    -- Stream intersection A in and advance so y=110..135m enters <= 85m (Stage 0); must upgrade cleanly to z=0.0 with Static-only rays.
    staticStreamedA = true
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 30.0, z = 0.0 })
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 55.0, z = 0.0 })
    raysStat, raysTerr = 0, 0
    local upA = 0
    for _ = 1, 3 do
        upA = upA + Route.refreshUnsnapped(r22a, true)
    end
    assert(upA >= 15 and raysStat >= 15, "Stage 0 refreshUnsnapped must upgrade streamed Static intersection")
    for _, s in ipairs(r22a.samples) do
        if s.y >= 110.0 and s.y <= 135.0 then
            assert(math.abs(s.z) < 0.02 and s.terrainFallback == false,
                string.format("upgraded intersection sample at y=%.1f must sit flat at z=0.0 without residual bend, got z=%.3f fb=%s",
                    s.y, s.z, tostring(s.terrainFallback)))
        end
    end

    -- Intersection B (y=155..175m) is still unstreamed at 80m -> Stage 0 misses and advances to Stage 1 (<=45m).
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 75.0, z = 0.0 })
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 95.0, z = 0.0 })
    for _ = 1, 3 do Route.refreshUnsnapped(r22a, true) end
    -- Now stream B in and approach within 40m -> Stage 1 must catch and upgrade it to z=0.0.
    staticStreamedB = true
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 115.0, z = 0.0 })
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 135.0, z = 0.0 })
    for _ = 1, 4 do Route.refreshUnsnapped(r22a, true) end
    for _, s in ipairs(r22a.samples) do
        if s.y >= 155.0 and s.y <= 175.0 then
            assert(math.abs(s.z) < 0.02 and s.terrainFallback == false,
                string.format("late-streaming intersection B at y=%.1f must upgrade on Stage 1 (<=45m), got z=%.3f fb=%s",
                    s.y, s.z, tostring(s.terrainFallback)))
        end
    end

    -- Pure Badlands Terrain stretch (y=195..220m): drive past <=45m so Stage 0+1 finish, then verify 0 wasted rays.
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 160.0, z = 0.0 })
    Route.updatePlayerProgress(r22a, { x = 0.0, y = 185.0, z = -0.5 })
    for _ = 1, 6 do Route.refreshUnsnapped(r22a, true) end
    raysStat, raysTerr = 0, 0
    Route.refreshUnsnapped(r22a, true)
    assert(raysStat == 0 and raysTerr == 0,
        string.format("settled Badlands Terrain stretch must fire 0 further rays, got stat=%d terr=%d", raysStat, raysTerr))

    -- 22b: Unstreamed pier over lower seabed/Terrain (-2.0m < -maxDrop) must return blocked=false (unsnapped=true),
    --      NOT permanently blocked, and must snap once Static pier streams in.
    local pierStreamed = false
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter)
        local m2 = filter and filter.mask2 or 0
        if m2 == 4 then
            if (from.y < 80.0 or pierStreamed) and from.z > 0.0 and to.z < 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        elseif m2 == 128 then
            -- Lower seabed/terrain 2.0m below pier (outside driving maxDrop=1.35m).
            if from.z > -2.0 and to.z < -2.0 then
                return true, { position = { x = from.x, y = from.y, z = -2.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    local _, dropHit, dropBlocked = World.snapGroundPoint(0.0, 90.0, 0.0, 0.0, 1.05, 1.35, mockSpatialQueries, 5.5)
    assert(dropHit == false and dropBlocked == false,
        string.format("below-drop seabed hit (-2.0m) must stay unblocked (unsnapped) for streaming retry, got hit=%s blocked=%s",
            tostring(dropHit), tostring(dropBlocked)))

    mockQuestMappin.pos = { x = 0.0, y = 160.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 60, 120, 160 })
    local r22b = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(r22b and #r22b.samples > 100, "22b pier build failed")
    pierStreamed = true
    Route.updatePlayerProgress(r22b, { x = 0.0, y = 40.0, z = 0.0 })
    local pierSnapped = 0
    for _ = 1, 6 do pierSnapped = pierSnapped + Route.refreshUnsnapped(r22b, true) end
    assert(pierSnapped >= 30, "unblocked pier samples must snap once Static pier streams in, snapped=" .. tostring(pierSnapped))
    for _, s in ipairs(r22b.samples) do
        if s.y >= 80.0 and s.y <= 130.0 then
            assert(s.rawSnappedZ ~= nil and math.abs(s.z) < 0.05,
                string.format("streamed pier sample at y=%.1f must snap to z=0.0, got z=%.2f", s.y, s.z))
        end
    end

    -- 22c: Under-slab pier deck re-entry: 2-sample -1.2m pier-edge dip (y=40..43m) followed by thin Static pier slab
    --      at z=0.0m (only hittable when from.z > 0.0) must recover back onto z=0.0 instead of riding underneath.
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter)
        local m2 = filter and filter.mask2 or 0
        if m2 == 4 then
            if from.y >= 40.0 and from.y <= 43.0 then
                -- Stepped dock ledge at -1.2m (2 consecutive samples agree -> pulls prevSnappedZ to -1.2m).
                if from.z > -1.2 and to.z < -1.2 then
                    return true, { position = { x = from.x, y = from.y, z = -1.2 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                end
            else
                -- Thin Static pier slab at z=0.0m (empty air underneath; ray starting below 0.0 misses it!).
                if from.z > 0.0 and to.z < 0.0 then
                    return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
                end
            end
        elseif m2 == 128 then
            if from.z > -1.25 and to.z < -1.25 then
                return true, { position = { x = from.x, y = from.y, z = -1.25 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 120.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 40, 80, 120 })
    local r22c = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(r22c and #r22c.samples > 80, "22c pier-edge route build failed")
    for _, s in ipairs(r22c.samples) do
        if s.y >= 48.0 and s.y <= 110.0 then
            assert(s.rawSnappedZ ~= nil and math.abs(s.z) < 0.05 and (not s.terrainFallback),
                string.format("pier deck after -1.2m edge dip must re-enter z=0.0 instead of riding under slab at y=%.1f, got z=%.2f",
                    s.y, s.z))
        end
    end

    -- 22d: 4-sample blocked pillar/obstacle (y=160..165m) ahead of unsnapped samples (>165m) must NOT deadlock refreshUnsnapped.
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter)
        local m2 = filter and filter.mask2 or 0
        if m2 == 4 then
            if from.y >= 158.0 and from.y <= 164.0 then
                -- Solid pillar/wall starting above from.z -> startedInside -> blocked=true.
                return true, { position = { x = from.x, y = from.y, z = from.z }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z > 0.0 and to.z < 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 260.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 80, 160, 260 })
    local r22d = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(r22d and #r22d.samples > 180, "22d blocked-lookback build failed")
    Route.updatePlayerProgress(r22d, { x = 0.0, y = 80.0, z = 0.0 })
    local afterBlockSnapped = 0
    for _ = 1, 4 do afterBlockSnapped = afterBlockSnapped + Route.refreshUnsnapped(r22d, true) end
    assert(afterBlockSnapped >= 20,
        "refreshUnsnapped must step across 4-sample blocked obstacle without deadlocking, snapped=" .. tostring(afterBlockSnapped))

    -- 22e: Low 2.0m overhang/beam over a 0.0m road while GPS rawZ floats at +1.5m must NOT
    --      let raised deck re-entry block/truncate the route; retry from baseFromA recovers 0.0m floor.
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter)
        local m2 = filter and filter.mask2 or 0
        if m2 == 4 then
            if from.y >= 30.0 and from.y <= 110.0 and from.z > 2.0 and to.z < 2.0 then
                return true, { position = { x = from.x, y = from.y, z = 2.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
            if from.z > 0.0 and to.z < 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    local lowRoofPts = {}
    for _, y in ipairs({ 0, 25, 35, 70, 105, 115, 150 }) do
        lowRoofPts[#lowRoofPts + 1] = { x = 0.0, y = y, z = (y >= 30 and y <= 110) and 1.5 or 0.0 }
    end
    mockQuestMappin.pos = { x = 0.0, y = 150.0, z = 0.0 }
    mockMMCC.questPoints = lowRoofPts
    local r22e = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(r22e and #r22e.samples > 100 and r22e.samples[#r22e.samples].y >= 145.0,
        string.format("22e low overhang must not truncate route (n=%d endY=%.1f)",
            r22e and #r22e.samples or 0, (r22e and r22e.samples[#r22e.samples]) and r22e.samples[#r22e.samples].y or 0))
    for _, s in ipairs(r22e.samples) do
        if s.y >= 32.0 and s.y <= 108.0 then
            assert(math.abs(s.z) < 0.05 and s.rawSnappedZ ~= nil,
                string.format("22e low overhang sample at y=%.1f must stay on floor z=0.0, got z=%.2f", s.y, s.z))
        end
    end

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay22
    QueryFilter = origQF22
    mockSpatialQueries.SyncRaycastByQueryFilter = origSyncQF22
    print("[PASS] Underground pathing fixes (Static-first Terrain upgrade, unblocked below-drop, deck re-entry, low overhang, blocked lookback)")
end

-- 23. Cached Static ground-snap reuse across same-mode rebuilds, deck-swap rejection,
--     terrainFallback non-reuse, and compact 8-key sample GC budget.
do
    local origRay23 = mockSpatialQueries.SyncRaycastByCollisionGroup
    local origQF23 = QueryFilter
    local origSyncQF23 = mockSpatialQueries.SyncRaycastByQueryFilter
    local rays23 = 0

    local function roadZ23(x, y)
        return 10.0 + 4.0 * math.sin(x * 0.018) + 2.5 * math.cos(y * 0.024)
    end

    QueryFilter = nil
    mockSpatialQueries.SyncRaycastByQueryFilter = nil
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            rays23 = rays23 + 1
            local rz = roadZ23(from.x, from.y)
            if from.z >= rz and to.z <= rz then
                return true, { position = { x = from.x, y = from.y, z = rz }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end

    local curvePts = {}
    local cx, cy, ch = 0.0, 0.0, 0.0
    for i = 1, 220 do
        curvePts[i] = { x = cx, y = cy, z = roadZ23(cx, cy) + 0.3 }
        if i >= 45 and i <= 65 then ch = ch + 0.05 end
        if i >= 110 and i <= 140 then ch = ch - 0.04 end
        cx = cx + math.cos(ch) * 3.5
        cy = cy + math.sin(ch) * 3.5
    end
    mockQuestMappin.pos = { x = curvePts[#curvePts].x, y = curvePts[#curvePts].y, z = curvePts[#curvePts].z }
    mockMMCC.questPoints = curvePts

    rays23 = 0
    local r23 = Route.sync(cfg, { x = curvePts[1].x, y = curvePts[1].y, z = curvePts[1].z }, true, nil, { x = 1.0, y = 0.0 })
    local coldRays23 = rays23
    assert(r23 and coldRays23 >= 75 and coldRays23 <= 105,
        "initial cold driving build must use stride-2 past 45m (expected 75..105 rays, got " .. tostring(coldRays23) .. ")")
    local maxColdErr23 = 0.0
    for _, s in ipairs(r23.samples) do
        if s.arc <= 165.0 and s.rawSnappedZ then
            local err = math.abs(s.rawSnappedZ - roadZ23(s.x, s.y))
            if err > maxColdErr23 then maxColdErr23 = err end
        end
    end
    assert(maxColdErr23 < 0.02,
        string.format("stride-2 cold driving build max Z error must stay < 0.02m, got %.4fm", maxColdErr23))

    -- 23a: Drive forward with refreshUnsnapped until natural needMoreWindow rebuild triggers;
    --      segment-projected reuse must cut ground rays dramatically with < 0.02m Z error.
    local cur23 = r23
    local rebuildRays23 = nil
    local maxReuseErr = 0.0
    for step = 2, 100 do
        local p = curvePts[step]
        local pn = curvePts[step + 1]
        local dl = math.sqrt((pn.x - p.x) ^ 2 + (pn.y - p.y) ^ 2)
        local fwd = { x = (pn.x - p.x) / dl, y = (pn.y - p.y) / dl }
        local trimmed = {}
        for i = step, #curvePts do trimmed[#trimmed + 1] = curvePts[i] end
        mockMMCC.questPoints = trimmed
        Route.updatePlayerProgress(cur23, p)
        Route.refreshUnsnapped(cur23, true)
        rays23 = 0
        local synced, _, reb = Route.sync(cfg, p, true, cur23, fwd)
        if reb then
            rebuildRays23 = rays23
            for _, s in ipairs(synced.samples) do
                if s.arc <= 165.0 and s.rawSnappedZ then
                    local err = math.abs(s.rawSnappedZ - roadZ23(s.x, s.y))
                    if err > maxReuseErr then maxReuseErr = err end
                end
            end
            cur23 = synced
            break
        end
        cur23 = synced
    end
    assert(rebuildRays23 ~= nil and rebuildRays23 <= 35,
        "window-extension rebuild must reuse cached Static samples (expected <= 35 rays, got " .. tostring(rebuildRays23) .. ")")
    assert(maxReuseErr < 0.02,
        string.format("cached ground-snap reuse max Z error must stay < 0.02m, got %.4fm", maxReuseErr))

    -- 23b: Vertical deck swap (+6.5m rawZ shift on same XY) must REJECT cached reuse and snap upper deck.
    local deckUpper = false
    mockSpatialQueries.SyncRaycastByCollisionGroup = function(_, from, to, group)
        if group == "Static" then
            rays23 = rays23 + 1
            local dz = deckUpper and 6.5 or 0.0
            if from.z >= dz and to.z <= dz then
                return true, { position = { x = from.x, y = from.y, z = dz }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 160.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 40, 80, 120, 160 })
    local lowerR = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    deckUpper = true
    mockMMCC.questPoints = {
        { x = 0.0, y = 10.0, z = 6.5 },
        { x = 0.0, y = 80.0, z = 6.5 },
        { x = 0.0, y = 160.0, z = 6.5 },
    }
    local upperR, upperReb = nil, false
    rays23 = 0
    for _ = 1, 4 do
        upperR, _, upperReb = Route.sync(cfg, { x = 0.0, y = 10.0, z = 6.5 }, true, lowerR, { x = 0.0, y = 1.0 })
    end
    assert(upperReb == true and upperR and rays23 >= 60,
        "6.5m vertical deck swap must reject cached lower deck and raycast upper deck (rays=" .. tostring(rays23) .. ")")
    for _, s in ipairs(upperR.samples) do
        if s.y >= 20.0 and s.y <= 120.0 then
            assert(math.abs(s.z - 6.5) < 0.05,
                string.format("vertical deck swap sample at y=%.1f must snap to z=6.5, got %.2f", s.y, s.z))
        end
    end

    -- 23c: terrainFallback samples in cached route must NEVER be reused as Static on rebuild.
    local fbRebuiltRays = 0
    QueryFilter = {
        ALL = function() return { mask1 = 0, mask2 = 0 } end,
        AddGroup = function(f, grp)
            if grp == "Static" then f.mask2 = f.mask2 + 4
            elseif grp == "Terrain" then f.mask2 = f.mask2 + 128 end
            return f
        end,
    }
    local staticReady23 = false
    mockSpatialQueries.SyncRaycastByQueryFilter = function(_, from, to, filter)
        local m2 = filter and filter.mask2 or 0
        if m2 == 4 then
            fbRebuiltRays = fbRebuiltRays + 1
            if (from.y < 60.0 or staticReady23) and from.z > 0.0 and to.z < 0.0 then
                return true, { position = { x = from.x, y = from.y, z = 0.0 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        elseif m2 == 128 then
            if from.z > -0.5 and to.z < -0.5 then
                return true, { position = { x = from.x, y = from.y, z = -0.5 }, normal = { x = 0.0, y = 0.0, z = 1.0 } }
            end
        end
        return false, nil
    end
    mockQuestMappin.pos = { x = 0.0, y = 160.0, z = 0.0 }
    mockMMCC.questPoints = makeLine(0.0, { 0, 50, 100, 160 })
    local fbCached = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 })
    assert(fbCached and fbCached.samples[80] and fbCached.samples[80].terrainFallback == true,
        "expected terrainFallback=true beyond 60m before Static streams in")
    -- Stream Static road in and force a same-destination rebuild via routeOptsChanged.
    staticReady23 = true
    cfg.pruneSpurs = false
    fbRebuiltRays = 0
    local fbFresh, _, fbReb = Route.sync(cfg, { x = 0.0, y = 2.0, z = 0.0 }, true, fbCached, { x = 0.0, y = 1.0 })
    cfg.pruneSpurs = true
    assert(fbReb == true and fbFresh, "expected rebuild on routeOptsChanged")
    assert(fbRebuiltRays >= 40, "terrainFallback samples must be re-raycasted, not reused (rays=" .. tostring(fbRebuiltRays) .. ")")
    for _, s in ipairs(fbFresh.samples) do
        if s.y >= 65.0 and s.y <= 140.0 then
            assert(math.abs(s.z) < 0.05 and (not s.terrainFallback),
                string.format("rebuilt sample at y=%.1f must upgrade from Terrain(-0.5) to Static(0.0), got z=%.2f", s.y, s.z))
        end
    end

    mockSpatialQueries.SyncRaycastByCollisionGroup = origRay23
    QueryFilter = origQF23
    mockSpatialQueries.SyncRaycastByQueryFilter = origSyncQF23
    print(string.format("[PASS] Cached ground-snap reuse & stride-2 cold snap (cold=%d err=%.4fm, rebuild=%d err=%.4fm)",
        coldRays23, maxColdErr23, rebuildRays23, maxReuseErr))
end

-- 24. Adaptive raw GPS marshaling (#1) and close-up ground chevron AA cap + quad2 dev mode (#3).
do
    -- 24a: Count actual questPoints reads via a proxy metatable around mockMMCC.
    local origIwnInst = InWorldNavigation.GetInstance
    local qPtsBacking = makeLine(0.0, { 0, 60, 120, 180, 240, 320, 420 })
    local qReads = 0
    local proxyPin = { pos = { x = 0.0, y = 420.0, z = 0.0 } }
    function proxyPin:GetWorldPosition() return self.pos end
    function proxyPin:GetVariant() return "Quest" end
    local proxyMMCC = setmetatable({}, {
        __index = function(_, k)
            if k == "questPoints" then
                qReads = qReads + 1
                return qPtsBacking
            elseif k == "poiPoints" then
                return nil
            elseif k == "GetQuestMappin" then
                return function() return proxyPin end
            elseif k == "GetPOIMappin" then
                return function() return nil end
            elseif k == "KiroshiNav_HasQuestMappin" then
                return function() return true end
            elseif k == "KiroshiNav_HasPOIMappin" then
                return function() return false end
            elseif k == "KiroshiNav_GetMappinInfo" then
                return function(_, isPoi) return mockBridgeInfo(isPoi and nil or proxyPin) end
            end
            return nil
        end,
    })
    InWorldNavigation.GetInstance = function()
        return { mmcc = proxyMMCC, questState = "Quest", poiState = "POI" }
    end

    local syncCtx = { active = false, dt = 0.15, maxCheckpoints = 0, speed = 15.0 }
    local r24, ev24, reb24 = Route.sync(cfg, { x = 0.0, y = 5.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 }, nil, syncCtx)
    assert(r24 and reb24 and qReads == 1, "initial build must read questPoints once, got " .. tostring(qReads))

    -- Settle past 2.5s window (17 ticks x 0.15s = 2.55s): every tick inside 2.5s still reads questPoints.
    for _ = 1, 17 do
        r24 = Route.sync(cfg, { x = 0.0, y = 10.0, z = 0.0 }, true, r24, { x = 0.0, y = 1.0 }, nil, syncCtx)
    end
    local readsAfterSettle = qReads
    -- Next 6 cruising ticks (0.90s at speed=15m/s, 0.45s raw interval): must read at most 2 times (not 6!).
    for _ = 1, 6 do
        r24 = Route.sync(cfg, { x = 0.0, y = 15.0, z = 0.0 }, true, r24, { x = 0.0, y = 1.0 }, nil, syncCtx)
    end
    local cruiseReads = qReads - readsAfterSettle
    assert(cruiseReads >= 1 and cruiseReads <= 2,
        "settled cruising must throttle questPoints marshaling to ~0.45s (expected 1..2 in 6 ticks, got " .. tostring(cruiseReads) .. ")")

    -- Parked (speed=0.0, 1.0s interval): 5 ticks (0.75s) right after a read should trigger 0 reads.
    r24.rawPollAge = 0.0
    syncCtx.speed = 0.0
    local readsBeforePark = qReads
    for _ = 1, 5 do
        r24 = Route.sync(cfg, { x = 0.0, y = 15.0, z = 0.0 }, true, r24, { x = 0.0, y = 1.0 }, nil, syncCtx)
    end
    assert(qReads == readsBeforePark, "parked settled route must skip questPoints within 1.0s (got +" .. tostring(qReads - readsBeforePark) .. ")")

    -- Moving the mappin immediately forces a raw read even while parked inside TTL.
    proxyPin.pos = { x = 0.0, y = 500.0, z = 0.0 }
    qPtsBacking = makeLine(0.0, { 0, 60, 120, 180, 240, 320, 500 })
    local readsBeforeMove = qReads
    r24, ev24, reb24 = Route.sync(cfg, { x = 0.0, y = 15.0, z = 0.0 }, true, r24, { x = 0.0, y = 1.0 }, nil, syncCtx)
    assert(qReads > readsBeforeMove and reb24 and ev24 == "new_route",
        "mappin teleport while parked must immediately force raw read and rebuild")

    -- Straying > 6m off-spline immediately forces a raw read even inside TTL.
    r24.routeAgeSec = 5.0
    r24.rawPollAge = 0.0
    syncCtx.speed = 15.0
    local readsBeforeStray = qReads
    r24 = Route.sync(cfg, { x = 8.5, y = 15.0, z = 0.0 }, true, r24, { x = 0.0, y = 1.0 }, nil, syncCtx)
    assert(qReads == readsBeforeStray + 1, "lateral stray > 6m must immediately force questPoints read")

    InWorldNavigation.GetInstance = origIwnInst

    -- 24b: Close-up ground chevron (spanY > 180px at 1440p) keeps outlined AA rows capped, and quad2 emits 3 fill ops.
    local Perf = require("perf")
    local origImGui24 = _G.ImGui
    local origDev24 = Perf.dev
    local cRects, cMulti, cQuads, cLines = 0, 0, 0, 0
    _G.ImGui = {
        ImDrawListAddQuadFilled = function() cQuads = cQuads + 1 end,
        ImDrawListAddTriangleFilled = function() end,
        ImDrawListAddLine = function() cLines = cLines + 1 end,
        ImDrawListAddRectFilled = function() cRects = cRects + 1 end,
        ImDrawListAddRectFilledMultiColor = function() cMulti = cMulti + 1 end,
        ImDrawListAddText = function() end,
        CalcTextSize = function(txt) return #tostring(txt) * 8.0, 14.0 end,
    }
    local view24 = {
        origin = { x = 0.0, y = -2.0, z = 1.45 },
        forward = { x = 0.0, y = 0.995, z = -0.10 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.10, z = 0.995 },
        w = 2560, h = 1440, aspect = 2560 / 1440, tanHalfFov = math.tan(math.rad(68) * 0.5),
    }
    local closeSamples = {}
    for i = 0, 60 do
        local yy = i * 1.0
        closeSamples[#closeSamples + 1] = { x = 0.0, y = yy, z = 0.0, s = yy, arc = yy }
    end
    local closeMan = { kind = "turn", dir = "left", severity = "medium", s = 22.0, arc = 22.0, pos = { x = 0.0, y = 22.0, z = 0.0 }, idx = 23 }
    local chevCfg24 = Config.deepCopy(Config.DEFAULTS)
    chevCfg24.driving.calloutStyle = "ground"
    chevCfg24.driving.calloutLuminosity = 0.85
    chevCfg24.driving.calloutIconScale = 2.2
    chevCfg24.driving.calloutTextScale = 0.0
    chevCfg24.driving.chevronFillLuminosity = 0.85
    chevCfg24.driving.chevronOutlineLuminosity = 0.85

    -- Default ground chevron mode uses 2-quad + stitch fill (3 fill ops/chevron).
    Perf.dev = nil
    Callouts.drawTurnCallout(1, view24, closeMan, {
        rgb = { 96, 220, 245 }, alpha = 1.0, urgency = 0.8,
        isDriving = true, isFlight = false, cfg = chevCfg24, samples = closeSamples,
        occMap = nil, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, timeSec = 0.0,
    })
    assert(cRects == 0 and cMulti == 0 and cQuads >= 16 and (cQuads % 16) == 0,
        string.format("default ground chevrons must emit 16 quads + 0 scanlines, got q=%d r=%d rMC=%d", cQuads, cRects, cMulti))
    local nChev24 = cQuads / 16
    assert(cLines == nChev24,
        string.format("default ground chevrons must emit 1 stitch line per chevron (got %d for %d)", cLines, nChev24))

    -- Dev override ground_solid still exercises the scanline fill fallback when requested.
    cRects, cMulti, cQuads, cLines = 0, 0, 0, 0
    Perf.dev = { override = { calloutMode = "ground_solid" }, SLOT = {}, scopeBegin = function() end, scopeEnd = function() end, setDrawLayer = function() end }
    Callouts.drawTurnCallout(1, view24, closeMan, {
        rgb = { 96, 220, 245 }, alpha = 1.0, urgency = 0.8,
        isDriving = true, isFlight = false, cfg = chevCfg24, samples = closeSamples,
        occMap = nil, playerPos = { x = 0.0, y = 0.0, z = 0.0 }, timeSec = 0.0,
    })
    local solidFillOps = cRects + cMulti
    assert(cQuads == nChev24 * 14 and solidFillOps > 0,
        string.format("ground_solid override must emit outline quads + scanline fill, got fill=%d outQuads=%d", solidFillOps, cQuads))

    Perf.dev = origDev24
    _G.ImGui = origImGui24
    print(string.format("[PASS] Adaptive raw GPS throttling (cruise=%d/6 ticks) & 2-quad chevron default (quad2=%d vs solid=%d fill ops)",
        cruiseReads, nChev24 * 3, solidFillOps))
end

-- 25. Redscript value-struct bridge: zero strong GetQuestMappin/GetPOIMappin calls + missing-bridge fallback warning.
do
    local origIwnInst = InWorldNavigation.GetInstance
    Route.resetBridgeState()

    local strongQuestCalls, strongPoiCalls, infoCalls = 0, 0, 0
    local activeQuest = {
        hasPin = true,
        variant = "gamedataMappinVariant : GangWatchVariant (34)",
        widgetState = "Gigs",
        posX = 0.0, posY = 180.0, posZ = 2.0,
    }
    local activePoi = {
        hasPin = true,
        variant = "gamedataMappinVariant : CustomPositionVariant (16)",
        widgetState = "None",
        posX = 40.0, posY = 220.0, posZ = 0.0,
    }
    local hasQ, hasP = true, false
    local qPts25 = makeLine(0.0, { 0, 60, 120, 180 })
    local pPts25 = makeLine(40.0, { 0, 70, 140, 220 })

    local bridgeMMCC = {
        questPoints = qPts25,
        poiPoints = pPts25,
        GetQuestMappin = function()
            strongQuestCalls = strongQuestCalls + 1
            return mockQuestMappin
        end,
        GetPOIMappin = function()
            strongPoiCalls = strongPoiCalls + 1
            return mockQuestMappin
        end,
        KiroshiNav_HasQuestMappin = function() return hasQ end,
        KiroshiNav_HasPOIMappin = function() return hasP end,
        KiroshiNav_GetMappinInfo = function(_, isPoi)
            infoCalls = infoCalls + 1
            if isPoi then
                return hasP and activePoi or { hasPin = false }
            end
            return hasQ and activeQuest or { hasPin = false }
        end,
    }
    InWorldNavigation.GetInstance = function()
        return { mmcc = bridgeMMCC, questState = "Quest", poiState = "Gigs" }
    end

    -- 25a: Quest read via bridge classifies NCPD correctly and never touches strong getters.
    local cfg25 = Config.deepCopy(Config.DEFAULTS)
    local rawQ, errQ = Route.readRaw(cfg25)
    assert(rawQ and not errQ, "bridge readRaw failed: " .. tostring(errQ))
    assert(Route.isBridgeActive() == true and Route.getBridgeWarning() == nil,
        "bridge must report active with nil warning")
    assert(rawQ.kind == "quest" and rawQ.state == "ncpd",
        string.format("expected quest/ncpd via bridge, got %s/%s", tostring(rawQ.kind), tostring(rawQ.state)))
    assert(rawQ.mappinPos and math.abs(rawQ.mappinPos.y - 180.0) < 0.01 and math.abs(rawQ.mappinPos.z - 2.0) < 0.01,
        "bridge mappinPos mismatch")
    assert(strongQuestCalls == 0 and strongPoiCalls == 0,
        string.format("strong getters must never be called when bridge exists (q=%d p=%d)", strongQuestCalls, strongPoiCalls))
    assert(infoCalls == 1, "expected exactly 1 KiroshiNav_GetMappinInfo call, got " .. tostring(infoCalls))

    -- 25b: POI prioritization via bridge classifies custom waypoint without strong getters.
    hasP = true
    cfg25.prioritizePoi = true
    local rawP, errP = Route.readRaw(cfg25)
    assert(rawP and not errP and rawP.kind == "poi" and rawP.state == "waypoint",
        string.format("expected poi/waypoint via bridge, got %s/%s", tostring(rawP and rawP.kind), tostring(rawP and rawP.state)))
    assert(rawP.mappinPos and math.abs(rawP.mappinPos.x - 40.0) < 0.01 and math.abs(rawP.mappinPos.y - 220.0) < 0.01,
        "bridge POI mappinPos mismatch")
    assert(strongQuestCalls == 0 and strongPoiCalls == 0,
        "strong getters must remain 0 on POI bridge read")

    -- 25c: Street Race Track Mode detour check uses KiroshiNav_HasQuestMappin (0 strong calls).
    local raceSyncCtx = { active = true, dt = 0.15, maxCheckpoints = 10, speed = 20.0 }
    Route.sync(cfg25, { x = 0.0, y = 5.0, z = 0.0 }, true, nil, { x = 0.0, y = 1.0 }, nil, raceSyncCtx)
    assert(strongQuestCalls == 0 and strongPoiCalls == 0,
        string.format("race track quest check must use bridge, got strong q=%d p=%d", strongQuestCalls, strongPoiCalls))

    -- 25d: Missing Redscript bridge degrades cleanly to legacy getters and sets a 7-bit ASCII warning.
    local legacyMMCC = {
        questPoints = qPts25,
        poiPoints = nil,
        GetQuestMappin = function()
            strongQuestCalls = strongQuestCalls + 1
            return mockQuestMappin
        end,
        GetPOIMappin = function()
            strongPoiCalls = strongPoiCalls + 1
            return nil
        end,
    }
    InWorldNavigation.GetInstance = function()
        return { mmcc = legacyMMCC, questState = "Quest", poiState = "Gigs" }
    end
    local rawLegacy, errLegacy = Route.readRaw(cfg25)
    assert(rawLegacy and not errLegacy, "legacy fallback must still return a route without error")
    assert(Route.isBridgeActive() == false, "missing bridge must report inactive")
    local warnMsg = Route.getBridgeWarning()
    assert(type(warnMsg) == "string" and #warnMsg > 20 and not warnMsg:find("[\128-\255]"),
        "missing bridge warning must be a non-empty 7-bit ASCII string")
    assert(strongQuestCalls > 0, "legacy fallback must call GetQuestMappin when bridge is absent")

    -- Restoring the bridge clears the warning state.
    InWorldNavigation.GetInstance = function()
        return { mmcc = bridgeMMCC, questState = "Quest", poiState = "Gigs" }
    end
    Route.readRaw(cfg25)
    assert(Route.isBridgeActive() == true and Route.getBridgeWarning() == nil,
        "restoring bridge must clear bridgeWarning")

    InWorldNavigation.GetInstance = origIwnInst
    Route.resetBridgeState()
    print("[PASS] Redscript value-struct bridge (0 strong-handle calls) & missing-bridge warning fallback")
end

print("\nAll route sync, geometry, ground snap, and mount transition checks passed")

#!/usr/bin/env luajit
-- Comprehensive out-of-game performance benchmark, Sol2/Ray/ImDrawList work-unit counter,
-- GC allocation profiler, and LuaJIT trace-abort auditor for KiroshiNav.
--
-- Runs realistic multi-frame simulations through the REAL src/init.lua (onInit/onUpdate/onDraw)
-- as well as isolated kernel benchmarks, compatible across KiroshiNav v0.3.2, v0.3.3, and HEAD.
--
-- Usage:
--   luajit dev/perf_suite.lua [--src=DIR] [--label=NAME] [--tsv=OUT.tsv] [--frames=N]
--                             [--calibration=FILE] [--check=BASELINE.json] [--write-baseline=OUT.json]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")

local SRC_DIR = "src"
local LABEL = "worktree"
local TSV_OUT = nil
local SIM_FRAMES = 400
local CALIB_PATH = scriptDir .. "/calibration.json"
local USE_CALIB = true
local CHECK_BASELINE = nil
local WRITE_BASELINE = nil

for i = 1, #arg do
    local a = arg[i]
    local v = a:match("^%-%-src=(.+)$")
    if v then SRC_DIR = v end
    v = a:match("^%-%-label=(.+)$")
    if v then LABEL = v end
    v = a:match("^%-%-tsv=(.+)$")
    if v then TSV_OUT = v end
    v = a:match("^%-%-frames=(%d+)$")
    if v then SIM_FRAMES = tonumber(v) or SIM_FRAMES end
    v = a:match("^%-%-calibration=(.+)$")
    if v then CALIB_PATH = v; USE_CALIB = true end
    if a == "--no-calibration" then USE_CALIB = false end
    v = a:match("^%-%-check=(.+)$")
    if v then CHECK_BASELINE = v end
    v = a:match("^%-%-write%-baseline=(.+)$")
    if v then WRITE_BASELINE = v end
end

-- Keep dev/ OFF package.path so src/init.lua's pcall(require, "kn_dev") NEVER loads
-- the in-game Dev Lab during production release benchmarks!
package.path = SRC_DIR .. "/?.lua;" .. package.path
local okJson, Json = pcall(dofile, scriptDir .. "/json_util.lua")
if not okJson then Json = nil end

-- High-resolution monotonic clock via LuaJIT FFI (nanosecond resolution on Linux).
local nowUs = function() return os.clock() * 1e6 end
local clockLabel = "os.clock"
do
    local okFfi, ffi = pcall(require, "ffi")
    if okFfi and ffi and (ffi.os == "Linux" or ffi.os == "OSX") then
        pcall(ffi.cdef, [[
            typedef struct { long tv_sec; long tv_nsec; } kn_suite_ts;
            int clock_gettime(int clk_id, kn_suite_ts *tp);
        ]])
        local clkId = (ffi.os == "Linux") and 1 or 6
        local okM, fn = pcall(function()
            local ts0 = ffi.new("kn_suite_ts[1]")
            local ts1 = ffi.new("kn_suite_ts[1]")
            if ffi.C.clock_gettime(clkId, ts0) ~= 0 then return nil end
            local s0, n0 = tonumber(ts0[0].tv_sec), tonumber(ts0[0].tv_nsec)
            return function()
                ffi.C.clock_gettime(clkId, ts1)
                return ((tonumber(ts1[0].tv_sec) - s0) * 1e6) + ((tonumber(ts1[0].tv_nsec) - n0) * 1e-3)
            end
        end)
        if okM and fn then
            nowUs = fn
            clockLabel = "clock_gettime(ns)"
        end
    end
end

-- Hardware-independent work counters (reset per scenario).
local M = {}
local function resetMetrics()
    M.sol_total = 0
    M.sol_bb = 0
    M.sol_cam = 0
    M.sol_player = 0
    M.sol_newobj = 0
    M.sol_gps_pts = 0
    M.sol_audio = 0
    M.ray_gnd = 0
    M.ray_qf_comb = 0
    M.ray_qf_static = 0
    M.ray_qf_dyn = 0
    M.ray_cg_static = 0
    M.ray_cg_veh = 0
    M.ray_cg_dyn = 0
    M.ray_los = 0
    M.ops_quad = 0
    M.ops_line = 0
    M.ops_tri = 0
    M.ops_rect = 0
    M.ops_rect_mc = 0
    M.ops_text = 0
    M.ops_other = 0
    M.imgui_begin = 0
end
resetMetrics()

local function totalOps()
    return M.ops_quad + M.ops_line + M.ops_tri + M.ops_rect + M.ops_rect_mc + M.ops_text + M.ops_other
end

local function totalOccRays()
    return M.ray_qf_comb + M.ray_qf_static + M.ray_qf_dyn
        + M.ray_cg_static + M.ray_cg_veh + M.ray_cg_dyn
end

local function totalRays()
    return M.ray_gnd + totalOccRays() + M.ray_los
end

-- Live LuaJIT trace-abort recorder (ONLY attached during post-measurement diagnostic pass
-- so jitUtil.funcinfo / string allocations NEVER contaminate timed lua_us or lua_gc_kb!).
local okJitUtil, jitUtil = pcall(require, "jit.util")
if not okJitUtil then jitUtil = nil end
local okJitVmdef, jitVmdef = pcall(require, "jit.vmdef")
if not okJitVmdef then jitVmdef = nil end

local jitAborts = 0
local jitSrcAborts = 0
local jitMockAborts = 0
local jitTraces = 0
local jitSrcAbortSites = {}
local jitMockAbortSites = {}
local jitSiteCache = setmetatable({}, { __mode = "k" })
local jitLastStartLabel = "?"

local function resetJitCounters()
    jitAborts = 0
    jitSrcAborts = 0
    jitMockAborts = 0
    jitTraces = 0
    jitSrcAbortSites = {}
    jitMockAbortSites = {}
    jitLastStartLabel = "?"
end

local function resolveJitSite(func, pc)
    if not func then return "?", false end
    local byPc = jitSiteCache[func]
    if not byPc then
        byPc = {}
        jitSiteCache[func] = byPc
    end
    local entry = byPc[pc]
    if not entry then
        local label = "?"
        local isMock = false
        if jitUtil and jitUtil.funcinfo then
            local info = jitUtil.funcinfo(func, pc)
            if info then
                local s = tostring(info.source or "?"):gsub("^@", "")
                local base = s:match("([^/\\]+)$") or s
                isMock = (base == "perf_suite.lua")
                label = base .. ":" .. tostring(info.currentline or info.linedefined or 0)
            end
        end
        entry = { label, isMock }
        byPc[pc] = entry
    end
    return entry[1], entry[2]
end

local function onJitTrace(what, tr, func, pc, otr, oex)
    if what == "start" then
        local startLabel = resolveJitSite(func, pc)
        jitLastStartLabel = startLabel
    elseif what == "stop" then
        jitTraces = jitTraces + 1
    elseif what == "abort" then
        jitAborts = jitAborts + 1
        local src, isMock = resolveJitSite(func, pc)
        local reason = tostring(otr)
        if jitVmdef and jitVmdef.traceerr and jitVmdef.traceerr[otr] then
            reason = tostring(jitVmdef.traceerr[otr])
            if oex ~= nil then
                reason = reason:gsub("%%s", tostring(oex)):gsub("%%d", tostring(oex))
            end
        elseif oex ~= nil then
            reason = reason .. ":" .. tostring(oex)
        end
        if isMock then
            jitMockAborts = jitMockAborts + 1
            local site = (jitLastStartLabel ~= "?" and jitLastStartLabel ~= src)
                and (jitLastStartLabel .. "->" .. src) or src
            local k = site .. " [" .. reason .. "]"
            jitMockAbortSites[k] = (jitMockAbortSites[k] or 0) + 1
        else
            jitSrcAborts = jitSrcAborts + 1
            local k = src .. " [" .. reason .. "]"
            jitSrcAbortSites[k] = (jitSrcAbortSites[k] or 0) + 1
        end
    end
end

local function setJitAttach(want)
    if not (jit and jit.attach) then return end
    if want then
        jit.attach(onJitTrace, "trace")
    else
        jit.attach(onJitTrace)
    end
end

-- Dynamic simulation environment controlled by each scenario.
local sim = {
    hasPlayer = true,
    isDriving = true,
    isFirstPerson = false,
    wrongWay = false,
    speed = 18.0,
    camX = 0.0, camY = -4.2, camZ = 2.0,
    camFwdX = 0.0, camFwdY = 1.0, camFwdZ = -0.05,
    playerX = 0.0, playerY = 0.0, playerZ = 0.0,
    vehX = 0.0, vehY = 0.0, vehZ = 0.0,
    hasRoute = true,
    rawPts = {},
    occPattern = true,
    carHullOcc = true,
    icInstalled = true,
}

-- Capture CET lifecycle hooks registered by src/init.lua.
local events = {}
local inputs = {}
_G.registerForEvent = function(name, fn) events[name] = fn end
_G.registerInput = function(id, _, fn) inputs[id] = fn end
_G.Observe = function() end
_G.Override = function() end
_G.spdlog = { info = function() end, warning = function() end, error = function() end }
_G.json = {
    encode = function() return "{}" end,
    decode = function() return {} end,
}
_G.IsDefined = function(x) return x ~= nil end
_G.NameToString = function(x) return tostring(x or "") end
_G.EnumInt = function(x) return tonumber(x) or 0 end
_G.CName = { new = function(s) return tostring(s) end }
_G.TweakDBID = { new = function(s) return tostring(s) end }
_G.Vector4 = {
    new = function(x, y, z, w)
        return { x = x or 0, y = y or 0, z = z or 0, w = w or 1 }
    end,
}
-- Pre-allocated mock scratch vectors & singleton objects so lua_gc_kb measures
-- ONLY KiroshiNav's own Lua allocations (zero mock-harness GC contamination).
local vCamPos = { x = 0, y = 0, z = 0, w = 1 }
local vCamFwd = { x = 0, y = 1, z = 0 }
local vCamRight = { x = 1, y = 0, z = 0 }
local vCamUp = { x = 0, y = 0.05, z = 0.9987 }
local vPlayerPos = { x = 0, y = 0, z = 0 }
local vVehPos = { x = 0, y = 0, z = 0 }
local vVehFwd = { x = 0, y = 1, z = 0 }
local vMappinPos = { x = 0, y = 100, z = 0 }
local rayHitPos = { x = 0, y = 0, z = 0 }
local rayHitNorm = { x = 0, y = 0, z = 1 }
local rayHitRes = { position = rayHitPos, normal = rayHitNorm }
local emptyPts = {}

_G.Transform = {
    new = function()
        local pos = { x = 0, y = 0, z = 0, w = 1 }
        return {
            position = pos,
            GetPosition = function()
                M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
                vCamPos.x, vCamPos.y, vCamPos.z = sim.camX, sim.camY, sim.camZ
                return vCamPos
            end,
        }
    end,
}
local bit = require("bit")
local qfMaskMap = { Static = 4, Dynamic = 8, Vehicle = 16, Destructible = 64, Terrain = 128 }
_G.QueryFilter = {
    ZERO = function()
        return { mask1 = 0, mask2 = 0 }
    end,
    AddGroup = function(grp)
        return { mask1 = 0, mask2 = qfMaskMap[tostring(grp)] or 0 }
    end,
}
_G.NewObject = function(cls)
    M.sol_total = M.sol_total + 1
    M.sol_newobj = M.sol_newobj + 1
    if cls == "QueryFilter" then
        return { groups = {} }
    elseif cls == "ImmersiveCyberware.Settings.ICSettings" then
        return { radar = true }
    end
    return {}
end
local mockRadarRecord = { StatType = function() return "RadarEquipped" end }
_G.TweakDB = {
    GetRecord = function(id)
        M.sol_total = M.sol_total + 1
        if sim.icInstalled and tostring(id):find("RadarEquipped") then
            return mockRadarRecord
        end
        return nil
    end,
}
_G.MappinUtils = { GetMappinsGroup = function() return nil end }
_G.GetDisplayResolution = function() return 2560, 1440 end

-- Enums stubbed cleanly.
_G.gamePSMVehicle = { Default = 0, Driving = 1, Combat = 2, Passenger = 3, Transition = 4, Turret = 5, DriverCombat = 6, Any = 7 }
_G.gamePSMVision = { Default = 0, Focus = 1 }
_G.gamePSMUpperBodyStates = { Default = 0, Aim = 6 }
_G.gamePSMLocomotionStates = { Default = 0, Crouch = 1, Sprint = 2, Jump = 3, Swim = 15 }
_G.gamePSMSwimming = { Surface = 1, Diving = 2 }
_G.gamePSMBodyCarrying = { Default = 0 }
_G.gamePSMLeftHandCyberware = { Default = 0 }
_G.gamePSMVehicleCamera = { Default = 0 }
_G.ImGuiCond = { Always = 1, FirstUseEver = 4 }
_G.ImGuiWindowFlags = setmetatable({}, { __index = function() return 0 end })

local bbDefs = {
    PlayerStateMachine = {
        Vehicle = "Vehicle", Vision = "Vision", SceneTier = "SceneTier",
        UpperBody = "UpperBody", Locomotion = "Locomotion", Swimming = "Swimming",
        IsUIZoomDevice = "IsUIZoomDevice", TakeOverControl = "TakeOverControl",
        Carrying = "Carrying",
    },
    UI_System = { IsInMenu = "IsInMenu" },
    PhotoMode = { IsActive = "IsActive" },
    UI_ActiveVehicleData = { VehPlayerStateData = "VehPlayerStateData" },
    UI_AutodriveData = { AutoDriveEnabled = "AutoDriveEnabled" },
    UI_Map = { IsMapOpened = "IsMapOpened" },
    UI_QuickSlotsData = { UIRadialContextRequest = "UIRadialContextRequest" },
    UI_ComDevice = { PhoneCallInformation = "PhoneCallInformation", ContactsActive = "ContactsActive" },
    UI_Notifications = {},
    Braindance = { IsActive = "IsActive" },
    FastTravel = { FastTravelStarted = "FastTravelStarted" },
}
_G.GetAllBlackboardDefs = function()
    M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
    return bbDefs
end

local function makeBB(name)
    return {
        GetInt = function(_, key)
            M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
            if key == "Vehicle" then return sim.isDriving and 1 or 0 end
            return 0
        end,
        GetBool = function(_, key)
            M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
            return false
        end,
        GetVariant = function(_, key)
            M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
            return nil
        end,
    }
end

local bbInstances = {}
local mockBBSystem = {
    Get = function(_, def)
        M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
        local k = tostring(def)
        if not bbInstances[k] then bbInstances[k] = makeBB(k) end
        return bbInstances[k]
    end,
}

local function evalRay(from, to, isGnd, hasStatic, hasVeh, staticOnly, dynamicOnly)
    -- Downward ground snap ray (vertical dx=dy=0, dz<0)
    if isGnd then
        rayHitPos.x, rayHitPos.y, rayHitPos.z = from.x, from.y, math.sin(from.y * 0.025) * 1.6
        rayHitNorm.x, rayHitNorm.y, rayHitNorm.z = 0, 0, 1
        return true, rayHitRes
    end
    -- Simulated 3PP own-car-hull occlusion on near segments (2..7.5m ahead)
    if sim.carHullOcc and (not sim.isFirstPerson) and hasVeh and (not staticOnly) then
        local relY = to.y - sim.playerY
        if relY >= 2.0 and relY <= 7.5 then
            rayHitPos.x, rayHitPos.y, rayHitPos.z = to.x, sim.playerY + 1.8, sim.playerZ + 0.9
            rayHitNorm.x, rayHitNorm.y, rayHitNorm.z = 0, -1, 0
            return true, rayHitRes
        end
    end
    -- Simulated static building/hill occlusion bands (~25% of route)
    if sim.occPattern and hasStatic and (not dynamicOnly) then
        local band = math.floor(to.y / 32.0)
        if (band % 4) == 2 then
            rayHitPos.x, rayHitPos.y, rayHitPos.z = to.x, to.y - 1.0, to.z
            rayHitNorm.x, rayHitNorm.y, rayHitNorm.z = 0, -1, 0
            return true, rayHitRes
        end
    end
    return false, nil
end

local mockQueries = {
    SyncRaycastByQueryFilter = function(_, from, to, filter, staticOnly, dynamicOnly)
        M.sol_total = M.sol_total + 1
        local isGnd = (to.x == from.x and to.y == from.y and to.z < from.z)
        if isGnd then
            M.ray_gnd = M.ray_gnd + 1
        elseif dynamicOnly then
            M.ray_qf_dyn = M.ray_qf_dyn + 1
        elseif staticOnly then
            M.ray_qf_static = M.ray_qf_static + 1
        else
            M.ray_qf_comb = M.ray_qf_comb + 1
        end
        local m2 = filter and filter.mask2 or 0
        local hasS = bit.band(m2, 132) ~= 0
        local hasV = bit.band(m2, 16) ~= 0
        return evalRay(from, to, isGnd, hasS, hasV, staticOnly, dynamicOnly)
    end,
    SyncRaycastByCollisionGroup = function(_, from, to, group, staticOnly, dynamicOnly)
        M.sol_total = M.sol_total + 1
        local isGnd = (to.x == from.x and to.y == from.y and to.z < from.z)
        local gs = tostring(group)
        if isGnd then
            M.ray_gnd = M.ray_gnd + 1
        elseif gs == "Static" then
            M.ray_cg_static = M.ray_cg_static + 1
        elseif gs == "Vehicle" then
            M.ray_cg_veh = M.ray_cg_veh + 1
        else
            M.ray_cg_dyn = M.ray_cg_dyn + 1
        end
        return evalRay(from, to, isGnd, gs == "Static", gs == "Vehicle", staticOnly, dynamicOnly)
    end,
}

local mockVehPS = {
    GetIsVehiclePoweredOn = function() M.sol_total = M.sol_total + 1; return true end,
}

local mockVehicle = {
    GetCurrentSpeed = function() M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1; return sim.speed end,
    GetWorldForward = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        vVehFwd.x, vVehFwd.y, vVehFwd.z = 0, sim.wrongWay and -1 or 1, 0
        return vVehFwd
    end,
    GetWorldPosition = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        vVehPos.x, vVehPos.y, vVehPos.z = sim.vehX, sim.vehY, sim.vehZ
        return vVehPos
    end,
    IsTurnedOn = function() M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1; return true end,
    GetVehiclePS = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        return mockVehPS
    end,
    GetEntityID = function() return 42 end,
}

local mockPsm = makeBB("PlayerStateMachine")
local mockPlayer = {
    GetWorldPosition = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        vPlayerPos.x, vPlayerPos.y, vPlayerPos.z = sim.playerX, sim.playerY, sim.playerZ
        return vPlayerPos
    end,
    GetMountedVehicle = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        return sim.isDriving and mockVehicle or nil
    end,
    GetPlayerStateMachineBlackboard = function()
        M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
        return mockPsm
    end,
    IsInCombat = function() M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1; return false end,
    IsAttached = function() M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1; return true end,
    IsReplacer = function() M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1; return false end,
    GetEntityID = function() M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1; return 1 end,
    GetCurrentGameplayRole = function() return 0 end,
    GetQuickSlotsManager = function() return nil end,
    GetHudManager = function() return nil end,
}

local mockCamSys = {
    GetActiveCameraWorldTransform = function(_, xform)
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        return true
    end,
    GetActiveCameraForward = function()
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        vCamFwd.x, vCamFwd.y, vCamFwd.z = sim.camFwdX, sim.camFwdY, sim.camFwdZ
        return vCamFwd
    end,
    GetActiveCameraRight = function()
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        local rx, ry = sim.camFwdY, -sim.camFwdX
        local l = math.sqrt(rx * rx + ry * ry)
        if l < 1e-4 then
            vCamRight.x, vCamRight.y, vCamRight.z = 1, 0, 0
        else
            vCamRight.x, vCamRight.y, vCamRight.z = rx / l, ry / l, 0
        end
        return vCamRight
    end,
    GetActiveCameraUp = function()
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        return vCamUp
    end,
    GetActiveCameraFOV = function()
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        return 80.0
    end,
    GetAspectRatio = function()
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        return 16.0 / 9.0
    end,
}

local mockVoicePool, mockVoiceIdx = {}, 0
for vi = 1, 8 do
    mockVoicePool[vi] = {
        pos = 0.05,
        Position = function(self) M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1; self.pos = self.pos + 0.016; return self.pos end,
        SetGain = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
        SetPitch = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
        Stop = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
    }
end

local mockAxl = {
    emitters = {},
    Has = function(_, name) M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1; return name == "kiroshinav_chip_osc2" end,
    HasEmitter = function(self, n) return self.emitters[n] == true end,
    CreateEmitter = function(self, n) M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1; self.emitters[n] = true end,
    MoveEmitter = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
    SetEmitterSpatial = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
    SetEmitterOcclusion = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
    SetEmitterReverb = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
    SetEmitterFilter = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
    PlayVoice = function()
        M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1
        mockVoiceIdx = (mockVoiceIdx % 8) + 1
        local v = mockVoicePool[mockVoiceIdx]
        v.pos = 0.05
        return v
    end,
    StopOn = function() M.sol_total = M.sol_total + 1; M.sol_audio = M.sol_audio + 1 end,
}

local mockGameTime = { Hours = function() return 13 end, Minutes = function() return 30 end }
local mockTime = {
    GetGameTime = function()
        M.sol_total = M.sol_total + 1
        return mockGameTime
    end,
}
_G.GameTime = { Hours = function() return 13 end, Minutes = function() return 30 end }

local mockStats = {
    GetStatValue = function() M.sol_total = M.sol_total + 1; return 1.0 end,
}
local mockContainer = { Get = function(_, name) if name == "AudioXL.AudioXLLua" then return mockAxl end end }
local mockSysReq = { IsPreGame = function() M.sol_total = M.sol_total + 1; return false end }
local mockVehSys = { IsPlayerInVehicle = function() return sim.isDriving end }
local mockQuests = { GetFactStr = function() M.sol_total = M.sol_total + 1; return 0 end }
local mockStatus = { HasStatusEffect = function() M.sol_total = M.sol_total + 1; return false end }
local mockMappinSys = {}
local mockRacing = { IsRaceInProgress = function() M.sol_total = M.sol_total + 1; return false end }
local mockPhoto = { IsPhotoModeActive = function() M.sol_total = M.sol_total + 1; return false end }
local mockWorldState = { ToggleNode = function() M.sol_total = M.sol_total + 1 end }

_G.Game = {
    GetPlayer = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        return sim.hasPlayer and mockPlayer or nil
    end,
    GetBlackboardSystem = function()
        M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
        return mockBBSystem
    end,
    GetCameraSystem = function()
        M.sol_total = M.sol_total + 1; M.sol_cam = M.sol_cam + 1
        return mockCamSys
    end,
    GetSpatialQueriesSystem = function()
        M.sol_total = M.sol_total + 1
        return mockQueries
    end,
    GetScriptableSystemsContainer = function()
        M.sol_total = M.sol_total + 1
        return mockContainer
    end,
    GetTimeSystem = function() M.sol_total = M.sol_total + 1; return mockTime end,
    GetStatsSystem = function() M.sol_total = M.sol_total + 1; return mockStats end,
    GetSystemRequestsHandler = function()
        M.sol_total = M.sol_total + 1
        return mockSysReq
    end,
    GetMountedVehicle = function()
        M.sol_total = M.sol_total + 1; M.sol_player = M.sol_player + 1
        return sim.isDriving and mockVehicle or nil
    end,
    GetVehicleSystem = function()
        M.sol_total = M.sol_total + 1
        return mockVehSys
    end,
    GetQuestsSystem = function()
        M.sol_total = M.sol_total + 1
        return mockQuests
    end,
    GetStatusEffectSystem = function()
        M.sol_total = M.sol_total + 1
        return mockStatus
    end,
    GetMappinSystem = function()
        M.sol_total = M.sol_total + 1
        return mockMappinSys
    end,
    GetRacingSystem = function()
        M.sol_total = M.sol_total + 1
        return mockRacing
    end,
    GetPhotoModeSystem = function()
        M.sol_total = M.sol_total + 1
        return mockPhoto
    end,
    GetWorldStateSystem = function()
        M.sol_total = M.sol_total + 1
        return mockWorldState
    end,
    GetAllBlackboardDefs = function()
        M.sol_total = M.sol_total + 1; M.sol_bb = M.sol_bb + 1
        return bbDefs
    end,
    IsEntityInInteriorArea = function() M.sol_total = M.sol_total + 1; return false end,
    IsSavingLocked = function() M.sol_total = M.sol_total + 1; return false, 0 end,
}
_G.VehicleComponent = {
    IsDriver = function() M.sol_total = M.sol_total + 1; return true end,
}
_G.StatusEffectSystem = {
    ObjectHasStatusEffectWithTag = function() M.sol_total = M.sol_total + 1; return false end,
}
_G.IsEntityInInteriorArea = function() M.sol_total = M.sol_total + 1; return false end

local mockMappin = {
    GetVariant = function() M.sol_total = M.sol_total + 1; return "CustomPositionVariant" end,
    GetWorldPosition = function()
        M.sol_total = M.sol_total + 1
        local last = sim.rawPts[#sim.rawPts]
        if last then
            vMappinPos.x, vMappinPos.y, vMappinPos.z = last.x, last.y, last.z
        else
            vMappinPos.x, vMappinPos.y, vMappinPos.z = 0, 100, 0
        end
        return vMappinPos
    end,
}

local mockBridgePoiInfo = {
    hasPin = true,
    variant = "CustomPositionVariant",
    widgetState = "None",
    posX = 0, posY = 100, posZ = 0,
}
local mockBridgeEmptyInfo = { hasPin = false }

local mmccProxy = setmetatable({
    GetPOIMappin = function() M.sol_total = M.sol_total + 1; return sim.hasRoute and mockMappin or nil end,
    GetQuestMappin = function() M.sol_total = M.sol_total + 1; return nil end,
    KiroshiNav_HasPOIMappin = function() M.sol_total = M.sol_total + 1; return sim.hasRoute == true end,
    KiroshiNav_HasQuestMappin = function() M.sol_total = M.sol_total + 1; return false end,
    KiroshiNav_GetMappinInfo = function(_, isPoi)
        M.sol_total = M.sol_total + 1
        if isPoi and sim.hasRoute then
            local last = sim.rawPts[#sim.rawPts]
            if last then
                mockBridgePoiInfo.posX, mockBridgePoiInfo.posY, mockBridgePoiInfo.posZ = last.x, last.y, last.z
            else
                mockBridgePoiInfo.posX, mockBridgePoiInfo.posY, mockBridgePoiInfo.posZ = 0, 100, 0
            end
            return mockBridgePoiInfo
        end
        return mockBridgeEmptyInfo
    end,
}, {
    __index = function(_, k)
        if k == "poiPoints" then
            M.sol_total = M.sol_total + 1
            if sim.hasRoute then
                M.sol_gps_pts = M.sol_gps_pts + #sim.rawPts
                return sim.rawPts
            end
            return emptyPts
        elseif k == "questPoints" then
            M.sol_total = M.sol_total + 1
            return emptyPts
        end
        return nil
    end,
})

local mockIwnInst = {
    poiState = "POI",
    questState = "",
    mmcc = mmccProxy,
}

_G.InWorldNavigation = {
    GetInstance = function()
        M.sol_total = M.sol_total + 1
        return mockIwnInst
    end,
}

local dummyList = {}
_G.ImGui = setmetatable({
    Begin = function() M.imgui_begin = M.imgui_begin + 1; return true end,
    End = function() end,
    SetNextWindowPos = function() end,
    SetNextWindowSize = function() end,
    GetWindowDrawList = function() return dummyList end,
    GetBackgroundDrawList = function() return dummyList end,
    ImDrawListAddQuadFilled = function() M.ops_quad = M.ops_quad + 1 end,
    ImDrawListAddLine = function() M.ops_line = M.ops_line + 1 end,
    ImDrawListAddTriangleFilled = function() M.ops_tri = M.ops_tri + 1 end,
    ImDrawListAddRectFilled = function() M.ops_rect = M.ops_rect + 1 end,
    ImDrawListAddRectFilledMultiColor = function() M.ops_rect_mc = M.ops_rect_mc + 1 end,
    ImDrawListAddText = function() M.ops_text = M.ops_text + 1 end,
    ImDrawListAddRect = function() M.ops_other = M.ops_other + 1 end,
    ImDrawListAddCircleFilled = function() M.ops_other = M.ops_other + 1 end,
    ImDrawListAddCircle = function() M.ops_other = M.ops_other + 1 end,
    CalcTextSize = function(s) return #tostring(s) * 9.0, 18.0 end,
    GetFontSize = function() return 18.0 end,
}, {
    __index = function() return function() end end,
})

-- Route builders.
local function buildDrivingRaw()
    local pts = {}
    local function add(x, y)
        pts[#pts + 1] = { x = x, y = y, z = math.sin(y * 0.025) * 1.6 }
    end
    for y = -15, 95, 11 do add(0, y) end
    -- 90-deg left at ~100m, S-bend, then straightaway
    add(-8, 108); add(-22, 114); add(-42, 116); add(-65, 116); add(-85, 116)
    add(-100, 128); add(-104, 146); add(-96, 164); add(-108, 182); add(-128, 192)
    for x = -148, -220, -14 do add(x, 194) end
    return pts
end

local function buildWalkingRaw()
    local pts = {}
    local function add(x, y, z) pts[#pts + 1] = { x = x, y = y, z = z } end
    for y = -3, 21, 3 do add(0, y, 0) end
    add(-5, 25, 0); add(-12, 25, 0); add(-18, 29, 1.5); add(-20, 37, 3.6); add(-20, 52, 3.6)
    add(-10, 58, 3.6); add(2, 62, 3.6)
    return pts
end

-- Intercept Config.load so scenarios can mutate the live cfg owned by init.lua.
local Config = require("config")
local Profiles = require("profiles")
local liveCfg = nil
local origConfigLoad = Config.load
Config.load = function()
    liveCfg = Config.deepCopy(Config.DEFAULTS)
    return liveCfg
end
Config.save = function() end

-- Load real modules + init.lua.
local World = require("world")
local Route = require("route")
local Render = require("render")
local Callouts = require("callouts")
require("init")
local okPerfMod, PerfMod = pcall(require, "perf")
if okPerfMod and type(PerfMod) == "table" then
    assert(PerfMod.dev == nil, "perf_suite must measure release src/ without kn_dev loaded")
end
if events.onInit then events.onInit() end

local function setPreset(drivingName, walkingName)
    if not liveCfg then return end
    local fresh = Config.deepCopy(Config.DEFAULTS)
    for k in pairs(liveCfg) do liveCfg[k] = nil end
    for k, v in pairs(fresh) do liveCfg[k] = v end
    if drivingName then
        for _, p in ipairs(Profiles.list("driving", nil)) do
            if p.name == drivingName then Profiles.apply("driving", p, liveCfg) end
        end
    end
    if walkingName then
        for _, p in ipairs(Profiles.list("walking", nil)) do
            if p.name == walkingName then Profiles.apply("walking", p, liveCfg) end
        end
    end
end

local function applySimCamera(f, opts)
    local isDrv = sim.isDriving
    local baseY = isDrv and 68.0 or 12.0 -- ~32m ahead of 90-deg left turn (ground chevrons & floating icon active!)
    if opts.posY then baseY = opts.posY end
    local stepY = 0.0
    if type(opts.advance) == "number" then
        stepY = opts.advance
    elseif opts.advance == true then
        stepY = 0.025
    end
    sim.playerX = 0.0
    sim.playerY = baseY + f * stepY
    sim.playerZ = isDrv and (math.sin(sim.playerY * 0.025) * 1.6) or 0.0
    sim.vehX, sim.vehY, sim.vehZ = sim.playerX, sim.playerY, sim.playerZ
    if sim.isFirstPerson then
        sim.camX = sim.playerX
        sim.camY = sim.playerY + 0.1
        sim.camZ = sim.playerZ + (isDrv and 1.15 or 1.65)
    else
        sim.camX = sim.playerX
        sim.camY = sim.playerY - (sim.wrongWay and -4.2 or 4.2)
        sim.camZ = sim.playerZ + 2.0
    end
    -- Slight realistic camera pan so adaptive occlusion does not falsely freeze.
    local yaw = opts.pan and (math.sin(f * 0.07) * 0.09) or 0.0
    if sim.wrongWay then
        sim.camFwdX = math.sin(yaw)
        sim.camFwdY = -math.cos(yaw)
    else
        sim.camFwdX = math.sin(yaw)
        sim.camFwdY = math.cos(yaw)
    end
    sim.camFwdZ = -0.06
end

-- Native cost constants (loaded from dev/calibration.json when available, else defaults).
local MODEL_9850 = { rayUs = 6.5, solUs = 0.55, opUs = 0.85, solGcB = 260, rayGcB = 200 }
local MODEL_MID  = { rayUs = 18.0, solUs = 1.70, opUs = 2.40, luaScale = 3.0 }
local calibSource = "defaults"
if USE_CALIB and Json and CALIB_PATH then
    local cf = io.open(CALIB_PATH, "r")
    if cf then
        local okC, cal = pcall(Json.decode, cf:read("*a"))
        cf:close()
        if okC and type(cal) == "table" then
            if type(cal.rayUs) == "number" then MODEL_9850.rayUs = cal.rayUs end
            if type(cal.solUs) == "number" then MODEL_9850.solUs = cal.solUs end
            if type(cal.opUs) == "number" then MODEL_9850.opUs = cal.opUs end
            if type(cal.solGcB) == "number" then MODEL_9850.solGcB = cal.solGcB end
            if type(cal.rayGcB) == "number" then MODEL_9850.rayGcB = cal.rayGcB end
            local scale = tonumber(cal.midCpuScale) or 3.0
            MODEL_MID.rayUs = MODEL_9850.rayUs * scale
            MODEL_MID.solUs = MODEL_9850.solUs * scale
            MODEL_MID.opUs = MODEL_9850.opUs * scale
            MODEL_MID.luaScale = scale
            calibSource = cal.source or CALIB_PATH
        end
    end
end

local results = {}

local function resetBetweenScenarios()
    -- Clear cached route, fadeRoute, occlusionMap, and drain any active pulse waves (>3.0s)
    -- so previous scenarios never leak state into the next scenario.
    sim.hasPlayer = false
    sim.hasRoute = false
    sim.rawPts = {}
    for _ = 1, 8 do
        events.onUpdate(0.45)
    end
    -- Flush JIT compiled traces & blacklists so scenario results are order-independent.
    if jit and jit.flush then
        jit.flush()
    end
end

local function runSimScenario(id, opts)
    resetBetweenScenarios()

    sim.hasPlayer = (opts.hasPlayer ~= false)
    sim.isDriving = (opts.isDriving ~= false)
    sim.isFirstPerson = (opts.isFirstPerson == true)
    sim.wrongWay = (opts.wrongWay == true)
    sim.speed = opts.speed or (sim.isDriving and 18.0 or 3.2)
    sim.hasRoute = (opts.hasRoute ~= false)
    sim.occPattern = (opts.occPattern ~= false)
    sim.carHullOcc = (opts.carHullOcc ~= false)
    sim.icInstalled = (opts.icInstalled ~= false)
    sim.rawPts = sim.hasRoute and (sim.isDriving and buildDrivingRaw() or buildWalkingRaw()) or {}

    setPreset(opts.drivingPreset or "Default", opts.walkingPreset or "Default")
    if opts.cfgPatch then opts.cfgPatch(liveCfg) end
    if World.resetImmersiveCyberwareCache then World.resetImmersiveCyberwareCache() end

    local nFrames = opts.frames or SIM_FRAMES
    local warm = opts.warmup or 90

    -- Pre-build alternate rawPts for rebuild stress outside the timed loop so harness
    -- route generation does not pollute lua_gc_kb.
    local altRawA, altRawB = nil, nil
    if opts.forceRebuildEvery then
        altRawA = sim.isDriving and buildDrivingRaw() or buildWalkingRaw()
        altRawB = sim.isDriving and buildDrivingRaw() or buildWalkingRaw()
        altRawA[#altRawA].x = altRawA[#altRawA].x + 40.0
        altRawB[#altRawB].x = altRawB[#altRawB].x - 40.0
    end

    -- Warmup (settles fade-in visAlpha -> 1.0, builds initial route, settles JIT traces).
    for f = 1, warm do
        applySimCamera(f, opts)
        if opts.pulseEvery and (f % opts.pulseEvery == 1) and inputs.kiroshi_nav_pulse then
            inputs.kiroshi_nav_pulse(true)
        end
        events.onUpdate(0.016)
        events.onDraw()
    end

    -- Pass 1 (Timed + Work Counters, JIT in current VM state, ZERO jit.attach bias).
    collectgarbage("collect")
    collectgarbage("collect")
    collectgarbage("stop")
    resetMetrics()

    local t0 = nowUs()
    for f = 1, nFrames do
        applySimCamera(warm + f, opts)
        if opts.pulseEvery and (f % opts.pulseEvery == 1) and inputs.kiroshi_nav_pulse then
            inputs.kiroshi_nav_pulse(true)
        end
        if opts.forceRebuildEvery and (f % opts.forceRebuildEvery == 1) then
            sim.rawPts = (f % 2 == 0) and altRawA or altRawB
        end
        events.onUpdate(0.016)
        events.onDraw()
    end
    local dtUs = nowUs() - t0
    collectgarbage("restart")

    -- Snapshot deterministic work counters BEFORE diagnostic passes!
    local luaUs = dtUs / nFrames
    local opsF = totalOps() / nFrames
    local opsQuadF = M.ops_quad / nFrames
    local opsLineF = M.ops_line / nFrames
    local opsTriF = M.ops_tri / nFrames
    local opsRectF = M.ops_rect / nFrames
    local opsRmcF = M.ops_rect_mc / nFrames
    local opsTxtF = M.ops_text / nFrames
    local raysF = totalRays() / nFrames
    local occRaysF = totalOccRays() / nFrames
    local gndRaysF = M.ray_gnd / nFrames
    local solF = M.sol_total / nFrames
    local icNewF = M.sol_newobj / nFrames
    local gpsPtsF = M.sol_gps_pts / nFrames

    -- Pass 2 (Post-measurement JIT-abort probe on the live warmed JIT state from Pass 1,
    -- completely isolated from lua_us/lua_gc_kb/counters).
    local wasJitOn = (jit and jit.status and jit.status()) == true
    resetJitCounters()
    if wasJitOn then
        local diagFrames = math.min(60, nFrames)
        setJitAttach(true)
        for f = 1, diagFrames do
            applySimCamera(warm + nFrames + f, opts)
            if opts.pulseEvery and (f % opts.pulseEvery == 1) and inputs.kiroshi_nav_pulse then
                inputs.kiroshi_nav_pulse(true)
            end
            events.onUpdate(0.016)
            events.onDraw()
        end
        setJitAttach(false)
        assert(jitAborts == jitSrcAborts + jitMockAborts, "JIT abort split mismatch")
        local scale100 = 100.0 / math.max(1, diagFrames)
        jitSrcAborts = math.floor(jitSrcAborts * scale100 + 0.5)
        jitMockAborts = math.floor(jitMockAborts * scale100 + 0.5)
        jitAborts = jitSrcAborts + jitMockAborts
        for k, v in pairs(jitSrcAbortSites) do
            jitSrcAbortSites[k] = math.floor(v * scale100 + 0.5)
        end
        for k, v in pairs(jitMockAbortSites) do
            jitMockAbortSites[k] = math.floor(v * scale100 + 0.5)
        end
    end

    -- Pass 3 (Pure deterministic Lua allocation + interpreter CPU time: disable AND flush JIT so
    -- neither compiler IR buffers nor ASLR-sensitive trace-abort luck pollute lua_gc_kb or interp_us).
    if wasJitOn then
        if jit.off then jit.off() end
        if jit.flush then jit.flush() end
    end
    local gcFrames = math.min(60, nFrames)
    collectgarbage("collect")
    collectgarbage("collect")
    local gcBefore = collectgarbage("count")
    collectgarbage("stop")
    local it0 = nowUs()
    for f = 1, gcFrames do
        applySimCamera(warm + f, opts)
        if opts.pulseEvery and (f % opts.pulseEvery == 1) and inputs.kiroshi_nav_pulse then
            inputs.kiroshi_nav_pulse(true)
        end
        if opts.forceRebuildEvery and (f % opts.forceRebuildEvery == 1) then
            sim.rawPts = (f % 2 == 0) and altRawA or altRawB
        end
        events.onUpdate(0.016)
        events.onDraw()
    end
    local interpUs = (nowUs() - it0) / gcFrames
    local gcAfter = collectgarbage("count")
    collectgarbage("restart")
    if wasJitOn and jit.on then jit.on() end
    local luaGcKb = math.max(0.0, (gcAfter - gcBefore) / gcFrames)

    local est9850Us = luaUs + raysF * MODEL_9850.rayUs + solF * MODEL_9850.solUs + opsF * MODEL_9850.opUs
    local estMidMs = (luaUs * MODEL_MID.luaScale + raysF * MODEL_MID.rayUs + solF * MODEL_MID.solUs + opsF * MODEL_MID.opUs) * 0.001
    local estTotGcKb = luaGcKb + (solF * MODEL_9850.solGcB + raysF * MODEL_9850.rayGcB) / 1024.0

    local topSrcAbort, topSrcCnt = "-", 0
    for k, v in pairs(jitSrcAbortSites) do
        if v > topSrcCnt then topSrcCnt, topSrcAbort = v, k end
    end
    local topMockAbort, topMockCnt = "-", 0
    for k, v in pairs(jitMockAbortSites) do
        if v > topMockCnt then topMockCnt, topMockAbort = v, k end
    end

    local row = {
        id = id,
        n = nFrames,
        lua_us = luaUs,
        interp_us = interpUs,
        lua_gc_kb = luaGcKb,
        est_gc_kb = estTotGcKb,
        ops = opsF,
        ops_quad = opsQuadF,
        ops_line = opsLineF,
        ops_tri = opsTriF,
        ops_rect = opsRectF,
        ops_rmc = opsRmcF,
        ops_txt = opsTxtF,
        rays = raysF,
        occ_rays = occRaysF,
        gnd_rays = gndRaysF,
        sol = solF,
        ic_new = icNewF,
        gps_pts = gpsPtsF,
        aborts = jitAborts,
        src_aborts = jitSrcAborts,
        mock_aborts = jitMockAborts,
        top_src_abort = topSrcAbort,
        top_src_cnt = topSrcCnt,
        top_mock_abort = topMockAbort,
        top_mock_cnt = topMockCnt,
        est_9850_us = est9850Us,
        est_mid_ms = estMidMs,
    }
    results[#results + 1] = row
end

-- Execute realistic full-frame scenarios.
runSimScenario("S01_HIDDEN_NO_PLAYER", {
    hasPlayer = false, hasRoute = false,
})
runSimScenario("S02_IDLE_NO_ROUTE", {
    isDriving = true, hasRoute = false, pan = true,
})
runSimScenario("S03_DRV3PP_DEFAULT_IDLE", {
    isDriving = true, drivingPreset = "Default", pan = true, advance = true,
    cfgPatch = function(c) c.pulse.intermittentEnabled = false end,
})
runSimScenario("S04_DRV3PP_DEFAULT_PULSE", {
    isDriving = true, drivingPreset = "Default", pan = true, advance = true, pulseEvery = 40,
})
runSimScenario("S05_DRV3PP_WIDE_GLOW", {
    isDriving = true, drivingPreset = "Wide Glow", pan = true, advance = true, pulseEvery = 50,
})
runSimScenario("S06_DRV1PP_WIDE_GLOW", {
    isDriving = true, isFirstPerson = true, drivingPreset = "Wide Glow", pan = true, advance = true, pulseEvery = 50,
})
runSimScenario("S07_DRV3PP_HEAVY_RAILS", {
    isDriving = true, drivingPreset = "Heavy Rails", pan = true, advance = true, pulseEvery = 50,
})
runSimScenario("S08_DRV3PP_JELLYFISH", {
    isDriving = true, drivingPreset = "Ridiculous Jellyfish", pan = true, advance = true, pulseEvery = 50,
})
runSimScenario("S09_DRV3PP_FRAMED_TURNS", {
    isDriving = true, drivingPreset = "Framed Turns", pan = true, advance = true,
    cfgPatch = function(c) c.pulse.intermittentEnabled = false end,
})
runSimScenario("S10_DRV3PP_FLOAT_ICON", {
    isDriving = true, drivingPreset = "Default", pan = true, advance = true,
    cfgPatch = function(c)
        c.pulse.intermittentEnabled = false
        c.driving.calloutStyle = "icon"
        c.driving.calloutLuminosity = 1.0
    end,
})
runSimScenario("S10B_DRV3PP_GROUND_CHEV", {
    isDriving = true, drivingPreset = "Default", pan = true, posY = 82.0, advance = 0.02,
    cfgPatch = function(c)
        c.pulse.intermittentEnabled = false
        c.driving.calloutStyle = "ground"
        c.driving.calloutLuminosity = 1.0
    end,
})
runSimScenario("S11_DRV3PP_UTURN_HUD", {
    isDriving = true, drivingPreset = "Default", wrongWay = true, pan = false,
    posY = 85.0, advance = -0.22, speed = 14.0,
    warmup = 90, frames = 240,
    cfgPatch = function(c)
        c.pulse.intermittentEnabled = false
        c.uTurnDelay = 0.05
        c.uTurnSuppressWhenClosing = false
    end,
})
runSimScenario("S12_WALK_WIDE_GLOW", {
    isDriving = false, isFirstPerson = true, walkingPreset = "Wide Glow",
    pan = true, advance = true, pulseEvery = 45, posY = 6.0,
})
runSimScenario("S13_DRV_REBUILD_STRESS", {
    isDriving = true, drivingPreset = "Wide Glow", pan = true, advance = false,
    frames = 240, forceRebuildEvery = 15,
})

-- Print report.
print("==============================================================================================================================")
print(string.format("KiroshiNav Out-of-Game Perf Suite | label=%s | src=%s | clock=%s | jit=%s | calib=%s",
    LABEL, SRC_DIR, clockLabel, (jit and jit.status and (jit.status() and "ON" or "OFF") or "?"), calibSource))
print("==============================================================================================================================")
print(string.format(
    "%-24s %7s %7s %7s %6s %5s %5s %6s %5s %5s %7s %7s %6s",
    "SCENARIO", "lua_us", "luaGC", "estGC", "ops", "rays", "occR", "sol2", "sAbrt", "mAbrt", "9850us", "mid_ms", "60f%"
))
print(string.rep("-", 132))
for _, r in ipairs(results) do
    print(string.format(
        "%-24s %7.1f %6.2fK %6.2fK %6.0f %5.1f %5.1f %6.1f %5d %5d %7.0f %7.2f %5.1f%%",
        r.id, r.lua_us, r.lua_gc_kb, r.est_gc_kb, r.ops, r.rays, r.occ_rays,
        r.sol, r.src_aborts, r.mock_aborts, r.est_9850_us, r.est_mid_ms, (r.est_mid_ms / 16.667) * 100.0
    ))
end

print("")
print("DrawOp Primitive Breakdown (mean/frame) & JIT Aborts per 100f (src vs mock):")
print(string.format("%-24s %6s %6s %6s %6s %6s %6s | %s",
    "SCENARIO", "quad", "line", "tri", "rect", "rectMC", "text", "top src abort  [| top mock abort]"))
print(string.rep("-", 132))
for _, r in ipairs(results) do
    if r.ops > 0 or r.aborts > 0 then
        local srcStr = (r.src_aborts > 0)
            and string.format("src=%d (%dx %s)", r.src_aborts, r.top_src_cnt, r.top_src_abort)
            or "src=0"
        if r.mock_aborts > 0 then
            srcStr = srcStr .. string.format(" | mock=%d (%dx %s)", r.mock_aborts, r.top_mock_cnt, r.top_mock_abort)
        end
        print(string.format("%-24s %6.0f %6.0f %6.0f %6.0f %6.0f %6.0f | %s",
            r.id, r.ops_quad, r.ops_line, r.ops_tri, r.ops_rect, r.ops_rmc, r.ops_txt,
            srcStr))
    end
end

if TSV_OUT then
    local f = assert(io.open(TSV_OUT, "w"))
    f:write("id\tlua_us\tlua_gc_kb\test_gc_kb\tops\tops_quad\tops_line\tops_tri\tops_rect\tops_rmc\tops_txt\trays\tocc_rays\tgnd_rays\tsol\tic_new\tgps_pts\taborts\tsrc_aborts\tmock_aborts\test_9850_us\test_mid_ms\n")
    for _, r in ipairs(results) do
        f:write(string.format(
            "%s\t%.3f\t%.4f\t%.4f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\t%.3f\t%.3f\t%.3f\t%.2f\t%.4f\t%.2f\t%d\t%d\t%d\t%.2f\t%.4f\n",
            r.id, r.lua_us, r.lua_gc_kb, r.est_gc_kb,
            r.ops, r.ops_quad, r.ops_line, r.ops_tri, r.ops_rect, r.ops_rmc, r.ops_txt,
            r.rays, r.occ_rays, r.gnd_rays, r.sol, r.ic_new, r.gps_pts, r.aborts, r.src_aborts, r.mock_aborts,
            r.est_9850_us, r.est_mid_ms
        ))
    end
    f:close()
end

if WRITE_BASELINE then
    assert(Json, "json_util.lua required for --write-baseline")
    local scenarios = {}
    for _, r in ipairs(results) do
        scenarios[r.id] = {
            ops = math.floor(r.ops * 100 + 0.5) / 100,
            rays = math.floor(r.rays * 100 + 0.5) / 100,
            sol = math.floor(r.sol * 100 + 0.5) / 100,
            lua_gc_kb = math.floor(r.lua_gc_kb * 1000 + 0.5) / 1000,
            interp_us = math.floor(r.interp_us * 10 + 0.5) / 10,
            lua_us = math.floor(r.lua_us * 10 + 0.5) / 10,
            aborts = r.aborts,
            est_mid_ms = math.floor(r.est_mid_ms * 1000 + 0.5) / 1000,
        }
    end
    local doc = {
        format = "kiroshinav_perf_baseline_v1",
        frames = SIM_FRAMES,
        tolerances = {
            ops_pct = 5.0,
            rays_pct = 5.0,
            sol_pct = 5.0,
            lua_gc_pct = 8.0,
            lua_gc_abs_kb = 0.5,
            interp_us_pct = 25.0,
            interp_us_abs_us = 60.0,
        },
        scenarios = scenarios,
    }
    local bf = assert(io.open(WRITE_BASELINE, "w"))
    bf:write(Json.encode(doc, true) .. "\n")
    bf:close()
    print("\nWrote perf limits baseline -> " .. WRITE_BASELINE)
end

if CHECK_BASELINE then
    assert(Json, "json_util.lua required for --check")
    local bf, err = io.open(CHECK_BASELINE, "r")
    if not bf then
        io.stderr:write("error: cannot open baseline " .. CHECK_BASELINE .. ": " .. tostring(err) .. "\n")
        os.exit(1)
    end
    local doc = Json.decode(bf:read("*a"))
    bf:close()
    local tol = doc.tolerances or {}
    local opsPct = tol.ops_pct or 5.0
    local raysPct = tol.rays_pct or 5.0
    local solPct = tol.sol_pct or 5.0
    local gcPct = tol.lua_gc_pct or 8.0
    local gcAbs = tol.lua_gc_abs_kb or 0.5
    local interpPct = tol.interp_us_pct or 25.0
    local interpAbs = tol.interp_us_abs_us or 60.0

    local failures = {}
    local function checkLimit(id, metric, cur, base, pct, absFloor)
        if base == nil then return end
        local limit = base * (1.0 + pct * 0.01) + (absFloor or 0.0)
        if cur > limit + 1e-6 then
            failures[#failures + 1] = string.format("%s.%s = %.2f > limit %.2f (base=%.2f, +%.0f%%)",
                id, metric, cur, limit, base, pct)
        end
    end

    for _, r in ipairs(results) do
        local b = doc.scenarios and doc.scenarios[r.id]
        if b then
            checkLimit(r.id, "ops", r.ops, b.ops, opsPct, 1.0)
            checkLimit(r.id, "rays", r.rays, b.rays, raysPct, 0.5)
            checkLimit(r.id, "sol", r.sol, b.sol, solPct, 1.0)
            checkLimit(r.id, "lua_gc_kb", r.lua_gc_kb, b.lua_gc_kb, gcPct, gcAbs)
            checkLimit(r.id, "interp_us", r.interp_us, b.interp_us, interpPct, interpAbs)
        end
    end

    print("")
    if #failures > 0 then
        io.stderr:write("PERF_CHECK_FAILED (" .. #failures .. " regressions vs " .. CHECK_BASELINE .. "):\n")
        for _, msg in ipairs(failures) do
            io.stderr:write("  - " .. msg .. "\n")
        end
        os.exit(1)
    else
        print("PERF_CHECK_OK: all " .. #results .. " scenarios within saved perf limits (" .. CHECK_BASELINE .. ")")
    end
end

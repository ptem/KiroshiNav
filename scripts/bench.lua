#!/usr/bin/env luajit
-- Offline LuaJIT 2.1 microbenchmark, GC allocation profiler, and JIT trace-abort audit.
-- Measures pure-Lua CPU cost, exact KB allocated per call, raycast counts, and ImDrawList counts.
-- Note: C++ PhysX raycast latency and ImGui GPU/C++ submission cost can only be measured in-game via src/perf.lua.
-- Usage: luajit scripts/bench.lua [--jit-v]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
local SRC_DIR = scriptDir .. "/../src"
package.path = SRC_DIR .. "/?.lua;" .. package.path

local wantJitV = false
for i = 1, #arg do
    if arg[i] == "--jit-v" then wantJitV = true end
end

-- Stub CET globals before requiring modules.
_G.spdlog = { info = function() end, warning = function() end, error = function() end }
_G.json = { encode = function() return "{}" end, decode = function() return {} end }
_G.IsDefined = function(x) return x ~= nil end
_G.NameToString = function(x) return tostring(x or "") end
_G.Vector4 = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
_G.Transform = { new = function() return { GetPosition = function() return { x = 0, y = 0, z = 1.6 } end } end }
_G.MappinUtils = { GetMappinsGroup = function() return nil end }

local mockDrawOps = 0
local mockRayCalls = { Static = 0, Vehicle = 0, Dynamic = 0 }
local mockOccPattern = false

local mockQueries = {
    SyncRaycastByCollisionGroup = function(_, from, to, group)
        mockRayCalls[group] = (mockRayCalls[group] or 0) + 1
        -- Downward ground snap ray: almost vertical (dx=dy=0, dz < 0)
        local dx = to.x - from.x
        local dy = to.y - from.y
        local dz = to.z - from.z
        if dx == 0.0 and dy == 0.0 and dz < 0.0 then
            local gz = math.sin(from.y * 0.025) * 1.6
            return true, { position = { x = from.x, y = from.y, z = gz }, normal = { x = 0, y = 0, z = 1 } }
        end
        -- Occlusion rays: simulate ~25% occluded bands along Y to trigger bisection work
        if mockOccPattern and group == "Static" then
            local band = math.floor(to.y / 32.0)
            if (band % 4) == 2 then
                return true, { position = { x = to.x, y = to.y, z = to.z }, normal = { x = 0, y = -1, z = 0 } }
            end
        end
        return false, nil
    end,
}

local rawRoutePts = {}
local mockMappin = {
    GetVariant = function() return "CustomPositionVariant" end,
    GetWorldPosition = function()
        local last = rawRoutePts[#rawRoutePts]
        return { x = last.x, y = last.y, z = last.z }
    end,
}

_G.InWorldNavigation = {
    GetInstance = function()
        return {
            poiState = "POI",
            questState = "",
            mmcc = {
                poiPoints = rawRoutePts,
                questPoints = {},
                GetPOIMappin = function() return mockMappin end,
                GetQuestMappin = function() return nil end,
                KiroshiNav_HasPOIMappin = function() return true end,
                KiroshiNav_HasQuestMappin = function() return false end,
                KiroshiNav_GetMappinInfo = function(_, isPoi)
                    if not isPoi then return { hasPin = false } end
                    local last = rawRoutePts[#rawRoutePts]
                    return {
                        hasPin = true,
                        variant = "CustomPositionVariant",
                        widgetState = "None",
                        posX = last and last.x or 0,
                        posY = last and last.y or 0,
                        posZ = last and last.z or 0,
                    }
                end,
            },
        }
    end,
}

local mockAxlVoices = {}
local mockAxl = {
    emitters = {},
    Has = function(_, name) return name == "kiroshinav_chip_osc2" end,
    HasEmitter = function(self, n) return self.emitters[n] == true end,
    CreateEmitter = function(self, n) self.emitters[n] = true end,
    MoveEmitter = function() end,
    SetEmitterSpatial = function() end,
    SetEmitterOcclusion = function() end,
    SetEmitterReverb = function() end,
    SetEmitterFilter = function() end,
    PlayVoice = function()
        local v = {
            pos = 0.05,
            Position = function(self) self.pos = self.pos + 0.016; return self.pos end,
            SetGain = function() end,
            SetPitch = function() end,
            Stop = function() end,
        }
        mockAxlVoices[#mockAxlVoices + 1] = v
        return v
    end,
    StopOn = function() end,
}

_G.Game = {
    GetSpatialQueriesSystem = function() return mockQueries end,
    GetScriptableSystemsContainer = function()
        return { Get = function(_, name) if name == "AudioXL.AudioXLLua" then return mockAxl end end }
    end,
    GetCameraSystem = function()
        return {
            GetActiveCameraWorldTransform = function() return true end,
            GetActiveCameraForward = function() return { x = 0, y = 1, z = 0 } end,
            GetActiveCameraRight = function() return { x = 1, y = 0, z = 0 } end,
            GetActiveCameraUp = function() return { x = 0, y = 0, z = 1 } end,
            GetActiveCameraFOV = function() return 80.0 end,
            GetAspectRatio = function() return 16.0 / 9.0 end,
        }
    end,
}
_G.GetDisplayResolution = function() return 2560, 1440 end

local function noopDraw() mockDrawOps = mockDrawOps + 1 end
_G.ImGui = setmetatable({
    ImDrawListAddRectFilled = noopDraw,
    ImDrawListAddRectFilledMultiColor = noopDraw,
    ImDrawListAddRect = noopDraw,
    ImDrawListAddLine = noopDraw,
    ImDrawListAddQuadFilled = noopDraw,
    ImDrawListAddTriangleFilled = noopDraw,
    ImDrawListAddCircleFilled = noopDraw,
    ImDrawListAddCircle = noopDraw,
    ImDrawListAddText = noopDraw,
    CalcTextSize = function(s) return #s * 9.0, 18.0 end,
    GetFontSize = function() return 18.0 end,
}, {
    __index = function() return function() end end,
})

local Config = require("config")
local Profiles = require("profiles")
local Perf = require("perf")
local World = require("world")
local Route = require("route")
local Render = require("render")
local Callouts = require("callouts")
local Audio = require("audio")

-- Build a realistic ~380m Night City driving route (straightaway -> 90-deg left -> S-bend -> 90-deg right)
local function buildDrivingRaw()
    local pts = {}
    local function add(x, y)
        pts[#pts + 1] = { x = x, y = y, z = math.sin(y * 0.025) * 1.6 }
    end
    for y = -15, 110, 12 do add(0, y) end
    add(-8, 122); add(-22, 128); add(-42, 130); add(-65, 130); add(-85, 130)
    -- S-bend
    add(-100, 142); add(-104, 160); add(-96, 178); add(-108, 196); add(-128, 206)
    -- Final straight
    for x = -148, -220, -14 do add(x, 208) end
    return pts
end

-- Build a realistic ~85m walking route with tight corners and stairs
local function buildWalkingRaw()
    local pts = {}
    local function add(x, y, z) pts[#pts + 1] = { x = x, y = y, z = z } end
    for y = -4, 24, 4 do add(0, y, 0) end
    add(-6, 28, 0); add(-14, 28, 0); add(-20, 32, 1.5); add(-22, 40, 3.6); add(-22, 52, 3.6)
    add(-12, 58, 3.6); add(0, 62, 3.6)
    return pts
end

local viewDrv = {
    origin = { x = 0, y = -3.5, z = 1.9 },
    forward = { x = 0, y = 1, z = -0.06 },
    right = { x = 1, y = 0, z = 0 },
    up = { x = 0, y = 0.06, z = 1 },
    fov = 80.0,
    aspect = 16.0 / 9.0,
    tanHalfFov = math.tan(math.rad(80.0) * 0.5),
    w = 2560,
    h = 1440,
}

local function makeCfg(drivingPreset, walkingPreset)
    local cfg = Config.deepCopy(Config.DEFAULTS)
    if drivingPreset then
        for _, p in ipairs(Profiles.list("driving", nil)) do
            if p.name == drivingPreset then Profiles.apply("driving", p, cfg) end
        end
    end
    if walkingPreset then
        for _, p in ipairs(Profiles.list("walking", nil)) do
            if p.name == walkingPreset then Profiles.apply("walking", p, cfg) end
        end
    end
    return cfg
end

local benchNowSec = os.clock
local benchClockLabel = "os.clock"
do
    local okFfi, ffi = pcall(require, "ffi")
    if okFfi and ffi and (ffi.os == "Linux" or ffi.os == "OSX") then
        pcall(ffi.cdef, [[
            typedef struct { long tv_sec; long tv_nsec; } kiroshinav_bench_ts;
            int clock_gettime(int clk_id, kiroshinav_bench_ts *tp);
        ]])
        local clkId = (ffi.os == "Linux") and 1 or 6
        local okMono, fn = pcall(function()
            local tsBase = ffi.new("kiroshinav_bench_ts[1]")
            local tsCur = ffi.new("kiroshinav_bench_ts[1]")
            if ffi.C.clock_gettime(clkId, tsBase) ~= 0 then return nil end
            local baseSec = tonumber(tsBase[0].tv_sec)
            local baseNsec = tonumber(tsBase[0].tv_nsec)
            return function()
                ffi.C.clock_gettime(clkId, tsCur)
                return (tonumber(tsCur[0].tv_sec) - baseSec)
                    + (tonumber(tsCur[0].tv_nsec) - baseNsec) * 1e-9
            end
        end)
        if okMono and fn then
            benchNowSec = fn
            benchClockLabel = "ffi.clock_gettime"
        end
    end
end

local function bench(label, iters, fn)
    -- Warmup for LuaJIT compilation
    local warm = math.min(60, math.max(10, math.floor(iters * 0.1)))
    for _ = 1, warm do fn() end

    collectgarbage("collect")
    collectgarbage("collect")
    local memBefore = collectgarbage("count")
    collectgarbage("stop")

    mockDrawOps = 0
    mockRayCalls.Static, mockRayCalls.Vehicle, mockRayCalls.Dynamic = 0, 0, 0
    local t0 = benchNowSec()
    for _ = 1, iters do
        fn()
    end
    local dtSec = benchNowSec() - t0
    local memAfter = collectgarbage("count")
    collectgarbage("restart")

    local usPerCall = (dtSec / iters) * 1e6
    local kbPerCall = (memAfter - memBefore) / iters
    local drawsPer = mockDrawOps / iters
    local rS = mockRayCalls.Static / iters
    local rV = mockRayCalls.Vehicle / iters
    local rD = mockRayCalls.Dynamic / iters
    local extra = ""
    if drawsPer > 0 then
        extra = extra .. string.format(" | draws=%5.0f", drawsPer)
    end
    if (rS + rV + rD) > 0 then
        extra = extra .. string.format(" | rays=%5.1f (S=%.1f V=%.1f D=%.1f)", rS + rV + rD, rS, rV, rD)
    end
    print(string.format("  %-40s %7.1f us/call | alloc=%6.2f KB/call%s", label, usPerCall, kbPerCall, extra))
end

local clkSrc, clkRes = Perf.getClockInfo()
print("=== KiroshiNav Offline LuaJIT 2.1 Microbenchmark ===")
print(string.format("Bench clock: %s | Perf clock: %s (res=%.3f us) | LuaJIT: %s",
    benchClockLabel, clkSrc, clkRes, jit and jit.version or "interpreted"))
print("Note: Measures pure Lua + mock C++ overhead only; real CP2077 PhysX/ImGui times require in-game Perf CSV.\n")

if wantJitV and jit then
    local okV, v = pcall(require, "jit.v")
    if okV and v then
        print("-- Enabling jit.v trace compiler log --")
        v.on()
    end
end

-- Prepare routes
local cfgDef = makeCfg("Default", "Default")
local cfgHeavy = makeCfg("Soft Glow", "Wide Glow")
local cfgRails = makeCfg("Heavy Rails", "Twin Rails")

rawRoutePts = buildDrivingRaw()
local playerDrv = { x = 0, y = 2.0, z = 0.05 }
local routeDrv = Route.sync(cfgDef, playerDrv, true, nil)

rawRoutePts = buildWalkingRaw()
local playerWlk = { x = 0, y = 1.0, z = 0.0 }
local routeWlk = Route.sync(cfgDef, playerWlk, false, nil)

-- 1. Route pipeline
print("-- Route Pipeline --")
rawRoutePts = buildDrivingRaw()
bench("Route.sync REBUILD (driving, ~380m)", 80, function()
    Route.sync(cfgDef, playerDrv, true, nil)
end)
bench("Route.sync CACHE HIT (driving)", 400, function()
    Route.sync(cfgDef, playerDrv, true, routeDrv)
end)
bench("Route.updatePlayerProgress (driving)", 2000, function()
    Route.updatePlayerProgress(routeDrv, playerDrv)
end)
bench("Route.computeHeadingCue (driving)", 2000, function()
    Route.computeHeadingCue(routeDrv.samples, { x = 0, y = 1 }, true, routeDrv.maneuvers)
end)

rawRoutePts = buildWalkingRaw()
bench("Route.sync REBUILD (walking, ~85m)", 120, function()
    Route.sync(cfgDef, playerWlk, false, nil)
end)

-- 2. Occlusion pipeline (Lua overhead + exact raycast volume!)
print("\n-- World.computeRouteOcclusion (Lua + exact raycast counts) --")
mockOccPattern = true
local stDrv = { isDriving = true, horizon = 135.0, playerPos = playerDrv, forward2D = { x = 0, y = 1 } }
local stWlk = { isDriving = false, horizon = 44.0, playerPos = playerWlk, forward2D = { x = 0, y = 1 } }
local pulseOff = { active = false, reach = 166.0 }
local pulseOnDrv = { active = true, reach = 166.0 }
local pulseOnWlk = { active = true, reach = 48.0 }

cfgDef.occlusionDynamic = true
local occMapDrv = nil
bench("Occlusion drv steady (dyn=ON, 40Hz)", 300, function()
    occMapDrv = World.computeRouteOcclusion(viewDrv, routeDrv, stDrv, pulseOff, cfgDef)
end)
bench("Occlusion drv PULSE  (dyn=ON, 40Hz)", 300, function()
    occMapDrv = World.computeRouteOcclusion(viewDrv, routeDrv, stDrv, pulseOnDrv, cfgDef)
end)
cfgDef.occlusionDynamic = false
bench("Occlusion drv PULSE  (dyn=OFF, 22Hz)", 300, function()
    World.computeRouteOcclusion(viewDrv, routeDrv, stDrv, pulseOnDrv, cfgDef)
end)
cfgDef.occlusionDynamic = true
bench("Occlusion wlk PULSE  (dyn=ON, 40Hz)", 300, function()
    World.computeRouteOcclusion(viewDrv, routeWlk, stWlk, pulseOnWlk, cfgDef)
end)

-- 3. Beam Rendering
print("\n-- Render.drawSplineBeam (masks + Bezier + swallowtail + quads) --")
local oneWave = {
    { elapsed = 0.45, duration = 2.2, speed = 135.0, reach = 166.0, startS = 8.0, route = routeDrv, originArc = 2.0, startArc = 10.0, reachArc = 168.0 },
}
local fourWaves = {
    { elapsed = 0.25, duration = 2.2, speed = 135.0, reach = 166.0, startS = 8.0, route = routeDrv, originArc = 2.0, startArc = 10.0, reachArc = 168.0 },
    { elapsed = 0.60, duration = 2.2, speed = 135.0, reach = 166.0, startS = 8.0, route = routeDrv, originArc = 2.0, startArc = 10.0, reachArc = 168.0 },
    { elapsed = 1.05, duration = 2.2, speed = 135.0, reach = 166.0, startS = 8.0, route = routeDrv, originArc = 2.0, startArc = 10.0, reachArc = 168.0 },
    { elapsed = 1.45, duration = 2.2, speed = 135.0, reach = 166.0, startS = 8.0, route = routeDrv, originArc = 2.0, startArc = 10.0, reachArc = 168.0 },
}
local beamOpts = {
    rgb = { 96, 220, 245 },
    zOffset = 0.09,
    occlusionMap = occMapDrv,
    cfg = cfgDef,
    profile = cfgDef.driving,
    isDriving = true,
    lumBoost = 1.15,
    alphaMult = 1.0,
    playerPos = playerDrv,
    speed = 25.0,
}

bench("Beam drv Default steady (hidden rest)", 500, function()
    beamOpts.cfg = cfgDef
    beamOpts.profile = cfgDef.driving
    beamOpts.steadyMaskFn = Render.makeLayerSteadyMasks(cfgDef.driving, routeDrv.totalDist, true)
    beamOpts.pulseMaskFn = nil
    Render.drawSplineBeam({}, viewDrv, routeDrv.samples, beamOpts)
end)
bench("Beam drv Default PULSE (1 wave)", 300, function()
    beamOpts.cfg = cfgDef
    beamOpts.profile = cfgDef.driving
    beamOpts.steadyMaskFn = Render.makeLayerSteadyMasks(cfgDef.driving, routeDrv.totalDist, true)
    beamOpts.pulseMaskFn = Render.makeLayerPulseMasks(oneWave, cfgDef.driving, 0.5, routeDrv, true)
    Render.drawSplineBeam({}, viewDrv, routeDrv.samples, beamOpts)
end)
bench("Beam drv Default PULSE (4 waves)", 300, function()
    beamOpts.cfg = cfgDef
    beamOpts.profile = cfgDef.driving
    beamOpts.steadyMaskFn = Render.makeLayerSteadyMasks(cfgDef.driving, routeDrv.totalDist, true)
    beamOpts.pulseMaskFn = Render.makeLayerPulseMasks(fourWaves, cfgDef.driving, 0.5, routeDrv, true)
    Render.drawSplineBeam({}, viewDrv, routeDrv.samples, beamOpts)
end)
bench("Beam drv Soft Glow steady (5 shells+rib)", 250, function()
    beamOpts.cfg = cfgHeavy
    beamOpts.profile = cfgHeavy.driving
    beamOpts.steadyMaskFn = Render.makeLayerSteadyMasks(cfgHeavy.driving, routeDrv.totalDist, true)
    beamOpts.pulseMaskFn = nil
    Render.drawSplineBeam({}, viewDrv, routeDrv.samples, beamOpts)
end)
bench("Beam drv Soft Glow PULSE (1 wave)", 250, function()
    beamOpts.cfg = cfgHeavy
    beamOpts.profile = cfgHeavy.driving
    beamOpts.steadyMaskFn = Render.makeLayerSteadyMasks(cfgHeavy.driving, routeDrv.totalDist, true)
    beamOpts.pulseMaskFn = Render.makeLayerPulseMasks(oneWave, cfgHeavy.driving, 0.5, routeDrv, true)
    Render.drawSplineBeam({}, viewDrv, routeDrv.samples, beamOpts)
end)
bench("Beam drv Heavy Rails steady", 250, function()
    beamOpts.cfg = cfgRails
    beamOpts.profile = cfgRails.driving
    beamOpts.steadyMaskFn = Render.makeLayerSteadyMasks(cfgRails.driving, routeDrv.totalDist, true)
    beamOpts.pulseMaskFn = nil
    Render.drawSplineBeam({}, viewDrv, routeDrv.samples, beamOpts)
end)

-- 4. Callouts & U-Turn Visor
print("\n-- Callouts & U-Turn Visor --")
local turnM = routeDrv.maneuvers[1] or {
    kind = "turn", dir = "left", severity = "turn", angle = 90, absAngle = 90,
    s = 45.0, idx = 18, pos = { x = 0, y = 45, z = 0 }, tx = 0, ty = 1,
}
local callOpts = {
    rgb = { 96, 220, 245 },
    alpha = 0.9,
    isDriving = true,
    playerPos = playerDrv,
    cfg = cfgDef,
    pulseBoost = 0.6,
    samples = routeDrv.samples,
    occMap = occMapDrv,
    timeSec = 12.5,
    urgency = 0.3,
    lumBoost = 1.1,
}
cfgDef.driving.calloutStyle = "icon"
bench("Callouts.drawTurnCallout (floating icon)", 500, function()
    Callouts.drawTurnCallout({}, viewDrv, turnM, callOpts)
end)
cfgDef.driving.calloutStyle = "ground"
bench("Callouts.drawTurnCallout (ground chev)", 500, function()
    Callouts.drawTurnCallout({}, viewDrv, turnM, callOpts)
end)
bench("Callouts.drawDestinationRing", 1000, function()
    Callouts.drawDestinationRing({}, viewDrv, turnM.pos, { radius = 2.2, zOffset = 0.09, rgb = { 96, 220, 245 }, alpha = 0.9, timeSec = 12.5 })
end)
bench("Callouts.drawUTurnIndicator (cached SDF)", 300, function()
    Callouts.drawUTurnIndicator({}, viewDrv, { rgb = { 96, 220, 245 }, alpha = 0.9, pulseBoost = true, timeSec = 12.5, lumBoost = 1.0, cfg = cfgDef })
end)

-- 5. Audio update + Profiler overhead check
print("\n-- Audio & Profiler Self-Overhead --")
cfgDef.audio.enabled = true
bench("Audio.update (idle)", 2000, function()
    Audio.update(0.016, playerDrv, cfgDef)
end)
Audio.auditionTrace("sbend", cfgDef, true)
bench("Audio.update (active audition voices)", 1000, function()
    Audio.update(0.001, playerDrv, cfgDef)
end)
Audio.stopTrace(0.0, true)

Perf.setEnabled(true)
local dummyFlags = { isDriving = true, visible = true, pulseActive = true, pulseWaves = 1, routeTick = false, routeRebuilt = false, occRan = false, samples = #routeDrv.samples }
bench("Perf begin/end frame overhead (enabled)", 2000, function()
    Perf.beginUpdate(0.016)
    Perf.endUpdate(0.02, 0.01, 0.01, 0.0, 0.0, dummyFlags)
    Perf.beginDraw()
    Perf.markOverlayStart(false)
    Perf.endDraw(0.01, 0.10, 0.02, 120, 40, false)
end)
Perf.setEnabled(false)

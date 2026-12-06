-- Local-only high-resolution granular profiler and automated A/B isolation harness.
-- Strictly excluded from release zips (scripts/package.sh packages only src/*.lua and audioxl/*).
-- Uses KNProf.dll (QueryPerformanceCounter + QueryThreadCycleTime + GetCurrentThreadId) when
-- deployed under red4ext/plugins/KiroshiNavProf/, falling back cleanly to os.clock() otherwise.

local Config = require("config")
local Profiles = require("profiles")

local M = {}

local MAX_SLOTS = 35
local MAX_REC_FRAMES = 9000
local ROLLING_CAP = 300
local MID_CPU_SCALE = 3.0 -- Conservative 9850X3D -> mid-range Ryzen 5 / Core i5 single-thread & cache factor.

local SLOT_NAMES = {
    [0]  = "upd_total",
    [1]  = "ctx_total",
    [2]  = "ctx_sys",
    [3]  = "ctx_loco_psm",
    [4]  = "ctx_ic_radar",
    [5]  = "ctx_overlay",
    [6]  = "view_upd",
    [7]  = "route_raw",
    [8]  = "route_sync",
    [9]  = "route_spline",
    [10] = "route_snap_rays",
    [11] = "route_refresh",
    [12] = "route_prog",
    [13] = "occ_full",
    [14] = "occ_near",
    [15] = "occ_rays",
    [16] = "audio_upd",
    [17] = "draw_total",
    [18] = "draw_ui",
    [19] = "view_draw",
    [20] = "draw_win",
    [21] = "beam_total",
    [22] = "beam_mask",
    [23] = "beam_proj",
    [24] = "beam_dense",
    [25] = "beam_swallow",
    [26] = "beam_submit",
    [27] = "dest_ring",
    [28] = "callouts_total",
    [29] = "call_arrow",
    [30] = "call_fill",
    [31] = "call_stroke",
    [32] = "call_uturn",
    [33] = "races",
    [34] = "geom_dbg",
}

local SLOT_IDS = {}
for id, name in pairs(SLOT_NAMES) do
    SLOT_IDS[name] = id
end
M.SLOT = SLOT_IDS
M.SLOT_NAMES = SLOT_NAMES

-- Public state flags checked by guarded hooks in src/*.lua.
M.enabled = false         -- Master profiler active flag (live HUD / rolling stats / recording / A/B).
M.granular = true         -- Enables inner 35-slot breakdown + per-scope GC sampling (auto-off in A/B sweep).
M.timeRays = false        -- Wraps individual SyncRaycast calls in slots 10/15 (optional deep ray timing).
M.trackGcPerScope = true  -- Records collectgarbage("count") delta per slot when granular == true.
M.showMiniHud = false     -- Small always-on-screen HUD strip even when CET overlay is closed.
M.inDraw = false          -- True only while KiroshiNav's own overlay draw is active.
M.drawLayer = "other"     -- Active draw layer tag for primitive attribution.

-- Override table controlled manually or by the automated A/B isolation sweep.
M.override = {
    bypassAll = false,
    skipDraw = false,
    idleCtxOnly = false,
    overlayMode = "normal",       -- "normal" | "empty_window" | "skip_empty_begin" | "bg_drawlist"
    calloutMode = "normal",       -- "normal" | "ground_aa" | "ground_solid" | "ground_quad2" | "float_icon" | "off"
    disableNearRefresh = false,
    forcePulse = false,
    forceRebuildEvery = 0,
    jitHotOff = false,
}

-- Native DLL capability + startup calibration info.
local native = {
    probed = false,
    available = false,
    qpcFreqHz = 0.0,
    noopUs = 0.0,
    noopGcB = 0.0,
    scopePairUs = 0.0,
    cyclesPerUs = 5200.0, -- Overwritten by empirical calibration on init.
    updTid = 0,
    drawTid = 0,
    handoffU2D = -1.0,
    handoffD2U = -1.0,
}
M.native = native

-- LuaJIT runtime diagnostics.
local jitInfo = {
    hasJit = false,
    statusText = "unknown",
    hasAttach = false,
    hasOff = false,
    attached = false,
    tracesStart = 0,
    tracesStop = 0,
    tracesAbort = 0,
    tracesFlush = 0,
    abortSites = {}, -- ["file:line|reason"] = count
}
M.jitInfo = jitInfo

-- Third-party diagnostics (InWorldNavigation, REDGraph).
local extStats = {
    iwnAvailable = false,
    iwnUpdates = 0,
    iwnText = "",
    rgAvailable = false,
    rgPing = "",
    rgFrameTimer = false,
    rgGpuTiming = false,
    pollTimer = 0.0,
}

-- Per-frame Lua fallback timing & GC accumulators for slots 0..34.
local slotStartUs = {}
local slotStartGc = {}
local slotWallUs = {}
local slotCycles = {}
local slotCalls = {}
local slotGcKb = {}
local slotMaxUs = {}
for i = 0, MAX_SLOTS - 1 do
    slotStartUs[i] = 0.0
    slotStartGc[i] = 0.0
    slotWallUs[i] = 0.0
    slotCycles[i] = 0.0
    slotCalls[i] = 0
    slotGcKb[i] = 0.0
    slotMaxUs[i] = 0.0
end

-- Rolling per-slot stats (EMA + window mean + max) for live UI.
local rollSlotSumUs = {}
local rollSlotSumCyc = {}
local rollSlotSumGc = {}
local rollSlotSumCalls = {}
local rollSlotMaxUs = {}
local rollSlotFrames = 0
local rollFrameCount = 0
local rollCap = ROLLING_CAP
local rollUpdUs, rollDrawUs, rollDtMs, rollGcKb = {}, {}, {}, {}
local rollUpdCyc, rollDrawCyc = {}, {}
local rollOps, rollRays = {}, {}
local rollHead = 0
local rollCount = 0
for i = 0, MAX_SLOTS - 1 do
    rollSlotSumUs[i] = 0.0
    rollSlotSumCyc[i] = 0.0
    rollSlotSumGc[i] = 0.0
    rollSlotSumCalls[i] = 0
    rollSlotMaxUs[i] = 0.0
end
for i = 1, rollCap do
    rollUpdUs[i] = 0.0
    rollDrawUs[i] = 0.0
    rollDtMs[i] = 0.0
    rollGcKb[i] = 0.0
    rollUpdCyc[i] = 0.0
    rollDrawCyc[i] = 0.0
    rollOps[i] = 0
    rollRays[i] = 0
end

-- Per-frame hardware-independent work counters (reset every frame).
local C = {
    -- ImDrawList primitive counts
    ops_quad = 0,
    ops_line = 0,
    ops_tri = 0,
    ops_rect = 0,
    ops_rect_mc = 0,
    ops_text = 0,
    -- ImDrawList layer counts
    layer_shell = 0,
    layer_core = 0,
    layer_ribbon = 0,
    layer_ring = 0,
    layer_call_gnd = 0,
    layer_call_flt = 0,
    layer_call_uturn = 0,
    layer_other = 0,
    -- PhysX raycast counts
    ray_gnd_static = 0,
    ray_gnd_terrain = 0,
    ray_gnd_hit = 0,
    ray_gnd_miss = 0,
    ray_gnd_blocked = 0,
    ray_occ_comb = 0,
    ray_occ_static = 0,
    ray_occ_veh = 0,
    ray_occ_dyn = 0,
    ray_occ_bisect = 0,
    ray_occ_near = 0,
    ray_occ_hit = 0,
    ray_occ_miss = 0,
    ray_los = 0,
    ray_audio = 0,
    -- Sol2 / Route counters
    sol_ic_newobj = 0,
    sol_raw_pts = 0,
    samples = 0,
    route_rebuilt = 0,
    occ_ran = 0,
    occ_near_ran = 0,
    pulse_active = 0,
    is_driving = 0,
    visible = 0,
}
M.counters = C

local function resetFrameCounters()
    C.ops_quad = 0
    C.ops_line = 0
    C.ops_tri = 0
    C.ops_rect = 0
    C.ops_rect_mc = 0
    C.ops_text = 0
    C.layer_shell = 0
    C.layer_core = 0
    C.layer_ribbon = 0
    C.layer_ring = 0
    C.layer_call_gnd = 0
    C.layer_call_flt = 0
    C.layer_call_uturn = 0
    C.layer_other = 0
    C.ray_gnd_static = 0
    C.ray_gnd_terrain = 0
    C.ray_gnd_hit = 0
    C.ray_gnd_miss = 0
    C.ray_gnd_blocked = 0
    C.ray_occ_comb = 0
    C.ray_occ_static = 0
    C.ray_occ_veh = 0
    C.ray_occ_dyn = 0
    C.ray_occ_bisect = 0
    C.ray_occ_near = 0
    C.ray_occ_hit = 0
    C.ray_occ_miss = 0
    C.ray_los = 0
    C.ray_audio = 0
    C.sol_ic_newobj = 0
    C.sol_raw_pts = 0
    C.samples = 0
    C.route_rebuilt = 0
    C.occ_ran = 0
    C.occ_near_ran = 0
    C.pulse_active = 0
    C.is_driving = 0
    C.visible = 0
end

local function totalOps()
    return C.ops_quad + C.ops_line + C.ops_tri + C.ops_rect + C.ops_rect_mc + C.ops_text
end

local function totalRays()
    return C.ray_gnd_static + C.ray_gnd_terrain
        + C.ray_occ_comb + C.ray_occ_static + C.ray_occ_veh + C.ray_occ_dyn
        + C.ray_los + C.ray_audio
end

-- ImGui DrawList wrapper (intercepts primitives ONLY while M.inDraw == true).
local drawWrappersInstalled = false
local origImGui = {}

local function bumpLayer()
    local l = M.drawLayer
    if l == "shell" then
        C.layer_shell = C.layer_shell + 1
    elseif l == "core" then
        C.layer_core = C.layer_core + 1
    elseif l == "ribbon" then
        C.layer_ribbon = C.layer_ribbon + 1
    elseif l == "ring" then
        C.layer_ring = C.layer_ring + 1
    elseif l == "call_gnd" then
        C.layer_call_gnd = C.layer_call_gnd + 1
    elseif l == "call_flt" then
        C.layer_call_flt = C.layer_call_flt + 1
    elseif l == "call_uturn" then
        C.layer_call_uturn = C.layer_call_uturn + 1
    else
        C.layer_other = C.layer_other + 1
    end
end

local drawWrapMode = "none"
local origImGuiGlobal = nil
local hadRawImGui = false

function M.installDrawWrappers()
    if drawWrappersInstalled or ImGui == nil then return end
    local specs = {
        { "ImDrawListAddQuadFilled", "ops_quad" },
        { "ImDrawListAddLine", "ops_line" },
        { "ImDrawListAddTriangleFilled", "ops_tri" },
        { "ImDrawListAddRectFilled", "ops_rect" },
        { "ImDrawListAddRectFilledMultiColor", "ops_rect_mc" },
        { "ImDrawListAddText", "ops_text" },
    }
    local wrappers = {}
    local wrappedCount = 0
    for i = 1, #specs do
        local fnName = specs[i][1]
        local counterKey = specs[i][2]
        local okGet, orig = pcall(function() return ImGui[fnName] end)
        local t = okGet and type(orig) or "nil"
        if t == "function" or t == "userdata" then
            origImGui[fnName] = orig
            wrappers[fnName] = function(...)
                if M.enabled and M.inDraw then
                    C[counterKey] = C[counterKey] + 1
                    bumpLayer()
                end
                return orig(...)
            end
            wrappedCount = wrappedCount + 1
        end
    end
    if wrappedCount == 0 then
        drawWrapMode = "empty(" .. type(ImGui) .. ")"
        return
    end
    local directOk = true
    if type(ImGui) == "table" then
        for fnName, wfn in pairs(wrappers) do
            local okSet = pcall(function() ImGui[fnName] = wfn end)
            if (not okSet) or ImGui[fnName] ~= wfn then
                directOk = false
                break
            end
        end
    else
        directOk = false
    end
    if directOk then
        drawWrapMode = "direct"
        drawWrappersInstalled = true
        return
    end
    -- Revert any partial direct writes before installing a mod-local ImGui proxy
    -- (needed when CET exposes ImGui as a read-only sol2 table/userdata).
    if type(ImGui) == "table" then
        for fnName, orig in pairs(origImGui) do
            pcall(function() ImGui[fnName] = orig end)
        end
    end
    local env = getfenv and getfenv(1) or _G
    hadRawImGui = (rawget(env, "ImGui") ~= nil)
    origImGuiGlobal = ImGui
    ImGui = setmetatable(wrappers, { __index = origImGuiGlobal })
    drawWrapMode = "proxy"
    drawWrappersInstalled = true
end

function M.removeDrawWrappers()
    if not drawWrappersInstalled then return end
    if origImGuiGlobal ~= nil then
        if hadRawImGui then
            ImGui = origImGuiGlobal
        else
            ImGui = nil
        end
        origImGuiGlobal = nil
        hadRawImGui = false
    elseif type(ImGui) == "table" then
        for fnName, orig in pairs(origImGui) do
            pcall(function() ImGui[fnName] = orig end)
        end
    end
    origImGui = {}
    drawWrapMode = "none"
    drawWrappersInstalled = false
end

function M.setDrawLayer(layer)
    M.drawLayer = layer or "other"
end

-- Clock helpers.
local function nowUsFallback()
    return (os and os.clock and os.clock() or 0.0) * 1e6
end

function M.nowUs()
    if native.available then
        return Game.KNProf_NowUs()
    end
    return nowUsFallback()
end

-- LuaJIT trace-abort listener (only attached when profiler enabled and CET exposes jit.attach).
local okJitUtil, jitUtil = pcall(require, "jit.util")
if not okJitUtil then jitUtil = nil end
local okJitVmdef, jitVmdef = pcall(require, "jit.vmdef")
if not okJitVmdef then jitVmdef = nil end

local jitSiteCache = setmetatable({}, { __mode = "k" })

local function onJitTrace(what, tr, func, pc, otr, oex)
    if what == "start" then
        jitInfo.tracesStart = jitInfo.tracesStart + 1
    elseif what == "stop" then
        jitInfo.tracesStop = jitInfo.tracesStop + 1
    elseif what == "flush" then
        jitInfo.tracesFlush = jitInfo.tracesFlush + 1
    elseif what == "abort" then
        jitInfo.tracesAbort = jitInfo.tracesAbort + 1
        local byPc = func and jitSiteCache[func] or nil
        if func and not byPc then
            byPc = {}
            jitSiteCache[func] = byPc
        end
        local src = byPc and byPc[pc] or nil
        if not src then
            src = "?"
            local util = jitUtil or (jit and jit.util)
            if util and util.funcinfo and func then
                local okInfo, info = pcall(util.funcinfo, func, pc)
                if okInfo and info then
                    local s = tostring(info.source or "?"):gsub("^@", "")
                    local base = s:match("([^/\\]+)$") or s
                    src = base .. ":" .. tostring(info.currentline or info.linedefined or 0)
                end
            end
            if byPc then byPc[pc] = src end
        end
        local reason = tostring(otr)
        if jitVmdef and jitVmdef.traceerr and jitVmdef.traceerr[otr] then
            reason = tostring(jitVmdef.traceerr[otr])
            if oex ~= nil then
                reason = reason:gsub("%%s", tostring(oex)):gsub("%%d", tostring(oex))
            end
        elseif oex ~= nil then
            reason = reason .. ":" .. tostring(oex)
        end
        local key = src .. " | " .. reason
        jitInfo.abortSites[key] = (jitInfo.abortSites[key] or 0) + 1
    end
end

local function setJitAttach(want)
    if not jitInfo.hasAttach then return end
    if want and not jitInfo.attached then
        local ok = pcall(jit.attach, onJitTrace, "trace")
        if ok then jitInfo.attached = true end
    elseif (not want) and jitInfo.attached then
        pcall(jit.attach, onJitTrace)
        jitInfo.attached = false
    end
end

function M.probeEnvironment()
    -- 1. Probe KNProf.dll native functions.
    if not native.probed then
        native.probed = true
        if Game and Game.KNProf_Ping then
            local ok, v = pcall(function() return Game.KNProf_Ping() end)
            if ok and v == 1 then
                native.available = true
                local okF, f = pcall(function() return Game.KNProf_QpcFreq() end)
                native.qpcFreqHz = (okF and type(f) == "number") and f or 0.0

                -- Calibrate Sol2 -> RED4 RTTI bridge latency and GC bytes.
                local nNoop = 2000
                collectgarbage("collect")
                local gc0 = collectgarbage("count")
                local t0 = Game.KNProf_NowUs()
                local c0 = Game.KNProf_Cycles()
                for _ = 1, nNoop do
                    Game.KNProf_Noop()
                end
                local t1 = Game.KNProf_NowUs()
                local c1 = Game.KNProf_Cycles()
                local gc1 = collectgarbage("count")
                local dtUs = math.max(1.0, t1 - t0)
                native.noopUs = dtUs / nNoop
                native.noopGcB = math.max(0.0, (gc1 - gc0) * 1024.0 / nNoop)
                if c1 > c0 and dtUs > 10.0 then
                    native.cyclesPerUs = (c1 - c0) / dtUs
                end

                -- Calibrate ScopeBegin + ScopeEnd pair overhead.
                local nPair = 500
                Game.KNProf_SlotResetAll()
                local st0 = Game.KNProf_NowUs()
                for _ = 1, nPair do
                    Game.KNProf_ScopeBegin(63)
                    Game.KNProf_ScopeEnd(63)
                end
                local st1 = Game.KNProf_NowUs()
                native.scopePairUs = math.max(0.0, (st1 - st0) / nPair)
                Game.KNProf_SlotResetAll()
            end
        end
    end

    -- 2. Probe LuaJIT availability inside CET sandbox.
    if type(jit) == "table" then
        jitInfo.hasJit = true
        if type(jit.status) == "function" then
            local okS, on = pcall(jit.status)
            jitInfo.statusText = okS and (on and "ON" or "OFF") or "error"
        else
            jitInfo.statusText = "no_status"
        end
        jitInfo.hasAttach = (type(jit.attach) == "function")
        jitInfo.hasOff = (type(jit.off) == "function" and type(jit.on) == "function")
    else
        jitInfo.hasJit = false
        jitInfo.statusText = "sandboxed"
    end

    -- 3. Probe InWorldNavigation & REDGraph.
    if InWorldNavigation and InWorldNavigation.GetUpdateStats then
        extStats.iwnAvailable = true
    end
    if Game and Game.RG_Ping then
        local ok, ping = pcall(function() return Game.RG_Ping() end)
        if ok and ping then
            extStats.rgAvailable = true
            extStats.rgPing = tostring(ping)
            local okF, fv = pcall(function() return Game.RG_Get("Diagnostics.FrameTimer") end)
            extStats.rgFrameTimer = okF and (fv or 0) > 0.5
            local okG, gv = pcall(function() return Game.RG_Get("Diagnostics.GpuTiming") end)
            extStats.rgGpuTiming = okG and (gv or 0) > 0.5
        end
    end
end

-- Scoped timing API called from guarded hooks in src/*.lua.
function M.scopeBegin(slot)
    if not (M.enabled and M.granular) then return end
    if M.trackGcPerScope then
        slotStartGc[slot] = collectgarbage("count")
    end
    if native.available then
        Game.KNProf_ScopeBegin(slot)
    else
        slotStartUs[slot] = nowUsFallback()
    end
end

function M.scopeEnd(slot)
    if not (M.enabled and M.granular) then return end
    if native.available then
        Game.KNProf_ScopeEnd(slot)
    else
        local dt = nowUsFallback() - (slotStartUs[slot] or 0.0)
        if dt < 0.0 then dt = 0.0 end
        slotWallUs[slot] = slotWallUs[slot] + dt
        if dt > slotMaxUs[slot] then slotMaxUs[slot] = dt end
        slotCalls[slot] = slotCalls[slot] + 1
    end
    if M.trackGcPerScope then
        local dGc = collectgarbage("count") - (slotStartGc[slot] or 0.0)
        if dGc > 0.0 then
            slotGcKb[slot] = slotGcKb[slot] + dGc
        end
    end
end

-- Raycast counters + optional individual ray timing.
function M.rayGroundBegin()
    if M.enabled and M.granular and M.timeRays then
        M.scopeBegin(SLOT_IDS.route_snap_rays)
    end
end

function M.rayGroundEnd(isTerrain, didHit, blocked)
    if not M.enabled then return end
    if M.granular and M.timeRays then
        M.scopeEnd(SLOT_IDS.route_snap_rays)
    end
    if isTerrain then
        C.ray_gnd_terrain = C.ray_gnd_terrain + 1
    else
        C.ray_gnd_static = C.ray_gnd_static + 1
    end
    if didHit then
        C.ray_gnd_hit = C.ray_gnd_hit + 1
    else
        C.ray_gnd_miss = C.ray_gnd_miss + 1
    end
    if blocked then
        C.ray_gnd_blocked = C.ray_gnd_blocked + 1
    end
end

function M.rayOccBegin()
    if M.enabled and M.granular and M.timeRays then
        M.scopeBegin(SLOT_IDS.occ_rays)
    end
end

function M.rayOccEnd(kind, didHit, isBisect, isNear)
    if not M.enabled then return end
    if M.granular and M.timeRays then
        M.scopeEnd(SLOT_IDS.occ_rays)
    end
    if kind == "combined" then
        C.ray_occ_comb = C.ray_occ_comb + 1
    elseif kind == "static" then
        C.ray_occ_static = C.ray_occ_static + 1
    elseif kind == "vehicle" then
        C.ray_occ_veh = C.ray_occ_veh + 1
    elseif kind == "dynamic" then
        C.ray_occ_dyn = C.ray_occ_dyn + 1
    end
    if isBisect then C.ray_occ_bisect = C.ray_occ_bisect + 1 end
    if isNear then C.ray_occ_near = C.ray_occ_near + 1 end
    if didHit then
        C.ray_occ_hit = C.ray_occ_hit + 1
    else
        C.ray_occ_miss = C.ray_occ_miss + 1
    end
end

function M.countIcNewObject()
    if M.enabled then C.sol_ic_newobj = C.sol_ic_newobj + 1 end
end

function M.countRawPoints(n)
    if M.enabled then C.sol_raw_pts = C.sol_raw_pts + (n or 0) end
end

function M.countLosRay()
    if M.enabled then C.ray_los = C.ray_los + 1 end
end

function M.countAudioRay()
    if M.enabled then C.ray_audio = C.ray_audio + 1 end
end

-- Frame-level state & CSV recording buffer.
local curFrame = {
    seq = 0,
    dtMs = 16.67,
    updWallUs = 0.0,
    updCycles = 0.0,
    updPeriodUs = 0.0,
    drawWallUs = 0.0,
    drawCycles = 0.0,
    drawPeriodUs = 0.0,
    gcUpdStart = 0.0,
    gcUpdKb = 0.0,
    gcDrawStart = 0.0,
    gcDrawKb = 0.0,
    gcDropKb = 0.0,
    prevGcKb = 0.0,
    updStartUs = 0.0,
    drawStartUs = 0.0,
    stageTag = "live",
}

local rec = {
    active = false,
    mode = "granular", -- "granular" | "ab"
    maxDuration = 30.0,
    elapsed = 0.0,
    rows = {},
    count = 0,
    lastFile = "",
    status = "idle",
}
M.rec = rec

-- Automated A/B isolation sweep state.
local ab = {
    active = false,
    warmupFrames = 45,
    measureFrames = 240,
    stageIdx = 0,
    stageFrame = 0,
    savedCfg = nil,
    stages = {},
    results = {},
    status = "idle",
    lastSummaryFile = "",
    lastReportText = "",
    pulseTimer = 0.0,
    rebuildCounter = 0,
    hooks = nil, -- set via M.bindHooks(...)
}
M.ab = ab

local function deepCopy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do
        out[k] = deepCopy(v)
    end
    return out
end

local function restoreTableInPlace(dst, src)
    for k in pairs(dst) do
        if src[k] == nil then dst[k] = nil end
    end
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" then
            restoreTableInPlace(dst[k], v)
        else
            dst[k] = deepCopy(v)
        end
    end
end

function M.bindHooks(hooks)
    ab.hooks = hooks
end

local function setJitHotOff(off)
    if not (jitInfo.hasOff and ab.hooks) then return end
    local fns = ab.hooks.hotFunctions
    if not fns then return end
    for i = 1, #fns do
        if type(fns[i]) == "function" then
            if off then
                pcall(jit.off, fns[i], true)
            else
                pcall(jit.on, fns[i], true)
            end
        end
    end
end

function M.clearOverrides()
    M.override.bypassAll = false
    M.override.skipDraw = false
    M.override.idleCtxOnly = false
    M.override.overlayMode = "normal"
    M.override.calloutMode = "normal"
    M.override.disableNearRefresh = false
    M.override.forcePulse = false
    M.override.forceRebuildEvery = 0
    if M.override.jitHotOff then
        M.override.jitHotOff = false
        setJitHotOff(false)
    end
end

local function applyPresetToCfg(cfg, presetName, isDriving)
    if not (cfg and presetName) then return false end
    local mode = isDriving and "driving" or "walking"
    local list = Profiles.list and Profiles.list(mode, nil) or nil
    if not list then return false end
    for i = 1, #list do
        local p = list[i]
        if p.name == presetName then
            Profiles.apply(mode, p, cfg)
            return true
        end
    end
    if spdlog and spdlog.warning then
        spdlog.warning("[KiroshiNav Dev] A/B preset not found: " .. tostring(mode) .. "/" .. tostring(presetName))
    end
    return false
end

local function buildAbStages()
    local stages = {
        { id = "01_NOOP_FLOOR",          desc = "Bypass onUpdate/onDraw (0-cost game floor)", bypassAll = true },
        { id = "02_IDLE_CTX_ONLY",       desc = "updateContext only, no route/occ/draw",      idleCtxOnly = true, skipDraw = true },
        { id = "03_UPD_ONLY_NO_DRAW",    desc = "Full onUpdate (route+occ), skip onDraw",     skipDraw = true, preset = "Wide Glow" },
        { id = "04_EMPTY_IMGUI_WIN",     desc = "Full onUpdate + empty ImGui.Begin/End",      overlayMode = "empty_window" },
        { id = "05_SKIP_EMPTY_BEGIN",    desc = "Default idle + skip empty draw fast path",   preset = "Default", forcePulse = false, overlayMode = "skip_empty_begin" },
        { id = "06_DEFAULT_IDLE_WIN",    desc = "Default preset (steady off, no pulse)",      preset = "Default", forcePulse = false, overlayMode = "window" },
        { id = "07_DEFAULT_PULSE_WIN",   desc = "Default preset + forced pulse (window)",     preset = "Default", forcePulse = true, overlayMode = "window" },
        { id = "08_DEFAULT_PULSE_BGDL",  desc = "Default preset + forced pulse (BgDrawList)", preset = "Default", forcePulse = true, overlayMode = "bg_drawlist" },
        { id = "09_WIDE_GLOW_STEADY",    desc = "Wide Glow steady (always-on)",               preset = "Wide Glow", forcePulse = false },
        { id = "10_HEAVY_RAILS_STEADY",  desc = "Heavy Rails steady + pulse",                 preset = "Heavy Rails", forcePulse = true },
        { id = "11_JELLYFISH_STRESS",    desc = "Ridiculous Jellyfish stress preset",         preset = "Ridiculous Jellyfish", forcePulse = true },
        { id = "12_CALLOUT_GROUND_AA",   desc = "Default + ground chevron AA (fillPolygonAA)", preset = "Default", calloutMode = "ground_aa" },
        { id = "13_CALLOUT_GROUND_SOLID",desc = "Default + ground chevron solid (no AA)",     preset = "Default", calloutMode = "ground_solid" },
        { id = "14_CALLOUT_FLOAT_ICON",  desc = "Default + floating holo arrow icon",         preset = "Default", calloutMode = "float_icon" },
        { id = "15_CALLOUT_OFF",         desc = "Default + callouts off",                     preset = "Default", calloutMode = "off" },
        { id = "16_OCC_OFF",             desc = "Wide Glow + occlusion OFF",                  preset = "Wide Glow", occMode = "off" },
        { id = "17_OCC_STATIC",          desc = "Wide Glow + occlusion Static only",          preset = "Wide Glow", occMode = "fade", occTargets = "static" },
        { id = "18_OCC_VEHICLES",        desc = "Wide Glow + occlusion Static+Vehicles",      preset = "Wide Glow", occMode = "fade", occTargets = "vehicles" },
        { id = "19_OCC_ALL_NO_NEAR",     desc = "Wide Glow + occ All, near-refresh OFF",      preset = "Wide Glow", occMode = "fade", occTargets = "all", disableNearRefresh = true },
        { id = "20_OCC_ALL_WITH_NEAR",   desc = "Wide Glow + occ All, near-refresh ON",       preset = "Wide Glow", occMode = "fade", occTargets = "all", disableNearRefresh = false },
        { id = "21_REBUILD_BURST",       desc = "Wide Glow + forced route rebuild /30f",      preset = "Wide Glow", forceRebuildEvery = 30 },
    }
    if jitInfo.hasOff then
        stages[#stages + 1] = {
            id = "22_JIT_OFF_HOT",
            desc = "Wide Glow + jit.off on drawSplineBeam/occ",
            preset = "Wide Glow",
            jitHotOff = true,
        }
    end
    return stages
end

local function applyAbStage(stage)
    if not (ab.hooks and ab.hooks.cfg and ab.savedCfg) then return end
    local cfg = ab.hooks.cfg
    restoreTableInPlace(cfg, ab.savedCfg)
    M.clearOverrides()

    local isDriving = ab.hooks.state and ab.hooks.state.isDriving
    if stage.preset then
        applyPresetToCfg(cfg, stage.preset, isDriving)
    end
    -- Isolate pulse behavior: prevent random intermittent pulses from contaminating non-pulse stages.
    if cfg.pulse then
        cfg.pulse.intermittentEnabled = false
    end
    if not stage.forcePulse and ab.hooks.clearPulse then
        ab.hooks.clearPulse()
    end
    -- Ensure callout comparison stages actually draw callouts regardless of user showCallout/walking defaults.
    if stage.calloutMode == "ground_aa" or stage.calloutMode == "ground_solid" or stage.calloutMode == "ground_quad2" or stage.calloutMode == "float_icon" then
        local dst = isDriving and cfg.driving or cfg.walking
        if dst then
            dst.showCallout = true
            if (dst.calloutLuminosity or 0.0) < 0.85 then
                dst.calloutLuminosity = 0.85
            end
        end
    end
    if stage.occMode then
        cfg.occlusionMode = stage.occMode
    end
    if stage.occTargets then
        cfg.occlusionTargets = stage.occTargets
    end

    M.override.bypassAll = (stage.bypassAll == true)
    M.override.skipDraw = (stage.skipDraw == true)
    M.override.idleCtxOnly = (stage.idleCtxOnly == true)
    M.override.overlayMode = stage.overlayMode or "normal"
    M.override.calloutMode = stage.calloutMode or "normal"
    M.override.disableNearRefresh = (stage.disableNearRefresh == true)
    M.override.forcePulse = (stage.forcePulse == true)
    M.override.forceRebuildEvery = stage.forceRebuildEvery or 0
    if stage.jitHotOff then
        M.override.jitHotOff = true
        setJitHotOff(true)
    end
    if ab.hooks.resetOcc then ab.hooks.resetOcc() end
    curFrame.stageTag = stage.id
end

local function makeStageAccum(stage)
    return {
        id = stage.id,
        desc = stage.desc,
        n = 0,
        dtSum = 0.0,
        dtArr = {},
        updUsSum = 0.0,
        updUsArr = {},
        drawUsSum = 0.0,
        drawUsArr = {},
        totUsSum = 0.0,
        totUsArr = {},
        updCycSum = 0.0,
        drawCycSum = 0.0,
        gcSum = 0.0,
        gcDrops = 0,
        opsSum = 0,
        opsMax = 0,
        raysSum = 0,
        raysMax = 0,
        handoffSum = 0.0,
        handoffN = 0,
    }
end

local function pctOf(arr, p)
    local n = #arr
    if n == 0 then return 0.0 end
    local idx = math.floor((n - 1) * p + 0.5) + 1
    if idx < 1 then idx = 1 elseif idx > n then idx = n end
    return arr[idx]
end

local function formatAbSummary()
    local lines = {}
    local baseDt = nil
    for i = 1, #ab.results do
        local r = ab.results[i]
        if r.id == "01_NOOP_FLOOR" and r.n > 0 then
            baseDt = r.dtSum / r.n
        end
    end

    lines[#lines + 1] = "=== KiroshiNav Local Dev A/B Isolation Sweep ==="
    lines[#lines + 1] = string.format(
        "clock=%s  qpc_hz=%.0f  noop_us=%.3f  noop_gc_b=%.1f  cycles_per_us=%.0f  jit=%s  upd_tid=%d  draw_tid=%d",
        native.available and "KNProf_QPC" or "os.clock",
        native.qpcFreqHz, native.noopUs, native.noopGcB, native.cyclesPerUs,
        jitInfo.statusText, native.updTid, native.drawTid
    )
    lines[#lines + 1] = string.format(
        "mid_cpu_scale=%.1fx (projected 60fps 16.67ms budget%%)  warmup=%df  measure=%df",
        MID_CPU_SCALE, ab.warmupFrames, ab.measureFrames
    )
    lines[#lines + 1] = ""
    lines[#lines + 1] = string.format(
        "%-24s %4s %7s %7s %7s %7s %7s %7s %7s %6s %6s %5s %5s %5s",
        "STAGE", "N", "dt_ms", "d_dt", "upd_us", "drw_us", "tot_us", "p99_us", "mid_ms", "60f%", "gc_KB", "ops", "rays", "stall"
    )
    lines[#lines + 1] = string.rep("-", 124)

    for i = 1, #ab.results do
        local r = ab.results[i]
        if r.n > 0 then
            table.sort(r.totUsArr)
            local dtMean = r.dtSum / r.n
            local dDt = baseDt and (dtMean - baseDt) or 0.0
            local updMean = r.updUsSum / r.n
            local drawMean = r.drawUsSum / r.n
            local totMean = r.totUsSum / r.n
            local p99Us = pctOf(r.totUsArr, 0.99)
            local midMs = (totMean * MID_CPU_SCALE) / 1000.0
            local budPct = (midMs / 16.667) * 100.0
            local gcMean = r.gcSum / r.n
            local opsMean = r.opsSum / r.n
            local raysMean = r.raysSum / r.n
            local totCyc = (r.updCycSum + r.drawCycSum) / r.n
            local expectedCyc = math.max(1.0, totMean * native.cyclesPerUs)
            local effRatio = native.available and (totCyc / expectedCyc) or 1.0
            lines[#lines + 1] = string.format(
                "%-24s %4d %7.3f %+7.3f %7.1f %7.1f %7.1f %7.1f %7.3f %5.1f%% %6.2f %5.0f %5.1f %5.2f",
                r.id, r.n, dtMean, dDt, updMean, drawMean, totMean, p99Us, midMs, budPct,
                gcMean, opsMean, raysMean, effRatio
            )
        end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Notes:"
    lines[#lines + 1] = "  d_dt  = mean engine dt_ms delta vs 01_NOOP_FLOOR (includes DX12 ImGui + m_luaLock + Lua)."
    lines[#lines + 1] = "  stall = actual thread cycles / (wall_us * calibrated_cycles_per_us); <0.70 indicates lock/sleep wait."
    lines[#lines + 1] = "  mid_ms / 60f% = tot_us * 3.0x projected onto a mid-range CPU vs 16.67ms frame budget."
    return table.concat(lines, "\n") .. "\n"
end

local function writeCsv(filename, includeSlots)
    local f, err = io.open(filename, "w")
    if not f then
        rec.status = "write error: " .. tostring(err)
        return false
    end
    f:write(string.format(
        "# kn_dev_prof v1 clock=%s qpc_hz=%.0f noop_us=%.4f noop_gc_b=%.1f scope_pair_us=%.4f cycles_per_us=%.1f jit=%s ops_wrap=%s upd_tid=%d draw_tid=%d frames=%d\n",
        native.available and "KNProf_QPC" or "os.clock",
        native.qpcFreqHz, native.noopUs, native.noopGcB, native.scopePairUs,
        native.cyclesPerUs, jitInfo.statusText, drawWrapMode, native.updTid, native.drawTid, rec.count
    ))
    local hdr = {
        "frame", "stage", "dt_ms",
        "upd_us", "upd_cyc", "upd_per_us",
        "draw_us", "draw_cyc", "draw_per_us",
        "ho_u2d_us", "ho_d2u_us",
        "gc_upd_kb", "gc_draw_kb", "gc_drop_kb",
        "ops_quad", "ops_line", "ops_tri", "ops_rect", "ops_rect_mc", "ops_text",
        "lay_shell", "lay_core", "lay_rib", "lay_ring", "lay_cgnd", "lay_cflt", "lay_cuturn",
        "ray_gs", "ray_gt", "ray_ghit", "ray_gmiss", "ray_gblk",
        "ray_oc", "ray_os", "ray_ov", "ray_od", "ray_obis", "ray_onear", "ray_ohit", "ray_omiss",
        "ray_los", "ray_aud",
        "sol_ic_new", "sol_raw_pts", "samples",
        "rebuilt", "occ_ran", "near_ran", "pulse", "driving", "visible",
    }
    if includeSlots then
        for id = 0, MAX_SLOTS - 1 do
            local nm = SLOT_NAMES[id]
            hdr[#hdr + 1] = "s_" .. nm .. "_us"
            hdr[#hdr + 1] = "s_" .. nm .. "_gc"
        end
    end
    f:write(table.concat(hdr, ",") .. "\n")
    for i = 1, rec.count do
        f:write(rec.rows[i])
        f:write("\n")
    end
    f:close()
    rec.lastFile = filename
    rec.status = string.format("wrote %d frames to %s", rec.count, filename)
    return true
end

function M.stopAbSweep(aborted)
    if not ab.active then return end
    ab.active = false
    M.clearOverrides()
    if ab.hooks and ab.hooks.cfg and ab.savedCfg then
        restoreTableInPlace(ab.hooks.cfg, ab.savedCfg)
    end
    ab.savedCfg = nil
    curFrame.stageTag = "live"
    M.granular = true
    if M.enabled then setJitAttach(true) end

    if rec.active then
        rec.active = false
        writeCsv("KiroshiNav_devprof_ab.csv", false)
    end
    if not aborted and #ab.results > 0 then
        local report = formatAbSummary()
        ab.lastReportText = report
        local sf = io.open("KiroshiNav_devprof_ab_summary.txt", "w")
        if sf then
            sf:write(report)
            sf:close()
            ab.lastSummaryFile = "KiroshiNav_devprof_ab_summary.txt"
        end
        ab.status = "done -> KiroshiNav_devprof_ab_summary.txt"
    else
        ab.status = aborted and "aborted (config restored)" or "idle"
    end
end

function M.startAbSweep(quick)
    if not (ab.hooks and ab.hooks.cfg) then
        ab.status = "error: hooks not bound"
        return
    end
    M.probeEnvironment()
    M.enabled = true
    M.installDrawWrappers()
    setJitAttach(false) -- Keep jit.attach callback overhead out of A/B sweep timings & GC.
    M.granular = false -- Low-overhead mode: only 4 outer native calls/frame for unbiased dt_ms.
    ab.warmupFrames = quick and 30 or 45
    ab.measureFrames = quick and 120 or 240
    ab.savedCfg = deepCopy(ab.hooks.cfg)
    ab.stages = buildAbStages()
    ab.results = {}
    ab.stageIdx = 1
    ab.stageFrame = 0
    ab.pulseTimer = 0.0
    ab.rebuildCounter = 0
    ab.active = true
    ab.status = "running stage 1/" .. tostring(#ab.stages) .. ": " .. ab.stages[1].id

    rec.rows = {}
    rec.count = 0
    rec.elapsed = 0.0
    rec.mode = "ab"
    rec.active = true

    ab.results[1] = makeStageAccum(ab.stages[1])
    applyAbStage(ab.stages[1])
end

function M.startRecording(durationSec)
    M.probeEnvironment()
    M.enabled = true
    M.granular = true
    M.installDrawWrappers()
    setJitAttach(true)
    rec.rows = {}
    rec.count = 0
    rec.elapsed = 0.0
    rec.maxDuration = durationSec or 30.0
    rec.mode = "granular"
    rec.active = true
    rec.status = string.format("recording %.0fs...", rec.maxDuration)
    curFrame.stageTag = "live"
end

function M.stopRecording()
    if not rec.active then return end
    rec.active = false
    local fname = rec.mode == "ab" and "KiroshiNav_devprof_ab.csv" or "KiroshiNav_devprof_trace.csv"
    writeCsv(fname, rec.mode == "granular")
end

function M.resetStats()
    rollFrameCount = 0
    rollSlotFrames = 0
    rollHead = 0
    rollCount = 0
    for i = 0, MAX_SLOTS - 1 do
        rollSlotSumUs[i] = 0.0
        rollSlotSumCyc[i] = 0.0
        rollSlotSumGc[i] = 0.0
        rollSlotSumCalls[i] = 0
        rollSlotMaxUs[i] = 0.0
    end
    jitInfo.tracesStart = 0
    jitInfo.tracesStop = 0
    jitInfo.tracesAbort = 0
    jitInfo.tracesFlush = 0
    jitInfo.abortSites = {}
end

function M.setEnabled(want)
    M.enabled = (want == true)
    if M.enabled then
        M.probeEnvironment()
        M.installDrawWrappers()
        setJitAttach(true)
    else
        if ab.active then M.stopAbSweep(true) end
        if rec.active then M.stopRecording() end
        setJitAttach(false)
    end
end

-- Frame lifecycle callbacks invoked from src/init.lua.
function M.beginUpdate(dt)
    if not M.enabled then return end
    curFrame.seq = curFrame.seq + 1
    curFrame.dtMs = (dt or 0.016) * 1000.0
    resetFrameCounters()

    for i = 0, MAX_SLOTS - 1 do
        slotWallUs[i] = 0.0
        slotCycles[i] = 0.0
        slotCalls[i] = 0
        slotGcKb[i] = 0.0
        slotMaxUs[i] = 0.0
    end
    if native.available then
        Game.KNProf_SlotResetAll()
        Game.KNProf_BeginUpdate()
    else
        curFrame.updStartUs = nowUsFallback()
    end

    local gcNow = collectgarbage("count")
    curFrame.gcDropKb = 0.0
    if curFrame.prevGcKb > 0.0 and gcNow < curFrame.prevGcKb then
        curFrame.gcDropKb = curFrame.prevGcKb - gcNow
    end
    curFrame.gcUpdStart = gcNow

    -- Drive A/B stage timers (forced pulses & rebuild bursts).
    if ab.active then
        if M.override.forcePulse and ab.hooks and ab.hooks.triggerPulse then
            ab.pulseTimer = ab.pulseTimer + (dt or 0.016)
            if ab.pulseTimer >= 0.75 then
                ab.pulseTimer = 0.0
                ab.hooks.triggerPulse("ab_sweep", true, true)
            end
        end
        if M.override.forceRebuildEvery > 0 and ab.hooks and ab.hooks.forceRebuild then
            ab.rebuildCounter = ab.rebuildCounter + 1
            if ab.rebuildCounter >= M.override.forceRebuildEvery then
                ab.rebuildCounter = 0
                ab.hooks.forceRebuild()
            end
        end
    end

    -- Periodic external plugin poll (1 Hz).
    extStats.pollTimer = extStats.pollTimer + (dt or 0.016)
    if extStats.pollTimer >= 1.0 then
        extStats.pollTimer = 0.0
        if extStats.iwnAvailable and InWorldNavigation and InWorldNavigation.GetUpdateStats then
            local ok, st = pcall(function() return InWorldNavigation.GetUpdateStats() end)
            if ok and st ~= nil then
                extStats.iwnText = tostring(st)
            end
        end
    end
end

function M.endUpdate(flags)
    if not M.enabled then return end
    if native.available then
        curFrame.updWallUs = Game.KNProf_EndUpdate()
        curFrame.updCycles = Game.KNProf_UpdCycles()
        curFrame.updPeriodUs = Game.KNProf_UpdPeriodUs()
        native.updTid = Game.KNProf_UpdTid()
        native.handoffD2U = Game.KNProf_HandoffDrawToUpdUs()
    else
        curFrame.updWallUs = math.max(0.0, nowUsFallback() - curFrame.updStartUs)
        curFrame.updCycles = 0.0
        curFrame.updPeriodUs = curFrame.dtMs * 1000.0
    end
    local gcEnd = collectgarbage("count")
    local dGc = gcEnd - curFrame.gcUpdStart
    if dGc < 0.0 then
        curFrame.gcDropKb = curFrame.gcDropKb + (-dGc)
        curFrame.gcUpdKb = 0.0
    else
        curFrame.gcUpdKb = dGc
    end
    curFrame.prevGcKb = gcEnd

    if flags then
        C.samples = flags.samples or 0
        C.route_rebuilt = flags.routeRebuilt and 1 or 0
        C.occ_ran = flags.occRan and 1 or 0
        C.occ_near_ran = flags.occNearRan and 1 or 0
        C.pulse_active = flags.pulseActive and 1 or 0
        C.is_driving = flags.isDriving and 1 or 0
        C.visible = flags.visible and 1 or 0
    end
end

function M.beginDraw()
    if not M.enabled then return end
    M.inDraw = true
    M.drawLayer = "other"
    if native.available then
        Game.KNProf_BeginDraw()
    else
        curFrame.drawStartUs = nowUsFallback()
    end
    local gcNow = collectgarbage("count")
    if curFrame.prevGcKb > 0.0 and gcNow < curFrame.prevGcKb then
        curFrame.gcDropKb = curFrame.gcDropKb + (curFrame.prevGcKb - gcNow)
    end
    curFrame.gcDrawStart = gcNow
end

local function commitFrameRow()
    -- Pull native slot totals when granular mode is enabled.
    if M.granular and native.available then
        for id = 0, MAX_SLOTS - 1 do
            slotWallUs[id] = Game.KNProf_SlotWallUs(id)
            slotCycles[id] = Game.KNProf_SlotCycles(id)
            slotCalls[id] = Game.KNProf_SlotCalls(id)
            slotMaxUs[id] = Game.KNProf_SlotMaxUs(id)
        end
    end

    local ops = totalOps()
    local rays = totalRays()
    local gcTot = curFrame.gcUpdKb + curFrame.gcDrawKb

    -- Update rolling window.
    rollHead = (rollHead % rollCap) + 1
    if rollCount < rollCap then rollCount = rollCount + 1 end
    rollFrameCount = rollFrameCount + 1
    rollUpdUs[rollHead] = curFrame.updWallUs
    rollDrawUs[rollHead] = curFrame.drawWallUs
    rollDtMs[rollHead] = curFrame.dtMs
    rollGcKb[rollHead] = gcTot
    rollUpdCyc[rollHead] = curFrame.updCycles
    rollDrawCyc[rollHead] = curFrame.drawCycles
    rollOps[rollHead] = ops
    rollRays[rollHead] = rays

    if M.granular then
        rollSlotFrames = rollSlotFrames + 1
        for id = 0, MAX_SLOTS - 1 do
            local wu = slotWallUs[id]
            rollSlotSumUs[id] = rollSlotSumUs[id] + wu
            rollSlotSumCyc[id] = rollSlotSumCyc[id] + slotCycles[id]
            rollSlotSumGc[id] = rollSlotSumGc[id] + slotGcKb[id]
            rollSlotSumCalls[id] = rollSlotSumCalls[id] + slotCalls[id]
            if wu > rollSlotMaxUs[id] then rollSlotMaxUs[id] = wu end
        end
    end

    -- Determine whether this frame belongs to an active A/B measurement window
    -- BEFORE transitioning stages so row stageTag and final stage frame are exact.
    local recordThisRow = rec.active
    local abTransition = false
    if ab.active then
        ab.stageFrame = ab.stageFrame + 1
        local inMeasure = (ab.stageFrame > ab.warmupFrames)
        recordThisRow = rec.active and inMeasure
        if inMeasure then
            local acc = ab.results[ab.stageIdx]
            if acc then
                local totUs = curFrame.updWallUs + curFrame.drawWallUs
                acc.n = acc.n + 1
                acc.dtSum = acc.dtSum + curFrame.dtMs
                acc.dtArr[acc.n] = curFrame.dtMs
                acc.updUsSum = acc.updUsSum + curFrame.updWallUs
                acc.updUsArr[acc.n] = curFrame.updWallUs
                acc.drawUsSum = acc.drawUsSum + curFrame.drawWallUs
                acc.drawUsArr[acc.n] = curFrame.drawWallUs
                acc.totUsSum = acc.totUsSum + totUs
                acc.totUsArr[acc.n] = totUs
                acc.updCycSum = acc.updCycSum + curFrame.updCycles
                acc.drawCycSum = acc.drawCycSum + curFrame.drawCycles
                acc.gcSum = acc.gcSum + gcTot
                if curFrame.gcDropKb > 0.1 then acc.gcDrops = acc.gcDrops + 1 end
                acc.opsSum = acc.opsSum + ops
                if ops > acc.opsMax then acc.opsMax = ops end
                acc.raysSum = acc.raysSum + rays
                if rays > acc.raysMax then acc.raysMax = rays end
                if native.handoffU2D >= 0.0 then
                    acc.handoffSum = acc.handoffSum + native.handoffU2D
                    acc.handoffN = acc.handoffN + 1
                end
            end
        end
        if ab.stageFrame >= (ab.warmupFrames + ab.measureFrames) then
            abTransition = true
        end
    end

    if recordThisRow and rec.count < MAX_REC_FRAMES then
        local baseRow = string.format(
            "%d,%s,%.3f,%.2f,%.0f,%.1f,%.2f,%.0f,%.1f,%.1f,%.1f,%.3f,%.3f,%.2f,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d",
            curFrame.seq, curFrame.stageTag, curFrame.dtMs,
            curFrame.updWallUs, curFrame.updCycles, curFrame.updPeriodUs,
            curFrame.drawWallUs, curFrame.drawCycles, curFrame.drawPeriodUs,
            native.handoffU2D, native.handoffD2U,
            curFrame.gcUpdKb, curFrame.gcDrawKb, curFrame.gcDropKb,
            C.ops_quad, C.ops_line, C.ops_tri, C.ops_rect, C.ops_rect_mc, C.ops_text,
            C.layer_shell, C.layer_core, C.layer_ribbon, C.layer_ring, C.layer_call_gnd, C.layer_call_flt, C.layer_call_uturn,
            C.ray_gnd_static, C.ray_gnd_terrain, C.ray_gnd_hit, C.ray_gnd_miss, C.ray_gnd_blocked,
            C.ray_occ_comb, C.ray_occ_static, C.ray_occ_veh, C.ray_occ_dyn, C.ray_occ_bisect, C.ray_occ_near, C.ray_occ_hit, C.ray_occ_miss,
            C.ray_los, C.ray_audio,
            C.sol_ic_newobj, C.sol_raw_pts, C.samples,
            C.route_rebuilt, C.occ_ran, C.occ_near_ran, C.pulse_active, C.is_driving, C.visible
        )
        if rec.mode == "granular" then
            local parts = { baseRow }
            for id = 0, MAX_SLOTS - 1 do
                parts[#parts + 1] = string.format("%.2f,%.3f", slotWallUs[id], slotGcKb[id])
            end
            baseRow = table.concat(parts, ",")
        end
        rec.count = rec.count + 1
        rec.rows[rec.count] = baseRow

        if rec.mode == "granular" then
            rec.elapsed = rec.elapsed + (curFrame.dtMs * 0.001)
            if rec.elapsed >= rec.maxDuration or rec.count >= MAX_REC_FRAMES then
                M.stopRecording()
            end
        end
    end

    if abTransition then
        ab.stageIdx = ab.stageIdx + 1
        ab.stageFrame = 0
        if ab.stageIdx > #ab.stages then
            M.stopAbSweep(false)
        else
            local st = ab.stages[ab.stageIdx]
            ab.results[ab.stageIdx] = makeStageAccum(st)
            ab.status = string.format("running %d/%d: %s", ab.stageIdx, #ab.stages, st.id)
            applyAbStage(st)
        end
    end
end

function M.endDraw()
    if not M.enabled then return end
    M.inDraw = false
    if native.available then
        curFrame.drawWallUs = Game.KNProf_EndDraw()
        curFrame.drawCycles = Game.KNProf_DrawCycles()
        curFrame.drawPeriodUs = Game.KNProf_DrawPeriodUs()
        native.drawTid = Game.KNProf_DrawTid()
        native.handoffU2D = Game.KNProf_HandoffUpdToDrawUs()
    else
        curFrame.drawWallUs = math.max(0.0, nowUsFallback() - curFrame.drawStartUs)
        curFrame.drawCycles = 0.0
        curFrame.drawPeriodUs = curFrame.dtMs * 1000.0
    end
    local gcEnd = collectgarbage("count")
    local dGc = gcEnd - curFrame.gcDrawStart
    if dGc < 0.0 then
        curFrame.gcDropKb = curFrame.gcDropKb + (-dGc)
        curFrame.gcDrawKb = 0.0
    else
        curFrame.gcDrawKb = dGc
    end
    curFrame.prevGcKb = gcEnd
    commitFrameRow()
end

function M.shutdown()
    if ab.active then M.stopAbSweep(true) end
    if rec.active then M.stopRecording() end
    setJitAttach(false)
    M.removeDrawWrappers()
end

-- Rolling summary stats helper for UI and DebugDraw.Plot.
local scratchSort = {}
local function summarizeArr(arr, n)
    if n <= 0 then return 0.0, 0.0, 0.0 end
    local sum = 0.0
    local mx = 0.0
    for i = 1, n do
        local v = arr[i]
        scratchSort[i] = v
        sum = sum + v
        if v > mx then mx = v end
    end
    for i = n + 1, #scratchSort do scratchSort[i] = nil end
    table.sort(scratchSort)
    local p99Idx = math.min(n, math.max(1, math.floor((n - 1) * 0.99 + 0.5) + 1))
    return sum / n, scratchSort[p99Idx], mx
end

function M.getLiveMetrics()
    local n = rollCount
    local uMean, uP99, uMax = summarizeArr(rollUpdUs, n)
    local dMean, dP99, dMax = summarizeArr(rollDrawUs, n)
    local dtMean, dtP99 = summarizeArr(rollDtMs, n)
    local gcMean = summarizeArr(rollGcKb, n)
    local opsMean, _, opsMax = summarizeArr(rollOps, n)
    local raysMean, _, raysMax = summarizeArr(rollRays, n)
    local uCyc = summarizeArr(rollUpdCyc, n)
    local dCyc = summarizeArr(rollDrawCyc, n)
    return {
        n = n,
        updUs = uMean, updP99 = uP99, updMax = uMax,
        drawUs = dMean, drawP99 = dP99, drawMax = dMax,
        totUs = uMean + dMean,
        midMs = (uMean + dMean) * MID_CPU_SCALE * 0.001,
        dtMs = dtMean, dtP99 = dtP99,
        gcKb = gcMean,
        opsMean = opsMean, opsMax = opsMax,
        raysMean = raysMean, raysMax = raysMax,
        updMcyc = uCyc * 1e-6, drawMcyc = dCyc * 1e-6,
    }
end

-- Always-on compact HUD strip (optional, strictly 7-bit ASCII).
function M.drawMiniHud()
    if not (M.enabled and M.showMiniHud) then return end
    local flags = ImGuiWindowFlags.NoDecoration + ImGuiWindowFlags.AlwaysAutoResize
        + ImGuiWindowFlags.NoFocusOnAppearing + ImGuiWindowFlags.NoNav
    ImGui.SetNextWindowPos(16, 16, ImGuiCond.FirstUseEver)
    ImGui.SetNextWindowBgAlpha(0.72)
    if ImGui.Begin("##KiroshiNavDevHud", true, flags) then
        local m = M.getLiveMetrics()
        ImGui.Text(string.format(
            "KN DevProf [%s]  dt=%.2fms (p99 %.2f)  tot=%.0fus (mid %.2fms / %.1f%%)",
            native.available and "QPC" or "os.clock",
            m.dtMs, m.dtP99, m.totUs, m.midMs, (m.midMs / 16.667) * 100.0
        ))
        ImGui.Text(string.format(
            "upd=%.0fus  draw=%.0fus  gc=%.1fKB/f  ops=%.0f(max %.0f)  rays=%.1f(max %.0f)",
            m.updUs, m.drawUs, m.gcKb, m.opsMean, m.opsMax, m.raysMean, m.raysMax
        ))
        if ab.active then
            ImGui.TextColored(1.0, 0.85, 0.25, 1.0, string.format(
                "A/B SWEEP %s  frame %d/%d",
                ab.status, ab.stageFrame, ab.warmupFrames + ab.measureFrames
            ))
        elseif rec.active then
            ImGui.TextColored(1.0, 0.40, 0.35, 1.0, string.format(
                "REC %s: %.1fs / %.0fs (%d frames)",
                rec.mode, rec.elapsed, rec.maxDuration, rec.count
            ))
        end
    end
    ImGui.End()
end

-- Full Dev Lab Profiler tab (strictly 7-bit ASCII).
function M.drawUiTab()
    M.probeEnvironment()

    local en, changedEn = ImGui.Checkbox("Enable Local Dev Profiler", M.enabled)
    if changedEn then M.setEnabled(en) end
    ImGui.SameLine()
    local hud, chHud = ImGui.Checkbox("Live Mini HUD", M.showMiniHud)
    if chHud then M.showMiniHud = hud end
    ImGui.SameLine()
    if ImGui.Button("Reset Rolling") then M.resetStats() end

    -- Environment & clock diagnostics header.
    if native.available then
        ImGui.TextColored(0.35, 0.95, 0.55, 1.0, string.format(
            "Clock: KNProf.dll QPC (%.2f MHz) | Sol2 noop=%.2fus / %.0fB | scopePair=%.2fus | %.2f GHz",
            native.qpcFreqHz * 1e-6, native.noopUs, native.noopGcB, native.scopePairUs,
            native.cyclesPerUs * 0.001
        ))
        ImGui.Text(string.format(
            "Threads: onUpdate TID=%d  onDraw TID=%d (%s) | handoff u->d=%.0fus  d->u=%.0fus",
            native.updTid, native.drawTid,
            (native.updTid ~= 0 and native.drawTid ~= 0 and native.updTid ~= native.drawTid) and "CROSS-THREAD" or "same/pending",
            native.handoffU2D, native.handoffD2U
        ))
    else
        ImGui.TextColored(1.0, 0.65, 0.25, 1.0,
            "Clock: os.clock fallback (1000us ticks) - deploy KNProf.dll to red4ext/plugins/KiroshiNavProf/ and restart game")
    end

    if jitInfo.hasJit then
        ImGui.Text(string.format(
            "LuaJIT: %s (attach=%s, jit.off=%s) | traces start=%d stop=%d abort=%d flush=%d",
            jitInfo.statusText, tostring(jitInfo.hasAttach), tostring(jitInfo.hasOff),
            jitInfo.tracesStart, jitInfo.tracesStop, jitInfo.tracesAbort, jitInfo.tracesFlush
        ))
    else
        ImGui.TextDisabled("LuaJIT API: sandboxed by CET (JIT runs normally; use dev/perf_suite.lua for trace aborts)")
    end
    if extStats.iwnAvailable then
        ImGui.Text("InWorldNavigation: " .. (extStats.iwnText ~= "" and extStats.iwnText or "(waiting)"))
    end
    if extStats.rgAvailable then
        local ft, chFt = ImGui.Checkbox("REDGraph FrameTimer (10s log)", extStats.rgFrameTimer)
        if chFt then
            pcall(function() Game.RG_Set("Diagnostics.FrameTimer", ft and 1 or 0) end)
            extStats.rgFrameTimer = ft
        end
        ImGui.SameLine()
        ImGui.TextDisabled(string.format("(GpuTiming=%s)", extStats.rgGpuTiming and "ON" or "off"))
    end

    ImGui.Separator()
    -- Granular options + recording controls.
    local gr, chGr = ImGui.Checkbox("Granular 35-slot breakdown", M.granular)
    if chGr then M.granular = gr end
    ImGui.SameLine()
    local tr, chTr = ImGui.Checkbox("Time individual PhysX rays", M.timeRays)
    if chTr then M.timeRays = tr end
    ImGui.SameLine()
    local gcs, chGcs = ImGui.Checkbox("Per-slot GC bytes", M.trackGcPerScope)
    if chGcs then M.trackGcPerScope = gcs end

    if not rec.active and not ab.active then
        if ImGui.Button("Record 15s Granular") then M.startRecording(15.0) end
        ImGui.SameLine()
        if ImGui.Button("Record 30s Granular") then M.startRecording(30.0) end
        ImGui.SameLine()
        if ImGui.Button("Run Quick A/B Sweep (~35s)") then M.startAbSweep(true) end
        ImGui.SameLine()
        if ImGui.Button("Run Full A/B Sweep (~75s)") then M.startAbSweep(false) end
    elseif ab.active then
        if ImGui.Button("Abort A/B Sweep") then M.stopAbSweep(true) end
        ImGui.SameLine()
        ImGui.TextColored(1.0, 0.85, 0.25, 1.0, string.format(
            "%s (%d/%d frames)", ab.status, ab.stageFrame, ab.warmupFrames + ab.measureFrames
        ))
    else
        if ImGui.Button("Stop & Save CSV") then M.stopRecording() end
        ImGui.SameLine()
        ImGui.TextColored(1.0, 0.45, 0.35, 1.0, string.format(
            "Recording %.1fs / %.0fs (%d frames)", rec.elapsed, rec.maxDuration, rec.count
        ))
    end
    ImGui.TextDisabled("Rec status: " .. rec.status .. " | A/B status: " .. ab.status)

    -- Live overview numbers.
    if M.enabled then
        ImGui.Separator()
        local m = M.getLiveMetrics()
        ImGui.Text(string.format(
            "Rolling (%d f): dt=%.2fms (p99 %.2f) | upd=%.1fus (p99 %.1f, max %.0f, %.2f Mcyc) | draw=%.1fus (p99 %.1f, max %.0f, %.2f Mcyc)",
            m.n, m.dtMs, m.dtP99,
            m.updUs, m.updP99, m.updMax, m.updMcyc,
            m.drawUs, m.drawP99, m.drawMax, m.drawMcyc
        ))
        ImGui.Text(string.format(
            "Hardware-scaled (%.1fx mid-range CPU): %.2f ms/frame (%.1f%% of 60 FPS budget) | GC=%.2f KB/f (%.0f KB/s)",
            MID_CPU_SCALE, m.midMs, (m.midMs / 16.667) * 100.0,
            m.gcKb, m.gcKb * (1000.0 / math.max(1.0, m.dtMs))
        ))
        ImGui.Text(string.format(
            "Last frame ops=%d [%s] (quad=%d line=%d tri=%d rect=%d rectMC=%d txt=%d) | layers: sh=%d co=%d rib=%d rng=%d cg=%d cf=%d ut=%d",
            totalOps(), drawWrapMode, C.ops_quad, C.ops_line, C.ops_tri, C.ops_rect, C.ops_rect_mc, C.ops_text,
            C.layer_shell, C.layer_core, C.layer_ribbon, C.layer_ring,
            C.layer_call_gnd, C.layer_call_flt, C.layer_call_uturn
        ))
        ImGui.Text(string.format(
            "Last frame rays=%d (gndS=%d gndT=%d occC=%d occS=%d occV=%d occD=%d bis=%d near=%d los=%d aud=%d) | samples=%d rawPts=%d icNew=%d",
            totalRays(), C.ray_gnd_static, C.ray_gnd_terrain,
            C.ray_occ_comb, C.ray_occ_static, C.ray_occ_veh, C.ray_occ_dyn,
            C.ray_occ_bisect, C.ray_occ_near, C.ray_los, C.ray_audio,
            C.samples, C.sol_raw_pts, C.sol_ic_newobj
        ))

        -- Per-slot breakdown table.
        if M.granular and rollSlotFrames > 0 and ImGui.TreeNode("Sub-phase Breakdown (mean / max us, Mcyc, GC KB)##slots") then
            local invF = 1.0 / rollSlotFrames
            ImGui.TextDisabled(string.format("%-18s %8s %8s %8s %7s %7s", "SLOT", "mean_us", "max_us", "Mcyc/f", "gc_KB", "calls/f"))
            for id = 0, MAX_SLOTS - 1 do
                local calls = rollSlotSumCalls[id]
                if calls > 0 then
                    local meanUs = rollSlotSumUs[id] * invF
                    local maxUs = rollSlotMaxUs[id]
                    local mCyc = (rollSlotSumCyc[id] * invF) * 1e-6
                    local meanGc = rollSlotSumGc[id] * invF
                    local meanCalls = calls * invF
                    ImGui.Text(string.format(
                        "%-18s %8.1f %8.1f %8.3f %7.3f %7.2f",
                        SLOT_NAMES[id], meanUs, maxUs, mCyc, meanGc, meanCalls
                    ))
                end
            end
            ImGui.TreePop()
        end

        -- Manual live overrides for quick ad-hoc A/B checks.
        if not ab.active and ImGui.TreeNode("Manual Live Isolation Overrides##ov") then
            M.override.bypassAll = ImGui.Checkbox("Bypass all (0-cost floor)", M.override.bypassAll)
            ImGui.SameLine()
            M.override.skipDraw = ImGui.Checkbox("Skip onDraw", M.override.skipDraw)
            ImGui.SameLine()
            M.override.idleCtxOnly = ImGui.Checkbox("updateContext only", M.override.idleCtxOnly)
            M.override.disableNearRefresh = ImGui.Checkbox("Disable near-vehicle occ refresh", M.override.disableNearRefresh)
            ImGui.SameLine()
            local jOff, chJ = ImGui.Checkbox("jit.off on hot funcs", M.override.jitHotOff)
            if chJ then
                M.override.jitHotOff = jOff
                setJitHotOff(jOff)
            end
            ImGui.Text("Overlay mode:")
            for _, mode in ipairs({ "normal", "bg_drawlist", "window", "empty_window", "skip_empty_begin" }) do
                ImGui.SameLine()
                if ImGui.RadioButton(mode .. "##ovm", M.override.overlayMode == mode) then
                    M.override.overlayMode = mode
                end
            end
            ImGui.Text("Callout mode:")
            for _, mode in ipairs({ "normal", "ground_aa", "ground_solid", "ground_quad2", "float_icon", "off" }) do
                ImGui.SameLine()
                if ImGui.RadioButton(mode .. "##com", M.override.calloutMode == mode) then
                    M.override.calloutMode = mode
                end
            end
            if ImGui.Button("Reset Overrides") then M.clearOverrides() end
            ImGui.TreePop()
        end

        -- Top live JIT abort sites if jit.attach is available.
        if jitInfo.tracesAbort > 0 and ImGui.TreeNode(string.format("Live LuaJIT Trace Aborts (%d total)##jitab", jitInfo.tracesAbort)) then
            local list = {}
            for k, v in pairs(jitInfo.abortSites) do
                list[#list + 1] = { k = k, v = v }
            end
            table.sort(list, function(a, b) return a.v > b.v end)
            local lim = math.min(20, #list)
            for i = 1, lim do
                ImGui.Text(string.format("%5dx  %s", list[i].v, list[i].k))
            end
            ImGui.TreePop()
        end

        -- Last A/B sweep report preview.
        if ab.lastReportText ~= "" and ImGui.TreeNode("Last A/B Sweep Summary##absum") then
            ImGui.TextUnformatted(ab.lastReportText)
            ImGui.TreePop()
        end
    end
end

return M

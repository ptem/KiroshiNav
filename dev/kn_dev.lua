-- Local-only KiroshiNav Dev Lab bootstrapper.
-- Loaded optionally by src/init.lua via pcall(require, "kn_dev").
-- Deployed ONLY when running ./scripts/deploy.sh --dev; never included in scripts/package.sh releases.

local Prof = require("kn_prof")
local Geom = require("kn_geom_debug")
local Repro = require("kn_repro")

local Dev = {
    prof = Prof,
    geom = Geom,
    repro = Repro,
    SLOT = Prof.SLOT,
    override = Prof.override,
    showWindow = true,
}

local geomCtx = {}

function Dev.onInit(hooks)
    Prof.probeEnvironment()
    Geom.probe()
    Prof.bindHooks(hooks)
    Repro.bindHooks(hooks)
    Prof.installDrawWrappers()
end

function Dev.onShutdown()
    Prof.shutdown()
    Geom.shutdown()
end

function Dev.scopeBegin(slot)
    Prof.scopeBegin(slot)
end

function Dev.scopeEnd(slot)
    Prof.scopeEnd(slot)
end

function Dev.setDrawLayer(layer)
    Prof.setDrawLayer(layer)
end

function Dev.hide2dBeam()
    return Geom.opts.enabled and Geom.opts.hide2dBeam and (not Prof.ab.active)
end

-- Unified ray capture fan-out for DebugDraw inspector AND 30s dashcam repro recorder.
function Dev.shouldCaptureGroundRays()
    return Geom.shouldCaptureGroundRays() or Repro.shouldCaptureGroundRays()
end

function Dev.beginGroundRebuild()
    Geom.beginGroundRebuild()
    Repro.beginGroundRebuild()
end

function Dev.recordGroundRay(x, y, fromZ, toZ, hitZ, hit, blocked, fromTerrain, nx, ny, nz)
    Geom.recordGroundRay(x, y, fromZ, toZ, hitZ, hit, blocked, fromTerrain, nx, ny, nz)
    Repro.recordGroundRay(x, y, fromZ, toZ, hitZ, hit, blocked, fromTerrain, nx, ny, nz)
end

function Dev.shouldCaptureOccRays()
    return Geom.shouldCaptureOccRays() or Repro.shouldCaptureOccRays()
end

function Dev.beginOccPass()
    Geom.beginOccPass()
    Repro.beginOccPass()
end

function Dev.recordOccRay(fx, fy, fz, tx, ty, tz, hit, kind, isBisect, isNear, hx, hy, hz)
    Geom.recordOccRay(fx, fy, fz, tx, ty, tz, hit, kind, isBisect, isNear, hx, hy, hz)
    Repro.recordOccRay(fx, fy, fz, tx, ty, tz, hit, kind, isBisect, isNear, hx, hy, hz)
end

function Dev.syncReproPause()
    Repro.setPaused(Prof.ab.active or Prof.rec.active)
end

function Dev.updateGeom(route, state, occMap, cfg)
    Dev.syncReproPause()
    if (not Geom.opts.enabled) or Prof.ab.active then return end
    Prof.scopeBegin(Prof.SLOT.geom_dbg)
    geomCtx.route = route
    geomCtx.state = state
    geomCtx.occMap = occMap
    geomCtx.cfg = cfg
    geomCtx.abActive = Prof.ab.active
    geomCtx.profMetrics = (Prof.enabled and Geom.opts.showDebugPlots) and Prof.getLiveMetrics() or nil
    Geom.update(geomCtx)
    Prof.scopeEnd(Prof.SLOT.geom_dbg)
end

function Dev.drawUi(overlayOpen)
    if Prof.enabled and Prof.showMiniHud then
        Prof.drawMiniHud()
    end
    Repro.drawToast()
    if not (overlayOpen and Dev.showWindow) then return end

    ImGui.SetNextWindowSize(800, 580, ImGuiCond.FirstUseEver)
    if ImGui.Begin("KiroshiNav Dev Lab (Local Only)", true) then
        if ImGui.BeginTabBar("##kndevtabs") then
            if ImGui.BeginTabItem("Profiler & A/B Lab") then
                Prof.drawUiTab()
                ImGui.EndTabItem()
            end
            if ImGui.BeginTabItem("3D Geometry & Rays") then
                Geom.drawUiTab()
                ImGui.EndTabItem()
            end
            if ImGui.BeginTabItem("30s Dashcam Repro") then
                Repro.drawUiTab()
                ImGui.EndTabItem()
            end
            ImGui.EndTabBar()
        end
    end
    ImGui.End()
end

return Dev

local Config = require("config")
local Route = require("route")
local Audio = require("audio")
local Profiles = require("profiles")
local Previews = require("previews")
local Perf = require("perf")

local UI = {}

local profileUi = {
    driving = { selId = nil, saveOpen = false, nameBuf = "", descBuf = "", err = nil, status = nil, confirmAction = nil, undoSnap = nil, undoLabel = nil },
    walking = { selId = nil, saveOpen = false, nameBuf = "", descBuf = "", err = nil, status = nil, confirmAction = nil, undoSnap = nil, undoLabel = nil },
    audio   = { selId = nil, saveOpen = false, nameBuf = "", descBuf = "", err = nil, status = nil, confirmAction = nil, undoSnap = nil, undoLabel = nil },
}
local confirmResetAll = false
local showTelemetry = false
local previewModeDriving = 2 -- 0=Steady, 1=Initial Pulse, 2=Pulse -> Decay -> Steady
local previewModeWalking = 2

local OCC_MODES = { "ghost", "hide", "off" }
local OCC_LABELS = { "Ghost (dim behind obstacles)", "Hide behind obstacles", "Off" }
local INTERMITTENT_MODES = { "both", "driving", "walking" }
local INTERMITTENT_LABELS = { "Driving + Walking", "Driving only", "Walking only" }
local OCT_LABELS = {
    "Octave 1", "Octave 2", "Octave 3",
    "Octave 4", "Octave 5", "Octave 6", "Octave 7",
}
local HARMONY_SHORT = {
    none = "Unison", fifth = "+P5", octave = "+Oct",
    major = "Major", minor = "Minor", sus2 = "Sus2", sus4 = "Sus4",
}
local DIR_KEYS = { "up", "down" }
local DIR_LABELS = { "Up (Ascending)", "Down (Descending)" }

function UI.onOverlayClose()
    confirmResetAll = false
    for _, ui in pairs(profileUi) do
        ui.saveOpen = false
        ui.confirmAction = nil
        ui.err = nil
    end
end

local function formatDefault(v, suffix)
    if type(v) == "boolean" then
        return v and "On" or "Off"
    elseif type(v) == "number" then
        local numStr
        if math.floor(v) == v then
            numStr = string.format("%d", v)
        else
            numStr = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")
        end
        return suffix and (numStr .. suffix) or numStr
    elseif type(v) == "table" and #v == 3 then
        return string.format("RGB(%d, %d, %d)", v[1], v[2], v[3])
    end
    return tostring(v)
end

local function tip(text, defaultVal, suffix)
    if ImGui.IsItemHovered() then
        ImGui.BeginTooltip()
        if ImGui.PushTextWrapPos then ImGui.PushTextWrapPos(340.0) end
        ImGui.TextUnformatted(text)
        if defaultVal ~= nil then
            ImGui.TextColored(0.62, 0.78, 0.92, 1.0, "Default: " .. formatDefault(defaultVal, suffix))
        end
        if ImGui.PopTextWrapPos then ImGui.PopTextWrapPos() end
        ImGui.EndTooltip()
    end
end

local function beginGroup(label)
    if ImGui.CollapsingHeader then
        return ImGui.CollapsingHeader(label)
    end
    ImGui.Text(label)
    return true
end

local function sectionHeader(title, id, targetTbl, defaultTbl, keys, tipText)
    ImGui.Text(title)
    ImGui.SameLine()
    local clicked = (ImGui.SmallButton or ImGui.Button)("Reset##" .. id)
    tip(tipText or ("Reset " .. title:gsub(":$", "") .. " to defaults."))
    if clicked then
        for _, k in ipairs(keys) do
            targetTbl[k] = Config.deepCopy(defaultTbl[k])
        end
        return true
    end
    return false
end

local function colorPickerRow(label, curRgb, defRgb, tipText)
    local col = { (curRgb[1] or 255) / 255.0, (curRgb[2] or 255) / 255.0, (curRgb[3] or 255) / 255.0 }
    local newCol, cc = ImGui.ColorEdit3(label, col)
    tip(tipText, defRgb)
    if cc and type(newCol) == "table" then
        return {
            math.max(0, math.min(255, math.floor((newCol[1] or 0) * 255.0 + 0.5))),
            math.max(0, math.min(255, math.floor((newCol[2] or 0) * 255.0 + 0.5))),
            math.max(0, math.min(255, math.floor((newCol[3] or 0) * 255.0 + 0.5))),
        }, true
    end
    return curRgb, false
end

local function drawProfileBar(ctx, scope, tagId)
    local cfg = ctx.cfg
    local profileStore = ctx.profileStore
    local ui = profileUi[scope]
    local entries = Profiles.list(scope, profileStore)
    if #entries == 0 then return false end

    local matched = Profiles.detectMatch(scope, cfg, profileStore)

    local selIdx = 1
    if ui.selId then
        local found = false
        for i, e in ipairs(entries) do
            if e.id == ui.selId then
                selIdx = i
                found = true
                break
            end
        end
        if not found then ui.selId = nil end
    end
    if not ui.selId then
        if matched then
            for i, e in ipairs(entries) do
                if e.id == matched.id then
                    selIdx = i
                    break
                end
            end
        end
        ui.selId = entries[selIdx].id
    end

    local labels = {}
    for i, e in ipairs(entries) do
        labels[i] = e.builtin and ("[Preset] " .. e.name) or ("[Custom] " .. e.name)
    end

    ImGui.Text("Profile:")
    ImGui.SameLine()
    if matched then
        local tag = matched.builtin and matched.name or (matched.name .. " (Custom)")
        ImGui.TextColored(0.52, 0.88, 1.0, 1.0, tag)
    else
        ImGui.TextColored(1.0, 0.82, 0.42, 1.0, "Custom (unsaved)")
    end

    local newIdx, selChanged = ImGui.Combo("##prof_sel_" .. tagId, selIdx - 1, labels, #labels)
    if selChanged then
        selIdx = newIdx + 1
        ui.selId = entries[selIdx].id
        ui.confirmAction = nil
        ui.err = nil
        ui.status = nil
    end
    tip("Select a preset or saved profile to inspect its description. Click Load to apply it.")

    local sel = entries[selIdx]
    if sel and sel.description and sel.description ~= "" then
        if ImGui.TextWrapped then
            ImGui.PushStyleColor(ImGuiCol.Text, 0.72, 0.82, 0.90, 1.0)
            ImGui.TextWrapped(sel.description)
            ImGui.PopStyleColor()
        else
            ImGui.TextColored(0.72, 0.82, 0.90, 1.0, sel.description)
        end
    end

    local changed = false
    local scopeLabel = scope == "driving" and "Driving" or (scope == "walking" and "Walking" or "Audio")

    if ImGui.Button("Load##prof_load_" .. tagId) then
        local ok, prevSnap = Profiles.apply(scope, sel, cfg)
        if ok then
            ui.undoSnap = prevSnap
            ui.undoLabel = matched and matched.name or "previous settings"
            ui.confirmAction = nil
            ui.err = nil
            ui.status = "Loaded '" .. sel.name .. "'."
            if scope == "audio" then
                Audio.stopTrace(0.05, true)
            end
            changed = true
        end
    end
    tip(scope == "audio"
        and "Apply the selected audio profile. Keeps master volume, enable switches, and driving/walking volume multipliers."
        or ("Apply the selected " .. scopeLabel .. " profile. Keeps the enable toggle."))

    if ui.undoSnap then
        ImGui.SameLine()
        if ImGui.Button("Revert##prof_undo_" .. tagId) then
            local curSnap = Profiles.captureSnapshot(scope, cfg)
            local curLabel = matched and matched.name or "previous settings"
            if Profiles.applySnapshot(scope, ui.undoSnap, cfg) then
                local restoredLabel = ui.undoLabel or "previous settings"
                ui.undoSnap = curSnap
                ui.undoLabel = curLabel
                ui.confirmAction = nil
                ui.err = nil
                ui.status = "Reverted to " .. restoredLabel .. "."
                if scope == "audio" then
                    Audio.stopTrace(0.05, true)
                end
                changed = true
            end
        end
        tip("Swap back to " .. (ui.undoLabel or "previous settings") .. ". Click again to A/B compare.")
    end

    ImGui.SameLine()
    if ImGui.Button("Save As...##prof_saveopen_" .. tagId) then
        ui.saveOpen = not ui.saveOpen
        ui.confirmAction = nil
        ui.err = nil
        if ui.saveOpen and ui.nameBuf == "" then
            ui.nameBuf = "My " .. scopeLabel
            ui.descBuf = ""
        end
    end
    tip("Save current " .. scopeLabel .. " settings as a custom profile in profiles.json.")

    if sel and not sel.builtin then
        ImGui.SameLine()
        if ImGui.Button("Update##prof_upd_" .. tagId) then
            ui.confirmAction = "overwrite"
            ui.saveOpen = false
            ui.err = nil
        end
        tip("Overwrite '" .. sel.name .. "' with current " .. scopeLabel .. " settings.")

        ImGui.SameLine()
        if ImGui.Button("Delete##prof_del_" .. tagId) then
            ui.confirmAction = "delete"
            ui.saveOpen = false
            ui.err = nil
        end
        tip("Delete custom profile '" .. sel.name .. "' from profiles.json.")
    end

    if scope == "audio" and sel and cfg.audio.enabled then
        local function previewSelectedAudio(kind)
            local pCfg = {
                audio = {
                    enabled = true,
                    masterVolume = cfg.audio.masterVolume,
                    drivingEnabled = cfg.audio.drivingEnabled,
                    drivingVolume = cfg.audio.drivingVolume,
                    walkingEnabled = cfg.audio.walkingEnabled,
                    walkingVolume = cfg.audio.walkingVolume,
                },
            }
            if Profiles.apply("audio", sel, pCfg) then
                Audio.stopTrace(0.03)
                Audio.auditionTrace(kind, pCfg, ctx.state.isDriving)
            end
        end
        local pBtn = ImGui.SmallButton or ImGui.Button
        ImGui.TextColored(0.66, 0.80, 0.90, 1.0, "Preview:")
        ImGui.SameLine()
        if pBtn("Turn (L)##prof_prev_l_" .. tagId) then previewSelectedAudio("left") end
        tip("Preview '" .. sel.name .. "' on a 90-degree left turn.")
        ImGui.SameLine()
        if pBtn("S-Bend##prof_prev_s_" .. tagId) then previewSelectedAudio("sbend") end
        tip("Preview '" .. sel.name .. "' on a 4-segment S-bend.")
        ImGui.SameLine()
        if pBtn("U-Turn##prof_prev_u_" .. tagId) then previewSelectedAudio("uturn_left") end
        tip("Preview '" .. sel.name .. "' on a left-shoulder U-turn.")
        ImGui.SameLine()
        if pBtn("Arrive##prof_prev_a_" .. tagId) then previewSelectedAudio("arrive") end
        tip("Preview '" .. sel.name .. "' on an arrival cue.")
        ImGui.SameLine()
        if pBtn("Stop##prof_prev_x_" .. tagId) then Audio.stopTrace(0.05, true) end
        tip("Stop audio preview.")
    end

    if ui.saveOpen then
        local nVal = ImGui.InputText("Name##prof_name_" .. tagId, ui.nameBuf or "", 48)
        if type(nVal) == "string" then ui.nameBuf = nVal end
        local dVal = ImGui.InputText("Notes##prof_desc_" .. tagId, ui.descBuf or "", 140)
        if type(dVal) == "string" then ui.descBuf = dVal end

        if ImGui.Button("Save Profile##prof_dosave_" .. tagId) then
            local entry, errMsg = Profiles.saveCustom(scope, ui.nameBuf, ui.descBuf, cfg, profileStore, ctx.profilesPath)
            if entry then
                ui.selId = entry.id
                ui.saveOpen = false
                ui.nameBuf = ""
                ui.descBuf = ""
                ui.err = nil
                ui.status = "Saved '" .. entry.name .. "'."
            else
                ui.err = errMsg or "Failed to save profile."
            end
        end
        ImGui.SameLine()
        if ImGui.Button("Cancel##prof_cancelsave_" .. tagId) then
            ui.saveOpen = false
            ui.err = nil
        end
    end

    if ui.confirmAction == "overwrite" and sel and not sel.builtin then
        ImGui.TextColored(1.0, 0.80, 0.35, 1.0, "Overwrite '" .. sel.name .. "'?")
        if ImGui.Button("Yes, Overwrite##prof_upd_yes_" .. tagId) then
            if Profiles.overwriteCustom(scope, sel.id, cfg, profileStore, ctx.profilesPath) then
                ui.status = "Updated '" .. sel.name .. "'."
            end
            ui.confirmAction = nil
        end
        ImGui.SameLine()
        if ImGui.Button("Cancel##prof_upd_no_" .. tagId) then
            ui.confirmAction = nil
        end
    elseif ui.confirmAction == "delete" and sel and not sel.builtin then
        ImGui.TextColored(1.0, 0.45, 0.40, 1.0, "Delete '" .. sel.name .. "'?")
        if ImGui.Button("Yes, Delete##prof_del_yes_" .. tagId) then
            local removedName = sel.name
            if Profiles.deleteCustom(scope, sel.id, profileStore, ctx.profilesPath) then
                ui.selId = nil
                ui.status = "Deleted '" .. removedName .. "'."
            end
            ui.confirmAction = nil
        end
        ImGui.SameLine()
        if ImGui.Button("Cancel##prof_del_no_" .. tagId) then
            ui.confirmAction = nil
        end
    end

    if ui.err then
        ImGui.TextColored(1.0, 0.42, 0.38, 1.0, ui.err)
    elseif ui.status then
        ImGui.TextColored(0.50, 0.90, 0.65, 1.0, ui.status)
    end

    return changed
end

local function drawBeamBasicsAndLayers(ctx, tagId, prof, defProf, isDriving, previewMode)
    local cfg = ctx.cfg
    local changed = false
    local v, c

    local nearMax = isDriving and 100.0 or 30.0
    local farMin = isDriving and 5.0 or 3.0
    local farMax = isDriving and 300.0 or 120.0

    if ImGui.GetCursorScreenPos and ImGui.GetWindowDrawList then
        local px, py = ImGui.GetCursorScreenPos()
        local availW = 390.0
        if ImGui.GetContentRegionAvail then
            local aw = ImGui.GetContentRegionAvail()
            if aw and aw > 120.0 then availW = aw end
        end
        local prevH = 100.0
        local previewRgb = Route.colorForState((ctx.currentRoute and ctx.currentRoute.state) or "quest", cfg)
        Previews.drawBeamPreview(ImGui.GetWindowDrawList(), px, py, availW, prevH, {
            rgb = previewRgb,
            profile = prof,
            cfg = cfg,
            isDriving = isDriving,
            previewMode = previewMode,
            timeSec = ctx.runtimeSec,
        })
        if ImGui.InvisibleButton then
            if ImGui.InvisibleButton("##beam_preview_" .. tagId, availW, prevH) then
                previewMode = (previewMode + 1) % 3
            end
            tip("Live beam preview. Click to cycle: Steady -> Initial Pulse -> Pulse Decay.")
        elseif ImGui.Dummy then
            ImGui.Dummy(availW, prevH)
        end
    end

    ImGui.Separator()
    if sectionHeader("Beam:", tagId .. "_beam_basic", prof, defProf, {
        "steadyScope", "nearOffset", "nearOffsetSpeedMult", "farFade", "steadyLuminosity", "pulseLuminosity"
    }, "Reset basic beam scope, near offset, far fade, and shared luminosity.") then
        changed = true
    end

    local sModes = { "full", "turns" }
    local sLabels = { "Full route", "Turns only" }
    local sIdx = prof.steadyScope == "turns" and 1 or 0
    local defScopeLabel = defProf.steadyScope == "turns" and sLabels[2] or sLabels[1]
    local newScope, sc = ImGui.Combo("Steady-State Scope##" .. tagId, sIdx, sLabels, 2)
    if sc then prof.steadyScope = sModes[newScope + 1]; changed = true end
    tip("Where the steady-state beam stays visible between pulses: along the full route ahead, or only around upcoming turns.", defScopeLabel)

    v, c = ImGui.SliderFloat("Near Offset (m)##" .. tagId, prof.nearOffset or 0.0, 0.0, nearMax, "%.1f")
    if c then
        prof.nearOffset = v
        if (not prof.separateLayerFades) and prof.farFade < prof.nearOffset then
            prof.farFade = math.min(farMax, math.max(farMin, prof.nearOffset))
        end
        changed = true
    end
    tip("Distance in front of V where all beam layers begin (measured from V in both FPP and TPP). Acts as the 0 mph floor.", defProf.nearOffset, "m")

    if isDriving then
        v, c = ImGui.SliderFloat("Speed Near-Offset Mult##" .. tagId, prof.nearOffsetSpeedMult or 0.0, 0.0, 2.0, "%.2f")
        if c then
            prof.nearOffsetSpeedMult = v
            changed = true
        end
        tip("Adds vehicle speed (m/s) x multiplier onto Near Offset while driving. 0.00 disables speed scaling.", defProf.nearOffsetSpeedMult)
    end

    if not prof.separateLayerFades then
        v, c = ImGui.SliderFloat("Far Fade (m)##shared_" .. tagId, prof.farFade, farMin, farMax, "%.0f")
        if c then prof.farFade = v; changed = true end
        tip("Distance ahead of V where the steady-state beam fades out (Full route mode).", defProf.farFade, "m")
    end

    if not prof.separateLayerLuminosity then
        v, c = ImGui.SliderFloat("Steady Luminosity##shared_" .. tagId, prof.steadyLuminosity, 0.0, 1.60, "%.2f")
        if c then prof.steadyLuminosity = v; changed = true end
        tip("Steady-state brightness for all layers. Values above 1.00 brighten toward white.", defProf.steadyLuminosity)

        v, c = ImGui.SliderFloat("Pulse Luminosity##shared_" .. tagId, prof.pulseLuminosity, 0.0, 1.60, "%.2f")
        if c then prof.pulseLuminosity = v; changed = true end
        tip("Peak brightness during a pulse before decaying back to steady state. Values above 1.00 brighten toward white.", defProf.pulseLuminosity)
    end

    if prof.separateLayerFades or prof.separateLayerLuminosity then
        ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Per-layer fade/luminosity active (see Advanced: Beam Layers).")
    end

    return changed, previewMode
end

local function drawCalloutSection(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c

    local resetKeys = {
        "showCallout", "calloutStyle", "calloutHeight", "calloutIconScale", "calloutTextScale",
        "calloutLuminosity", "calloutPulseLuminosity", "calloutPulseDecay",
        isDriving and "showChainedHint" or "elevationThreshold",
        "showDestinationCallout", "destinationRadius",
    }
    if sectionHeader("Turn & Destination Callouts:", tagId .. "_tag", prof, defProf, resetKeys,
        "Reset turn callout and destination settings to defaults.") then
        changed = true
    end

    v, c = ImGui.Checkbox("Show Turn Callout##" .. tagId, prof.showCallout)
    if c then prof.showCallout = v; changed = true end
    tip("Show a turn indicator and distance at the next upcoming turn.", defProf.showCallout)

    if prof.showCallout then
        local cStyles = { "ground", "icon" }
        local cLabels = { "Ground (asphalt chevrons)", "Icon (floating arrow)" }
        local cIdx = prof.calloutStyle == "icon" and 1 or 0
        local defStyleLabel = defProf.calloutStyle == "icon" and cLabels[2] or cLabels[1]
        local newCS, csc = ImGui.Combo("Callout Style##" .. tagId, cIdx, cLabels, 2)
        if csc then prof.calloutStyle = cStyles[newCS + 1]; changed = true end
        tip("Ground draws curved chevrons flat on the road/walkway. Icon draws a floating 3D arrow above the turn.", defStyleLabel)

        if prof.calloutStyle == "icon" then
            local hLo, hHi = isDriving and 0.25 or 0.20, isDriving and 3.5 or 2.4
            v, c = ImGui.SliderFloat("Height (m)##" .. tagId, prof.calloutHeight, hLo, hHi, "%.2f")
            if c then prof.calloutHeight = v; changed = true end
            tip("Height in meters above the ground for the floating turn icon.", defProf.calloutHeight, "m")
        end

        v, c = ImGui.SliderFloat("Icon Scale##" .. tagId, prof.calloutIconScale, 0.0, 3.0, "%.2fx")
        if c then prof.calloutIconScale = v; changed = true end
        tip("Scale multiplier for the turn arrow or chevrons. 0.00x hides the icon.", defProf.calloutIconScale, "x")

        v, c = ImGui.SliderFloat("Text Scale##" .. tagId, prof.calloutTextScale, 0.0, 3.0, "%.2fx")
        if c then prof.calloutTextScale = v; changed = true end
        tip("Scale multiplier for the distance text. 0.00x hides the text.", defProf.calloutTextScale, "x")

        v, c = ImGui.SliderFloat("Steady Luminosity##tag_" .. tagId, prof.calloutLuminosity, 0.0, 1.60, "%.2f")
        if c then prof.calloutLuminosity = v; changed = true end
        tip("Steady-state brightness of the turn callout. 0.00 shows it only during pulses.", defProf.calloutLuminosity)

        v, c = ImGui.SliderFloat("Pulse Luminosity##tag_" .. tagId, prof.calloutPulseLuminosity, 0.0, 1.60, "%.2f")
        if c then prof.calloutPulseLuminosity = v; changed = true end
        tip("Peak brightness of the turn callout when a pulse reaches the turn.", defProf.calloutPulseLuminosity)

        v, c = ImGui.SliderFloat("Callout Pulse Decay (s)##tag_" .. tagId, prof.calloutPulseDecay, 0.15, 6.0, "%.2f")
        if c then prof.calloutPulseDecay = v; changed = true end
        tip("Seconds for the callout to fade from pulse brightness back to steady brightness.", defProf.calloutPulseDecay, "s")

        if isDriving then
            v, c = ImGui.Checkbox("Show Chained Turn Hint##" .. tagId, prof.showChainedHint)
            if c then prof.showChainedHint = v; changed = true end
            tip("Show a smaller secondary arrow when another turn follows immediately after.", defProf.showChainedHint)
        else
            v, c = ImGui.SliderFloat("Elevation Cue Threshold (m)##" .. tagId, prof.elevationThreshold, 1.5, 6.0, "%.1f")
            if c then prof.elevationThreshold = v; changed = true end
            tip("Vertical height difference required before showing an up/down arrow for stairs or elevators.", defProf.elevationThreshold, "m")
        end
    end

    v, c = ImGui.Checkbox("Show Destination Icon##" .. tagId, prof.showDestinationCallout ~= false)
    if c then prof.showDestinationCallout = v; changed = true end
    tip("Show the destination diamond and distance at the final waypoint.", defProf.showDestinationCallout)

    v, c = ImGui.SliderFloat("Destination Ring Radius (m)##" .. tagId, prof.destinationRadius, 0.0, isDriving and 5.0 or 3.0, "%.2f")
    if c then prof.destinationRadius = v; changed = true end
    tip("Radius of the ground ring at the destination or door threshold. 0.00 disables it.", defProf.destinationRadius, "m")

    return changed
end

local function drawAdvancedBeamLayers(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c
    local nearMax = isDriving and 100.0 or 30.0
    local farMin = isDriving and 5.0 or 3.0
    local farMax = isDriving and 300.0 or 120.0
    local radMin = isDriving and 0.10 or 0.05
    local radMax = isDriving and 2.50 or 1.00

    if not beginGroup("Advanced: Beam Layers (Core / Shell / Ribbon)##" .. tagId) then
        return false
    end

    if sectionHeader("Layer Splits & Shared Timing:", tagId .. "_layers_all", prof, defProf, {
        "separateLayerFades", "nearFade", "farFade",
        "separateLayerLuminosity", "steadyLuminosity", "pulseLuminosity",
        "separateLayerDecay", "pulseDecay",
        "coreWidth", "coreLuminosity", "coreNearFade", "coreFarFade", "pulseCoreWidth", "pulseCoreLuminosity", "pulseCoreDecay",
        "shellWidth", "shellLuminosity", "shellNearFade", "shellFarFade", "pulseShellWidth", "pulseShellLuminosity", "pulseShellDecay",
        "ribbonWidth", "ribbonRadius", "ribbonLuminosity", "ribbonNearFade", "ribbonFarFade", "pulseRibbonWidth", "pulseRibbonRadius", "pulseRibbonLuminosity", "pulseRibbonDecay",
    }, "Reset all Core, Shell, and Ribbon layer settings to defaults.") then
        changed = true
    end

    v, c = ImGui.Checkbox("Separate Near/Far Fade per Layer##" .. tagId, prof.separateLayerFades)
    if c then
        if v and not prof.separateLayerFades then
            local sameN = math.abs(prof.coreNearFade - prof.shellNearFade) < 0.05 and math.abs(prof.coreNearFade - prof.ribbonNearFade) < 0.05
            local sameF = math.abs(prof.coreFarFade - prof.shellFarFade) < 0.05 and math.abs(prof.coreFarFade - prof.ribbonFarFade) < 0.05
            if sameN then
                prof.coreNearFade = prof.nearFade
                prof.shellNearFade = prof.nearFade
                prof.ribbonNearFade = prof.nearFade
            end
            if sameF then
                prof.coreFarFade = prof.farFade
                prof.shellFarFade = prof.farFade
                prof.ribbonFarFade = prof.farFade
            end
        end
        prof.separateLayerFades = v
        changed = true
    end
    tip("Configure Near Fade and Far Fade independently for Core, Shell, and Ribbon.", defProf.separateLayerFades)

    if not prof.separateLayerFades then
        v, c = ImGui.SliderFloat("Near Fade (m)##shared_" .. tagId, prof.nearFade, 0.0, nearMax, "%.1f")
        if c then prof.nearFade = v; changed = true end
        tip("Fade-in ramp length past Near Offset for all layers (0.0m starts crisply at Near Offset).", defProf.nearFade, "m")
    end

    v, c = ImGui.Checkbox("Separate Luminosity per Layer##" .. tagId, prof.separateLayerLuminosity)
    if c then
        if v and not prof.separateLayerLuminosity then
            local sameSL = math.abs(prof.coreLuminosity - prof.shellLuminosity) < 0.02 and math.abs(prof.coreLuminosity - prof.ribbonLuminosity) < 0.02
            local samePL = math.abs(prof.pulseCoreLuminosity - prof.pulseShellLuminosity) < 0.02 and math.abs(prof.pulseCoreLuminosity - prof.pulseRibbonLuminosity) < 0.02
            if sameSL then
                prof.coreLuminosity = prof.steadyLuminosity
                prof.shellLuminosity = prof.steadyLuminosity
                prof.ribbonLuminosity = prof.steadyLuminosity
            end
            if samePL then
                prof.pulseCoreLuminosity = prof.pulseLuminosity
                prof.pulseShellLuminosity = prof.pulseLuminosity
                prof.pulseRibbonLuminosity = prof.pulseLuminosity
            end
        end
        prof.separateLayerLuminosity = v
        changed = true
    end
    tip("Configure steady and pulse brightness independently for Core, Shell, and Ribbon.", defProf.separateLayerLuminosity)

    v, c = ImGui.Checkbox("Separate Pulse Decay per Layer##" .. tagId, prof.separateLayerDecay)
    if c then
        if v and not prof.separateLayerDecay then
            local sameD = math.abs(prof.pulseCoreDecay - prof.pulseShellDecay) < 0.02 and math.abs(prof.pulseCoreDecay - prof.pulseRibbonDecay) < 0.02
            if sameD then
                prof.pulseCoreDecay = prof.pulseDecay
                prof.pulseShellDecay = prof.pulseDecay
                prof.pulseRibbonDecay = prof.pulseDecay
            end
        end
        prof.separateLayerDecay = v
        changed = true
    end
    tip("Configure pulse decay duration independently for Core, Shell, and Ribbon.", defProf.separateLayerDecay)

    if not prof.separateLayerDecay then
        v, c = ImGui.SliderFloat("Pulse Decay (s)##shared_" .. tagId, prof.pulseDecay, 0.15, 5.0, "%.2f")
        if c then prof.pulseDecay = v; changed = true end
        tip("Seconds for all layers to fade from pulse back to steady state.", defProf.pulseDecay, "s")
    end

    if beginGroup("Core (Center Line)##" .. tagId) then
        if sectionHeader("Core:", tagId .. "_core", prof, defProf, {
            "coreWidth", "coreLuminosity", "coreNearFade", "coreFarFade", "pulseCoreWidth", "pulseCoreLuminosity", "pulseCoreDecay"
        }, "Reset Core layer settings.") then changed = true end

        if prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##core_" .. tagId, prof.coreNearFade, 0.0, nearMax, "%.1f")
            if c then prof.coreNearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for the Core line.", defProf.coreNearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##core_" .. tagId, prof.coreFarFade, farMin, farMax, "%.0f")
            if c then prof.coreFarFade = v; changed = true end
            tip("Distance ahead of V where steady-state Core fades out.", defProf.coreFarFade, "m")
        end

        v, c = ImGui.SliderFloat("Steady Width##core_" .. tagId, prof.coreWidth, 0.0, 4.0, "%.2f")
        if c then prof.coreWidth = v; changed = true end
        tip("Steady-state thickness of the center line. 0.00 hides it at steady state.", defProf.coreWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##core_" .. tagId, prof.coreLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.coreLuminosity = v; changed = true end
            tip("Steady-state brightness of the center line. Values above 1.00 brighten toward white.", defProf.coreLuminosity)
        end

        v, c = ImGui.SliderFloat("Pulse Width##core_" .. tagId, prof.pulseCoreWidth, 0.0, 4.0, "%.2f")
        if c then prof.pulseCoreWidth = v; changed = true end
        tip("Peak thickness of the center line during a pulse.", defProf.pulseCoreWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Pulse Luminosity##core_" .. tagId, prof.pulseCoreLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseCoreLuminosity = v; changed = true end
            tip("Peak brightness of the center line during a pulse.", defProf.pulseCoreLuminosity)
        end

        if prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##core_" .. tagId, prof.pulseCoreDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseCoreDecay = v; changed = true end
            tip("Seconds for Core to decay from pulse back to steady state.", defProf.pulseCoreDecay, "s")
        end
    end

    if beginGroup("Shell (Soft Glow)##" .. tagId) then
        if sectionHeader("Shell:", tagId .. "_shell", prof, defProf, {
            "shellWidth", "shellLuminosity", "shellNearFade", "shellFarFade", "pulseShellWidth", "pulseShellLuminosity", "pulseShellDecay"
        }, "Reset Shell layer settings.") then changed = true end

        if prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##shell_" .. tagId, prof.shellNearFade, 0.0, nearMax, "%.1f")
            if c then prof.shellNearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for the Shell glow.", defProf.shellNearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##shell_" .. tagId, prof.shellFarFade, farMin, farMax, "%.0f")
            if c then prof.shellFarFade = v; changed = true end
            tip("Distance ahead of V where steady-state Shell fades out.", defProf.shellFarFade, "m")
        end

        v, c = ImGui.SliderFloat("Steady Width##shell_" .. tagId, prof.shellWidth, 0.0, 4.0, "%.2f")
        if c then prof.shellWidth = v; changed = true end
        tip("Steady-state width of the glow around the center line. 0.00 hides it at steady state.", defProf.shellWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##shell_" .. tagId, prof.shellLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.shellLuminosity = v; changed = true end
            tip("Steady-state brightness of the Shell glow.", defProf.shellLuminosity)
        end

        v, c = ImGui.SliderFloat("Pulse Width##shell_" .. tagId, prof.pulseShellWidth, 0.0, 4.0, "%.2f")
        if c then prof.pulseShellWidth = v; changed = true end
        tip("Peak width of the Shell glow during a pulse.", defProf.pulseShellWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Pulse Luminosity##shell_" .. tagId, prof.pulseShellLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseShellLuminosity = v; changed = true end
            tip("Peak brightness of the Shell glow during a pulse.", defProf.pulseShellLuminosity)
        end

        if prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##shell_" .. tagId, prof.pulseShellDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseShellDecay = v; changed = true end
            tip("Seconds for Shell to decay from pulse back to steady state.", defProf.pulseShellDecay, "s")
        end
    end

    if beginGroup("Ribbon (Outer Rails)##" .. tagId) then
        if sectionHeader("Ribbon:", tagId .. "_rib", prof, defProf, {
            "ribbonWidth", "ribbonRadius", "ribbonLuminosity", "ribbonNearFade", "ribbonFarFade",
            "pulseRibbonWidth", "pulseRibbonRadius", "pulseRibbonLuminosity", "pulseRibbonDecay"
        }, "Reset Ribbon layer settings.") then changed = true end

        if prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##rib_" .. tagId, prof.ribbonNearFade, 0.0, nearMax, "%.1f")
            if c then prof.ribbonNearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for the outer rails.", defProf.ribbonNearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##rib_" .. tagId, prof.ribbonFarFade, farMin, farMax, "%.0f")
            if c then prof.ribbonFarFade = v; changed = true end
            tip("Distance ahead of V where steady-state outer rails fade out.", defProf.ribbonFarFade, "m")
        end

        v, c = ImGui.SliderFloat("Steady Width##rib_" .. tagId, prof.ribbonWidth, 0.0, 4.0, "%.2f")
        if c then prof.ribbonWidth = v; changed = true end
        tip("Steady-state thickness of the twin outer rails. 0.00 hides them at steady state.", defProf.ribbonWidth)

        v, c = ImGui.SliderFloat("Steady Radius (m)##rib_" .. tagId, prof.ribbonRadius, radMin, radMax, "%.2f")
        if c then prof.ribbonRadius = v; changed = true end
        tip("Half-width in meters between the center line and each outer rail at steady state.", defProf.ribbonRadius, "m")

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##rib_" .. tagId, prof.ribbonLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.ribbonLuminosity = v; changed = true end
            tip("Steady-state brightness of the outer rails.", defProf.ribbonLuminosity)
        end

        v, c = ImGui.SliderFloat("Pulse Width##rib_" .. tagId, prof.pulseRibbonWidth, 0.0, 4.0, "%.2f")
        if c then prof.pulseRibbonWidth = v; changed = true end
        tip("Peak thickness of the outer rails during a pulse.", defProf.pulseRibbonWidth)

        v, c = ImGui.SliderFloat("Pulse Radius (m)##rib_" .. tagId, prof.pulseRibbonRadius, radMin, radMax, "%.2f")
        if c then prof.pulseRibbonRadius = v; changed = true end
        tip("Half-width in meters from the center line during a pulse before settling to Steady Radius.", defProf.pulseRibbonRadius, "m")

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Pulse Luminosity##rib_" .. tagId, prof.pulseRibbonLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseRibbonLuminosity = v; changed = true end
            tip("Peak brightness of the outer rails during a pulse.", defProf.pulseRibbonLuminosity)
        end

        if prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##rib_" .. tagId, prof.pulseRibbonDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseRibbonDecay = v; changed = true end
            tip("Seconds for Ribbon width, radius, and brightness to decay back to steady state.", defProf.pulseRibbonDecay, "s")
        end
    end

    return changed
end

local function drawAdvancedHorizonAndPulse(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c

    if not beginGroup("Advanced: Horizon, Turns & Pulse Travel##" .. tagId) then
        return false
    end

    if sectionHeader("Lookahead, Turns & Pulse:", tagId .. "_curve_pulse", prof, defProf, {
        "timeHorizon", "minHorizon", "maxHorizon", "turnAngleThreshold", "turnLeadIn", "turnLeadOut", "pulseReach", "pulseSpeed"
    }, "Reset lookahead, turn detection, and pulse travel settings.") then
        changed = true
    end

    local timeMin, timeMax = isDriving and 3.0 or 1.5, isDriving and 12.0 or 10.0
    local minProxLo, minProxHi = isDriving and 35.0 or 10.0, isDriving and 150.0 or 60.0
    local maxProxLo, maxProxHi = isDriving and 100.0 or 20.0, isDriving and 350.0 or 120.0
    local angMin, angMax = isDriving and 15.0 or 18.0, isDriving and 60.0 or 65.0
    local liMin, liMax, liFmt = isDriving and 8.0 or 1.5, isDriving and 45.0 or 10.0, isDriving and "%.0f" or "%.1f"
    local loMin, loMax, loFmt = isDriving and 6.0 or 1.5, isDriving and 35.0 or 10.0, isDriving and "%.0f" or "%.1f"
    local rLo, rHi = isDriving and 80.0 or 25.0, isDriving and 320.0 or 120.0
    local sLo, sHi = isDriving and 25.0 or 6.0, isDriving and 320.0 or 100.0

    v, c = ImGui.SliderFloat("Turn Lookahead Time (s)##" .. tagId, prof.timeHorizon, timeMin, timeMax, "%.1f")
    if c then prof.timeHorizon = v; changed = true end
    tip("Seconds ahead (speed x time) that upcoming turns activate, clamped between Min and Max Proximity.", defProf.timeHorizon, "s")

    v, c = ImGui.SliderFloat("Min Turn Proximity (m)##" .. tagId, prof.minHorizon, minProxLo, minProxHi, "%.0f")
    if c then
        prof.minHorizon = v
        if prof.maxHorizon < prof.minHorizon then prof.maxHorizon = prof.minHorizon end
        changed = true
    end
    tip("Minimum distance ahead where turns activate when slow or stopped.", defProf.minHorizon, "m")

    v, c = ImGui.SliderFloat("Max Turn Proximity (m)##" .. tagId, prof.maxHorizon, maxProxLo, maxProxHi, "%.0f")
    if c then
        prof.maxHorizon = v
        if prof.minHorizon > prof.maxHorizon then prof.minHorizon = prof.maxHorizon end
        changed = true
    end
    tip("Maximum distance ahead where turns can activate at high speed.", defProf.maxHorizon, "m")

    v, c = ImGui.SliderFloat("Turn Angle Threshold (deg)##" .. tagId, prof.turnAngleThreshold, angMin, angMax, "%.0f")
    if c then prof.turnAngleThreshold = v; changed = true end
    tip("Minimum bend angle treated as a turn. Increase to ignore gentler curves.", defProf.turnAngleThreshold, " deg")

    if prof.steadyScope == "turns" then
        v, c = ImGui.SliderFloat("Turn Lead-In (m)##" .. tagId, prof.turnLeadIn, liMin, liMax, liFmt)
        if c then prof.turnLeadIn = v; changed = true end
        tip("Meters before the turn apex where the steady-state turn segment begins (Turns only mode).", defProf.turnLeadIn, "m")

        v, c = ImGui.SliderFloat("Turn Lead-Out (m)##" .. tagId, prof.turnLeadOut, loMin, loMax, loFmt)
        if c then prof.turnLeadOut = v; changed = true end
        tip("Meters past the turn apex where the steady-state turn segment ends (Turns only mode).", defProf.turnLeadOut, "m")
    end

    ImGui.Separator()
    v, c = ImGui.SliderFloat("Pulse Reach (m)##" .. tagId, prof.pulseReach, rLo, rHi, "%.0f")
    if c then prof.pulseReach = v; changed = true end
    tip("Maximum distance ahead that a pulse travels along the route.", defProf.pulseReach, "m")

    v, c = ImGui.SliderFloat("Pulse Speed (m/s)##" .. tagId, prof.pulseSpeed, sLo, sHi, "%.0f")
    if c then prof.pulseSpeed = v; changed = true end
    tip("Travel speed of the pulse wavefront along the route.", defProf.pulseSpeed, " m/s")

    return changed
end

local function drawGeneralTab(cfg, DEF)
    local changed = false
    local v, c

    if sectionHeader("Behavior & Display:", "gen_core", cfg, DEF, {
        "prioritizePoi", "offRoadFallback", "overspeedWarn", "curveSparseChords", "pruneSpurs",
        "opacity", "smoothFade", "autoExposure", "daylightBoost",
        "occlusionMode", "occlusionDynamic", "ghostAlpha", "occlusionMargin", "occlusionFade"
    }, "Reset behavior, display, occlusion, and route cleanup settings.") then changed = true end

    v, c = ImGui.Checkbox("Prioritize Custom Waypoint over Quest", cfg.prioritizePoi)
    if c then cfg.prioritizePoi = v; changed = true end
    tip("Track a custom map pin instead of the active quest when both are set.", DEF.prioritizePoi)

    v, c = ImGui.Checkbox("Off-Road Direct Bearing", cfg.offRoadFallback)
    if c then cfg.offRoadFallback = v; changed = true end
    tip("Draw a terrain-following straight bearing when far off the road network or when road GPS has no path.", DEF.offRoadFallback)

    v, c = ImGui.Checkbox("High-Speed Turn Warning", cfg.overspeedWarn)
    if c then cfg.overspeedWarn = v; changed = true end
    tip("Show sharp turns earlier and speed up callout animation and audio lead time when approaching faster than braking distance.", DEF.overspeedWarn)

    v, c = ImGui.SliderFloat("Master Opacity", cfg.opacity, 0.15, 1.0, "%.2f")
    if c then cfg.opacity = v; changed = true end
    tip("Overall opacity of the route beam, callouts, and wrong-way indicator.", DEF.opacity)

    v, c = ImGui.Checkbox("Smooth Visibility Fade", cfg.smoothFade)
    if c then cfg.smoothFade = v; changed = true end
    tip("Fade navigation in and out over ~0.2s on ADS, dialogue, combat, and vehicle transitions instead of hard-cutting.", DEF.smoothFade)

    v, c = ImGui.Checkbox("Auto-Exposure (Daylight Boost)", cfg.autoExposure)
    if c then cfg.autoExposure = v; changed = true end
    tip("Boost brightness outdoors during midday hours; dampened automatically indoors and at night.", DEF.autoExposure)

    if cfg.autoExposure then
        v, c = ImGui.SliderFloat("Daylight Boost", (cfg.daylightBoost == nil and 0.28 or cfg.daylightBoost) * 100.0, 0.0, 60.0, "+%.0f%%")
        if c then cfg.daylightBoost = v / 100.0; changed = true end
        tip("Maximum midday brightness and opacity boost outdoors.", (DEF.daylightBoost or 0.28) * 100.0, "%")
    end

    ImGui.Separator()
    local occIdx = cfg.occlusionMode == "ghost" and 0 or (cfg.occlusionMode == "hide" and 1 or 2)
    local defOccLabel = DEF.occlusionMode == "ghost" and OCC_LABELS[1] or (DEF.occlusionMode == "hide" and OCC_LABELS[2] or OCC_LABELS[3])
    local newOcc, oc = ImGui.Combo("Obstacle Occlusion", occIdx, OCC_LABELS, 3)
    if oc then cfg.occlusionMode = OCC_MODES[newOcc + 1]; changed = true end
    tip("How ground-projected beams and chevrons behave behind walls and terrain. Floating turn icons are never occluded.", defOccLabel)

    if cfg.occlusionMode == "ghost" then
        v, c = ImGui.SliderFloat("Ghost Alpha", cfg.ghostAlpha, 0.04, 0.40, "%.2f")
        if c then cfg.ghostAlpha = v; changed = true end
        tip("Opacity multiplier for occluded segments in Ghost mode.", DEF.ghostAlpha)
    end

    if cfg.occlusionMode ~= "off" then
        v, c = ImGui.Checkbox("Include Vehicles & Dynamic Props", cfg.occlusionDynamic)
        if c then cfg.occlusionDynamic = v; changed = true end
        tip("Also occlude ground beams and chevrons behind traffic and movable props (up to 90m driving, 32m walking). Floating turn icons are not occluded.", DEF.occlusionDynamic)

        if beginGroup("Advanced: Occlusion Tuning##gen_occ") then
            v, c = ImGui.SliderFloat("Occlusion Margin (m)", cfg.occlusionMargin == nil and 0.0 or cfg.occlusionMargin, 0.0, 1.50, "%.2f")
            if c then cfg.occlusionMargin = v; changed = true end
            tip("Extra distance before and after an obstacle edge treated as occluded (hides bevel/collider mismatch).", DEF.occlusionMargin, "m")

            v, c = ImGui.SliderFloat("Occlusion Fade (m)", cfg.occlusionFade == nil and 1.30 or cfg.occlusionFade, 0.0, 2.50, "%.2f")
            if c then cfg.occlusionFade = v; changed = true end
            tip("Distance over which the beam fades into occluded state before an obstacle edge (0.00m = hard cut).", DEF.occlusionFade, "m")
        end
    end

    if beginGroup("Advanced: Route Cleanup##gen_route_adv") then
        v, c = ImGui.Checkbox("Curve Sparse GPS Segments", cfg.curveSparseChords ~= false)
        if c then cfg.curveSparseChords = v; changed = true end
        tip("Fit a smooth curve across long (>18m) sparse GPS segments on curving bridges and roads instead of a straight chord.", DEF.curveSparseChords)

        v, c = ImGui.Checkbox("Prune GPS Spurs & Detour Loops", cfg.pruneSpurs ~= false)
        if c then cfg.pruneSpurs = v; changed = true end
        tip("Collapse narrow out-and-back GPS spikes and detour loops when line-of-sight is clear.", DEF.pruneSpurs)
    end

    ImGui.Separator()
    if sectionHeader("Auto-Hide Contexts:", "gen_hide", cfg, DEF, {
        "hideInCombat", "hideInAds", "hideInDialogue", "hideIndoors", "hideInAutodrive", "hideAsPassenger", "hideOnMetro", "hideWhenVehicleOff", "hideWithoutRadarLens"
    }, "Reset all auto-hide checkboxes.") then changed = true end

    v, c = ImGui.Checkbox("Combat", cfg.hideInCombat); if c then cfg.hideInCombat = v; changed = true end
    tip("Hide navigation during active combat.", DEF.hideInCombat)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("ADS (Foot)", cfg.hideInAds); if c then cfg.hideInAds = v; changed = true end
    tip("Hide walking navigation while aiming down sights.", DEF.hideInAds)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Dialogue", cfg.hideInDialogue); if c then cfg.hideInDialogue = v; changed = true end
    tip("Hide navigation during dialogue scenes and cutscenes.", DEF.hideInDialogue)

    v, c = ImGui.Checkbox("Indoors (Foot)", cfg.hideIndoors); if c then cfg.hideIndoors = v; changed = true end
    tip("Hide walking navigation inside interiors. Does not affect driving in tunnels or garages.", DEF.hideIndoors)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Autodrive", cfg.hideInAutodrive); if c then cfg.hideInAutodrive = v; changed = true end
    tip("Hide navigation while autodrive is active.", DEF.hideInAutodrive)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Passenger", cfg.hideAsPassenger); if c then cfg.hideAsPassenger = v; changed = true end
    tip("Hide navigation when riding as a passenger.", DEF.hideAsPassenger)

    v, c = ImGui.Checkbox("Metro", cfg.hideOnMetro); if c then cfg.hideOnMetro = v; changed = true end
    tip("Hide navigation on the NCART metro.", DEF.hideOnMetro)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Vehicle Off (EVS)", cfg.hideWhenVehicleOff); if c then cfg.hideWhenVehicleOff = v; changed = true end
    tip("Hide driving navigation and defer mount pulse until vehicle power/ignition turns on (compatible with Enhanced Vehicle System; auto-releases if moving).", DEF.hideWhenVehicleOff)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("No Radar Lens (IC)", cfg.hideWithoutRadarLens); if c then cfg.hideWithoutRadarLens = v; changed = true end
    tip("Hide navigation when Immersive Cyberware is installed and the Kiroshi Radar lens is not equipped (respects Immersive Cyberware's Radar setting).", DEF.hideWithoutRadarLens)

    ImGui.Separator()
    if sectionHeader("Wrong-Way Indicator:", "gen_uturn", cfg, DEF, {
        "showUTurnDriving", "showUTurnWalking", "uTurnSuppressWhenClosing",
        "uTurnShowRim", "uTurnShowGlow", "uTurnLuminosity", "uTurnPosX", "uTurnPosY", "uTurnDelay", "uTurnWalkDelay"
    }, "Reset wrong-way indicator settings.") then changed = true end

    v, c = ImGui.Checkbox("Driving##uturn", cfg.showUTurnDriving); if c then cfg.showUTurnDriving = v; changed = true end
    tip("Show an on-screen U-turn indicator when driving the wrong way.", DEF.showUTurnDriving)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Walking##uturn", cfg.showUTurnWalking); if c then cfg.showUTurnWalking = v; changed = true end
    tip("Show an on-screen turn-around indicator when walking the wrong way.", DEF.showUTurnWalking)

    if cfg.showUTurnDriving or cfg.showUTurnWalking then
        v, c = ImGui.SliderFloat("Luminosity##uturn", cfg.uTurnLuminosity == nil and 1.0 or cfg.uTurnLuminosity, 0.10, 1.60, "%.2f")
        if c then cfg.uTurnLuminosity = v; changed = true end
        tip("Brightness and opacity multiplier for the wrong-way indicator.", DEF.uTurnLuminosity)

        if beginGroup("Advanced: Wrong-Way Layout & Timing##gen_uturn_adv") then
            v, c = ImGui.Checkbox("Only when moving away from target", cfg.uTurnSuppressWhenClosing)
            if c then cfg.uTurnSuppressWhenClosing = v; changed = true end
            tip("Suppress automatic wrong-way cues while straight-line distance to the objective is decreasing (ignores shortcuts and reversing).", DEF.uTurnSuppressWhenClosing)

            v, c = ImGui.Checkbox("Curved Rim Lines", cfg.uTurnShowRim ~= false)
            if c then cfg.uTurnShowRim = v; changed = true end
            tip("Draw curved flanking lines on either side of the U-turn arrow.", DEF.uTurnShowRim)
            ImGui.SameLine()
            v, c = ImGui.Checkbox("Edge Glow", cfg.uTurnShowGlow ~= false)
            if c then cfg.uTurnShowGlow = v; changed = true end
            tip("Draw soft background glow behind the U-turn arrow.", DEF.uTurnShowGlow)

            local screenW, screenH = 1920, 1080
            if GetDisplayResolution then
                local okRes, rw, rh = pcall(GetDisplayResolution)
                if okRes and type(rw) == "number" and rw > 0 and type(rh) == "number" and rh > 0 then
                    screenW = math.floor(rw + 0.5)
                    screenH = math.floor(rh + 0.5)
                end
            end
            local curUX, curUY, defUX, defUY = Config.resolveUTurnPos(cfg, screenW, screenH)

            v, c = ImGui.SliderFloat("Horizontal Position (px)", curUX, 0.0, screenW, "%.0f px")
            if c then cfg.uTurnPosX = math.floor(v + 0.5); changed = true end
            tip("Screen X position in pixels (Ctrl+Click to type an exact value).", defUX, " px")

            v, c = ImGui.SliderFloat("Vertical Position (px)", curUY, 0.0, screenH, "%.0f px")
            if c then cfg.uTurnPosY = math.floor(v + 0.5); changed = true end
            tip("Screen Y position in pixels (Ctrl+Click to type an exact value).", defUY, " px")

            if cfg.showUTurnDriving then
                v, c = ImGui.SliderFloat("Driving Delay (s)", cfg.uTurnDelay, 0.2, 2.5, "%.2f")
                if c then cfg.uTurnDelay = v; changed = true end
                tip("Seconds driving the wrong way before the indicator appears.", DEF.uTurnDelay, "s")
            end

            if cfg.showUTurnWalking then
                v, c = ImGui.SliderFloat("Walking Delay (s)", cfg.uTurnWalkDelay, 0.5, 5.0, "%.1f")
                if c then cfg.uTurnWalkDelay = v; changed = true end
                tip("Seconds walking away from the route before the indicator appears.", DEF.uTurnWalkDelay, "s")
            end
        end
    end

    return changed
end

local function drawColorsTab(cfg, DEF, currentRoute)
    local changed = false
    local v, c

    if currentRoute then
        local activeRgb = Route.colorForState(currentRoute.state, cfg)
        ImGui.Text("Active Marker:")
        ImGui.SameLine()
        ImGui.TextColored(
            (activeRgb[1] or 255) / 255.0,
            (activeRgb[2] or 255) / 255.0,
            (activeRgb[3] or 255) / 255.0,
            1.0,
            Route.categoryLabel(currentRoute.state)
        )
        if showTelemetry and ((currentRoute.rawVariant and currentRoute.rawVariant ~= "") or (currentRoute.rawWidgetState and currentRoute.rawWidgetState ~= "")) then
            local vShort = (currentRoute.rawVariant or ""):gsub("^.*:%s*", ""):gsub("%s*%([^)]*%)$", "")
            local ws = currentRoute.rawWidgetState or ""
            ImGui.TextColored(0.62, 0.74, 0.84, 1.0, string.format("Tag: variant=%s | state=%s",
                vShort ~= "" and vShort or "n/a", ws ~= "" and ws or "n/a"))
        end
    else
        ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Active Marker: None")
    end

    ImGui.Separator()
    if sectionHeader("Color Mode:", "col_mode", cfg, DEF, {
        "followMinimapColor", "customColor"
    }, "Reset color mode and single override color.") then changed = true end

    v, c = ImGui.Checkbox("Color by Marker Type", cfg.followMinimapColor)
    if c then cfg.followMinimapColor = v; changed = true end
    tip("Match route color to the tracked marker category. Uncheck to use one fixed color for all routes.", DEF.followMinimapColor)

    if not cfg.followMinimapColor then
        local newCol, cc = colorPickerRow("Override Color", cfg.customColor, DEF.customColor,
            "Fixed RGB color used for all routes when Color by Marker Type is off.")
        if cc then cfg.customColor = newCol; changed = true end
    else
        ImGui.Separator()
        local markerKeys = {}
        for _, entry in ipairs(Route.MARKER_CATEGORIES) do
            markerKeys[#markerKeys + 1] = entry.key
        end
        if not cfg.markerColors then
            cfg.markerColors = Config.deepCopy(DEF.markerColors)
        end
        if sectionHeader("Marker Category Colors:", "col_markers", cfg.markerColors, DEF.markerColors, markerKeys,
            "Reset all marker category colors to defaults.") then changed = true end

        for _, entry in ipairs(Route.MARKER_CATEGORIES) do
            local cur = cfg.markerColors[entry.key] or DEF.markerColors[entry.key]
            local newCol, cc = colorPickerRow(entry.label .. "##mc_" .. entry.key, cur, DEF.markerColors[entry.key], entry.tip)
            if cc then
                cfg.markerColors[entry.key] = newCol
                changed = true
            end
        end
    end

    return changed
end

local function drawPulseTab(cfg, DEF)
    local changed = false
    local v, c
    local p, pd = cfg.pulse, DEF.pulse

    v, c = ImGui.Checkbox("Enable Auto-Pulse", p.enabled)
    if c then p.enabled = v; changed = true end
    tip("Fire pulses automatically on events and/or on a periodic interval. Manual keybind still works when off.", pd.enabled)

    if p.enabled then
        ImGui.Separator()
        if sectionHeader("Event Triggers:", "pls_evt", p, pd, {
            "onScanner", "onNewRoute", "onRecalc", "onMount", "onTurn", "onTrajectoryShift", "onDestination", "autoCooldown", "independentEventTimers"
        }, "Reset event pulse triggers and cooldown settings.") then changed = true end

        v, c = ImGui.Checkbox("Approaching a Turn", p.onTurn); if c then p.onTurn = v; changed = true end
        tip("Pulse once when approaching an upcoming turn, S-bend, or U-turn.", pd.onTurn)

        v, c = ImGui.Checkbox("Forks, Exits & Ramps (visual only)", p.onTrajectoryShift); if c then p.onTrajectoryShift = v; changed = true end
        tip("Silent visual pulse for 12-29 deg forks, highway off-ramps, and steep ramps or stairs.", pd.onTrajectoryShift)

        v, c = ImGui.Checkbox("Approaching Destination / Portal", p.onDestination); if c then p.onDestination = v; changed = true end
        tip("Pulse once on final approach to the destination or door/elevator threshold.", pd.onDestination)

        v, c = ImGui.Checkbox("Activating Scanner", p.onScanner); if c then p.onScanner = v; changed = true end
        tip("Pulse when opening the scanner.", pd.onScanner)

        v, c = ImGui.Checkbox("New Waypoint / Quest", p.onNewRoute); if c then p.onNewRoute = v; changed = true end
        tip("Pulse when selecting a new destination or switching tracked quests.", pd.onNewRoute)

        v, c = ImGui.Checkbox("Route Recalculation", p.onRecalc); if c then p.onRecalc = v; changed = true end
        tip("Pulse when the route recalculates after leaving the path.", pd.onRecalc)

        v, c = ImGui.Checkbox("Mounting a Vehicle", p.onMount); if c then p.onMount = v; changed = true end
        tip("Pulse once when entering a vehicle (waits for ignition if Vehicle Off auto-hide is on).", pd.onMount)

        ImGui.Separator()
        if sectionHeader("Periodic Pulse:", "pls_int", p, pd, {
            "intermittentEnabled", "intermittentMovingOnly", "intermittentMode", "intermittentInterval", "intermittentResetOnPulse", "intermittentResetsAutoCd"
        }, "Reset periodic pulse settings.") then changed = true end

        v, c = ImGui.Checkbox("Enable Periodic Pulse", p.intermittentEnabled); if c then p.intermittentEnabled = v; changed = true end
        tip("Fire a route pulse repeatedly on a fixed interval.", pd.intermittentEnabled)

        if p.intermittentEnabled then
            v, c = ImGui.SliderFloat("Interval (s)", p.intermittentInterval, 0.5, 20.0, "%.1f")
            if c then p.intermittentInterval = v; changed = true end
            tip("Seconds between periodic pulses.", pd.intermittentInterval, "s")

            local iIdx = p.intermittentMode == "both" and 0 or (p.intermittentMode == "driving" and 1 or 2)
            local defIModeLabel = pd.intermittentMode == "both" and INTERMITTENT_LABELS[1] or (pd.intermittentMode == "driving" and INTERMITTENT_LABELS[2] or INTERMITTENT_LABELS[3])
            local newIMode, ic = ImGui.Combo("Mode##pls_mode", iIdx, INTERMITTENT_LABELS, 3)
            if ic then p.intermittentMode = INTERMITTENT_MODES[newIMode + 1]; changed = true end
            tip("Which locomotion modes run the periodic timer.", defIModeLabel)

            v, c = ImGui.Checkbox("Only while moving", p.intermittentMovingOnly); if c then p.intermittentMovingOnly = v; changed = true end
            tip("Pause the periodic timer while stopped or parked.", pd.intermittentMovingOnly)
        end

        ImGui.Separator()
        if beginGroup("Advanced: Cooldowns & Timers##pls_adv") then
            v, c = ImGui.SliderFloat("Event Cooldown (s)", p.autoCooldown, 0.5, 6.0, "%.1f")
            if c then p.autoCooldown = v; changed = true end
            tip("Minimum seconds between automatic event pulses.", pd.autoCooldown, "s")

            v, c = ImGui.Checkbox("Independent event cooldowns", p.independentEventTimers)
            if c then p.independentEventTimers = v; changed = true end
            tip("Track separate cooldown timers per event type instead of sharing one global cooldown.", pd.independentEventTimers)

            if p.intermittentEnabled then
                v, c = ImGui.Checkbox("Other pulses reset periodic timer", p.intermittentResetOnPulse)
                if c then p.intermittentResetOnPulse = v; changed = true end
                tip("Restart the periodic timer whenever a manual or event pulse fires.", pd.intermittentResetOnPulse)

                v, c = ImGui.Checkbox("Periodic pulse resets event cooldown", p.intermittentResetsAutoCd)
                if c then p.intermittentResetsAutoCd = v; changed = true end
                tip("Restart the event cooldown whenever a periodic pulse fires.", pd.intermittentResetsAutoCd)
            end
        end
    end

    ImGui.Separator()
    ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Bind manual Pulse and Toggle keys in CET -> Bindings.")
    return changed
end

local function drawAudioTab(ctx, cfg, DEF)
    local changed = false
    local v, c
    local state = ctx.state
    local currentRoute = ctx.currentRoute
    local a, ad = cfg.audio, DEF.audio

    v, c = ImGui.Checkbox("Enable Spatial Audio", a.enabled)
    if c then a.enabled = v; changed = true end
    tip("Play directional 3D audio cues via AudioXL for turns, U-turns, and arrivals.", ad.enabled)

    local stText, stOk = Audio.getTracerStatus()
    if stOk then
        ImGui.TextColored(0.45, 0.90, 0.65, 1.0, stText)
    else
        ImGui.TextColored(1.0, 0.72, 0.32, 1.0, stText)
    end

    ImGui.Separator()
    if drawProfileBar(ctx, "audio", "aud") then changed = true end

    if a.enabled then
        ImGui.Separator()
        if sectionHeader("Mix & Cues:", "aud_mix_top", a, ad, {
            "masterVolume", "drivingEnabled", "drivingVolume", "walkingEnabled", "walkingVolume", "occlusion"
        }, "Reset audio volume, locomotion toggles, and wall muffling.") then changed = true end

        v, c = ImGui.SliderFloat("Master Volume", a.masterVolume, 0.0, 1.5, "%.2f")
        if c then a.masterVolume = v; changed = true end
        tip("Overall volume multiplier for all navigation audio cues.", ad.masterVolume)

        v, c = ImGui.Checkbox("Driving Audio", a.drivingEnabled)
        if c then a.drivingEnabled = v; changed = true end
        tip("Play audio cues while driving.", ad.drivingEnabled)
        if a.drivingEnabled then
            v, c = ImGui.SliderFloat("Driving Volume", a.drivingVolume, 0.0, 1.5, "%.2f")
            if c then a.drivingVolume = v; changed = true end
            tip("Volume multiplier for driving cues.", ad.drivingVolume)
        end

        v, c = ImGui.Checkbox("Walking Audio", a.walkingEnabled)
        if c then a.walkingEnabled = v; changed = true end
        tip("Play audio cues while on foot.", ad.walkingEnabled)
        if a.walkingEnabled then
            v, c = ImGui.SliderFloat("Walking Volume", a.walkingVolume, 0.0, 1.5, "%.2f")
            if c then a.walkingVolume = v; changed = true end
            tip("Volume multiplier for walking cues.", ad.walkingVolume)
        end

        ImGui.Text("Active Cues:")
        ImGui.SameLine()
        v, c = ImGui.Checkbox("Turns##aud_en_t", a.turn.enabled); if c then a.turn.enabled = v; changed = true end
        tip("Play directional audio cues for upcoming turns and S-bends.", ad.turn.enabled)
        ImGui.SameLine()
        v, c = ImGui.Checkbox("U-Turn##aud_en_u", a.uTurn.enabled); if c then a.uTurn.enabled = v; changed = true end
        tip("Play audio cues when heading the wrong way.", ad.uTurn.enabled)
        ImGui.SameLine()
        v, c = ImGui.Checkbox("Arrival##aud_en_a", a.arrive.enabled); if c then a.arrive.enabled = v; changed = true end
        tip("Play an arrival chime when reaching the destination.", ad.arrive.enabled)

        v, c = ImGui.Checkbox("Muffle Behind Walls", a.occlusion)
        if c then a.occlusion = v; changed = true end
        tip("Apply AudioXL low-pass occlusion when a 3D cue source is behind geometry.", ad.occlusion)

        ImGui.Separator()
        if beginGroup("Advanced: Timing & Cue Mix##aud_adv_mix") then
            if sectionHeader("Lead Times & Cue Mix:", "aud_lead", a, ad, {
                "drivingLeadTime", "walkingLeadTime"
            }, "Reset driving and walking audio lead times.") then changed = true end

            v, c = ImGui.SliderFloat("Driving Lead Time (s)", a.drivingLeadTime, 2.0, 8.0, "%.1f")
            if c then a.drivingLeadTime = v; changed = true end
            tip("Seconds before a driving turn (scaled by speed) when the turn cue can trigger.", ad.drivingLeadTime, "s")

            v, c = ImGui.SliderFloat("Walking Lead Time (s)", a.walkingLeadTime, 1.5, 8.0, "%.1f")
            if c then a.walkingLeadTime = v; changed = true end
            tip("Seconds before a walking corner (scaled by speed) when the turn cue can trigger.", ad.walkingLeadTime, "s")

            ImGui.Separator()
            if sectionHeader("Turn Cue:", "aud_tmix", a.turn, ad.turn, {
                "volume", "cooldown", "syncWithPulse", "playOnEveryPulse"
            }, "Reset Turn volume, cooldown, and pulse sync.") then changed = true end

            v, c = ImGui.SliderFloat("Turn Volume##adv", a.turn.volume, 0.0, 1.5, "%.2f")
            if c then a.turn.volume = v; changed = true end
            tip("Relative volume for turn cues.", ad.turn.volume)

            v, c = ImGui.SliderFloat("Turn Cooldown (s)##adv", a.turn.cooldown, 0.0, 20.0, "%.1f")
            if c then a.turn.cooldown = v; changed = true end
            tip("Minimum seconds between turn cues (0.0s = no cooldown).", ad.turn.cooldown, "s")

            v, c = ImGui.Checkbox("Sync turn cues with pulse", a.turn.syncWithPulse)
            if c then a.turn.syncWithPulse = v; changed = true end
            tip("Trigger a turn's cue alongside the pulse wave once per corner (falls back to lead time if no pulse fires).", ad.turn.syncWithPulse)

            v, c = ImGui.Checkbox("Play turn cue on every pulse", a.turn.playOnEveryPulse)
            if c then a.turn.playOnEveryPulse = v; changed = true end
            tip("Replay the upcoming turn cue on every pulse instead of once per corner.", ad.turn.playOnEveryPulse)

            ImGui.Separator()
            if sectionHeader("U-Turn & Arrival Mix:", "aud_uamix", a.uTurn, ad.uTurn, { "volume", "cooldown" },
                "Reset U-Turn volume and cooldown.") then changed = true end

            v, c = ImGui.SliderFloat("U-Turn Volume##adv", a.uTurn.volume, 0.0, 1.5, "%.2f")
            if c then a.uTurn.volume = v; changed = true end
            tip("Relative volume for U-turn cues.", ad.uTurn.volume)

            v, c = ImGui.SliderFloat("U-Turn Cooldown (s)##adv", a.uTurn.cooldown, 0.0, 30.0, "%.1f")
            if c then a.uTurn.cooldown = v; changed = true end
            tip("Minimum seconds between U-turn cues.", ad.uTurn.cooldown, "s")

            if sectionHeader("Arrival Mix:", "aud_armix", a.arrive, ad.arrive, { "volume", "cooldown" },
                "Reset Arrival volume and cooldown.") then changed = true end

            v, c = ImGui.SliderFloat("Arrival Volume##adv", a.arrive.volume, 0.0, 1.5, "%.2f")
            if c then a.arrive.volume = v; changed = true end
            tip("Relative volume for arrival cues.", ad.arrive.volume)

            v, c = ImGui.SliderFloat("Arrival Cooldown (s)##adv", a.arrive.cooldown, 0.0, 30.0, "%.1f")
            if c then a.arrive.cooldown = v; changed = true end
            tip("Minimum seconds between arrival cues.", ad.arrive.cooldown, "s")
        end

        if beginGroup("Advanced: Synth & Patch Designer##aud_adv_synth") and ImGui.BeginTabBar("KiroshiNavAudioSynthTabs") then
            local noteNames = Audio.NOTE_NAMES
            local hKeys = Audio.HARMONY_KEYS
            local hLabels = Audio.HARMONY_LABELS
            local hmKeys = Audio.HARMONY_MODE_KEYS
            local hmLabels = Audio.HARMONY_MODE_LABELS
            local mKeys = Audio.MELODY_KEYS
            local mLabels = Audio.MELODY_LABELS
            local mShort = Audio.MELODY_SHORT
            local eKeys = Audio.EXTRA_TONE_KEYS
            local eLabels = Audio.EXTRA_TONE_LABELS
            local eShort = Audio.EXTRA_TONE_SHORT
            local arriveEKeys = { "none" }
            local arriveELabels = { "None (3-Note)" }
            for i = 1, #eKeys do
                arriveEKeys[#arriveEKeys + 1] = eKeys[i]
                arriveELabels[#arriveELabels + 1] = eLabels[i]
            end
            local previewRgb = Route.colorForState((currentRoute and currentRoute.state) or "quest", cfg)

            local function drawCueSynthTab(cueKey, tabTitle, cueCfg, cueDef, opts)
                if not ImGui.BeginTabItem(tabTitle .. "##synth_" .. cueKey) then return end
                local id = "##aud_" .. cueKey

                local segKeys = opts.isTurn
                    and { "segDuration", "pipsPerSeg", "sBendPipsPerSeg" }
                    or { "segDuration", "pipsPerSeg" }
                if sectionHeader("Segments & Pips:", "aud_seg_" .. cueKey, cueCfg, cueDef, segKeys,
                    "Reset " .. tabTitle .. " segment duration and pip counts.") then changed = true end

                if opts.isTurn then
                    v, c = ImGui.SliderFloat("Segment Duration (s)" .. id, cueCfg.segDuration or 0.36, 0.12, 0.85, "%.2f")
                    if c then cueCfg.segDuration = v; changed = true end
                    local sd = cueCfg.segDuration or 0.36
                    tip(string.format("Duration per chord segment (%.2fs for 3-seg L/R, %.2fs for 4-seg S-bend).", sd * 3.0, sd * 4.0), cueDef.segDuration, "s")

                    local ppsF = tonumber(cueCfg.pipsPerSeg) or 2
                    v, c = ImGui.SliderFloat("L/R Pips / Segment" .. id, ppsF, 1.0, 4.0, "%.0f")
                    if c then cueCfg.pipsPerSeg = math.floor(v + 0.5); changed = true end
                    tip(string.format("Pips per segment on 3-segment turns (%d total).", 3 * (tonumber(cueCfg.pipsPerSeg) or 2)), cueDef.pipsPerSeg)

                    local sppsF = tonumber(cueCfg.sBendPipsPerSeg) or 2
                    v, c = ImGui.SliderFloat("S-Bend Pips / Segment" .. id, sppsF, 1.0, 3.0, "%.0f")
                    if c then cueCfg.sBendPipsPerSeg = math.floor(v + 0.5); changed = true end
                    tip(string.format("Pips per segment on 4-segment S-bends (%d total).", 4 * (tonumber(cueCfg.sBendPipsPerSeg) or 2)), cueDef.sBendPipsPerSeg)
                elseif opts.isUTurn then
                    v, c = ImGui.SliderFloat("Segment Duration (s)" .. id, cueCfg.segDuration or 0.28, 0.12, 0.85, "%.2f")
                    if c then cueCfg.segDuration = v; changed = true end
                    tip(string.format("Duration per U-turn segment (%.2fs total for 2 segments).", (cueCfg.segDuration or 0.28) * 2.0), cueDef.segDuration, "s")

                    local uppsF = tonumber(cueCfg.pipsPerSeg) or 1
                    v, c = ImGui.SliderFloat("Pips / Segment" .. id, uppsF, 1.0, 3.0, "%.0f")
                    if c then cueCfg.pipsPerSeg = math.floor(v + 0.5); changed = true end
                    tip(string.format("Pips per U-turn segment (%d total).", 2 * (tonumber(cueCfg.pipsPerSeg) or 1)), cueDef.pipsPerSeg)
                elseif opts.isArrive then
                    v, c = ImGui.SliderFloat("Segment Duration (s)" .. id, cueCfg.segDuration or 0.16, 0.08, 0.60, "%.2f")
                    if c then cueCfg.segDuration = v; changed = true end
                    tip("Duration per note segment in the arrival cadence.", cueDef.segDuration, "s")

                    local appsF = tonumber(cueCfg.pipsPerSeg) or 1
                    v, c = ImGui.SliderFloat("Pips / Segment" .. id, appsF, 1.0, 2.0, "%.0f")
                    if c then cueCfg.pipsPerSeg = math.floor(v + 0.5); changed = true end
                    tip("Pips per arrival note (1 or 2).", cueDef.pipsPerSeg)
                end

                ImGui.Separator()
                local toneKeys = (opts.isTurn or opts.isArrive)
                    and { "reverb", "note", "octave", "melody", "extraTone", "melodyDir", "harmony", "harmonyMode", "arpStep" }
                    or { "reverb", "note", "octave", "melody", "melodyDir", "harmony", "harmonyMode", "arpStep" }
                if sectionHeader("Pitch, Harmony & Reverb:", "aud_tone_" .. cueKey, cueCfg, cueDef, toneKeys,
                    "Reset " .. tabTitle .. " pitch, chord, harmony, and reverb settings.") then changed = true end

                v, c = ImGui.SliderFloat("Reverb" .. id, cueCfg.reverb, 0.0, 1.0, "%.2f")
                if c then cueCfg.reverb = v; changed = true end
                tip("Reverb wet send amount (0.00 = dry, 1.00 = max).", cueDef.reverb)

                local curNote = math.max(0, math.min(11, math.floor((cueCfg.note == nil and 1 or cueCfg.note) + 0.5)))
                local defNoteName = noteNames[(cueDef.note or 1) + 1] or "C#"
                local newNote, nc = ImGui.Combo("Root Note" .. id, curNote, noteNames, #noteNames)
                if nc then cueCfg.note = newNote; changed = true end
                tip("Root pitch class for " .. tabTitle .. " cues.", defNoteName)

                local curOctIdx = math.max(0, math.min(6, math.floor((cueCfg.octave or 4) - 1 + 0.5)))
                local defOctLabel = OCT_LABELS[(cueDef.octave or 4)] or OCT_LABELS[4]
                local newOctIdx, oc = ImGui.Combo("Octave" .. id, curOctIdx, OCT_LABELS, #OCT_LABELS)
                if oc then cueCfg.octave = newOctIdx + 1; changed = true end
                tip("Octave register (1-7).", defOctLabel)

                local curMIdx, defMIdx = 0, 0
                for idx, k in ipairs(mKeys) do
                    if k == (cueCfg.melody or cueDef.melody or "power_3") then curMIdx = idx - 1 end
                    if k == (cueDef.melody or "power_3") then defMIdx = idx - 1 end
                end
                local newMIdx, mc = ImGui.Combo("Chord Tones" .. id, curMIdx, mLabels, #mLabels)
                if mc then cueCfg.melody = mKeys[newMIdx + 1]; changed = true end
                tip("Note sequence played across segments.", mLabels[defMIdx + 1])

                if (cueCfg.melody or cueDef.melody) ~= "same" then
                    if opts.isTurn then
                        local curEIdx, defEIdx = 0, 0
                        for idx, k in ipairs(eKeys) do
                            if k == (cueCfg.extraTone or cueDef.extraTone or "oct") then curEIdx = idx - 1 end
                            if k == (cueDef.extraTone or "oct") then defEIdx = idx - 1 end
                        end
                        local newEIdx, ec = ImGui.Combo("4th Tone (S-Bend)" .. id, curEIdx, eLabels, #eLabels)
                        if ec then cueCfg.extraTone = eKeys[newEIdx + 1]; changed = true end
                        tip("4th note added on 4-segment S-bends.", eLabels[defEIdx + 1])
                    elseif opts.isArrive then
                        local curEIdx, defEIdx = 0, 0
                        for idx, k in ipairs(arriveEKeys) do
                            if k == (cueCfg.extraTone or cueDef.extraTone or "none") then curEIdx = idx - 1 end
                            if k == (cueDef.extraTone or "none") then defEIdx = idx - 1 end
                        end
                        local newEIdx, ec = ImGui.Combo("4th Tone (Optional)" .. id, curEIdx, arriveELabels, #arriveELabels)
                        if ec then cueCfg.extraTone = arriveEKeys[newEIdx + 1]; changed = true end
                        tip("Optional 4th note for arrival cues (None = 3-note cadence).", arriveELabels[defEIdx + 1])
                    end

                    local curDIdx = (cueCfg.melodyDir == "down") and 1 or 0
                    local defDIdx = (cueDef.melodyDir == "down") and 1 or 0
                    local newDIdx, dc = ImGui.Combo("Direction" .. id, curDIdx, DIR_LABELS, 2)
                    if dc then cueCfg.melodyDir = DIR_KEYS[newDIdx + 1]; changed = true end
                    tip("Step chord tones upward or downward.", DIR_LABELS[defDIdx + 1])
                end

                local curHIdx, defHIdx = 0, 0
                for idx, k in ipairs(hKeys) do
                    if k == (cueCfg.harmony or "none") then curHIdx = idx - 1 end
                    if k == (cueDef.harmony or "none") then defHIdx = idx - 1 end
                end
                local newHIdx, hc = ImGui.Combo("Harmony" .. id, curHIdx, hLabels, #hLabels)
                if hc then cueCfg.harmony = hKeys[newHIdx + 1]; changed = true end
                tip("Chord voicing layered onto each pip.", hLabels[defHIdx + 1])

                local curHMIdx, defHMIdx = 0, 0
                for idx, k in ipairs(hmKeys) do
                    if k == (cueCfg.harmonyMode or "chord") then curHMIdx = idx - 1 end
                    if k == (cueDef.harmonyMode or "chord") then defHMIdx = idx - 1 end
                end
                local newHMIdx, hmc = ImGui.Combo("Harmony Mode" .. id, curHMIdx, hmLabels, #hmLabels)
                if hmc then cueCfg.harmonyMode = hmKeys[newHMIdx + 1]; changed = true end
                tip("How harmony notes play: stacked together, strummed in sequence, or fast-cycled.", hmLabels[defHMIdx + 1])

                if (cueCfg.harmonyMode or "chord") ~= "chord" then
                    v, c = ImGui.SliderFloat("Arp Step (ms)" .. id, (cueCfg.arpStep or 0.055) * 1000.0, 25.0, 160.0, "%.0f")
                    if c then cueCfg.arpStep = v / 1000.0; changed = true end
                    tip("Interval in milliseconds between arpeggio steps.", (cueDef.arpStep or 0.055) * 1000.0, " ms")
                end

                ImGui.Separator()
                if sectionHeader("Envelope (AHDSR) & Audition:", "aud_adsr_" .. cueKey, cueCfg, cueDef, {
                    "attack", "peakHold", "decay", "sustain", "hold", "release"
                }, "Reset " .. tabTitle .. " AHDSR envelope settings.") then changed = true end

                if ImGui.GetCursorScreenPos and ImGui.GetWindowDrawList then
                    local ex, ey = ImGui.GetCursorScreenPos()
                    local availW = 390.0
                    if ImGui.GetContentRegionAvail then
                        local aw = ImGui.GetContentRegionAvail()
                        if aw and aw > 120.0 then availW = aw end
                    end
                    local envH = 84.0
                    local mKey = cueCfg.melody or cueDef.melody or "power_3"
                    local mTag = mShort[mKey] or mKey
                    if mKey ~= "same" then
                        if (opts.isTurn or opts.isArrive) and cueCfg.extraTone and cueCfg.extraTone ~= "none" then
                            local es = eShort[cueCfg.extraTone] or ""
                            if es ~= "" then mTag = mTag .. "(" .. es .. ")" end
                        end
                        mTag = mTag .. ((cueCfg.melodyDir == "down") and " v" or " ^")
                    end
                    local hKey = cueCfg.harmony or "none"
                    local hTag = ""
                    if hKey ~= "none" then
                        local hs = HARMONY_SHORT[hKey] or hKey
                        if (cueCfg.harmonyMode or "chord") ~= "chord" then
                            local modeS = cueCfg.harmonyMode == "arp" and "Arp" or "Strum"
                            hTag = string.format(" | %s %s", hs, modeS)
                        else
                            hTag = " | " .. hs
                        end
                    end
                    local patchTag = string.format("%s%d %s%s", noteNames[curNote + 1] or "C#", curOctIdx + 1, mTag, hTag)
                    local playAge, playIsFinal = Audio.getEnvelopePlayhead(cueKey)
                    Previews.drawEnvelopePreview(ImGui.GetWindowDrawList(), ex, ey, availW, envH, {
                        rgb = previewRgb,
                        cueCfg = cueCfg,
                        patchTag = patchTag,
                        showFinalGhost = opts.showFinalGhost == true,
                        playAge = playAge,
                        playIsFinal = playIsFinal,
                    })
                    if ImGui.Dummy then
                        ImGui.Dummy(availW, envH)
                    end
                end

                if opts.drawAudition then
                    opts.drawAudition()
                end

                v, c = ImGui.SliderFloat("Attack (ms)" .. id, (cueCfg.attack == nil and 0.0 or cueCfg.attack) * 1000.0, 0.0, 150.0, "%.0f")
                if c then cueCfg.attack = v / 1000.0; changed = true end
                tip("Fade-in time from 0% to peak volume (0 ms = instant).", (cueDef.attack or 0.0) * 1000.0, " ms")

                v, c = ImGui.SliderFloat("Peak Hold (ms)" .. id, (cueCfg.peakHold == nil and 0.035 or cueCfg.peakHold) * 1000.0, 35.0, 250.0, "%.0f")
                if c then cueCfg.peakHold = v / 1000.0; changed = true end
                tip("Time held at 100% peak before decay starts (35 ms minimum for AudioXL).", (cueDef.peakHold or 0.035) * 1000.0, " ms")

                v, c = ImGui.SliderFloat("Decay (ms)" .. id, (cueCfg.decay == nil and 0.080 or cueCfg.decay) * 1000.0, 0.0, 400.0, "%.0f")
                if c then cueCfg.decay = v / 1000.0; changed = true end
                tip("Transition time from peak down to Sustain Level.", (cueDef.decay or 0.080) * 1000.0, " ms")

                v, c = ImGui.SliderFloat("Sustain Level" .. id, cueCfg.sustain == nil and 0.65 or cueCfg.sustain, 0.0, 1.0, "%.2f")
                if c then cueCfg.sustain = v; changed = true end
                tip("Held volume level after decay until release.", cueDef.sustain)

                v, c = ImGui.SliderFloat("Sustain Time (ms)" .. id, (cueCfg.hold or 0.070) * 1000.0, 10.0, 400.0, "%.0f")
                if c then cueCfg.hold = v / 1000.0; changed = true end
                tip(opts.showFinalGhost
                    and "Time held at Sustain Level before release (final arrival note is 2.8x longer)."
                    or "Time held at Sustain Level before release.", (cueDef.hold or 0.070) * 1000.0, " ms")

                v, c = ImGui.SliderFloat("Release (ms)" .. id, (cueCfg.release or 0.240) * 1000.0, 20.0, 800.0, "%.0f")
                if c then cueCfg.release = v / 1000.0; changed = true end
                tip(opts.showFinalGhost
                    and "Fade-out tail after sustain (final arrival note is 1.75x longer)."
                    or "Fade-out tail after sustain.", (cueDef.release or 0.240) * 1000.0, " ms")

                ImGui.EndTabItem()
            end

            drawCueSynthTab("turn", "Turn", a.turn, ad.turn, {
                isTurn = true,
                drawAudition = function()
                    if ImGui.Button("Gentle L##aud_turn") then Audio.auditionTrace("gentle_left", cfg, state.isDriving) end
                    tip("Play a 45-degree left fork preview.")
                    ImGui.SameLine()
                    if ImGui.Button("90 L##aud_turn") then Audio.auditionTrace("left", cfg, state.isDriving) end
                    tip("Play a 90-degree left turn preview.")
                    ImGui.SameLine()
                    if ImGui.Button("Sharp L##aud_turn") then Audio.auditionTrace("sharp_left", cfg, state.isDriving) end
                    tip("Play a 135-degree left turn preview.")
                    ImGui.SameLine()
                    if ImGui.Button("90 R##aud_turn") then Audio.auditionTrace("right", cfg, state.isDriving) end
                    tip("Play a 90-degree right turn preview.")
                    if ImGui.Button("S-Bend##aud_turn") then Audio.auditionTrace("sbend", cfg, state.isDriving) end
                    tip("Play an S-bend preview.")
                    ImGui.SameLine()
                    if ImGui.Button("Stop##aud_turn") then Audio.stopTrace(0.08, true) end
                    tip("Stop audio preview.")
                end,
            })

            drawCueSynthTab("uTurn", "U-Turn", a.uTurn, ad.uTurn, {
                isUTurn = true,
                drawAudition = function()
                    if ImGui.Button("U-Turn (L)##aud_uturn") then Audio.auditionTrace("uturn_left", cfg, state.isDriving) end
                    tip("Play a left-shoulder U-turn preview.")
                    ImGui.SameLine()
                    if ImGui.Button("U-Turn (R)##aud_uturn") then Audio.auditionTrace("uturn_right", cfg, state.isDriving) end
                    tip("Play a right-shoulder U-turn preview.")
                    ImGui.SameLine()
                    if ImGui.Button("Stop##aud_uturn") then Audio.stopTrace(0.08, true) end
                    tip("Stop audio preview.")
                end,
            })

            drawCueSynthTab("arrive", "Arrival", a.arrive, ad.arrive, {
                isArrive = true,
                showFinalGhost = true,
                drawAudition = function()
                    if ImGui.Button("Arrive##aud_arrive") then Audio.auditionTrace("arrive", cfg, state.isDriving) end
                    tip("Play an arrival cue preview.")
                    ImGui.SameLine()
                    if ImGui.Button("Stop##aud_arrive") then Audio.stopTrace(0.08, true) end
                    tip("Stop audio preview.")
                end,
            })

            ImGui.EndTabBar()
        end
    end

    return changed
end

local function drawPerfRow(label, st, extra)
    if not st or st.n == 0 then
        ImGui.TextColored(0.55, 0.62, 0.68, 1.0, string.format("%-12s   --     --     --     --     --%s", label, extra or ""))
        return
    end
    ImGui.Text(string.format("%-12s %6.3f %6.3f %6.3f %6.3f %6.3f%s",
        label, st.mean, st.p50, st.p95, st.p99, st.max, extra or ""))
end

local function drawPerfTelemetry()
    ImGui.Separator()
    local pBtn = ImGui.SmallButton or ImGui.Button
    local pv, pc = ImGui.Checkbox("Profiler##kn_perf_en", Perf.enabled)
    if pc then Perf.setEnabled(pv) end
    tip("Session-only runtime profiler (zero overhead when off). Bind 'Record KiroshiNav Perf Trace' in CET to record with overlay closed.")

    ImGui.SameLine()
    if pBtn("Reset##kn_perf_rst") then
        Perf.reset()
    end
    tip("Clear rolling profiler ring buffers.")

    local rec = Perf.getRecordingState()
    ImGui.SameLine()
    local recLabel = rec.active
        and string.format("Stop CSV (%.1fs)##kn_perf_rec", rec.elapsed)
        or "Record 30s CSV##kn_perf_rec"
    if pBtn(recLabel) then
        Perf.toggleRecording(30.0)
    end
    tip("Capture up to 30 seconds of per-frame timings, raycasts, draw calls, and GC deltas to KiroshiNav_perf.csv.")

    if rec.lastStatus then
        if rec.active then
            ImGui.TextColored(1.0, 0.82, 0.36, 1.0, string.format("REC %d frames (%.1f / %.0fs) -> %s",
                rec.frames, rec.elapsed, rec.maxSec, rec.path))
        else
            ImGui.TextColored(0.56, 0.88, 0.72, 1.0, rec.lastStatus)
        end
    end

    if not Perf.enabled then return end

    local snap = Perf.getSummary(false)
    local st = snap.stats
    local resTxt = snap.clockResUs > 0.0 and string.format("%.2f us", snap.clockResUs) or "n/a"
    ImGui.TextColored(0.62, 0.78, 0.92, 1.0, string.format("Clock: %s (%s) | Frames: %d | Mem: %.0f KB (GC: %d)",
        snap.clockSource, resTxt, snap.totalFrames, snap.memKB, snap.totalGcDrops))
    if snap.clockResUs >= 500.0 then
        ImGui.TextColored(1.0, 0.72, 0.32, 1.0, "Note: coarse timer (~1ms); use mean across many frames for sub-ms phases.")
    end

    ImGui.TextColored(0.72, 0.82, 0.90, 1.0, "Phase          mean    p50    p95    p99    max (ms)")
    drawPerfRow("Mod frame",  st.frameMod)
    drawPerfRow("  Steady",   st.steadyMod, st.steadyMod.n > 0 and string.format(" (n=%d)", st.steadyMod.n) or "")
    drawPerfRow("  Pulse",    st.pulseMod,  st.pulseMod.n > 0 and string.format(" (n=%d)", st.pulseMod.n) or "")
    drawPerfRow("onUpdate",   st.update)
    drawPerfRow("  ctx",      st.ctx)
    drawPerfRow("  audio",    st.audio)
    drawPerfRow("  progress", st.progress)
    drawPerfRow("  occ tick", st.occMs,     st.occRays.n > 0 and string.format(" (n=%d, %.0f/%.0f ray)", snap.totalOccTicks, st.occRays.mean, st.occRays.max) or "")
    drawPerfRow("  route hit", st.routeHitMs, st.routeHitMs.n > 0 and string.format(" (n=%d)", snap.totalRouteTicks - snap.totalRebuilds) or "")
    drawPerfRow("  rebuild",  st.rebuildMs, st.rebuildRay.n > 0 and string.format(" (n=%d, %.0f/%.0f ray)", snap.totalRebuilds, st.rebuildRay.mean, st.rebuildRay.max) or "")
    drawPerfRow("onDraw HUD", st.drawMod)
    drawPerfRow("  view+msk", st.view)
    drawPerfRow("  beam",     st.beam)
    drawPerfRow("  callouts", st.callouts)
    drawPerfRow("UI.draw",    st.ui)

    ImGui.Text(string.format("Draws (beam/call): %.0f/%.0f avg, %.0f/%.0f max | Alloc: %.1f KB/f (p95 %.1f)",
        st.drawBeam.mean, st.drawCall.mean, st.drawBeam.max, st.drawCall.max, st.gcKB.mean, st.gcKB.p95))
end

function UI.draw(ctx)
    local cfg = ctx.cfg
    local state = ctx.state
    local currentRoute = ctx.currentRoute

    ImGui.SetNextWindowSize(470, 560, ImGuiCond.FirstUseEver)
    if ImGui.Begin("KiroshiNav", true) then
        local changed = false
        local v, c
        local DEF = Config.DEFAULTS

        v, c = ImGui.Checkbox("Enabled##top", cfg.enabled)
        if c then cfg.enabled = v; changed = true end
        tip("Enable or disable all visuals, pulses, and audio.", DEF.enabled)

        ImGui.SameLine()
        if ImGui.Button("Pulse Now") then
            ctx.triggerPulse("button", true)
        end
        tip("Trigger a route pulse now.")

        ImGui.SameLine()
        v, c = ImGui.Checkbox("Telemetry", showTelemetry)
        if c then showTelemetry = v end
        tip("Show live route state, speed, lookahead horizon, and next maneuver.")

        ImGui.SameLine()
        if ImGui.Button("Reset All") then
            if ImGui.OpenPopup and ImGui.BeginPopupModal and ImGui.EndPopup and ImGui.CloseCurrentPopup then
                ImGui.OpenPopup("Confirm Reset All Defaults##kn_reset_modal")
            else
                confirmResetAll = true
            end
        end
        tip("Reset all settings across all tabs to defaults (asks for confirmation; keeps profiles.json).")

        if ctx.lastError then
            ImGui.TextColored(1.0, 0.35, 0.35, 1.0, "Error: " .. tostring(ctx.lastError))
        end

        if showTelemetry then
            ImGui.Separator()
            local modeLabel = state.isDriving and string.format("Driving (%.0f m/s)", state.speed) or string.format("Walking (%.1f m/s)", state.moveSpeed)
            local endTag = currentRoute and (currentRoute.isOffRoad and "off-road" or (currentRoute.endIsPortal and string.format("portal +%.0fm", currentRoute.mappinGap or 0) or "dest")) or ""
            local routeLabel = currentRoute and string.format("%s (%s, %.0fm, %s, #%d)", currentRoute.kind, currentRoute.state, currentRoute.totalDist, endTag, ctx.routeRebuilds) or "None"
            ImGui.Text(string.format("%s  |  %s  |  Horizon: %.0fm",
                state.visible and "Active" or ("Hidden: " .. state.reason), modeLabel, state.horizon))
            ImGui.Text("Route: " .. routeLabel)
            if state.activeManeuver then
                local m = state.activeManeuver
                local rTxt = m.turnRadius and string.format(", R=%.0fm", m.turnRadius) or ""
                ImGui.Text(string.format("Next: %s (%s, %.0f deg%s) in %.0fm", m.kind, m.dir, m.angle, rTxt, m.s))
            else
                ImGui.Text("Next: straightaway")
            end
            if state.wrongWay then
                ImGui.SameLine()
                ImGui.TextColored(1.0, 0.82, 0.30, 1.0, " [U-TURN " .. state.uTurnDir .. "]")
            end
            if cfg.audio and cfg.audio.enabled and Audio.getLastReverbEnv then
                local rEnv = Audio.getLastReverbEnv()
                if rEnv then
                    ImGui.TextColored(0.62, 0.78, 0.92, 1.0, string.format("Audio Env: %s (%s)", rEnv.label, rEnv.bus))
                end
            end
            drawPerfTelemetry()
        end

        if ImGui.BeginPopupModal and ImGui.EndPopup and ImGui.CloseCurrentPopup then
            local modalFlags = (ImGuiWindowFlags and ImGuiWindowFlags.AlwaysAutoResize) or 0
            local openModal = ImGui.BeginPopupModal("Confirm Reset All Defaults##kn_reset_modal", true, modalFlags)
            if openModal then
                ImGui.TextColored(1.0, 0.78, 0.30, 1.0, "Reset all settings across all tabs?")
                ImGui.Text("Overwrites General, Colors, Driving, Walking, Pulse, and Audio settings.")
                ImGui.TextColored(0.62, 0.78, 0.92, 1.0, "Saved custom profiles in profiles.json are kept.")
                ImGui.Separator()
                if ImGui.Button("Yes, Reset All##kn_reset_yes") then
                    cfg = ctx.onResetAll()
                    ImGui.CloseCurrentPopup()
                end
                ImGui.SameLine()
                if ImGui.Button("Cancel##kn_reset_no") then
                    ImGui.CloseCurrentPopup()
                end
                ImGui.EndPopup()
            end
        elseif confirmResetAll then
            ImGui.TextColored(1.0, 0.78, 0.30, 1.0, "Reset all settings across all tabs?")
            if ImGui.Button("Yes, Reset All##kn_reset_yes") then
                cfg = ctx.onResetAll()
                confirmResetAll = false
            end
            ImGui.SameLine()
            if ImGui.Button("Cancel##kn_reset_no") then
                confirmResetAll = false
            end
        end

        ImGui.Separator()

        if ImGui.BeginTabBar("KiroshiNavTabs") then
            if ImGui.BeginTabItem("General") then
                if drawGeneralTab(cfg, DEF) then changed = true end
                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Colors") then
                if drawColorsTab(cfg, DEF, currentRoute) then changed = true end
                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Driving") then
                local d, dd = cfg.driving, DEF.driving
                v, c = ImGui.Checkbox("Enable while driving", d.enabled)
                if c then d.enabled = v; changed = true end
                tip("Show route beam and callouts while driving vehicles.", dd.enabled)

                ImGui.Separator()
                if drawProfileBar(ctx, "driving", "drv") then changed = true end

                ImGui.Separator()
                local beamChg
                beamChg, previewModeDriving = drawBeamBasicsAndLayers(ctx, "drv", d, dd, true, previewModeDriving)
                if beamChg then changed = true end

                ImGui.Separator()
                if drawCalloutSection("drv", d, dd, true) then changed = true end

                ImGui.Separator()
                if drawAdvancedBeamLayers("drv", d, dd, true) then changed = true end
                if drawAdvancedHorizonAndPulse("drv", d, dd, true) then changed = true end

                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Walking") then
                local w, wd = cfg.walking, DEF.walking
                v, c = ImGui.Checkbox("Enable while walking", w.enabled)
                if c then w.enabled = v; changed = true end
                tip("Show route beam and callouts while on foot.", wd.enabled)

                ImGui.Separator()
                if drawProfileBar(ctx, "walking", "wlk") then changed = true end

                ImGui.Separator()
                local wBeamChg
                wBeamChg, previewModeWalking = drawBeamBasicsAndLayers(ctx, "wlk", w, wd, false, previewModeWalking)
                if wBeamChg then changed = true end

                ImGui.Separator()
                if drawCalloutSection("wlk", w, wd, false) then changed = true end

                ImGui.Separator()
                if drawAdvancedBeamLayers("wlk", w, wd, false) then changed = true end
                if drawAdvancedHorizonAndPulse("wlk", w, wd, false) then changed = true end

                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Pulse") then
                if drawPulseTab(cfg, DEF) then changed = true end
                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Audio") then
                if drawAudioTab(ctx, cfg, DEF) then changed = true end
                ImGui.EndTabItem()
            end

            ImGui.EndTabBar()
        end

        if changed then
            Config.save(ctx.configPath, cfg)
        end
    end
    ImGui.End()
end

return UI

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
local previewModeSetup = 2 -- 0=Steady, 1=Initial Pulse, 2=Pulse -> Decay -> Steady
local previewModeDriving = 2
local previewModeWalking = 2
local setupPreviewDriving = nil -- nil until initialized from ctx.state.isDriving
local savedTextScale = { driving = nil, walking = nil }
local savedDestRadius = { driving = nil, walking = nil }

local OCC_MODES = { "ghost", "hide", "off" }
local OCC_LABELS = { "Ghost (dim behind obstacles)", "Hide behind obstacles", "Off" }
local OCC_TARGET_MODES = { "all", "vehicles", "static" }
local OCC_TARGET_LABELS = { "All (Buildings, Vehicles & Props)", "Buildings & Vehicles", "Buildings & Terrain Only" }
local RACE_MODES = { "track", "hide" }
local RACE_LABELS = { "Follow Track", "Hide" }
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

local function applyProfileEntry(scope, entry, matched, cfg)
    if not entry then return false end
    local ui = profileUi[scope]
    local ok, prevSnap = Profiles.apply(scope, entry, cfg)
    if not ok then return false end
    ui.undoSnap = prevSnap
    ui.undoLabel = matched and matched.name or "previous settings"
    ui.selId = entry.id
    ui.confirmAction = nil
    ui.err = nil
    ui.status = "Loaded '" .. entry.name .. "'."
    if scope == "audio" then
        Audio.stopTrace(0.05, true)
    end
    return true
end

local function revertProfile(scope, matched, cfg)
    local ui = profileUi[scope]
    if not ui.undoSnap then return false end
    local curSnap = Profiles.captureSnapshot(scope, cfg)
    local curLabel = matched and matched.name or "previous settings"
    if not Profiles.applySnapshot(scope, ui.undoSnap, cfg) then
        return false
    end
    local restoredLabel = ui.undoLabel or "previous settings"
    ui.undoSnap = curSnap
    ui.undoLabel = curLabel
    ui.confirmAction = nil
    ui.err = nil
    ui.status = "Reverted to " .. restoredLabel .. "."
    if scope == "audio" then
        Audio.stopTrace(0.05, true)
    end
    return true
end

local function buildInstantProfileCombo(entries, matched, showPrefix)
    local labels = {}
    local indexToEntry = {}
    local curIdx = 0
    if not matched then
        labels[1] = "Custom (unsaved)"
        indexToEntry[1] = nil
        curIdx = 0
        for _, e in ipairs(entries) do
            local lbl = showPrefix and ((e.builtin and "[Preset] " or "[Custom] ") .. e.name) or (e.builtin and e.name or (e.name .. " (Custom)"))
            labels[#labels + 1] = lbl
            indexToEntry[#indexToEntry + 1] = e
        end
    else
        for i, e in ipairs(entries) do
            local lbl = showPrefix and ((e.builtin and "[Preset] " or "[Custom] ") .. e.name) or (e.builtin and e.name or (e.name .. " (Custom)"))
            labels[i] = lbl
            indexToEntry[i] = e
            if e.id == matched.id then
                curIdx = i - 1
            end
        end
    end
    return labels, indexToEntry, curIdx
end

local function drawBeamPreviewBox(ctx, tagId, prof, isDriving, previewMode, heightPx)
    if not (ImGui.GetCursorScreenPos and ImGui.GetWindowDrawList) then
        return previewMode
    end
    local px, py = ImGui.GetCursorScreenPos()
    local availW = 390.0
    if ImGui.GetContentRegionAvail then
        local aw = ImGui.GetContentRegionAvail()
        if aw and aw > 120.0 then availW = aw end
    end
    local prevH = heightPx or 96.0
    local previewRgb = Route.colorForState((ctx.currentRoute and ctx.currentRoute.state) or "quest", ctx.cfg)
    Previews.drawBeamPreview(ImGui.GetWindowDrawList(), px, py, availW, prevH, {
        rgb = previewRgb,
        profile = prof,
        cfg = ctx.cfg,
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
    return previewMode
end

local function drawProfileBar(ctx, scope, tagId)
    local cfg = ctx.cfg
    local profileStore = ctx.profileStore
    local ui = profileUi[scope]
    local entries = Profiles.list(scope, profileStore)
    if #entries == 0 then return false end

    local matched = Profiles.detectMatch(scope, cfg, profileStore)
    if matched then
        ui.selId = matched.id
    elseif ui.selId then
        local stillExists = false
        for _, e in ipairs(entries) do
            if e.id == ui.selId then stillExists = true; break end
        end
        if not stillExists then ui.selId = nil end
    end

    local labels, indexToEntry, curIdx = buildInstantProfileCombo(entries, matched, true)
    local scopeLabel = scope == "driving" and "Driving" or (scope == "walking" and "Walking" or "Audio")

    ImGui.Text("Profile:")
    ImGui.SameLine()
    if matched then
        local tag = matched.builtin and matched.name or (matched.name .. " (Custom)")
        ImGui.TextColored(0.52, 0.88, 1.0, 1.0, tag)
    else
        ImGui.TextColored(1.0, 0.82, 0.42, 1.0, "Custom (unsaved)")
    end

    local changed = false
    local newIdx, selChanged = ImGui.Combo("##prof_sel_" .. tagId, curIdx, labels, #labels)
    if selChanged then
        local picked = indexToEntry[newIdx + 1]
        if picked and applyProfileEntry(scope, picked, matched, cfg) then
            changed = true
            matched = picked
        end
    end
    tip(scope == "audio"
        and "Select an audio profile to apply immediately. Keeps master volume, enable switches, and driving/walking mix."
        or ("Select a " .. scopeLabel .. " profile to apply immediately. Keeps enable toggle, turn callout style, distance text, and destination ring."))

    local activeEntry = matched
    if not activeEntry and ui.selId then
        for _, e in ipairs(entries) do
            if e.id == ui.selId then activeEntry = e; break end
        end
    end

    if activeEntry and activeEntry.description and activeEntry.description ~= "" then
        if ImGui.TextWrapped then
            ImGui.PushStyleColor(ImGuiCol.Text, 0.72, 0.82, 0.90, 1.0)
            ImGui.TextWrapped(activeEntry.description)
            ImGui.PopStyleColor()
        else
            ImGui.TextColored(0.72, 0.82, 0.90, 1.0, activeEntry.description)
        end
    end

    local hasPrevBtn = false
    if ui.undoSnap then
        if ImGui.Button("Undo##prof_undo_" .. tagId) then
            if revertProfile(scope, matched, cfg) then
                changed = true
            end
        end
        tip("Swap back to " .. (ui.undoLabel or "previous settings") .. ". Click again to A/B compare.")
        hasPrevBtn = true
    end

    if hasPrevBtn then ImGui.SameLine() end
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

    local customTarget = (activeEntry and not activeEntry.builtin) and activeEntry or nil
    if customTarget then
        ImGui.SameLine()
        if ImGui.Button("Update##prof_upd_" .. tagId) then
            ui.confirmAction = "overwrite"
            ui.saveOpen = false
            ui.err = nil
        end
        tip("Overwrite '" .. customTarget.name .. "' with current " .. scopeLabel .. " settings.")

        ImGui.SameLine()
        if ImGui.Button("Delete##prof_del_" .. tagId) then
            ui.confirmAction = "delete"
            ui.saveOpen = false
            ui.err = nil
        end
        tip("Delete custom profile '" .. customTarget.name .. "' from profiles.json.")
    end

    if scope == "audio" and cfg.audio.enabled then
        local function previewCurrentAudio(kind)
            Audio.stopTrace(0.03)
            Audio.auditionTrace(kind, cfg, ctx.state.isDriving)
        end
        local pBtn = ImGui.SmallButton or ImGui.Button
        ImGui.TextColored(0.66, 0.80, 0.90, 1.0, "Preview:")
        ImGui.SameLine()
        if pBtn("Turn (L)##prof_prev_l_" .. tagId) then previewCurrentAudio("left") end
        tip("Preview current audio patch on a 90-degree left turn.")
        ImGui.SameLine()
        if pBtn("S-Bend##prof_prev_s_" .. tagId) then previewCurrentAudio("sbend") end
        tip("Preview current audio patch on a 4-segment S-bend.")
        ImGui.SameLine()
        if pBtn("U-Turn##prof_prev_u_" .. tagId) then previewCurrentAudio("uturn_left") end
        tip("Preview current audio patch on a left-shoulder U-turn.")
        ImGui.SameLine()
        if pBtn("Arrive##prof_prev_a_" .. tagId) then previewCurrentAudio("arrive") end
        tip("Preview current audio patch on an arrival cue.")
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
                if ctx.onConfigChanged then ctx.onConfigChanged() end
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

    if ui.confirmAction == "overwrite" and customTarget then
        ImGui.TextColored(1.0, 0.80, 0.35, 1.0, "Overwrite '" .. customTarget.name .. "'?")
        if ImGui.Button("Yes, Overwrite##prof_upd_yes_" .. tagId) then
            if Profiles.overwriteCustom(scope, customTarget.id, cfg, profileStore, ctx.profilesPath) then
                ui.status = "Updated '" .. customTarget.name .. "'."
                if ctx.onConfigChanged then ctx.onConfigChanged() end
            end
            ui.confirmAction = nil
        end
        ImGui.SameLine()
        if ImGui.Button("Cancel##prof_upd_no_" .. tagId) then
            ui.confirmAction = nil
        end
    elseif ui.confirmAction == "delete" and customTarget then
        ImGui.TextColored(1.0, 0.45, 0.40, 1.0, "Delete '" .. customTarget.name .. "'?")
        if ImGui.Button("Yes, Delete##prof_del_yes_" .. tagId) then
            local removedName = customTarget.name
            if Profiles.deleteCustom(scope, customTarget.id, profileStore, ctx.profilesPath) then
                ui.selId = nil
                ui.status = "Deleted '" .. removedName .. "'."
                if ctx.onConfigChanged then ctx.onConfigChanged() end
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

local function calcCheckboxColX(refLabel)
    local colX = 132.0
    if ImGui.CalcTextSize and ImGui.GetFrameHeight then
        local tw = ImGui.CalcTextSize(refLabel)
        local fh = ImGui.GetFrameHeight()
        if type(tw) == "number" and type(fh) == "number" and tw > 0 and fh > 0 then
            colX = math.max(118.0, fh + tw + 30.0)
        end
    end
    return colX
end

local function drawSetupStyleRow(ctx, scope, label)
    local cfg = ctx.cfg
    local prof = cfg[scope]
    local defProf = Config.DEFAULTS[scope]
    local ui = profileUi[scope]
    local entries = Profiles.list(scope, ctx.profileStore)
    local matched = Profiles.detectMatch(scope, cfg, ctx.profileStore)
    local changed = false

    local v, c = ImGui.Checkbox(label .. "##setup_en_" .. scope, prof.enabled)
    if c then
        prof.enabled = v
        changed = true
    end
    tip("Enable navigation while " .. scope .. ".", defProf.enabled)

    if #entries > 0 then
        ImGui.SameLine(calcCheckboxColX("Walking"))
        local labels, indexToEntry, curIdx = buildInstantProfileCombo(entries, matched, false)
        local hasUndo = (ui.undoSnap ~= nil)
        local pushedW = false
        if ImGui.PushItemWidth then
            local availW = 240.0
            if ImGui.GetContentRegionAvail then
                local aw = ImGui.GetContentRegionAvail()
                if aw and aw > 120.0 then availW = aw end
            end
            local undoReserve = 66.0
            if hasUndo and ImGui.CalcTextSize then
                local utw = ImGui.CalcTextSize("Undo")
                if type(utw) == "number" and utw > 0 then
                    undoReserve = utw + 26.0
                end
            end
            local comboW = hasUndo and math.max(110.0, availW - undoReserve) or math.max(120.0, availW - 4.0)
            ImGui.PushItemWidth(comboW)
            pushedW = true
        end
        local newIdx, sc = ImGui.Combo("##setup_style_" .. scope, curIdx, labels, #labels)
        if pushedW and ImGui.PopItemWidth then ImGui.PopItemWidth() end

        if sc then
            local picked = indexToEntry[newIdx + 1]
            if picked and applyProfileEntry(scope, picked, matched, cfg) then
                setupPreviewDriving = (scope == "driving")
                changed = true
            end
        end
        local descTip = (matched and matched.description and matched.description ~= "")
            and (matched.description .. " (Select any style to apply immediately; preserves turn indicator, distance text, and destination ring.)")
            or ("Select a " .. label .. " style to apply immediately. Preserves turn indicator, distance text, and destination ring.")
        tip(descTip)

        if hasUndo then
            ImGui.SameLine()
            local uBtn = ImGui.SmallButton or ImGui.Button
            if uBtn("Undo##setup_undo_" .. scope) then
                if revertProfile(scope, matched, cfg) then
                    setupPreviewDriving = (scope == "driving")
                    changed = true
                end
            end
            tip("Revert to " .. (ui.undoLabel or "previous settings") .. ".")
        end
    end

    return changed
end

local function drawSetupTab(ctx, cfg, DEF)
    local changed = false
    local v, c
    local d, w = cfg.driving, cfg.walking
    local dd, wd = DEF.driving, DEF.walking

    if setupPreviewDriving == nil then
        setupPreviewDriving = (ctx.state and ctx.state.isDriving == true) or false
    end

    local previewProf = setupPreviewDriving and d or w
    previewModeSetup = drawBeamPreviewBox(ctx, "setup", previewProf, setupPreviewDriving, previewModeSetup, 76.0)

    ImGui.Text("Route Styles:")
    ImGui.SameLine()
    local pBtn = ImGui.SmallButton or ImGui.Button
    if pBtn((setupPreviewDriving and "Preview: Driving" or "Preview: Walking") .. "##setup_prev_mode") then
        setupPreviewDriving = not setupPreviewDriving
    end
    tip("Toggle the preview canvas above between Driving and Walking styles.")

    if drawSetupStyleRow(ctx, "driving", "Driving") then changed = true end
    if drawSetupStyleRow(ctx, "walking", "Walking") then changed = true end

    ImGui.Separator()
    ImGui.Text("Turn & Route Indicators:")

    -- Unified Turn Indicator: Floating Icon / Ground Chevrons / Off (or Custom if per-mode diverged)
    local unifiedState
    if (not d.showCallout) and (not w.showCallout) then
        unifiedState = "off"
    elseif d.showCallout and w.showCallout and d.calloutStyle == w.calloutStyle then
        unifiedState = (d.calloutStyle == "ground") and "ground" or "icon"
    else
        unifiedState = "custom"
    end

    local turnLabels, turnValues, turnIdx
    if unifiedState == "custom" then
        turnLabels = { "Custom (per-mode in Advanced)", "Floating Turn Icon", "Ground Chevrons", "Off" }
        turnValues = { nil, "icon", "ground", "off" }
        turnIdx = 0
    else
        turnLabels = { "Floating Turn Icon", "Ground Chevrons", "Off" }
        turnValues = { "icon", "ground", "off" }
        turnIdx = unifiedState == "icon" and 0 or (unifiedState == "ground" and 1 or 2)
    end
    local newTurnIdx, tc = ImGui.Combo("Turn Indicator##setup_turn", turnIdx, turnLabels, #turnLabels)
    if tc then
        local picked = turnValues[newTurnIdx + 1]
        if picked == "off" then
            d.showCallout = false
            w.showCallout = false
            changed = true
        elseif picked == "icon" or picked == "ground" then
            d.showCallout = true
            w.showCallout = true
            d.calloutStyle = picked
            w.calloutStyle = picked
            changed = true
        end
    end
    tip("Applies to both Driving and Walking (preserved when switching route styles). Override per mode in Advanced.", "Floating Turn Icon")

    local distOn = ((d.calloutTextScale or 0.0) > 0.01) or ((w.calloutTextScale or 0.0) > 0.01)
    v, c = ImGui.Checkbox("Distance Text##setup_dist", distOn)
    if c then
        if v then
            d.calloutTextScale = (savedTextScale.driving and savedTextScale.driving > 0.01)
                and savedTextScale.driving
                or (dd.calloutTextScale > 0.01 and dd.calloutTextScale or 1.00)
            w.calloutTextScale = (savedTextScale.walking and savedTextScale.walking > 0.01)
                and savedTextScale.walking
                or (wd.calloutTextScale > 0.01 and wd.calloutTextScale or 0.75)
        else
            if (d.calloutTextScale or 0.0) > 0.01 then savedTextScale.driving = d.calloutTextScale end
            if (w.calloutTextScale or 0.0) > 0.01 then savedTextScale.walking = w.calloutTextScale end
            d.calloutTextScale = 0.0
            w.calloutTextScale = 0.0
        end
        changed = true
    end
    tip("Show distance in meters on upcoming turn indicators (preserved when switching route styles).")

    ImGui.SameLine()
    local uTurnOn = (cfg.showUTurnDriving or cfg.showUTurnWalking) == true
    v, c = ImGui.Checkbox("Wrong-Way Arrow##setup_uturn", uTurnOn)
    if c then
        cfg.showUTurnDriving = v
        cfg.showUTurnWalking = v
        changed = true
    end
    tip("Show an on-screen turn-around indicator when heading away from the route (layout and timing in Advanced -> Wrong Way).", true)

    ImGui.SameLine()
    local ringOn = ((d.destinationRadius or 0.0) > 0.01) or ((w.destinationRadius or 0.0) > 0.01)
    v, c = ImGui.Checkbox("Destination Ring##setup_ring", ringOn)
    if c then
        if v then
            d.destinationRadius = (savedDestRadius.driving and savedDestRadius.driving > 0.01)
                and savedDestRadius.driving
                or (dd.destinationRadius > 0.01 and dd.destinationRadius or 2.20)
            w.destinationRadius = (savedDestRadius.walking and savedDestRadius.walking > 0.01)
                and savedDestRadius.walking
                or (wd.destinationRadius > 0.01 and wd.destinationRadius or 0.70)
        else
            if (d.destinationRadius or 0.0) > 0.01 then savedDestRadius.driving = d.destinationRadius end
            if (w.destinationRadius or 0.0) > 0.01 then savedDestRadius.walking = w.destinationRadius end
            d.destinationRadius = 0.0
            w.destinationRadius = 0.0
        end
        changed = true
    end
    tip("Draw a ground circle around the final destination or portal threshold (preserved when switching route styles).")

    ImGui.Separator()
    ImGui.Text("Display & Occlusion:")

    v, c = ImGui.SliderFloat("Master Opacity##setup_op", cfg.opacity, 0.15, 1.0, "%.2f")
    if c then cfg.opacity = v; changed = true end
    tip("Overall opacity of the route beam, callouts, and wrong-way indicator.", DEF.opacity)

    local occIdx = cfg.occlusionMode == "ghost" and 0 or (cfg.occlusionMode == "hide" and 1 or 2)
    local defOccLabel = DEF.occlusionMode == "ghost" and OCC_LABELS[1] or (DEF.occlusionMode == "hide" and OCC_LABELS[2] or OCC_LABELS[3])
    local newOcc, oc = ImGui.Combo("Obstacle Occlusion##setup_occ", occIdx, OCC_LABELS, 3)
    if oc then cfg.occlusionMode = OCC_MODES[newOcc + 1]; changed = true end
    tip("How ground-projected beams and chevrons behave behind walls and terrain. Fine-tune in Advanced -> Occlusion.", defOccLabel)

    ImGui.Separator()
    if sectionHeader("Auto-Hide Contexts:", "setup_hide", cfg, DEF, {
        "hideInCombat", "hideInAds", "hideInDialogue", "hideIndoors", "hideInAutodrive", "hideAsPassenger", "hideOnMetro", "hideOnPhone", "hideOnRadialWheel", "hideWhenVehicleOff", "hideWithoutRadarLens"
    }, "Reset all auto-hide checkboxes.") then changed = true end

    v, c = ImGui.Checkbox("Combat", cfg.hideInCombat); if c then cfg.hideInCombat = v; changed = true end
    tip("Hide navigation during active combat.", DEF.hideInCombat)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Dialogue", cfg.hideInDialogue); if c then cfg.hideInDialogue = v; changed = true end
    tip("Hide navigation during dialogue scenes and cutscenes.", DEF.hideInDialogue)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("ADS (Foot)", cfg.hideInAds); if c then cfg.hideInAds = v; changed = true end
    tip("Hide walking navigation while aiming down sights.", DEF.hideInAds)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Indoors (Foot)", cfg.hideIndoors); if c then cfg.hideIndoors = v; changed = true end
    tip("Hide walking navigation inside interiors. Does not affect driving in tunnels or garages.", DEF.hideIndoors)

    v, c = ImGui.Checkbox("Autodrive", cfg.hideInAutodrive); if c then cfg.hideInAutodrive = v; changed = true end
    tip("Hide navigation during Autodrive, Free Roam, or Delamain Taxi rides.", DEF.hideInAutodrive)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Passenger", cfg.hideAsPassenger); if c then cfg.hideAsPassenger = v; changed = true end
    tip("Hide navigation when riding as a passenger.", DEF.hideAsPassenger)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Metro", cfg.hideOnMetro); if c then cfg.hideOnMetro = v; changed = true end
    tip("Hide navigation on the NCART metro.", DEF.hideOnMetro)

    v, c = ImGui.Checkbox("Phone", cfg.hideOnPhone); if c then cfg.hideOnPhone = v; changed = true end
    tip("Hide navigation when the phone contacts or SMS overlay is open. Turn off for mods like Walk and Talk.", DEF.hideOnPhone)
    ImGui.SameLine()
    v, c = ImGui.Checkbox("Radial Wheel", cfg.hideOnRadialWheel); if c then cfg.hideOnRadialWheel = v; changed = true end
    tip("Hide navigation while the weapon/quickslot radial wheel is open.", DEF.hideOnRadialWheel)

    v, c = ImGui.Checkbox("(Enhanced Vehicle System) Vehicle Off", cfg.hideWhenVehicleOff)
    if c then cfg.hideWhenVehicleOff = v; changed = true end
    tip("Hide driving navigation and defer mount pulse until vehicle power/ignition turns on (Enhanced Vehicle System; auto-releases if moving).", DEF.hideWhenVehicleOff)

    v, c = ImGui.Checkbox("(Immersive Cyberware) No Radar Lens", cfg.hideWithoutRadarLens)
    if c then cfg.hideWithoutRadarLens = v; changed = true end
    tip("Hide navigation when Immersive Cyberware is installed and the Kiroshi Radar lens is not equipped (respects Immersive Cyberware's Radar setting).", DEF.hideWithoutRadarLens)

    ImGui.Separator()
    if sectionHeader("Street Races:", "setup_races", cfg, DEF, { "raceMode", "raceIgnoreCombat", "raceHideVanillaChevrons" }, "Reset street race settings.") then
        changed = true
    end
    local raceIdx = cfg.raceMode == "hide" and 1 or 0
    local defRaceLabel = DEF.raceMode == "hide" and RACE_LABELS[2] or RACE_LABELS[1]
    local newRace, rc = ImGui.Combo("Race Mode##setup_race_mode", raceIdx, RACE_LABELS, 2)
    if rc then cfg.raceMode = RACE_MODES[newRace + 1]; changed = true end
    tip("Follow Track draws the course for official street races (and yields on quest detours). Hide turns navigation off during races. Set the track color under Advanced -> Colors.", defRaceLabel)
    if cfg.raceMode == "track" then
        v, c = ImGui.Checkbox("Show During Combat##setup_race_combat", cfg.raceIgnoreCombat)
        if c then cfg.raceIgnoreCombat = v; changed = true end
        tip("Ignore Auto-Hide on Combat while racing.", DEF.raceIgnoreCombat)

        v, c = ImGui.Checkbox("(Codeware) Hide Vanilla Chevrons##setup_race_chevrons", cfg.raceHideVanillaChevrons)
        if c then cfg.raceHideVanillaChevrons = v; changed = true end
        tip("Hide the game's yellow road chevrons while racing (requires Codeware).", DEF.raceHideVanillaChevrons)
    end

    return changed
end

local function drawModeBeamTab(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c

    local nearMax = isDriving and 100.0 or 30.0
    local farMin = isDriving and 5.0 or 3.0
    local farMax = isDriving and 300.0 or 120.0
    local liMin, liMax, liFmt = isDriving and 8.0 or 1.5, isDriving and 45.0 or 10.0, isDriving and "%.0f" or "%.1f"
    local loMin, loMax, loFmt = isDriving and 6.0 or 1.5, isDriving and 35.0 or 10.0, isDriving and "%.0f" or "%.1f"

    if sectionHeader("Scope & Offset:", tagId .. "_beam_basic", prof, defProf, {
        "steadyScope", "turnLeadIn", "turnLeadOut", "nearOffset", "nearOffsetSpeedMult"
    }, "Reset beam scope, turn lead-in/out, and near offset.") then
        changed = true
    end

    local sModes = { "full", "turns" }
    local sLabels = { "Full route", "Turns only" }
    local sIdx = prof.steadyScope == "turns" and 1 or 0
    local defScopeLabel = defProf.steadyScope == "turns" and sLabels[2] or sLabels[1]
    local newScope, sc = ImGui.Combo("Steady-State Scope##" .. tagId, sIdx, sLabels, 2)
    if sc then prof.steadyScope = sModes[newScope + 1]; changed = true end
    tip("Where the steady-state beam stays visible between pulses: along the full route ahead, or only around upcoming turns.", defScopeLabel)

    if prof.steadyScope == "turns" then
        v, c = ImGui.SliderFloat("Turn Lead-In (m)##" .. tagId, prof.turnLeadIn, liMin, liMax, liFmt)
        if c then prof.turnLeadIn = v; changed = true end
        tip("Meters before the turn apex where the steady-state turn segment begins (Turns only mode).", defProf.turnLeadIn, "m")

        v, c = ImGui.SliderFloat("Turn Lead-Out (m)##" .. tagId, prof.turnLeadOut, loMin, loMax, loFmt)
        if c then prof.turnLeadOut = v; changed = true end
        tip("Meters past the turn apex where the steady-state turn segment ends (Turns only mode).", defProf.turnLeadOut, "m")
    end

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

    return changed
end

local function drawSharedHint(prof)
    local parts = {}
    if not prof.separateLayerFades then parts[#parts + 1] = "Near/Far Fade" end
    if not prof.separateLayerLuminosity then parts[#parts + 1] = "Luminosity" end
    if not prof.separateLayerDecay then parts[#parts + 1] = "Pulse Decay" end
    if #parts > 0 then
        ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Shared (see Shared tab): " .. table.concat(parts, ", ") .. ".")
    end
end

local function drawModeLayersTab(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c
    local nearMax = isDriving and 100.0 or 30.0
    local farMin = isDriving and 5.0 or 3.0
    local farMax = isDriving and 300.0 or 120.0
    local radMin = isDriving and 0.10 or 0.05
    local radMax = isDriving and 2.50 or 1.00

    if not ImGui.BeginTabBar("KiroshiNavLayerTabs_" .. tagId) then
        return false
    end

    if ImGui.BeginTabItem("Shared##lyr_shared_" .. tagId) then
        if sectionHeader("Shared Layer Settings:", tagId .. "_layers_shared", prof, defProf, {
            "separateLayerFades", "nearFade", "farFade",
            "separateLayerLuminosity", "steadyLuminosity", "pulseLuminosity",
            "separateLayerDecay", "pulseDecay",
        }, "Reset shared layer toggles and shared fade, luminosity, and decay values.") then
            changed = true
        end

        local sharedFades = not prof.separateLayerFades
        v, c = ImGui.Checkbox("Shared Near/Far Fade##" .. tagId, sharedFades)
        if c then
            if (not v) and (not prof.separateLayerFades) then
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
            prof.separateLayerFades = not v
            changed = true
        end
        tip("Use one Near Fade and Far Fade across all three layers. Uncheck to tune each layer separately.", not defProf.separateLayerFades)

        if not prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##shared_" .. tagId, prof.nearFade, 0.0, nearMax, "%.1f")
            if c then prof.nearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for all layers (0.0m starts crisply at Near Offset).", defProf.nearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##shared_" .. tagId, prof.farFade, farMin, farMax, "%.0f")
            if c then prof.farFade = v; changed = true end
            tip("Distance ahead of V where the steady-state beam fades out (Full route mode).", defProf.farFade, "m")
        end

        local sharedLum = not prof.separateLayerLuminosity
        v, c = ImGui.Checkbox("Shared Luminosity##" .. tagId, sharedLum)
        if c then
            if (not v) and (not prof.separateLayerLuminosity) then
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
            prof.separateLayerLuminosity = not v
            changed = true
        end
        tip("Use one steady and pulse brightness across all three layers. Uncheck to tune each layer separately.", not defProf.separateLayerLuminosity)

        if not prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##shared_" .. tagId, prof.steadyLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.steadyLuminosity = v; changed = true end
            tip("Steady-state brightness for all layers. Values above 1.00 brighten toward white.", defProf.steadyLuminosity)

            v, c = ImGui.SliderFloat("Pulse Luminosity##shared_" .. tagId, prof.pulseLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseLuminosity = v; changed = true end
            tip("Peak brightness during a pulse before decaying back to steady state. Values above 1.00 brighten toward white.", defProf.pulseLuminosity)
        end

        local sharedDecay = not prof.separateLayerDecay
        v, c = ImGui.Checkbox("Shared Pulse Decay##" .. tagId, sharedDecay)
        if c then
            if (not v) and (not prof.separateLayerDecay) then
                local sameD = math.abs(prof.pulseCoreDecay - prof.pulseShellDecay) < 0.02 and math.abs(prof.pulseCoreDecay - prof.pulseRibbonDecay) < 0.02
                if sameD then
                    prof.pulseCoreDecay = prof.pulseDecay
                    prof.pulseShellDecay = prof.pulseDecay
                    prof.pulseRibbonDecay = prof.pulseDecay
                end
            end
            prof.separateLayerDecay = not v
            changed = true
        end
        tip("Use one pulse decay duration across all three layers. Uncheck to tune each layer separately.", not defProf.separateLayerDecay)

        if not prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##shared_" .. tagId, prof.pulseDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseDecay = v; changed = true end
            tip("Seconds for all layers to fade from pulse back to steady state.", defProf.pulseDecay, "s")
        end

        if prof.separateLayerFades or prof.separateLayerLuminosity or prof.separateLayerDecay then
            ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Unchecked properties are tuned per layer in Center Line, Center Glow, and Outer Rails.")
        end

        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Center Line##lyr_core_" .. tagId) then
        if sectionHeader("Center Line:", tagId .. "_core", prof, defProf, {
            "coreWidth", "coreLuminosity", "coreNearFade", "coreFarFade", "pulseCoreWidth", "pulseCoreLuminosity", "pulseCoreDecay"
        }, "Reset Center Line settings.") then changed = true end

        if prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##core_" .. tagId, prof.coreNearFade, 0.0, nearMax, "%.1f")
            if c then prof.coreNearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for the Center Line.", defProf.coreNearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##core_" .. tagId, prof.coreFarFade, farMin, farMax, "%.0f")
            if c then prof.coreFarFade = v; changed = true end
            tip("Distance ahead of V where steady-state Center Line fades out.", defProf.coreFarFade, "m")
        end

        v, c = ImGui.SliderFloat("Steady Width##core_" .. tagId, prof.coreWidth, 0.0, 4.0, "%.2f")
        if c then prof.coreWidth = v; changed = true end
        tip("Steady-state thickness of the Center Line. 0.00 hides it at steady state.", defProf.coreWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##core_" .. tagId, prof.coreLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.coreLuminosity = v; changed = true end
            tip("Steady-state brightness of the Center Line. Values above 1.00 brighten toward white.", defProf.coreLuminosity)
        end

        v, c = ImGui.SliderFloat("Pulse Width##core_" .. tagId, prof.pulseCoreWidth, 0.0, 4.0, "%.2f")
        if c then prof.pulseCoreWidth = v; changed = true end
        tip("Peak thickness of the Center Line during a pulse.", defProf.pulseCoreWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Pulse Luminosity##core_" .. tagId, prof.pulseCoreLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseCoreLuminosity = v; changed = true end
            tip("Peak brightness of the Center Line during a pulse.", defProf.pulseCoreLuminosity)
        end

        if prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##core_" .. tagId, prof.pulseCoreDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseCoreDecay = v; changed = true end
            tip("Seconds for Center Line to decay from pulse back to steady state.", defProf.pulseCoreDecay, "s")
        end

        drawSharedHint(prof)
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Center Glow##lyr_shell_" .. tagId) then
        if sectionHeader("Center Glow:", tagId .. "_shell", prof, defProf, {
            "shellWidth", "shellLuminosity", "shellNearFade", "shellFarFade", "pulseShellWidth", "pulseShellLuminosity", "pulseShellDecay"
        }, "Reset Center Glow settings.") then changed = true end

        if prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##shell_" .. tagId, prof.shellNearFade, 0.0, nearMax, "%.1f")
            if c then prof.shellNearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for the Center Glow.", defProf.shellNearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##shell_" .. tagId, prof.shellFarFade, farMin, farMax, "%.0f")
            if c then prof.shellFarFade = v; changed = true end
            tip("Distance ahead of V where steady-state Center Glow fades out.", defProf.shellFarFade, "m")
        end

        v, c = ImGui.SliderFloat("Steady Width##shell_" .. tagId, prof.shellWidth, 0.0, 4.0, "%.2f")
        if c then prof.shellWidth = v; changed = true end
        tip("Steady-state width of the Center Glow. 0.00 hides it at steady state.", defProf.shellWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##shell_" .. tagId, prof.shellLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.shellLuminosity = v; changed = true end
            tip("Steady-state brightness of the Center Glow.", defProf.shellLuminosity)
        end

        v, c = ImGui.SliderFloat("Pulse Width##shell_" .. tagId, prof.pulseShellWidth, 0.0, 4.0, "%.2f")
        if c then prof.pulseShellWidth = v; changed = true end
        tip("Peak width of the Center Glow during a pulse.", defProf.pulseShellWidth)

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Pulse Luminosity##shell_" .. tagId, prof.pulseShellLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseShellLuminosity = v; changed = true end
            tip("Peak brightness of the Center Glow during a pulse.", defProf.pulseShellLuminosity)
        end

        if prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##shell_" .. tagId, prof.pulseShellDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseShellDecay = v; changed = true end
            tip("Seconds for Center Glow to decay from pulse back to steady state.", defProf.pulseShellDecay, "s")
        end

        drawSharedHint(prof)
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Outer Rails##lyr_rib_" .. tagId) then
        if sectionHeader("Outer Rails:", tagId .. "_rib", prof, defProf, {
            "ribbonWidth", "ribbonRadius", "ribbonLuminosity", "ribbonNearFade", "ribbonFarFade",
            "pulseRibbonWidth", "pulseRibbonRadius", "pulseRibbonLuminosity", "pulseRibbonDecay"
        }, "Reset Outer Rails settings.") then changed = true end

        if prof.separateLayerFades then
            v, c = ImGui.SliderFloat("Near Fade (m)##rib_" .. tagId, prof.ribbonNearFade, 0.0, nearMax, "%.1f")
            if c then prof.ribbonNearFade = v; changed = true end
            tip("Fade-in ramp length past Near Offset for the Outer Rails.", defProf.ribbonNearFade, "m")

            v, c = ImGui.SliderFloat("Far Fade (m)##rib_" .. tagId, prof.ribbonFarFade, farMin, farMax, "%.0f")
            if c then prof.ribbonFarFade = v; changed = true end
            tip("Distance ahead of V where steady-state Outer Rails fade out.", defProf.ribbonFarFade, "m")
        end

        v, c = ImGui.SliderFloat("Steady Width##rib_" .. tagId, prof.ribbonWidth, 0.0, 4.0, "%.2f")
        if c then prof.ribbonWidth = v; changed = true end
        tip("Steady-state thickness of the twin Outer Rails. 0.00 hides them at steady state.", defProf.ribbonWidth)

        v, c = ImGui.SliderFloat("Steady Radius (m)##rib_" .. tagId, prof.ribbonRadius, radMin, radMax, "%.2f")
        if c then prof.ribbonRadius = v; changed = true end
        tip("Half-width in meters between the center line and each outer rail at steady state.", defProf.ribbonRadius, "m")

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Steady Luminosity##rib_" .. tagId, prof.ribbonLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.ribbonLuminosity = v; changed = true end
            tip("Steady-state brightness of the Outer Rails.", defProf.ribbonLuminosity)
        end

        v, c = ImGui.SliderFloat("Pulse Width##rib_" .. tagId, prof.pulseRibbonWidth, 0.0, 4.0, "%.2f")
        if c then prof.pulseRibbonWidth = v; changed = true end
        tip("Peak thickness of the Outer Rails during a pulse.", defProf.pulseRibbonWidth)

        v, c = ImGui.SliderFloat("Pulse Radius (m)##rib_" .. tagId, prof.pulseRibbonRadius, radMin, radMax, "%.2f")
        if c then prof.pulseRibbonRadius = v; changed = true end
        tip("Half-width in meters from the center line during a pulse before settling to Steady Radius.", defProf.pulseRibbonRadius, "m")

        if prof.separateLayerLuminosity then
            v, c = ImGui.SliderFloat("Pulse Luminosity##rib_" .. tagId, prof.pulseRibbonLuminosity, 0.0, 1.60, "%.2f")
            if c then prof.pulseRibbonLuminosity = v; changed = true end
            tip("Peak brightness of the Outer Rails during a pulse.", defProf.pulseRibbonLuminosity)
        end

        if prof.separateLayerDecay then
            v, c = ImGui.SliderFloat("Pulse Decay (s)##rib_" .. tagId, prof.pulseRibbonDecay, 0.15, 5.0, "%.2f")
            if c then prof.pulseRibbonDecay = v; changed = true end
            tip("Seconds for Outer Rails width, radius, and brightness to decay back to steady state.", defProf.pulseRibbonDecay, "s")
        end

        drawSharedHint(prof)
        ImGui.EndTabItem()
    end

    ImGui.EndTabBar()
    return changed
end

local function drawModeCalloutsTab(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c

    if not ImGui.BeginTabBar("KiroshiNavCalloutTabs_" .. tagId) then
        return false
    end

    if ImGui.BeginTabItem("Icons##call_icons_" .. tagId) then
        local iconResetKeys = {
            "showCallout", "calloutStyle", "calloutHeight", "calloutIconScale", "calloutTextScale",
            "calloutLuminosity", "calloutPulseLuminosity", "calloutPulseDecay",
            "chevronStrobe", "chevronFillLuminosity", "chevronOutlineLuminosity",
            "showDestinationCallout", "destinationRadius",
        }
        if sectionHeader("Turn & Destination Icons:", tagId .. "_tag", prof, defProf, iconResetKeys,
            "Reset turn icon, text, luminosity, and destination ring settings.") then
            changed = true
        end

        v, c = ImGui.Checkbox("Show Turn Callout##" .. tagId, prof.showCallout)
        if c then prof.showCallout = v; changed = true end
        tip("Show a turn indicator and distance at the next upcoming turn.", defProf.showCallout)

        if prof.showCallout then
            local cStyles = { "ground", "icon" }
            local cLabels = { "Ground Chevrons", "Floating Turn Icon" }
            local cIdx = prof.calloutStyle == "icon" and 1 or 0
            local defStyleLabel = defProf.calloutStyle == "icon" and cLabels[2] or cLabels[1]
            local newCS, csc = ImGui.Combo("Callout Style##" .. tagId, cIdx, cLabels, 2)
            if csc then prof.calloutStyle = cStyles[newCS + 1]; changed = true end
            tip("Ground Chevrons draws curved chevrons flat on the road/walkway. Floating Turn Icon draws a 3D arrow above the turn.", defStyleLabel)

            if prof.calloutStyle == "icon" then
                local hLo, hHi = isDriving and 0.25 or 0.20, isDriving and 3.5 or 2.4
                v, c = ImGui.SliderFloat("Height (m)##" .. tagId, prof.calloutHeight, hLo, hHi, "%.2f")
                if c then prof.calloutHeight = v; changed = true end
                tip("Height in meters above the ground for the floating turn icon.", defProf.calloutHeight, "m")
            else
                v, c = ImGui.Checkbox("Chevron Strobe##" .. tagId, prof.chevronStrobe == true)
                if c then prof.chevronStrobe = v; changed = true end
                tip("Animate a cascading brightness wave forward along the ground chevrons.", defProf.chevronStrobe)

                v, c = ImGui.SliderFloat("Fill Luminosity##chev_fill_" .. tagId, prof.chevronFillLuminosity, 0.0, 1.60, "%.2f")
                if c then prof.chevronFillLuminosity = v; changed = true end
                tip("Brightness of the chevron interior fill. 0.00 hides the fill.", defProf.chevronFillLuminosity)

                v, c = ImGui.SliderFloat("Outline Luminosity##chev_out_" .. tagId, prof.chevronOutlineLuminosity, 0.0, 1.60, "%.2f")
                if c then prof.chevronOutlineLuminosity = v; changed = true end
                tip("Brightness of the chevron outline and edge glow. 0.00 shows only the filled shape.", defProf.chevronOutlineLuminosity)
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
        end

        v, c = ImGui.Checkbox("Show Destination Icon##" .. tagId, prof.showDestinationCallout ~= false)
        if c then prof.showDestinationCallout = v; changed = true end
        tip("Show the destination diamond and distance at the final waypoint.", defProf.showDestinationCallout)

        v, c = ImGui.SliderFloat("Destination Ring Radius (m)##" .. tagId, prof.destinationRadius, 0.0, isDriving and 5.0 or 3.0, "%.2f")
        if c then prof.destinationRadius = v; changed = true end
        tip("Radius of the ground ring at the destination or door threshold. 0.00 disables it.", defProf.destinationRadius, "m")

        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Behavior##call_beh_" .. tagId) then
        local behResetKeys = {
            "timeHorizon", "minHorizon", "maxHorizon", "turnAngleThreshold",
            isDriving and "showChainedHint" or "elevationThreshold",
        }
        if sectionHeader("Turn Lookahead & Detection:", tagId .. "_lookahead", prof, defProf, behResetKeys,
            "Reset turn lookahead distance, bend angle threshold, and secondary hints.") then
            changed = true
        end

        local timeMin, timeMax = isDriving and 3.0 or 1.5, isDriving and 12.0 or 10.0
        local minProxLo, minProxHi = isDriving and 35.0 or 10.0, isDriving and 150.0 or 60.0
        local maxProxLo, maxProxHi = isDriving and 100.0 or 20.0, isDriving and 350.0 or 120.0
        local angMin, angMax = isDriving and 15.0 or 18.0, isDriving and 60.0 or 65.0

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

        if isDriving then
            v, c = ImGui.Checkbox("Show Chained Turn Hint##" .. tagId, prof.showChainedHint)
            if c then prof.showChainedHint = v; changed = true end
            tip("Show a smaller secondary arrow when another turn follows immediately after.", defProf.showChainedHint)
        else
            v, c = ImGui.SliderFloat("Elevation Cue Threshold (m)##" .. tagId, prof.elevationThreshold, 1.5, 6.0, "%.1f")
            if c then prof.elevationThreshold = v; changed = true end
            tip("Vertical height difference required before showing an up/down arrow for stairs or elevators.", defProf.elevationThreshold, "m")
        end

        ImGui.EndTabItem()
    end

    ImGui.EndTabBar()
    return changed
end

local function drawModePulseTab(tagId, prof, defProf, isDriving)
    local changed = false
    local v, c

    if sectionHeader("Pulse Wave Travel:", tagId .. "_pulse_travel", prof, defProf, {
        "pulseReach", "pulseSpeed"
    }, "Reset pulse travel reach and speed.") then
        changed = true
    end

    local rLo, rHi = isDriving and 80.0 or 25.0, isDriving and 320.0 or 120.0
    local sLo, sHi = isDriving and 25.0 or 6.0, isDriving and 320.0 or 100.0

    v, c = ImGui.SliderFloat("Pulse Reach (m)##" .. tagId, prof.pulseReach, rLo, rHi, "%.0f")
    if c then prof.pulseReach = v; changed = true end
    tip("Maximum distance ahead that a pulse travels along the route.", defProf.pulseReach, "m")

    v, c = ImGui.SliderFloat("Pulse Speed (m/s)##" .. tagId, prof.pulseSpeed, sLo, sHi, "%.0f")
    if c then prof.pulseSpeed = v; changed = true end
    tip("Travel speed of the pulse wavefront along the route.", defProf.pulseSpeed, " m/s")

    ImGui.Separator()
    ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Global auto-pulse triggers and periodic timers are in Advanced -> Pulse.")

    return changed
end

local function drawAdvancedModeEditor(ctx, scope, tagId, prof, defProf, isDriving, previewMode)
    local changed = false
    if drawProfileBar(ctx, scope, tagId) then changed = true end

    ImGui.Separator()
    previewMode = drawBeamPreviewBox(ctx, tagId, prof, isDriving, previewMode, 90.0)

    ImGui.Separator()
    if ImGui.BeginTabBar("KiroshiNavModeTabs_" .. tagId) then
        if ImGui.BeginTabItem("Beam##mode_beam_" .. tagId) then
            if drawModeBeamTab(tagId, prof, defProf, isDriving) then changed = true end
            ImGui.EndTabItem()
        end

        if ImGui.BeginTabItem("Beam Layers##mode_layers_" .. tagId) then
            if drawModeLayersTab(tagId, prof, defProf, isDriving) then changed = true end
            ImGui.EndTabItem()
        end

        if ImGui.BeginTabItem("Callouts##mode_call_" .. tagId) then
            if drawModeCalloutsTab(tagId, prof, defProf, isDriving) then changed = true end
            ImGui.EndTabItem()
        end

        if ImGui.BeginTabItem("Pulse##mode_pls_" .. tagId) then
            if drawModePulseTab(tagId, prof, defProf, isDriving) then changed = true end
            ImGui.EndTabItem()
        end

        ImGui.EndTabBar()
    end

    return changed, previewMode
end

local function drawRouteTab(cfg, DEF)
    local changed = false
    local v, c

    if sectionHeader("Route & Display:", "beh_core", cfg, DEF, {
        "prioritizePoi", "offRoadFallback", "followFlightRoute", "flightZOffset", "flightRangeScale", "overspeedWarn", "curveSparseChords", "pruneSpurs",
        "smoothFade", "recalcCrossFade", "recalcCrossFadeDuration", "autoExposure", "daylightBoost"
    }, "Reset route, GPS cleanup, fade, and daylight boost settings.") then changed = true end

    v, c = ImGui.Checkbox("Prioritize Custom Waypoint over Quest", cfg.prioritizePoi)
    if c then cfg.prioritizePoi = v; changed = true end
    tip("Track a custom map pin instead of the active quest when both are set.", DEF.prioritizePoi)

    v, c = ImGui.Checkbox("Off-Road Direct Bearing", cfg.offRoadFallback)
    if c then cfg.offRoadFallback = v; changed = true end
    tip("Draw a terrain-following straight bearing when far off the road network or when road GPS has no path.", DEF.offRoadFallback)

    v, c = ImGui.Checkbox("Follow Flight Route (Let There Be Flight)", cfg.followFlightRoute ~= false)
    if c then cfg.followFlightRoute = v; changed = true end
    tip("Follow Let There Be Flight's 3D aerial route while flying instead of the ground road GPS.", DEF.followFlightRoute)

    if cfg.followFlightRoute ~= false then
        v, c = ImGui.SliderFloat("Flight Beam Z Offset (m)", Config.flightZOffset(cfg), -4.0, 2.0, "%+.2f")
        if c then cfg.flightZOffset = v; changed = true end
        tip("Vertical offset for the aerial beam and callouts relative to Let There Be Flight's route line. Negative values lower the beam under the vehicle.", DEF.flightZOffset, "m")

        v, c = ImGui.SliderFloat("Flight Beam Range", Config.flightRangeScale(cfg), 1.0, 10.0, "%.1fx")
        if c then cfg.flightRangeScale = v; changed = true end
        tip("Multiplier for steady beam distance and pulse reach while flying in Let There Be Flight. Scales further at high flight speeds.", DEF.flightRangeScale, "x")
    end

    v, c = ImGui.Checkbox("High-Speed Turn Warning", cfg.overspeedWarn)
    if c then cfg.overspeedWarn = v; changed = true end
    tip("Show sharp turns earlier and speed up callout animation and audio lead time when approaching faster than braking distance.", DEF.overspeedWarn)

    v, c = ImGui.Checkbox("Curve Sparse GPS Segments", cfg.curveSparseChords ~= false)
    if c then cfg.curveSparseChords = v; changed = true end
    tip("Fit a smooth curve across long (>18m) sparse GPS segments on curving bridges and roads instead of a straight chord.", DEF.curveSparseChords)

    v, c = ImGui.Checkbox("Prune GPS Spurs & Detour Loops", cfg.pruneSpurs ~= false)
    if c then cfg.pruneSpurs = v; changed = true end
    tip("Collapse narrow out-and-back GPS spikes and detour loops when line-of-sight is clear.", DEF.pruneSpurs)

    v, c = ImGui.Checkbox("Smooth Visibility Fade", cfg.smoothFade)
    if c then cfg.smoothFade = v; changed = true end
    tip("Fade navigation in and out over ~0.2s on ADS, dialogue, combat, and vehicle transitions instead of hard-cutting.", DEF.smoothFade)

    v, c = ImGui.Checkbox("Smooth Route Transitions", cfg.recalcCrossFade ~= false)
    if c then cfg.recalcCrossFade = v; changed = true end
    tip("Sweep a smooth near-to-far dissolve wave from the old route to the new route when GPS recalculates or switches instead of snapping in one frame.", DEF.recalcCrossFade)

    if cfg.recalcCrossFade ~= false then
        local durVal = cfg.recalcCrossFadeDuration == nil and DEF.recalcCrossFadeDuration or cfg.recalcCrossFadeDuration
        v, c = ImGui.SliderFloat("Route Transition Duration (s)##rt_cf_dur", durVal, 0.10, 0.60, "%.2f")
        if c then cfg.recalcCrossFadeDuration = v; changed = true end
        tip("Seconds for the smoothstep dissolve wave to sweep from near the player to the horizon on route changes.", DEF.recalcCrossFadeDuration, "s")
    end

    v, c = ImGui.Checkbox("Auto-Exposure (Daylight Boost)", cfg.autoExposure)
    if c then cfg.autoExposure = v; changed = true end
    tip("Boost brightness outdoors during midday hours; dampened automatically indoors and at night.", DEF.autoExposure)

    if cfg.autoExposure then
        v, c = ImGui.SliderFloat("Daylight Boost", (cfg.daylightBoost == nil and 0.28 or cfg.daylightBoost) * 100.0, 0.0, 60.0, "+%.0f%%")
        if c then cfg.daylightBoost = v / 100.0; changed = true end
        tip("Maximum midday brightness and opacity boost outdoors.", (DEF.daylightBoost or 0.28) * 100.0, "%")
    end

    return changed
end

local function drawOcclusionTab(cfg, DEF)
    local changed = false
    local v, c

    if sectionHeader("Occlusion Tuning:", "beh_occ", cfg, DEF, {
        "ghostAlpha", "occlusionTargets", "occlusionMargin", "occlusionFade"
    }, "Reset occlusion tuning settings.") then changed = true end

    if cfg.occlusionMode == "off" then
        ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Obstacle Occlusion is set to Off on Setup.")
        return changed
    end

    if cfg.occlusionMode == "ghost" then
        v, c = ImGui.SliderFloat("Ghost Alpha", cfg.ghostAlpha, 0.04, 0.40, "%.2f")
        if c then cfg.ghostAlpha = v; changed = true end
        tip("Opacity multiplier for occluded segments in Ghost mode.", DEF.ghostAlpha)
    end

    local occTgt = cfg.occlusionTargets or "all"
    local occTgtIdx = occTgt == "vehicles" and 1 or (occTgt == "static" and 2 or 0)
    local defTgtLabel = DEF.occlusionTargets == "vehicles" and OCC_TARGET_LABELS[2]
        or (DEF.occlusionTargets == "static" and OCC_TARGET_LABELS[3] or OCC_TARGET_LABELS[1])
    local newTgt, tc = ImGui.Combo("Occlude Behind##occ_targets", occTgtIdx, OCC_TARGET_LABELS, 3)
    if tc then cfg.occlusionTargets = OCC_TARGET_MODES[newTgt + 1]; changed = true end
    tip("Which world obstacles occlude ground beams and chevrons (floating turn icons are never occluded).\n- All: Buildings, terrain, traffic, your 3rd-person car, traffic poles, barriers, and movable props.\n- Buildings & Vehicles: Buildings, terrain, traffic, and your 3rd-person car (skips pole/prop cutouts).\n- Buildings & Terrain Only: Fastest static-only mode; skips dynamic raycasts and per-frame car-hull refresh.", defTgtLabel)

    v, c = ImGui.SliderFloat("Occlusion Margin (m)", cfg.occlusionMargin == nil and 0.0 or cfg.occlusionMargin, 0.0, 1.50, "%.2f")
    if c then cfg.occlusionMargin = v; changed = true end
    tip("Extra distance before and after an obstacle edge treated as occluded (hides bevel/collider mismatch).", DEF.occlusionMargin, "m")

    v, c = ImGui.SliderFloat("Occlusion Fade (m)", cfg.occlusionFade == nil and 1.30 or cfg.occlusionFade, 0.0, 2.50, "%.2f")
    if c then cfg.occlusionFade = v; changed = true end
    tip("Distance over which the beam fades into occluded state before an obstacle edge (0.00m = hard cut).", DEF.occlusionFade, "m")

    return changed
end

local function drawWrongWayTab(cfg, DEF)
    local changed = false
    local v, c

    if sectionHeader("Wrong-Way Indicator:", "beh_uturn", cfg, DEF, {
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

    if sectionHeader("Auto-Pulse Timing:", "pls_timing", p, pd, {
        "enabled", "autoCooldown", "independentEventTimers",
        "intermittentEnabled", "intermittentInterval", "intermittentMode",
        "intermittentMovingOnly", "intermittentResetOnPulse", "intermittentResetsAutoCd"
    }, "Reset event-based and timer-based pulse settings.") then changed = true end

    local sliderColX = calcCheckboxColX(p.intermittentEnabled and "Timer Only While Moving" or "Event-Based Pulse")
    local function drawInlinePulseSlider(id, val, lo, hi, fmt, defVal, tipText)
        ImGui.SameLine(sliderColX)
        local pushedW = false
        if ImGui.PushItemWidth then
            local availW = 200.0
            if ImGui.GetContentRegionAvail then
                local aw = ImGui.GetContentRegionAvail()
                if aw and aw > 90.0 then availW = aw end
            end
            ImGui.PushItemWidth(math.max(90.0, availW - 4.0))
            pushedW = true
        end
        local sv, sc = ImGui.SliderFloat(id, val, lo, hi, fmt)
        if pushedW and ImGui.PopItemWidth then ImGui.PopItemWidth() end
        tip(tipText, defVal, "s")
        return sv, sc
    end

    v, c = ImGui.Checkbox("Event-Based Pulse", p.enabled)
    if c then p.enabled = v; changed = true end
    tip("Fire pulses automatically on navigation events below. Manual keybind always works.", pd.enabled)
    if p.enabled then
        v, c = drawInlinePulseSlider("##pls_evt_cd", p.autoCooldown, 0.5, 6.0, "Cooldown: %.1f s", pd.autoCooldown,
            "Minimum seconds between automatic event pulses.")
        if c then p.autoCooldown = v; changed = true end
    end

    v, c = ImGui.Checkbox("Timer-Based Pulse", p.intermittentEnabled)
    if c then p.intermittentEnabled = v; changed = true end
    tip("Fire a route pulse repeatedly on a fixed timer.", pd.intermittentEnabled)
    if p.intermittentEnabled then
        v, c = drawInlinePulseSlider("##pls_tmr_int", p.intermittentInterval, 0.5, 20.0, "Every %.1f s", pd.intermittentInterval,
            "Seconds between timer-based pulses.")
        if c then p.intermittentInterval = v; changed = true end

        v, c = ImGui.Checkbox("Timer Only While Moving", p.intermittentMovingOnly)
        if c then p.intermittentMovingOnly = v; changed = true end
        tip("Pause the timer while stopped or parked.", pd.intermittentMovingOnly)

        ImGui.SameLine(sliderColX)
        local pushedW = false
        if ImGui.PushItemWidth then
            local availW = 200.0
            if ImGui.GetContentRegionAvail then
                local aw = ImGui.GetContentRegionAvail()
                if aw and aw > 90.0 then availW = aw end
            end
            ImGui.PushItemWidth(math.max(90.0, availW - 4.0))
            pushedW = true
        end
        local iIdx = p.intermittentMode == "both" and 0 or (p.intermittentMode == "driving" and 1 or 2)
        local defIModeLabel = pd.intermittentMode == "both" and INTERMITTENT_LABELS[1] or (pd.intermittentMode == "driving" and INTERMITTENT_LABELS[2] or INTERMITTENT_LABELS[3])
        local newIMode, ic = ImGui.Combo("##pls_mode", iIdx, INTERMITTENT_LABELS, 3)
        if pushedW and ImGui.PopItemWidth then ImGui.PopItemWidth() end
        if ic then p.intermittentMode = INTERMITTENT_MODES[newIMode + 1]; changed = true end
        tip("Which locomotion modes run the timer-based pulse.", defIModeLabel)
    end

    if p.enabled then
        v, c = ImGui.Checkbox("Independent Event Cooldowns", p.independentEventTimers)
        if c then p.independentEventTimers = v; changed = true end
        tip("Track separate cooldown timers per event type instead of sharing one global cooldown.", pd.independentEventTimers)
    end

    if p.enabled and p.intermittentEnabled then
        v, c = ImGui.Checkbox("Event resets Timer Cooldown", p.intermittentResetOnPulse)
        if c then p.intermittentResetOnPulse = v; changed = true end
        tip("Restart the periodic timer whenever a manual or event pulse fires.", pd.intermittentResetOnPulse)

        v, c = ImGui.Checkbox("Timer-Based Pulse counts as an Event", p.intermittentResetsAutoCd)
        if c then p.intermittentResetsAutoCd = v; changed = true end
        tip("Restart the event cooldown whenever a timer-based pulse fires.", pd.intermittentResetsAutoCd)
    end

    if p.enabled then
        ImGui.Separator()
        if sectionHeader("Triggers:", "pls_evt", p, pd, {
            "onScanner", "onNewRoute", "onRecalc", "onMount", "onTurn", "onTrajectoryShift", "onDestination"
        }, "Reset event pulse triggers.") then changed = true end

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
    end

    ImGui.Separator()
    ImGui.TextColored(0.62, 0.74, 0.84, 1.0, "Bind manual Pulse and Toggle keys in CET -> Bindings.")
    return changed
end

local function drawAudioSynthDesigner(ctx, cfg, DEF)
    local changed = false
    local v, c
    local state = ctx.state
    local currentRoute = ctx.currentRoute
    local a, ad = cfg.audio, DEF.audio

    if not a.enabled then
        ImGui.TextColored(1.0, 0.82, 0.42, 1.0, "Enable Spatial Audio above to audition synth patches.")
    end

    if not ImGui.BeginTabBar("KiroshiNavAudioSynthTabs") then
        return false
    end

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
    return changed
end

local function drawAudioTab(ctx, cfg, DEF)
    local changed = false
    local v, c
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

    ImGui.Separator()
    if not ImGui.BeginTabBar("KiroshiNavAudioTabs") then
        return changed
    end

    local colX = calcCheckboxColX("Walking")
    local function drawAlignedSlider(id, val, lo, hi, fmt, defVal, defSuffix, tipText)
        ImGui.SameLine(colX)
        local pushedW = false
        if ImGui.PushItemWidth then
            local availW = 240.0
            if ImGui.GetContentRegionAvail then
                local aw = ImGui.GetContentRegionAvail()
                if aw and aw > 100.0 then availW = aw end
            end
            ImGui.PushItemWidth(math.max(110.0, availW - 4.0))
            pushedW = true
        end
        local sv, sc = ImGui.SliderFloat(id, val, lo, hi, fmt)
        if pushedW and ImGui.PopItemWidth then ImGui.PopItemWidth() end
        tip(tipText, defVal, defSuffix)
        return sv, sc
    end

    if ImGui.BeginTabItem("Volume##aud_tab_vol") then
        if not a.enabled then
            ImGui.TextColored(1.0, 0.82, 0.42, 1.0, "Enable Spatial Audio above to adjust audio mix.")
        else
            ImGui.Text("Master & Mode Mix:")
            ImGui.SameLine()
            if (ImGui.SmallButton or ImGui.Button)("Reset##aud_vol_rst") then
                a.masterVolume = ad.masterVolume
                a.drivingEnabled = ad.drivingEnabled
                a.drivingVolume = ad.drivingVolume
                a.walkingEnabled = ad.walkingEnabled
                a.walkingVolume = ad.walkingVolume
                a.turn.volume = ad.turn.volume
                a.uTurn.volume = ad.uTurn.volume
                a.arrive.volume = ad.arrive.volume
                a.occlusion = ad.occlusion
                changed = true
            end
            tip("Reset all audio volumes, locomotion toggles, and wall muffling.")

            if ImGui.AlignTextToFramePadding then ImGui.AlignTextToFramePadding() end
            ImGui.Text("Master")
            v, c = drawAlignedSlider("##aud_vol_master", (a.masterVolume or 0.0) * 100.0, 0.0, 150.0, "%.0f%%",
                (ad.masterVolume or 0.0) * 100.0, "%", "Overall volume multiplier for all navigation audio cues.")
            if c then a.masterVolume = v / 100.0; changed = true end

            v, c = ImGui.Checkbox("Driving##aud_en_drv", a.drivingEnabled)
            if c then a.drivingEnabled = v; changed = true end
            tip("Play audio cues while driving.", ad.drivingEnabled)
            if a.drivingEnabled then
                v, c = drawAlignedSlider("##aud_vol_drv", (a.drivingVolume or 0.0) * 100.0, 0.0, 150.0, "%.0f%%",
                    (ad.drivingVolume or 0.0) * 100.0, "%", "Volume multiplier for driving cues.")
                if c then a.drivingVolume = v / 100.0; changed = true end
            else
                ImGui.SameLine(colX)
                ImGui.TextColored(0.55, 0.62, 0.68, 1.0, "Off")
            end

            v, c = ImGui.Checkbox("Walking##aud_en_wlk", a.walkingEnabled)
            if c then a.walkingEnabled = v; changed = true end
            tip("Play audio cues while on foot.", ad.walkingEnabled)
            if a.walkingEnabled then
                v, c = drawAlignedSlider("##aud_vol_wlk", (a.walkingVolume or 0.0) * 100.0, 0.0, 150.0, "%.0f%%",
                    (ad.walkingVolume or 0.0) * 100.0, "%", "Volume multiplier for walking cues.")
                if c then a.walkingVolume = v / 100.0; changed = true end
            else
                ImGui.SameLine(colX)
                ImGui.TextColored(0.55, 0.62, 0.68, 1.0, "Off")
            end

            ImGui.Separator()
            ImGui.Text("Cue Levels:")

            if ImGui.AlignTextToFramePadding then ImGui.AlignTextToFramePadding() end
            ImGui.Text("Turns")
            v, c = drawAlignedSlider("##aud_vol_turn", (a.turn.volume or 0.0) * 100.0, 0.0, 150.0, "%.0f%%",
                (ad.turn.volume or 0.0) * 100.0, "%", "Relative volume for turn and S-bend cues.")
            if c then a.turn.volume = v / 100.0; changed = true end

            if ImGui.AlignTextToFramePadding then ImGui.AlignTextToFramePadding() end
            ImGui.Text("U-Turn")
            v, c = drawAlignedSlider("##aud_vol_uturn", (a.uTurn.volume or 0.0) * 100.0, 0.0, 150.0, "%.0f%%",
                (ad.uTurn.volume or 0.0) * 100.0, "%", "Relative volume for wrong-way U-turn cues.")
            if c then a.uTurn.volume = v / 100.0; changed = true end

            if ImGui.AlignTextToFramePadding then ImGui.AlignTextToFramePadding() end
            ImGui.Text("Arrival")
            v, c = drawAlignedSlider("##aud_vol_arrive", (a.arrive.volume or 0.0) * 100.0, 0.0, 150.0, "%.0f%%",
                (ad.arrive.volume or 0.0) * 100.0, "%", "Relative volume for destination arrival cues.")
            if c then a.arrive.volume = v / 100.0; changed = true end

            ImGui.Separator()
            v, c = ImGui.Checkbox("Muffle Behind Walls", a.occlusion)
            if c then a.occlusion = v; changed = true end
            tip("Apply AudioXL low-pass occlusion when a 3D cue source is behind geometry.", ad.occlusion)
        end

        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Cues##aud_tab_cues") then
        if not a.enabled then
            ImGui.TextColored(1.0, 0.82, 0.42, 1.0, "Enable Spatial Audio above to configure audio cues.")
        else
            ImGui.Text("Active Cues & Cooldowns:")
            ImGui.SameLine()
            if (ImGui.SmallButton or ImGui.Button)("Reset##aud_cues_rst") then
                a.turn.enabled = ad.turn.enabled
                a.turn.cooldown = ad.turn.cooldown
                a.uTurn.enabled = ad.uTurn.enabled
                a.uTurn.cooldown = ad.uTurn.cooldown
                a.arrive.enabled = ad.arrive.enabled
                a.arrive.cooldown = ad.arrive.cooldown
                changed = true
            end
            tip("Reset cue enable toggles and cooldowns to defaults.")

            v, c = ImGui.Checkbox("Turns##aud_en_t", a.turn.enabled)
            if c then a.turn.enabled = v; changed = true end
            tip("Play directional audio cues for upcoming turns and S-bends.", ad.turn.enabled)
            if a.turn.enabled then
                v, c = drawAlignedSlider("##aud_cd_turn", a.turn.cooldown, 0.0, 20.0, "Cooldown: %.1f s",
                    ad.turn.cooldown, "s", "Minimum seconds between turn cues (0.0s = no cooldown).")
                if c then a.turn.cooldown = v; changed = true end
            else
                ImGui.SameLine(colX)
                ImGui.TextColored(0.55, 0.62, 0.68, 1.0, "Off")
            end

            v, c = ImGui.Checkbox("U-Turn##aud_en_u", a.uTurn.enabled)
            if c then a.uTurn.enabled = v; changed = true end
            tip("Play audio cues when heading the wrong way.", ad.uTurn.enabled)
            if a.uTurn.enabled then
                v, c = drawAlignedSlider("##aud_cd_uturn", a.uTurn.cooldown, 0.0, 30.0, "Cooldown: %.1f s",
                    ad.uTurn.cooldown, "s", "Minimum seconds between U-turn cues.")
                if c then a.uTurn.cooldown = v; changed = true end
            else
                ImGui.SameLine(colX)
                ImGui.TextColored(0.55, 0.62, 0.68, 1.0, "Off")
            end

            v, c = ImGui.Checkbox("Arrival##aud_en_a", a.arrive.enabled)
            if c then a.arrive.enabled = v; changed = true end
            tip("Play an arrival chime when reaching the destination.", ad.arrive.enabled)
            if a.arrive.enabled then
                v, c = drawAlignedSlider("##aud_cd_arrive", a.arrive.cooldown, 0.0, 30.0, "Cooldown: %.1f s",
                    ad.arrive.cooldown, "s", "Minimum seconds between arrival cues.")
                if c then a.arrive.cooldown = v; changed = true end
            else
                ImGui.SameLine(colX)
                ImGui.TextColored(0.55, 0.62, 0.68, 1.0, "Off")
            end

            if a.turn.enabled then
                ImGui.Separator()
                ImGui.Text("Turn Timing & Pulse Sync:")
                ImGui.SameLine()
                if (ImGui.SmallButton or ImGui.Button)("Reset##aud_lead_rst") then
                    a.drivingLeadTime = ad.drivingLeadTime
                    a.walkingLeadTime = ad.walkingLeadTime
                    a.turn.syncWithPulse = ad.turn.syncWithPulse
                    a.turn.playOnEveryPulse = ad.turn.playOnEveryPulse
                    changed = true
                end
                tip("Reset driving/walking audio lead times and turn pulse sync.")

                v, c = ImGui.SliderFloat("Driving Lead Time (s)", a.drivingLeadTime, 2.0, 8.0, "%.1f")
                if c then a.drivingLeadTime = v; changed = true end
                tip("Seconds before a driving turn (scaled by speed) when the turn cue can trigger.", ad.drivingLeadTime, "s")

                v, c = ImGui.SliderFloat("Walking Lead Time (s)", a.walkingLeadTime, 1.5, 8.0, "%.1f")
                if c then a.walkingLeadTime = v; changed = true end
                tip("Seconds before a walking corner (scaled by speed) when the turn cue can trigger.", ad.walkingLeadTime, "s")

                v, c = ImGui.Checkbox("Sync turn cues with pulse", a.turn.syncWithPulse)
                if c then a.turn.syncWithPulse = v; changed = true end
                tip("Trigger a turn's cue alongside the pulse wave once per corner (falls back to lead time if no pulse fires).", ad.turn.syncWithPulse)

                v, c = ImGui.Checkbox("Play turn cue on every pulse", a.turn.playOnEveryPulse)
                if c then a.turn.playOnEveryPulse = v; changed = true end
                tip("Replay the upcoming turn cue on every pulse instead of once per corner.", ad.turn.playOnEveryPulse)
            end
        end

        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Synth Designer##aud_tab_synth") then
        if drawAudioSynthDesigner(ctx, cfg, DEF) then changed = true end
        ImGui.EndTabItem()
    end

    ImGui.EndTabBar()
    return changed
end

local function drawAdvancedTab(ctx, cfg, DEF)
    local changed = false

    if not ImGui.BeginTabBar("KiroshiNavAdvancedTabs") then
        return false
    end

    if ImGui.BeginTabItem("Driving##adv_drv") then
        local drvChg
        drvChg, previewModeDriving = drawAdvancedModeEditor(ctx, "driving", "drv", cfg.driving, DEF.driving, true, previewModeDriving)
        if drvChg then changed = true end
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Walking##adv_wlk") then
        local wlkChg
        wlkChg, previewModeWalking = drawAdvancedModeEditor(ctx, "walking", "wlk", cfg.walking, DEF.walking, false, previewModeWalking)
        if wlkChg then changed = true end
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Colors##adv_col") then
        if drawColorsTab(cfg, DEF, ctx.currentRoute) then changed = true end
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Pulse##adv_pls") then
        if drawPulseTab(cfg, DEF) then changed = true end
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Route##adv_route") then
        if drawRouteTab(cfg, DEF) then changed = true end
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Occlusion##adv_occ") then
        if drawOcclusionTab(cfg, DEF) then changed = true end
        ImGui.EndTabItem()
    end

    if ImGui.BeginTabItem("Wrong Way##adv_uturn") then
        if drawWrongWayTab(cfg, DEF) then changed = true end
        ImGui.EndTabItem()
    end

    ImGui.EndTabBar()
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
        if ctx.bridgeWarning then
            local warnText = "Warning: " .. tostring(ctx.bridgeWarning)
            if ImGui.TextWrapped then
                ImGui.PushStyleColor(ImGuiCol.Text, 1.0, 0.80, 0.25, 1.0)
                ImGui.TextWrapped(warnText)
                ImGui.PopStyleColor()
            else
                ImGui.TextColored(1.0, 0.80, 0.25, 1.0, warnText)
            end
        end

        if showTelemetry then
            ImGui.Separator()
            local modeLabel = (currentRoute and currentRoute.isFlight)
                and string.format("Flying (%.0f m/s)", state.speed)
                or (state.isDriving and string.format("Driving (%.0f m/s)", state.speed) or string.format("Walking (%.1f m/s)", state.moveSpeed))
            local endTag = ""
            if currentRoute then
                if currentRoute.isFlight then
                    endTag = "flight"
                elseif currentRoute.isRaceTrack then
                    endTag = currentRoute.raceTrackName or "race"
                elseif currentRoute.isOffRoad then
                    endTag = "off-road"
                elseif currentRoute.endIsPortal then
                    endTag = string.format("portal +%.0fm", currentRoute.mappinGap or 0)
                else
                    endTag = "dest"
                end
            end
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
                ImGui.Text("Overwrites Setup, Audio, and Advanced settings.")
                ImGui.TextColored(0.62, 0.78, 0.92, 1.0, "Saved custom profiles in profiles.json are kept.")
                ImGui.Separator()
                if ImGui.Button("Yes, Reset All##kn_reset_yes") then
                    cfg = ctx.onResetAll()
                    for _, pui in pairs(profileUi) do
                        pui.undoSnap = nil
                        pui.undoLabel = nil
                        pui.status = nil
                        pui.err = nil
                    end
                    savedTextScale.driving, savedTextScale.walking = nil, nil
                    savedDestRadius.driving, savedDestRadius.walking = nil, nil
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
            if ImGui.BeginTabItem("Setup") then
                if drawSetupTab(ctx, cfg, DEF) then changed = true end
                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Audio") then
                if drawAudioTab(ctx, cfg, DEF) then changed = true end
                ImGui.EndTabItem()
            end

            if ImGui.BeginTabItem("Advanced") then
                if drawAdvancedTab(ctx, cfg, DEF) then changed = true end
                ImGui.EndTabItem()
            end

            ImGui.EndTabBar()
        end

        if changed then
            Config.save(ctx.configPath, cfg)
            if ctx.onConfigChanged then ctx.onConfigChanged() end
        end
    end
    ImGui.End()
end

return UI

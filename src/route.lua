local Config = require("config")
local World = require("world")
local Races = require("races")
local Perf = require("perf")

local Route = {}

Route.MARKER_CATEGORIES = {
    { key = "quest",      label = "Quests & Story",              tip = "Main jobs, side jobs, and quest objectives." },
    { key = "gig",        label = "Gigs, Fixers & Cyberpsychos", tip = "Fixer gigs, vehicle contracts, and Cyberpsycho sightings." },
    { key = "ncpd",       label = "NCPD Scanner Hustles",        tip = "Assaults in progress, reported crimes, and suspected organized crime." },
    { key = "race",       label = "Street Races",                tip = "Street race courses and repeatable race start markers." },
    { key = "waypoint",   label = "Custom Waypoint",             tip = "Player-placed custom map pins (white target bullseye in 3D, cyan on minimap)." },
    { key = "fastTravel", label = "Fast Travel Dataterms",       tip = "Fast travel terminal beacons." },
    { key = "metro",      label = "NCART Metro Stations",        tip = "NCART metro station entrances." },
    { key = "relic",      label = "Relic Terminals",             tip = "Phantom Liberty Militech / Relic data terminals." },
    { key = "service",    label = "Shops, Ripperdocs & Services", tip = "Vendors, ripperdocs, drop points, apartments, tarot, and vehicles for purchase." },
    { key = "other",      label = "Other / Fallback",            tip = "Any unrecognized or modded map marker." },
}

local CATEGORY_LABELS = {}
for _, entry in ipairs(Route.MARKER_CATEGORIES) do
    CATEGORY_LABELS[entry.key] = entry.label
end

function Route.categoryLabel(cat)
    return CATEGORY_LABELS[cat] or tostring(cat or "Other")
end

local WIDGET_STATE_TO_CAT = {
    Quest = "quest",
    Story = "quest",
    QuestUntracked = "quest",
    QuestComplete = "quest",
    Gigs = "gig",
    Fixer = "gig",
    Crime = "ncpd",
    NCPD = "ncpd",
    MinorActivity = "ncpd",
    POI = "waypoint",
    FastTravel = "fastTravel",
    FastTravelMetro = "metro",
    Relic = "relic",
    ServicePoint = "service",
    Apartment = "service",
    InteractionDefault = "service",
    Default = "other",
}

local function dist2D(a, b)
    local dx = b.x - a.x
    local dy = b.y - a.y
    return math.sqrt(dx * dx + dy * dy)
end

local function dist3D(a, b)
    local dx = b.x - a.x
    local dy = b.y - a.y
    local dz = b.z - a.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function matchAny(haystack, needles)
    for i = 1, #needles do
        if string.find(haystack, needles[i], 1, true) then
            return true
        end
    end
    return false
end

local NCPD_VARIANTS = {
    "GangWatch", "HiddenStash", "Outpost", "SmugglersDen",
    "MinorActivity", "FailedCrossing", "NCPD", "Crime", "Assault",
}
local GIG_VARIANTS = {
    "Gig", "Bounty", "ClientInDistress", "Retrieving", "Sabotage",
    "Thievery", "SOS", "HuntForPsycho", "Fixer", "Courier", "Contract",
    "WorldEncounter",
}
local RACE_VARIANTS = { "Racing" }
local SERVICE_VARIANTS = {
    "ServicePoint", "Ripperdoc", "Gunsmith", "Melee", "Clothes", "Netrunner",
    "MedPoint", "Food", "Junk", "DropPoint", "Apartment", "Tarot",
    "Bar", "Joytoy", "ForPurchase", "Vehicle", "Motorcycle", "Delamain",
    "Stash", "Wardrobe", "DogtownGate", "CityTour",
}
local QUEST_VARIANTS = {
    "DefaultQuest", "ExclamationMark", "Quest", "Story", "ImportantInteraction",
}

local METRO_VARIANTS = { "NCART", "Metro" }
local RELIC_VARIANTS = { "RelicDevice", "Relic" }

local function readMappinVariantInfo(mappin)
    local variant = mappin:GetVariant()
    if not variant then return "", "" end
    local rv = tostring(variant)
    local wsOut = ""
    if MappinUtils and MappinUtils.GetMappinsGroup then
        local okG, group = pcall(MappinUtils.GetMappinsGroup, variant)
        if okG and IsDefined(group) then
            local ws = NameToString(group:WidgetState())
            if ws and ws ~= "" and ws ~= "None" then
                wsOut = ws
            end
        end
    end
    return rv, wsOut
end

-- Checks specific mappin variants before WidgetState() so NCPD scanner hustles
-- (which share the Quest track slot) are not classified as Quests.
-- Returns: categoryKey, rawVariantStr, rawWidgetStateStr
local function classifyMappin(rawVariant, rawWidgetState, fallbackState, kind)
    rawVariant = rawVariant or ""
    rawWidgetState = rawWidgetState or ""

    if rawVariant ~= "" then
        if matchAny(rawVariant, METRO_VARIANTS) then
            return "metro", rawVariant, rawWidgetState
        elseif matchAny(rawVariant, RELIC_VARIANTS) then
            return "relic", rawVariant, rawWidgetState
        elseif matchAny(rawVariant, NCPD_VARIANTS) then
            return "ncpd", rawVariant, rawWidgetState
        elseif string.find(rawVariant, "CustomPosition", 1, true) then
            return "waypoint", rawVariant, rawWidgetState
        elseif string.find(rawVariant, "FastTravel", 1, true) then
            return "fastTravel", rawVariant, rawWidgetState
        elseif matchAny(rawVariant, RACE_VARIANTS) then
            return "race", rawVariant, rawWidgetState
        elseif matchAny(rawVariant, GIG_VARIANTS) then
            return "gig", rawVariant, rawWidgetState
        elseif matchAny(rawVariant, SERVICE_VARIANTS) then
            return "service", rawVariant, rawWidgetState
        end
    end

    if rawWidgetState ~= "" then
        local mapped = WIDGET_STATE_TO_CAT[rawWidgetState]
        if mapped and mapped ~= "other" then
            return mapped, rawVariant, rawWidgetState
        end
    end

    if rawVariant ~= "" and matchAny(rawVariant, QUEST_VARIANTS) then
        return "quest", rawVariant, rawWidgetState
    end

    if fallbackState and fallbackState ~= "" and fallbackState ~= "None" then
        local mapped = WIDGET_STATE_TO_CAT[fallbackState]
        if mapped and mapped ~= "other" then
            return mapped, rawVariant, rawWidgetState
        end
    end

    if kind == "poi" then
        return "waypoint", rawVariant, rawWidgetState
    elseif kind == "quest" then
        return "quest", rawVariant, rawWidgetState
    end
    return "other", rawVariant, rawWidgetState
end

local function resolveMappinCategory(mappin, fallbackState, kind)
    local rawVariant = ""
    local rawWidgetState = ""

    if IsDefined(mappin) then
        local ok, rv, ws = pcall(readMappinVariantInfo, mappin)
        if ok then
            rawVariant = rv or ""
            rawWidgetState = ws or ""
        end
    end

    return classifyMappin(rawVariant, rawWidgetState, fallbackState, kind)
end

function Route.colorForState(stateName, cfg)
    if not cfg.followMinimapColor then
        return cfg.customColor
    end
    local cat = WIDGET_STATE_TO_CAT[stateName] or stateName
    local palette = cfg.markerColors or Config.DEFAULTS.markerColors
    local col = palette and palette[cat]
    if col then return col end
    local defPalette = Config.DEFAULTS.markerColors
    return (defPalette and (defPalette[cat] or defPalette.other)) or { 96, 220, 245 }
end

local rawPtsPool = {}
local rawPtsBuf = {}
local lastRawPtsCount = 0
local rawResBuf = {}

local function readMappinWorldPos(mappin)
    return mappin:GetWorldPosition()
end

local function callFlightIsFlying() return FlightGuidance.IsFlying() end
local function callFlightHasRoute() return FlightGuidance.HasRoute() end
local function callFlightGetRoute() return FlightGuidance.GetRoute() end
local function callFlightGetRevision() return FlightGuidance.GetRouteRevision() end
local function callIwnFlightTarget() return InWorldNavigation.GetFlightTarget() end
local function callIwnFlightRoute() return InWorldNavigation.GetFlightRoute() end

-- Reads Let There Be Flight's 3D aerial route via FlightGuidance (primary) or InWorldNavigation's bridge.
-- When skipPointsRev matches GetRouteRevision(), returns "cached" instead of marshaling array<Vector4>.
-- Returns (pointsOrCached, revisionOrNil, targetIdxOrNil, isFlying) where targetIdx is 0=quest, 1=poi, or nil.
local function readFlightRoute(skipPointsRev)
    local target = nil
    if InWorldNavigation and InWorldNavigation.GetFlightTarget then
        local okT, tVal = pcall(callIwnFlightTarget)
        if okT and type(tVal) == "number" and tVal >= 0 then
            target = tVal
        end
    end

    local isFlying = false
    if FlightGuidance and FlightGuidance.IsFlying and FlightGuidance.HasRoute and FlightGuidance.GetRoute then
        local okF, flying = pcall(callFlightIsFlying)
        if okF and flying == true then
            isFlying = true
            local okH, hasR = pcall(callFlightHasRoute)
            if okH and hasR == true then
                local rev = nil
                if FlightGuidance.GetRouteRevision then
                    local okRev, rVal = pcall(callFlightGetRevision)
                    if okRev and type(rVal) == "number" then rev = rVal end
                end
                if skipPointsRev ~= nil and rev ~= nil and rev == skipPointsRev then
                    return "cached", rev, target, true
                end
                local okR, pts = pcall(callFlightGetRoute)
                if okR and pts and #pts >= 2 then
                    return pts, rev, target, true
                end
            end
        end
    end

    if target ~= nil and InWorldNavigation and InWorldNavigation.GetFlightRoute then
        local okR, pts = pcall(callIwnFlightRoute)
        if okR and pts and #pts >= 2 then
            return pts, nil, target, true
        end
    end
    return nil, nil, nil, isFlying
end

local BRIDGE_WARNING_MSG = "Redscript bridge not loaded (r6/scripts/KiroshiNav/KiroshiNavBridge.reds). Restart Cyberpunk 2077 after updating and ensure In-World Navigation 0.2.4+ is installed."
local bridgeMissing = false
local bridgeWarnedLog = false

local function hasRedscriptBridge(mmcc)
    return mmcc.KiroshiNav_HasQuestMappin ~= nil
        and mmcc.KiroshiNav_HasPOIMappin ~= nil
        and mmcc.KiroshiNav_GetMappinInfo ~= nil
end

local function noteBridgeState(active)
    if active then
        bridgeMissing = false
    else
        bridgeMissing = true
        if not bridgeWarnedLog then
            bridgeWarnedLog = true
            if print then
                print("[KiroshiNav] Warning: " .. BRIDGE_WARNING_MSG)
            end
        end
    end
end

function Route.isBridgeActive()
    return not bridgeMissing
end

function Route.getBridgeWarning()
    return bridgeMissing and BRIDGE_WARNING_MSG or nil
end

function Route.resetBridgeState()
    bridgeMissing = false
    bridgeWarnedLog = false
end

local function callGetMappinInfo(mmcc, isPoi)
    return mmcc:KiroshiNav_GetMappinInfo(isPoi)
end

local function callHasQuestMappin()
    if not InWorldNavigation then return false end
    local iwn = InWorldNavigation.GetInstance()
    if not IsDefined(iwn) then return false end
    local mmcc = iwn.mmcc
    if not IsDefined(mmcc) then return false end
    if hasRedscriptBridge(mmcc) then
        noteBridgeState(true)
        return mmcc:KiroshiNav_HasQuestMappin() == true
    end
    noteBridgeState(false)
    return IsDefined(mmcc:GetQuestMappin())
end

local function hasActiveQuestMappin()
    local ok, res = pcall(callHasQuestMappin)
    return ok and res == true
end

local function readRawInner(cfg, skipFlightRev, questOnly, skipRawKind)
    local iwn = InWorldNavigation.GetInstance()
    if not IsDefined(iwn) then return nil end
    local mmcc = iwn.mmcc
    if not IsDefined(mmcc) then return nil end

    local useBridge = hasRedscriptBridge(mmcc)
    noteBridgeState(useBridge)

    local poiMappin, questMappin = nil, nil
    local hasPoiPin, hasQuestPin = false, false
    if useBridge then
        if not questOnly then
            hasPoiPin = (mmcc:KiroshiNav_HasPOIMappin() == true)
        end
        hasQuestPin = (mmcc:KiroshiNav_HasQuestMappin() == true)
    else
        if not questOnly then
            poiMappin = mmcc:GetPOIMappin()
        end
        questMappin = mmcc:GetQuestMappin()
        hasPoiPin = IsDefined(poiMappin)
        hasQuestPin = IsDefined(questMappin)
    end

    local chosenPts, kind, mappin, fallback
    local hasChosenPin = false
    local isFlight = false
    local reuseFlightCached = false
    local reuseRawCached = false
    local flightRevision = nil
    if cfg.followFlightRoute ~= false then
        local flPts, flRev, flTarget, flActive = readFlightRoute(skipFlightRev)
        if flPts == "cached" or (flPts and #flPts >= 2) then
            if flPts == "cached" then
                reuseFlightCached = true
            else
                chosenPts = flPts
            end
            isFlight = true
            flightRevision = flRev
            local usePoi = (flTarget == 1 and hasPoiPin)
                or (not (flTarget == 0 and hasQuestPin) and (
                    (cfg.prioritizePoi and hasPoiPin)
                    or (not hasQuestPin and (hasPoiPin or flTarget == 1))
                ))
            kind = usePoi and "poi" or "quest"
            hasChosenPin = usePoi and hasPoiPin or hasQuestPin
            mappin = usePoi and (hasPoiPin and poiMappin or nil) or (hasQuestPin and questMappin or nil)
            fallback = usePoi
                and (hasPoiPin and iwn.poiState and NameToString(iwn.poiState) or "POI")
                or (hasQuestPin and iwn.questState and NameToString(iwn.questState) or "Quest")
        elseif flActive then
            -- Mid-air while LTBF is asynchronously planning a new aerial route (or nothing tracked):
            -- stay blank instead of flashing and ground-snapping the street route far below.
            return nil
        end
    end

    if not isFlight then
        -- Metadata-only fast path: skip marshaling native array<Vector4> when the active pin kind
        -- still matches the settled cached route and adaptive raw-poll throttling permits it.
        if skipRawKind then
            if cfg.prioritizePoi then
                if hasPoiPin and skipRawKind == "poi" then
                    reuseRawCached = true
                    kind = "poi"
                    hasChosenPin = true
                    mappin = poiMappin
                    fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
                elseif (not hasPoiPin) and hasQuestPin and skipRawKind == "quest" then
                    reuseRawCached = true
                    kind = "quest"
                    hasChosenPin = true
                    mappin = questMappin
                    fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
                end
            else
                if hasQuestPin and skipRawKind == "quest" then
                    reuseRawCached = true
                    kind = "quest"
                    hasChosenPin = true
                    mappin = questMappin
                    fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
                elseif (not hasQuestPin) and hasPoiPin and skipRawKind == "poi" then
                    reuseRawCached = true
                    kind = "poi"
                    hasChosenPin = true
                    mappin = poiMappin
                    fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
                end
            end
        end
    end

    if (not isFlight) and (not reuseRawCached) then
        -- Marshal only the prioritized array<Vector4> first to avoid copying both questPoints and poiPoints.
        local poiPts, questPts = nil, nil
        local hasPoiPath, hasQuestPath = false, false
        if cfg.prioritizePoi then
            if hasPoiPin then
                poiPts = mmcc.poiPoints
                hasPoiPath = (poiPts ~= nil and #poiPts >= 2)
            end
            if hasPoiPath then
                chosenPts = poiPts
                kind = "poi"
                hasChosenPin = true
                mappin = poiMappin
                fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
            elseif hasQuestPin then
                questPts = mmcc.questPoints
                hasQuestPath = (questPts ~= nil and #questPts >= 2)
                if hasQuestPath then
                    chosenPts = questPts
                    kind = "quest"
                    hasChosenPin = true
                    mappin = questMappin
                    fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
                elseif hasPoiPin then
                    chosenPts = poiPts
                    kind = "poi"
                    hasChosenPin = true
                    mappin = poiMappin
                    fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
                else
                    chosenPts = questPts
                    kind = "quest"
                    hasChosenPin = true
                    mappin = questMappin
                    fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
                end
            elseif hasPoiPin then
                chosenPts = poiPts
                kind = "poi"
                hasChosenPin = true
                mappin = poiMappin
                fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
            else
                return nil
            end
        else
            if hasQuestPin then
                questPts = mmcc.questPoints
                hasQuestPath = (questPts ~= nil and #questPts >= 2)
            end
            if hasQuestPath then
                chosenPts = questPts
                kind = "quest"
                hasChosenPin = true
                mappin = questMappin
                fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
            elseif hasPoiPin then
                poiPts = mmcc.poiPoints
                hasPoiPath = (poiPts ~= nil and #poiPts >= 2)
                if hasPoiPath then
                    chosenPts = poiPts
                    kind = "poi"
                    hasChosenPin = true
                    mappin = poiMappin
                    fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
                elseif hasQuestPin then
                    chosenPts = questPts
                    kind = "quest"
                    hasChosenPin = true
                    mappin = questMappin
                    fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
                else
                    chosenPts = poiPts
                    kind = "poi"
                    hasChosenPin = true
                    mappin = poiMappin
                    fallback = iwn.poiState and NameToString(iwn.poiState) or "POI"
                end
            elseif hasQuestPin then
                chosenPts = questPts
                kind = "quest"
                hasChosenPin = true
                mappin = questMappin
                fallback = iwn.questState and NameToString(iwn.questState) or "Quest"
            else
                return nil
            end
        end
    end

    local nPts = 0
    local reusePoints = reuseFlightCached or reuseRawCached
    if not reusePoints then
        if chosenPts and #chosenPts >= 2 then
            nPts = #chosenPts
            for i = 1, nPts do
                local p = chosenPts[i]
                local slot = rawPtsPool[i]
                if not slot then
                    slot = { x = p.x, y = p.y, z = p.z }
                    rawPtsPool[i] = slot
                else
                    slot.x = p.x
                    slot.y = p.y
                    slot.z = p.z
                end
                rawPtsBuf[i] = slot
            end
        end
        for i = nPts + 1, lastRawPtsCount do
            rawPtsBuf[i] = nil
        end
        lastRawPtsCount = nPts
    end

    local category, rawVariant, rawWidgetState
    local mappinPos = nil
    if useBridge then
        local rv, ws = "", ""
        if hasChosenPin then
            local okInfo, info = pcall(callGetMappinInfo, mmcc, kind == "poi")
            if okInfo and info and info.hasPin then
                if info.variant ~= nil then
                    rv = tostring(info.variant)
                end
                if info.widgetState ~= nil then
                    local w = NameToString and NameToString(info.widgetState) or tostring(info.widgetState)
                    if w and w ~= "" and w ~= "None" then
                        ws = w
                    end
                end
                if type(info.posX) == "number" and type(info.posY) == "number" and type(info.posZ) == "number" then
                    mappinPos = { x = info.posX, y = info.posY, z = info.posZ }
                end
            end
        end
        category, rawVariant, rawWidgetState = classifyMappin(rv, ws, fallback, kind)
    else
        category, rawVariant, rawWidgetState = resolveMappinCategory(mappin, fallback, kind)
        if IsDefined(mappin) then
            local okPos, mp = pcall(readMappinWorldPos, mappin)
            if okPos and mp then
                mappinPos = { x = mp.x, y = mp.y, z = mp.z }
            end
        end
    end

    local hasGpsPath = reusePoints or (nPts >= 2)
    if not hasGpsPath and not mappinPos then
        return nil
    end

    if reusePoints then
        rawResBuf.points = nil
    else
        rawResBuf.points = rawPtsBuf
    end
    rawResBuf.hasGpsPath = hasGpsPath
    rawResBuf.isFlight = isFlight
    rawResBuf.reuseFlightCached = reuseFlightCached
    rawResBuf.reuseRawCached = reuseRawCached
    rawResBuf.flightRevision = flightRevision
    rawResBuf.kind = kind
    rawResBuf.state = category
    rawResBuf.rawVariant = rawVariant
    rawResBuf.rawWidgetState = rawWidgetState
    rawResBuf.color = Route.colorForState(category, cfg)
    rawResBuf.mappinPos = mappinPos
    rawResBuf.mappinHint = rawVariant
    return rawResBuf
end

-- Reads GPS points from MinimapContainerController, or returns mappin-only metadata
-- (hasGpsPath = false) when a tracked waypoint has no road path.
function Route.readRaw(cfg, skipFlightRev, questOnly, skipRawKind)
    if not InWorldNavigation then
        return nil, "Missing dependency: In-World Navigation (in_world_navigation.dll)"
    end
    local dev = Perf.dev
    if dev then dev.scopeBegin(dev.SLOT.route_raw) end
    local ok, result = pcall(readRawInner, cfg, skipFlightRev, questOnly, skipRawKind)
    if dev then
        dev.scopeEnd(dev.SLOT.route_raw)
        if ok and result and result.points then
            dev.prof.countRawPoints(#result.points)
        end
    end
    if not ok then
        return nil, result
    end
    return result, nil
end

-- Detects when CP2077's UpdateGPSPathFromPoints (unclamped points[1] projection) has slid
-- points[1] past points[2], turning segment 1 into a backward fold-back spur.
local function isFrontFoldBack(pts)
    if not pts or #pts < 3 then return false end
    local a, b, c = pts[1], pts[2], pts[3]
    local ax, ay = b.x - a.x, b.y - a.y
    local bx, by = c.x - b.x, c.y - b.y
    local laSq = ax * ax + ay * ay
    local lbSq = bx * bx + by * by
    if laSq <= 1e-4 or lbSq <= 1e-4 then return false end
    local dot = ax * bx + ay * by
    return dot < 0.0 and (dot * dot) > (0.25 * laSq * lbSq)
end

local function projectPointToSeg(p, u, v)
    local vx, vy = v.x - u.x, v.y - u.y
    local lenSq = vx * vx + vy * vy
    local t = 0.0
    if lenSq > 1e-4 then
        t = ((p.x - u.x) * vx + (p.y - u.y) * vy) / lenSq
        if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
    end
    local proj = {
        x = u.x + vx * t,
        y = u.y + vy * t,
        z = u.z + (v.z - u.z) * t,
    }
    return proj, dist2D(p, proj), t
end

-- Anchors polyline start to playerPos, skips unclamped front fold-backs and out-and-back GPS
-- spurs (when a later segment returns close horizontally on the same level with clear Static LOS),
-- and trims short sideways/backward lane-entry stubs near the player.
local function anchorToPlayer(pts, playerPos, isDriving, queries, allowShortcut, forward2D)
    if #pts < 2 or not playerPos then return pts end

    local firstIdx = isFrontFoldBack(pts) and 2 or 1
    local maxSearchArc = isDriving and 65.0 or 35.0
    local shortcutRadius = isDriving and 9.0 or 4.8
    local shortcutSq = shortcutRadius * shortcutRadius
    local maxAnchorSq = 22.0 * 22.0

    local bestIdx = firstIdx
    local bestT = 0.0
    local bestDistSq = math.huge
    local bestScoreSq = math.huge
    local bestAbsDz = math.huge

    local shortcutIdx = nil
    local shortcutT = 0.0
    local shortcutPt = nil

    local cumArc = 0.0
    local searchLimit = #pts - 1

    for i = firstIdx, searchLimit do
        local a, b = pts[i], pts[i + 1]
        local vx, vy = b.x - a.x, b.y - a.y
        local lenSq = vx * vx + vy * vy
        local t = 0.0
        if lenSq > 1e-4 then
            t = ((playerPos.x - a.x) * vx + (playerPos.y - a.y) * vy) / lenSq
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        end
        local px = a.x + vx * t
        local py = a.y + vy * t
        local pz = a.z + (b.z - a.z) * t
        local dx = playerPos.x - px
        local dy = playerPos.y - py
        local dz = playerPos.z - pz
        local dSq = dx * dx + dy * dy
        local scoreSq = dSq + dz * dz * 9.0

        if scoreSq < bestScoreSq then
            bestScoreSq = scoreSq
            bestDistSq = dSq
            bestAbsDz = math.abs(dz)
            bestIdx = i
            bestT = t
        end

        -- Skip out-and-back spur if a later segment loops back beside V.
        local detourExcess = isDriving and 8.0 or 4.5
        if (allowShortcut ~= false) and cumArc <= maxSearchArc and i >= (firstIdx + 1) and dSq <= shortcutSq and cumArc > (math.sqrt(dSq) + detourExcess) and math.abs(pz - playerPos.z) < 1.8 then
            local pFrom = { x = playerPos.x, y = playerPos.y, z = playerPos.z + 1.0 }
            local pTo = { x = px, y = py, z = pz + 1.0 }
            if World.hasClearLOS(pFrom, pTo, queries) then
                shortcutIdx = i
                shortcutT = t
                shortcutPt = { x = px, y = py, z = pz }
            end
        end

        cumArc = cumArc + dist3D(a, b)
        if cumArc > maxSearchArc and bestDistSq <= maxAnchorSq and bestAbsDz <= 2.2 then break end
    end

    local useIdx, useT, startPt
    if shortcutIdx then
        useIdx = shortcutIdx
        useT = shortcutT
        startPt = shortcutPt
    elseif bestDistSq <= maxAnchorSq then
        useIdx = bestIdx
        useT = bestT
        local a, b = pts[useIdx], pts[useIdx + 1]
        startPt = {
            x = a.x + (b.x - a.x) * useT,
            y = a.y + (b.y - a.y) * useT,
            z = a.z + (b.z - a.z) * useT,
        }
    else
        return pts
    end

    local out = { startPt }
    for i = useIdx + 1, #pts do
        if dist3D(out[#out], pts[i]) > 0.35 then
            out[#out + 1] = pts[i]
        end
    end

    -- Trim near-player entry stubs: backward fold-backs, sharp sideways lane-entry hooks,
    -- and driving diagonal car-to-lane connectors when forward2D already aligns with out[2]->out[3].
    if #out >= 3 then
        local ax, ay = out[2].x - out[1].x, out[2].y - out[1].y
        local la = math.sqrt(ax * ax + ay * ay)
        local bx, by = out[3].x - out[2].x, out[3].y - out[2].y
        local lb = math.sqrt(bx * bx + by * by)
        if la > 1e-3 and lb > 1e-3 then
            local s1x, s1y = ax / la, ay / la
            local s2x, s2y = bx / lb, by / lb
            local bendDot = s1x * s2x + s1y * s2y
            local fx, fy = 0.0, 0.0
            local hasFwd = false
            if forward2D then
                local rawFx, rawFy = forward2D.x or 0.0, forward2D.y or 0.0
                local fLen = math.sqrt(rawFx * rawFx + rawFy * rawFy)
                if fLen > 1e-4 then
                    fx, fy = rawFx / fLen, rawFy / fLen
                    hasFwd = true
                end
            end

            local maxStubLen = isDriving and 8.5 or 4.0
            local trimmed = false
            if la <= maxStubLen then
                local isBackward = (bendDot < -0.25)
                local isSidewaysHook = (not isBackward) and hasFwd and bendDot < 0.45
                    and (fx * s2x + fy * s2y) > 0.60 and (fx * s1x + fy * s1y) < 0.35
                if isBackward or isSidewaysHook then
                    local proj, sep = projectPointToSeg(out[1], out[2], out[3])
                    local maxSep = isDriving and 7.5 or 3.5
                    if sep <= maxSep and math.abs(out[1].z - proj.z) < 1.5 then
                        local losOk = true
                        if sep > 1.5 then
                            local pFrom = { x = out[1].x, y = out[1].y, z = out[1].z + 1.0 }
                            local pTo = { x = proj.x, y = proj.y, z = proj.z + 1.0 }
                            losOk = World.hasClearLOS(pFrom, pTo, queries)
                        end
                        if losOk then
                            if dist2D(proj, out[2]) > 0.25 and dist2D(proj, out[3]) > 0.5 then
                                out[1] = proj
                                table.remove(out, 2)
                            else
                                table.remove(out, 1)
                            end
                            trimmed = true
                        end
                    end
                end
            end

            -- Straighten driving diagonal car-to-lane connectors (7..63 deg, <= 35m) onto the backward
            -- extension of out[2]->out[3] when the vehicle is already facing straight down out[2]->out[3].
            if (not trimmed) and isDriving and hasFwd and la > 2.0 and la <= 35.0 and lb >= 6.0
                and bendDot >= 0.45 and bendDot <= 0.992 then
                local fwdDot2 = fx * s2x + fy * s2y
                local fwdDot1 = fx * s1x + fy * s1y
                if fwdDot2 >= 0.94 and fwdDot2 > (fwdDot1 + 0.004) then
                    local dx12, dy12 = out[1].x - out[2].x, out[1].y - out[2].y
                    local projT = dx12 * s2x + dy12 * s2y
                    if projT < -1.0 then
                        local extX = out[2].x + s2x * projT
                        local extY = out[2].y + s2y * projT
                        local sepX, sepY = out[1].x - extX, out[1].y - extY
                        local sep = math.sqrt(sepX * sepX + sepY * sepY)
                        if sep >= 0.75 and sep <= 7.5 then
                            local extZ = out[2].z + ((out[3].z - out[2].z) / lb) * projT
                            if math.abs(extZ - out[1].z) <= 1.2 then
                                local p1 = { x = out[1].x, y = out[1].y, z = out[1].z + 1.0 }
                                local pE = { x = extX, y = extY, z = extZ + 1.0 }
                                local p2 = { x = out[2].x, y = out[2].y, z = out[2].z + 1.0 }
                                if World.hasClearLOS(p1, pE, queries) and World.hasClearLOS(pE, p2, queries) then
                                    local snappedZ, didHit = World.snapGroundPoint(extX, extY, extZ, out[1].z, 1.05, 1.35, queries, 2.5)
                                    if didHit and math.abs(snappedZ - out[1].z) <= 0.85 then
                                        out[1] = { x = extX, y = extY, z = snappedZ }
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return out
end

local function simplifyPolyline(pts, minStep)
    if #pts <= 2 then return pts end
    local out = { pts[1] }
    for i = 2, #pts - 1 do
        local prev = out[#out]
        local curr = pts[i]
        local nextPt = pts[i + 1]
        local dPrev = dist3D(prev, curr)
        if dPrev >= minStep then
            local ax, ay = curr.x - prev.x, curr.y - prev.y
            local bx, by = nextPt.x - curr.x, nextPt.y - curr.y
            local la = math.sqrt(ax * ax + ay * ay)
            local lb = math.sqrt(bx * bx + by * by)
            local dz = math.abs(curr.z - prev.z)
            if la > 1e-3 and lb > 1e-3 then
                local cosAng = (ax * bx + ay * by) / (la * lb)
                if cosAng < 0.996 or dPrev > 8.0 or dz > 0.6 then
                    out[#out + 1] = curr
                end
            else
                out[#out + 1] = curr
            end
        end
    end
    out[#out + 1] = pts[#pts]
    return out
end

local function perpDist3D(p, a, b)
    local vx, vy, vz = b.x - a.x, b.y - a.y, b.z - a.z
    local lenSq = vx * vx + vy * vy + vz * vz
    local t = 0.0
    if lenSq > 1e-6 then
        t = ((p.x - a.x) * vx + (p.y - a.y) * vy + (p.z - a.z) * vz) / lenSq
        if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
    end
    local dx = p.x - (a.x + vx * t)
    local dy = p.y - (a.y + vy * t)
    -- Weight Z by 5.5 so Douglas-Peucker preserves hill crests, ramps, and stairs.
    local dz = (p.z - (a.z + vz * t)) * 5.5
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function dpSimplifyRange(pts, lo, hi, eps, keep)
    if hi <= lo + 1 then return end
    local maxD = -1.0
    local maxIdx = -1
    local a, b = pts[lo], pts[hi]
    for i = lo + 1, hi - 1 do
        local d = perpDist3D(pts[i], a, b)
        if d > maxD then
            maxD = d
            maxIdx = i
        end
    end
    if maxD > eps and maxIdx > lo then
        keep[maxIdx] = true
        dpSimplifyRange(pts, lo, maxIdx, eps, keep)
        dpSimplifyRange(pts, maxIdx, hi, eps, keep)
    end
end

local function dpSimplify(pts, eps)
    if #pts <= 2 then return pts end
    local keep = { [1] = true, [#pts] = true }
    dpSimplifyRange(pts, 1, #pts, eps, keep)
    local out = {}
    for i = 1, #pts do
        if keep[i] then
            out[#out + 1] = pts[i]
        end
    end
    return out
end

-- Subdivides long sparse driving chords (>= 18m) with a chord-weighted cubic Hermite curve
-- only when both neighboring chords (>= 16m) bend in the same direction (5..38 deg) with
-- consistent circular curvature, keeping straight approaches, lane-merge stubs, and sharp corners straight.
local function subdivideSparseCurves(pts)
    local n = #pts
    if n < 3 then return pts end

    local function segDir2D(a, b)
        local dx, dy = b.x - a.x, b.y - a.y
        local len = math.sqrt(dx * dx + dy * dy)
        if len < 1e-4 then return nil, nil, 0.0 end
        return dx / len, dy / len, len
    end

    local function signedBendDeg(ax, ay, bx, by)
        local dot = ax * bx + ay * by
        if dot < -1.0 then dot = -1.0 elseif dot > 1.0 then dot = 1.0 end
        local cross = ax * by - ay * bx
        return math.deg(math.atan2(cross, dot))
    end

    local out = { pts[1] }
    for i = 1, n - 1 do
        local pA, pB = pts[i], pts[i + 1]
        local ux, uy, L = segDir2D(pA, pB)

        if ux and L >= 18.0 and i > 1 and (i + 1) < n then
            local px, py, lPrev = segDir2D(pts[i - 1], pA)
            local nx, ny, lNext = segDir2D(pB, pts[i + 2])
            if px and nx and lPrev >= 16.0 and lNext >= 16.0 then
                local angA = signedBendDeg(px, py, ux, uy)
                local angB = signedBendDeg(ux, uy, nx, ny)
                local absA, absB = math.abs(angA), math.abs(angB)
                local minAng = absA < absB and absA or absB
                local maxAng = absA > absB and absA or absB
                local kA = (2.0 * absA) / (lPrev + L)
                local kB = (2.0 * absB) / (L + lNext)
                local minK = kA < kB and kA or kB
                local maxK = kA > kB and kA or kB
                if minAng >= 5.0 and maxAng <= 38.0 and (angA * angB > 0.0)
                    and (maxAng / minAng) <= 2.2 and (maxK / minK) <= 2.0 then
                    -- Clamp neighbor tangent weight <= 0.50 so shorter adjacent chords never over-twist a straightaway.
                    local tAx, tAy = ux, uy
                    local wPrev = math.min(0.50, L / (lPrev + L))
                    local wCurrA = 1.0 - wPrev
                    local txA = px * wPrev + ux * wCurrA
                    local tyA = py * wPrev + uy * wCurrA
                    local tlA = math.sqrt(txA * txA + tyA * tyA)
                    if tlA > 1e-4 then tAx, tAy = txA / tlA, tyA / tlA end

                    local tBx, tBy = ux, uy
                    local wNext = math.min(0.50, L / (lNext + L))
                    local wCurrB = 1.0 - wNext
                    local txB = nx * wNext + ux * wCurrB
                    local tyB = ny * wNext + uy * wCurrB
                    local tlB = math.sqrt(txB * txB + tyB * tyB)
                    if tlB > 1e-4 then tBx, tBy = txB / tlB, tyB / tlB end

                    local steps = math.max(3, math.min(16, math.floor(L / 6.0 + 0.5)))
                    local maxLat = math.min(L * 0.08, 3.0)
                    local normX, normY = -uy, ux
                    for s = 1, steps - 1 do
                        local t = s / steps
                        local t2 = t * t
                        local t3 = t2 * t
                        local h00 = 2.0 * t3 - 3.0 * t2 + 1.0
                        local h10 = t3 - 2.0 * t2 + t
                        local h01 = -2.0 * t3 + 3.0 * t2
                        local h11 = t3 - t2
                        local hx = h00 * pA.x + h10 * (tAx * L) + h01 * pB.x + h11 * (tBx * L)
                        local hy = h00 * pA.y + h10 * (tAy * L) + h01 * pB.y + h11 * (tBy * L)
                        local cx = pA.x + (pB.x - pA.x) * t
                        local cy = pA.y + (pB.y - pA.y) * t
                        local lat = (hx - cx) * normX + (hy - cy) * normY
                        if math.abs(lat) > maxLat then
                            local scale = maxLat / math.abs(lat)
                            hx = cx + (hx - cx) * scale
                            hy = cy + (hy - cy) * scale
                        end
                        out[#out + 1] = {
                            x = hx,
                            y = hy,
                            z = pA.z + (pB.z - pA.z) * t,
                        }
                    end
                end
            end
        end

        out[#out + 1] = pB
    end
    return out
end

-- Removes 180-deg GPS backtrack spikes while keeping real hairpins/stairs (guarded by Static LOS).
local function pruneBacktrackSpurs(pts, isDriving, queries)
    if #pts < 3 then return pts end
    local maxSep = isDriving and 3.5 or 2.5
    local maxDz = 1.2
    local curr = pts

    for _ = 1, 12 do
        if #curr < 3 then break end
        local changed = false
        local i = 2
        while i <= #curr - 1 do
            local a, b, c = curr[i - 1], curr[i], curr[i + 1]
            local ax, ay = b.x - a.x, b.y - a.y
            local bx, by = c.x - b.x, c.y - b.y
            local la = math.sqrt(ax * ax + ay * ay)
            local lb = math.sqrt(bx * bx + by * by)

            local pruned = false
            if la > 0.25 and lb > 0.25 then
                local dot = (ax * bx + ay * by) / (la * lb)
                if dot < -0.85 then
                    local projA, sepA = projectPointToSeg(a, b, c)
                    local projC, sepC = projectPointToSeg(c, a, b)

                    if sepA <= maxSep and math.abs(a.z - projA.z) <= maxDz and sepA <= sepC then
                        local pFrom = { x = a.x, y = a.y, z = a.z + 1.0 }
                        local pTo = { x = projA.x, y = projA.y, z = projA.z + 1.0 }
                        if World.hasClearLOS(pFrom, pTo, queries) then
                            if dist2D(a, projA) < 0.8 then
                                table.remove(curr, i)
                            else
                                curr[i] = projA
                            end
                            pruned = true
                        end
                    elseif sepC <= maxSep and math.abs(c.z - projC.z) <= maxDz then
                        local pFrom = { x = c.x, y = c.y, z = c.z + 1.0 }
                        local pTo = { x = projC.x, y = projC.y, z = projC.z + 1.0 }
                        if World.hasClearLOS(pFrom, pTo, queries) then
                            if dist2D(c, projC) < 0.8 then
                                table.remove(curr, i)
                            else
                                curr[i] = projC
                            end
                            pruned = true
                        end
                    end
                end
            end

            if pruned then
                changed = true
                -- Merge near-zero residual vertices so the next pass sees the root fold.
                if i <= #curr and i > 1 and dist3D(curr[i - 1], curr[i]) < 0.5 then
                    table.remove(curr, i)
                end
                if i < #curr and dist3D(curr[i], curr[i + 1]) < 0.5 then
                    table.remove(curr, i + 1)
                end
                i = math.max(2, i - 1)
            else
                i = i + 1
            end
        end
        if not changed then break end
    end

    return curr
end

-- Collapses narrow multi-vertex detour loops when an earlier vertex projects onto a later segment
-- on the same level with clear Static LOS.
local function pruneDetourLoops(pts, isDriving, queries)
    if #pts < 4 then return pts end
    local maxClose = isDriving and 3.5 or 2.4
    local maxDz = 1.0
    local maxArcWindow = isDriving and 45.0 or 26.0
    local curr = pts

    for _ = 1, 6 do
        if #curr < 4 then break end
        local changed = false
        local i = 1
        while i <= #curr - 3 do
            local a = curr[i]
            local arc = dist3D(a, curr[i + 1])
            local collapsed = false

            for j = i + 2, #curr - 1 do
                local u, v = curr[j], curr[j + 1]
                local segLen = dist3D(u, v)
                local proj, sep, t = projectPointToSeg(a, u, v)
                local arcToProj = arc + segLen * t

                if sep <= maxClose
                    and math.abs(a.z - proj.z) <= maxDz
                    and arcToProj > (sep * 2.5 + 3.0) then
                    local pFrom = { x = a.x, y = a.y, z = a.z + 1.0 }
                    local pTo = { x = proj.x, y = proj.y, z = proj.z + 1.0 }
                    if World.hasClearLOS(pFrom, pTo, queries) then
                        local nextPts = {}
                        for k = 1, i do nextPts[#nextPts + 1] = curr[k] end
                        if dist3D(a, proj) > 0.35 and dist3D(proj, v) > 0.35 then
                            nextPts[#nextPts + 1] = proj
                        end
                        for k = j + 1, #curr do nextPts[#nextPts + 1] = curr[k] end
                        curr = nextPts
                        collapsed = true
                        changed = true
                        break
                    end
                end

                arc = arc + segLen
                if arc > maxArcWindow then break end
            end

            if not collapsed then
                i = i + 1
            end
        end
        if not changed then break end
    end

    return curr
end

-- Reusable ping-pong Structure-of-Arrays scratch buffers for spline building (avoids ~1.5 MB GC per rebuild).
local spAx, spAy, spAz = {}, {}, {}
local spBx, spBy, spBz = {}, {}, {}
local smoothZBuf = {}

-- Clips polyline to maxDist into SoA buffers; returns (nOut, totalLength, wasClipped).
local function clipPolylineSoA(pts, maxDist, ox, oy, oz)
    local total = 0.0
    for i = 1, #pts - 1 do
        total = total + dist3D(pts[i], pts[i + 1])
    end

    ox[1], oy[1], oz[1] = pts[1].x, pts[1].y, pts[1].z
    local nOut = 1
    local acc = 0.0
    local wasClipped = false
    for i = 1, #pts - 1 do
        local a, b = pts[i], pts[i + 1]
        local seg = dist3D(a, b)
        if seg > 1e-4 then
            if acc + seg >= maxDist then
                local t = (maxDist - acc) / seg
                nOut = nOut + 1
                ox[nOut] = a.x + (b.x - a.x) * t
                oy[nOut] = a.y + (b.y - a.y) * t
                oz[nOut] = a.z + (b.z - a.z) * t
                wasClipped = true
                break
            else
                acc = acc + seg
                nOut = nOut + 1
                ox[nOut], oy[nOut], oz[nOut] = b.x, b.y, b.z
            end
        end
    end
    return nOut, total, wasClipped
end

local function resampleUniformSoA(ix, iy, iz, nIn, step, ox, oy, oz)
    if nIn < 2 then
        if nIn == 1 then
            ox[1], oy[1], oz[1] = ix[1], iy[1], iz[1]
        end
        return nIn
    end
    ox[1], oy[1], oz[1] = ix[1], iy[1], iz[1]
    local nOut = 1
    local carry = 0.0

    for i = 1, nIn - 1 do
        local ax, ay, az = ix[i], iy[i], iz[i]
        local dx, dy, dz = ix[i + 1] - ax, iy[i + 1] - ay, iz[i + 1] - az
        local seg = math.sqrt(dx * dx + dy * dy + dz * dz)
        if seg > 1e-4 then
            local pos = step - carry
            while pos <= seg do
                local t = pos / seg
                nOut = nOut + 1
                ox[nOut] = ax + dx * t
                oy[nOut] = ay + dy * t
                oz[nOut] = az + dz * t
                pos = pos + step
            end
            carry = seg - (pos - step)
        end
    end

    local lx, ly, lz = ix[nIn], iy[nIn], iz[nIn]
    local edx, edy, edz = lx - ox[nOut], ly - oy[nOut], lz - oz[nOut]
    if math.sqrt(edx * edx + edy * edy + edz * edz) > step * 0.25 then
        nOut = nOut + 1
    end
    ox[nOut], oy[nOut], oz[nOut] = lx, ly, lz
    return nOut
end

-- Chaikin corner-cutting (quadratic B-spline) ping-ponged across flat SoA buffers.
local function chaikinSmoothSoA(ix, iy, iz, nIn, passes, ox, oy, oz)
    local cx, cy, cz, cn = ix, iy, iz, nIn
    local nx, ny, nz = ox, oy, oz
    for _ = 1, passes do
        if cn < 3 then break end
        nx[1], ny[1], nz[1] = cx[1], cy[1], cz[1]
        local nOut = 1
        for i = 1, cn - 1 do
            local ax, ay, az = cx[i], cy[i], cz[i]
            local bx, by, bz = cx[i + 1], cy[i + 1], cz[i + 1]
            if i > 1 then
                nOut = nOut + 1
                nx[nOut] = ax * 0.75 + bx * 0.25
                ny[nOut] = ay * 0.75 + by * 0.25
                nz[nOut] = az * 0.75 + bz * 0.25
            end
            if i < cn - 1 then
                nOut = nOut + 1
                nx[nOut] = ax * 0.25 + bx * 0.75
                ny[nOut] = ay * 0.25 + by * 0.75
                nz[nOut] = az * 0.25 + bz * 0.75
            end
        end
        nOut = nOut + 1
        nx[nOut], ny[nOut], nz[nOut] = cx[cn], cy[cn], cz[cn]
        cx, cy, cz, nx, ny, nz = nx, ny, nz, cx, cy, cz
        cn = nOut
    end
    return cx, cy, cz, cn, nx, ny, nz
end

-- Interpolate interior seam misses, open stair risers, or wall-blocked clips between snapped
-- neighbors (up to 8 samples walking when the endpoint slope is walkable; 2 samples driving so
-- driving blocked-wall truncation at >= 3 samples remains intact).
local function bridgeSeamGaps(samples, lo, hi, isDriving)
    local n = #samples
    if n < 3 then return false end
    local maxGap = isDriving and 2 or 8
    local i = math.max(2, lo or 2)
    local iMax = math.min(n - 1, hi or (n - 1))
    local bridged = false
    while i <= iMax do
        if (not samples[i].rawSnappedZ) and samples[i - 1].rawSnappedZ then
            local j = i
            while j <= n - 1 and (not samples[j].rawSnappedZ) and (j - i) < maxGap do
                j = j + 1
            end
            if samples[j].rawSnappedZ then
                local gapLen = j - i
                local a, b = samples[i - 1], samples[j]
                local z0 = a.z
                local z1 = b.z
                local slopeOk = (gapLen <= 2)
                if not slopeOk then
                    local dx, dy = b.x - a.x, b.y - a.y
                    local hDist = math.sqrt(dx * dx + dy * dy)
                    slopeOk = (math.abs(z1 - z0) / math.max(0.5, hDist)) <= 0.90
                end
                if slopeOk then
                    local span = j - (i - 1)
                    for k = i, j - 1 do
                        local zInterp = z0 + (z1 - z0) * ((k - (i - 1)) / span)
                        samples[k].z = zInterp
                        samples[k].rawSnappedZ = zInterp
                        samples[k].unsnapped = false
                        samples[k].snapFailS = nil
                    end
                    bridged = true
                end
            end
            i = j + 1
        else
            i = i + 1
        end
    end
    return bridged
end

-- Removes 1-sample upward prop spikes and 1..2 sample downward deck-seam dips, then applies
-- non-sinking Z smoothing (4 passes / 3.5cm tol driving, 2 passes / 2cm tol walking) so small
-- speedbumps and metal plates drape smoothly without sinking below convex hill crests.
local function smoothSampleZRange(samples, lo, hi, isDriving)
    local n = #samples
    if n < 3 then return end
    lo = math.max(1, lo)
    hi = math.min(n, hi)
    if hi - lo < 2 then return end

    local iLo = math.max(2, lo)
    local iHi = math.min(n - 1, hi)
    for i = iLo, iHi do
        local s = samples[i]
        if s.rawSnappedZ and samples[i - 1].rawSnappedZ and samples[i + 1].rawSnappedZ then
            local zL = samples[i - 1].z
            local zR = samples[i + 1].z
            if math.abs(zR - zL) < 0.65 then
                local isSpike = s.z > math.max(zL, zR) + 0.18
                local isDip = s.z < math.min(zL, zR) - 0.18
                if isSpike or isDip then
                    local mid = (zL + zR) * 0.5
                    s.z = mid
                    s.rawSnappedZ = mid
                end
            end
        end
    end

    -- Catch 2-sample downward dips across wider bridge expansion joints or storm grates.
    local iHi2 = math.min(n - 2, hi - 1)
    for i = iLo, iHi2 do
        local s1, s2 = samples[i], samples[i + 1]
        if s1.rawSnappedZ and s2.rawSnappedZ and samples[i - 1].rawSnappedZ and samples[i + 2].rawSnappedZ then
            local zL = samples[i - 1].z
            local zR = samples[i + 2].z
            local minN = math.min(zL, zR)
            if math.abs(zR - zL) < 0.95 and s1.z < minN - 0.22 and s2.z < minN - 0.22 then
                local z1 = zL + (zR - zL) * (1.0 / 3.0)
                local z2 = zL + (zR - zL) * (2.0 / 3.0)
                s1.z, s1.rawSnappedZ = z1, z1
                s2.z, s2.rawSnappedZ = z2, z2
            end
        end
    end

    local passes = isDriving and 4 or 2
    local sinkTol = isDriving and 0.035 or 0.02
    local buf = smoothZBuf
    -- Reset snapped samples in the active window to rawSnappedZ so incremental refreshUnsnapped
    -- upgrades smooth cleanly without keeping old Terrain-boundary bends or double-smoothing.
    for i = iLo, iHi do
        local s = samples[i]
        if not s.unsnapped and s.rawSnappedZ then
            s.z = s.rawSnappedZ
        end
    end
    for _ = 1, passes do
        for i = iLo, iHi do
            local s = samples[i]
            if s.rawSnappedZ and (not samples[i - 1].rawSnappedZ or not samples[i + 1].rawSnappedZ) then
                -- Do not blend a snapped road edge with an unsnapped rawZ neighbor (e.g. tunnel/bridge chord).
                buf[i] = s.z
            else
                buf[i] = samples[i - 1].z * 0.25 + s.z * 0.50 + samples[i + 1].z * 0.25
            end
        end
        for i = iLo, iHi do
            local s = samples[i]
            local nz = buf[i]
            if not s.unsnapped and s.rawSnappedZ then
                if nz < s.rawSnappedZ - sinkTol then
                    nz = s.rawSnappedZ - sinkTol
                end
            end
            s.z = nz
        end
    end
end

-- Carries the snapped road offset (z - rawZ) smoothly onto trailing unsnapped samples
-- so the far beam does not drop off a vertical cliff at the streaming or snap horizon.
local function projectUnsnappedTail(samples, searchFrom)
    local n = #samples
    if n < 2 then return end
    local lo = math.max(1, searchFrom or 1)
    local frontier = nil
    for i = n, lo, -1 do
        if samples[i].rawSnappedZ then
            frontier = i
            break
        end
    end
    if (not frontier) or frontier >= n then return end
    local f = samples[frontier]
    local dz = (f.z or f.rawSnappedZ) - (f.rawZ or f.z)
    local fArc = f.arc or 0.0
    local taperSpan = 140.0
    for i = frontier + 1, n do
        local s = samples[i]
        if s.rawSnappedZ then break end
        local dArc = (s.arc or 0.0) - fArc
        local w = 1.0 - (dArc / taperSpan)
        if w < 0.0 then w = 0.0 elseif w > 1.0 then w = 1.0 end
        s.z = (s.rawZ or s.z) + dz * w
    end
end

-- Trims a driving route's final hop if it cuts through a solid wall/building (>= 3 blocked samples
-- within the last 55m), and keeps trailing blocked/floating destination samples flat at ground Z
-- instead of lifting into the air toward an elevated quest marker.
local function trimBlockedDestTail(samples, isDriving, reachedDest)
    if not reachedDest then return false end
    local n = #samples
    if n < 2 then return false end
    local endArc = samples[n].arc or 0.0
    local trimmed = false

    if isDriving then
        local scanStartArc = endArc - 55.0
        local blockedRun = 0
        local runStart = nil
        for i = 1, n do
            local s = samples[i]
            if (s.arc or 0.0) >= scanStartArc then
                local isBlocked = (not s.rawSnappedZ) and (not s.unsnapped)
                if isBlocked then
                    if blockedRun == 0 then runStart = i end
                    blockedRun = blockedRun + 1
                    if blockedRun >= 3 then
                        local cutIdx = runStart - 1
                        while cutIdx >= 1 and (not samples[cutIdx].rawSnappedZ) do
                            cutIdx = cutIdx - 1
                        end
                        for k = cutIdx + 1, n do
                            samples[k] = nil
                        end
                        n = cutIdx
                        trimmed = true
                        break
                    end
                else
                    blockedRun = 0
                    runStart = nil
                end
            end
        end
    end

    if n < 2 then return trimmed end

    local lastSnappedIdx = nil
    for i = n, 1, -1 do
        if samples[i].rawSnappedZ then
            lastSnappedIdx = i
            break
        end
    end
    if lastSnappedIdx and lastSnappedIdx < n then
        local groundZ = samples[lastSnappedIdx].z
        for i = lastSnappedIdx + 1, n do
            local s = samples[i]
            if (not s.unsnapped) and (not s.rawSnappedZ) then
                s.z = groundZ
            elseif s.unsnapped and (s.z - groundZ) > 0.65 then
                s.z = groundZ
            end
        end
    end
    return trimmed
end

-- Returns (samples, totalRouteDist, reachedDest); reachedDest reflects raw clipping, not Chaikin shortening.
-- Resolves sample Z while swimming: surface swimming snaps to dry shore/docks above water level
-- while holding open-water nodes at swim height; diving follows 3D path Z clamped above seabed.
local function resolveSwimSampleZ(qx, qy, qz, swimBaseZ, prevSnappedZ, queries, swimMode)
    local waterZ = swimBaseZ
    if swimMode == "diving" or qz < (swimBaseZ - 1.5) then
        waterZ = qz
    end
    local probeRef = math.max(waterZ, qz)
    local hz, didHit = World.snapGroundPoint(qx, qy, probeRef, prevSnappedZ, 1.40, 1.40, queries, 2.5)
    if didHit then
        if swimMode ~= "diving" and hz >= (swimBaseZ - 0.80) then
            return hz, true
        end
        if hz > (waterZ - 0.25) and hz <= (waterZ + 0.35) then
            return hz + 0.25, false
        end
    end
    return waterZ, false
end

local function scanCachedGroundRange(prevSamples, rLo, rHi, qx, qy, qz, prevSnappedZ, maxRise, maxDrop, maxLatSq, maxSegDz)
    local bestD2 = maxLatSq + 1.0
    local bestZ = nil
    local bestRawD2 = 6.25 -- 2.5m^2 cursor-tracking leash
    local bestRawJ = nil
    for j = rLo, rHi do
        local a = prevSamples[j]
        local b = prevSamples[j + 1]
        local vx = b.x - a.x
        local vy = b.y - a.y
        local l2 = vx * vx + vy * vy
        local t = 0.0
        if l2 > 1e-6 then
            t = ((qx - a.x) * vx + (qy - a.y) * vy) / l2
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        end
        local dx = qx - (a.x + vx * t)
        local dy = qy - (a.y + vy * t)
        local d2 = dx * dx + dy * dy
        if d2 < bestRawD2 then
            bestRawD2 = d2
            bestRawJ = j
        end
        if d2 <= maxLatSq and d2 < bestD2 then
            local za = a.rawSnappedZ
            local zb = b.rawSnappedZ
            if za and zb and (not a.terrainFallback) and (not b.terrainFallback)
                and math.abs(zb - za) <= maxSegDz then
                local oldRawZ = (a.rawZ and b.rawZ) and (a.rawZ + (b.rawZ - a.rawZ) * t) or nil
                if (not oldRawZ) or math.abs(qz - oldRawZ) <= 1.5 then
                    local candZ = za + (zb - za) * t
                    if (not prevSnappedZ) or (candZ <= (prevSnappedZ + maxRise) and candZ >= (prevSnappedZ - maxDrop)) then
                        bestD2 = d2
                        bestZ = candZ
                    end
                end
            end
        end
    end
    return bestZ, bestRawJ
end

-- Reuses clean Static ground-snap Z from an overlapping previous route via monotonic segment
-- projection (handles longitudinal phase shift from uniform resampling without re-raycasting).
-- Never reuses unsnapped, blocked (rawSnappedZ == nil), or terrainFallback samples, and rejects
-- vertical deck swaps (rawZ delta > 1.5m), steep steps/curbs, or anchor discontinuities.
local function findCachedGroundZ(prevSamples, prevN, cursor, locked, allowFullScan, qx, qy, qz, prevSnappedZ, maxRise, maxDrop, isDriving)
    local maxLatSq = isDriving and (0.30 * 0.30) or (0.18 * 0.18)
    local maxSegDz = isDriving and 0.45 or 0.15
    local lo, hi
    if locked then
        lo = cursor - 2
        if lo < 1 then lo = 1 end
        hi = cursor + 18
        if hi > prevN - 1 then hi = prevN - 1 end
    else
        lo = cursor - 24
        if lo < 1 then lo = 1 end
        hi = cursor + 48
        if hi > prevN - 1 then hi = prevN - 1 end
    end

    local hitZ, rawJ = scanCachedGroundRange(prevSamples, lo, hi, qx, qy, qz, prevSnappedZ, maxRise, maxDrop, maxLatSq, maxSegDz)
    if allowFullScan and (not rawJ) and (lo > 1 or hi < prevN - 1) then
        hitZ, rawJ = scanCachedGroundRange(prevSamples, 1, prevN - 1, qx, qy, qz, prevSnappedZ, maxRise, maxDrop, maxLatSq, maxSegDz)
    end
    if rawJ then
        return hitZ, rawJ, true
    end
    return hitZ, cursor, locked
end

local function buildSpline(pts, ctrlStep, sampleStep, maxDist, isDriving, queries, playerPos, snapMode, swimMode, prevSamples, prevStartIdx)
    if #pts < 2 then return {}, 0.0, true end

    local isFlight = (snapMode == "flight")
    local isSwim = (snapMode == "swim")
    local nClip, totalRouteDist, wasClipped = clipPolylineSoA(pts, maxDist + ctrlStep * 2.0, spAx, spAy, spAz)
    if nClip < 2 then return {}, totalRouteDist, true end

    -- Balance segment lengths before Chaikin so turn arcs have consistent radius.
    local nBal = resampleUniformSoA(spAx, spAy, spAz, nClip, ctrlStep, spBx, spBy, spBz)
    local cx, cy, cz, nCurv, dx, dy, dz = chaikinSmoothSoA(spBx, spBy, spBz, nBal, 3, spAx, spAy, spAz)
    local nDense = resampleUniformSoA(cx, cy, cz, nCurv, sampleStep, dx, dy, dz)

    local maxRise = isDriving and 1.05 or 0.75
    local maxDrop = isDriving and 1.35 or 1.05
    local maxDrift = isDriving and 5.5 or 1.8
    local initialSnapMax = isDriving and 165.0 or 80.0
    local strideStart = isDriving and 45.0 or 20.0
    local strideMaxDz = isDriving and 0.35 or 0.12
    local strideSlopeTol = isDriving and 0.16 or 0.08
    local strideRawTol = isDriving and 0.15 or 0.08
    local swimBaseZ = (playerPos and playerPos.z or (nDense >= 1 and dz[1] or 0.0)) - 0.20
    local samples = {}
    local cumS = 0.0
    local prevSnappedZ = nil
    local missRun = 0
    local unstreamedRun = 0
    local hadSnapped = false
    local snapStopped = false
    local deferredIdx = nil
    local prevN = ((not isFlight) and (not isSwim) and prevSamples) and #prevSamples or 0
    local canReuse = prevN >= 2
    local reuseCursor = canReuse and math.max(1, math.min(prevN - 1, (prevStartIdx or 1) - 6)) or 1
    local reuseLocked = false
    if (not isFlight) and (not isSwim) and playerPos and nDense >= 1 then
        local pdx, pdy = dx[1] - playerPos.x, dy[1] - playerPos.y
        if (pdx * pdx + pdy * pdy) <= 4.5 * 4.5 and math.abs(dz[1] - playerPos.z) <= 2.5 then
            prevSnappedZ = playerPos.z
        end
    end
    local function applyGroundResult(sIdx, sSample, sCumS, snappedZ, didHit, blocked, fromTerrain)
        if didHit then
            hadSnapped = true
            missRun = 0
            unstreamedRun = 0
            -- Do not let a single-sample bridge expansion-joint crack or Terrain seam dip drag the
            -- height chain down; require two agreeing samples before accepting a sudden drop.
            local prevSampleZ = (sIdx > 1 and samples[sIdx - 1]) and samples[sIdx - 1].rawSnappedZ or nil
            local dropGuard = fromTerrain and 0.35 or 0.65
            if (not prevSnappedZ) or (snappedZ >= prevSnappedZ - dropGuard)
                or (prevSampleZ and math.abs(prevSampleZ - snappedZ) <= 0.55) then
                prevSnappedZ = snappedZ
            end
            sSample.z = snappedZ
            sSample.rawSnappedZ = snappedZ
            sSample.unsnapped = false
            if (fromTerrain == true) and (sCumS > 45.0) then
                sSample.terrainFallback = true
                sSample.terrainCheckStage = (isDriving and sCumS > 85.0) and 0 or 1
            end
        else
            missRun = missRun + 1
            if blocked then
                unstreamedRun = 0
            else
                unstreamedRun = unstreamedRun + 1
            end
            -- Stop driving probes only at an unstreamed open-air frontier, not on a loaded wall/kiosk.
            if unstreamedRun >= 4 then
                prevSnappedZ = nil
                if isDriving and hadSnapped then
                    snapStopped = true
                end
            elseif missRun >= 4 and (not isDriving) then
                prevSnappedZ = nil
            end
            local isUnsnapped = not blocked
            sSample.z = sSample.rawZ
            sSample.rawSnappedZ = nil
            sSample.unsnapped = isUnsnapped
            if isUnsnapped then
                sSample.snapFailS = sCumS
            end
        end
    end

    local hitMaxDist = false
    for i = 1, nDense do
        local qx, qy, qz = dx[i], dy[i], dz[i]
        if i > 1 then
            local sx, sy, sz = qx - dx[i - 1], qy - dy[i - 1], qz - dz[i - 1]
            cumS = cumS + math.sqrt(sx * sx + sy * sy + sz * sz)
        end
        if isFlight then
            samples[i] = {
                x = qx,
                y = qy,
                z = qz,
                rawZ = qz,
                rawSnappedZ = qz,
                unsnapped = false,
                arc = cumS,
                s = cumS,
            }
        elseif isSwim then
            local sz, onShore = resolveSwimSampleZ(qx, qy, qz, swimBaseZ, prevSnappedZ, queries, swimMode)
            if onShore then
                prevSnappedZ = sz
            else
                prevSnappedZ = nil
            end
            samples[i] = {
                x = qx,
                y = qy,
                z = sz,
                rawZ = qz,
                rawSnappedZ = sz,
                unsnapped = false,
                arc = cumS,
                s = cumS,
            }
        else
            -- Keep the literal at <= 8 keys so LuaJIT allocates an 8-slot hash bucket (269 B vs 465 B);
            -- attach rare terrain-upgrade / snap-fail metadata only when active.
            local sample = {
                x = qx,
                y = qy,
                z = qz,
                rawZ = qz,
                rawSnappedZ = nil,
                unsnapped = true,
                arc = cumS,
                s = cumS,
            }
            samples[i] = sample

            local didProbe = (cumS <= initialSnapMax) and (not snapStopped)
            if didProbe then
                local reusedZ = nil
                if canReuse then
                    reusedZ, reuseCursor, reuseLocked = findCachedGroundZ(
                        prevSamples, prevN, reuseCursor, reuseLocked, (i == 1 and not reuseLocked),
                        qx, qy, qz, prevSnappedZ, maxRise, maxDrop, isDriving
                    )
                end

                if deferredIdx ~= nil then
                    -- Resolve deferred midpoint (i - 1) together with lookahead endpoint i.
                    local midIdx = deferredIdx
                    deferredIdx = nil
                    local prevA = samples[midIdx - 1]
                    local midS = samples[midIdx]
                    local zA = prevA.rawSnappedZ
                    local snappedZ, didHit, blocked, fromTerrain
                    if reusedZ ~= nil then
                        snappedZ, didHit, blocked, fromTerrain = reusedZ, true, false, false
                    else
                        snappedZ, didHit, blocked, fromTerrain = World.snapGroundPoint(
                            qx, qy, qz, prevSnappedZ, maxRise, maxDrop, queries, maxDrift
                        )
                    end

                    local canInterpMid = didHit and (not fromTerrain) and zA ~= nil
                        and math.abs(snappedZ - zA) <= strideMaxDz
                        and snappedZ >= (zA - 0.65)
                        and math.abs(midS.rawZ - 0.5 * (prevA.rawZ + qz)) <= strideRawTol
                    if canInterpMid and midIdx >= 3 then
                        local zPrev2 = samples[midIdx - 2].rawSnappedZ
                        if zPrev2 ~= nil then
                            local prevStepDz = zA - zPrev2
                            if math.abs((snappedZ - zA) - 2.0 * prevStepDz) > strideSlopeTol then
                                canInterpMid = false
                            end
                        end
                    end

                    if canInterpMid then
                        local midZ = 0.5 * (zA + snappedZ)
                        applyGroundResult(midIdx, midS, midS.arc, midZ, true, false, false)
                        applyGroundResult(i, sample, cumS, snappedZ, true, false, false)
                    else
                        -- Backfill midpoint with a real ground ray, then re-probe endpoint if it missed.
                        local mz, mHit, mBlk, mTerr = World.snapGroundPoint(
                            midS.x, midS.y, midS.rawZ, prevSnappedZ, maxRise, maxDrop, queries, maxDrift
                        )
                        applyGroundResult(midIdx, midS, midS.arc, mz, mHit, mBlk, mTerr)
                        if not snapStopped then
                            if (not didHit) and mHit then
                                snappedZ, didHit, blocked, fromTerrain = World.snapGroundPoint(
                                    qx, qy, qz, prevSnappedZ, maxRise, maxDrop, queries, maxDrift
                                )
                            end
                            applyGroundResult(i, sample, cumS, snappedZ, didHit, blocked, fromTerrain)
                        end
                    end
                elseif reusedZ ~= nil then
                    applyGroundResult(i, sample, cumS, reusedZ, true, false, false)
                else
                    -- Stride-2 uncached samples past strideStart when the prior sample is a clean Static hit.
                    local prevS = i > 1 and samples[i - 1] or nil
                    local canDefer = cumS > strideStart
                        and i < nDense
                        and (cumS + sampleStep * 1.15) <= initialSnapMax
                        and (cumS + sampleStep * 1.15) <= maxDist
                        and missRun == 0 and unstreamedRun == 0
                        and prevS ~= nil and prevS.rawSnappedZ ~= nil and (not prevS.terrainFallback)
                    if canDefer then
                        deferredIdx = i
                    else
                        local snappedZ, didHit, blocked, fromTerrain = World.snapGroundPoint(
                            qx, qy, qz, prevSnappedZ, maxRise, maxDrop, queries, maxDrift
                        )
                        applyGroundResult(i, sample, cumS, snappedZ, didHit, blocked, fromTerrain)
                    end
                end
            elseif deferredIdx ~= nil then
                -- Frontier reached right after deferring: snap the deferred sample normally.
                local midIdx = deferredIdx
                deferredIdx = nil
                local midS = samples[midIdx]
                local mz, mHit, mBlk, mTerr = World.snapGroundPoint(
                    midS.x, midS.y, midS.rawZ, prevSnappedZ, maxRise, maxDrop, queries, maxDrift
                )
                applyGroundResult(midIdx, midS, midS.arc, mz, mHit, mBlk, mTerr)
            end
        end
        if cumS >= maxDist and i < nDense then
            hitMaxDist = true
            break
        end
    end
    if deferredIdx ~= nil then
        local midIdx = deferredIdx
        deferredIdx = nil
        local midS = samples[midIdx]
        local mz, mHit, mBlk, mTerr = World.snapGroundPoint(
            midS.x, midS.y, midS.rawZ, prevSnappedZ, maxRise, maxDrop, queries, maxDrift
        )
        applyGroundResult(midIdx, midS, midS.arc, mz, mHit, mBlk, mTerr)
    end

    local reachedDest = (not wasClipped) and (not hitMaxDist)
    if isSwim then
        smoothSampleZRange(samples, 1, #samples, false)
    elseif not isFlight then
        local n = #samples
        bridgeSeamGaps(samples, 2, n - 1, isDriving)
        smoothSampleZRange(samples, 1, n, isDriving)
        projectUnsnappedTail(samples, 1)
        trimBlockedDestTail(samples, isDriving, reachedDest)
    end

    return samples, totalRouteDist, reachedDest
end

local function tangent2D(samples, idx)
    local a = samples[math.max(1, idx - 1)]
    local b = samples[math.min(#samples, idx + 1)]
    local dx = b.x - a.x
    local dy = b.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-4 then return 0.0, 1.0 end
    return dx / len, dy / len
end

-- Binary-search sample lookup along monotonic s; returns scalar (x, y, z) with zero allocations.
local function sampleCoordsAtS(samples, targetS)
    local n = #samples
    if n == 0 then return nil, nil, nil end
    local first = samples[1]
    if targetS <= first.s or n == 1 then return first.x, first.y, first.z end
    local last = samples[n]
    if targetS >= last.s then return last.x, last.y, last.z end
    local lo, hi = 1, n - 1
    while lo < hi do
        local mid = math.floor((lo + hi + 1) * 0.5)
        if samples[mid].s <= targetS then
            lo = mid
        else
            hi = mid - 1
        end
    end
    local a, b = samples[lo], samples[lo + 1]
    local span = b.s - a.s
    local t = span > 1e-4 and ((targetS - a.s) / span) or 0.0
    if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
    return a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t
end

-- Sliding-window heading scan to extract turn/S-bend/destination maneuvers.
local function extractManeuvers(samples, totalDist, isDriving, profile, rawDest, mappinPos, mappinHint, reachedDest, isRace)
    local maneuvers = {}
    if #samples < 4 then return maneuvers end

    local winDist = isDriving and 9.0 or 2.8
    local mergeDist = isDriving and 18.0 or 5.5
    local minAngle = profile.turnAngleThreshold or (isDriving and 28.0 or 34.0)
    local maxScan = samples[#samples].arc

    -- Signed turn angle over [arc - winDist, arc + winDist]
    local angles = {}
    for i = 1, #samples do
        local s = samples[i].arc
        if s > maxScan then break end
        if s >= (isDriving and 4.0 or 1.5) then
            local bx0, by0 = sampleCoordsAtS(samples, math.max(0.0, s - winDist))
            local pCurr = samples[i]
            local ax0, ay0 = sampleCoordsAtS(samples, math.min(samples[#samples].arc, s + winDist))
            if bx0 and ax0 then
                local ax, ay = pCurr.x - bx0, pCurr.y - by0
                local bx, by = ax0 - pCurr.x, ay0 - pCurr.y
                local la = math.sqrt(ax * ax + ay * ay)
                local lb = math.sqrt(bx * bx + by * by)
                if la > 0.5 and lb > 0.5 then
                    local dot = (ax * bx + ay * by) / (la * lb)
                    if dot > 1.0 then dot = 1.0 elseif dot < -1.0 then dot = -1.0 end
                    local cross = (ax * by - ay * bx) / (la * lb)
                    -- +X East, +Y North, +Z Up => cross > 0 is left, cross < 0 is right.
                    local atan2 = math.atan2 or math.atan
                    local deg = math.deg(atan2(cross, dot))
                    angles[i] = deg
                else
                    angles[i] = 0.0
                end
            else
                angles[i] = 0.0
            end
        else
            angles[i] = 0.0
        end
    end

    local i = 2
    while i < #angles do
        local a = math.abs(angles[i] or 0.0)
        if a >= minAngle then
            local peakIdx = i
            local peakAbs = a
            local j = i + 1
            while j <= #angles and (samples[j].s - samples[peakIdx].s) <= mergeDist do
                local aj = math.abs(angles[j] or 0.0)
                if aj > peakAbs then
                    peakAbs = aj
                    peakIdx = j
                end
                j = j + 1
            end

            -- Curvature-weighted centroid of the peak plateau (>= 90% of peakAbs) stabilizes wide corner apexes.
            local platThresh = peakAbs * 0.90
            local wSum, iSum = 0.0, 0.0
            local pLo = math.max(i, peakIdx - 12)
            local pHi = math.min(j - 1, peakIdx + 12)
            for k = pLo, pHi do
                local ak = math.abs(angles[k] or 0.0)
                if ak >= platThresh then
                    wSum = wSum + ak
                    iSum = iSum + k * ak
                end
            end
            if wSum > 1e-4 then
                peakIdx = math.floor(iSum / wSum + 0.5)
            end

            local signed = angles[peakIdx] or 0.0
            local absDeg = math.abs(signed)
            local signVal = signed >= 0 and 1.0 or -1.0
            local dir = signed >= 0 and "left" or "right"

            local pt = samples[peakIdx]
            local maxHalfSpan = isDriving and 32.0 or 8.5
            local sIdx = peakIdx
            while sIdx > 2 and (pt.arc - samples[sIdx - 1].arc) <= maxHalfSpan do
                local ang = angles[sIdx - 1] or 0.0
                if ang * signVal < 5.5 then break end
                sIdx = sIdx - 1
            end
            local eIdx = peakIdx
            while eIdx < #samples - 1 and (samples[eIdx + 1].arc - pt.arc) <= maxHalfSpan do
                local ang = angles[eIdx + 1] or 0.0
                if ang * signVal < 5.5 then break end
                eIdx = eIdx + 1
            end

            -- Measure approach/exit tangents without crossing into an opposite-sign bend.
            local function measureDeflection(padDist, spanDist)
                local sInEnd = math.max(0.0, samples[sIdx].arc - padDist)
                local sInStart = math.max(0.0, sInEnd - spanDist)
                local sOutStart = math.min(samples[#samples].arc, samples[eIdx].arc + padDist)
                local sOutEnd = math.min(samples[#samples].arc, sOutStart + spanDist)
                local pIn0x, pIn0y = sampleCoordsAtS(samples, sInStart)
                local pIn1x, pIn1y = sampleCoordsAtS(samples, sInEnd)
                local pOut0x, pOut0y = sampleCoordsAtS(samples, sOutStart)
                local pOut1x, pOut1y = sampleCoordsAtS(samples, sOutEnd)
                local ix, iy = (pIn1x or samples[sIdx].x) - (pIn0x or samples[1].x), (pIn1y or samples[sIdx].y) - (pIn0y or samples[1].y)
                local ox, oy = (pOut1x or samples[#samples].x) - (pOut0x or samples[eIdx].x), (pOut1y or samples[#samples].y) - (pOut0y or samples[eIdx].y)
                local il = math.sqrt(ix * ix + iy * iy)
                local ol = math.sqrt(ox * ox + oy * oy)
                if il > 0.30 and ol > 0.30 then
                    local dot = (ix * ox + iy * oy) / (il * ol)
                    if dot > 1.0 then dot = 1.0 elseif dot < -1.0 then dot = -1.0 end
                    local cross = (ix * oy - iy * ox) / (il * ol)
                    local atan2 = math.atan2 or math.atan
                    local deg = math.deg(atan2(cross, dot))
                    return deg, ix / il, iy / il
                end
                return nil, nil, nil
            end

            local fullAbsDeg = absDeg
            local inTx, inTy = tangent2D(samples, peakIdx)
            local spans = isDriving
                and { { 1.5, 5.5 }, { 3.5, 7.5 } }
                or  { { 0.35, 1.6 }, { 0.85, 2.2 } }
            for _, sp in ipairs(spans) do
                local deg, txIn, tyIn = measureDeflection(sp[1], sp[2])
                if deg and deg * signVal > 0 then
                    if math.abs(deg) > fullAbsDeg then
                        fullAbsDeg = math.abs(deg)
                    end
                    if txIn then inTx, inTy = txIn, tyIn end
                end
            end

            -- Quantize into 45 / 90 / 135 / 180 deg buckets so ordinary intersections do not flicker.
            local rawDeg = math.max(minAngle, math.min(180.0, fullAbsDeg))
            local severity, displayAngle, tightness
            if rawDeg >= 155.0 then
                severity = "uturn"
                displayAngle = 180.0
                tightness = 0.78
            elseif rawDeg >= 120.0 then
                severity = "sharp"
                displayAngle = 135.0
                tightness = 0.78
            elseif rawDeg < 60.0 then
                severity = "slight"
                displayAngle = 45.0
                tightness = 0.45
            else
                severity = "turn"
                displayAngle = 90.0
                tightness = 0.72
            end

            -- Subtract winDist skirt from arcSpan for bend radius estimate.
            local rawSpan = samples[eIdx].arc - samples[sIdx].arc
            local effSpan = math.max(isDriving and 3.5 or 1.0, rawSpan - winDist * 1.15)
            local turnRadius = effSpan / math.max(0.25, math.rad(displayAngle))

            local tx, ty = tangent2D(samples, peakIdx)
            maneuvers[#maneuvers + 1] = {
                kind = "turn",
                dir = dir,
                severity = severity,
                angle = signVal * displayAngle,
                absAngle = displayAngle,
                displayAngle = displayAngle,
                rawAngle = rawDeg,
                turnRadius = turnRadius,
                tightness = tightness,
                arc = pt.arc,
                s = pt.arc,
                pos = { x = pt.x, y = pt.y, z = pt.z },
                tx = tx,
                ty = ty,
                inTx = inTx,
                inTy = inTy,
                idx = peakIdx,
            }
            i = j
        else
            i = i + 1
        end
    end

    -- Merge close opposite-direction turn pairs into S-bends.
    local sMaxGap = isDriving and 32.0 or 12.0
    local merged = {}
    local k = 1
    while k <= #maneuvers do
        local m1 = maneuvers[k]
        local m2 = maneuvers[k + 1]
        if m2
            and m1.kind == "turn" and m2.kind == "turn"
            and m1.dir ~= m2.dir
            and m1.severity ~= "uturn" and m2.severity ~= "uturn"
            and (m2.arc - m1.arc) <= sMaxGap then
            merged[#merged + 1] = {
                kind = "turn",
                dir = m1.dir, -- "left" = left-then-right S, "right" = right-then-left S
                severity = "sbend",
                angle = m1.angle,
                absAngle = math.max(m1.absAngle, m2.absAngle),
                displayAngle = math.max(m1.displayAngle or m1.absAngle, m2.displayAngle or m2.absAngle),
                turnRadius = math.min(m1.turnRadius or 15.0, m2.turnRadius or 15.0),
                tightness = 0.65,
                arc = m1.arc,
                sEndArc = m2.arc,
                s = m1.arc,
                sEndApex = m2.arc,
                pos = m1.pos,
                tx = m1.tx,
                ty = m1.ty,
                inTx = m1.inTx,
                inTy = m1.inTy,
                idx = m1.idx,
            }
            k = k + 2
        else
            merged[#merged + 1] = m1
            k = k + 1
        end
    end
    maneuvers = merged

    -- Append endpoint maneuver (true destination vs portal/continuation threshold).
    local lastSample = samples[#samples]
    local destPos = rawDest or { x = lastSample.x, y = lastSample.y, z = lastSample.z }
    if reachedDest or totalDist <= samples[#samples].arc + 2.0 then
        destPos = { x = lastSample.x, y = lastSample.y, z = lastSample.z }
    end

    local endGap = 0.0
    local endDz = 0.0
    local isPortal = false
    if (not isRace) and mappinPos then
        endGap = dist3D(destPos, mappinPos)
        endDz = mappinPos.z - destPos.z
        if endGap > 12.0 or math.abs(endDz) > 4.0 then
            isPortal = true
        end
    end
    if (not isRace) and (not isPortal) and mappinHint and mappinHint ~= "" then
        local lh = string.lower(mappinHint)
        if string.find(lh, "exit", 1, true) or string.find(lh, "portal", 1, true) or string.find(lh, "elevator", 1, true) then
            isPortal = true
        end
    end

    local endTx, endTy = tangent2D(samples, #samples)
    local endKind = isPortal and "portal" or "dest"
    maneuvers[#maneuvers + 1] = {
        kind = endKind,
        dir = endKind,
        severity = endKind,
        angle = 0.0,
        absAngle = 0.0,
        arc = totalDist,
        s = totalDist,
        pos = destPos,
        tx = endTx,
        ty = endTy,
        inTx = endTx,
        inTy = endTy,
        mappinGap = endGap,
        mappinDz = endDz,
        idx = #samples,
    }

    return maneuvers, isPortal, endGap
end

-- Detects visual-only trajectory shifts (sub-threshold forks, off-ramp peel-offs, ramps/stairs)
-- while rejecting constant-radius curves and points near flagged turns.
local function extractTrajectoryShifts(samples, maneuvers, isDriving, profile)
    local shifts = {}
    if not samples or #samples < 6 then return shifts end

    local totalArc = samples[#samples].arc
    local startPad = isDriving and 12.0 or 4.0
    local endPad = isDriving and 18.0 or 6.0
    if totalArc <= startPad + endPad + 6.0 then return shifts end

    local minTurnAngle = profile.turnAngleThreshold or (isDriving and 30.0 or 30.0)
    local minShiftAngle = 12.0
    local minSpacing = isDriving and 65.0 or 20.0
    local turnExclDist = isDriving and 35.0 or 10.0
    local scanStep = isDriving and 4.0 or 1.5
    local win = isDriving and 22.0 or 6.5
    local lookAhead = isDriving and 32.0 or 9.5
    local peelThresh = isDriving and 4.8 or 1.8
    local zSpan = isDriving and 32.0 or 10.0
    local zThresh = isDriving and 3.4 or 2.2

    local function nearAnyManeuver(arc)
        if not maneuvers then return false end
        for i = 1, #maneuvers do
            local m = maneuvers[i]
            if math.abs(arc - m.arc) <= turnExclDist then
                return true
            end
            if m.sEndArc and arc >= (m.arc - turnExclDist) and arc <= (m.sEndArc + turnExclDist) then
                return true
            end
        end
        return false
    end

    local function dir2D(ax, ay, bx, by)
        local dx, dy = bx - ax, by - ay
        local l = math.sqrt(dx * dx + dy * dy)
        if l < 0.35 then return nil, nil end
        return dx / l, dy / l
    end

    local function absAngleDeg(ax, ay, bx, by)
        local dot = ax * bx + ay * by
        if dot > 1.0 then dot = 1.0 elseif dot < -1.0 then dot = -1.0 end
        return math.deg(math.acos(dot))
    end

    local lastShiftArc = -1e9
    local s = math.max(startPad, win)
    while s <= totalArc - endPad do
        if (s - lastShiftArc) >= minSpacing and not nearAnyManeuver(s) then
            local cx, cy, cz = sampleCoordsAtS(samples, s)
            local b2x, b2y = nil, nil
            if s >= win * 2.0 then
                b2x, b2y = sampleCoordsAtS(samples, s - win * 2.0)
            end
            local b1x, b1y = sampleCoordsAtS(samples, s - win)
            local f1x, f1y = nil, nil
            if (s + win) <= totalArc then
                f1x, f1y = sampleCoordsAtS(samples, s + win)
            end

            local reason = nil
            if cx and b1x then
                local ax, ay = dir2D(b1x, b1y, cx, cy)
                local p0x, p0y = nil, nil
                if b2x then p0x, p0y = dir2D(b2x, b2y, b1x, b1y) end
                local bx, by = nil, nil
                if f1x then bx, by = dir2D(cx, cy, f1x, f1y) end

                -- On a constant-radius curve bendBefore == degAhead, so comparing them isolates straight->bend onsets.
                local bendBefore = (p0x and ax) and absAngleDeg(p0x, p0y, ax, ay) or 0.0

                if ax and bx and b2x then
                    local deg = absAngleDeg(ax, ay, bx, by)
                    if deg >= minShiftAngle
                        and deg < (minTurnAngle + 2.0)
                        and bendBefore < 7.5
                        and deg >= (bendBefore * 2.2 + 5.0) then
                        reason = "fork"
                    end
                end

                -- Off-ramp / lane peel-off: symmetric tangent at s gives perpAhead == perpBehind on circles.
                if not reason and b2x and bendBefore < 7.5 and (s + lookAhead) <= totalArc and (s - lookAhead) >= 0.0 then
                    local t0x, t0y = sampleCoordsAtS(samples, math.max(0.0, s - 4.0))
                    local t1x, t1y = sampleCoordsAtS(samples, math.min(totalArc, s + 4.0))
                    local ahx, ahy = sampleCoordsAtS(samples, s + lookAhead)
                    local bhx, bhy = sampleCoordsAtS(samples, s - lookAhead)
                    if t0x and t1x and ahx and bhx then
                        local tx, ty = dir2D(t0x, t0y, t1x, t1y)
                        if tx then
                            local rx, ry = -ty, tx
                            local perpAhead  = math.abs((ahx - cx) * rx + (ahy - cy) * ry)
                            local perpBehind = math.abs((bhx - cx) * rx + (bhy - cy) * ry)
                            if perpAhead >= peelThresh and perpAhead >= (perpBehind * 2.2 + peelThresh * 0.5) then
                                reason = "exit_ramp"
                            end
                        end
                    end
                end

                if not reason and (s + zSpan) <= totalArc then
                    local _, _, zBefore = sampleCoordsAtS(samples, math.max(0.0, s - zSpan * 0.6))
                    local _, _, zAhead  = sampleCoordsAtS(samples, s + zSpan)
                    if zBefore and zAhead then
                        local dzAhead  = math.abs(zAhead - cz)
                        local dzBefore = math.abs(cz - zBefore)
                        if dzAhead >= zThresh and dzBefore < (dzAhead * 0.55) then
                            reason = "grade"
                        end
                    end
                end

                if reason then
                    shifts[#shifts + 1] = {
                        kind = "shift",
                        reason = reason,
                        arc = s,
                        s = s,
                        pos = { x = cx, y = cy, z = cz },
                    }
                    lastShiftArc = s
                end
            end
        end
        s = s + scanStep
    end

    return shifts
end

-- Selects the nearest segment of a raw polyline (Z-weighted so stacked decks match the same level)
-- and returns separate (horizDist, absDz) so arched-bridge vertical chord sag does not mimic lateral lane swaps.
local function minDistToPolyline(pt, poly)
    if not poly or #poly < 2 then return math.huge, math.huge end
    local firstIdx = isFrontFoldBack(poly) and 2 or 1
    local bestScoreSq = math.huge
    local bestHorizSq = math.huge
    local bestAbsDz = math.huge
    for i = firstIdx, #poly - 1 do
        local a, b = poly[i], poly[i + 1]
        local vx, vy, vz = b.x - a.x, b.y - a.y, b.z - a.z
        local lenSq = vx * vx + vy * vy + vz * vz
        local t = 0.0
        if lenSq > 1e-6 then
            t = ((pt.x - a.x) * vx + (pt.y - a.y) * vy + (pt.z - a.z) * vz) / lenSq
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        end
        local dx = pt.x - (a.x + vx * t)
        local dy = pt.y - (a.y + vy * t)
        local absDz = math.abs(pt.z - (a.z + vz * t))
        local hSq = dx * dx + dy * dy
        local scoreSq = hSq + (absDz * absDz) * 4.0
        if scoreSq < bestScoreSq then
            bestScoreSq = scoreSq
            bestHorizSq = hSq
            bestAbsDz = absDz
        end
    end
    return math.sqrt(bestHorizSq), bestAbsDz
end

local function copyRawPoints(pts)
    if not pts or #pts < 2 then return nil end
    local out = {}
    for i = 1, #pts do
        local p = pts[i]
        out[i] = { x = p.x, y = p.y, z = p.z }
    end
    return out
end

local rawProbeBuf = { x = 0.0, y = 0.0, z = 0.0 }

-- Samples rawPts at aheadDist meters ahead of playerPos (rawPts[1] often lags 20-60m behind V
-- or slides past rawPts[2] via UpdateGPSPathFromPoints' unclamped projection).
-- Uses Z-weighted matching so stacked decks anchor to V's level.
local function sampleRawAheadOfPlayer(rawPts, playerPos, aheadDist, outBuf)
    if #rawPts < 2 then return rawPts[1] end
    local firstIdx = isFrontFoldBack(rawPts) and 2 or 1
    local startIdx = firstIdx
    local startT = 0.0
    if playerPos then
        local bestSq = math.huge
        for i = firstIdx, #rawPts - 1 do
            local a, b = rawPts[i], rawPts[i + 1]
            local vx, vy = b.x - a.x, b.y - a.y
            local lenSq = vx * vx + vy * vy
            local t = 0.0
            if lenSq > 1e-4 then
                t = ((playerPos.x - a.x) * vx + (playerPos.y - a.y) * vy) / lenSq
                if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
            end
            local px = a.x + vx * t
            local py = a.y + vy * t
            local pz = a.z + (b.z - a.z) * t
            local dx, dy = playerPos.x - px, playerPos.y - py
            local dz = (playerPos.z - pz) * 2.5
            local dSq = dx * dx + dy * dy + dz * dz
            if dSq < bestSq then
                bestSq = dSq
                startIdx = i
                startT = t
            end
        end
    end

    local a0, b0 = rawPts[startIdx], rawPts[startIdx + 1]
    local curX = a0.x + (b0.x - a0.x) * startT
    local curY = a0.y + (b0.y - a0.y) * startT
    local curZ = a0.z + (b0.z - a0.z) * startT
    local acc = 0.0
    local dst = outBuf or { x = 0.0, y = 0.0, z = 0.0 }
    for i = startIdx, #rawPts - 1 do
        local ax, ay, az
        if i == startIdx then
            ax, ay, az = curX, curY, curZ
        else
            local p = rawPts[i]
            ax, ay, az = p.x, p.y, p.z
        end
        local b = rawPts[i + 1]
        local dx, dy, dz = b.x - ax, b.y - ay, b.z - az
        local seg = math.sqrt(dx * dx + dy * dy + dz * dz)
        if acc + seg >= aheadDist and seg > 1e-4 then
            local t = (aheadDist - acc) / seg
            dst.x = ax + dx * t
            dst.y = ay + dy * t
            dst.z = az + dz * t
            return dst
        end
        acc = acc + seg
    end
    local last = rawPts[#rawPts]
    dst.x, dst.y, dst.z = last.x, last.y, last.z
    return dst
end

local function findBestProgressSample(samples, lo, hi, px0, py0, pz0, zWeight)
    local bestIdx = lo
    local bestT = 0.0
    local bestScoreSq = math.huge
    local bestHorizSq = math.huge
    local bestAbsDz = 0.0
    for i = lo, hi do
        local a, b = samples[i], samples[i + 1]
        local vx, vy, vz = b.x - a.x, b.y - a.y, b.z - a.z
        local lenSq = vx * vx + vy * vy + vz * vz
        local t = 0.0
        if lenSq > 1e-4 then
            t = ((px0 - a.x) * vx + (py0 - a.y) * vy + (pz0 - a.z) * vz) / lenSq
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        end
        local px = a.x + vx * t
        local py = a.y + vy * t
        local pz = a.z + vz * t
        local dx = px0 - px
        local dy = py0 - py
        local dz = pz0 - pz
        local hSq = dx * dx + dy * dy
        local scoreSq = hSq + (dz * dz) * zWeight
        if scoreSq < bestScoreSq then
            bestScoreSq = scoreSq
            bestHorizSq = hSq
            bestAbsDz = math.abs(dz)
            bestIdx = i
            bestT = t
        end
    end
    return bestIdx, bestT, bestScoreSq, bestHorizSq, bestAbsDz
end

-- Updates scalar progress (s = arc - playerArc) on the frozen spline using Z-weighted matching.
function Route.updatePlayerProgress(route, playerPos)
    if not route or not route.samples or #route.samples < 2 or not playerPos then
        return
    end
    local samples = route.samples
    local n = #samples

    local searchLo = 1
    local searchHi = n - 1
    if route.lastPlayerIdx then
        searchLo = math.max(1, route.lastPlayerIdx - 10)
        searchHi = math.min(n - 1, route.lastPlayerIdx + 28)
    end

    -- 3x vertical penalty separates adjacent decks on road/foot; use 1:1:1 Euclidean in 3D flight.
    local zWeight = (route.snapMode == "flight" or route.snapMode == "swim" or route.isFlight) and 1.0 or 9.0
    local px0, py0, pz0 = playerPos.x, playerPos.y, playerPos.z
    local bestIdx, bestT, bestScoreSq, bestHorizSq, bestAbsDz = findBestProgressSample(samples, searchLo, searchHi, px0, py0, pz0, zWeight)
    -- Widen to full spline once if local search missed (e.g. jump or elevator).
    if bestScoreSq > 16.0 * 16.0 and (searchLo > 1 or searchHi < n - 1) then
        bestIdx, bestT, bestScoreSq, bestHorizSq, bestAbsDz = findBestProgressSample(samples, 1, n - 1, px0, py0, pz0, zWeight)
    end

    route.lastPlayerIdx = bestIdx
    route.lateralDist = math.sqrt(bestHorizSq)
    route.verticalDist = bestAbsDz

    local a, b = samples[bestIdx], samples[bestIdx + 1]
    local playerArc = a.arc + (b.arc - a.arc) * bestT
    route.playerArc = playerArc
    route.totalDist = math.max(0.0, route.baseTotalDist - playerArc)

    for i = 1, n do
        samples[i].s = samples[i].arc - playerArc
    end
    for i = 1, #route.maneuvers do
        local m = route.maneuvers[i]
        m.s = m.arc - playerArc
        if m.sEndArc then
            m.sEndApex = m.sEndArc - playerArc
        end
    end
    if route.pulseHints then
        for i = 1, #route.pulseHints do
            local h = route.pulseHints[i]
            h.s = h.arc - playerArc
        end
    end
end

-- Checks whether the route leads behind player forward2D, guarding against planned hairpins.
function Route.computeHeadingCue(samples, forward2D, isDriving, maneuvers)
    if not samples or #samples < 2 or not forward2D then
        return { wrongWay = false, turningBack = false, dot = 1.0, dotLocal = 1.0, cross = 0.0, turnDir = "left" }
    end
    local remainingS = samples[#samples].s
    local minLen = isDriving and 10.0 or 4.0
    if remainingS < minLen then
        return { wrongWay = false, turningBack = false, dot = 1.0, dotLocal = 1.0, cross = 0.0, turnDir = "left" }
    end

    local fLen = math.sqrt(forward2D.x * forward2D.x + forward2D.y * forward2D.y)
    if fLen < 1e-4 then
        return { wrongWay = false, turningBack = false, dot = 1.0, dotLocal = 1.0, cross = 0.0, turnDir = "left" }
    end
    local fx, fy = forward2D.x / fLen, forward2D.y / fLen

    local lookS = math.min(remainingS, isDriving and 16.0 or 6.5)
    local localS = math.min(remainingS, isDriving and 5.0 or 2.4)
    local p0x, p0y = sampleCoordsAtS(samples, 0.0)
    local pLx, pLy = sampleCoordsAtS(samples, localS)
    local p1x, p1y = sampleCoordsAtS(samples, lookS)
    if not p0x or not p1x then
        return { wrongWay = false, turningBack = false, dot = 1.0, dotLocal = 1.0, cross = 0.0, turnDir = "left" }
    end

    local rx, ry = p1x - p0x, p1y - p0y
    local rLen = math.sqrt(rx * rx + ry * ry)
    if rLen < 1.0 then
        return { wrongWay = false, turningBack = false, dot = 1.0, dotLocal = 1.0, cross = 0.0, turnDir = "left" }
    end
    rx, ry = rx / rLen, ry / rLen
    local dot = fx * rx + fy * ry
    -- +X East, +Y North, +Z Up => cross > 0 is left, cross < 0 is right.
    local cross = fx * ry - fy * rx

    local dotLocal = dot
    if pLx then
        local lx, ly = pLx - p0x, pLy - p0y
        local lLen = math.sqrt(lx * lx + ly * ly)
        if lLen > 0.5 then
            dotLocal = (fx * lx + fy * ly) / lLen
        end
    end

    -- Suppress wrong-way when entering a planned tight hairpin or cloverleaf loop.
    local plannedBendAhead = false
    if maneuvers and dotLocal > 0.20 then
        for i = 1, #maneuvers do
            local m = maneuvers[i]
            if m.kind == "turn" and m.s >= 0.0 and m.s <= (lookS + 2.5) then
                plannedBendAhead = true
                break
            end
        end
    end

    local wrongWay = (not plannedBendAhead) and (dot < -0.42) and (dotLocal < 0.25)
    local turningBack = (not plannedBendAhead) and (dot < -0.12)
    return {
        wrongWay = wrongWay,
        turningBack = turningBack,
        dot = dot,
        dotLocal = dotLocal,
        cross = cross,
        turnDir = cross >= 0.0 and "left" or "right",
    }
end

local function flightReachTarget(cfg, profile)
    local maxFar = Config.maxFarFade(profile, true)
    local fScale = Config.flightRangeScale(cfg)
    return math.min(2400.0, math.max(520.0, maxFar * fScale * 1.50, (profile.pulseReach or 166.0) * fScale * 1.35))
end

local function buildFresh(raw, cfg, playerPos, isDriving, forward2D, snapMode, swimMode, prevSamples, prevStartIdx)
    local isFlight = (snapMode == "flight")
    local isSwim = (snapMode == "swim")
    local queries = isFlight and nil or Game.GetSpatialQueriesSystem()

    local profile = isDriving and cfg.driving or cfg.walking
    local doPrune = (not isFlight) and (cfg.pruneSpurs ~= false)
    local doCurveSparse = (not isFlight) and (cfg.curveSparseChords ~= false)
    local simplified
    if isFlight then
        -- LTBF's FlightGuidance route already starts near the car with ~5m 3D spacing.
        simplified = raw.points
    else
        local anchored = anchorToPlayer(raw.points, playerPos, isDriving, queries, doPrune, forward2D)
        local pruned = anchored
        if doPrune then
            pruned = pruneDetourLoops(pruned, isDriving, queries)
            pruned = pruneBacktrackSpurs(pruned, isDriving, queries)
        end
        simplified = simplifyPolyline(pruned, isDriving and 1.8 or 0.65)
        if doPrune then
            simplified = pruneDetourLoops(simplified, isDriving, queries)
            simplified = pruneBacktrackSpurs(simplified, isDriving, queries)
        end
        simplified = dpSimplify(simplified, isDriving and 1.0 or 0.75)
        if isDriving and doCurveSparse then
            simplified = subdivideSparseCurves(simplified)
        end
    end
    if #simplified < 2 then
        return nil
    end

    local maxFar = Config.maxFarFade(profile, isDriving)
    local maxH = math.max(profile.maxHorizon or (isDriving and 240.0 or 60.0), maxFar)
    local baseReach = math.max(
        maxH + profile.turnLeadOut + (isDriving and 20.0 or 12.0),
        (profile.pulseReach or 80.0) + 15.0
    )
    local buildWindow, ctrlStep, sampleStep
    if isFlight then
        -- High-speed aerial routes use 3.5m spacing and a long horizon window so the beam can
        -- project 1-2+ km across Night City without frequent rebuilds or heavy GC churn.
        local flTarget = flightReachTarget(cfg, profile)
        buildWindow = math.min(3200.0, math.max(2000.0, flTarget * 1.45 + 500.0))
        ctrlStep = 7.5
        sampleStep = 3.5
    else
        buildWindow = isDriving and math.max(440.0, baseReach + 160.0) or math.max(140.0, baseReach + 65.0)
        ctrlStep = isDriving and 3.5 or 1.5
        sampleStep = isDriving and 1.15 or 0.45
    end
    local dev = Perf.dev
    if dev then
        dev.beginGroundRebuild()
        dev.scopeBegin(dev.SLOT.route_spline)
    end
    local samples, totalDist, reachedDest = buildSpline(simplified, ctrlStep, sampleStep, buildWindow, isDriving, queries, playerPos, snapMode, swimMode, prevSamples, prevStartIdx)
    if dev then dev.scopeEnd(dev.SLOT.route_spline) end
    if #samples < 2 then
        return nil
    end

    local isRace = (raw.isRaceTrack == true)
    local effReachedDest = reachedDest and ((not isRace) or (raw.raceReachedFinish == true))
    local effTotalDist = (isRace and (not effReachedDest) and raw.raceRemainingDist)
        and math.max(totalDist, raw.raceRemainingDist) or totalDist
    local rawDest = isRace and raw.mappinPos or raw.points[#raw.points]
    local maneuvers, endIsPortal, mappinGap = extractManeuvers(
        samples, effTotalDist, isDriving, profile, rawDest, raw.mappinPos, raw.mappinHint, effReachedDest, isRace
    )
    local pulseHints = extractTrajectoryShifts(samples, maneuvers, isDriving, profile)
    local windowEnd = samples[#samples].arc

    local built = {
        kind = raw.kind,
        state = raw.state,
        rawVariant = raw.rawVariant or "",
        rawWidgetState = raw.rawWidgetState or "",
        color = raw.color,
        isDriving = isDriving,
        snapMode = snapMode,
        swimMode = isSwim and swimMode or nil,
        isFlight = isFlight,
        flightRevision = raw.flightRevision,
        isRaceTrack = isRace,
        raceTrackId = raw.raceTrackId,
        raceTrackName = isRace and (raw.rawWidgetState or "") or nil,
        isOffRoad = false,
        curveSparseChords = doCurveSparse,
        pruneSpurs = doPrune,
        samples = samples,
        rawPoints = (not isRace) and copyRawPoints(raw.points) or nil,
        maneuvers = maneuvers,
        pulseHints = pulseHints,
        baseTotalDist = effReachedDest and windowEnd or effTotalDist,
        totalDist = effReachedDest and windowEnd or effTotalDist,
        cachedWindowEnd = windowEnd,
        reachedDest = effReachedDest,
        endIsPortal = endIsPortal,
        mappinGap = mappinGap,
        playerArc = 0.0,
        lateralDist = 0.0,
        verticalDist = 0.0,
        lastPlayerIdx = 1,
        builtPlayerPos = playerPos and { x = playerPos.x, y = playerPos.y, z = playerPos.z } or nil,
        dest = { x = rawDest.x, y = rawDest.y, z = rawDest.z },
        mappinPos = raw.mappinPos,
        lastRawDest = { x = rawDest.x, y = rawDest.y, z = rawDest.z },
        lastMappinPos = raw.mappinPos and { x = raw.mappinPos.x, y = raw.mappinPos.y, z = raw.mappinPos.z } or nil,
        movingTicks = 0,
        movingHoldSec = 0.0,
        isMovingTarget = false,
        routeAgeSec = 0.0,
        rawPollAge = 0.0,
        rawShiftSec = 0.0,
    }
    Route.updatePlayerProgress(built, playerPos)
    return built
end

-- One-shot ground snap for distant samples that streamed in after route build; snapped samples stay immutable.
-- Driving requires a nearby snapped anchor (within 3 samples) so it can step across 1..2 sample road seams
-- without ever jumping over an unstreamed gap onto an overhead deck or casting under a tunnel floor.
function Route.refreshUnsnapped(route, isDriving)
    if not route or route.isFlight or route.snapMode == "flight" or route.snapMode == "swim" or not route.samples or #route.samples < 2 then return 0 end
    local samples = route.samples
    local n = #samples
    local maxSnapS = isDriving and 145.0 or 55.0
    local retryApproach = isDriving and 16.0 or 8.0
    local maxRise = isDriving and 1.05 or 0.75
    local maxDrop = isDriving and 1.35 or 1.05
    local maxDrift = isDriving and 5.5 or 1.8
    local budget = 14
    local queries = nil
    local firstChanged, lastChanged = nil, nil
    local snappedCount = 0
    local blockedCount = 0
    local terrainStage0MaxS = isDriving and 85.0 or 45.0
    local terrainStage1MaxS = 45.0

    for i = 1, n do
        local s = samples[i]
        if s.s > maxSnapS then break end
        if s.terrainFallback and s.s >= -2.0 then
            local stage = s.terrainCheckStage or 0
            local checkLimit = (stage == 0) and terrainStage0MaxS or terrainStage1MaxS
            if s.s <= checkLimit then
                local anchorZ = nil
                for back = 1, 3 do
                    local pi = i - back
                    if pi >= 1 and samples[pi].rawSnappedZ and (not samples[pi].terrainFallback) then
                        anchorZ = samples[pi].rawSnappedZ
                        break
                    end
                end
                if not anchorZ then
                    anchorZ = s.rawSnappedZ
                end
                queries = queries or Game.GetSpatialQueriesSystem()
                if not IsDefined(queries) then break end
                local hz, didHit = World.snapGroundPoint(s.x, s.y, s.rawZ or s.z, anchorZ, maxRise, maxDrop, queries, maxDrift, true)
                budget = budget - 1
                if didHit then
                    s.z = hz
                    s.rawSnappedZ = hz
                    s.terrainFallback = false
                    s.terrainCheckStage = nil
                    snappedCount = snappedCount + 1
                    if not firstChanged then firstChanged = i end
                    lastChanged = i
                elseif isDriving and stage == 0 then
                    s.terrainCheckStage = 1
                else
                    s.terrainFallback = false
                    s.terrainCheckStage = nil
                end
                if budget <= 0 then break end
            end
        elseif s.unsnapped and s.s >= -2.0 then
            local anchorZ = nil
            local unsnappedBack = 0
            for back = 1, 10 do
                local pi = i - back
                if pi < 1 then break end
                local ps = samples[pi]
                if ps.rawSnappedZ then
                    anchorZ = ps.rawSnappedZ
                    break
                end
                if ps.unsnapped then
                    unsnappedBack = unsnappedBack + 1
                    if isDriving and unsnappedBack >= 3 then
                        break
                    end
                elseif (not isDriving) and back >= 3 then
                    break
                end
            end
            if not anchorZ and (not isDriving) and i < n and samples[i + 1].rawSnappedZ then
                anchorZ = samples[i + 1].rawSnappedZ
            end
            if isDriving and (not anchorZ) and i > 1 then
                break
            end
            if (not s.snapFailS) or (s.s <= s.snapFailS - retryApproach) then
                queries = queries or Game.GetSpatialQueriesSystem()
                if not IsDefined(queries) then break end
                local hz, didHit, blocked, fromTerrain = World.snapGroundPoint(s.x, s.y, s.rawZ or s.z, anchorZ, maxRise, maxDrop, queries, maxDrift)
                budget = budget - 1
                if didHit then
                    s.z = hz
                    s.rawSnappedZ = hz
                    s.unsnapped = false
                    s.snapFailS = nil
                    if fromTerrain and s.s > terrainStage1MaxS then
                        s.terrainFallback = true
                        s.terrainCheckStage = (isDriving and s.s > terrainStage0MaxS) and 0 or 1
                    else
                        s.terrainFallback = false
                        s.terrainCheckStage = nil
                    end
                    snappedCount = snappedCount + 1
                    if not firstChanged then firstChanged = i end
                    lastChanged = i
                elseif blocked then
                    s.unsnapped = false
                    s.snapFailS = nil
                    blockedCount = blockedCount + 1
                else
                    s.snapFailS = s.s
                end
                if budget <= 0 then break end
            end
        end
    end

    if snappedCount > 0 and firstChanged and lastChanged then
        local bLo = math.max(2, firstChanged - (isDriving and 2 or 8))
        local sLo = math.max(1, bLo - (isDriving and 3 or 1))
        local sHi = math.min(n, lastChanged + (isDriving and 4 or 2))
        bridgeSeamGaps(samples, bLo, lastChanged, isDriving)
        smoothSampleZRange(samples, sLo, sHi, isDriving)
        projectUnsnappedTail(samples, lastChanged)
        if route.maneuvers then
            for _, m in ipairs(route.maneuvers) do
                if m.idx and m.idx >= sLo and samples[m.idx] and m.pos then
                    m.pos.z = samples[m.idx].z
                end
            end
        end
    end
    if (snappedCount > 0 or blockedCount > 0) and route.reachedDest then
        if trimBlockedDestTail(samples, isDriving, true) and #samples >= 2 then
            local newEnd = samples[#samples]
            route.cachedWindowEnd = newEnd.arc or route.cachedWindowEnd
            route.baseTotalDist = math.min(route.baseTotalDist or newEnd.arc, newEnd.arc)
            if route.maneuvers then
                for _, m in ipairs(route.maneuvers) do
                    if m.idx and m.idx > #samples then
                        m.idx = #samples
                        m.arc = newEnd.arc
                        m.s = newEnd.s
                        if m.pos then
                            m.pos.x, m.pos.y, m.pos.z = newEnd.x, newEnd.y, newEnd.z
                        end
                    end
                end
            end
        end
    end
    return snappedCount
end

-- Keeps existing turn icon shapes across same-destination rebuilds so approaching corners do not morph.
local function preserveLockedManeuvers(fresh, cached, isDriving)
    if not fresh or not fresh.maneuvers or not cached or not cached.maneuvers then return end
    local maxMatchDist = isDriving and 16.0 or 6.0
    for _, nm in ipairs(fresh.maneuvers) do
        if nm.kind == "turn" and nm.pos then
            local bestOld, bestDist = nil, maxMatchDist
            for _, om in ipairs(cached.maneuvers) do
                if om.kind == "turn" and om.dir == nm.dir and om.pos and (om.s or 0.0) > -2.0 then
                    local d = dist2D(nm.pos, om.pos)
                    if d < bestDist then
                        bestDist = d
                        bestOld = om
                    end
                end
            end
            if bestOld then
                nm.severity = bestOld.severity
                nm.displayAngle = bestOld.displayAngle
                nm.angle = bestOld.angle
                nm.absAngle = bestOld.absAngle
                nm.tightness = bestOld.tightness
            end
        end
    end
end

-- Closest 2D distance from playerPos to the entire raw GPS polyline plus total length.
-- Scans all segments so untrimmed trailing vertices do not trigger false off-road readings.
local function measureRawRoadGap(rawPts, playerPos)
    if not rawPts or #rawPts < 2 or not playerPos then
        return math.huge, 0.0
    end
    local bestScoreSq = math.huge
    local bestHorizSq = math.huge
    local total = 0.0
    for i = 1, #rawPts - 1 do
        local a, b = rawPts[i], rawPts[i + 1]
        total = total + dist3D(a, b)
        local vx, vy = b.x - a.x, b.y - a.y
        local lenSq = vx * vx + vy * vy
        local t = 0.0
        if lenSq > 1e-4 then
            t = ((playerPos.x - a.x) * vx + (playerPos.y - a.y) * vy) / lenSq
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        end
        local px = a.x + vx * t
        local py = a.y + vy * t
        local pz = a.z + (b.z - a.z) * t
        local dx, dy = playerPos.x - px, playerPos.y - py
        local dz = playerPos.z - pz
        local hSq = dx * dx + dy * dy
        local scoreSq = hSq + (dz * dz) * 4.0
        if scoreSq < bestScoreSq then
            bestScoreSq = scoreSq
            bestHorizSq = hSq
        end
    end
    return math.sqrt(bestHorizSq), total
end

-- Checks whether the straight corridor to target is open terrain rather than urban buildings.
local function hasOpenOffRoadCorridor(playerPos, target)
    local d = dist2D(playerPos, target)
    if d < 12.0 then return true end
    local queries = Game.GetSpatialQueriesSystem()
    if not IsDefined(queries) then return true end

    local probeDist = math.min(d - 4.0, 65.0)
    if probeDist < 8.0 then return true end
    local frac = probeDist / d
    local tx = playerPos.x + (target.x - playerPos.x) * frac
    local ty = playerPos.y + (target.y - playerPos.y) * frac
    local tz = playerPos.z + (target.z - playerPos.z) * frac

    -- Probe at +6.5m and +12m along slope: dunes/mounds clear +12m, city buildings block both.
    if World.hasClearLOS(
        { x = playerPos.x, y = playerPos.y, z = playerPos.z + 6.5 },
        { x = tx, y = ty, z = tz + 6.5 },
        queries
    ) then
        return true
    end
    return World.hasClearLOS(
        { x = playerPos.x, y = playerPos.y, z = playerPos.z + 12.0 },
        { x = tx, y = ty, z = tz + 12.0 },
        queries
    )
end

-- Returns true when an off-road terrain-snapped bearing should replace the road polyline.
local function shouldUseOffRoad(raw, cfg, playerPos, isDriving, cached, isSwimming)
    if raw.isFlight or raw.isRaceTrack or cfg.offRoadFallback == false or not playerPos or not raw.mappinPos then
        return false
    end
    local directDist = dist2D(playerPos, raw.mappinPos)
    if directDist < (isSwimming and 6.0 or 8.0) then
        return false
    end
    if (not isDriving) and (not isSwimming) and World.isPlayerIndoors() then
        return false
    end

    local wasOffRoad = (cached and cached.isOffRoad == true)
    if not raw.hasGpsPath then
        if isSwimming then
            -- Water has no navmesh GPS; allow direct 3D swim bearing even under bridges or in flooded interiors.
            return true
        end
        -- When road GPS drops out at the curb on approach while driving, stop cleanly instead of
        -- cutting across sidewalks/lots; still engage for genuine off-road driving (>= 65m, or already off-road).
        if isDriving and (not wasOffRoad) and directDist < 65.0 then
            return false
        end
        -- Do not draw a straight line through city buildings when a meta-quest has no GPS path.
        return hasOpenOffRoadCorridor(playerPos, raw.mappinPos)
    end

    local distToRoad, gpsTotalDist = measureRawRoadGap(raw.points, playerPos)
    local enterDist = isDriving and 55.0 or 28.0
    local exitDist  = isDriving and 32.0 or 16.0

    if wasOffRoad then
        if distToRoad <= exitDist then
            return false
        end
        if not hasOpenOffRoadCorridor(playerPos, raw.mappinPos) then
            return false
        end
        return (directDist > 12.0) and (gpsTotalDist > directDist * 1.30 or distToRoad > enterDist)
    end

    if distToRoad < enterDist or directDist <= 15.0 then
        return false
    end
    if not (gpsTotalDist > directDist * 1.50 or distToRoad >= 75.0) then
        return false
    end
    return hasOpenOffRoadCorridor(playerPos, raw.mappinPos)
end

local function buildOffRoad(raw, cfg, playerPos, isDriving, snapMode, swimMode)
    if not playerPos or not raw.mappinPos then return nil end
    local isSwim = (snapMode == "swim")
    local target = raw.mappinPos
    local totalDist = dist3D(playerPos, target)
    if totalDist < 2.0 then return nil end

    local queries = Game.GetSpatialQueriesSystem()
    local profile = isDriving and cfg.driving or cfg.walking
    local maxFar = Config.maxFarFade(profile, isDriving)
    local maxH = math.max(profile.maxHorizon or (isDriving and 240.0 or 60.0), maxFar)
    local baseReach = math.max(maxH + 20.0, (profile.pulseReach or 80.0) + 15.0)
    local buildWindow = isDriving and math.max(260.0, baseReach + 80.0) or math.max(90.0, baseReach + 35.0)
    local sampleStep = isDriving and 1.35 or 0.55

    local span = math.min(totalDist, buildWindow)
    local steps = math.max(2, math.floor(span / sampleStep + 0.5))
    local dx = (target.x - playerPos.x) / totalDist
    local dy = (target.y - playerPos.y) / totalDist
    local dz = (target.z - playerPos.z) / totalDist

    local maxRise = isDriving and 2.20 or 1.45
    local maxDrop = isDriving and 2.80 or 1.95
    local maxDrift = 12.0
    local swimBaseZ = playerPos.z - 0.20
    local samples = {}
    local prevSnappedZ = isSwim and nil or playerPos.z
    local cumS = 0.0

    for i = 0, steps do
        local dist = (i / steps) * span
        local qx = playerPos.x + dx * dist
        local qy = playerPos.y + dy * dist
        local qz = playerPos.z + dz * dist
        local ptZ, snappedForSmooth, isUnsnapped
        if isSwim then
            local sz, onShore = resolveSwimSampleZ(qx, qy, qz, swimBaseZ, prevSnappedZ, queries, swimMode)
            prevSnappedZ = onShore and sz or nil
            ptZ = sz
            snappedForSmooth = sz
            isUnsnapped = false
        else
            local snappedZ, didHit = World.snapGroundPoint(qx, qy, qz, prevSnappedZ, maxRise, maxDrop, queries, maxDrift)
            if didHit then
                prevSnappedZ = snappedZ
            else
                if i > 1 and samples[#samples] and samples[#samples].unsnapped then
                    prevSnappedZ = nil
                end
            end
            ptZ = didHit and snappedZ or qz
            snappedForSmooth = didHit and snappedZ or nil
            isUnsnapped = not didHit
        end
        if #samples > 0 then
            local p = samples[#samples]
            cumS = cumS + dist3D(p, { x = qx, y = qy, z = ptZ })
        end
        samples[#samples + 1] = {
            x = qx,
            y = qy,
            z = ptZ,
            rawZ = qz,
            rawSnappedZ = snappedForSmooth,
            unsnapped = isUnsnapped,
            arc = cumS,
            s = cumS,
        }
    end

    smoothSampleZRange(samples, 1, #samples, isDriving)
    local reachedDest = (totalDist <= buildWindow + 0.5)
    local lastSample = samples[#samples]
    local endTx, endTy = tangent2D(samples, #samples)
    local destPos = reachedDest
        and { x = lastSample.x, y = lastSample.y, z = lastSample.z }
        or { x = target.x, y = target.y, z = target.z }

    local maneuvers = {
        {
            kind = "dest",
            dir = "dest",
            severity = "dest",
            angle = 0.0,
            absAngle = 0.0,
            arc = reachedDest and lastSample.arc or totalDist,
            s = reachedDest and lastSample.arc or totalDist,
            pos = destPos,
            tx = endTx,
            ty = endTy,
            inTx = endTx,
            inTy = endTy,
            mappinGap = 0.0,
            mappinDz = 0.0,
            idx = #samples,
        },
    }

    local built = {
        kind = raw.kind,
        state = raw.state,
        rawVariant = raw.rawVariant or "",
        rawWidgetState = raw.rawWidgetState or "",
        color = raw.color,
        isDriving = isDriving,
        snapMode = snapMode,
        swimMode = isSwim and swimMode or nil,
        isOffRoad = true,
        samples = samples,
        maneuvers = maneuvers,
        pulseHints = {},
        baseTotalDist = reachedDest and lastSample.arc or totalDist,
        totalDist = reachedDest and lastSample.arc or totalDist,
        cachedWindowEnd = lastSample.arc,
        reachedDest = reachedDest,
        endIsPortal = false,
        mappinGap = 0.0,
        playerArc = 0.0,
        lateralDist = 0.0,
        verticalDist = 0.0,
        lastPlayerIdx = 1,
        builtPlayerPos = playerPos and { x = playerPos.x, y = playerPos.y, z = playerPos.z } or nil,
        dest = { x = target.x, y = target.y, z = target.z },
        mappinPos = raw.mappinPos,
        lastRawDest = { x = target.x, y = target.y, z = target.z },
        lastMappinPos = raw.mappinPos and { x = raw.mappinPos.x, y = raw.mappinPos.y, z = raw.mappinPos.z } or nil,
        movingTicks = 0,
        movingHoldSec = 0.0,
        isMovingTarget = false,
        routeAgeSec = 0.0,
        rawPollAge = 0.0,
        rawShiftSec = 0.0,
    }
    Route.updatePlayerProgress(built, playerPos)
    return built
end

local function carryMovingState(fresh, cached, rawDest, rawMappinPos)
    if not fresh or not cached then return end
    fresh.movingTicks = cached.movingTicks or 0
    fresh.movingHoldSec = cached.movingHoldSec or 0.0
    fresh.isMovingTarget = cached.isMovingTarget == true
    fresh.lastRawDest = { x = rawDest.x, y = rawDest.y, z = rawDest.z }
    fresh.lastMappinPos = rawMappinPos and { x = rawMappinPos.x, y = rawMappinPos.y, z = rawMappinPos.z } or nil
end

local function computeMinAhead(cfg, isDriving, isFlight)
    local profile = isDriving and cfg.driving or cfg.walking
    local maxFar = Config.maxFarFade(profile, isDriving)
    local maxH = math.max(profile.maxHorizon or (isDriving and 240.0 or 60.0), maxFar)
    local minFlight = isFlight and flightReachTarget(cfg, profile) or 0.0
    return math.max(
        maxH + (isDriving and 20.0 or 15.0),
        (profile.pulseReach or 60.0) + 10.0,
        minFlight
    )
end

-- Syncs cached world-locked route; rebuilds only on destination change, GPS recalc, mode/off-road
-- switch, or window exhaustion. Tracks moving objectives without firing "new_route" pulses.
-- swimMode: nil | "surface" | "diving"
-- Returns: route, changeEvent ("new_route" | "recalc" | nil), rebuilt (bool), err
function Route.sync(cfg, playerPos, isDriving, cached, forward2D, swimMode, raceCtx)
    local normSwim = (not isDriving) and (swimMode == "surface" or swimMode == "diving") and swimMode or nil
    local tickDt = (raceCtx and raceCtx.dt) or 0.0
    local progUpdated = false
    -- Skip marshaling FlightGuidance.GetRoute() when flying on an unchanged revision with enough window ahead.
    local skipFlightRev = nil
    local skipRawKind = nil
    if cached and cached.samples and #cached.samples >= 2 then
        if tickDt > 0.0 then
            cached.routeAgeSec = (cached.routeAgeSec or 0.0) + tickDt
            cached.rawPollAge = (cached.rawPollAge or 0.0) + tickDt
        end
        if cached.isFlight and cached.flightRevision ~= nil and (not cached.isMovingTarget)
            and cached.isDriving == isDriving then
            Route.updatePlayerProgress(cached, playerPos)
            progUpdated = true
            local minAhead = computeMinAhead(cfg, isDriving, true)
            if cached.reachedDest or ((cached.cachedWindowEnd - (cached.playerArc or 0.0)) >= minAhead) then
                skipFlightRev = cached.flightRevision
            end
        elseif tickDt > 0.0 and (not cached.isFlight) and (not cached.isOffRoad) and (not cached.isRaceTrack)
            and (not cached.isMovingTarget) and cached.isDriving == isDriving
            and cached.swimMode == normSwim and normSwim == nil
            and (cached.kind == "poi" or cached.kind == "quest")
            and (not isDriving or cached.curveSparseChords == (cfg.curveSparseChords ~= false))
            and (cached.pruneSpurs == (cfg.pruneSpurs ~= false))
            and (cached.routeAgeSec or 0.0) >= 2.5
            and (cached.rawShiftSec or 0.0) <= 0.0 then
            local rawInterval = (raceCtx.speed ~= nil and raceCtx.speed < 0.25) and 1.0 or 0.45
            if (cached.rawPollAge or 99.0) < rawInterval then
                Route.updatePlayerProgress(cached, playerPos)
                progUpdated = true
                local minAhead = computeMinAhead(cfg, isDriving, false)
                local hasWindow = cached.reachedDest or ((cached.cachedWindowEnd - (cached.playerArc or 0.0)) >= minAhead)
                local onSpline = ((cached.lateralDist or 0.0) <= (isDriving and 6.0 or 2.5))
                    and ((cached.verticalDist or 0.0) <= 3.5)
                local farFromDest = (cached.totalDist or 0.0) >= (isDriving and 30.0 or 15.0)
                if hasWindow and onSpline and farFromDest then
                    skipRawKind = cached.kind
                end
            end
        end
    end

    local raw, err
    local readQuestOnly = false
    local wantRaceTrack = isDriving and raceCtx and raceCtx.active and (cfg.raceMode == "track")
    if wantRaceTrack then
        local hasQuest = hasActiveQuestMappin()
        raw = Races.buildRaw(playerPos, forward2D, Route.colorForState("race", cfg), raceCtx.dt, raceCtx.maxCheckpoints, hasQuest)
        if not raw then
            if Races.isYieldedToQuest() then
                readQuestOnly = true
                raw, err = Route.readRaw(cfg, skipFlightRev, true, skipRawKind)
            elseif not Races.getActiveTrack() then
                raw, err = Route.readRaw(cfg, skipFlightRev, false, skipRawKind)
            end
        end
    else
        raw, err = Route.readRaw(cfg, skipFlightRev, false, skipRawKind)
    end
    if raw and raw.reuseRawCached and cached then
        local pinStep = (cached.lastMappinPos and raw.mappinPos) and dist3D(cached.lastMappinPos, raw.mappinPos) or 0.0
        local pinPresenceChanged = ((cached.lastMappinPos ~= nil) ~= (raw.mappinPos ~= nil))
        if raw.kind ~= cached.kind or pinPresenceChanged or pinStep >= 0.35 then
            raw, err = Route.readRaw(cfg, nil, readQuestOnly, nil)
            cached.rawPollAge = 0.0
        else
            cached.state = raw.state
            cached.rawVariant = raw.rawVariant or ""
            cached.rawWidgetState = raw.rawWidgetState or ""
            cached.color = raw.color
            cached.mappinPos = raw.mappinPos
            cached.movingHoldSec = math.max(0.0, (cached.movingHoldSec or 0.0) - tickDt)
            if cached.movingHoldSec <= 0.0 then
                cached.movingTicks = 0
                cached.isMovingTarget = false
            end
            if Perf.dev and Perf.dev.repro then
                Perf.dev.repro.recordRawTick(raw)
            end
            return cached, nil, false, nil
        end
    elseif cached and raw and (not raw.reuseFlightCached) and (not raw.isRaceTrack) then
        cached.rawPollAge = 0.0
    end
    if Perf.dev and Perf.dev.repro then
        Perf.dev.repro.recordRawTick(raw)
    end
    if not raw then
        return nil, nil, false, err
    end

    local isSwimming = (not raw.isFlight) and (normSwim ~= nil)
    local snapMode = raw.isFlight and "flight" or (isSwimming and "swim" or "ground")
    local useOffRoad = shouldUseOffRoad(raw, cfg, playerPos, isDriving, cached, isSwimming)
    if (not useOffRoad) and (not raw.hasGpsPath) then
        return nil, nil, false, err
    end

    local rawDest = raw.reuseFlightCached and (cached and cached.dest) or ((useOffRoad or raw.isRaceTrack) and raw.mappinPos or raw.points[#raw.points])
    if not rawDest then
        return nil, nil, false, err
    end

    if cached and cached.samples and #cached.samples >= 2 then
        -- Keep color/state live for Colors tab edits.
        cached.state = raw.state
        cached.rawVariant = raw.rawVariant or ""
        cached.rawWidgetState = raw.rawWidgetState or ""
        cached.color = raw.color
        cached.mappinPos = raw.mappinPos
        if not progUpdated then
            Route.updatePlayerProgress(cached, playerPos)
        end

        -- Separate waypoint teleports (> 45m/tick or kind switch) from moving targets (0.35..45m/tick).
        local prevDest = cached.lastRawDest or cached.dest
        local destStep = dist3D(prevDest, rawDest)
        local pinStep = (cached.lastMappinPos and raw.mappinPos) and dist3D(cached.lastMappinPos, raw.mappinPos) or 0.0
        local maxStep = math.max(destStep, pinStep)

        if cached.lastRawDest then
            cached.lastRawDest.x, cached.lastRawDest.y, cached.lastRawDest.z = rawDest.x, rawDest.y, rawDest.z
        else
            cached.lastRawDest = { x = rawDest.x, y = rawDest.y, z = rawDest.z }
        end
        if raw.mappinPos then
            if cached.lastMappinPos then
                cached.lastMappinPos.x, cached.lastMappinPos.y, cached.lastMappinPos.z = raw.mappinPos.x, raw.mappinPos.y, raw.mappinPos.z
            else
                cached.lastMappinPos = { x = raw.mappinPos.x, y = raw.mappinPos.y, z = raw.mappinPos.z }
            end
        else
            cached.lastMappinPos = nil
        end

        local flightChanged = ((cached.isFlight == true) ~= (raw.isFlight == true))
        local kindChanged = (cached.kind ~= raw.kind) or (cached.raceTrackId ~= raw.raceTrackId)
        local trackStep = flightChanged and pinStep or maxStep
        local teleported = (trackStep > 45.0)
        local canReuseSnap = (not useOffRoad) and (not flightChanged)
            and (cached.isDriving == isDriving) and (cached.swimMode == normSwim)
            and (not cached.isOffRoad) and (cached.snapMode == snapMode)
        if kindChanged or teleported then
            if raw.reuseFlightCached then
                raw, err = Route.readRaw(cfg, nil)
                if not raw or not raw.hasGpsPath then return nil, nil, false, err end
            end
            local reuseSamples = canReuseSnap and cached.samples or nil
            local reuseStart = canReuseSnap and cached.lastPlayerIdx or nil
            local fresh = useOffRoad and buildOffRoad(raw, cfg, playerPos, isDriving, snapMode, normSwim) or buildFresh(raw, cfg, playerPos, isDriving, forward2D, snapMode, normSwim, reuseSamples, reuseStart)
            return fresh, "new_route", true, nil
        end

        if trackStep >= 0.35 then
            cached.movingTicks = (cached.movingTicks or 0) + 1
            cached.movingHoldSec = 3.5
            if cached.movingTicks >= 2 then
                cached.isMovingTarget = true
            end
        else
            cached.movingHoldSec = math.max(0.0, (cached.movingHoldSec or 0.0) - (tickDt > 0.0 and tickDt or 0.15))
            if cached.movingHoldSec <= 0.0 then
                cached.movingTicks = 0
                cached.isMovingTarget = false
            end
        end

        local destDrift = dist3D(cached.dest, rawDest)
        if (not flightChanged) and (not cached.isMovingTarget) and destDrift > 10.0 then
            -- Treat moderate smooth drift as a moving target instead of firing a "new_route" pulse.
            if maxStep >= 0.35 and destDrift <= 45.0 then
                cached.isMovingTarget = true
                cached.movingHoldSec = 3.5
            else
                local reuseSamples = canReuseSnap and cached.samples or nil
                local reuseStart = canReuseSnap and cached.lastPlayerIdx or nil
                local fresh = useOffRoad and buildOffRoad(raw, cfg, playerPos, isDriving, snapMode, normSwim) or buildFresh(raw, cfg, playerPos, isDriving, forward2D, snapMode, normSwim, reuseSamples, reuseStart)
                return fresh, "new_route", true, nil
            end
        end

        local offRoadChanged = ((cached.isOffRoad == true) ~= useOffRoad)
        local flightRevChanged = (raw.isFlight == true) and (not flightChanged)
            and (raw.flightRevision ~= nil) and (cached.flightRevision ~= raw.flightRevision)
        local modeChanged = (cached.isDriving ~= isDriving)
        local swimChanged = (cached.swimMode ~= normSwim)
        local swimDepthChanged = isSwimming and playerPos and cached.builtPlayerPos
            and (math.abs(playerPos.z - cached.builtPlayerPos.z) > 1.2)
        local routeOptsChanged = (not useOffRoad) and (not raw.isFlight) and (
            (isDriving and cached.curveSparseChords ~= (cfg.curveSparseChords ~= false))
            or (cached.pruneSpurs ~= (cfg.pruneSpurs ~= false))
        )
        local lateralThresh = useOffRoad and (isDriving and 12.0 or 5.0) or (isDriving and 18.0 or 7.0)
        local movedSinceBuild = (not playerPos) or (not cached.builtPlayerPos)
            or (dist3D(playerPos, cached.builtPlayerPos) >= (isDriving and 12.0 or 3.5))
        local strayedOff = (not raw.isFlight) and movedSinceBuild
            and ((cached.lateralDist > lateralThresh) or ((cached.verticalDist or 0.0) > 5.5))
        local minAhead = computeMinAhead(cfg, isDriving, raw.isFlight == true)
        local needMoreWindow = (not cached.reachedDest) and ((cached.cachedWindowEnd - cached.playerArc) < minAhead)

        -- Refresh moving targets silently once endpoint drifts > 65m or spline runs out.
        local movingTargetRefresh = cached.isMovingTarget and (destDrift > 65.0 or (cached.totalDist < 15.0 and destDrift > 20.0))

        -- Compare raw.points ahead of playerPos against cached.rawPoints so sidewalk <-> lane swaps
        -- (4-9m) rebuild silently while "recalc" chimes stay gated on street-level reroutes.
        local rawShiftDetected = false
        local recalcDetected = false
        local minProbeTotal = isDriving and 10.0 or 5.0
        local useRawProbe = (not useOffRoad) and (not raw.isRaceTrack) and (not cached.isMovingTarget) and not offRoadChanged and not flightChanged and not modeChanged and not swimChanged and not strayedOff
            and ((not raw.isFlight) or raw.flightRevision == nil)
        if useRawProbe and cached.totalDist > minProbeTotal and cached.rawPoints and #cached.rawPoints >= 2 then
            local nearDist = isDriving
                and math.max(6.0, math.min(15.0, cached.totalDist * 0.45))
                or math.max(3.5, math.min(8.0, cached.totalDist * 0.45))
            local farDist = nil
            if isDriving and cached.totalDist > 22.0 then
                farDist = 35.0
            elseif (not isDriving) and cached.totalDist > 12.0 then
                farDist = 18.0
            end

            local maxHoriz, maxDz = 0.0, 0.0
            local probe = sampleRawAheadOfPlayer(raw.points, playerPos, nearDist, rawProbeBuf)
            if probe then
                maxHoriz, maxDz = minDistToPolyline(probe, cached.rawPoints)
            end
            if farDist then
                probe = sampleRawAheadOfPlayer(raw.points, playerPos, farDist, rawProbeBuf)
                if probe then
                    local h, z = minDistToPolyline(probe, cached.rawPoints)
                    if h > maxHoriz then maxHoriz = h end
                    if z > maxDz then maxDz = z end
                end
            end

            rawShiftDetected = (maxHoriz > (isDriving and 4.2 or 1.8)) or (maxDz > (isDriving and 4.2 or 2.8))
            recalcDetected = (maxHoriz > (isDriving and 12.0 or 5.5)) or (maxDz > (isDriving and 7.0 or 4.5))
        end

        -- While driving squarely on the cached road, require transient GPSSystem shifts
        -- (overpass ramp / side-street flickers) to persist for ~0.60s unless the
        -- new raw path snapped noticeably closer to the vehicle (mount sidewalk -> road settle).
        if isDriving and (rawShiftDetected or recalcDetected) then
            local rawPlayerH = (playerPos and raw.points and #raw.points >= 2)
                and minDistToPolyline(playerPos, raw.points) or math.huge
            local snappedCloser = (rawPlayerH + 1.5) < (cached.lateralDist or 0.0)
            if (not snappedCloser) and (cached.lateralDist or 0.0) <= 8.0 then
                cached.rawShiftSec = (cached.rawShiftSec or 0.0) + (tickDt > 0.0 and tickDt or 0.15)
                if cached.rawShiftSec < 0.59 then
                    rawShiftDetected = false
                    recalcDetected = false
                end
            else
                cached.rawShiftSec = 0.0
            end
        elseif not (rawShiftDetected or recalcDetected) then
            cached.rawShiftSec = 0.0
        end

        if not offRoadChanged and not flightChanged and not flightRevChanged and not modeChanged and not swimChanged and not swimDepthChanged and not routeOptsChanged and not strayedOff and not needMoreWindow and not rawShiftDetected and not recalcDetected and not movingTargetRefresh then
            return cached, nil, false, nil
        end

        if raw.reuseFlightCached then
            raw, err = Route.readRaw(cfg, nil)
            if not raw or not raw.hasGpsPath then return nil, nil, false, err end
            rawDest = useOffRoad and raw.mappinPos or raw.points[#raw.points]
        end
        local canReuseSnap = (not useOffRoad) and (not offRoadChanged) and (not flightChanged)
            and (not modeChanged) and (not swimChanged) and (not cached.isOffRoad)
            and (cached.snapMode == snapMode)
        local reuseSamples = canReuseSnap and cached.samples or nil
        local reuseStart = canReuseSnap and cached.lastPlayerIdx or nil
        local fresh = useOffRoad and buildOffRoad(raw, cfg, playerPos, isDriving, snapMode, normSwim) or buildFresh(raw, cfg, playerPos, isDriving, forward2D, snapMode, normSwim, reuseSamples, reuseStart)
        carryMovingState(fresh, cached, rawDest, raw.mappinPos)
        if not useOffRoad and not offRoadChanged and not flightChanged and not swimChanged then
            preserveLockedManeuvers(fresh, cached, isDriving)
        end
        -- Suppress recalc pulses while silently updating a moving objective, swim transition/depth, or flight transition.
        local ev = (not cached.isMovingTarget) and (not raw.isFlight) and (not raw.isRaceTrack) and (not flightChanged) and (not swimChanged) and (not swimDepthChanged)
            and (recalcDetected or strayedOff or offRoadChanged) and "recalc" or nil
        return fresh, ev, true, nil
    end

    local fresh = useOffRoad and buildOffRoad(raw, cfg, playerPos, isDriving, snapMode, normSwim) or buildFresh(raw, cfg, playerPos, isDriving, forward2D, snapMode, normSwim)
    return fresh, "new_route", true, nil
end

-- Returns true when a route rebuild visibly moves the spline within horizon (skips imperceptible
-- far-window extensions so they do not waste double draw ops on an invisible cross-fade).
function Route.shouldCrossFade(oldRoute, newRoute, changeEvent, horizon, cfg)
    if cfg and cfg.recalcCrossFade == false then return false end
    if not oldRoute or not newRoute then return false end
    local oldS = oldRoute.samples
    local newS = newRoute.samples
    if not oldS or #oldS < 2 or not newS or #newS < 2 then return false end
    if changeEvent == "new_route" or ((oldRoute.isFlight == true) ~= (newRoute.isFlight == true)) then
        return true
    end

    local isFlight = (newRoute.isFlight == true)
    local isDriving = (newRoute.isDriving == true)
    local checkH = isFlight and 260.0 or (isDriving and 150.0 or 45.0)
    if horizon and horizon > 20.0 then
        checkH = math.min(checkH, horizon)
    end
    local minS = math.max(0.0, oldS[1].s or 0.0, newS[1].s or 0.0)
    local maxS = math.min(checkH, oldS[#oldS].s or 0.0, newS[#newS].s or 0.0)
    if (maxS - minS) < 4.0 then return true end
    local steps = 10
    for k = 0, steps do
        local s = minS + (maxS - minS) * (k / steps)
        local ox, oy, oz = sampleCoordsAtS(oldS, s)
        local nx, ny, nz = sampleCoordsAtS(newS, s)
        if ox and nx then
            local dx, dy, dz = ox - nx, oy - ny, oz - nz
            if (dx * dx + dy * dy + dz * dz) >= 0.04 then -- >= 0.20m
                return true
            end
        end
    end
    return false
end

return Route

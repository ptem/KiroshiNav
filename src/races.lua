-- Street race track tracking and optional Codeware vanilla chevron toggling.

local TRACKS = require("race_data")

local Races = {}
Races.TRACKS = TRACKS

-- Precompute counts, cumulative 3D arc lengths, endpoints, and cached variant tags once at load.
for _, tr in ipairs(TRACKS) do
    local p = tr.pts
    local n = math.floor(#p / 3)
    local arc = { 0.0 }
    local acc = 0.0
    for i = 2, n do
        local j = (i - 1) * 3
        local dx = p[j + 1] - p[j - 2]
        local dy = p[j + 2] - p[j - 1]
        local dz = p[j + 3] - p[j]
        acc = acc + math.sqrt(dx * dx + dy * dy + dz * dz)
        arc[i] = acc
    end
    tr.count = n
    tr.arc = arc
    tr.totalLen = acc
    tr.startPos = { x = p[1], y = p[2], z = p[3] }
    local last = (n - 1) * 3
    tr.finishPos = { x = p[last + 1], y = p[last + 2], z = p[last + 3] }
    tr.rawVariant = "RaceTrack:" .. tr.id
end

local activeTrack = nil
local hiddenTrack = nil
local cursorIdx = 1
local offTrackSec = 0.0
local yieldedToQuest = false
local rawPtsPool = {}
local rawPtsBuf = {}
local lastOutN = 0
local rawResBuf = {
    points = rawPtsBuf,
    hasGpsPath = true,
    kind = "race",
    state = "race",
    isRaceTrack = true,
}

-- Projects pos onto track segments in [loIdx, hiIdx], weighting vertical error (2.5x) so
-- overpasses and figure-8 bridges (City Center) do not steal the match from the active deck.
local function findBestInRange(tr, pos, loIdx, hiIdx, forward2D)
    local p = tr.pts
    loIdx = math.max(1, loIdx)
    hiIdx = math.min(tr.count - 1, hiIdx)

    local fx, fy = nil, nil
    if forward2D then
        local fLen = math.sqrt(forward2D.x * forward2D.x + forward2D.y * forward2D.y)
        if fLen > 1e-4 then
            fx, fy = forward2D.x / fLen, forward2D.y / fLen
        end
    end

    local bestScore, bestHoriz, bestIdx = math.huge, math.huge, loIdx
    for i = loIdx, hiIdx do
        local a = (i - 1) * 3
        local b = i * 3
        local ax, ay, az = p[a + 1], p[a + 2], p[a + 3]
        local bx, by, bz = p[b + 1], p[b + 2], p[b + 3]
        local dx, dy = bx - ax, by - ay
        local l2 = dx * dx + dy * dy
        local t = 0.0
        if l2 > 1e-4 then
            t = ((pos.x - ax) * dx + (pos.y - ay) * dy) / l2
            if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
        end
        local hx = pos.x - (ax + dx * t)
        local hy = pos.y - (ay + dy * t)
        local hDist = math.sqrt(hx * hx + hy * hy)
        local score = hDist + math.abs(pos.z - (az + (bz - az) * t)) * 2.5
        if fx and l2 > 1e-4 then
            local dot = (dx * fx + dy * fy) / math.sqrt(l2)
            if dot < -0.25 then
                score = score + 25.0
            end
        end
        if score < bestScore then
            bestScore = score
            bestHoriz = hDist
            bestIdx = i
        end
    end
    return bestIdx, bestHoriz, bestScore
end

-- Finds the closest track on initial race entry (preferring matching checkpoint count when known).
local function acquireTrack(pos, forward2D, hudMaxCheckpoints)
    local bestTr, bestIdx, bestHoriz, bestScore = nil, 1, math.huge, math.huge
    for _, tr in ipairs(TRACKS) do
        local idx, horiz, score = findBestInRange(tr, pos, 1, tr.count - 1, forward2D)
        if hudMaxCheckpoints and hudMaxCheckpoints > 0 and math.abs(tr.checkpoints - hudMaxCheckpoints) <= 2 then
            score = score - 15.0
        end
        if score < bestScore then
            bestScore, bestTr, bestIdx, bestHoriz = score, tr, idx, horiz
        end
    end
    if bestTr and bestHoriz <= 110.0 and bestScore <= 125.0 then
        return bestTr, bestIdx
    end
    return nil, 1
end

local function callGetWorldStateSystem()
    return Game.GetWorldStateSystem()
end

local function getWorldStateSystem()
    if not (Game and Game.GetWorldStateSystem and CreateNodeRef) then
        return nil
    end
    local ok, ws = pcall(callGetWorldStateSystem)
    if not ok or not ws then return nil end
    if IsDefined and not IsDefined(ws) then return nil end
    if ws.IsReady then
        local okR, ready = pcall(ws.IsReady, ws)
        if okR and ready == false then return nil end
    end
    return ws
end

local function toggleTrackChevronsInner(ws, ch, visible)
    local pre, suf = ch.pre, ch.suf
    if ch.hasBase then
        ws:ToggleNode(CreateNodeRef(pre .. suf), visible)
    end
    for i = ch.minIdx, ch.maxIdx do
        ws:ToggleNode(CreateNodeRef(string.format("%s_%03d%s", pre, i, suf)), visible)
    end
    return true
end

local function setTrackChevronsVisible(tr, visible)
    if not tr or not tr.chevrons then return false end
    local ws = getWorldStateSystem()
    if not ws or not ws.ToggleNode then return false end
    return pcall(toggleTrackChevronsInner, ws, tr.chevrons, visible) == true
end

function Races.restoreVanillaChevrons()
    if not hiddenTrack then return end
    local tr = hiddenTrack
    hiddenTrack = nil
    setTrackChevronsVisible(tr, true)
end

function Races.syncVanillaChevrons(shouldHide)
    if not (shouldHide and activeTrack) then
        Races.restoreVanillaChevrons()
        return false
    end
    if hiddenTrack == activeTrack then
        return true
    end
    Races.restoreVanillaChevrons()
    if setTrackChevronsVisible(activeTrack, false) then
        hiddenTrack = activeTrack
        return true
    end
    return false
end

function Races.getHiddenChevronTrackId()
    return hiddenTrack and hiddenTrack.id or nil
end

function Races.reset()
    Races.restoreVanillaChevrons()
    activeTrack = nil
    cursorIdx = 1
    offTrackSec = 0.0
    yieldedToQuest = false
end

function Races.getActiveTrack()
    return activeTrack
end

function Races.isYieldedToQuest()
    return yieldedToQuest
end

-- Advances track tracking and returns a Route-compatible raw table covering ~900m ahead
-- (with mappinPos fixed to the finish line). Returns nil on a quest detour (e.g. chasing
-- Sampson in The Big Race) or when no vanilla track matches.
function Races.buildRaw(playerPos, forward2D, colorRgb, dt, hudMaxCheckpoints, hasQuestMappin)
    if not playerPos then return nil end

    if not activeTrack then
        local tr, idx = acquireTrack(playerPos, forward2D, hudMaxCheckpoints)
        if not tr then return nil end
        activeTrack = tr
        cursorIdx = idx
        offTrackSec = 0.0
        yieldedToQuest = false
    else
        -- Search a monotonic local window (-80m .. +450m) around cursorIdx so overpasses stay locked.
        local arc = activeTrack.arc
        local curArc = arc[cursorIdx]
        local lo, hi = cursorIdx, cursorIdx
        while lo > 1 and (curArc - arc[lo]) < 80.0 do
            lo = lo - 1
        end
        while hi < activeTrack.count - 1 and (arc[hi] - curArc) < 450.0 do
            hi = hi + 1
        end

        local idx, horiz = findBestInRange(activeTrack, playerPos, lo, hi, nil)
        if horiz <= 120.0 then
            cursorIdx = idx
            offTrackSec = 0.0
        else
            offTrackSec = offTrackSec + (dt or 0.15)
            if offTrackSec >= 1.0 then
                -- Full-track recovery after respawn or questGoBackToRace teleport.
                local fullIdx, fullHoriz = findBestInRange(activeTrack, playerPos, 1, activeTrack.count - 1, forward2D)
                if fullHoriz <= 90.0 then
                    cursorIdx = fullIdx
                    horiz = fullHoriz
                    offTrackSec = 0.0
                end
            end
        end

        -- Yield to active quest GPS if the player peels off-track toward a scripted objective.
        if hasQuestMappin then
            if yieldedToQuest then
                if horiz > 45.0 then return nil end
                yieldedToQuest = false
            elseif horiz > 65.0 then
                yieldedToQuest = true
                return nil
            end
        else
            yieldedToQuest = false
        end
    end

    -- Slice a rolling ~900m polyline window ahead so anchorToPlayer stays on the active deck.
    local tr = activeTrack
    local p = tr.pts
    local startIdx = math.max(1, cursorIdx - 1)
    local startArc = tr.arc[startIdx]
    local endIdx = startIdx + 1
    while endIdx < tr.count and (tr.arc[endIdx] - startArc) < 900.0 do
        endIdx = endIdx + 1
    end

    local outN = 0
    for i = startIdx, endIdx do
        local j = (i - 1) * 3
        outN = outN + 1
        local slot = rawPtsPool[outN]
        if not slot then
            slot = { x = p[j + 1], y = p[j + 2], z = p[j + 3] }
            rawPtsPool[outN] = slot
        else
            slot.x, slot.y, slot.z = p[j + 1], p[j + 2], p[j + 3]
        end
        rawPtsBuf[outN] = slot
    end
    for i = outN + 1, lastOutN do
        rawPtsBuf[i] = nil
    end
    lastOutN = outN

    rawResBuf.rawVariant = tr.rawVariant
    rawResBuf.rawWidgetState = tr.name
    rawResBuf.color = colorRgb
    rawResBuf.mappinPos = tr.finishPos
    rawResBuf.raceTrackId = tr.id
    rawResBuf.raceReachedFinish = (endIdx == tr.count)
    rawResBuf.raceRemainingDist = math.max(0.0, tr.totalLen - startArc)
    return rawResBuf
end

return Races

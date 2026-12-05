local World = require("world")
local Perf = require("perf")

local Audio = {}

local EMITTER_PREFIX = "kiroshinav_pip_"
local EMITTER_SLOTS = 32
local SOUND_NAME = "kiroshinav_chip_osc2"
local MANIFEST_REL = "red4ext/plugins/AudioXL/sounds/KiroshiNav/sounds.json"
local WAV_REL = "red4ext/plugins/AudioXL/sounds/KiroshiNav/chip_osc.wav"
local REVERB_BUS = "revb_exterior_slight_echo_large"

-- AudioXL / Wwise auxiliary reverb buses selected by acoustic environment.
local REVERB_ENVS = {
    cabin         = { bus = "revb_indoor_car_common",             mult = 0.60, label = "car cabin" },
    room_small    = { bus = "revb_interior_default_small__small", mult = 0.65, label = "small room" },
    room_medium   = { bus = "revb_interior_room_medium__small",   mult = 0.80, label = "medium room" },
    room_large    = { bus = "revb_interior_room_large__medium",   mult = 1.00, label = "large interior" },
    tunnel        = { bus = "revb_interior_boomy_medium",         mult = 1.05, label = "tunnel/garage" },
    street_tight  = { bus = "revb_exterior_slight_echo_medium",   mult = 0.90, label = "urban street" },
    exterior_open = { bus = "revb_exterior_slight_echo_large",    mult = 1.00, label = "open exterior" },
}
local lastReverbEnv = REVERB_ENVS.exterior_open

Audio.NOTE_NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }

-- Harmony voicings layered per pip: list of { centsOffset, gainWeight }
Audio.HARMONY_KEYS = { "none", "fifth", "octave", "major", "minor", "sus2", "sus4" }
Audio.HARMONY_LABELS = {
    "Off (Unison)",
    "Fifth (+P5)",
    "Octave (+Oct)",
    "Major Triad (+M3 +P5)",
    "Minor Triad (+m3 +P5)",
    "Sus2 (+M2 +P5)",
    "Sus4 (+P4 +P5)",
}
local HARMONY_VOICES = {
    none   = { { 0, 1.00 } },
    fifth  = { { 0, 0.86 }, { 700, 0.50 } },
    octave = { { 0, 0.86 }, { 1200, 0.44 } },
    major  = { { 0, 0.78 }, { 400, 0.44 }, { 700, 0.46 } },
    minor  = { { 0, 0.78 }, { 300, 0.44 }, { 700, 0.46 } },
    sus2   = { { 0, 0.78 }, { 200, 0.42 }, { 700, 0.48 } },
    sus4   = { { 0, 0.78 }, { 500, 0.42 }, { 700, 0.48 } },
}

Audio.HARMONY_MODE_KEYS = { "chord", "strum", "arp" }
Audio.HARMONY_MODE_LABELS = {
    "Chord (Stacked)",
    "Strum (Rolled)",
    "Arp (Fast Cycle)",
}

-- Base chord tones traced across cue segments (in cents relative to the cue's Root Note + Octave)
Audio.MELODY_KEYS = {
    "same",
    "fifth_2", "fourth_2", "octave_2", "tritone_2",
    "power_3", "resolve_3", "major_3", "minor_3", "sus2_3", "sus4_3", "dim_3", "aug_3",
}
Audio.MELODY_LABELS = {
    "Same Note (Unison)",
    "Fifth (1-5)",
    "Fourth (1-4)",
    "Octave (1-8)",
    "Tritone (1-b5)",
    "Power Triad (1-5-8)",
    "Resolve (3-5-8)",
    "Major Triad (1-3-5)",
    "Minor Triad (1-m3-5)",
    "Sus2 Triad (1-2-5)",
    "Sus4 Triad (1-4-5)",
    "Diminished Triad (1-m3-b5)",
    "Augmented Triad (1-3-#5)",
}
Audio.MELODY_SHORT = {
    same = "Unison",
    fifth_2 = "1-5",
    fourth_2 = "1-4",
    octave_2 = "1-8",
    tritone_2 = "1-b5",
    power_3 = "1-5-8",
    resolve_3 = "3-5-8",
    major_3 = "Maj",
    minor_3 = "Min",
    sus2_3 = "Sus2",
    sus4_3 = "Sus4",
    dim_3 = "Dim",
    aug_3 = "Aug",
}
local MELODY_NOTES = {
    same      = { 0 },
    fifth_2   = { 0, 700 },
    fourth_2  = { 0, 500 },
    octave_2  = { 0, 1200 },
    tritone_2 = { 0, 600 },
    power_3   = { 0, 700, 1200 },
    resolve_3 = { 400, 700, 1200 },
    major_3   = { 0, 400, 700 },
    minor_3   = { 0, 300, 700 },
    sus2_3    = { 0, 200, 700 },
    sus4_3    = { 0, 500, 700 },
    dim_3     = { 0, 300, 600 },
    aug_3     = { 0, 400, 800 },
}

-- Optional 4th chord tone appended for 4-segment S-Bends (and optional 4-note Arrival)
Audio.EXTRA_TONE_KEYS = { "oct", "maj7", "min7", "maj6", "min6", "add9", "p11", "p12" }
Audio.EXTRA_TONE_LABELS = {
    "Octave (+8)",
    "Major 7th (+M7)",
    "Minor 7th (+b7)",
    "Major 6th (+6)",
    "Minor 6th (+b6)",
    "Major 9th (+9)",
    "Eleventh (+11)",
    "Twelfth (+P5+8)",
}
Audio.EXTRA_TONE_SHORT = {
    none = "",
    oct  = "+8",
    maj7 = "+M7",
    min7 = "+b7",
    maj6 = "+6",
    min6 = "+b6",
    add9 = "+9",
    p11  = "+11",
    p12  = "+12",
}
local EXTRA_TONE_CENTS = {
    oct  = 1200,
    maj7 = 1100,
    min7 = 1000,
    maj6 = 900,
    min6 = 800,
    add9 = 1400,
    p11  = 1700,
    p12  = 1900,
}

-- Maps chord tones (plus optional 4th note) onto segCount segments without inventing extra octaves.
local function resolveSegmentNotes(melodyKey, direction, segCount, extraToneKey)
    local src = MELODY_NOTES[melodyKey or "power_3"] or MELODY_NOTES.power_3
    local n = #src
    local out = {}
    if n <= 1 then
        for i = 1, segCount do out[i] = src[1] or 0 end
        return out
    end

    local pool = {}
    for i = 1, n do pool[i] = src[i] end

    local extraCents = extraToneKey and EXTRA_TONE_CENTS[extraToneKey] or nil
    if segCount == 4 and extraCents ~= nil then
        pool[#pool + 1] = extraCents
        table.sort(pool)
    end

    if direction == "down" then
        for i = 1, math.floor(#pool / 2) do
            local j = #pool - i + 1
            pool[i], pool[j] = pool[j], pool[i]
        end
    end

    local m = #pool
    if m == segCount then
        out = pool
    elseif m < segCount then
        -- Hold the final chord tone across remaining segments instead of adding an octave.
        for i = 1, segCount do
            out[i] = pool[math.min(i, m)]
        end
    else
        if segCount == 2 then
            out[1] = pool[1]
            out[2] = pool[m]
        else
            for i = 1, segCount do
                local idx = math.floor((i - 1) * (m - 1) / math.max(1, segCount - 1) + 0.5) + 1
                out[i] = pool[idx]
            end
        end
    end
    return out
end

local chimedTurns = {} -- ring of recently-chimed turn anchors {x, y, z, at}
local arrivedChimedDest = nil
local lastTurnChimeAt = -100.0
local lastUTurnChimeAt = -100.0
local lastArriveChimeAt = -100.0
local axlChecked = false
local axlReady = false
local axlStatus = "checking..."
local nextSlot = 0

-- Active 3D cascading pip sequences (polyphonic up to 4 concurrent cues) + live ADSR voice pool
local activeTraces = {}
local activeVoices = {}

local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

local function getBasePitchCents(cueCfg)
    local note = clamp(math.floor((cueCfg.note == nil and 1 or cueCfg.note) + 0.5), 0, 11)
    local oct = clamp(math.floor((cueCfg.octave == nil and 4 or cueCfg.octave) + 0.5), 1, 7)
    -- chip_osc.wav is tuned to concert C4 (261.63 Hz).
    return note * 100.0 + (oct - 4) * 1200.0
end

function Audio.readADSR(cueCfg)
    local c = cueCfg or {}
    local atk      = clamp(c.attack   == nil and 0.000 or c.attack,   0.000, 0.25)
    local peakHold = clamp(c.peakHold == nil and 0.035 or c.peakHold, 0.035, 0.30)
    local dec      = clamp(c.decay    == nil and 0.080 or c.decay,    0.000, 0.50)
    local sus      = clamp(c.sustain  == nil and 0.65  or c.sustain,  0.000, 1.00)
    local hold     = clamp(c.hold     == nil and 0.070 or c.hold,     0.010, 0.50)
    local rel      = clamp(c.release  == nil and 0.240 or c.release,  0.020, 1.00)
    return {
        attack     = atk,
        peakHold   = peakHold,
        decay      = dec,
        sustain    = sus,
        hold       = hold,
        release    = rel,
        useDecay   = (sus < 0.99) and (dec > 0.001),
        decayStart = atk + peakHold,
    }
end

local readADSR = Audio.readADSR

-- Evaluates the AHDSR envelope [0..1] at time t (seconds) for both DSP and UI preview.
function Audio.evalEnvelope(adsr, t, holdMult, relMult)
    local hm = holdMult or 1.0
    local rm = relMult or 1.0
    local useDecay = (adsr.sustain < 0.99) and (adsr.decay > 0.001)
    local decayStart = adsr.attack + adsr.peakHold
    local gate = decayStart + (useDecay and adsr.decay or 0.0) + adsr.hold * hm
    local rDur = clamp(adsr.release * rm, 0.02, 1.4)
    local endT = gate + rDur
    local sLvl = useDecay and adsr.sustain or 1.0
    if t < 0.0 or t > endT then return 0.0 end
    if adsr.attack > 0.001 and t < adsr.attack then
        local u = t / adsr.attack
        return 1.0 - (1.0 - u) * (1.0 - u)
    end
    if t < decayStart then
        return 1.0
    end
    if useDecay and t < decayStart + adsr.decay then
        local u = (t - decayStart) / adsr.decay
        local e = 1.0 - (1.0 - u) * (1.0 - u)
        return 1.0 + (adsr.sustain - 1.0) * e
    end
    if t < gate then
        return sLvl
    end
    local u = clamp((t - gate) / rDur, 0.0, 1.0)
    local e = 1.0 - (1.0 - u) * (1.0 - u)
    return sLvl * (1.0 - e)
end

local function dist3D(a, b)
    local dx = b.x - a.x
    local dy = b.y - a.y
    local dz = b.z - a.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- Static pcall helpers (avoids per-call FNEW closures across AudioXL voice polling and setup).
local function callGetAudioXL()
    return Game.GetScriptableSystemsContainer():Get("AudioXL.AudioXLLua")
end

local function callAxlHas(axl)
    return axl:Has(SOUND_NAME)
end

local function callLoadManifest()
    if AudioXLNative and AudioXLNative.LoadManifest then
        AudioXLNative.LoadManifest(MANIFEST_REL)
    end
end

local function callRegisterSoundEx()
    if AudioXLNative and AudioXLNative.RegisterSoundEx then
        AudioXLNative.RegisterSoundEx(
            CName.new(SOUND_NAME),
            CName.new("mod_sfx_occlusion"),
            WAV_REL,
            1.0, 0.0, 0.0,
            true, 0.0, 0.0, 0.0, 0.0, 1.0, false
        )
    end
end

local function callGetPlayer()
    return Game and Game.GetPlayer and Game.GetPlayer() or nil
end

local function callGetMountedVehicle(player)
    return player:GetMountedVehicle()
end

local function callIsBike(veh)
    return veh:IsA("vehicleBikeBaseObject")
end

local function callGetWorldPos(player)
    return player:GetWorldPosition()
end

local function callGetSpatialQueries()
    return Game and Game.GetSpatialQueriesSystem and Game.GetSpatialQueriesSystem() or nil
end

local function callPlayEmitterVoice(axl, emName, x, y, z, occlusionOn, busName, dynRev, lpHz, peakGain, fadeIn, vPitch)
    if not axl:HasEmitter(emName) then
        axl:CreateEmitter(emName, x, y, z)
    else
        axl:MoveEmitter(emName, x, y, z)
    end
    axl:SetEmitterSpatial(emName, true)
    axl:SetEmitterOcclusion(emName, occlusionOn == true, 1200.0, 0.40, 0.08)
    axl:SetEmitterReverb(emName, busName, dynRev)
    axl:SetEmitterFilter(emName, lpHz, 70.0)
    if axl.PlayVoice then
        return axl:PlayVoice(SOUND_NAME, emName, peakGain, 0.0, fadeIn, vPitch, 0.0, 0.0, true, 0.0)
    end
    axl:PlayOn(emName, SOUND_NAME, peakGain, 0.0, fadeIn, vPitch, 0.0, 0.0, true, 0.0)
    return true
end

local function callStopVoiceOrEmitter(av, axl, fo)
    if av.voice and av.voice.Stop then
        av.voice:Stop(fo)
    elseif axl then
        axl:StopOn(av.emName, SOUND_NAME, fo)
    end
end

local function callSweepAllEmitters(axl, fo)
    for i = 1, EMITTER_SLOTS do
        local emName = EMITTER_PREFIX .. tostring(i)
        if axl:HasEmitter(emName) then
            axl:StopOn(emName, SOUND_NAME, fo)
        end
    end
end

local function callVoicePosition(voice)
    return voice:Position()
end

local function callVoiceSetGain(voice, gain, dur)
    voice:SetGain(gain, dur)
end

local function callVoiceSetPitch(voice, pitch)
    voice:SetPitch(pitch, 0.0)
end

local function getAudioXL()
    local ok, sys = pcall(callGetAudioXL)
    if ok and sys then return sys end
    return nil
end

-- Checks AudioXL availability and loads the sound manifest if not yet registered.
function Audio.ensureTracerReady(forceRecheck)
    if axlChecked and not forceRecheck then
        return axlReady
    end
    axlChecked = true
    axlReady = false

    local axl = getAudioXL()
    if not axl then
        axlStatus = "AudioXL not detected (install AudioXL 0.10+)"
        return false
    end

    local okHas, hasSound = pcall(callAxlHas, axl)
    if not (okHas and hasSound) then
        pcall(callLoadManifest)
        okHas, hasSound = pcall(callAxlHas, axl)
        if not (okHas and hasSound) then
            pcall(callRegisterSoundEx)
            okHas, hasSound = pcall(callAxlHas, axl)
        end
    end

    if okHas and hasSound then
        axlReady = true
        axlStatus = "AudioXL 3D Chiptune Synth: Ready"
        return true
    end

    axlStatus = "AudioXL ready, restart game once to load KiroshiNav/sounds.json"
    return false
end

function Audio.getTracerStatus()
    if not axlChecked then
        Audio.ensureTracerReady(false)
    end
    return axlStatus, axlReady
end

-- Compresses distances beyond 5m into 5..12.5m (preserving azimuth/elevation)
-- so distant turns stay audible within Wwise's ~20m rolloff.
local function mapToSpatialDome(camPos, worldPt)
    local dx = worldPt.x - camPos.x
    local dy = worldPt.y - camPos.y
    local dz = worldPt.z - camPos.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist < 0.35 then
        return { x = camPos.x, y = camPos.y, z = camPos.z + 0.4 }, dist
    end
    local rEff = dist
    if dist > 5.0 then
        rEff = 5.0 + 7.5 * (1.0 - math.exp(-(dist - 5.0) / 22.0))
    end
    local k = rEff / dist
    return {
        x = camPos.x + dx * k,
        y = camPos.y + dy * k,
        z = camPos.z + dz * k,
    }, dist
end

local function samplePathAtDist(pts, arcDist)
    local n = #pts
    if n == 0 then return nil end
    if n == 1 or arcDist <= pts[1].arc then return pts[1] end
    if arcDist >= pts[n].arc then return pts[n] end
    for i = 1, n - 1 do
        local a, b = pts[i], pts[i + 1]
        if arcDist >= a.arc and arcDist <= b.arc then
            local span = b.arc - a.arc
            local t = span > 1e-4 and ((arcDist - a.arc) / span) or 0.0
            return {
                x = a.x + (b.x - a.x) * t,
                y = a.y + (b.y - a.y) * t,
                z = a.z + (b.z - a.z) * t,
            }
        end
    end
    return pts[n]
end

local audioRayFrom = nil
local audioRayTo = nil

local function callStaticRaycast(queries, from, to)
    return queries:SyncRaycastByCollisionGroup(from, to, "Static", false, false)
end

local function castStaticDist(queries, ax, ay, az, bx, by, bz)
    if Perf.enabled then Perf.curRayAudio = Perf.curRayAudio + 1 end
    if Perf.dev then Perf.dev.prof.countAudioRay() end
    if not audioRayFrom then
        audioRayFrom = Vector4.new(ax, ay, az, 1.0)
        audioRayTo = Vector4.new(bx, by, bz, 1.0)
    else
        audioRayFrom.x, audioRayFrom.y, audioRayFrom.z = ax, ay, az
        audioRayTo.x, audioRayTo.y, audioRayTo.z = bx, by, bz
    end
    local ok, hit, trace = pcall(callStaticRaycast, queries, audioRayFrom, audioRayTo)
    if not (ok and hit and trace and trace.position) then
        return nil
    end
    local dx = trace.position.x - ax
    local dy = trace.position.y - ay
    local dz = trace.position.z - az
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d ~= d then return nil end
    return d
end

local PROBE_WALL_DX = { 22.0, -22.0, 0.0, 0.0 }
local PROBE_WALL_DY = { 0.0, 0.0, 22.0, -22.0 }

-- Classifies the acoustic space around camPos using vehicle state and up to 5 Static rays.
local function probeAcousticEnv(camPos)
    if not camPos then
        lastReverbEnv = REVERB_ENVS.exterior_open
        return lastReverbEnv
    end

    local isDriving = false
    local inCarCabin = false
    local player = nil
    local okP, p = pcall(callGetPlayer)
    if okP and p and IsDefined and IsDefined(p) then
        player = p
        local okV, veh = pcall(callGetMountedVehicle, player)
        if okV and veh and IsDefined(veh) then
            isDriving = true
            local okB, isBike = pcall(callIsBike, veh)
            if not (okB and isBike == true) then
                local okPos, pPos = pcall(callGetWorldPos, player)
                if okPos and pPos then
                    local dx = camPos.x - pPos.x
                    local dy = camPos.y - pPos.y
                    if (dx * dx + dy * dy) < (1.65 * 1.65) then
                        inCarCabin = true
                    end
                end
            end
        end
    end

    if inCarCabin then
        lastReverbEnv = REVERB_ENVS.cabin
        return lastReverbEnv
    end

    local indoors = player and World.isPlayerIndoors(player) or false
    local ceilDist = nil
    local wallHits = 0
    local hitDistSum = 0.0
    local wallDistSum = 0.0
    local maxWall = 22.0

    local okQ, queries = pcall(callGetSpatialQueries)
    if okQ and queries and IsDefined and IsDefined(queries) then
        ceilDist = castStaticDist(queries, camPos.x, camPos.y, camPos.z + 0.35, camPos.x, camPos.y, camPos.z + 24.35)
        if ceilDist then ceilDist = ceilDist + 0.35 end
        local zWall = camPos.z + 0.25
        for i = 1, 4 do
            local d = castStaticDist(queries, camPos.x, camPos.y, zWall, camPos.x + PROBE_WALL_DX[i], camPos.y + PROBE_WALL_DY[i], zWall)
            if d then
                wallHits = wallHits + 1
                hitDistSum = hitDistSum + d
                wallDistSum = wallDistSum + d
            else
                wallDistSum = wallDistSum + maxWall
            end
        end
    else
        wallDistSum = maxWall * 4.0
    end

    local meanWall = wallDistSum * 0.25
    local meanHit = (wallHits > 0) and (hitDistSum / wallHits) or maxWall
    local env
    if isDriving then
        if ceilDist and ceilDist < 14.0 then
            if wallHits >= 2 and meanHit < 14.0 then
                env = REVERB_ENVS.tunnel
            else
                env = REVERB_ENVS.street_tight
            end
        elseif indoors then
            env = REVERB_ENVS.tunnel
        elseif wallHits >= 2 and meanHit < 11.0 then
            env = REVERB_ENVS.street_tight
        else
            env = REVERB_ENVS.exterior_open
        end
    else
        if indoors or (ceilDist and ceilDist < 18.0) then
            if (ceilDist and ceilDist < 4.5) and meanWall < 5.5 then
                env = REVERB_ENVS.room_small
            elseif ((ceilDist and ceilDist < 8.5) or meanWall < 9.0) and meanWall < 11.5 then
                env = REVERB_ENVS.room_medium
            else
                env = REVERB_ENVS.room_large
            end
        elseif wallHits >= 2 and meanHit < 11.0 then
            env = REVERB_ENVS.street_tight
        else
            env = REVERB_ENVS.exterior_open
        end
    end

    lastReverbEnv = env
    return env
end

Audio.probeAcousticEnv = probeAcousticEnv

function Audio.getLastReverbEnv()
    return lastReverbEnv
end

-- Plays one note (stacked chord or single-voice arp) using AudioXLVoice ramps for AHDSR.
local function fireNoteAt(axl, camPos, worldPt, tr, st)
    local gain = tr.baseGain * (st.gainMult or 1.0)
    local pitchCents = tr.basePitch + (st.cents or 0.0)
    local reverbBus = tr.reverbBus
    local reverbLvl = tr.reverbLvl
    local occlusionOn = tr.occlusionOn
    local harmonyKey = st.harmony or tr.harmony
    local harmonyMode = tr.harmonyMode
    local arpStep = tr.arpStep
    local adsr = tr.adsr
    local holdMult = st.holdMult
    local relMult = st.relMult
    local cueKey = tr.cueKey

    local placed, trueDist = mapToSpatialDome(camPos, worldPt)
    local lpHz = clamp(15000.0 / (1.0 + trueDist / 24.0), 4600.0, 15000.0)
    local dynRev = clamp(reverbLvl * clamp(0.40 + trueDist / 48.0, 0.40, 1.10), 0.0, 1.0)
    local busName = reverbBus or REVERB_BUS
    local voices = HARMONY_VOICES[harmonyKey or "none"] or HARMONY_VOICES.none

    local atk = adsr.attack
    local fadeIn = (atk <= 0.001) and 0.0 or atk
    local peakHold = adsr.peakHold
    local dec = adsr.decay
    local sus = adsr.sustain
    local useDecay = (sus < 0.99) and (dec > 0.001)
    -- Min 35 ms peak hold so AudioXL outputs the peak before VoiceSetGain decays it.
    local decayStart = atk + peakHold
    local gate = decayStart + (useDecay and dec or 0.0) + adsr.hold * (holdMult or 1.0)
    local rel = clamp(adsr.release * (relMult or 1.0), 0.02, 1.4)
    local isFinal = (holdMult or 1.0) > 1.5

    local isChipArp = (harmonyMode == "arp") and (#voices > 1)
    local arpPitches = nil
    local spawnCount = #voices
    if isChipArp then
        arpPitches = {}
        for v = 1, #voices do
            arpPitches[v] = clamp(pitchCents + voices[v][1], -2400.0, 2400.0)
        end
        spawnCount = 1
    end

    local anyOk = false
    for v = 1, spawnCount do
        local vOff = voices[v][1]
        local vWt  = isChipArp and 1.0 or voices[v][2]
        local vPitch = clamp(pitchCents + vOff, -2400.0, 2400.0)
        local peakGain = clamp(gain * vWt, 0.02, 1.5)
        local susGain = clamp(peakGain * sus, 0.0005, 1.5)

        nextSlot = (nextSlot % EMITTER_SLOTS) + 1
        local emName = EMITTER_PREFIX .. tostring(nextSlot)
        local ok, voiceHandle = pcall(
            callPlayEmitterVoice,
            axl, emName, placed.x, placed.y, placed.z,
            occlusionOn, busName, dynRev, lpHz, peakGain, fadeIn, vPitch
        )

        if ok and voiceHandle then
            anyOk = true
            local vh = (type(voiceHandle) ~= "boolean") and voiceHandle or nil
            -- Start AHDSR clock once voice:Position() > 0 so Wwise's ~80-130ms startup latency
            -- does not cut short gates or trigger Stop early.
            local canPollPos = (vh ~= nil) and (vh.Position ~= nil)
            activeVoices[#activeVoices + 1] = {
                voice = vh,
                emName = emName,
                cueKey = cueKey,
                isFinal = isFinal,
                started = not canPollPos,
                waitAge = 0.0,
                age = 0.0,
                decayStart = decayStart,
                decay = dec,
                gate = gate,
                release = rel,
                endAt = gate + rel,
                susGain = susGain,
                decayed = not useDecay,
                released = false,
                arpPitches = arpPitches,
                arpStep = arpStep or 0.055,
                arpIdx = 1,
                arpTimer = 0.0,
            }
        end
    end
    return anyOk
end

-- Returns (ageSec, isFinal) of the newest currently-sounding voice for cueKey (for live ADSR playhead).
function Audio.getEnvelopePlayhead(cueKey)
    for i = #activeVoices, 1, -1 do
        local av = activeVoices[i]
        if av.cueKey == cueKey and av.age <= (av.endAt or av.gate) then
            return av.age, av.isFinal
        end
    end
    return nil, false
end

-- Stops tracked voices and clears pending cascades.
-- Set sweepAll = true only for full teardown (init / Stop button); sweeping idle emitters
-- schedules delayed StopOn calls that kill reused voices.
function Audio.stopTrace(fadeOut, sweepAll)
    activeTraces = {}
    local axl = getAudioXL()
    local fo = fadeOut or 0.06
    for i = #activeVoices, 1, -1 do
        local av = activeVoices[i]
        pcall(callStopVoiceOrEmitter, av, axl, fo)
        activeVoices[i] = nil
    end
    if sweepAll and axl then
        pcall(callSweepAllEmitters, axl, fo)
    end
end

local function beginTrace(spec, cfg, cueKey, cueCfg)
    if not Audio.ensureTracerReady(false) then return false end
    local axl = getAudioXL()
    if not axl or not cueCfg then return false end

    local view = World.captureView()
    local camPos = view and view.origin or spec.fallbackOrigin
    if not camPos then return false end

    local a = cfg.audio
    local basePitch = getBasePitchCents(cueCfg)
    local revEnv = probeAcousticEnv(camPos)
    local reverbLvl = clamp((cueCfg.reverb == nil and 0.38 or cueCfg.reverb) * revEnv.mult, 0.0, 1.0)
    local baseGain = clamp(spec.gain or 0.65, 0.02, 1.5)
    local steps = spec.steps
    if not steps or #steps == 0 then return false end

    local harmony = cueCfg.harmony or "none"
    local harmonyMode = cueCfg.harmonyMode or "chord"
    local arpStep = clamp(cueCfg.arpStep == nil and 0.055 or cueCfg.arpStep, 0.020, 0.200)

    -- Strum mode expands each chord into staggered notes sorted by time.
    if harmonyMode == "strum" then
        local expanded = {}
        for i = 1, #steps do
            local st = steps[i]
            local hKey = st.harmony or harmony
            local voices = HARMONY_VOICES[hKey] or HARMONY_VOICES.none
            if #voices > 1 then
                for v = 1, #voices do
                    expanded[#expanded + 1] = {
                        at = (st.at or 0.0) + (v - 1) * arpStep,
                        worldPt = st.worldPt,
                        relOrbit = st.relOrbit,
                        cents = (st.cents or 0.0) + voices[v][1],
                        gainMult = (st.gainMult or 1.0) * (v == 1 and 0.95 or 0.80),
                        harmony = "none",
                        holdMult = st.holdMult,
                        relMult = st.relMult,
                    }
                end
            else
                expanded[#expanded + 1] = st
            end
        end
        table.sort(expanded, function(x, y) return (x.at or 0.0) < (y.at or 0.0) end)
        steps = expanded
    end

    local tr = {
        elapsed = 0.0,
        nextIdx = 1,
        steps = steps,
        cueKey = cueKey,
        basePitch = basePitch,
        baseGain = baseGain,
        reverbBus = revEnv.bus,
        reverbLvl = reverbLvl,
        harmony = harmony,
        harmonyMode = harmonyMode,
        arpStep = arpStep,
        adsr = readADSR(cueCfg),
        occlusionOn = a.occlusion == true,
        baseView = view,
        fallbackOrigin = camPos,
    }
    activeTraces[#activeTraces + 1] = tr
    if #activeTraces > 4 then
        table.remove(activeTraces, 1)
    end

    -- Fire step 1 immediately at t = 0.
    Audio.update(0.0, camPos, cfg)
    return true
end

function Audio.update(dt, playerPos, cfg)
    local stepDt = dt or 0.0
    local axl = nil

    if #activeVoices > 0 then
        if not cfg or not cfg.audio or not cfg.audio.enabled then
            Audio.stopTrace(0.05)
            return
        end
        axl = getAudioXL()
        for i = #activeVoices, 1, -1 do
            local av = activeVoices[i]

            if not av.started then
                av.waitAge = (av.waitAge or 0.0) + stepDt
                local okPos, pVal = false, nil
                if av.voice and av.voice.Position then
                    okPos, pVal = pcall(callVoicePosition, av.voice)
                end
                if not okPos or type(pVal) ~= "number" then
                    av.started = true
                    av.age = stepDt
                elseif pVal > 0.0001 then
                    av.started = true
                    av.age = 0.0
                elseif av.waitAge >= 0.45 then
                    -- Voice never started rendering (dropped by Wwise); clean up.
                    pcall(callStopVoiceOrEmitter, av, axl, 0.04)
                    table.remove(activeVoices, i)
                end
            else
                av.age = av.age + stepDt

                if not av.decayed and av.age >= av.decayStart then
                    av.decayed = true
                    if av.voice and av.voice.SetGain then
                        pcall(callVoiceSetGain, av.voice, av.susGain, av.decay)
                    end
                end

                if av.arpPitches and av.voice and av.voice.SetPitch and stepDt > 0.0 then
                    av.arpTimer = av.arpTimer + stepDt
                    if av.arpTimer >= av.arpStep then
                        local adv = math.floor(av.arpTimer / av.arpStep)
                        av.arpTimer = av.arpTimer - adv * av.arpStep
                        av.arpIdx = ((av.arpIdx - 1 + adv) % #av.arpPitches) + 1
                        pcall(callVoiceSetPitch, av.voice, av.arpPitches[av.arpIdx])
                    end
                end

                if not av.released and av.age >= av.gate then
                    av.released = true
                    pcall(callStopVoiceOrEmitter, av, axl, av.release)
                end
                if av.released and av.age >= (av.endAt or av.gate) then
                    table.remove(activeVoices, i)
                end
            end
        end
    end

    if #activeTraces == 0 then return end
    if not cfg or not cfg.audio or not cfg.audio.enabled then
        Audio.stopTrace(0.05)
        return
    end

    axl = axl or getAudioXL()
    if not axl then
        activeTraces = {}
        return
    end

    local view = World.captureView()
    local fallbackCam = (view and view.origin)
        or (playerPos and { x = playerPos.x, y = playerPos.y, z = playerPos.z + 1.5 })

    for ti = #activeTraces, 1, -1 do
        local tr = activeTraces[ti]
        tr.elapsed = tr.elapsed + stepDt
        local camPos = fallbackCam or tr.fallbackOrigin
        if not camPos then
            table.remove(activeTraces, ti)
        else
            while tr.nextIdx <= #tr.steps and tr.elapsed >= tr.steps[tr.nextIdx].at do
                local st = tr.steps[tr.nextIdx]
                tr.nextIdx = tr.nextIdx + 1

                local worldPt = st.worldPt
                if not worldPt and st.relOrbit then
                    local v = view or tr.baseView
                    if v then
                        local ang = st.relOrbit.ang
                        local sign = st.relOrbit.sign
                        local r = st.relOrbit.r or 4.2
                        local fwd = math.cos(ang) * r
                        local side = math.sin(ang) * sign * r
                        worldPt = {
                            x = camPos.x + v.forward.x * fwd + v.right.x * side,
                            y = camPos.y + v.forward.y * fwd + v.right.y * side,
                            z = camPos.z + (st.relOrbit.up or 0.35),
                        }
                    end
                end

                if worldPt then
                    fireNoteAt(axl, camPos, worldPt, tr, st)
                end
            end

            if tr.nextIdx > #tr.steps then
                table.remove(activeTraces, ti)
            end
        end
    end
end

-- Extracts a 3D polyline around maneuver plus landmark arcs (sApex, sEndApex).
local function extractTurnTracePath(routeSamples, maneuver, isDriving)
    if not routeSamples or #routeSamples < 2 or not maneuver then return nil, 0.0, 0.5, 0.65 end
    local sApex = maneuver.s or 10.0
    local sEndApex = maneuver.sEndApex or sApex
    local absDeg = clamp(maneuver.displayAngle or maneuver.absAngle or 90.0, 25.0, 175.0)

    local steepBoost = 0.85 + 0.45 * clamp((absDeg - 45.0) / 90.0, 0.0, 1.0)
    local leadBefore = isDriving and math.min(sApex * 0.72, 24.0) or math.min(sApex * 0.78, 7.0)
    local sStart = math.max(isDriving and 4.5 or 1.2, sApex - leadBefore)
    local exitSpan = (isDriving and 24.0 or 7.5) * steepBoost
    local sEnd = sEndApex + exitSpan

    local path = {}
    local arc = 0.0
    local prev = nil
    local apexArc, endApexArc = nil, nil

    for i = 1, #routeSamples do
        local sp = routeSamples[i]
        if sp.s >= sStart - 0.5 and sp.s <= sEnd + 1.0 then
            local pt = { x = sp.x, y = sp.y, z = sp.z, arc = 0.0 }
            if prev then
                arc = arc + dist3D(prev, pt)
            end
            pt.arc = arc
            path[#path + 1] = pt
            if not apexArc and sp.s >= sApex then apexArc = arc end
            if not endApexArc and sp.s >= sEndApex then endApexArc = arc end
            prev = pt
        elseif sp.s > sEnd + 1.0 then
            break
        end
    end

    if #path < 2 or arc < 1.0 then return nil, 0.0, 0.5, 0.65 end
    local fApex = clamp((apexArc or (arc * 0.45)) / arc, 0.18, 0.70)
    local fEndApex = clamp((endApexArc or (arc * 0.62)) / arc, fApex, 0.82)
    return path, arc, fApex, fEndApex
end

-- Left/right turns: 3 segments (approach -> bend -> exit), each lasting segDur.
local function buildTurnSteps(path, totalArc, fApex, segDur, cueCfg)
    local pps = clamp(math.floor((cueCfg.pipsPerSeg or 2) + 0.5), 1, 4)
    local spacing = clamp(segDur / math.max(1, pps), 0.045, 0.85)
    local segNotes = resolveSegmentNotes(cueCfg.melody or "power_3", cueCfg.melodyDir or "up", 3)

    local bendStart = math.max(0.10, fApex - 0.14)
    local bendEnd   = math.min(0.84, fApex + 0.16)
    local segRanges = {
        { 0.02, math.max(0.06, bendStart - 0.03), 0.82, 0.90 },
        { bendStart + 0.18 * (bendEnd - bendStart), bendEnd, 1.00, 0.96 },
        { bendEnd + 0.26 * (1.0 - bendEnd), 1.00, 0.88, 0.72 },
    }

    local steps = {}
    local idx = 0
    for seg = 1, 3 do
        local r = segRanges[seg]
        for p = 1, pps do
            idx = idx + 1
            local t = (pps == 1) and ((seg == 3) and 1.0 or 0.5) or ((p - 1) / (pps - 1))
            local frac = r[1] + t * (r[2] - r[1])
            local g = r[3] + t * (r[4] - r[3])
            local pt = samplePathAtDist(path, clamp(frac, 0.0, 1.0) * totalArc)
            if pt then
                steps[#steps + 1] = {
                    at = (idx - 1) * spacing,
                    worldPt = { x = pt.x, y = pt.y, z = pt.z + 1.35 },
                    cents = segNotes[seg],
                    gainMult = g,
                }
            end
        end
    end
    return steps
end

-- S-bend: 4 segments (approach -> bend 1 -> counter-bend -> exit), each lasting segDur.
local function buildSBendSteps(path, totalArc, fApex, fEndApex, segDur, cueCfg)
    local pps = clamp(math.floor((cueCfg.sBendPipsPerSeg or 2) + 0.5), 1, 3)
    local spacing = clamp(segDur / math.max(1, pps), 0.045, 0.85)
    local segNotes = resolveSegmentNotes(cueCfg.melody or "power_3", cueCfg.melodyDir or "up", 4, cueCfg.extraTone or "oct")

    local s1End = math.max(0.14, fApex * 0.72)
    local s2End = fApex + (fEndApex - fApex) * 0.48
    local s3End = math.max(s2End + 0.08, fEndApex)
    local finalStart = math.max(0.60, s3End)
    local segRanges = {
        { 0.03, s1End, 0.84, 0.90 },
        { math.min(0.90, s1End + 0.06), s2End, 0.95, 1.00 },
        { math.min(0.92, s2End + 0.06), s3End, 0.98, 0.94 },
        { finalStart + 0.38 * (1.0 - finalStart), 1.00, 0.94, 0.74 },
    }

    local steps = {}
    local idx = 0
    for seg = 1, 4 do
        local r = segRanges[seg]
        for p = 1, pps do
            idx = idx + 1
            local t = (pps == 1) and ((seg == 4) and 1.0 or 0.5) or ((p - 1) / (pps - 1))
            local frac = r[1] + t * (r[2] - r[1])
            local g = r[3] + t * (r[4] - r[3])
            local pt = samplePathAtDist(path, clamp(frac, 0.0, 1.0) * totalArc)
            if pt then
                steps[#steps + 1] = {
                    at = (idx - 1) * spacing,
                    worldPt = { x = pt.x, y = pt.y, z = pt.z + 1.35 },
                    cents = segNotes[seg],
                    gainMult = g,
                }
            end
        end
    end
    return steps
end

-- U-turn: 2 segments (shoulder wrap -> behind V), each lasting segDur.
local function buildUTurnSteps(turnDir, segDur, cueCfg)
    local sign = (turnDir == "right") and 1.0 or -1.0
    local pps = clamp(math.floor((cueCfg.pipsPerSeg or 1) + 0.5), 1, 3)
    local spacing = clamp(segDur / math.max(1, pps), 0.050, 0.85)
    local segNotes = resolveSegmentNotes(cueCfg.melody or "fifth_2", cueCfg.melodyDir or "down", 2)

    local segSpecs = {
        { ang0 = math.rad(68.0),  ang1 = math.rad(118.0), up0 = 0.35, up1 = 0.50, g0 = 0.92, g1 = 1.00 },
        { ang0 = math.rad(152.0), ang1 = math.rad(180.0), up0 = 0.62, up1 = 0.78, g0 = 0.98, g1 = 0.88 },
    }

    local steps = {}
    local idx = 0
    for seg = 1, 2 do
        local s = segSpecs[seg]
        for p = 1, pps do
            idx = idx + 1
            local t = (pps == 1) and ((seg == 2) and 1.0 or 0.4) or ((p - 1) / (pps - 1))
            steps[#steps + 1] = {
                at = (idx - 1) * spacing,
                relOrbit = {
                    ang = s.ang0 + t * (s.ang1 - s.ang0),
                    sign = sign,
                    r = 4.2,
                    up = s.up0 + t * (s.up1 - s.up0),
                },
                cents = segNotes[seg],
                gainMult = s.g0 + t * (s.g1 - s.g0),
            }
        end
    end
    return steps
end

-- Arrival: 3 segments by default, or 4 when extraTone is set, each lasting segDuration.
local function buildArriveSteps(destPos, cueCfg)
    local melody = cueCfg.melody or "resolve_3"
    local extra = cueCfg.extraTone or "none"
    local hasExtra = (melody ~= "same") and (extra ~= "none") and (EXTRA_TONE_CENTS[extra] ~= nil)
    local segCount = hasExtra and 4 or 3
    local pps = clamp(math.floor((cueCfg.pipsPerSeg or 1) + 0.5), 1, 2)
    local segDur = clamp(cueCfg.segDuration or 0.16, 0.08, 0.60)
    local spacing = clamp(segDur / math.max(1, pps), 0.045, 0.60)
    local segNotes = resolveSegmentNotes(melody, cueCfg.melodyDir or "up", segCount, hasExtra and extra or nil)

    local totalPips = segCount * pps
    local steps = {}
    local idx = 0
    for seg = 1, segCount do
        for p = 1, pps do
            idx = idx + 1
            local isFinal = (idx == totalPips)
            local frac = (totalPips == 1) and 1.0 or ((idx - 1) / (totalPips - 1))
            steps[#steps + 1] = {
                at = (idx - 1) * spacing,
                worldPt = { x = destPos.x, y = destPos.y, z = destPos.z + 1.4 },
                cents = segNotes[seg],
                gainMult = 0.82 + 0.18 * frac,
                holdMult = isFinal and 2.8 or 1.0,
                relMult  = isFinal and 1.75 or 1.0,
            }
        end
    end
    return steps
end

function Audio.auditionTrace(kind, cfg, isDriving)
    local view = World.captureView()
    if not view then return false end
    Audio.stopTrace(0.03)
    local a = cfg.audio
    local modeVol = isDriving and a.drivingVolume or a.walkingVolume
    local master = a.masterVolume or 0.70

    local function toWorld(fwdDist, rightDist, upDist)
        return {
            x = view.origin.x + view.forward.x * fwdDist + view.right.x * rightDist,
            y = view.origin.y + view.forward.y * fwdDist + view.right.y * rightDist,
            z = view.origin.z - 1.35 + (upDist or 0.0),
        }
    end

    if kind == "uturn" or kind == "uturn_left" or kind == "uturn_right" then
        local uc = a.uTurn
        local dir = (kind == "uturn_right") and "right" or "left"
        local segDur = clamp(uc.segDuration or 0.28, 0.12, 0.85)
        return beginTrace({
            steps = buildUTurnSteps(dir, segDur, uc),
            gain = clamp(master * (uc.volume or 0.75) * math.max(0.45, modeVol), 0.05, 1.5),
            fallbackOrigin = view.origin,
        }, cfg, "uTurn", uc)
    elseif kind == "arrive" then
        local ac = a.arrive
        return beginTrace({
            steps = buildArriveSteps(toWorld(4.5, 0.0, 0.2), ac),
            gain = clamp(master * (ac.volume or 0.65) * math.max(0.65, modeVol), 0.05, 1.5),
            fallbackOrigin = view.origin,
        }, cfg, "arrive", ac)
    end

    local tc = a.turn
    local vol = clamp(master * (tc.volume or 1.0) * math.max(0.45, modeVol), 0.05, 1.5)
    local segDur = clamp(tc.segDuration or 0.36, 0.12, 0.85)

    local pts = {}
    local sign = (kind == "right") and 1.0 or -1.0
    local samplesN = 32
    local arc = 0.0
    local prev = nil
    for i = 0, samplesN do
        local t = i / samplesN
        local fwd, side
        if kind == "sbend" then
            if t < 0.62 then
                local u = t / 0.62
                fwd = 2.5 + u * 9.5
                side = -math.sin(u * math.pi) * 4.8
            else
                local u = (t - 0.62) / 0.38
                fwd = 12.0 + u * 4.5
                side = u * 8.0
            end
        elseif kind == "gentle_left" then
            if t < 0.38 then
                local u = t / 0.38
                fwd = 2.5 + u * 6.5
                side = 0.0
            else
                local u = (t - 0.38) / 0.62
                fwd = 9.0 + u * 9.0
                side = -u * 5.2
            end
        elseif kind == "sharp_left" then
            if t < 0.38 then
                local u = t / 0.38
                fwd = 2.5 + u * 7.5
                side = 0.0
            else
                local u = (t - 0.38) / 0.62
                local ang = u * math.rad(135.0)
                fwd = 10.0 - (1.0 - math.cos(ang)) * 6.5 + math.sin(ang) * 1.5
                side = -math.sin(ang) * 6.5 - (1.0 - math.cos(ang)) * 4.5
            end
        else
            if t < 0.38 then
                local u = t / 0.38
                fwd = 2.5 + u * 7.5
                side = 0.0
            else
                local u = (t - 0.38) / 0.62
                local ang = u * (math.pi * 0.5)
                fwd = 10.0 + math.sin(ang) * 2.2
                side = sign * (1.0 - math.cos(ang)) * 8.5 + sign * u * 3.5
            end
        end
        local p = toWorld(fwd, side, 0.0)
        if prev then arc = arc + dist3D(prev, p) end
        p.arc = arc
        pts[#pts + 1] = p
        prev = p
    end

    local steps
    if kind == "sbend" then
        steps = buildSBendSteps(pts, arc, 0.32, 0.62, segDur, tc)
    else
        steps = buildTurnSteps(pts, arc, 0.45, segDur, tc)
    end
    return beginTrace({
        steps = steps,
        gain = vol,
        fallbackOrigin = view.origin,
    }, cfg, "turn", tc)
end

function Audio.resetRouteMemory()
    chimedTurns = {}
    arrivedChimedDest = nil
end

local function alreadyChimed(pos, radius, now)
    for i = #chimedTurns, 1, -1 do
        local entry = chimedTurns[i]
        if (now - entry.at) > 45.0 then
            table.remove(chimedTurns, i)
        elseif dist3D(entry, pos) <= radius then
            return true
        end
    end
    return false
end

local function recordChimed(pos, now)
    chimedTurns[#chimedTurns + 1] = { x = pos.x, y = pos.y, z = pos.z, at = now }
    if #chimedTurns > 10 then
        table.remove(chimedTurns, 1)
    end
end

local function getTriggerDist(isDriving, speed, cfg, urgency)
    local a = cfg.audio
    if isDriving then
        local leadSec = a.drivingLeadTime or 4.5
        local baseDist = clamp(speed * leadSec, 42.0, 145.0)
        if urgency and urgency > 0.01 then
            local brakeLead = (speed * speed) / 22.0 + speed * 1.4
            baseDist = math.max(baseDist, clamp(brakeLead, 42.0, 195.0))
        end
        return baseDist
    else
        local leadSec = a.walkingLeadTime or 4.0
        local effSpeed = math.max(speed or 0.0, 1.8)
        return clamp(effSpeed * leadSec, 8.0, 26.0)
    end
end

local function tryPlayTurnCue(maneuver, routeSamples, playerPos, isDriving, cfg, now, bypassDedup)
    local a = cfg.audio
    local tc = a.turn
    if not tc or not tc.enabled then return false end

    local turnCd = tc.cooldown == nil and 6.0 or tc.cooldown
    if turnCd > 0.001 and (now - lastTurnChimeAt) < turnCd then return false end

    local dedupRadius = isDriving and 11.0 or 3.8
    if not bypassDedup and alreadyChimed(maneuver.pos, dedupRadius, now) then return false end

    if not routeSamples or #routeSamples < 2 then return false end
    local path, totalArc, fApex, fEndApex = extractTurnTracePath(routeSamples, maneuver, isDriving)
    if not path then return false end

    local modeVol = isDriving and a.drivingVolume or a.walkingVolume
    local master = a.masterVolume or 0.70
    local segDur = clamp(tc.segDuration or 0.36, 0.12, 0.85)
    if not isDriving then segDur = segDur * 0.85 end

    local steps
    if maneuver.severity == "sbend" then
        steps = buildSBendSteps(path, totalArc, fApex, fEndApex, segDur, tc)
    else
        steps = buildTurnSteps(path, totalArc, fApex, segDur, tc)
    end

    local played = beginTrace({
        steps = steps,
        gain = clamp(master * modeVol * (tc.volume or 1.0), 0.02, 1.5),
        fallbackOrigin = playerPos,
    }, cfg, "turn", tc)

    if played then
        lastTurnChimeAt = now
        if not bypassDedup then
            recordChimed(maneuver.pos, now)
        end
        return true
    end
    return false
end

function Audio.onPulse(ctx)
    if not ctx then return end
    local cfg = ctx.cfg
    local maneuver = ctx.maneuver
    local a = cfg and cfg.audio
    if not a or not a.enabled or not a.turn or not a.turn.enabled or not maneuver then return end
    local tc = a.turn
    local everyPulse = tc.playOnEveryPulse == true
    if not everyPulse and not tc.syncWithPulse then return end
    if maneuver.kind ~= "turn" then return end
    local isDriving = ctx.isDriving
    local modeEnabled = isDriving and a.drivingEnabled or a.walkingEnabled
    if not modeEnabled then return end

    local triggerDist = getTriggerDist(isDriving, ctx.speed, cfg, ctx.urgency)
    if everyPulse and ctx.pulseReach then
        triggerDist = math.max(triggerDist, ctx.pulseReach)
    end
    local minClear = isDriving and 6.0 or 2.0
    if maneuver.s <= triggerDist and maneuver.s >= minClear then
        tryPlayTurnCue(maneuver, ctx.routeSamples, ctx.playerPos, isDriving, cfg, ctx.now, everyPulse)
    end
end

function Audio.checkManeuver(ctx)
    if not ctx then return end
    local cfg = ctx.cfg
    local a = cfg and cfg.audio
    if not a or not a.enabled then return end

    local isDriving = ctx.isDriving
    local modeEnabled = isDriving and a.drivingEnabled or a.walkingEnabled
    if not modeEnabled then return end
    local modeVol = isDriving and a.drivingVolume or a.walkingVolume
    local master = a.masterVolume or 0.70
    local maneuver = ctx.maneuver
    local destManeuver = ctx.destManeuver
    local now = ctx.now

    -- Check destination arrival independently so a final corner within 18m/6m does not skip it.
    local dm = (destManeuver and destManeuver.kind == "dest") and destManeuver
        or ((maneuver and maneuver.kind == "dest") and maneuver or nil)
    if dm then
        local ac = a.arrive
        if ac and ac.enabled then
            local arriveCd = ac.cooldown == nil and 10.0 or ac.cooldown
            if not (arriveCd > 0.001 and (now - lastArriveChimeAt) < arriveCd) then
                local arriveDist = isDriving and 18.0 or 6.0
                if dm.s <= arriveDist and dm.s >= -2.0 then
                    if not arrivedChimedDest or dist3D(arrivedChimedDest, dm.pos) > 12.0 then
                        local played = beginTrace({
                            steps = buildArriveSteps(dm.pos, ac),
                            gain = clamp(master * (ac.volume or 0.65) * math.max(0.65, modeVol), 0.02, 1.5),
                            fallbackOrigin = ctx.playerPos,
                        }, cfg, "arrive", ac)
                        if played then
                            arrivedChimedDest = { x = dm.pos.x, y = dm.pos.y, z = dm.pos.z }
                            lastArriveChimeAt = now
                        end
                    end
                end
            end
        end
    end

    if not maneuver or maneuver.kind ~= "turn" then return end
    local tc = a.turn
    if not tc or not tc.enabled then return end

    local urgency = ctx.urgency
    local fullDist = getTriggerDist(isDriving, ctx.speed, cfg, urgency)
    local approachDist = (tc.syncWithPulse or tc.playOnEveryPulse) and (fullDist * ((urgency and urgency > 0.25) and 0.92 or 0.68)) or fullDist
    local minClear = isDriving and 6.0 or 2.0
    if maneuver.s <= approachDist and maneuver.s >= minClear then
        tryPlayTurnCue(maneuver, ctx.routeSamples, ctx.playerPos, isDriving, cfg, now, false)
    end
end

function Audio.playUTurn(turnDir, isDriving, cfg, now, force)
    local a = cfg.audio
    if not a or not a.enabled or not a.uTurn or not a.uTurn.enabled then return end
    local modeEnabled = isDriving and a.drivingEnabled or a.walkingEnabled
    if not modeEnabled then return end

    local uc = a.uTurn
    local cd = uc.cooldown == nil and 8.0 or uc.cooldown
    if not force and cd > 0.001 and (now - lastUTurnChimeAt) < cd then return end

    local modeVol = isDriving and a.drivingVolume or a.walkingVolume
    local vol = (a.masterVolume or 0.70) * (uc.volume or 0.75) * math.max(0.45, modeVol)
    local segDur = clamp(uc.segDuration or 0.28, 0.12, 0.85)

    local played = beginTrace({
        steps = buildUTurnSteps(turnDir or "left", segDur, uc),
        gain = clamp(vol, 0.02, 1.5),
    }, cfg, "uTurn", uc)

    if played then
        lastUTurnChimeAt = now
    end
end

return Audio

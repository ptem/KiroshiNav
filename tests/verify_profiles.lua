-- LuaJIT 2.1 verification harness for KiroshiNav profiles, AudioXL voices, and UI draw.
-- Usage: luajit tests/verify_profiles.lua [path/to/src]

local scriptDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]") or ".")
local MOD_DIR = arg[1] or (scriptDir .. "/../src")
package.path = MOD_DIR .. "/?.lua;" .. package.path

-- Minimal JSON encoder/decoder matching CET's global json table.
local function jsonEncode(val)
    local t = type(val)
    if t == "nil" then return "null"
    elseif t == "boolean" then return val and "true" or "false"
    elseif t == "number" then
        if val ~= val or val == math.huge or val == -math.huge then return "0" end
        return string.format("%.6g", val)
    elseif t == "string" then
        return string.format("%q", val):gsub("\\\n", "\\n")
    elseif t == "table" then
        local isArr = true
        local maxI = 0
        local count = 0
        for k, _ in pairs(val) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
                isArr = false
            elseif k > maxI then
                maxI = k
            end
        end
        if count == 0 then return "{}" end
        if isArr and maxI == count then
            local parts = {}
            for i = 1, maxI do parts[i] = jsonEncode(val[i]) end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local parts = {}
            for k, v in pairs(val) do
                parts[#parts + 1] = jsonEncode(tostring(k)) .. ":" .. jsonEncode(v)
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    error("Unsupported JSON type: " .. t)
end

-- Simple recursive-descent JSON decoder
local function jsonDecode(str)
    local pos = 1
    local len = #str
    local function skipWS()
        while pos <= len do
            local b = str:byte(pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
        end
    end
    local parseVal
    local function parseStr()
        pos = pos + 1 -- skip opening "
        local out = {}
        while pos <= len do
            local c = str:sub(pos, pos)
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif c == "\\" then
                pos = pos + 1
                local esc = str:sub(pos, pos)
                if esc == '"' or esc == "\\" or esc == "/" then out[#out + 1] = esc
                elseif esc == "n" then out[#out + 1] = "\n"
                elseif esc == "r" then out[#out + 1] = "\r"
                elseif esc == "t" then out[#out + 1] = "\t"
                else out[#out + 1] = esc end
                pos = pos + 1
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
        error("Unterminated string")
    end
    local function parseNum()
        local s, e = str:find("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not s then error("Invalid number at " .. pos) end
        pos = e + 1
        return tonumber(str:sub(s, e))
    end
    local function parseArr()
        pos = pos + 1
        local arr = {}
        skipWS()
        if str:sub(pos, pos) == "]" then pos = pos + 1; return arr end
        while true do
            skipWS()
            arr[#arr + 1] = parseVal()
            skipWS()
            local c = str:sub(pos, pos)
            if c == "]" then pos = pos + 1; return arr end
            if c ~= "," then error("Expected ',' or ']' at " .. pos) end
            pos = pos + 1
        end
    end
    local function parseObj()
        pos = pos + 1
        local obj = {}
        skipWS()
        if str:sub(pos, pos) == "}" then pos = pos + 1; return obj end
        while true do
            skipWS()
            if str:sub(pos, pos) ~= '"' then error("Expected string key at " .. pos) end
            local k = parseStr()
            skipWS()
            if str:sub(pos, pos) ~= ":" then error("Expected ':' at " .. pos) end
            pos = pos + 1
            skipWS()
            obj[k] = parseVal()
            skipWS()
            local c = str:sub(pos, pos)
            if c == "}" then pos = pos + 1; return obj end
            if c ~= "," then error("Expected ',' or '}' at " .. pos) end
            pos = pos + 1
        end
    end
    parseVal = function()
        skipWS()
        local c = str:sub(pos, pos)
        if c == '"' then return parseStr()
        elseif c == "[" then return parseArr()
        elseif c == "{" then return parseObj()
        elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        else return parseNum() end
    end
    local res = parseVal()
    skipWS()
    if pos <= len then error("Trailing garbage at " .. pos) end
    return res
end

_G.json = { encode = jsonEncode, decode = jsonDecode }
_G.spdlog = {
    info = function() end,
    warning = function() end,
    error = function(m) print("SPDLOG ERROR:", m) end,
}

-- Mock AudioXL + World + ImGui for full pipeline verification
local emittedVoices = 0
local simClock = 0.0
local simStartupLatency = 0.0
local stopOnCalls = 0
local spawnedVoices = {}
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
    PlayVoice = function(_, _snd, _em, gain, _from, fadeIn, pitch)
        assert(gain == gain and gain >= 0.0 and gain <= 1.501, "Bad gain: " .. tostring(gain))
        assert(fadeIn == fadeIn and fadeIn >= 0.0 and fadeIn <= 0.3, "Bad fadeIn: " .. tostring(fadeIn))
        assert(pitch == pitch and pitch >= -2400 and pitch <= 2400, "Pitch outside AudioXL native [-2400, 2400]: " .. tostring(pitch))
        emittedVoices = emittedVoices + 1
        local v = {
            createdAt = simClock,
            startAt = simClock + simStartupLatency,
            pitch = pitch,
            gainEvents = {},
            stopAt = nil,
            stopFade = nil,
        }
        function v:Position()
            if simClock < self.startAt then return 0.0 end
            return simClock - self.startAt + 0.011
        end
        function v:SetGain(g, dur)
            self.gainEvents[#self.gainEvents + 1] = { at = simClock, gain = g, dur = dur }
        end
        function v:SetPitch() end
        function v:Stop(fo)
            self.stopAt = simClock
            self.stopFade = fo
        end
        spawnedVoices[#spawnedVoices + 1] = v
        return v
    end,
    StopOn = function() stopOnCalls = stopOnCalls + 1 end,
}
_G.Game = {
    GetScriptableSystemsContainer = function()
        return { Get = function(_, name) if name == "AudioXL.AudioXLLua" then return mockAxl end end }
    end,
    GetCameraSystem = function()
        return {
            GetActiveCameraWorldTransform = function()
                return { Position = { x = 0, y = 0, z = 1.6 } }
            end,
            GetActiveCameraForward = function() return { x = 0, y = 1, z = 0 } end,
            GetActiveCameraRight = function() return { x = 1, y = 0, z = 0 } end,
            GetActiveCameraUp = function() return { x = 0, y = 0, z = 1 } end,
            GetActiveCameraFOV = function() return 80.0 end,
        }
    end,
}
_G.GetDisplayResolution = function() return 1920, 1080 end
_G.ImGui = setmetatable({
    ImDrawListAddRectFilled = function() end,
    ImDrawListAddRect = function() end,
    ImDrawListAddLine = function() end,
    ImDrawListAddQuadFilled = function() end,
    ImDrawListAddTriangleFilled = function() end,
    ImDrawListAddCircleFilled = function() end,
    ImDrawListAddCircle = function() end,
    ImDrawListAddText = function() end,
}, {
    __index = function() return function() end end
})

local Config = require("config")
local World = require("world")
World.captureView = function()
    return {
        origin = { x = 0, y = 0, z = 1.6 },
        forward = { x = 0, y = 1, z = 0 },
        right = { x = 1, y = 0, z = 0 },
        up = { x = 0, y = 0, z = 1 },
        w = 1920, h = 1080,
    }
end
local Audio = require("audio")
local Previews = require("previews")
local Profiles = require("profiles")

local function inSet(val, list)
    for _, v in ipairs(list) do if v == val then return true end end
    return false
end

local function checkRange(ctx, key, val, lo, hi, isInt)
    assert(type(val) == "number" and val == val, ctx .. "." .. key .. " not number: " .. tostring(val))
    assert(val >= lo - 1e-6 and val <= hi + 1e-6, string.format("%s.%s = %s out of [%s, %s]", ctx, key, tostring(val), tostring(lo), tostring(hi)))
    if isInt then
        assert(math.floor(val + 0.5) == val, ctx .. "." .. key .. " must be integer, got " .. tostring(val))
    end
end

local function validateDriving(name, d)
    local ctx = "driving/" .. name
    checkRange(ctx, "timeHorizon", d.timeHorizon, 3.0, 12.0)
    checkRange(ctx, "minHorizon", d.minHorizon, 35.0, 150.0)
    checkRange(ctx, "maxHorizon", d.maxHorizon, 100.0, 350.0)
    assert(d.minHorizon <= d.maxHorizon, ctx .. " minHorizon > maxHorizon")
    checkRange(ctx, "turnAngleThreshold", d.turnAngleThreshold, 15.0, 60.0)
    checkRange(ctx, "turnLeadIn", d.turnLeadIn, 8.0, 45.0)
    checkRange(ctx, "turnLeadOut", d.turnLeadOut, 6.0, 35.0)
    assert(d.steadyScope == "full" or d.steadyScope == "turns", ctx .. " bad steadyScope")
    for _, bk in ipairs({ "separateLayerFades", "separateLayerLuminosity", "separateLayerDecay", "showCallout", "showChainedHint" }) do
        assert(type(d[bk]) == "boolean", ctx .. "." .. bk .. " not bool")
    end
    checkRange(ctx, "nearFade", d.nearFade, 0.0, 30.0)
    checkRange(ctx, "farFade", d.farFade, 5.0, 300.0)
    assert(d.nearFade <= d.farFade, ctx .. " nearFade > farFade")
    checkRange(ctx, "steadyLuminosity", d.steadyLuminosity, 0.0, 1.60)
    checkRange(ctx, "pulseLuminosity", d.pulseLuminosity, 0.0, 1.60)
    checkRange(ctx, "pulseDecay", d.pulseDecay, 0.15, 5.0)
    for _, p in ipairs({ "core", "shell", "ribbon" }) do
        local cap = p:sub(1, 1):upper() .. p:sub(2)
        checkRange(ctx, p .. "Width", d[p .. "Width"], 0.0, 4.0)
        checkRange(ctx, p .. "Luminosity", d[p .. "Luminosity"], 0.0, 1.60)
        checkRange(ctx, p .. "NearFade", d[p .. "NearFade"], 0.0, 30.0)
        checkRange(ctx, p .. "FarFade", d[p .. "FarFade"], 5.0, 300.0)
        assert(d[p .. "NearFade"] <= d[p .. "FarFade"], ctx .. " " .. p .. " nearFade > farFade")
        checkRange(ctx, "pulse" .. cap .. "Width", d["pulse" .. cap .. "Width"], 0.0, 4.0)
        checkRange(ctx, "pulse" .. cap .. "Luminosity", d["pulse" .. cap .. "Luminosity"], 0.0, 1.60)
        checkRange(ctx, "pulse" .. cap .. "Decay", d["pulse" .. cap .. "Decay"], 0.15, 5.0)
    end
    checkRange(ctx, "ribbonRadius", d.ribbonRadius, 0.10, 2.50)
    checkRange(ctx, "pulseRibbonRadius", d.pulseRibbonRadius, 0.10, 2.50)
    checkRange(ctx, "groundOffset", d.groundOffset, 0.04, 0.35)
    assert(d.calloutStyle == "ground" or d.calloutStyle == "icon", ctx .. " bad calloutStyle")
    checkRange(ctx, "calloutHeight", d.calloutHeight, 0.25, 3.5)
    checkRange(ctx, "calloutIconScale", d.calloutIconScale, 0.0, 3.0)
    checkRange(ctx, "calloutTextScale", d.calloutTextScale, 0.0, 3.0)
    checkRange(ctx, "calloutLuminosity", d.calloutLuminosity, 0.0, 1.60)
    checkRange(ctx, "calloutPulseLuminosity", d.calloutPulseLuminosity, 0.0, 1.60)
    checkRange(ctx, "calloutPulseDecay", d.calloutPulseDecay, 0.15, 6.0)
    assert(type(d.chevronStrobe) == "boolean", ctx .. ".chevronStrobe not bool")
    checkRange(ctx, "chevronFillLuminosity", d.chevronFillLuminosity, 0.0, 1.60)
    checkRange(ctx, "chevronOutlineLuminosity", d.chevronOutlineLuminosity, 0.0, 1.60)
    checkRange(ctx, "chainedMaxGap", d.chainedMaxGap, 20.0, 90.0)
    checkRange(ctx, "destinationRadius", d.destinationRadius, 0.0, 5.0)
    checkRange(ctx, "pulseReach", d.pulseReach, 80.0, 320.0)
    checkRange(ctx, "pulseSpeed", d.pulseSpeed, 25.0, 320.0)
end

local function validateWalking(name, w)
    local ctx = "walking/" .. name
    checkRange(ctx, "timeHorizon", w.timeHorizon, 1.5, 10.0)
    checkRange(ctx, "minHorizon", w.minHorizon, 10.0, 60.0)
    checkRange(ctx, "maxHorizon", w.maxHorizon, 20.0, 120.0)
    assert(w.minHorizon <= w.maxHorizon, ctx .. " minHorizon > maxHorizon")
    checkRange(ctx, "turnAngleThreshold", w.turnAngleThreshold, 18.0, 65.0)
    checkRange(ctx, "turnLeadIn", w.turnLeadIn, 1.5, 10.0)
    checkRange(ctx, "turnLeadOut", w.turnLeadOut, 1.5, 10.0)
    assert(w.steadyScope == "full" or w.steadyScope == "turns", ctx .. " bad steadyScope")
    for _, bk in ipairs({ "separateLayerFades", "separateLayerLuminosity", "separateLayerDecay", "showCallout" }) do
        assert(type(w[bk]) == "boolean", ctx .. "." .. bk .. " not bool")
    end
    checkRange(ctx, "nearFade", w.nearFade, 0.0, 30.0)
    checkRange(ctx, "farFade", w.farFade, 3.0, 120.0)
    assert(w.nearFade <= w.farFade, ctx .. " nearFade > farFade")
    checkRange(ctx, "steadyLuminosity", w.steadyLuminosity, 0.0, 1.60)
    checkRange(ctx, "pulseLuminosity", w.pulseLuminosity, 0.0, 1.60)
    checkRange(ctx, "pulseDecay", w.pulseDecay, 0.15, 5.0)
    for _, p in ipairs({ "core", "shell", "ribbon" }) do
        local cap = p:sub(1, 1):upper() .. p:sub(2)
        checkRange(ctx, p .. "Width", w[p .. "Width"], 0.0, 4.0)
        checkRange(ctx, p .. "Luminosity", w[p .. "Luminosity"], 0.0, 1.60)
        checkRange(ctx, p .. "NearFade", w[p .. "NearFade"], 0.0, 30.0)
        checkRange(ctx, p .. "FarFade", w[p .. "FarFade"], 3.0, 120.0)
        assert(w[p .. "NearFade"] <= w[p .. "FarFade"], ctx .. " " .. p .. " nearFade > farFade")
        checkRange(ctx, "pulse" .. cap .. "Width", w["pulse" .. cap .. "Width"], 0.0, 4.0)
        checkRange(ctx, "pulse" .. cap .. "Luminosity", w["pulse" .. cap .. "Luminosity"], 0.0, 1.60)
        checkRange(ctx, "pulse" .. cap .. "Decay", w["pulse" .. cap .. "Decay"], 0.15, 5.0)
    end
    checkRange(ctx, "ribbonRadius", w.ribbonRadius, 0.05, 1.00)
    checkRange(ctx, "pulseRibbonRadius", w.pulseRibbonRadius, 0.05, 1.00)
    checkRange(ctx, "groundOffset", w.groundOffset, 0.03, 0.25)
    assert(w.calloutStyle == "ground" or w.calloutStyle == "icon", ctx .. " bad calloutStyle")
    checkRange(ctx, "calloutHeight", w.calloutHeight, 0.20, 2.40)
    checkRange(ctx, "calloutIconScale", w.calloutIconScale, 0.0, 3.0)
    checkRange(ctx, "calloutTextScale", w.calloutTextScale, 0.0, 3.0)
    checkRange(ctx, "calloutLuminosity", w.calloutLuminosity, 0.0, 1.60)
    checkRange(ctx, "calloutPulseLuminosity", w.calloutPulseLuminosity, 0.0, 1.60)
    checkRange(ctx, "calloutPulseDecay", w.calloutPulseDecay, 0.15, 6.0)
    assert(type(w.chevronStrobe) == "boolean", ctx .. ".chevronStrobe not bool")
    checkRange(ctx, "chevronFillLuminosity", w.chevronFillLuminosity, 0.0, 1.60)
    checkRange(ctx, "chevronOutlineLuminosity", w.chevronOutlineLuminosity, 0.0, 1.60)
    checkRange(ctx, "elevationThreshold", w.elevationThreshold, 1.5, 6.0)
    checkRange(ctx, "destinationRadius", w.destinationRadius, 0.0, 3.0)
    checkRange(ctx, "pulseReach", w.pulseReach, 25.0, 120.0)
    checkRange(ctx, "pulseSpeed", w.pulseSpeed, 6.0, 100.0)
end

local function validateCue(ctx, c, kind)
    assert(type(c.enabled) == "boolean", ctx .. ".enabled not bool")
    checkRange(ctx, "volume", c.volume, 0.0, 1.5)
    checkRange(ctx, "cooldown", c.cooldown, 0.0, kind == "turn" and 20.0 or 30.0)
    if kind == "turn" then
        assert(type(c.syncWithPulse) == "boolean", ctx .. ".syncWithPulse")
        assert(type(c.playOnEveryPulse) == "boolean", ctx .. ".playOnEveryPulse")
        checkRange(ctx, "segDuration", c.segDuration, 0.12, 0.85)
        checkRange(ctx, "pipsPerSeg", c.pipsPerSeg, 1, 4, true)
        checkRange(ctx, "sBendPipsPerSeg", c.sBendPipsPerSeg, 1, 3, true)
        assert(inSet(c.extraTone, Audio.EXTRA_TONE_KEYS), ctx .. " bad extraTone: " .. tostring(c.extraTone))
    elseif kind == "uTurn" then
        checkRange(ctx, "segDuration", c.segDuration, 0.12, 0.85)
        checkRange(ctx, "pipsPerSeg", c.pipsPerSeg, 1, 3, true)
    elseif kind == "arrive" then
        checkRange(ctx, "segDuration", c.segDuration, 0.08, 0.60)
        checkRange(ctx, "pipsPerSeg", c.pipsPerSeg, 1, 2, true)
        assert(c.extraTone == "none" or inSet(c.extraTone, Audio.EXTRA_TONE_KEYS), ctx .. " bad extraTone: " .. tostring(c.extraTone))
    end
    checkRange(ctx, "reverb", c.reverb, 0.0, 1.0)
    checkRange(ctx, "note", c.note, 0, 11, true)
    checkRange(ctx, "octave", c.octave, 1, 7, true)
    assert(inSet(c.melody, Audio.MELODY_KEYS), ctx .. " bad melody: " .. tostring(c.melody))
    assert(c.melodyDir == "up" or c.melodyDir == "down", ctx .. " bad melodyDir")
    assert(inSet(c.harmony, Audio.HARMONY_KEYS), ctx .. " bad harmony: " .. tostring(c.harmony))
    assert(inSet(c.harmonyMode, Audio.HARMONY_MODE_KEYS), ctx .. " bad harmonyMode: " .. tostring(c.harmonyMode))
    checkRange(ctx, "arpStep", c.arpStep, 0.025, 0.160)
    checkRange(ctx, "attack", c.attack, 0.0, 0.150)
    checkRange(ctx, "peakHold", c.peakHold, 0.035, 0.250)
    checkRange(ctx, "decay", c.decay, 0.0, 0.400)
    checkRange(ctx, "sustain", c.sustain, 0.0, 1.0)
    checkRange(ctx, "hold", c.hold, 0.010, 0.400)
    checkRange(ctx, "release", c.release, 0.020, 0.800)
end

local function validateAudio(name, a)
    local ctx = "audio/" .. name
    checkRange(ctx, "drivingLeadTime", a.drivingLeadTime, 2.0, 8.0)
    checkRange(ctx, "walkingLeadTime", a.walkingLeadTime, 1.5, 8.0)
    assert(type(a.occlusion) == "boolean", ctx .. ".occlusion not bool")
    validateCue(ctx .. ".turn", a.turn, "turn")
    validateCue(ctx .. ".uTurn", a.uTurn, "uTurn")
    validateCue(ctx .. ".arrive", a.arrive, "arrive")
end

-- Built-in catalog across all 3 scopes
local storePath = "/tmp/kiroshinav_test_profiles.json"
os.remove(storePath)
local store = Profiles.loadStore(storePath)

local EXPECTED_BUILTIN_COUNTS = { driving = 10, walking = 10, audio = 4 }

for _, scope in ipairs({ "driving", "walking", "audio" }) do
    local list = Profiles.list(scope, store)
    local expCount = EXPECTED_BUILTIN_COUNTS[scope]
    assert(#list == expCount, scope .. " expected " .. expCount .. " built-in profiles, got " .. #list)
    print(string.format("[%s] %d built-in profiles:", scope, #list))
    for _, entry in ipairs(list) do
        assert(entry.builtin == true, "expected builtin=true")
        assert(type(entry.name) == "string" and #entry.name > 0)
        assert(entry.description == nil or type(entry.description) == "string")
        local cfg = Config.reset()
        -- Verify protected fields remain untouched
        if scope == "driving" then
            cfg.driving.enabled = false
            cfg.driving.calloutStyle = "ground"
            cfg.driving.showCallout = false
            cfg.driving.calloutTextScale = 0.0
            cfg.driving.destinationRadius = 0.0
        elseif scope == "walking" then
            cfg.walking.enabled = false
            cfg.walking.calloutStyle = "ground"
            cfg.walking.showCallout = false
            cfg.walking.calloutTextScale = 1.25
            cfg.walking.destinationRadius = 1.50
        elseif scope == "audio" then
            cfg.audio.enabled = false
            cfg.audio.masterVolume = 1.23
            cfg.audio.drivingEnabled = false
            cfg.audio.drivingVolume = 0.44
            cfg.audio.walkingEnabled = false
            cfg.audio.walkingVolume = 0.33
        end

        local ok, snap = Profiles.apply(scope, entry, cfg)
        assert(ok and snap ~= nil, "Profiles.apply failed for " .. entry.name)

        if scope == "driving" then
            assert(cfg.driving.enabled == false, "driving.enabled was clobbered")
            assert(cfg.driving.calloutStyle == "ground", "driving.calloutStyle was clobbered")
            assert(cfg.driving.showCallout == false, "driving.showCallout was clobbered")
            assert(math.abs(cfg.driving.calloutTextScale - 0.0) < 1e-6, "driving.calloutTextScale was clobbered")
            assert(math.abs(cfg.driving.destinationRadius - 0.0) < 1e-6, "driving.destinationRadius was clobbered")
            validateDriving(entry.name, cfg.driving)
            for pm = 0, 2 do
                Previews.drawBeamPreview({}, 0, 0, 390, 104, {
                    rgb = { 96, 220, 245 }, profile = cfg.driving, cfg = cfg, isDriving = true, previewMode = pm, timeSec = 1.25,
                })
            end
        elseif scope == "walking" then
            assert(cfg.walking.enabled == false, "walking.enabled was clobbered")
            assert(cfg.walking.calloutStyle == "ground", "walking.calloutStyle was clobbered")
            assert(cfg.walking.showCallout == false, "walking.showCallout was clobbered")
            assert(math.abs(cfg.walking.calloutTextScale - 1.25) < 1e-6, "walking.calloutTextScale was clobbered")
            assert(math.abs(cfg.walking.destinationRadius - 1.50) < 1e-6, "walking.destinationRadius was clobbered")
            validateWalking(entry.name, cfg.walking)
            for pm = 0, 2 do
                Previews.drawBeamPreview({}, 0, 0, 390, 104, {
                    rgb = { 96, 220, 245 }, profile = cfg.walking, cfg = cfg, isDriving = false, previewMode = pm, timeSec = 1.25,
                })
            end
        elseif scope == "audio" then
            assert(cfg.audio.enabled == false, "audio.enabled was clobbered")
            assert(math.abs(cfg.audio.masterVolume - 1.23) < 1e-6, "masterVolume clobbered")
            assert(cfg.audio.drivingEnabled == false and math.abs(cfg.audio.drivingVolume - 0.44) < 1e-6, "driving mix clobbered")
            assert(cfg.audio.walkingEnabled == false and math.abs(cfg.audio.walkingVolume - 0.33) < 1e-6, "walking mix clobbered")
            validateAudio(entry.name, cfg.audio)
            -- Audition simulation across all cue types with 110ms Wwise startup delay.
            cfg.audio.enabled = true
            cfg.audio.drivingEnabled = true
            simStartupLatency = 0.110
            for _, ev in ipairs({ "left", "sbend", "uturn_left", "arrive" }) do
                spawnedVoices = {}
                simClock = 0.0
                local played = Audio.auditionTrace(ev, cfg, true)
                assert(played == true, "auditionTrace failed for " .. entry.name .. " / " .. ev)
                for _ = 1, 140 do
                    simClock = simClock + 0.016
                    Audio.update(0.016, { x = 0, y = 0, z = 0 }, cfg)
                end
                assert(#spawnedVoices > 0, "No voices spawned for " .. entry.name .. " / " .. ev)
                for _, v in ipairs(spawnedVoices) do
                    assert(v.stopAt ~= nil, "Voice never received Stop() for " .. entry.name .. " / " .. ev)
                    local audibleBeforeStop = v.stopAt - v.startAt
                    assert(audibleBeforeStop >= 0.075, string.format(
                        "Voice stopped too early after Wwise start for %s/%s: %.3fs (stop=%.3f start=%.3f)",
                        entry.name, ev, audibleBeforeStop, v.stopAt, v.startAt))
                    for _, ge in ipairs(v.gainEvents) do
                        assert(ge.at >= v.startAt + 0.025, string.format(
                            "VoiceSetGain fired before Wwise start for %s/%s: at=%.3f start=%.3f",
                            entry.name, ev, ge.at, v.startAt))
                    end
                end
            end
            -- Non-sweep stopTrace must not call StopOn across idle emitters.
            stopOnCalls = 0
            Audio.stopTrace(0.03)
            assert(stopOnCalls == 0, "stopTrace(0.03) without sweepAll should not call StopOn on idle emitters")
            simStartupLatency = 0.0
            for _, ck in ipairs({ "turn", "uTurn", "arrive" }) do
                Previews.drawEnvelopePreview({}, 0, 0, 390, 88, {
                    rgb = { 96, 220, 245 },
                    cueCfg = cfg.audio[ck],
                    patchTag = entry.name,
                    showFinalGhost = (ck == "arrive"),
                    playAge = 0.1,
                    playIsFinal = false,
                })
            end
        end

        local matched = Profiles.detectMatch(scope, cfg, store)
        assert(matched and matched.id == entry.id, "detectMatch mismatch for " .. scope .. "/" .. entry.name .. " -> " .. tostring(matched and matched.id))
        if entry.description and entry.description ~= "" then
            print("  OK: " .. entry.name .. " - " .. entry.description)
        else
            print("  OK: " .. entry.name)
        end
    end
end

-- Custom save / load / overwrite / revert / delete / corrupt-file handling
local cfg = Config.reset()
cfg.walking.coreWidth = 1.42
cfg.walking.showCallout = false
cfg.walking.calloutLuminosity = 0.0

local saved, err = Profiles.saveCustom("walking", "My Walking Setup", "Personal stealth walking config", cfg, store, storePath)
assert(saved and not err, "saveCustom failed: " .. tostring(err))
assert(saved.builtin == false)

-- Reload store from disk and verify round-trip
local reloaded = Profiles.loadStore(storePath)
local wList = Profiles.list("walking", reloaded)
assert(#wList == EXPECTED_BUILTIN_COUNTS.walking + 1, "Expected walking profiles + 1 after custom save, got " .. #wList)
local m = Profiles.detectMatch("walking", cfg, reloaded)
assert(m and m.id == saved.id, "Reloaded custom profile failed to match")

-- Apply a built-in preset, then revert to the previous custom setup.
local okApply, prevSnap = Profiles.apply("walking", wList[2], cfg)
assert(okApply and prevSnap)
assert(math.abs(cfg.walking.coreWidth - 1.42) > 0.01, "Built-in apply did not modify walking beam settings")
assert(cfg.walking.showCallout == false, "Built-in apply should preserve protected showCallout")
assert(Profiles.applySnapshot("walking", prevSnap, cfg))
assert(math.abs(cfg.walking.coreWidth - 1.42) < 1e-5, "Revert failed to restore coreWidth")
assert(cfg.walking.showCallout == false, "Revert failed to preserve showCallout")
assert(cfg.walking.calloutLuminosity == 0.0, "Revert failed to restore calloutLuminosity")

-- Overwrite custom profile in place
cfg.walking.coreWidth = 1.77
local updated = Profiles.overwriteCustom("walking", saved.id, cfg, reloaded, storePath)
assert(updated == true, "overwriteCustom failed")
local reloaded2 = Profiles.loadStore(storePath)
local m2 = Profiles.detectMatch("walking", cfg, reloaded2)
assert(m2 and m2.id == saved.id, "Overwritten custom profile failed to match")

-- Cannot delete built-in
assert(Profiles.deleteCustom("walking", wList[1].id, reloaded2, storePath) == false, "Should not delete builtin")
-- Can delete custom
assert(Profiles.deleteCustom("walking", saved.id, reloaded2, storePath) == true, "deleteCustom failed")
local reloaded3 = Profiles.loadStore(storePath)
assert(#Profiles.list("walking", reloaded3) == EXPECTED_BUILTIN_COUNTS.walking, "Expected built-in walking profiles after delete")

-- Corrupt profiles.json resilience
local f = io.open(storePath, "w"); f:write("{corrupt json"); f:close()
local recovered = Profiles.loadStore(storePath)
assert(#Profiles.list("driving", recovered) == EXPECTED_BUILTIN_COUNTS.driving, "Corrupt profiles.json should still provide builtins")

os.remove(storePath)

-- Smoke-test init.lua UI draw path (all tabs, profile bar, save/load/revert).
local hooks = {}
_G.registerForEvent = function(ev, fn) hooks[ev] = fn end
_G.registerInput = function() end
_G.ImGuiCond = { FirstUseEver = 4, Always = 1 }
_G.ImGuiCol = { Text = 0 }
_G.ImGuiWindowFlags = { AlwaysAutoResize = 64 }
local origSave = Config.save
Config.save = function() return true end
_G.ImGui = setmetatable({
    Begin = function() return true end,
    End = function() end,
    BeginTabBar = function() return true end,
    EndTabBar = function() end,
    BeginTabItem = function() return true end,
    EndTabItem = function() end,
    CollapsingHeader = function() return true end,
    Checkbox = function(_, v) return v, false end,
    SliderFloat = function(_, v) return v, false end,
    Combo = function(_, idx) return idx, false end,
    Button = function() return false end,
    SmallButton = function() return false end,
    InputText = function(_, buf) return buf, false end,
    IsItemHovered = function() return false end,
    BeginPopupModal = function() return false end,
    EndPopup = function() end,
    OpenPopup = function() end,
    CloseCurrentPopup = function() end,
    GetCursorScreenPos = function() return 0, 0 end,
    GetContentRegionAvail = function() return 400, 400 end,
    GetWindowDrawList = function() return {} end,
    InvisibleButton = function() return false end,
    TextWrapped = function() end,
    PushStyleColor = function() end,
    PopStyleColor = function() end,
}, {
    __index = function() return function() end end
})
-- Run init.lua (test.sh isolates cwd in a temp dir so config.json/profiles.json stay clean).
local modApi = dofile(MOD_DIR .. "/init.lua")
assert(hooks.onInit and hooks.onOverlayOpen and hooks.onDraw and hooks.onOverlayClose)
assert(type(modApi) == "table" and modApi.perf ~= nil, "init.lua must return public API table with perf")
assert(type(modApi.triggerPulse) == "function" and type(modApi.toggleEnabled) == "function"
    and type(modApi.setEnabled) == "function" and type(modApi.isEnabled) == "function",
    "init.lua must expose triggerPulse, toggleEnabled, setEnabled, isEnabled")
hooks.onInit()
assert(modApi.isEnabled() == true, "mod should start enabled")
assert(modApi.triggerPulse() == true, "dot-call triggerPulse() should succeed when enabled")
assert(modApi:triggerPulse("controller_combo", true) == true, "colon-call triggerPulse() should succeed")
assert(modApi.setEnabled(false) == false and modApi.isEnabled() == false, "dot-call setEnabled(false) should disable mod")
assert(modApi.triggerPulse() == false, "triggerPulse() should return false while disabled")
assert(modApi:setEnabled(true) == true and modApi:isEnabled() == true, "colon-call setEnabled(true) should re-enable mod")
assert(modApi.toggleEnabled() == false and modApi:toggleEnabled() == true, "toggleEnabled should flip enabled state")
hooks.onOverlayOpen()
hooks.onDraw()
hooks.onOverlayClose()
Config.save = origSave

-- Smoke-test Callouts and Audio table-based APIs directly.
local Callouts = require("callouts")
local smokeCfg = Config.reset()
smokeCfg.audio.enabled = true
smokeCfg.audio.drivingEnabled = true
smokeCfg.driving.calloutLuminosity = 1.0
local mockView = {
    origin = { x = 0, y = 0, z = 1.8 },
    forward = { x = 0, y = 1, z = 0 },
    right = { x = 1, y = 0, z = 0 },
    up = { x = 0, y = 0, z = 1 },
    tanHalfFov = 0.577,
    aspect = 16 / 9,
    w = 1920,
    h = 1080,
}
local mockSamples = {
    { x = 0, y = 0, z = 0, s = 0, arc = 0 },
    { x = 0, y = 12, z = 0, s = 12, arc = 12 },
    { x = 0, y = 24, z = 0, s = 24, arc = 24 },
    { x = -12, y = 32, z = 0, s = 38, arc = 38 },
}
local turnM = { kind = "turn", dir = "left", severity = "turn", angle = 90, angleDeg = 90, bendTightness = 0.7, s = 24, idx = 3, pos = { x = 0, y = 24, z = 0 }, tx = 0, ty = 1 }
local destM = { kind = "dest", dir = "none", angle = 0, s = 14, idx = 4, pos = { x = -12, y = 32, z = 0 }, tx = -1, ty = 0 }
local portalM = { kind = "portal", dir = "none", angle = 0, s = 14, idx = 4, pos = { x = -12, y = 32, z = 0 }, tx = -1, ty = 0 }
for _, style in ipairs({ "icon", "ground" }) do
    smokeCfg.driving.calloutStyle = style
    for _, mItem in ipairs({ turnM, destM, portalM }) do
        Callouts.drawTurnCallout({}, mockView, mItem, {
            rgb = { 96, 220, 245 },
            alpha = 0.9,
            isDriving = true,
            playerPos = { x = 0, y = 0, z = 0 },
            cfg = smokeCfg,
            pulseBoost = 0.5,
            samples = mockSamples,
            occMap = {},
            timeSec = 1.2,
            urgency = 0.2,
            lumBoost = 1.0,
        })
    end
end
Callouts.drawDestinationRing({}, mockView, destM.pos, { radius = 2.0, zOffset = 0.08, rgb = { 96, 220, 245 }, alpha = 0.85, timeSec = 1.2 })
Callouts.drawPortalThreshold({}, mockView, portalM, { radius = 1.8, zOffset = 0.08, rgb = { 96, 220, 245 }, alpha = 0.85, timeSec = 1.2 })
Callouts.drawUTurnIndicator({}, mockView, { rgb = { 96, 220, 245 }, alpha = 0.9, pulseBoost = true, timeSec = 1.2, lumBoost = 1.0, cfg = smokeCfg })
do
    local PerfMod = require("perf")
    local prevPerf = PerfMod.enabled
    PerfMod.enabled = true

    PerfMod.curDrawOps = 0
    Callouts.drawUTurnIndicator({}, mockView, { rgb = { 96, 220, 245 }, alpha = 0.9, pulseBoost = true, timeSec = 1.2, lumBoost = 1.0, cfg = smokeCfg })
    local ops1080 = PerfMod.curDrawOps
    assert(ops1080 > 0 and ops1080 <= 310, "1080p U-turn HUD draw ops must stay <= 310, got " .. tostring(ops1080))

    local mockView1440 = {
        origin = mockView.origin, forward = mockView.forward, right = mockView.right, up = mockView.up,
        tanHalfFov = mockView.tanHalfFov, aspect = mockView.aspect, w = 2560, h = 1440,
    }
    PerfMod.curDrawOps = 0
    Callouts.drawUTurnIndicator({}, mockView1440, { rgb = { 96, 220, 245 }, alpha = 0.9, pulseBoost = true, timeSec = 1.2, lumBoost = 1.0, cfg = smokeCfg })
    local ops1440 = PerfMod.curDrawOps
    assert(ops1440 > 0 and ops1440 <= 350, "1440p U-turn HUD draw ops must stay <= 350 (was 899), got " .. tostring(ops1440))

    PerfMod.enabled = prevPerf
end

Audio.resetRouteMemory()
spawnedVoices = {}
simClock = 10.0
Audio.onPulse({
    maneuver = turnM,
    routeSamples = mockSamples,
    playerPos = { x = 0, y = 0, z = 0 },
    isDriving = true,
    speed = 15.0,
    cfg = smokeCfg,
    now = simClock,
    pulseReach = 120.0,
    urgency = 0.0,
})
assert(#spawnedVoices > 0, "Audio.onPulse did not emit any voices")
spawnedVoices = {}
simClock = 25.0
Audio.checkManeuver({
    maneuver = turnM,
    destManeuver = destM,
    routeSamples = mockSamples,
    playerPos = { x = 0, y = 0, z = 0 },
    isDriving = true,
    speed = 15.0,
    cfg = smokeCfg,
    now = simClock,
    urgency = 0.0,
})
assert(#spawnedVoices > 0, "Audio.checkManeuver did not emit arrival voices")

-- Test Immersive Cyberware Radar lens gating branches.
local mockRadarRecord = nil
local mockRadarStatVal = 0.0
local mockIcSettingRadar = true
local mockIsReplacer = false
local mockPlayer = {
    GetEntityID = function() return 42 end,
    IsReplacer = function() return mockIsReplacer end,
}
_G.IsDefined = function(x) return x ~= nil end
_G.TweakDB = {
    GetRecord = function(_, id)
        if id == "BaseStats.RadarEquipped" then return mockRadarRecord end
        return nil
    end,
}
local mockIcNewCalls = 0
local mockStatsGetCalls = 0
_G.NewObject = function(cls)
    if cls == "ImmersiveCyberware.Settings.ICSettings" then
        mockIcNewCalls = mockIcNewCalls + 1
        return { radar = mockIcSettingRadar }
    end
    return nil
end
Game.GetStatsSystem = function()
    mockStatsGetCalls = mockStatsGetCalls + 1
    return {
        GetStatValue = function(_, eid, stat)
            assert(eid == 42 and stat == "RADAR_STAT_ENUM", "Unexpected GetStatValue args")
            return mockRadarStatVal
        end,
    }
end

World.resetImmersiveCyberwareCache()
mockRadarRecord = nil
assert(World.isImmersiveCyberwareInstalled() == false, "Should report IC not installed")
assert(World.hasRadarLens(mockPlayer) == true, "Should allow nav when IC not installed")
assert(mockIcNewCalls == 0 and mockStatsGetCalls == 0, "Should skip IC/Stats calls when IC not installed")

World.resetImmersiveCyberwareCache()
mockRadarRecord = { StatType = function() return "RADAR_STAT_ENUM" end }
mockRadarStatVal = 0.0
mockIcSettingRadar = true
mockIsReplacer = false
assert(World.isImmersiveCyberwareInstalled() == true, "Should detect IC installed")
assert(World.hasRadarLens(mockPlayer) == false, "Should block nav when Radar lens unequipped")
assert(mockIcNewCalls == 1 and mockStatsGetCalls == 1, "First check should fetch ICSettings and StatsSystem once")

mockRadarStatVal = 1.0
World.tickCaches(0.25)
assert(World.hasRadarLens(mockPlayer) == true, "Should allow nav when Radar lens equipped")
assert(mockIcNewCalls == 1 and mockStatsGetCalls == 1, "Cached ICSettings and StatsSystem should be reused within TTL")

mockRadarStatVal = 0.0
mockIcSettingRadar = false
World.invalidateImmersiveCyberwareSetting()
assert(World.hasRadarLens(mockPlayer) == true, "Should allow nav immediately after IC Radar setting invalidated")
assert(mockIcNewCalls == 2, "Invalidate should trigger one fresh ICSettings read")

mockIcSettingRadar = true
assert(World.hasRadarLens(mockPlayer) == true, "Cached IC Radar=false should hold before TTL expiry")
assert(mockIcNewCalls == 2, "Cached ICSettings should not re-instantiate before TTL")
World.tickCaches(10.5)
assert(World.hasRadarLens(mockPlayer) == false, "TTL expiry should refresh ICSettings and StatsSystem")
assert(mockIcNewCalls == 3 and mockStatsGetCalls == 2, "TTL expiry should refresh both ICSettings and StatsSystem once")

mockIsReplacer = true
assert(World.hasRadarLens(mockPlayer) == true, "Should allow nav during replacer sequence")

World.resetImmersiveCyberwareCache()
_G.TweakDB = nil
_G.NewObject = nil

-- Test Perf profiler: clock resolution, ring buffer percentiles, ray/draw counters, UI draw, and CSV recording.
local Perf = require("perf")
assert(Perf.enabled == false, "Perf must default to disabled")
local clkSrc, clkRes = Perf.getClockInfo()
assert(type(clkSrc) == "string" and clkSrc ~= "none", "Perf failed to initialize a clock: " .. tostring(clkSrc))
assert(type(clkRes) == "number" and clkRes >= 0.0, "Perf clock resolution must be non-negative")

Perf.reset()
Perf.setEnabled(true)
local recCsvPath = "test_perf_trace.csv"
assert(Perf.startRecording(10.0, recCsvPath) == true, "Perf.startRecording failed")
for f = 1, 20 do
    Perf.beginUpdate(0.016)
    Perf.curRayGround = (f == 1) and 40 or 0
    Perf.curRayOccS = (f % 2 == 0) and 25 or 0
    Perf.curRayOccV = (f % 2 == 0) and 10 or 0
    Perf.curRayOccD = (f % 2 == 0) and 10 or 0
    Perf.endUpdate(0.02, 0.01, 0.01, (f % 5 == 0) and 0.40 or 0.0, (f % 2 == 0) and 0.35 or 0.0, {
        isDriving = true,
        visible = true,
        pulseActive = (f > 10),
        pulseWaves = (f > 10) and 2 or 0,
        routeTick = (f == 1 or f % 5 == 0),
        routeRebuilt = (f == 1),
        occRan = (f % 2 == 0),
        samples = 140,
    })
    Perf.beginDraw()
    Perf.markOverlayStart(false)
    Perf.endDraw(0.02, 0.18, 0.04, 150, 32, false)
end
local okStop, stopMsg = Perf.stopRecording()
assert(okStop == true, "Perf.stopRecording failed: " .. tostring(stopMsg))

local pSnap = Perf.getSummary(true)
assert(pSnap.totalFrames == 20, "Expected 20 recorded perf frames, got " .. tostring(pSnap.totalFrames))
assert(pSnap.totalOccTicks == 10, "Expected 10 occ ticks, got " .. tostring(pSnap.totalOccTicks))
assert(pSnap.totalRebuilds == 1, "Expected 1 route rebuild, got " .. tostring(pSnap.totalRebuilds))
assert(pSnap.stats.occRays.mean == 45.0, "Expected mean 45 occ rays, got " .. tostring(pSnap.stats.occRays.mean))
assert(pSnap.stats.rebuildRay.mean == 40.0, "Expected 40 rebuild rays, got " .. tostring(pSnap.stats.rebuildRay.mean))
assert(pSnap.stats.drawBeam.mean == 150.0, "Expected 150 beam draws, got " .. tostring(pSnap.stats.drawBeam.mean))
assert(pSnap.stats.steadyMod.n == 10 and pSnap.stats.pulseMod.n == 10, "Expected 10 steady and 10 pulse frames")

local csvFile = assert(io.open(recCsvPath, "r"), "Perf CSV file was not written")
local csvLines = {}
for line in csvFile:lines() do csvLines[#csvLines + 1] = line end
csvFile:close()
assert(#csvLines == 22, "Expected 1 meta + 1 header + 20 data rows in CSV, got " .. tostring(#csvLines))
assert(csvLines[1]:sub(1, 8) == "# clock=", "Missing CSV meta header")
assert(csvLines[2]:find("frame_mod_ms", 1, true) ~= nil, "Missing frame_mod_ms header")

-- Verify UI.draw renders with Profiler enabled and exercises Setup/Audio/Advanced structure & controls
local UI = require("ui")
local seenTabs = {}
local seenCheckboxes = {}
local origBeginTabItem = ImGui.BeginTabItem
local origCheckbox = ImGui.Checkbox
local origCombo = ImGui.Combo
local comboOverrides = {}
local checkboxOverrides = {}

ImGui.BeginTabItem = function(lbl)
    seenTabs[lbl] = (seenTabs[lbl] or 0) + 1
    return true
end
ImGui.Checkbox = function(lbl, v)
    seenCheckboxes[lbl] = (seenCheckboxes[lbl] or 0) + 1
    if checkboxOverrides[lbl] ~= nil then
        local nv = checkboxOverrides[lbl]
        checkboxOverrides[lbl] = nil
        return nv, (nv ~= v)
    end
    return v, false
end
ImGui.Combo = function(lbl, idx)
    if comboOverrides[lbl] ~= nil then
        local nv = comboOverrides[lbl]
        comboOverrides[lbl] = nil
        return nv, true
    end
    return idx, false
end

local uiTestCfg = Config.reset()
local uiCtx = {
    cfg = uiTestCfg,
    onResetAll = function() return uiTestCfg end,
    profileStore = Profiles.loadStore("test_profiles_perf.json"),
    state = {
        visible = true, reason = "ok", isDriving = true, speed = 22.0, moveSpeed = 22.0,
        horizon = 130.0, activeManeuver = turnM, wrongWay = false, uTurnDir = "left",
    },
    currentRoute = { kind = "poi", state = "waypoint", totalDist = 250.0, samples = mockSamples },
    routeRebuilds = 1,
    lastError = nil,
    runtimeSec = 10.0,
    configPath = "test_cfg_perf.json",
    profilesPath = "test_profiles_perf.json",
    triggerPulse = function() return true end,
}

UI.draw(uiCtx)
assert(seenTabs["Setup"] == 1, "Expected top-level Setup tab")
assert(seenTabs["Audio"] == 1, "Expected top-level Audio tab")
assert(seenTabs["Advanced"] == 1, "Expected top-level Advanced tab")
assert(seenTabs["Volume##aud_tab_vol"] == 1, "Expected Audio -> Volume sub-tab")
assert(seenTabs["Cues##aud_tab_cues"] == 1, "Expected Audio -> Cues sub-tab")
assert(seenTabs["Synth Designer##aud_tab_synth"] == 1, "Expected Audio -> Synth Designer sub-tab")
assert(seenTabs["Driving##adv_drv"] == 1 and seenTabs["Walking##adv_wlk"] == 1 and seenTabs["Colors##adv_col"] == 1 and seenTabs["Pulse##adv_pls"] == 1 and seenTabs["Route##adv_route"] == 1 and seenTabs["Occlusion##adv_occ"] == 1 and seenTabs["Wrong Way##adv_uturn"] == 1, "Missing Advanced sub-tabs")
for _, tag in ipairs({ "drv", "wlk" }) do
    assert(seenTabs["Beam##mode_beam_" .. tag] == 1, "Missing Beam sub-tab for " .. tag)
    assert(seenTabs["Beam Layers##mode_layers_" .. tag] == 1, "Missing Beam Layers sub-tab for " .. tag)
    assert(seenTabs["Shared##lyr_shared_" .. tag] == 1, "Missing Shared layer sub-tab for " .. tag)
    assert(seenTabs["Center Line##lyr_core_" .. tag] == 1, "Missing Center Line sub-tab for " .. tag)
    assert(seenTabs["Center Glow##lyr_shell_" .. tag] == 1, "Missing Center Glow sub-tab for " .. tag)
    assert(seenTabs["Outer Rails##lyr_rib_" .. tag] == 1, "Missing Outer Rails sub-tab for " .. tag)
    assert(seenTabs["Callouts##mode_call_" .. tag] == 1, "Missing Callouts sub-tab for " .. tag)
    assert(seenTabs["Icons##call_icons_" .. tag] == 1, "Missing Callouts Icons sub-tab for " .. tag)
    assert(seenTabs["Behavior##call_beh_" .. tag] == 1, "Missing Callouts Behavior sub-tab for " .. tag)
    assert(seenTabs["Pulse##mode_pls_" .. tag] == 1, "Missing Pulse sub-tab for " .. tag)
end
assert(seenCheckboxes["Event-Based Pulse"] == 1 and seenCheckboxes["Timer-Based Pulse"] == 1, "Missing simplified Pulse checkboxes")
assert(seenCheckboxes["Shared Near/Far Fade##drv"] == 1 and seenCheckboxes["Shared Luminosity##drv"] == 1 and seenCheckboxes["Shared Pulse Decay##drv"] == 1, "Missing inverted Shared layer checkboxes")
assert(seenCheckboxes["Color by Marker Type"] == 1, "Expected Color by Marker Type once in Advanced -> Colors")
assert(seenCheckboxes["(Enhanced Vehicle System) Vehicle Off"] == 1, "Expected full EVS auto-hide label once")
assert(seenCheckboxes["(Immersive Cyberware) No Radar Lens"] == 1, "Expected full IC auto-hide label once")
assert(seenCheckboxes["Combat"] == 1, "Auto-Hide Combat must not be duplicated in Advanced")

-- Verify unified Turn Indicator on Setup sets both Driving and Walking to Ground Chevrons (index 1)
comboOverrides["Turn Indicator##setup_turn"] = 1
UI.draw(uiCtx)
assert(uiTestCfg.driving.showCallout == true and uiTestCfg.driving.calloutStyle == "ground", "Setup Turn Indicator failed to set driving ground chevrons")
assert(uiTestCfg.walking.showCallout == true and uiTestCfg.walking.calloutStyle == "ground", "Setup Turn Indicator failed to set walking ground chevrons")

-- Verify instant-apply Driving preset on Setup preserves protected ground chevrons
comboOverrides["##setup_style_driving"] = 1 -- Thin Thread
UI.draw(uiCtx)
assert(uiTestCfg.driving.calloutStyle == "ground", "Instant-apply preset clobbered driving calloutStyle")
assert(uiTestCfg.driving.coreLuminosity > 0.1, "Instant-apply preset did not load Thin Thread beam")

-- Verify Distance Text defaults off, and unified toggle turns both modes on -> off
assert(uiTestCfg.driving.calloutTextScale == 0.0 and uiTestCfg.walking.calloutTextScale == 0.0, "Distance Text should default off for both modes")
checkboxOverrides["Distance Text##setup_dist"] = true
UI.draw(uiCtx)
assert(uiTestCfg.driving.calloutTextScale > 0.01 and uiTestCfg.walking.calloutTextScale > 0.01, "Distance Text on did not restore both modes")
checkboxOverrides["Distance Text##setup_dist"] = false
UI.draw(uiCtx)
assert(uiTestCfg.driving.calloutTextScale == 0.0 and uiTestCfg.walking.calloutTextScale == 0.0, "Distance Text off did not zero both modes")

ImGui.BeginTabItem = origBeginTabItem
ImGui.Checkbox = origCheckbox
ImGui.Combo = origCombo
os.remove("test_cfg_perf.json")
os.remove("test_profiles_perf.json")

-- Verify draw op counting works in Render + Callouts when enabled and stays zero when disabled.
Perf.curDrawOps = 0
Callouts.drawDestinationRing({}, mockView, destM.pos, { radius = 2.0, zOffset = 0.08, rgb = { 96, 220, 245 }, alpha = 0.85, timeSec = 1.2 })
assert(Perf.curDrawOps > 0, "Expected Perf.curDrawOps > 0 during draw when Perf.enabled")

-- Verify Config.hasVisibleSteady and Render.drawSplineBeam zero-work / active paths.
local defCfg = Config.deepCopy(Config.DEFAULTS)
assert(Config.hasVisibleSteady(defCfg.driving, true) == false, "Default driving must be hidden at rest")
assert(Config.hasVisibleSteady(defCfg.walking, false) == false, "Default walking must be hidden at rest")
local steadyCfg = Config.deepCopy(Config.DEFAULTS)
steadyCfg.driving.coreLuminosity = 0.8
assert(Config.hasVisibleSteady(steadyCfg.driving, true) == true, "Visible core must report hasVisibleSteady == true")

local Render = require("render")
Perf.curDrawOps = 0
Render.drawSplineBeam({}, mockView, mockSamples, {
    rgb = { 96, 220, 245 }, zOffset = 0.09,
    steadyMaskFn = Render.makeLayerSteadyMasks(defCfg.driving, 40.0, true),
    pulseMaskFn = nil, occlusionMap = {}, cfg = defCfg, profile = defCfg.driving,
    isDriving = true, lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0, y = 0, z = 0 }, speed = 0.0,
})
assert(Perf.curDrawOps == 0, "Hidden-at-rest driving beam must emit 0 draw ops")

Perf.curDrawOps = 0
Render.drawSplineBeam({}, mockView, mockSamples, {
    rgb = { 96, 220, 245 }, zOffset = 0.09,
    steadyMaskFn = Render.makeLayerSteadyMasks(steadyCfg.driving, 40.0, true),
    pulseMaskFn = nil, occlusionMap = {}, cfg = steadyCfg, profile = steadyCfg.driving,
    isDriving = true, lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0, y = 0, z = 0 }, speed = 0.0,
})
assert(Perf.curDrawOps > 0, "Visible steady beam must emit draw ops")
local fullSteadyOps = Perf.curDrawOps
-- Verify spatial smoothstep wipe masks incoming/outgoing halves cleanly.
Perf.curDrawOps = 0
Render.drawSplineBeam({}, mockView, mockSamples, {
    rgb = { 96, 220, 245 }, zOffset = 0.09,
    steadyMaskFn = Render.makeLayerSteadyMasks(steadyCfg.driving, 40.0, true),
    pulseMaskFn = nil, occlusionMap = {}, cfg = steadyCfg, profile = steadyCfg.driving,
    isDriving = true, lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0, y = 0, z = 0 }, speed = 0.0,
    wipeDir = 1, wipeFront = -4.0, wipeBand = 16.0,
})
assert(Perf.curDrawOps == 0, "wipeDir=1 before start must emit 0 ops, got " .. tostring(Perf.curDrawOps))
Perf.curDrawOps = 0
Render.drawSplineBeam({}, mockView, mockSamples, {
    rgb = { 96, 220, 245 }, zOffset = 0.09,
    steadyMaskFn = Render.makeLayerSteadyMasks(steadyCfg.driving, 40.0, true),
    pulseMaskFn = nil, occlusionMap = {}, cfg = steadyCfg, profile = steadyCfg.driving,
    isDriving = true, lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0, y = 0, z = 0 }, speed = 0.0,
    wipeDir = 1, wipeFront = 22.0, wipeBand = 12.0,
})
assert(Perf.curDrawOps > 0 and Perf.curDrawOps < fullSteadyOps,
    string.format("wipeDir=1 mid-sweep must emit partial ops (0 < %d < %d)", Perf.curDrawOps, fullSteadyOps))
Perf.curDrawOps = 0
Render.drawSplineBeam({}, mockView, mockSamples, {
    rgb = { 96, 220, 245 }, zOffset = 0.09,
    steadyMaskFn = Render.makeLayerSteadyMasks(steadyCfg.driving, 40.0, true),
    pulseMaskFn = nil, occlusionMap = {}, cfg = steadyCfg, profile = steadyCfg.driving,
    isDriving = true, lumBoost = 1.0, alphaMult = 1.0, playerPos = { x = 0, y = 0, z = 0 }, speed = 0.0,
    wipeDir = -1, wipeFront = 60.0, wipeBand = 12.0,
})
assert(Perf.curDrawOps == 0, "wipeDir=-1 past end must emit 0 ops, got " .. tostring(Perf.curDrawOps))

-- Regression test: near-fade zone must not flare/distort pulseRibbonRadius near the player.
do
    local shockCfg = Config.reset()
    local wPresets = Profiles.list("walking", store)
    local shockEntry = nil
    for _, e in ipairs(wPresets) do
        if e.name == "Shockwave" then shockEntry = e; break end
    end
    assert(shockEntry ~= nil, "Missing Shockwave walking preset")
    Profiles.apply("walking", shockEntry, shockCfg)
    -- Isolate ribbon layer only so every emitted quad belongs to left/right outer rails.
    shockCfg.walking.coreWidth, shockCfg.walking.pulseCoreWidth = 0.0, 0.0
    shockCfg.walking.shellWidth, shockCfg.walking.pulseShellWidth = 0.0, 0.0

    local straightSamples = {}
    for i = 0, 40 do
        local y = i * 0.5
        straightSamples[#straightSamples + 1] = { x = 0.0, y = y, z = 0.0, s = y, arc = y }
    end
    local straightRoute = { samples = straightSamples, playerArc = 0.0 }
    local effOff = Config.effectiveNearOffset(shockCfg.walking, false, 0.0)
    local waves = {{
        elapsed = 0.12,
        speed = shockCfg.walking.pulseSpeed,
        reach = shockCfg.walking.pulseReach,
        startS = effOff,
        route = straightRoute,
        originArc = 0.0,
        startArc = effOff,
        reachArc = shockCfg.walking.pulseReach,
    }}

    local straightView = {
        origin = { x = 0.0, y = 0.0, z = 1.6 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        tanHalfFov = 0.577,
        aspect = 16 / 9,
        w = 1920,
        h = 1080,
    }
    local maxNearWorldRad = 0.0
    local nearSamplesSeen = 0
    local origQuad = ImGui.ImDrawListAddQuadFilled
    ImGui.ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4)
        local cx = (x1 + x2 + x3 + x4) * 0.25
        local cy = (y1 + y2 + y3 + y4) * 0.25
        -- For camera looking +Y from z=1.6, ground z=0.05 projects to ny = -(1.55 / (d * tanHalfFov))
        -- Screen y = h * (0.5 - 0.5 * ny) -> d = 1.55 / (tanHalfFov * ((cy / h - 0.5) * 2))
        local downNorm = (cy / straightView.h - 0.5) * 2.0
        if downNorm > 0.05 then
            local d = 1.55 / (straightView.tanHalfFov * downNorm)
            if d >= 2.0 and d <= 4.0 then
                local nx = (cx / straightView.w - 0.5) * 2.0
                local worldX = math.abs(nx) * d * straightView.tanHalfFov * straightView.aspect
                nearSamplesSeen = nearSamplesSeen + 1
                if worldX > maxNearWorldRad then maxNearWorldRad = worldX end
            end
        end
    end

    Render.drawSplineBeam({}, straightView, straightSamples, {
        rgb = { 96, 220, 245 }, zOffset = 0.05,
        steadyMaskFn = Render.makeLayerSteadyMasks(shockCfg.walking, 20.0, false),
        pulseMaskFn = Render.makeLayerPulseMasks(waves, shockCfg.walking, effOff, straightRoute, false),
        occlusionMap = {}, cfg = shockCfg, profile = shockCfg.walking,
        isDriving = false, lumBoost = 1.0, alphaMult = 1.0,
        playerPos = { x = 0.6, y = 0.0, z = 0.0 }, speed = 0.0,
    })
    ImGui.ImDrawListAddQuadFilled = origQuad
    assert(nearSamplesSeen > 0, "Expected near-fade rail quads to be drawn")
    assert(maxNearWorldRad < 0.20, string.format(
        "Near-player rail flared outward during peak pulse: max radius=%.3fm (expected near pulseRibbonRadius=0.08m)",
        maxNearWorldRad))
end

-- Regression test: slow morphing ribbon wavefront (Ridiculous Jellyfish) must glide smoothly
-- sub-sample by sub-sample instead of freezing and jumping across 0.45m / 1.15m route vertices.
do
    local jellyCfg = Config.reset()
    local wPresets = Profiles.list("walking", store)
    local jellyEntry = nil
    for _, e in ipairs(wPresets) do
        if e.name == "Ridiculous Jellyfish" then jellyEntry = e; break end
    end
    assert(jellyEntry ~= nil, "Missing Ridiculous Jellyfish walking preset")
    Profiles.apply("walking", jellyEntry, jellyCfg)
    jellyCfg.walking.coreWidth, jellyCfg.walking.pulseCoreWidth = 0.0, 0.0
    jellyCfg.walking.shellWidth, jellyCfg.walking.pulseShellWidth = 0.0, 0.0

    -- Coarse 0.45m walking grid (same as Route buildSpline sampleStep).
    local stepM = 0.45
    local straightSamples = {}
    for i = 0, 80 do
        local y = i * stepM
        straightSamples[#straightSamples + 1] = { x = 0.0, y = y, z = 0.0, s = y, arc = y }
    end
    local straightRoute = { samples = straightSamples, playerArc = 0.0 }
    local straightView = {
        origin = { x = 0.0, y = 0.0, z = 1.6 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        tanHalfFov = 0.577,
        aspect = 16 / 9,
        w = 1920,
        h = 1080,
    }
    local camH = 1.6 - jellyCfg.walking.groundOffset
    local midRad = (jellyCfg.walking.ribbonRadius + jellyCfg.walking.pulseRibbonRadius) * 0.5

    local midYs = {}
    local origQuad = ImGui.ImDrawListAddQuadFilled
    for k = 0, 8 do
        local elapsed = 1.00 + k * 0.015 -- 0.12m advance per frame at 8 m/s (well inside 0.45m vertex spacing)
        local waves = {{
            elapsed = elapsed,
            speed = jellyCfg.walking.pulseSpeed,
            reach = jellyCfg.walking.pulseReach,
            startS = 0.0,
            route = straightRoute,
            originArc = 0.0,
            startArc = 0.0,
            reachArc = jellyCfg.walking.pulseReach,
        }}
        local bestErr = 1e9
        local bestY = nil
        ImGui.ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4)
            local cx = (x1 + x2 + x3 + x4) * 0.25
            local cy = (y1 + y2 + y3 + y4) * 0.25
            local downNorm = (cy / straightView.h - 0.5) * 2.0
            if downNorm > 0.03 then
                local d = camH / (straightView.tanHalfFov * downNorm)
                if d >= 5.0 and d <= 18.0 then
                    local nx = (cx / straightView.w - 0.5) * 2.0
                    if nx > 0.0 then -- right rail only
                        local worldX = nx * d * straightView.tanHalfFov * straightView.aspect
                        local err = math.abs(worldX - midRad)
                        if err < bestErr then
                            bestErr = err
                            bestY = d
                        end
                    end
                end
            end
        end
        Render.drawSplineBeam({}, straightView, straightSamples, {
            rgb = { 96, 220, 245 }, zOffset = jellyCfg.walking.groundOffset,
            steadyMaskFn = Render.makeLayerSteadyMasks(jellyCfg.walking, 36.0, false),
            pulseMaskFn = Render.makeLayerPulseMasks(waves, jellyCfg.walking, 0.0, straightRoute, false),
            occlusionMap = {}, cfg = jellyCfg, profile = jellyCfg.walking,
            isDriving = false, lumBoost = 1.0, alphaMult = 1.0,
            playerPos = { x = 0.0, y = 0.0, z = 0.0 }, speed = 0.0,
        })
        assert(bestY ~= nil and bestErr < 0.08, string.format(
            "Wavefront midpoint missing or coarse at step %d (bestErr=%.3f)", k, bestErr))
        midYs[#midYs + 1] = bestY
    end
    ImGui.ImDrawListAddQuadFilled = origQuad

    local expectedDelta = jellyCfg.walking.pulseSpeed * 0.015 -- 0.12m
    for i = 2, #midYs do
        local dy = midYs[i] - midYs[i - 1]
        assert(dy > 0.04 and dy < 0.24, string.format(
            "Jellyfish wavefront stutter-stepped between frame %d and %d: dy=%.3fm (expected ~%.3fm)",
            i - 1, i, dy, expectedDelta))
    end

    -- Regression test: behind-V backFade tail [-1.2m..0m] must inherit pulse radius without X-crossing.
    local rearSamples = {}
    for i = -4, 14 do
        local y = i * 0.45
        rearSamples[#rearSamples + 1] = { x = 0.0, y = y, z = 0.0, s = y, arc = 10.0 + y }
    end
    local rearRoute = { samples = rearSamples, playerArc = 10.0 }
    local rearView = {
        origin = { x = 0.0, y = -3.0, z = 1.6 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        tanHalfFov = 0.577,
        aspect = 16 / 9,
        w = 1920,
        h = 1080,
    }
    local rearWaves = {{
        elapsed = 0.25,
        speed = jellyCfg.walking.pulseSpeed,
        reach = jellyCfg.walking.pulseReach,
        startS = 0.0,
        route = rearRoute,
        originArc = 10.0,
        startArc = 10.0,
        reachArc = 10.0 + jellyCfg.walking.pulseReach,
    }}
    local maxRearRad = 0.0
    local rearQuads = 0
    ImGui.ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4)
        local cx = (x1 + x2 + x3 + x4) * 0.25
        local cy = (y1 + y2 + y3 + y4) * 0.25
        local downNorm = (cy / rearView.h - 0.5) * 2.0
        if downNorm > 0.05 then
            local dCam = camH / (rearView.tanHalfFov * downNorm)
            local worldY = rearView.origin.y + dCam
            if worldY >= -1.2 and worldY <= 0.5 then
                local nx = (cx / rearView.w - 0.5) * 2.0
                local worldX = math.abs(nx) * dCam * rearView.tanHalfFov * rearView.aspect
                rearQuads = rearQuads + 1
                if worldX > maxRearRad then maxRearRad = worldX end
            end
        end
    end
    Render.drawSplineBeam({}, rearView, rearSamples, {
        rgb = { 96, 220, 245 }, zOffset = jellyCfg.walking.groundOffset,
        steadyMaskFn = Render.makeLayerSteadyMasks(jellyCfg.walking, 16.0, false),
        pulseMaskFn = Render.makeLayerPulseMasks(rearWaves, jellyCfg.walking, 0.0, rearRoute, false),
        occlusionMap = {}, cfg = jellyCfg, profile = jellyCfg.walking,
        isDriving = false, lumBoost = 1.0, alphaMult = 1.0,
        playerPos = { x = 0.0, y = 0.0, z = 0.0 }, speed = 0.0,
    })
    ImGui.ImDrawListAddQuadFilled = origQuad
    assert(rearQuads > 0, "Expected behind-V backFade rail quads to be drawn")
    assert(maxRearRad < 0.20, string.format(
        "Behind-V rail flared/crossed during pulse: max radius=%.3fm (expected near 0.05m)",
        maxRearRad))
end

-- Regression test: when steadyLuminosity == 0 (Tracer Dart), pulse must still morph width/luminosity
-- from pulse -> steady across pulseDecay and fade cleanly to 0 quads once decay finishes.
do
    local dartCfg = Config.reset()
    local dPresets = Profiles.list("driving", store)
    local dartEntry = nil
    for _, e in ipairs(dPresets) do
        if e.name == "Tracer Dart" then dartEntry = e; break end
    end
    assert(dartEntry ~= nil, "Missing Tracer Dart driving preset")
    Profiles.apply("driving", dartEntry, dartCfg)
    assert(Config.hasVisibleSteady(dartCfg.driving, true) == false, "Tracer Dart must be hidden at rest")

    local samples = {}
    for i = 0, 60 do
        local y = i * 1.0
        samples[#samples + 1] = { x = 0.0, y = y, z = 0.0, s = y, arc = y }
    end
    local route = { samples = samples, playerArc = 0.0 }
    local view = {
        origin = { x = 0.0, y = 0.0, z = 1.8 },
        forward = { x = 0.0, y = 1.0, z = 0.0 },
        right = { x = 1.0, y = 0.0, z = 0.0 },
        up = { x = 0.0, y = 0.0, z = 1.0 },
        tanHalfFov = 0.577,
        aspect = 16 / 9,
        w = 1920,
        h = 1080,
    }
    -- Isolate Center Glow to inspect width bloom + alpha decay directly.
    dartCfg.driving.pulseCoreWidth = 0.0
    local function measureGlowAt(elapsed)
        local waves = {{
            elapsed = elapsed,
            speed = dartCfg.driving.pulseSpeed,
            reach = dartCfg.driving.pulseReach,
            startS = 0.0,
            route = route,
            originArc = 0.0,
            startArc = 0.0,
            reachArc = dartCfg.driving.pulseReach,
        }}
        local maxSpanX, maxAlpha, count = 0.0, 0, 0
        local origQuad = ImGui.ImDrawListAddQuadFilled
        ImGui.ImDrawListAddQuadFilled = function(_, x1, y1, x2, y2, x3, y3, x4, y4, col)
            local cy = (y1 + y2 + y3 + y4) * 0.25
            local downNorm = (cy / view.h - 0.5) * 2.0
            if downNorm > 0.02 then
                local d = 1.70 / (view.tanHalfFov * downNorm)
                if d >= 10.0 and d <= 20.0 then
                    local span = math.max(math.abs(x1 - x2), math.abs(x3 - x4))
                    local aByte = math.floor((col or 0) / 0x1000000) % 256
                    if span > maxSpanX then maxSpanX = span end
                    if aByte > maxAlpha then maxAlpha = aByte end
                    count = count + 1
                end
            end
        end
        Render.drawSplineBeam({}, view, samples, {
            rgb = { 96, 220, 245 }, zOffset = 0.10,
            steadyMaskFn = nil,
            pulseMaskFn = Render.makeLayerPulseMasks(waves, dartCfg.driving, 0.0, route, true),
            occlusionMap = {}, cfg = dartCfg, profile = dartCfg.driving,
            isDriving = true, lumBoost = 1.0, alphaMult = 1.0,
            playerPos = { x = 0.0, y = 0.0, z = 0.0 }, speed = 0.0,
        })
        ImGui.ImDrawListAddQuadFilled = origQuad
        return maxSpanX, maxAlpha, count
    end

    -- At 180 m/s, wave reaches y=15m at t=0.083s; pulseShellDecay=3.60s.
    local wEarly, _,      cEarly = measureGlowAt(0.15)
    local wPeak,  aPeak,  cPeak  = measureGlowAt(0.55)
    local wMid,   aMid,   cMid   = measureGlowAt(1.60)
    local wLate,  aLate,  cLate  = measureGlowAt(2.85)
    local _,      aDone,  cDone  = measureGlowAt(3.85)
    assert(cEarly > 0 and cPeak > 0 and cMid > 0 and cLate > 0, string.format(
        "Expected glow quads across decay window (early=%d peak=%d mid=%d late=%d)", cEarly, cPeak, cMid, cLate))
    assert(wMid > wEarly * 2.5 and wLate > wMid, string.format(
        "Center Glow failed to bloom wider with steadyLuminosity=0: early=%.1fpx mid=%.1fpx late=%.1fpx", wEarly, wMid, wLate))
    assert(aLate < aMid and aMid < aPeak, string.format(
        "Center Glow alpha failed to decay monotonically with steadyLuminosity=0: peak=%d mid=%d late=%d",
        aPeak, aMid, aLate))
    assert(cDone == 0 and aDone == 0, string.format(
        "Center Glow failed to fade to 0 after pulseDecay: count=%d alpha=%d", cDone, aDone))
end

-- Verify World.computeRouteOcclusion skips hidden-at-rest beams and culls behind-camera samples.
_G.Vector4 = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
_G.IsDefined = function(x) return x ~= nil end
local occRayCount = 0
Game.GetSpatialQueriesSystem = function()
    return {
        SyncRaycastByCollisionGroup = function()
            occRayCount = occRayCount + 1
            return false, nil
        end,
    }
end
local occRoute = { samples = mockSamples }
occRayCount = 0
World.computeRouteOcclusion(mockView, occRoute, { isDriving = true, horizon = 80.0, activeManeuver = nil }, { active = false }, defCfg)
assert(occRayCount == 0, "Hidden-at-rest beam with no maneuver must fire 0 occ rays, got " .. tostring(occRayCount))

local backView = {
    origin = { x = 0, y = -2, z = 1.6 },
    forward = { x = 0, y = -1, z = 0 },
    right = { x = -1, y = 0, z = 0 },
    up = { x = 0, y = 0, z = 1 },
    tanHalfFov = math.tan(math.rad(80.0) * 0.5),
    aspect = 16 / 9,
    w = 1920, h = 1080,
}
occRayCount = 0
World.computeRouteOcclusion(backView, occRoute, { isDriving = true, horizon = 80.0 }, { active = true, reach = 120.0 }, steadyCfg)
assert(occRayCount == 0, "Behind-camera samples must fire 0 occ rays, got " .. tostring(occRayCount))

Perf.setEnabled(false)
Perf.curDrawOps = 0
Callouts.drawDestinationRing({}, mockView, destM.pos, { radius = 2.0, zOffset = 0.08, rgb = { 96, 220, 245 }, alpha = 0.85, timeSec = 1.2 })
assert(Perf.curDrawOps == 0, "Expected Perf.curDrawOps == 0 when Perf.enabled is false")

print(string.format("\nAll verification checks passed (%d AudioXL voices simulated; UI draw + Perf CSV OK; clock=%s %.2fus)", emittedVoices, clkSrc, clkRes))

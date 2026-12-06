-- Optional Codeware raw keyboard & controller input listener for KiroshiNav.
-- Supports Tap, Hold, and Modifier + Button chords across keyboard and IK_Pad_* buttons
-- (including analog triggers via Input/Axis). No-op if Codeware is absent or unbound.

local Input = {}

local AXIS_PRESS_THRESH = 0.50
local AXIS_RELEASE_THRESH = 0.30
local ANALOG_TRIGGER_KEYS = {
    IK_Pad_LeftTrigger = true,
    IK_Pad_RightTrigger = true,
}

local keyDown = {}
local axisDown = {}

local actionState = {
    pulse = { held = false, elapsed = 0.0, fired = false },
    toggle = { held = false, elapsed = 0.0, fired = false },
}

local runtime = {
    available = false,
    registered = false,
    proxy = nil,
    cbSys = nil,
    getCfg = nil,
    canFire = nil,
    onPulse = nil,
    onToggle = nil,
}

local function normalizeKey(k)
    if type(k) ~= "string" or k == "" then
        return "IK_None"
    end
    return k
end

local function isBound(k)
    return type(k) == "string" and k ~= "" and k ~= "IK_None"
end

local function extractEnumName(val)
    if type(val) == "string" then
        return val
    end
    if val ~= nil then
        local okV, v = pcall(function() return val.value end)
        if okV and type(v) == "string" and v ~= "" then
            return v
        end
        local s = tostring(val)
        if type(s) == "string" then
            return s:match("([%w_]+)$") or s
        end
    end
    return nil
end

function Input.isAvailable()
    return runtime.available == true
end

function Input.resetState()
    for k in pairs(keyDown) do keyDown[k] = nil end
    for k in pairs(axisDown) do axisDown[k] = nil end
    for _, st in pairs(actionState) do
        st.held = false
        st.elapsed = 0.0
        st.fired = false
    end
end

local function fireAction(name)
    if runtime.canFire and not runtime.canFire(name) then
        return
    end
    if name == "pulse" and runtime.onPulse then
        runtime.onPulse()
    elseif name == "toggle" and runtime.onToggle then
        runtime.onToggle()
    end
end

local function processActionTransition(name, keyName, isPressed, bindKey, mode, modKey)
    if not isBound(bindKey) then return end
    local st = actionState[name]
    if keyName == bindKey then
        if isPressed then
            if runtime.canFire and not runtime.canFire(name) then
                st.held, st.elapsed, st.fired = false, 0.0, false
                return
            end
            if mode == "chord" then
                if (not isBound(modKey)) or (keyDown[modKey] == true) then
                    st.held, st.elapsed, st.fired = true, 0.0, true
                    fireAction(name)
                end
            elseif mode == "hold" then
                st.held, st.elapsed, st.fired = true, 0.0, false
            else -- "tap"
                st.held, st.elapsed, st.fired = true, 0.0, true
                fireAction(name)
            end
        else
            st.held, st.elapsed, st.fired = false, 0.0, false
        end
    elseif mode == "chord" and isBound(modKey) and keyName == modKey and (not isPressed) then
        st.held, st.elapsed, st.fired = false, 0.0, false
    end
end

local function handleButtonTransition(keyName, isPressed)
    if not keyName or keyName == "IK_None" then return end

    local prevDown = keyDown[keyName] == true
    keyDown[keyName] = isPressed and true or nil
    if isPressed == prevDown then
        return
    end

    local cfg = runtime.getCfg and runtime.getCfg() or nil
    local inp = cfg and cfg.input
    if not inp then return end

    processActionTransition("pulse", keyName, isPressed,
        normalizeKey(inp.pulseKey), inp.pulseMode or "tap", normalizeKey(inp.pulseModifier))
    processActionTransition("toggle", keyName, isPressed,
        normalizeKey(inp.toggleKey), inp.toggleMode or "hold", normalizeKey(inp.toggleModifier))
end

-- Exposed for unit tests and direct dispatch from Codeware callbacks.
function Input.onKeyEvent(keyName, actionName)
    if actionName == "IACT_Press" then
        handleButtonTransition(keyName, true)
    elseif actionName == "IACT_Release" then
        handleButtonTransition(keyName, false)
    end
end

function Input.onAxisEvent(keyName, value)
    if not ANALOG_TRIGGER_KEYS[keyName] or type(value) ~= "number" then
        return
    end
    local wasDown = axisDown[keyName] == true
    if (not wasDown) and value >= AXIS_PRESS_THRESH then
        axisDown[keyName] = true
        handleButtonTransition(keyName, true)
    elseif wasDown and value <= AXIS_RELEASE_THRESH then
        axisDown[keyName] = nil
        handleButtonTransition(keyName, false)
    end
end

local function stepHold(name, st, bindKey, mode, dt, holdSec)
    if not (st.held and not st.fired) then return end
    if mode ~= "hold" or (not isBound(bindKey)) or (runtime.canFire and not runtime.canFire(name)) then
        st.held = false
        st.elapsed = 0.0
        return
    end
    st.elapsed = st.elapsed + dt
    if st.elapsed >= holdSec then
        st.fired = true
        fireAction(name)
    end
end

function Input.update(dt, cfg)
    if not runtime.available then return end
    local pSt = actionState.pulse
    local tSt = actionState.toggle
    if (not pSt.held or pSt.fired) and (not tSt.held or tSt.fired) then
        return
    end

    local inp = cfg and cfg.input
    if not inp then return end
    local holdSec = tonumber(inp.holdDuration) or 0.35
    if holdSec < 0.15 then holdSec = 0.15 elseif holdSec > 1.50 then holdSec = 1.50 end

    stepHold("pulse", pSt, inp.pulseKey, inp.pulseMode, dt, holdSec)
    stepHold("toggle", tSt, inp.toggleKey, inp.toggleMode, dt, holdSec)
end

function Input.init(opts)
    Input.shutdown()
    opts = opts or {}
    runtime.getCfg = opts.getCfg
    runtime.canFire = opts.canFire
    runtime.onPulse = opts.onPulse
    runtime.onToggle = opts.onToggle
    Input.resetState()

    local getCbSys = opts.getCallbackSystem
    if not getCbSys and Game and Game.GetCallbackSystem then
        getCbSys = function() return Game.GetCallbackSystem() end
    end
    local makeProxy = opts.newProxy or NewProxy

    if type(getCbSys) ~= "function" or type(makeProxy) ~= "function" then
        return false
    end

    local okSys, cbSys = pcall(getCbSys)
    if (not okSys) or (not cbSys) or (not cbSys.RegisterCallback) then
        return false
    end

    local okProxy, proxy = pcall(makeProxy, {
        OnKeyInput = {
            args = { "handle:KeyInputEvent" },
            callback = function(event)
                if not event then return end
                local okK, k = pcall(event.GetKey, event)
                local okA, a = pcall(event.GetAction, event)
                if okK and okA then
                    Input.onKeyEvent(extractEnumName(k), extractEnumName(a))
                end
            end,
        },
        OnAxisInput = {
            args = { "handle:AxisInputEvent" },
            callback = function(event)
                if not event then return end
                local okK, k = pcall(event.GetKey, event)
                local okV, v = pcall(event.GetValue, event)
                if okK and okV then
                    Input.onAxisEvent(extractEnumName(k), v)
                end
            end,
        },
    })
    if (not okProxy) or (not proxy) then
        return false
    end

    local target = proxy:Target()
    local fnKey = proxy:Function("OnKeyInput")
    local fnAxis = proxy:Function("OnAxisInput")
    local okRegKey = pcall(cbSys.RegisterCallback, cbSys, "Input/Key", target, fnKey, true)
    if not okRegKey then
        okRegKey = pcall(cbSys.RegisterCallback, cbSys, "Input/Key", target, fnKey)
    end
    if not okRegKey then
        return false
    end

    -- Axis registration is best-effort (needed only when analog triggers LT/RT are bound).
    local okRegAxis = pcall(cbSys.RegisterCallback, cbSys, "Input/Axis", target, fnAxis, true)
    if not okRegAxis then
        pcall(cbSys.RegisterCallback, cbSys, "Input/Axis", target, fnAxis)
    end

    runtime.proxy = proxy
    runtime.cbSys = cbSys
    runtime.registered = true
    runtime.available = true
    return true
end

function Input.shutdown()
    if runtime.registered and runtime.cbSys and runtime.proxy and runtime.cbSys.UnregisterCallback then
        local target = runtime.proxy:Target()
        pcall(runtime.cbSys.UnregisterCallback, runtime.cbSys, "Input/Key", target, runtime.proxy:Function("OnKeyInput"))
        pcall(runtime.cbSys.UnregisterCallback, runtime.cbSys, "Input/Axis", target, runtime.proxy:Function("OnAxisInput"))
    end
    runtime.proxy = nil
    runtime.cbSys = nil
    runtime.registered = false
    runtime.available = false
    Input.resetState()
end

return Input

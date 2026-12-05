-- Minimal pure-Lua JSON encoder and decoder for offline dev/ scripts (LuaJIT 2.1).
-- Strictly 7-bit ASCII, zero external dependencies.

local M = {}

local escMap = {
    ['"'] = '\\"',
    ['\\'] = '\\\\',
    ['\b'] = '\\b',
    ['\f'] = '\\f',
    ['\n'] = '\\n',
    ['\r'] = '\\r',
    ['\t'] = '\\t',
}

local function encStr(s)
    return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
        return escMap[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
end

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
            return false, 0
        end
        if k > n then n = k end
    end
    for i = 1, n do
        if t[i] == nil then return false, 0 end
    end
    return true, n
end

local function encVal(v, out, indent, depth)
    local tv = type(v)
    if v == nil then
        out[#out + 1] = "null"
    elseif tv == "boolean" then
        out[#out + 1] = v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            out[#out + 1] = "null"
        elseif math.floor(v) == v and math.abs(v) < 1e15 then
            out[#out + 1] = string.format("%.0f", v)
        else
            out[#out + 1] = string.format("%.6g", v)
        end
    elseif tv == "string" then
        out[#out + 1] = encStr(v)
    elseif tv == "table" then
        local arr, n = isArray(v)
        if arr then
            if n == 0 then
                out[#out + 1] = "[]"
                return
            end
            out[#out + 1] = "["
            for i = 1, n do
                if i > 1 then out[#out + 1] = "," end
                encVal(v[i], out, indent, depth + 1)
            end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(v) do
                if type(k) == "string" then keys[#keys + 1] = k end
            end
            table.sort(keys)
            if #keys == 0 then
                out[#out + 1] = "{}"
                return
            end
            out[#out + 1] = "{"
            local pad = indent and ("\n" .. string.rep("  ", depth + 1)) or ""
            local padClose = indent and ("\n" .. string.rep("  ", depth)) or ""
            for i = 1, #keys do
                if i > 1 then out[#out + 1] = "," end
                local k = keys[i]
                out[#out + 1] = pad
                out[#out + 1] = encStr(k)
                out[#out + 1] = indent and ": " or ":"
                encVal(v[k], out, indent, depth + 1)
            end
            out[#out + 1] = padClose .. "}"
        end
    else
        out[#out + 1] = "null"
    end
end

function M.encode(v, pretty)
    local out = {}
    encVal(v, out, pretty == true, 0)
    return table.concat(out)
end

-- Recursive-descent JSON decoder.
function M.decode(str)
    local pos = 1
    local len = #str

    local function skipWs()
        while pos <= len do
            local b = str:byte(pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parseVal

    local function parseStr()
        pos = pos + 1 -- skip opening quote
        local chunks = {}
        local start = pos
        while pos <= len do
            local b = str:byte(pos)
            if b == 34 then -- '"'
                if pos > start then chunks[#chunks + 1] = str:sub(start, pos - 1) end
                pos = pos + 1
                return table.concat(chunks)
            elseif b == 92 then -- '\'
                if pos > start then chunks[#chunks + 1] = str:sub(start, pos - 1) end
                pos = pos + 1
                local e = str:sub(pos, pos)
                if e == '"' or e == "\\" or e == "/" then
                    chunks[#chunks + 1] = e
                elseif e == "n" then chunks[#chunks + 1] = "\n"
                elseif e == "r" then chunks[#chunks + 1] = "\r"
                elseif e == "t" then chunks[#chunks + 1] = "\t"
                elseif e == "b" then chunks[#chunks + 1] = "\b"
                elseif e == "f" then chunks[#chunks + 1] = "\f"
                elseif e == "u" then
                    local hex = str:sub(pos + 1, pos + 4)
                    local cp = tonumber(hex, 16) or 63
                    chunks[#chunks + 1] = (cp < 128) and string.char(cp) or "?"
                    pos = pos + 4
                end
                pos = pos + 1
                start = pos
            else
                pos = pos + 1
            end
        end
        error("unterminated JSON string")
    end

    local function parseNum()
        local s = str:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not s or #s == 0 then error("invalid JSON number at " .. pos) end
        pos = pos + #s
        return tonumber(s)
    end

    local function parseArr()
        pos = pos + 1
        local arr = {}
        skipWs()
        if str:byte(pos) == 93 then pos = pos + 1; return arr end
        local idx = 1
        while pos <= len do
            arr[idx] = parseVal()
            idx = idx + 1
            skipWs()
            local b = str:byte(pos)
            if b == 44 then
                pos = pos + 1
                skipWs()
            elseif b == 93 then
                pos = pos + 1
                return arr
            else
                error("expected ',' or ']' at " .. pos)
            end
        end
        error("unterminated JSON array")
    end

    local function parseObj()
        pos = pos + 1
        local obj = {}
        skipWs()
        if str:byte(pos) == 125 then pos = pos + 1; return obj end
        while pos <= len do
            if str:byte(pos) ~= 34 then error("expected string key at " .. pos) end
            local k = parseStr()
            skipWs()
            if str:byte(pos) ~= 58 then error("expected ':' at " .. pos) end
            pos = pos + 1
            obj[k] = parseVal()
            skipWs()
            local b = str:byte(pos)
            if b == 44 then
                pos = pos + 1
                skipWs()
            elseif b == 125 then
                pos = pos + 1
                return obj
            else
                error("expected ',' or '}' at " .. pos)
            end
        end
        error("unterminated JSON object")
    end

    parseVal = function()
        skipWs()
        local b = str:byte(pos)
        if b == 34 then return parseStr()
        elseif b == 123 then return parseObj()
        elseif b == 91 then return parseArr()
        elseif b == 116 then pos = pos + 4; return true
        elseif b == 102 then pos = pos + 5; return false
        elseif b == 110 then pos = pos + 4; return nil
        else return parseNum()
        end
    end

    return parseVal()
end

return M

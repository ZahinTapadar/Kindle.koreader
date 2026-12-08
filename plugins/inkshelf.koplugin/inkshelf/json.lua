--[[--
JSON decoding for InkShelf.

Prefers KOReader's C rapidjson module (fast, low RAM on e-readers), then
KOReader's Lua json module, then a small bundled pure-Lua decoder so the
plugin and its tests also run under a plain LuaJIT.

All decoders map JSON null to `Json.null`; use `Json.isnull(v)` or
`Json.str(v)` instead of comparing with nil.
]]

local Json = {}

local NULL = setmetatable({}, { __tostring = function() return "null" end })
Json.null = NULL

---------------------------------------------------------------------------
-- Bundled decoder (based on the well-known recursive-descent approach)
---------------------------------------------------------------------------
local byte, sub, find, char = string.byte, string.sub, string.find, string.char
local tonumber, concat = tonumber, table.concat

local escapes = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function utf8_encode(cp)
    if cp < 0x80 then return char(cp)
    elseif cp < 0x800 then return char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    else
        return char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
                    0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
end

local decode_value

local function skip_ws(s, i)
    local _, e = find(s, "^[ \n\r\t]*", i)
    return e + 1
end

local function decode_error(s, i, msg)
    error(string.format("JSON: %s at char %d near %q", msg, i, sub(s, i, i + 20)), 0)
end

local function decode_string(s, i)
    -- s[i] == '"'
    local parts, n = {}, 0
    local j = i + 1
    while true do
        local a, b = find(s, '["\\]', j)
        if not a then decode_error(s, i, "unterminated string") end
        if a > j then n = n + 1; parts[n] = sub(s, j, a - 1) end
        if sub(s, a, a) == '"' then
            return concat(parts), a + 1
        end
        local e = sub(s, a + 1, a + 1)
        if e == "u" then
            local cp = tonumber(sub(s, a + 2, a + 5), 16)
            if not cp then decode_error(s, a, "bad unicode escape") end
            local nexti = a + 6
            if cp >= 0xD800 and cp <= 0xDBFF and sub(s, nexti, nexti + 1) == "\\u" then
                local lo = tonumber(sub(s, nexti + 2, nexti + 5), 16)
                if lo and lo >= 0xDC00 and lo <= 0xDFFF then
                    cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
                    nexti = nexti + 6
                end
            end
            n = n + 1; parts[n] = utf8_encode(cp)
            j = nexti
        else
            local r = escapes[e]
            if not r then decode_error(s, a, "bad escape") end
            n = n + 1; parts[n] = r
            j = a + 2
        end
        local _ = b
    end
end

local function decode_array(s, i)
    local arr, n = {}, 0
    i = skip_ws(s, i + 1)
    if sub(s, i, i) == "]" then return arr, i + 1 end
    while true do
        local v
        v, i = decode_value(s, i)
        n = n + 1; arr[n] = v
        i = skip_ws(s, i)
        local c = sub(s, i, i)
        if c == "]" then return arr, i + 1 end
        if c ~= "," then decode_error(s, i, "expected ',' or ']'") end
        i = skip_ws(s, i + 1)
    end
end

local function decode_object(s, i)
    local obj = {}
    i = skip_ws(s, i + 1)
    if sub(s, i, i) == "}" then return obj, i + 1 end
    while true do
        if sub(s, i, i) ~= '"' then decode_error(s, i, "expected key") end
        local k
        k, i = decode_string(s, i)
        i = skip_ws(s, i)
        if sub(s, i, i) ~= ":" then decode_error(s, i, "expected ':'") end
        local v
        v, i = decode_value(s, skip_ws(s, i + 1))
        obj[k] = v
        i = skip_ws(s, i)
        local c = sub(s, i, i)
        if c == "}" then return obj, i + 1 end
        if c ~= "," then decode_error(s, i, "expected ',' or '}'") end
        i = skip_ws(s, i + 1)
    end
end

decode_value = function(s, i)
    i = skip_ws(s, i)
    local c = byte(s, i)
    if c == 34 then return decode_string(s, i)          -- "
    elseif c == 123 then return decode_object(s, i)     -- {
    elseif c == 91 then return decode_array(s, i)       -- [
    elseif sub(s, i, i + 3) == "true" then return true, i + 4
    elseif sub(s, i, i + 4) == "false" then return false, i + 5
    elseif sub(s, i, i + 3) == "null" then return NULL, i + 4
    else
        local a, b = find(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", i)
        if not a then decode_error(s, i, "unexpected character") end
        return tonumber(sub(s, a, b)), b + 1
    end
end

local function bundled_decode(s)
    local v, i = decode_value(s, 1)
    i = skip_ws(s, i)
    if i <= #s then decode_error(s, i, "trailing garbage") end
    return v
end

---------------------------------------------------------------------------
-- Pick the fastest decoder available
---------------------------------------------------------------------------
local backend_decode = bundled_decode
Json.backend = "bundled"

local ok, rapidjson = pcall(require, "rapidjson")
if ok and type(rapidjson) == "table" and rapidjson.decode then
    local rnull = rapidjson.null
    local function fix(v)
        if v == rnull then return NULL end
        if type(v) == "table" then
            for k, x in pairs(v) do
                if x == rnull then v[k] = NULL elseif type(x) == "table" then fix(x) end
            end
        end
        return v
    end
    backend_decode = function(s)
        local v, err = rapidjson.decode(s)
        if v == nil and err then error("JSON: " .. tostring(err), 0) end
        return fix(v)
    end
    Json.backend = "rapidjson"
end

--- Decode a JSON string. Returns value or nil, error message.
function Json.decode(s)
    if type(s) ~= "string" or s == "" then return nil, "empty response" end
    local okd, v = pcall(backend_decode, s)
    if not okd then return nil, v end
    return v
end

function Json.isnull(v)
    return v == nil or v == NULL or type(v) == "userdata"
end

--- Returns v if it is a non-empty string, else nil.
function Json.str(v)
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

-- Minimal encoder (used for small request bodies only).
local function encode(v, out)
    local t = type(v)
    if v == nil or v == NULL then out[#out + 1] = "null"
    elseif t == "boolean" or t == "number" then out[#out + 1] = tostring(v)
    elseif t == "string" then
        out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(c)
            local m = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
            return m[c] or string.format("\\u%04x", byte(c))
        end) .. '"'
    elseif t == "table" then
        if #v > 0 or next(v) == nil then
            out[#out + 1] = "["
            for i, x in ipairs(v) do
                if i > 1 then out[#out + 1] = "," end
                encode(x, out)
            end
            out[#out + 1] = "]"
        else
            out[#out + 1] = "{"
            local first = true
            for k, x in pairs(v) do
                if not first then out[#out + 1] = "," end
                first = false
                encode(tostring(k), out); out[#out + 1] = ":"; encode(x, out)
            end
            out[#out + 1] = "}"
        end
    end
end

function Json.encode(v)
    local out = {}
    encode(v, out)
    return concat(out)
end

return Json

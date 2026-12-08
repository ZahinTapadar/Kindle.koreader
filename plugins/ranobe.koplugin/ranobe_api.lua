--[[--
Ranobe (staging.ranobe.app) REST API & streaming EPUB download client for KOReader.
--]]--

local https = require("ssl.https")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local rapidjson = require("rapidjson")
local socketutil = require("socketutil")

local RanobeApi = {}

RanobeApi.BASE_URL = "https://staging.ranobe.app"
RanobeApi.COOKIE_NAME = "__Secure-better-auth.session_token"
RanobeApi.USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

function RanobeApi.urlEncode(str)
    return (tostring(str or ""):gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

--- Accepts either a raw session token or a pasted "Cookie: __Secure-better-auth.session_token=..." string.
function RanobeApi.normalizeToken(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    s = s:gsub("^[Cc][Oo][Oo][Kk][Ii][Ee]%s*:%s*", "")
    local extracted = s:match("__Secure%-better%-auth%.session_token=([^;%s]+)")
    if extracted then
        s = extracted
    end
    -- Strip trailing annotations such as " - __Secure-better-auth.session_token"
    s = s:match("^([^;%s]+)") or s
    return s ~= "" and s or nil
end

--- Normalizes cover URLs like "http://localhost:9000/epubs/<path>" to "/api/images/<path>".
function RanobeApi.normalizeCoverUrl(raw)
    if type(raw) ~= "string" or raw == "" then return nil end
    if raw:sub(1, #RanobeApi.BASE_URL) == RanobeApi.BASE_URL then
        return raw
    end
    if raw:sub(1, 12) == "/api/images/" then
        return RanobeApi.BASE_URL .. raw
    end
    local path_part = raw:match("^https?://[^/]+(.*)$") or raw
    local after_epubs = path_part:match("^/epubs/(.+)$")
    if after_epubs then
        return RanobeApi.BASE_URL .. "/api/images/" .. after_epubs
    end
    if path_part:sub(1, 1) == "/" then
        if path_part:sub(1, 5) == "/api/" then
            return RanobeApi.BASE_URL .. path_part
        end
        return RanobeApi.BASE_URL .. "/api/images" .. path_part
    end
    return RanobeApi.BASE_URL .. "/api/images/" .. path_part
end

function RanobeApi.isValidImage(data)
    if type(data) ~= "string" or #data < 16 then return false end
    if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return true end
    if data:byte(1) == 0xFF and data:byte(2) == 0xD8 and data:byte(3) == 0xFF then return true end
    if data:byte(1) == 0x89 and data:sub(2, 4) == "PNG" then return true end
    return false
end

local function isZipHeader(path)
    local f = io.open(path, "rb")
    if not f then return false end
    local magic = f:read(4)
    f:close()
    return magic == "PK\3\4"
end

local function buildHeaders(token, accept)
    local headers = {
        ["User-Agent"] = RanobeApi.USER_AGENT,
        ["Accept"] = accept or "*/*",
    }
    if token and token ~= "" then
        headers["Cookie"] = RanobeApi.COOKIE_NAME .. "=" .. token
    end
    return headers
end

local function checkAuthRedirectOrCode(code, resp_headers, body)
    local n = tonumber(code)
    local loc = resp_headers and (resp_headers["location"] or resp_headers["Location"])
    if n == 401 or ((n == 302 or n == 303 or n == 307 or n == 308) and type(loc) == "string" and loc:find("/auth", 1, true)) then
        return "AUTH_REQUIRED: Session cookie missing or expired. Update it in Ranobe Settings."
    end
    if n == 403 and type(body) == "string" and body:find("cf-", 1, true) then
        return "BLOCKED: Cloudflare challenge/block (HTTP 403)."
    end
    return nil
end

function RanobeApi.httpGet(url, token, block_timeout, total_timeout, accept)
    local headers = buildHeaders(token, accept)
    local response_body = {}
    socketutil:set_timeout(block_timeout or 10, total_timeout or 30)
    local ok, code, resp_headers = https.request{
        url = url,
        method = "GET",
        redirect = false,
        headers = headers,
        sink = ltn12.sink.table(response_body),
    }
    socketutil:reset_timeout()

    local body_str = table.concat(response_body)
    local auth_err = checkAuthRedirectOrCode(code, resp_headers, body_str)
    if auth_err then
        return nil, auth_err
    end
    if ok and tonumber(code) == 200 then
        return body_str, nil
    end

    -- Fallback to curl in case LuaSec TLS fingerprint/SNI fails on Cloudflare edge
    local timeout_sec = math.max(5, tonumber(total_timeout) or 25)
    local safe_url = url:gsub("'", "'\\''")
    local safe_ua = RanobeApi.USER_AGENT:gsub("'", "'\\''")
    local cookie_arg = ""
    if token and token ~= "" then
        local safe_cookie = (RanobeApi.COOKIE_NAME .. "=" .. token):gsub("'", "'\\''")
        cookie_arg = string.format("-H 'Cookie: %s'", safe_cookie)
    end
    local marker = "__RANOBE_STATUS__:"
    local cmd = string.format(
        "curl -sS -L --max-time %d -A '%s' -H 'Accept: %s' %s -w '\\n%s%%{http_code}' '%s' 2>/dev/null",
        timeout_sec, safe_ua, (accept or "*/*"):gsub("'", "'\\''"), cookie_arg, marker, safe_url
    )
    local p = io.popen(cmd, "r")
    if p then
        local out = p:read("*a")
        p:close()
        if out and #out > 0 then
            local body, status = out:match("^(.*)\n" .. marker .. "(%d+)%s*$")
            local st = tonumber(status)
            if st == 200 and body then
                return body, nil
            elseif st == 401 or st == 307 then
                return nil, "AUTH_REQUIRED: Session cookie missing or expired. Update it in Ranobe Settings."
            elseif st == 403 and body and body:find("cf-", 1, true) then
                return nil, "BLOCKED: Cloudflare challenge/block (HTTP 403)."
            elseif st then
                return nil, string.format("HTTP %d", st)
            end
        end
    end

    logger.warn("RanobeApi.httpGet failed:", url, "https:", tostring(code or ok))
    return nil, string.format("HTTP %s", tostring(code or ok))
end

function RanobeApi.getJson(path, token, timeout)
    local url = path:match("^https?://") and path or (RanobeApi.BASE_URL .. path)
    local body, err = RanobeApi.httpGet(url, token, 10, timeout or 25, "application/json")
    if not body then
        return nil, err
    end
    local trimmed = body:gsub("^%s+", "")
    if trimmed:sub(1, 1) ~= "{" and trimmed:sub(1, 1) ~= "[" then
        if trimmed:find("/auth", 1, true) or trimmed:find("turnstile", 1, true) then
            return nil, "AUTH_REQUIRED: Session cookie missing or expired. Update it in Ranobe Settings."
        end
        return nil, "Unexpected non-JSON response from Ranobe"
    end
    local ok, parsed = pcall(rapidjson.decode, body)
    if not ok or type(parsed) ~= "table" then
        return nil, "Failed to parse Ranobe JSON response"
    end
    if parsed.error and not parsed.data and not parsed.novel then
        if tostring(parsed.error):lower():find("unauth") then
            return nil, "AUTH_REQUIRED: Session cookie missing or expired. Update it in Ranobe Settings."
        end
        return nil, tostring(parsed.error)
    end
    return parsed, nil
end

--- Streams an EPUB download directly to disk via `.part` temp file to avoid Lua heap spikes.
function RanobeApi.downloadEpub(volume_id, dest_path, token)
    if not volume_id or volume_id == "" then
        return false, "Missing volume ID"
    end
    local url = RanobeApi.BASE_URL .. "/api/epub-file/" .. RanobeApi.urlEncode(volume_id)
    local part_path = dest_path .. ".part"
    os.remove(part_path)

    -- 1. Try LuaSec streaming sink first
    local f = io.open(part_path, "wb")
    if f then
        socketutil:set_timeout(15, 240)
        local ok, code, resp_headers = https.request{
            url = url,
            method = "GET",
            redirect = true,
            headers = buildHeaders(token, "application/epub+zip,*/*"),
            sink = ltn12.sink.file(f),
        }
        socketutil:reset_timeout()
        local auth_err = checkAuthRedirectOrCode(code, resp_headers, nil)
        if auth_err then
            os.remove(part_path)
            return false, auth_err
        end
        if ok and tonumber(code) == 200 and isZipHeader(part_path) then
            os.remove(dest_path)
            if os.rename(part_path, dest_path) then
                return true, nil
            end
        end
        os.remove(part_path)
    end

    -- 2. Fallback to streaming curl directly to .part (handles HTTP/2 & Cloudflare edge TLS)
    local safe_url = url:gsub("'", "'\\''")
    local safe_part = part_path:gsub("'", "'\\''")
    local safe_ua = RanobeApi.USER_AGENT:gsub("'", "'\\''")
    local cookie_arg = ""
    if token and token ~= "" then
        local safe_cookie = (RanobeApi.COOKIE_NAME .. "=" .. token):gsub("'", "'\\''")
        cookie_arg = string.format("-H 'Cookie: %s'", safe_cookie)
    end
    local cmd = string.format(
        "curl -sS -L --max-time 240 -A '%s' %s -o '%s' -w '%%{http_code}' '%s' 2>/dev/null",
        safe_ua, cookie_arg, safe_part, safe_url
    )
    local p = io.popen(cmd, "r")
    local code_str = p and p:read("*a") or ""
    if p then p:close() end
    local st = tonumber(code_str:match("%d+"))
    if st == 200 and isZipHeader(part_path) then
        os.remove(dest_path)
        if os.rename(part_path, dest_path) then
            return true, nil
        end
        os.remove(part_path)
        return false, "Failed to save EPUB file"
    end
    os.remove(part_path)
    if st == 401 or st == 307 then
        return false, "AUTH_REQUIRED: Session cookie missing or expired. Update it in Ranobe Settings."
    end
    return false, string.format("EPUB download failed (HTTP %s)", tostring(st or code_str))
end

function RanobeApi.getBrowse(token, opts)
    opts = opts or {}
    local parts = {
        "current_page=" .. tostring(opts.page or 1),
        "per_page=" .. tostring(opts.per_page or 24),
        "sort_by=" .. RanobeApi.urlEncode(opts.sort_by or "dateReleased"),
        "descending=" .. tostring(opts.descending ~= false),
    }
    if opts.search and opts.search ~= "" then
        parts[#parts + 1] = "search=" .. RanobeApi.urlEncode(opts.search)
    end
    if opts.status and opts.status ~= "" and opts.status ~= "all" then
        parts[#parts + 1] = "status=" .. RanobeApi.urlEncode(opts.status)
    end
    if opts.genres and opts.genres ~= "" then
        parts[#parts + 1] = "genres=" .. RanobeApi.urlEncode(opts.genres)
    end
    if opts.tags and opts.tags ~= "" then
        parts[#parts + 1] = "tags=" .. RanobeApi.urlEncode(opts.tags)
    end
    return RanobeApi.getJson("/api/v1/browse?" .. table.concat(parts, "&"), token, 30)
end

function RanobeApi.getHome(token)
    return RanobeApi.getJson("/api/v1/home", token, 25)
end

function RanobeApi.getNovel(token, novel_id)
    return RanobeApi.getJson("/api/v1/novels/" .. RanobeApi.urlEncode(novel_id), token, 30)
end

function RanobeApi.getAccount(token)
    return RanobeApi.getJson("/api/v1/account", token, 25)
end

function RanobeApi.getContinueReading(token, limit)
    return RanobeApi.getJson("/api/v1/account/continue?limit=" .. tostring(limit or 24), token, 25)
end

return RanobeApi

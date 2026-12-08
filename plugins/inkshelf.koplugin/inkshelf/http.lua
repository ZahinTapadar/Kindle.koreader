--[[--
Tiny HTTP client for InkShelf.

* On KOReader it uses the bundled luasocket/luasec (socket.http) with
  KOReader's socketutil timeouts, like the OPDS and Wallabag plugins do.
* Elsewhere (desktop tests) it falls back to the curl command line tool.
* Tests can replace `Http.transport` with a fake.

Features kept deliberately small for slow e-readers: manual redirect
following, per-host politeness delay, a couple of retries on 429/5xx and
streaming downloads straight to disk (no big strings in RAM).
]]

local Http = {
    now = nil, -- set below
    user_agent = "Mozilla/5.0 (Linux; Android 13; Kindle) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36",
    max_redirects = 5,
    retries = 2,
    _min_interval = {},   -- host -> seconds between requests
    _last = {},           -- host -> time of last request
}

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------
local function now()
    local ok, socket = pcall(require, "socket")
    if ok and socket.gettime then return socket.gettime() end
    return os.time()
end

local function sleep(sec)
    if sec <= 0 then return end
    local ok, util = pcall(require, "ffi/util")
    if ok and util.usleep then return util.usleep(math.floor(sec * 1e6)) end
    local ok2, socket = pcall(require, "socket")
    if ok2 and socket.sleep then return socket.sleep(sec) end
    os.execute("sleep " .. tonumber(string.format("%.2f", sec)))
end
Http.sleep = sleep
Http.now = now

function Http.urlencode(s)
    s = tostring(s)
    return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", string.byte(c)) end))
end

--- Builds a query string. `params` is an array of {key, value} pairs so
-- that repeated keys (MangaDex's `includes[]=`) keep their order.
function Http.query(params)
    local out = {}
    for _, kv in ipairs(params) do
        if kv[2] ~= nil then
            out[#out + 1] = Http.urlencode(kv[1]) .. "=" .. Http.urlencode(kv[2])
        end
    end
    return table.concat(out, "&")
end

function Http.host(url)
    return url:match("^%a[%w+.-]*://([^/:?#]+)") or ""
end

--- Resolves a possibly relative URL against a base URL.
function Http.absolute(base, ref)
    if not ref or ref == "" then return base end
    if ref:match("^%a[%w+.-]*://") then return ref end
    local scheme, host = base:match("^(%a[%w+.-]*)://([^/?#]+)")
    if ref:sub(1, 2) == "//" then return scheme .. ":" .. ref end
    if ref:sub(1, 1) == "/" then return scheme .. "://" .. host .. ref end
    local dir = base:match("^(.*/)") or (base .. "/")
    return dir .. ref
end

function Http.setRateLimit(host, seconds)
    Http._min_interval[host] = seconds
end

local function throttle(host)
    local gap = Http._min_interval[host]
    if not gap then return end
    local last = Http._last[host]
    if last then
        local wait = gap - (now() - last)
        if wait > 0 then sleep(wait) end
    end
    Http._last[host] = now()
end

---------------------------------------------------------------------------
-- transports: function(req) -> code, headers(lowercase keys), body|nil, err
-- req = { url, method, headers, body, file }
-- When req.file is set the body is written to that path and body is nil.
---------------------------------------------------------------------------
local function socket_transport(req)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local ok_su, socketutil = pcall(require, "socketutil")

    local chunks = {}
    local sink
    if req.file then
        local fh = io.open(req.file, "wb")
        if not fh then return nil, nil, nil, "cannot write " .. req.file end
        sink = ltn12.sink.file(fh) -- closes fh when done
    else
        sink = ltn12.sink.table(chunks)
    end
    if ok_su then
        if req.file then
            socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
        else
            socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
        end
    end
    local req_headers = {}
    for k, v in pairs(req.headers or {}) do req_headers[k] = v end
    if not req_headers["Accept-Encoding"] and not req_headers["accept-encoding"] then
        req_headers["Accept-Encoding"] = "identity"
    end
    local code, headers, status = socket.skip(1, http.request{
        url = req.url,
        method = req.method or "GET",
        headers = req_headers,
        source = req.body and ltn12.source.string(req.body) or nil,
        sink = sink,
        redirect = false,
    })
    if ok_su then socketutil:reset_timeout() end
    if headers == nil then
        return nil, nil, nil, tostring(status or code or "network error")
    end
    local lower = {}
    for k, v in pairs(headers) do lower[tostring(k):lower()] = v end
    return tonumber(code), lower, (not req.file) and table.concat(chunks) or nil
end

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function curl_transport(req)
    local tmp_h = os.tmpname()
    local tmp_b = req.file or os.tmpname()
    local cmd = { "curl", "-sS", "--compressed", "-m", "120", "-D", shell_quote(tmp_h),
                  "-o", shell_quote(tmp_b), "-w", "'%{http_code}'", "-X", req.method or "GET" }
    for k, v in pairs(req.headers or {}) do
        cmd[#cmd + 1] = "-H " .. shell_quote(k .. ": " .. v)
    end
    local body_file
    if req.body then
        body_file = os.tmpname()
        local f = io.open(body_file, "wb"); f:write(req.body); f:close()
        cmd[#cmd + 1] = "--data-binary @" .. shell_quote(body_file)
    end
    cmd[#cmd + 1] = shell_quote(req.url)
    local p = io.popen(table.concat(cmd, " ") .. " 2>/dev/null")
    local code = tonumber(p:read("*a"))
    p:close()
    if body_file then os.remove(body_file) end
    local headers = {}
    local hf = io.open(tmp_h, "rb")
    if hf then
        for line in hf:lines() do
            local k, v = line:match("^([%w-]+):%s*(.-)%s*$")
            if k then headers[k:lower()] = v end
        end
        hf:close()
    end
    os.remove(tmp_h)
    if not code or code == 0 then
        if not req.file then os.remove(tmp_b) end
        return nil, nil, nil, "network error"
    end
    local body
    if not req.file then
        local bf = io.open(tmp_b, "rb")
        body = bf and bf:read("*a") or ""
        if bf then bf:close() end
        os.remove(tmp_b)
    end
    return code, headers, body
end

local function default_transport()
    if pcall(require, "socket.http") then return socket_transport end
    return curl_transport
end

Http.transport = nil -- lazily set; tests may assign a fake

---------------------------------------------------------------------------
-- public API
---------------------------------------------------------------------------

--- Performs a request. Returns a response table {code, headers, body, url}
-- or nil, error string. Follows redirects; retries 429/5xx a few times.
-- opts: method, headers, body, file (download to path), no_throttle
function Http.request(url, opts)
    opts = opts or {}
    Http.transport = Http.transport or default_transport()
    local headers = { ["User-Agent"] = Http.user_agent }
    for k, v in pairs(opts.headers or {}) do headers[k] = v end

    local attempt = 0
    local redirects = 0
    while true do
        if not opts.no_throttle then throttle(Http.host(url)) end
        local req = {
            url = url, method = opts.method or "GET", headers = headers,
            body = opts.body, file = opts.file,
        }
        local code, rh, body, err = Http.transport(req)
        -- On KOReader devices, LuaSec's older OpenSSL cipher suite or strict TLS checks can fail
        -- (network/SSL error), trigger non-challenge 403s, or receive forced gzip responses.
        local ce = rh and tostring(rh["content-encoding"] or ""):lower()
        if Http.transport == socket_transport and (not code or (code == 403 and not (rh and rh["cf-mitigated"])) or ce:find("gzip", 1, true)) then
            local c_code, c_rh, c_body, c_err = curl_transport(req)
            if c_code and (not code or c_code ~= 403 or ce:find("gzip", 1, true)) then
                code, rh, body, err = c_code, c_rh, c_body, c_err
            end
        end
        if not code then
            attempt = attempt + 1
            if attempt > Http.retries then return nil, err or "network error" end
            sleep(attempt)
        elseif code >= 300 and code < 400 and rh and rh.location then
            redirects = redirects + 1
            if redirects > Http.max_redirects then return nil, "too many redirects" end
            local nexturl = Http.absolute(url, rh.location)
            if not nexturl:lower():match("^https?://") then
                return nil, "refusing redirect to a non-web address"
            end
            if url:match("^https:") and nexturl:match("^http:") then
                return nil, "refusing https to http redirect"
            end
            url = nexturl
        elseif (code == 429 or code >= 500) and attempt < Http.retries then
            attempt = attempt + 1
            local wait = tonumber(rh and rh["retry-after"]) or (2 * attempt)
            sleep(math.min(wait, 30))
        else
            return { code = code, headers = rh or {}, body = body, url = url }
        end
    end
end

local function is_cf_challenge(res)
    if res.code ~= 403 then return false end
    if res.headers and tostring(res.headers["cf-mitigated"] or ""):lower():find("challenge", 1, true) then
        return true
    end
    local b = type(res.body) == "string" and res.body:sub(1, 2048) or ""
    return b:find("cf-challenge", 1, true) ~= nil or b:find("/cdn-cgi/challenge-platform", 1, true) ~= nil
end

--- GET a text resource. Returns body or nil, err, code.
function Http.get(url, opts)
    local res, err = Http.request(url, opts)
    if not res then return nil, err end
    if res.code < 200 or res.code >= 300 then
        if opts and opts.file then os.remove(opts.file) end
        local msg = is_cf_challenge(res) and "HTTP 403 (Cloudflare challenge)" or ("HTTP " .. res.code)
        return nil, msg, res.code
    end
    return res.body or true, nil, res.code
end

--- POST a body (or form/JSON via helpers). Returns body or nil, err, code.
function Http.post(url, body, opts)
    opts = opts or {}
    local o = {
        method = opts.method or "POST",
        headers = opts.headers and {} or nil,
        body = body,
        no_throttle = opts.no_throttle,
    }
    if opts.headers then for k, v in pairs(opts.headers) do o.headers[k] = v end end
    return Http.get(url, o)
end

--- POST JSON and decode JSON response (if valid JSON; returns raw text otherwise).
function Http.postJson(url, data, opts)
    local Json = require("inkshelf/json")
    opts = opts or {}
    local headers = { ["Content-Type"] = "application/json", Accept = "application/json" }
    for k, v in pairs(opts.headers or {}) do headers[k] = v end
    local payload = type(data) == "string" and data or Json.encode(data or {})
    local body, err, code = Http.post(url, payload, { headers = headers, no_throttle = opts.no_throttle })
    if not body then return nil, err, code end
    local decoded, jerr = Json.decode(body)
    if decoded == nil then return nil, "bad JSON: " .. tostring(jerr) end
    return decoded
end

--- POST application/x-www-form-urlencoded pairs { {k, v}, ... } or kv table.
function Http.postForm(url, params, opts)
    local list = params
    if type(params) == "table" and not params[1] then
        list = {}
        for k, v in pairs(params) do list[#list + 1] = { k, v } end
        table.sort(list, function(a, b) return tostring(a[1]) < tostring(b[1]) end)
    end
    local headers = { ["Content-Type"] = "application/x-www-form-urlencoded" }
    for k, v in pairs((opts and opts.headers) or {}) do headers[k] = v end
    return Http.post(url, Http.query(list or {}), { headers = headers, no_throttle = opts and opts.no_throttle })
end

--- GET and decode JSON. Returns table or nil, err.
function Http.getJson(url, opts)
    local Json = require("inkshelf/json")
    opts = opts or {}
    opts.headers = opts.headers or {}
    opts.headers.Accept = opts.headers.Accept or "application/json"
    local body, err, code = Http.get(url, opts)
    if not body then return nil, err, code end
    local data, jerr = Json.decode(body)
    if data == nil then return nil, "bad JSON: " .. tostring(jerr) end
    return data
end

--- Downloads url to path (via a .part file). Returns true or nil, err.
function Http.download(url, path, opts)
    opts = opts or {}
    local part = path .. ".part"
    local o = { headers = opts.headers, file = part, no_throttle = opts.no_throttle }
    local ok, err = Http.get(url, o)
    if not ok then os.remove(part); return nil, err end
    os.remove(path)
    local renamed, rerr = os.rename(part, path)
    if not renamed then return nil, rerr end
    return true
end

return Http

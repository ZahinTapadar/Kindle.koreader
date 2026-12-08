--[[--
Source registry. Every *.lua file in the plugin's `sources/` folder
(built-in) and in the user folder `koreader/settings/inkshelf/sources/`
(extensions: installed from a repository or dropped in by hand) returns
one source table; see sources/README.md for the contract.

Extensions run in a sandbox: they see only plain Lua (string, table,
math, os.time/date) and the `ctx` helpers, so they can fetch web pages
but can't touch files, run programs or reach KOReader.
]]

local Util = require("inkshelf/util")
local Http = require("inkshelf/http")
local Json = require("inkshelf/json")
local Html = require("inkshelf/html")

local Sources = { list = {}, by_id = {}, errors = {}, meta = {}, disabled = {} }

local REQUIRED = { "id", "name", "kind" }

function Sources.validate(src)
    if type(src) ~= "table" then return "did not return a table" end
    for _, f in ipairs(REQUIRED) do
        if not src[f] then return "missing field '" .. f .. "'" end
    end
    if type(src.id) ~= "string" or not src.id:match("^[%w_%-%.]+$") then
        return "id may only use letters, digits, - _ ."
    end
    if src.kind ~= "manga" and src.kind ~= "novel" then return "kind must be 'manga' or 'novel'" end
    if type(src.chapters) ~= "function" then return "missing chapters()" end
    if src.kind == "manga" and type(src.pages) ~= "function" then return "manga source needs pages()" end
    if src.kind == "novel" and type(src.chapterContent) ~= "function" and type(src.chapterFile) ~= "function" then
        return "novel source needs chapterContent() or chapterFile()"
    end
end

---------------------------------------------------------------------------
-- sandbox
---------------------------------------------------------------------------
local function copy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

local SAFE_GLOBALS = { "assert", "error", "ipairs", "next", "pairs", "pcall", "select", "tonumber",
    "tostring", "type", "unpack", "xpcall", "rawequal", "rawget", "rawset", "setmetatable", "_VERSION" }

local function sandbox_env()
    local env = {}
    for _, k in ipairs(SAFE_GLOBALS) do env[k] = _G[k] end
    -- strings share one metatable; hiding it stops an extension from
    -- changing string methods for everyone else
    env.getmetatable = function(v) if type(v) == "string" then return nil end return getmetatable(v) end
    env.string, env.table, env.math = copy(string), copy(table), copy(math)
    env.string.dump = nil
    env.coroutine = copy(coroutine)
    if bit then env.bit = copy(bit) end
    env.os = { time = os.time, date = os.date, clock = os.clock, difftime = os.difftime }
    env.print = function() end
    env._G = env
    return env
end

--- Compiles extension source code in the sandbox. Returns src or nil, err.
function Sources.compile(code, name)
    if type(code) ~= "string" or code == "" then return nil, "empty file" end
    if code:byte(1) == 27 then return nil, "compiled Lua bytecode isn't allowed" end
    local fn, err = loadstring(code, "=" .. (name or "extension"))
    if not fn then return nil, err end
    setfenv(fn, sandbox_env())
    local ok, src = pcall(fn)
    if not ok then return nil, tostring(src) end
    local verr = Sources.validate(src)
    if verr then return nil, verr end
    return src
end

-- Helpers handed to sandboxed extensions: web access without the options
-- that write files, and private copies of the parsing modules.
local function safe_opts(opts)
    if type(opts) ~= "table" then return nil end
    local o = {}
    for k, v in pairs(opts) do if k ~= "file" then o[k] = v end end
    return o
end

local function web(url)
    return type(url) == "string" and url:lower():match("^https?://[%w]") ~= nil
end

local SafeHttp = {
    get = function(url, opts)
        if not web(url) then return nil, "only http(s) addresses" end
        return Http.get(url, safe_opts(opts))
    end,
    getJson = function(url, opts)
        if not web(url) then return nil, "only http(s) addresses" end
        return Http.getJson(url, safe_opts(opts))
    end,
    post = function(url, body, opts)
        if not web(url) then return nil, "only http(s) addresses" end
        return Http.post(url, body, safe_opts(opts))
    end,
    postJson = function(url, data, opts)
        if not web(url) then return nil, "only http(s) addresses" end
        return Http.postJson(url, data, safe_opts(opts))
    end,
    postForm = function(url, params, opts)
        if not web(url) then return nil, "only http(s) addresses" end
        return Http.postForm(url, params, safe_opts(opts))
    end,
    request = function(url, opts)
        if not web(url) then return nil, "only http(s) addresses" end
        return Http.request(url, safe_opts(opts))
    end,
    query = Http.query, urlencode = Http.urlencode, absolute = Http.absolute, host = Http.host,
    sleep = function(sec) if Http.sleep then return Http.sleep(math.min(tonumber(sec) or 0, 10)) end end,
}

local SAFE_UTIL = { "hash", "safeName", "trim", "fmtNum", "shallowCopy", "firstChar", "startsWith", "endsWith", "urlDecode" }
local SafeUtil = {}
for _, k in ipairs(SAFE_UTIL) do SafeUtil[k] = Util[k] end

---------------------------------------------------------------------------
-- loading
---------------------------------------------------------------------------
local function register(src, meta)
    if not Sources.by_id[src.id] then
        Sources.list[#Sources.list + 1] = src
    else
        for i, s in ipairs(Sources.list) do
            if s.id == src.id then Sources.list[i] = src end
        end
        meta.replaces_builtin = Sources.meta[src.id] and Sources.meta[src.id].origin == "builtin" or nil
    end
    Sources.by_id[src.id] = src -- user folder may override a bundled source
    Sources.meta[src.id] = meta
    if src.rate_limits then
        for host, sec in pairs(src.rate_limits) do
            if type(host) == "string" and tonumber(sec) then
                -- extensions may slow themselves down, never below 0.25 s
                local s = tonumber(sec)
                if meta.origin ~= "builtin" then s = math.max(s, 0.25) end
                Http.setRateLimit(host, s)
            end
        end
    end
end

--- Loads every source file in dir. origin "builtin" files are trusted
-- plugin code; anything else is an extension and runs in the sandbox.
function Sources.loadDir(dir, origin)
    origin = origin or "user"
    local names = Util.listDir(dir)
    table.sort(names)
    for _, name in ipairs(names) do
        if name:match("%.lua$") and not name:match("^_") then
            local path = dir .. "/" .. name
            local src, err
            if origin == "builtin" then
                local ok, res = pcall(dofile, path)
                if ok then src, err = res, Sources.validate(res) else err = tostring(res) end
            else
                src, err = Sources.compile(Util.readFile(path), name)
            end
            if err then
                Sources.errors[#Sources.errors + 1] = name .. ": " .. err
            else
                register(src, { origin = origin, path = path, file = name })
            end
        end
    end
end

--- Forgets every loaded source (before loading the folders again).
function Sources.reset()
    Sources.list, Sources.by_id, Sources.errors, Sources.meta = {}, {}, {}, {}
end

function Sources.setDisabled(set) Sources.disabled = set or {} end
function Sources.isDisabled(id) return Sources.disabled[id] == true end

function Sources.get(id) return Sources.by_id[id] end

--- Enabled sources of one kind, for browsing.
function Sources.ofKind(kind)
    local out = {}
    for _, s in ipairs(Sources.list) do
        if s.kind == kind and not Sources.disabled[s.id] then out[#out + 1] = s end
    end
    return out
end

--- Context handed to every source call. Sources only use these helpers,
-- never KOReader modules, so they can be tested on a desktop.
-- `store` supplies per-source settings.
function Sources.context(src, store)
    local settings = {}
    for _, opt in ipairs(src.settings or {}) do
        local v = store and store:getSetting("src." .. src.id .. "." .. opt.key)
        if v == nil then v = opt.default end
        settings[opt.key] = v
    end
    local meta = Sources.meta[src.id]
    if meta and meta.origin == "builtin" then
        return { http = Http, json = Json, html = Html, util = Util, settings = settings, now = Http.now }
    end
    return { http = SafeHttp, json = copy(Json), html = copy(Html), util = SafeUtil, settings = settings,
             now = Http.now }
end

return Sources

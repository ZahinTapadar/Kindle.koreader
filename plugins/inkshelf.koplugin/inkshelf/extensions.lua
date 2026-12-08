--[[--
Extension repositories, like Mihon's. A repository is an `index.json`
listing source files; InkShelf downloads the file you pick, checks its
SHA-256 against the index, test-loads it in the sandbox and saves it to
koreader/settings/inkshelf/sources/<id>.lua, where it loads like any
source you drop in by hand.

index.json:
  { "name": "My sources",
    "extensions": [
      { "id": "mysite", "name": "My Site", "kind": "novel", "lang": "en",
        "version": 2, "file": "mysite.lua", "sha256": "<64 hex>",
        "description": "One line about it" } ] }

`file` is relative to the index (or a full https link). A repository can
be a web address or a path on the Kindle (e.g. /mnt/us/my-repo); a
GitHub repository page works too and is read from its raw files.
No KOReader modules here, so it is tested on a computer.
]]

local Util = require("inkshelf/util")
local Http = require("inkshelf/http")
local Json = require("inkshelf/json")
local Sources = require("inkshelf/sources")
local sha256 = require("inkshelf/sha256")

local MAX_FILE = 512 * 1024
local MAX_INDEX = 1024 * 1024

local Ext = {}
Ext.__index = Ext

--- o: { data_dir = ".../inkshelf", sources_dir = ".../inkshelf/sources" }
function Ext.new(o)
    local self = setmetatable({}, Ext)
    self.data_dir = o.data_dir
    self.sources_dir = o.sources_dir or (o.data_dir .. "/sources")
    self.path = o.data_dir .. "/extensions.lua"
    local st = Util.loadData(self.path) or {}
    self.state = { repos = st.repos or {}, installed = st.installed or {}, cache = st.cache or {} }
    self.repo_errors = {}
    return self
end

function Ext:save()
    Util.mkdirp(self.data_dir)
    Util.saveData(self.path, self.state)
end

local function is_local(url) return url:sub(1, 1) == "/" end

--- Turns what the user typed into the address of an index.json.
function Ext.normalize(input)
    local url = Util.trim(tostring(input or ""))
    if url == "" then return nil, "empty address" end
    if is_local(url) then
        if url:find("%.%.") then return nil, "path may not contain .." end
        url = url:gsub("/+$", "")
        if not url:match("%.json$") then url = url .. "/index.json" end
        return url
    end
    if not url:match("^%a+://") then url = "https://" .. url end
    if not url:lower():match("^https?://") then return nil, "use an http(s) address or a folder path" end
    url = url:gsub("[?#].*$", ""):gsub("/+$", "")
    -- github.com/<user>/<repo>[/tree/<branch>/<path>] -> raw files
    local user, repo, rest = url:match("^https?://github%.com/([^/]+)/([^/]+)(.*)$")
    if user then
        repo = repo:gsub("%.git$", "")
        local branch, path = rest:match("^/tree/([^/]+)/?(.*)$")
        if not branch then
            branch, path = rest:match("^/blob/([^/]+)/(.*)$")
        end
        branch = branch or "HEAD"
        path = path or ""
        url = "https://raw.githubusercontent.com/" .. user .. "/" .. repo .. "/" .. branch
        if path ~= "" then url = url .. "/" .. path end
    end
    if not url:match("%.json$") then url = url .. "/index.json" end
    return url
end

local function fetch(url, limit)
    local body, err
    if is_local(url) then
        if url:find("%.%.") then return nil, "path may not contain .." end
        body = Util.readFile(url)
        if not body then return nil, "can't read " .. url end
    else
        body, err = Http.get(url)
        if not body then return nil, err end
    end
    if #body > limit then return nil, "file is too large" end
    return body
end

local function resolve(index_url, file)
    if type(file) ~= "string" or file == "" then return nil end
    if file:lower():match("^https://") then return file end
    if file:match("^%a+://") or file:sub(1, 1) == "/" or file:find("%.%.") then return nil end
    if is_local(index_url) then return Util.dirname(index_url) .. "/" .. file end
    return Http.absolute(index_url, file)
end

local function str(v) if type(v) == "string" and v ~= "" then return v end end

--- Fetches and checks an index. Returns { url, name, extensions } or nil, err.
function Ext.loadIndex(url)
    local body, err = fetch(url, MAX_INDEX)
    if not body then return nil, err end
    local data = Json.decode(body)
    if type(data) ~= "table" then return nil, "not a repository index (bad JSON)" end
    local list = data.extensions or data
    if type(list) ~= "table" or (#list == 0 and next(list) ~= nil) then
        return nil, "the index has no \"extensions\" list"
    end
    local out, seen = {}, {}
    for _, e in ipairs(list) do
        if type(e) == "table" then
            local id = str(e.id)
            local file = resolve(url, e.file)
            local hash = str(e.sha256) and e.sha256:lower()
            if id and id:match("^[%w_%-%.]+$") and not seen[id] and str(e.name) and
               (e.kind == "manga" or e.kind == "novel") and file and hash and hash:match("^%x+$") and #hash == 64 then
                seen[id] = true
                out[#out + 1] = {
                    id = id, name = e.name, kind = e.kind, lang = str(e.lang) or "",
                    version = tonumber(e.version) or 1, file_url = file, sha256 = hash,
                    description = str(e.description), site = str(e.site), repo = url,
                }
            end
        end
    end
    local name = str(data.name) or (is_local(url) and Util.basename(Util.dirname(url)))
        or Http.host(url) or url
    return { url = url, name = name, extensions = out }
end

function Ext:repos()
    local out = {}
    for _, url in ipairs(self.state.repos) do
        local c = self.state.cache[url]
        out[#out + 1] = { url = url, name = c and c.name or url, count = c and #c.extensions or 0,
                          fetched = c and c.fetched, error = self.repo_errors[url] }
    end
    return out
end

--- Adds a repository and reads its index. Returns the repo or nil, err.
function Ext:addRepo(input)
    local url, err = Ext.normalize(input)
    if not url then return nil, err end
    for _, u in ipairs(self.state.repos) do
        if u == url then return nil, "that repository is already added" end
    end
    local repo, lerr = Ext.loadIndex(url)
    if not repo then return nil, lerr end
    repo.fetched = os.time()
    self.state.repos[#self.state.repos + 1] = url
    self.state.cache[url] = repo
    self:save()
    return repo
end

function Ext:removeRepo(url)
    for i, u in ipairs(self.state.repos) do
        if u == url then table.remove(self.state.repos, i) end
    end
    self.state.cache[url] = nil
    self.repo_errors[url] = nil
    self:save()
end

--- Re-reads every repository. Returns the number that failed.
function Ext:refresh()
    local failed = 0
    for _, url in ipairs(self.state.repos) do
        local repo, err = Ext.loadIndex(url)
        if repo then
            repo.fetched = os.time()
            self.state.cache[url] = repo
            self.repo_errors[url] = nil
        else
            failed = failed + 1
            self.repo_errors[url] = err
        end
    end
    self:save()
    return failed
end

--- Everything to show on the Extensions screen.
-- Returns { updates = {...}, installed = {...}, available = {...} } where
-- each item is { id, name, kind, lang, version, origin, src, entry, state }.
function Ext:catalog()
    local offered = {}
    for _, url in ipairs(self.state.repos) do
        local c = self.state.cache[url]
        for _, e in ipairs(c and c.extensions or {}) do
            local cur = offered[e.id]
            if not cur or e.version > cur.version then
                e.repo_name = c.name
                offered[e.id] = e
            end
        end
    end
    local out = { updates = {}, installed = {}, available = {} }
    for _, src in ipairs(Sources.list) do
        local meta = Sources.meta[src.id] or {}
        local inst = self.state.installed[src.id]
        local version = tonumber(src.version) or (inst and inst.version) or 1
        local item = { id = src.id, name = src.name, kind = src.kind, lang = src.lang or "",
                       version = version, origin = meta.origin, src = src, meta = meta,
                       repo_name = inst and inst.repo_name, disabled = Sources.isDisabled(src.id) }
        local e = offered[src.id]
        if e and e.version > version then
            item.entry, item.state = e, "update"
            out.updates[#out.updates + 1] = item
        else
            item.state = "installed"
            out.installed[#out.installed + 1] = item
        end
        offered[src.id] = nil
    end
    for _, e in pairs(offered) do
        out.available[#out.available + 1] = { id = e.id, name = e.name, kind = e.kind, lang = e.lang,
            version = e.version, entry = e, state = "available", repo_name = e.repo_name,
            description = e.description }
    end
    local function by_name(a, b) return a.name:lower() < b.name:lower() end
    table.sort(out.updates, by_name); table.sort(out.available, by_name)
    table.sort(out.installed, function(a, b)
        if (a.origin == "builtin") ~= (b.origin == "builtin") then return a.origin ~= "builtin" end
        return by_name(a, b)
    end)
    return out
end

--- Downloads, checks and saves one extension. Returns src or nil, err.
function Ext:install(entry)
    local code, err = fetch(entry.file_url, MAX_FILE)
    if not code then return nil, err end
    if sha256(code) ~= entry.sha256 then
        return nil, "the file doesn't match its checksum in the repository, so it wasn't installed"
    end
    local src, cerr = Sources.compile(code, entry.id .. ".lua")
    if not src then return nil, "the extension failed to load: " .. tostring(cerr) end
    if src.id ~= entry.id then return nil, "the file's id (" .. tostring(src.id) .. ") differs from the index" end
    Util.mkdirp(self.sources_dir)
    local path = self.sources_dir .. "/" .. entry.id .. ".lua"
    local ok, werr = Util.writeFile(path, code)
    if not ok then return nil, werr or "couldn't save the file" end
    self.state.installed[entry.id] = {
        version = tonumber(src.version) or entry.version, repo = entry.repo,
        repo_name = entry.repo_name, sha256 = entry.sha256, installed = os.time(),
    }
    self:save()
    return src
end

--- Removes an extension file (built-in sources can only be disabled).
function Ext:uninstall(id)
    local meta = Sources.meta[id]
    if not meta or meta.origin == "builtin" then return nil, "built-in sources can't be removed" end
    if meta.path then os.remove(meta.path) end
    self.state.installed[id] = nil
    self:save()
    return true
end

return Ext

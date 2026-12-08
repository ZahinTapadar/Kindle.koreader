--[[--
InkShelf's library database.

Kept as small Lua data files so nothing large sits in RAM:

    <dir>/library.lua         index of followed series (one line each)
    <dir>/series/<hash>.lua   one file per series: details, chapters,
                              read marks and downloaded files
    <dir>/history.lua         recently read chapters
    <dir>/updates.lua         recently found new chapters
    <dir>/settings.lua        plugin settings

Chapter tables are normalised to:
    { id, title, num, vol, group, date, order, url, sort }
]]

local Util = require("inkshelf/util")

local Store = {}
Store.__index = Store

local HISTORY_MAX = 60
local UPDATES_MAX = 120

function Store.new(dir)
    Util.mkdirp(dir .. "/series")
    local self = setmetatable({ dir = dir, cache = {} }, Store)
    self.index = Util.loadData(dir .. "/library.lua") or { series = {} }
    self.index.series = self.index.series or {}
    return self
end

function Store.key(source_id, series_id)
    return source_id .. ":" .. tostring(series_id)
end

function Store:_seriesPath(key)
    return self.dir .. "/series/" .. Util.hash(key) .. ".lua"
end

function Store:_saveIndex()
    return Util.saveData(self.dir .. "/library.lua", self.index)
end

---------------------------------------------------------------------------
-- chapters
---------------------------------------------------------------------------
function Store.chapterLabel(ch)
    local parts = {}
    if ch.vol and ch.vol ~= "" then parts[#parts + 1] = "Vol." .. ch.vol end
    if ch.num then parts[#parts + 1] = "Ch." .. Util.fmtNum(ch.num) end
    local head = table.concat(parts, " ")
    local title = ch.title and Util.trim(ch.title) or ""
    if head ~= "" and title ~= "" then
        -- avoid "Ch.1 · Chapter 1"
        if title:lower():gsub("%s", "") == ("chapter" .. Util.fmtNum(ch.num or -1)) then return head end
        return head .. " · " .. title
    end
    if head ~= "" then return head end
    if title ~= "" then return title end
    return "Chapter"
end

local function normalise(list)
    for i, ch in ipairs(list) do
        ch.id = tostring(ch.id)
        if type(ch.num) == "string" then ch.num = tonumber(ch.num) end
        if ch.vol ~= nil then ch.vol = tostring(ch.vol) end
        ch.order = ch.order or i
        ch.sort = ch.num or ch.order
    end
    -- stable sort ascending by number, then by source order
    table.sort(list, function(a, b)
        if a.sort ~= b.sort then return a.sort < b.sort end
        return a.order < b.order
    end)
    return list
end
Store.normalise = normalise

---------------------------------------------------------------------------
-- series records
---------------------------------------------------------------------------

--- Returns the stored record or nil.
function Store:getSeries(key)
    local rec = self.cache[key]
    if rec then return rec end
    rec = Util.loadData(self:_seriesPath(key))
    if rec then
        rec.read = rec.read or {}
        rec.downloaded = rec.downloaded or {}
        rec.chapters = rec.chapters or {}
        self.cache[key] = rec
    end
    return rec
end

--- Gets or creates a record from a source listing stub.
function Store:series(source, stub)
    local key = Store.key(source.id, stub.id)
    local rec = self:getSeries(key)
    if not rec then
        rec = { key = key, source = source.id, kind = source.kind, id = tostring(stub.id),
                chapters = {}, read = {}, downloaded = {} }
        self.cache[key] = rec
    end
    for _, f in ipairs{ "title", "author", "cover_url", "url", "description", "status", "tags", "long_strip", "extra" } do
        if stub[f] ~= nil then rec[f] = stub[f] end
    end
    return rec
end

function Store:saveSeries(rec)
    Util.saveData(self:_seriesPath(rec.key), rec)
    if self.index.series[rec.key] then
        self:_refreshIndexEntry(rec)
        self:_saveIndex()
    end
end

function Store:_refreshIndexEntry(rec)
    local e = self.index.series[rec.key] or { added = os.time() }
    e.key, e.title, e.source, e.kind, e.author = rec.key, rec.title, rec.source, rec.kind, rec.author
    e.total = #rec.chapters
    e.unread = self:unreadCount(rec)
    e.downloaded = 0
    for _ in pairs(rec.downloaded) do e.downloaded = e.downloaded + 1 end
    e.last_read_at = rec.last_read_at
    e.updated_at = rec.updated_at
    self.index.series[rec.key] = e
end

function Store:inLibrary(key)
    return self.index.series[key] ~= nil
end

function Store:addToLibrary(rec)
    self:_refreshIndexEntry(rec)
    Util.saveData(self:_seriesPath(rec.key), rec)
    self:_saveIndex()
end

function Store:removeFromLibrary(key)
    self.index.series[key] = nil
    self:_saveIndex()
end

--- Library entries sorted: unread first, then most recently read, then title.
function Store:library(kind)
    local out = {}
    for _, e in pairs(self.index.series) do
        if not kind or e.kind == kind then out[#out + 1] = e end
    end
    table.sort(out, function(a, b)
        local ua, ub = (a.unread or 0) > 0, (b.unread or 0) > 0
        if ua ~= ub then return ua end
        local ra, rb = a.last_read_at or 0, b.last_read_at or 0
        if ra ~= rb then return ra > rb end
        return (a.title or ""):lower() < (b.title or ""):lower()
    end)
    return out
end

---------------------------------------------------------------------------
-- chapter state
---------------------------------------------------------------------------

--- Merges a fresh chapter list. Returns the list of new chapters.
function Store:setChapters(rec, chapters)
    normalise(chapters)
    local known = {}
    for _, ch in ipairs(rec.chapters) do known[ch.id] = true end
    local had_any = #rec.chapters > 0
    local new = {}
    for _, ch in ipairs(chapters) do
        if had_any and not known[ch.id] then new[#new + 1] = ch end
    end
    -- forget read/downloaded marks for chapters the source removed
    local present = {}
    for _, ch in ipairs(chapters) do present[ch.id] = true end
    for id in pairs(rec.read) do if not present[id] then rec.read[id] = nil end end
    rec.chapters = chapters
    rec.checked_at = os.time()
    if #new > 0 then rec.updated_at = os.time() end
    return new
end

function Store:unreadCount(rec)
    local n = 0
    for _, ch in ipairs(rec.chapters) do
        if not rec.read[ch.id] then n = n + 1 end
    end
    return n
end

function Store:readCount(rec)
    local n = 0
    for _, ch in ipairs(rec.chapters) do
        if rec.read[ch.id] then n = n + 1 end
    end
    return n
end

function Store:downloadedCount(rec)
    local n = 0
    for _ in pairs(rec.downloaded or {}) do n = n + 1 end
    return n
end

function Store:progressRatio(rec)
    local total = #rec.chapters
    if total == 0 then return 0 end
    return self:readCount(rec) / total
end

function Store:isCompleted(rec)
    return #rec.chapters > 0 and self:unreadCount(rec) == 0
end

function Store:findChapter(rec, cid)
    for i, ch in ipairs(rec.chapters) do
        if ch.id == cid then return ch, i end
    end
end

function Store:setRead(rec, cid, read)
    rec.read[cid] = read and os.time() or nil
end

--- Marks every chapter before `cid` (in reading order) as read.
function Store:markPreviousRead(rec, cid)
    local _, idx = self:findChapter(rec, cid)
    if not idx then return end
    for i = 1, idx - 1 do
        local id = rec.chapters[i].id
        rec.read[id] = rec.read[id] or os.time()
    end
end

--- First unread chapter after the last read one (Mihon's "Continue").
function Store:nextUnread(rec)
    local last = 0
    for i, ch in ipairs(rec.chapters) do
        if rec.read[ch.id] then last = i end
    end
    for i = last + 1, #rec.chapters do
        if not rec.read[rec.chapters[i].id] then return rec.chapters[i], i end
    end
    for i, ch in ipairs(rec.chapters) do
        if not rec.read[ch.id] then return ch, i end
    end
end

function Store:nextChapter(rec, cid)
    local _, idx = self:findChapter(rec, cid)
    if idx then return rec.chapters[idx + 1] end
end

function Store:setDownloaded(rec, cid, path)
    rec.downloaded[cid] = path
end

--- Returns the downloaded path if the file still exists.
function Store:downloadedPath(rec, cid)
    local p = rec.downloaded[cid]
    if p and Util.exists(p) then return p end
    if p then rec.downloaded[cid] = nil end
end

---------------------------------------------------------------------------
-- history / updates / settings
---------------------------------------------------------------------------
local function push_capped(path, entry, max, same)
    local list = Util.loadData(path) or {}
    for i = #list, 1, -1 do
        if same and same(list[i]) then table.remove(list, i) end
    end
    table.insert(list, 1, entry)
    while #list > max do table.remove(list) end
    Util.saveData(path, list)
end

function Store:addHistory(rec, ch)
    rec.last_read_at = os.time()
    rec.last_chapter = ch.id
    push_capped(self.dir .. "/history.lua",
        { key = rec.key, cid = ch.id, title = rec.title, label = Store.chapterLabel(ch), time = os.time() },
        HISTORY_MAX, function(e) return e.key == rec.key end)
end

function Store:history()
    return Util.loadData(self.dir .. "/history.lua") or {}
end

function Store:addUpdates(rec, chapters)
    local list = Util.loadData(self.dir .. "/updates.lua") or {}
    for i = #chapters, 1, -1 do
        local ch = chapters[i]
        table.insert(list, 1, { key = rec.key, cid = ch.id, title = rec.title,
                                label = Store.chapterLabel(ch), time = os.time() })
    end
    while #list > UPDATES_MAX do table.remove(list) end
    Util.saveData(self.dir .. "/updates.lua", list)
end

function Store:updates()
    return Util.loadData(self.dir .. "/updates.lua") or {}
end

function Store:clearUpdates()
    Util.saveData(self.dir .. "/updates.lua", {})
end

---------------------------------------------------------------------------
-- reading log (for Reading insights): chapters finished per day, and which
-- series were read each month. Small: one number per day.
---------------------------------------------------------------------------
function Store:stats()
    if not self._stats then
        self._stats = Util.loadData(self.dir .. "/stats.lua") or {}
        self._stats.days = self._stats.days or {}
        self._stats.months = self._stats.months or {}
    end
    return self._stats
end

function Store:logRead(rec, t)
    t = t or os.time()
    local st = self:stats()
    local day, month = os.date("%Y-%m-%d", t), os.date("%Y-%m", t)
    st.days[day] = (st.days[day] or 0) + 1
    st.months[month] = st.months[month] or {}
    st.months[month][rec.key] = true
    Util.saveData(self.dir .. "/stats.lua", st)
end

function Store:settings()
    if not self._settings then
        self._settings = Util.loadData(self.dir .. "/settings.lua") or {}
    end
    return self._settings
end

function Store:getSetting(k, default)
    local v = self:settings()[k]
    if v == nil then return default end
    return v
end

function Store:setSetting(k, v)
    self:settings()[k] = v
    Util.saveData(self.dir .. "/settings.lua", self._settings)
end

--- Drops cached records (call when the UI closes to free RAM).
function Store:flushCache()
    self.cache = {}
end

return Store

--[[--
Shared InkShelf state for the File Manager and Reader sides of the plugin.
Everything is created lazily on first use, so KOReader starts as fast as
before the plugin was installed.
]]

local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Util = require("inkshelf/util")
local Store = require("inkshelf/store")
local Sources = require("inkshelf/sources")
local Downloader = require("inkshelf/downloader")

local App = {}

function App:init(plugin_dir)
    if self.store then return self end
    self.plugin_dir = plugin_dir
    self.data_dir = DataStorage:getSettingsDir() .. "/inkshelf"
    self.store = Store.new(self.data_dir)
    self.sources = Sources
    self:loadSources()
    local Extensions = require("inkshelf/extensions")
    self.extensions = Extensions.new{ data_dir = self.data_dir, sources_dir = self.data_dir .. "/sources" }
    self.downloader = Downloader.new{ store = self.store, sources = Sources, root = self:downloadRoot() }
    local Covers = require("inkshelf/covers")
    Covers.init(self.data_dir .. "/covers")
    local keep = {}
    for __, e in ipairs(self.store:library()) do keep[e.key] = true end
    pcall(Covers.prune, keep)
    return self
end

--- (Re)loads built-in sources, then extensions from the user folder.
function App:loadSources()
    Sources.reset()
    Sources.loadDir(self.plugin_dir .. "/sources", "builtin")
    Util.mkdirp(self.data_dir .. "/sources")
    Sources.loadDir(self.data_dir .. "/sources", "user")
    Sources.setDisabled(self.store:getSetting("disabled_sources", {}))
    for __, e in ipairs(Sources.errors) do logger.warn("InkShelf source error:", e) end
end

--- Hides a source from Browse (series already in the library keep working).
function App:setSourceDisabled(id, disabled)
    local set = Util.shallowCopy(self.store:getSetting("disabled_sources", {}))
    set[id] = disabled or nil
    self.store:setSetting("disabled_sources", set)
    Sources.setDisabled(set)
end

function App:defaultRoot()
    local home = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if not home and Device:isKindle() then home = "/mnt/us" end
    if not home then home = DataStorage:getDataDir() end
    return home .. "/InkShelf"
end

function App:downloadRoot()
    return self.store:getSetting("download_dir") or self:defaultRoot()
end

function App:setDownloadRoot(path)
    self.store:setSetting("download_dir", path)
    self.downloader.root = path
end

--- Image optimiser for manga downloads (nil when both options are off).
function App:imageOpt()
    local split = self.store:getSetting("split_long_strips", true)
    local downscale = self.store:getSetting("downscale_pages", false)
    if not split and not downscale then return nil end
    local Screen = Device.screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    local ImageOpt = require("inkshelf/imageopt")
    return ImageOpt.new{ split = split, downscale = downscale,
                         screen_w = math.min(w, h), screen_h = math.max(w, h), tmp_dir = self.data_dir }
end

function App:context(src)
    return Sources.context(src, self.store)
end

---------------------------------------------------------------------------
-- running network work with a dismissable progress message
---------------------------------------------------------------------------

--- Runs fn inside Trapper (so Trapper:info can show progress and be
-- tapped to cancel), after making sure Wi-Fi is on.
function App:runOnline(fn)
    local NetworkMgr = require("ui/network/manager")
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            local ok, err = xpcall(fn, debug.traceback)
            Trapper:clear()
            if not ok then
                logger.err("InkShelf:", err)
                UIManager:show(InfoMessage:new{ text = T(_("Something went wrong:\n%1"), tostring(err):match("^[^\n]*")) })
            end
        end)
    end)
end

--- Shows a progress line. Returns false if the user tapped to cancel.
function App:progress(text)
    return Trapper:info(text, true)
end

function App:error(msg)
    UIManager:show(InfoMessage:new{ text = msg, timeout = 6 })
end

--- Refreshes a series' details and chapter list from its source.
-- Must run inside runOnline. Returns new chapters or nil, err.
function App:refreshSeries(rec, with_details)
    local src = Sources.get(rec.source)
    if not src then return nil, T(_("Source '%1' is not installed."), rec.source) end
    local ctx = self:context(src)
    if with_details and src.details then
        local d, err = src:details(rec, ctx)
        if d then
            self.store:series(src, d)
        else
            logger.warn("InkShelf details failed:", err)
        end
    end
    local chapters, err = src:chapters(rec, ctx)
    if not chapters then return nil, err end
    local new = self.store:setChapters(rec, chapters)
    if #new > 0 and self.store:inLibrary(rec.key) then self.store:addUpdates(rec, new) end
    self.store:saveSeries(rec)
    if rec.cover_url then pcall(require("inkshelf/covers").fetch, rec.key, rec.cover_url) end
    return new
end

--- Fetches missing covers for a page of listing results (keys must be
-- set). Must run inside runOnline. Stops when the user cancels.
function App:fetchCovers(items, limit)
    local Covers = require("inkshelf/covers")
    local list = {}
    for __, it in ipairs(items) do
        if it.key and it.cover_url then list[#list + 1] = { key = it.key, url = it.cover_url } end
    end
    return Covers.fetchMany(list, limit or 12, nil, function(i, n)
        return self:progress(T(_("Fetching covers %1 of %2\n\nTap to skip."), i, n))
    end)
end

function App:notifyLibraryChanged()
    local ok_ev, Event = pcall(require, "ui/event")
    if ok_ev and Event then
        pcall(UIManager.broadcastEvent, UIManager, Event:new("BookMetadataChanged", "inkshelf"))
    end
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    if ok_fm and FileManager and FileManager.instance and FileManager.instance.onRefresh then
        pcall(FileManager.instance.onRefresh, FileManager.instance)
    end
end

--- Collects chapters to batch-download from a series ("next5", "unread", "all").
function App:collectBatchChapters(rec, mode)
    local list = {}
    local nxt = self.store:nextUnread(rec)
    local start_i = 1
    if mode == "next5" and nxt then
        local _, idx = self.store:findChapter(rec, nxt.id)
        start_i = idx or 1
    end
    for i = start_i, #rec.chapters do
        local ch = rec.chapters[i]
        local already = self.store:downloadedPath(rec, ch.id)
        local want = (mode == "all")
            or (mode == "unread" and not rec.read[ch.id])
            or (mode == "next5" and not rec.read[ch.id])
        if want and not already then
            list[#list + 1] = ch
            if mode == "next5" and #list >= 5 then break end
        end
    end
    return list
end

--- Downloads chapters with progress. Must run inside runOnline.
-- Returns number downloaded, last path, error.
function App:downloadChapters(rec, chapters)
    self.downloader.image_opt = (rec.kind == "manga") and self:imageOpt() or nil
    local done, last_path, last_err = 0, nil, nil
    for n, ch in ipairs(chapters) do
        local label = Store.chapterLabel(ch)
        local path, err = self.downloader:download(rec, ch, function(i, total)
            local prefix = #chapters > 1 and T("(%1/%2) ", n, #chapters) or ""
            if rec.kind == "manga" then
                return self:progress(T(_("%1Downloading %2\npage %3 of %4\n\nTap to cancel."), prefix, label, i, total))
            end
            return self:progress(T(_("%1Downloading %2\n\nTap to cancel."), prefix, label))
        end)
        self.store:saveSeries(rec)
        if path then
            done, last_path = done + 1, path
        else
            last_err = err
            if err == "cancelled" then break end
            logger.warn("InkShelf download failed:", label, err)
            if not self:progress(T(_("Could not download %1:\n%2"), label, err)) then break end
        end
    end
    if done > 0 then self:notifyLibraryChanged() end
    return done, last_path, last_err
end

---------------------------------------------------------------------------
-- reading
---------------------------------------------------------------------------

--- Opens a file in KOReader's reader (switching document if one is open).
function App:openFile(path)
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI.instance then
        ReaderUI.instance:switchDocument(path)
    else
        ReaderUI:showReader(path)
    end
end

--- Downloads (if needed) and opens a chapter. on_close() closes the
-- browser just before the reader opens. Prefetches the next chapter for
-- novels (and for manga if enabled).
function App:openChapter(rec, ch, on_close)
    local path = self.store:downloadedPath(rec, ch.id)
    local function go(p)
        self.store:addHistory(rec, ch)
        self.store:saveSeries(rec)
        if on_close then on_close() end
        UIManager:nextTick(function() self:openFile(p) end)
    end
    local function prefetch_wanted()
        local key = rec.kind == "manga" and "prefetch_manga" or "prefetch_novel"
        return self.store:getSetting(key, rec.kind ~= "manga")
    end
    local nxt = self.store:nextChapter(rec, ch.id)
    if path and not (prefetch_wanted() and nxt and not self.store:downloadedPath(rec, nxt.id)) then
        return go(path)
    end
    self:runOnline(function()
        if not path then
            local n, p, err = self:downloadChapters(rec, { ch })
            if n == 0 then
                if err ~= "cancelled" then self:error(T(_("Download failed:\n%1"), tostring(err))) end
                return
            end
            path = p
        end
        if prefetch_wanted() and nxt and not self.store:downloadedPath(rec, nxt.id) then
            self:downloadChapters(rec, { nxt })
        end
        Trapper:clear()
        go(path)
    end)
end

--- Identifies an InkShelf chapter file. Returns rec, chapter or nil.
function App:chapterForFile(path)
    if not path then return nil end
    local key, cid = Downloader.lookup(path)
    if not key then return nil end
    local rec = self.store:getSeries(key)
    if not rec then return nil end
    local ch = self.store:findChapter(rec, cid)
    if not ch then return nil end
    return rec, ch
end

function App:markRead(rec, ch)
    if not rec.read[ch.id] then
        self.store:setRead(rec, ch.id, true)
        self.store:logRead(rec)
        self.store:saveSeries(rec)
        if self.store:getSetting("delete_after_read", false) then
            -- keep the file that is open right now; delete older read ones
            for __, c in ipairs(rec.chapters) do
                if c.id ~= ch.id and rec.read[c.id] and rec.downloaded[c.id] then
                    self.downloader:delete(rec, c.id)
                end
            end
            self.store:saveSeries(rec)
        end
    end
end

--- Opens the chapter after `ch` (downloading it if needed).
function App:openNext(rec, ch)
    local nxt = self.store:nextChapter(rec, ch.id)
    if not nxt then
        UIManager:show(InfoMessage:new{ text = _("This is the last chapter for now."), timeout = 3 })
        return
    end
    self:openChapter(rec, nxt)
end

return App

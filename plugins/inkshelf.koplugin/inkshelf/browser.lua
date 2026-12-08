--[[--
InkShelf's full-screen browser: Library, Updates, History, Browse and
Settings, built on KOReader's own Menu widget (plain text lists render
fast on e-ink and use very little RAM).

Navigation: each screen is a function returning (title, items, subtitle).
Opening a screen pushes it on a stack; the back arrow pops it; the menu
icon in the title bar jumps home.
]]

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local TextViewer = require("ui/widget/textviewer")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local App = require("inkshelf/app")
local Store = require("inkshelf/store")
local Util = require("inkshelf/util")

local Browser = Menu:extend{
    title = "InkShelf",
    is_popout = false,
    is_borderless = true,
    covers_fullscreen = true,
    title_bar_fm_style = true,
    title_shrink_font_to_fit = true,
    title_bar_left_icon = "appbar.menu",
}

function Browser:init()
    self.app = App
    self.stack = {}
    self.item_table = {}
    Menu.init(self)
    self.onLeftButtonTap = function() self:goHome() end
    -- `root` (optional) is the first screen, e.g. settings opened from the
    -- new library view; `on_close` runs when this browser closes.
    local root = self.root
    self:push(function()
        if root then return root(self) end
        return self:homeScreen()
    end)
end

---------------------------------------------------------------------------
-- navigation
---------------------------------------------------------------------------
function Browser:render(keep_position)
    local top = self.stack[#self.stack]
    if not top then return end
    local title, items, subtitle = top.fn()
    local itemnumber
    if keep_position and self.page and self.perpage then
        itemnumber = math.min((self.page - 1) * self.perpage + 1, #items)
        if itemnumber < 1 then itemnumber = nil end
    end
    self.paths = {}
    for i = 2, #self.stack do self.paths[i - 1] = true end
    self:switchItemTable(title, items, itemnumber, nil, subtitle or "")
end

function Browser:push(fn)
    if self.stack[#self.stack] then self.stack[#self.stack].page = self.page end
    self.stack[#self.stack + 1] = { fn = fn }
    self:render()
end

function Browser:refresh() self:render(true) end

function Browser:onReturn()
    if #self.stack <= 1 then return true end
    table.remove(self.stack)
    local page = self.stack[#self.stack].page
    self:render()
    if page and page > 1 and self.onGotoPage then self:onGotoPage(page) end
    return true
end

function Browser:goHome()
    while #self.stack > 1 do table.remove(self.stack) end
    self:render()
end

function Browser:onClose()
    UIManager:close(self)
    App.store:flushCache()
    if self.on_close then self.on_close(self.closing_for_reader) end
    return true
end

function Browser:onMenuHold(item)
    if item.hold_callback then item.hold_callback() end
    return true
end

local function dialog(title, rows)
    local dlg
    local buttons = {}
    for __, r in ipairs(rows) do
        if r then
            buttons[#buttons + 1] = { {
                text = r[1],
                enabled = r.enabled ~= false,
                callback = function() UIManager:close(dlg); r[2]() end,
            } }
        end
    end
    dlg = ButtonDialog:new{ title = title, title_align = "center", buttons = buttons }
    UIManager:show(dlg)
end

---------------------------------------------------------------------------
-- home
---------------------------------------------------------------------------
function Browser:homeScreen()
    local store = App.store
    local function count(kind)
        local n, unread = 0, 0
        for __, e in ipairs(store:library(kind)) do
            n = n + 1
            unread = unread + (e.unread or 0)
        end
        if n == 0 then return "" end
        return unread > 0 and T(_("%1 · %2 unread"), n, unread) or tostring(n)
    end
    local items = {
        { text = _("Manga library"), mandatory = count("manga"), bold = true,
          callback = function() self:push(function() return self:libraryScreen("manga") end) end },
        { text = _("Novel library"), mandatory = count("novel"), bold = true,
          callback = function() self:push(function() return self:libraryScreen("novel") end) end },
        { text = _("Updates"), mandatory = #store:updates() > 0 and tostring(#store:updates()) or "",
          callback = function() self:push(function() return self:updatesScreen() end) end },
        { text = _("History"),
          callback = function() self:push(function() return self:historyScreen() end) end },
        { text = _("Browse sources"),
          callback = function() self:push(function() return self:sourcesScreen() end) end },
        { text = _("Downloaded files"), mandatory = "↗",
          callback = function() self:openDownloadsFolder() end },
        { text = _("Settings"),
          callback = function() self:push(function() return self:settingsScreen() end) end },
    }
    return "InkShelf", items, _("manga · manhwa · web novels")
end

function Browser:openDownloadsFolder()
    local root = App:downloadRoot()
    Util.mkdirp(root)
    self:onClose()
    UIManager:nextTick(function()
        local FileManager = require("apps/filemanager/filemanager")
        local ReaderUI = require("apps/reader/readerui")
        if ReaderUI.instance then
            ReaderUI.instance:onClose()
            FileManager:showFiles(root)
        elseif FileManager.instance then
            FileManager.instance.file_chooser:changeToPath(root)
        else
            FileManager:showFiles(root)
        end
    end)
end

---------------------------------------------------------------------------
-- library
---------------------------------------------------------------------------
function Browser:libraryScreen(kind)
    local items = {}
    local entries = App.store:library(kind)
    if #entries > 0 then
        items[#items + 1] = { text = _("↻ Check for new chapters"), bold = true,
            callback = function() self:checkUpdates(kind) end }
    end
    for __, e in ipairs(entries) do
        local src = App.sources.get(e.source)
        items[#items + 1] = {
            text = e.title or "?",
            mandatory = (e.unread or 0) > 0 and T(_("%1 unread"), e.unread) or (src and src.name or e.source),
            bold = (e.unread or 0) > 0,
            callback = function() self:openSeriesKey(e.key) end,
            hold_callback = function() self:seriesActions(App.store:getSeries(e.key)) end,
        }
    end
    if #entries == 0 then
        items[1] = { text = _("Nothing here yet. Browse a source and add a series."),
            callback = function() self:push(function() return self:sourcesScreen(kind) end) end }
    end
    return kind == "manga" and _("Manga library") or _("Novel library"), items,
        T(_("%1 series · long-press for options"), #entries)
end

function Browser:checkUpdates(kind)
    local entries = App.store:library(kind)
    App:runOnline(function()
        local found, failed = 0, 0
        for i, e in ipairs(entries) do
            if not App:progress(T(_("Checking %1 of %2\n%3\n\nTap to stop."), i, #entries, e.title)) then break end
            local rec = App.store:getSeries(e.key)
            if rec then
                local new = App:refreshSeries(rec, false)
                if new then found = found + #new else failed = failed + 1 end
                if new and #new > 0 and App.store:getSetting("auto_download_new", false) then
                    App:downloadChapters(rec, new)
                end
            end
        end
        Trapper:clear()
        local msg = found > 0 and T(_("%1 new chapters."), found) or _("No new chapters.")
        if failed > 0 then msg = msg .. "\n" .. T(_("%1 series could not be checked."), failed) end
        UIManager:show(InfoMessage:new{ text = msg, timeout = 3 })
        self:refresh()
    end)
end

---------------------------------------------------------------------------
-- series
---------------------------------------------------------------------------
function Browser:openSeriesKey(key)
    local rec = App.store:getSeries(key)
    if rec then self:openSeries(rec) end
end

--- Opens a series screen, fetching details/chapters first if needed.
function Browser:openSeries(rec, force)
    if #rec.chapters > 0 and not force then
        self:push(function() return self:seriesScreen(rec) end)
        return
    end
    App:runOnline(function()
        App:progress(T(_("Loading %1…"), rec.title or ""))
        local new, err = App:refreshSeries(rec, true)
        Trapper:clear()
        if not new then
            App:error(T(_("Could not load chapters:\n%1"), tostring(err)))
            return
        end
        if force then self:refresh() else self:push(function() return self:seriesScreen(rec) end) end
    end)
end

function Browser:seriesScreen(rec)
    local store = App.store
    local items = {}
    local in_lib = store:inLibrary(rec.key)
    local nxt = store:nextUnread(rec)

    items[#items + 1] = {
        text = nxt and (T(_("▶ Continue: %1"), Store.chapterLabel(nxt))) or _("✓ All caught up"),
        bold = true,
        callback = function()
            if nxt then App:openChapter(rec, nxt, function() self:onClose() end) end
        end,
    }
    items[#items + 1] = {
        text = in_lib and _("★ In your library") or _("☆ Add to library"),
        mandatory = in_lib and _("hold to remove") or "",
        callback = function()
            if not in_lib then store:addToLibrary(rec); self:refresh() end
        end,
        hold_callback = function()
            if in_lib then store:removeFromLibrary(rec.key); self:refresh() end
        end,
    }
    items[#items + 1] = {
        text = _("About this series"),
        mandatory = rec.status or "",
        callback = function() self:showAbout(rec) end,
    }
    items[#items + 1] = {
        text = _("More…"), mandatory = T(_("%1 chapters · %2 unread"), #rec.chapters, store:unreadCount(rec)),
        callback = function() self:seriesActions(rec) end,
    }

    local order = {}
    for i = 1, #rec.chapters do order[i] = rec.chapters[i] end
    if store:getSetting("newest_first", true) then
        for i = 1, math.floor(#order / 2) do order[i], order[#order - i + 1] = order[#order - i + 1], order[i] end
    end
    -- show the scanlation group only when several groups did the same chapter
    local seen, dup = {}, {}
    for __, ch in ipairs(order) do
        if ch.num then
            if seen[ch.num] then dup[ch.num] = true end
            seen[ch.num] = true
        end
    end
    for __, ch in ipairs(order) do
        local read = rec.read[ch.id] ~= nil
        local down = rec.downloaded[ch.id] ~= nil
        local label = Store.chapterLabel(ch)
        if ch.num and dup[ch.num] and ch.group then label = label .. " [" .. ch.group .. "]" end
        items[#items + 1] = {
            text = (read and "  " or "● ") .. label,
            mandatory = (down and "↓ " or "") .. (ch.date or ""),
            dim = read,
            callback = function() App:openChapter(rec, ch, function() self:onClose() end) end,
            hold_callback = function() self:chapterActions(rec, ch) end,
        }
    end
    return rec.title or "?", items, (rec.author or "") .. (rec.author and " · " or "") .. self:sourceName(rec)
end

function Browser:sourceName(rec)
    local src = App.sources.get(rec.source)
    return src and src.name or rec.source
end

function Browser:showAbout(rec)
    local lines = { rec.title or "" }
    if rec.author then lines[#lines + 1] = T(_("by %1"), rec.author) end
    lines[#lines + 1] = T(_("Source: %1"), self:sourceName(rec))
    if rec.status then lines[#lines + 1] = T(_("Status: %1"), rec.status) end
    if rec.tags and #rec.tags > 0 then lines[#lines + 1] = T(_("Tags: %1"), table.concat(rec.tags, ", ")) end
    if rec.url then lines[#lines + 1] = rec.url end
    lines[#lines + 1] = ""
    lines[#lines + 1] = rec.description or _("No description.")
    UIManager:show(TextViewer:new{ title = rec.title, text = table.concat(lines, "\n") })
end

function Browser:seriesActions(rec)
    if not rec then return end
    local store = App.store
    local unread = {}
    for __, ch in ipairs(rec.chapters) do
        if not rec.read[ch.id] and not rec.downloaded[ch.id] then unread[#unread + 1] = ch end
    end
    local next5 = {}
    for i = 1, math.min(5, #unread) do next5[i] = unread[i] end
    dialog(rec.title, {
        { _("Refresh chapter list"), function() self:openSeries(rec, true) end },
        { T(_("Download next %1 unread"), #next5), enabled = #next5 > 0, function()
            App:runOnline(function()
                local n = App:downloadChapters(rec, next5)
                Trapper:clear()
                UIManager:show(InfoMessage:new{ text = T(_("Downloaded %1 chapters."), n), timeout = 2 })
                self:refresh()
            end)
        end },
        { T(_("Download all unread (%1)"), #unread), enabled = #unread > 0, function()
            App:runOnline(function()
                local n = App:downloadChapters(rec, unread)
                Trapper:clear()
                UIManager:show(InfoMessage:new{ text = T(_("Downloaded %1 chapters."), n), timeout = 2 })
                self:refresh()
            end)
        end },
        rec.kind == "novel" and App.sources.get(rec.source) and App.sources.get(rec.source).chapterContent
            and { _("Export chapters as one EPUB…"), function() self:exportVolume(rec) end } or false,
        { _("Mark all as read"), function()
            for __, ch in ipairs(rec.chapters) do store:setRead(rec, ch.id, true) end
            store:saveSeries(rec); self:refresh()
        end },
        { _("Mark all as unread"), function()
            rec.read = {}
            store:saveSeries(rec); self:refresh()
        end },
        { _("Delete downloaded files"), function()
            UIManager:show(ConfirmBox:new{
                text = T(_("Delete all downloaded chapters of %1?"), rec.title),
                ok_text = _("Delete"),
                ok_callback = function()
                    for cid in pairs(rec.downloaded) do App.downloader:delete(rec, cid) end
                    store:saveSeries(rec); self:refresh()
                end,
            })
        end },
        store:inLibrary(rec.key) and { _("Remove from library"), function()
            store:removeFromLibrary(rec.key); self:refresh()
        end } or { _("Add to library"), function() store:addToLibrary(rec); self:refresh() end },
    })
end

function Browser:chapterActions(rec, ch)
    local store = App.store
    local read = rec.read[ch.id] ~= nil
    local down = store:downloadedPath(rec, ch.id) ~= nil
    dialog(Store.chapterLabel(ch), {
        { read and _("Mark as unread") or _("Mark as read"), function()
            store:setRead(rec, ch.id, not read); store:saveSeries(rec); self:refresh()
        end },
        { _("Mark previous chapters as read"), function()
            store:markPreviousRead(rec, ch.id); store:saveSeries(rec); self:refresh()
        end },
        down and { _("Delete download"), function()
            App.downloader:delete(rec, ch.id); store:saveSeries(rec); self:refresh()
        end } or { _("Download"), function()
            App:runOnline(function()
                App:downloadChapters(rec, { ch })
                Trapper:clear()
                self:refresh()
            end)
        end },
    })
end

function Browser:exportVolume(rec)
    local dlg
    dlg = InputDialog:new{
        title = _("Export chapters as one EPUB"),
        description = T(_("Chapter positions 1 to %1, e.g. 1-50"), #rec.chapters),
        input = "1-" .. math.min(#rec.chapters, 50),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Export"), is_enter_default = true, callback = function()
                local a, b = dlg:getInputText():match("(%d+)%s*%-%s*(%d+)")
                UIManager:close(dlg)
                a, b = tonumber(a), tonumber(b)
                if not a or not b or a < 1 or b > #rec.chapters or a > b then
                    return App:error(_("Please enter a range like 1-50."))
                end
                local list = {}
                for i = a, b do list[#list + 1] = rec.chapters[i] end
                App:runOnline(function()
                    App:progress(T(_("Building EPUB with %1 chapters…\nThis reads each chapter from the site."), #list))
                    local path, err = App.downloader:exportVolume(rec, list)
                    Trapper:clear()
                    if path then
                        App:notifyLibraryChanged()
                        UIManager:show(ConfirmBox:new{
                            text = T(_("Saved:\n%1\n\nOpen it now?"), Util.basename(path)),
                            ok_text = _("Open"),
                            ok_callback = function() self:onClose(); App:openFile(path) end,
                        })
                    else
                        App:error(T(_("Export failed:\n%1"), tostring(err)))
                    end
                end)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

---------------------------------------------------------------------------
-- updates & history
---------------------------------------------------------------------------
function Browser:updatesScreen()
    local items = {
        { text = _("↻ Check all series for new chapters"), bold = true, callback = function() self:checkUpdates(nil) end },
    }
    local list = App.store:updates()
    for __, u in ipairs(list) do
        items[#items + 1] = {
            text = u.title .. " · " .. u.label,
            mandatory = os.date("%d %b", u.time),
            callback = function()
                local rec = App.store:getSeries(u.key)
                local ch = rec and App.store:findChapter(rec, u.cid)
                if ch then App:openChapter(rec, ch, function() self:onClose() end) end
            end,
            hold_callback = function() self:openSeriesKey(u.key) end,
        }
    end
    if #list > 0 then
        items[#items + 1] = { text = _("Clear this list"), callback = function() App.store:clearUpdates(); self:refresh() end }
    end
    return _("Updates"), items, _("tap to read · long-press for the series")
end

function Browser:historyScreen()
    local items = {}
    for __, h in ipairs(App.store:history()) do
        items[#items + 1] = {
            text = h.title,
            mandatory = h.label,
            callback = function()
                local rec = App.store:getSeries(h.key)
                if not rec then return end
                -- continue where you left off: next unread, else the last one read
                local ch = App.store:nextUnread(rec) or App.store:findChapter(rec, h.cid)
                if ch then App:openChapter(rec, ch, function() self:onClose() end) end
            end,
            hold_callback = function() self:openSeriesKey(h.key) end,
        }
    end
    if #items == 0 then items[1] = { text = _("Nothing read yet.") } end
    return _("History"), items, _("tap to continue · long-press for the series")
end

---------------------------------------------------------------------------
-- browse
---------------------------------------------------------------------------
function Browser:sourcesScreen(kind)
    local items = {}
    for ___, k in ipairs{ "manga", "novel" } do
        if not kind or kind == k then
            for __, src in ipairs(App.sources.ofKind(k)) do
                items[#items + 1] = {
                    text = src.name,
                    mandatory = k == "manga" and _("manga") or _("novels"),
                    callback = function() self:push(function() return self:sourceScreen(src) end) end,
                }
            end
        end
    end
    if #App.sources.errors > 0 then
        items[#items + 1] = { text = T(_("%1 sources failed to load"), #App.sources.errors),
            callback = function()
                UIManager:show(TextViewer:new{ title = _("Source errors"), text = table.concat(App.sources.errors, "\n\n") })
            end }
    end
    return _("Browse"), items, _("add more in koreader/settings/inkshelf/sources")
end

function Browser:sourceScreen(src)
    local items = {}
    if src.supports and src.supports.search ~= false and src.search then
        items[#items + 1] = { text = _("Search…"), bold = true, callback = function() self:askSearch(src) end }
    end
    if src.popular then
        items[#items + 1] = { text = _("Popular"), callback = function()
            self:openListing(src, _("Popular"), function(page, ctx) return src:popular(page, ctx) end)
        end }
    end
    if src.latest and (not src.supports or src.supports.latest ~= false) then
        items[#items + 1] = { text = _("Latest updates"), callback = function()
            self:openListing(src, _("Latest"), function(page, ctx) return src:latest(page, ctx) end)
        end }
    end
    return src.name, items, src.site
end

function Browser:askSearch(src)
    local dlg
    dlg = InputDialog:new{
        title = T(_("Search %1"), src.name),
        input = self.last_query or "",
        input_hint = _("title, or a link to the series"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = Util.trim(dlg:getInputText())
                UIManager:close(dlg)
                if q == "" then return end
                self.last_query = q
                self:openListing(src, T(_("“%1”"), q), function(page, ctx) return src:search(q, page, ctx) end)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

--- Paged listing of series from a source, with "Load more".
function Browser:openListing(src, title, fetch)
    local state = { items = {}, page = 0, has_next = true }
    local ctx = App:context(src)
    local function load_more(first)
        App:runOnline(function()
            App:progress(_("Loading…"))
            local res, err = fetch(state.page + 1, ctx)
            Trapper:clear()
            if not res then
                App:error(T(_("Could not load %1:\n%2"), src.name, tostring(err)))
                return
            end
            state.page = state.page + 1
            state.has_next = res.has_next
            for __, s in ipairs(res.items) do state.items[#state.items + 1] = s end
            if first then
                self:push(function() return self:listingScreen(src, title, state, load_more) end)
            else
                self:refresh()
            end
        end)
    end
    load_more(true)
end

function Browser:listingScreen(src, title, state, load_more)
    local items = {}
    for __, stub in ipairs(state.items) do
        local key = Store.key(src.id, stub.id)
        local in_lib = App.store:inLibrary(key)
        items[#items + 1] = {
            text = (in_lib and "★ " or "") .. (stub.title or "?"),
            mandatory = stub.author and Util.safeName(stub.author, 28) or "",
            callback = function()
                local rec = App.store:series(src, stub)
                self:openSeries(rec)
            end,
            hold_callback = function()
                local rec = App.store:series(src, stub)
                if App.store:inLibrary(rec.key) then return self:showAbout(rec) end
                -- quick add: fetch chapters so the library shows counts
                App:runOnline(function()
                    App:progress(T(_("Adding %1…"), rec.title))
                    local ok, err = App:refreshSeries(rec, true)
                    Trapper:clear()
                    if ok then
                        App.store:addToLibrary(rec)
                        UIManager:show(InfoMessage:new{ text = T(_("Added %1 to your library."), rec.title), timeout = 2 })
                        self:refresh()
                    else
                        App:error(tostring(err))
                    end
                end)
            end,
        }
    end
    if state.has_next then
        items[#items + 1] = { text = _("Load more…"), bold = true, callback = function() load_more(false) end }
    end
    if #state.items == 0 then items[#items + 1] = { text = _("No results.") } end
    return title, items, T(_("%1 · long-press to add to library"), src.name)
end

---------------------------------------------------------------------------
-- settings
---------------------------------------------------------------------------
function Browser:settingsScreen()
    local store = App.store
    local function toggle(key, default, text, help)
        local v = store:getSetting(key, default)
        return {
            text = text,
            mandatory = v and _("on") or _("off"),
            callback = function() store:setSetting(key, not v); self:refresh() end,
            hold_callback = help and function() UIManager:show(InfoMessage:new{ text = help }) end,
        }
    end
    local root_disp = App:downloadRoot()
    if #root_disp > 34 then root_disp = "…" .. root_disp:sub(-33) end
    local ui_style = store:getSetting("ui_style", "cozy")
    local items = {
        { text = _("Download folder"), mandatory = root_disp,
          callback = function() self:chooseFolder() end },
        { text = _("Shelf typography & style"),
          mandatory = ui_style == "editorial" and _("Editorial") or _("Bookshelf Cozy"),
          callback = function()
              store:setSetting("ui_style", ui_style == "cozy" and "editorial" or "cozy")
              self:refresh()
          end },
        toggle("wavy_bars", true, _("Wavy reading progress bars"),
            _("Draws a playful wavy line for reading progress on Home, Series and Insights.")),
        toggle("newest_first", true, _("Show newest chapters first")),
        toggle("auto_next", true, _("Open next chapter at end of chapter"),
            _("When you finish a chapter, InkShelf opens the next one (downloading it if needed). Not used if KOReader's own end-of-document action is 'Open next file'.")),
        toggle("prefetch_novel", true, _("Novels: download next chapter ahead")),
        toggle("prefetch_manga", false, _("Manga: download next chapter ahead")),
        toggle("split_long_strips", true, _("Manga: split long-strip pages"),
            _("Cuts manhwa/webtoon pages that are many screens tall into screen-sized slices while downloading, so they are readable on a 6-inch screen.")),
        toggle("downscale_pages", false, _("Manga: shrink pages to screen (grayscale)"),
            _("Re-saves every page at your screen width in grayscale. Smaller files and faster page turns, but each download takes longer.")),
        toggle("auto_download_new", false, _("Download new chapters when checking for updates")),
        toggle("delete_after_read", false, _("Delete chapters after reading them")),
        { text = _("Monthly reading goal"), mandatory = T(_("%1 chapters"), store:getSetting("monthly_goal", 60)),
          callback = function()
              local goals = { 20, 30, 60, 100, 150, 200, 300 }
              local cur, i = store:getSetting("monthly_goal", 60), 1
              for k, g in ipairs(goals) do if g == cur then i = k end end
              store:setSetting("monthly_goal", goals[i % #goals + 1]); self:refresh()
          end },
        toggle("classic_ui", false, _("Use the classic list layout"),
            _("Shows InkShelf as plain text lists instead of covers. Uses a little less memory. Takes effect the next time you open InkShelf.")),
    }
    for __, src in ipairs(App.sources.list) do
        if src.settings and #src.settings > 0 then
            items[#items + 1] = {
                text = T(_("%1 options"), src.name), mandatory = "›",
                callback = function() self:push(function() return self:sourceSettingsScreen(src) end) end,
            }
        end
    end
    return _("Settings"), items, _("long-press an option for help")
end

function Browser:sourceSettingsScreen(src)
    local store = App.store
    local items = {}
    for __, opt in ipairs(src.settings) do
        local key = "src." .. src.id .. "." .. opt.key
        local v = store:getSetting(key)
        if v == nil then v = opt.default end
        items[#items + 1] = {
            text = opt.title,
            mandatory = type(v) == "boolean" and (v and _("on") or _("off")) or tostring(v),
            callback = function()
                if opt.options then
                    local idx = 1
                    for i, o in ipairs(opt.options) do if o == v then idx = i end end
                    store:setSetting(key, opt.options[idx % #opt.options + 1])
                else
                    store:setSetting(key, not v)
                end
                self:refresh()
            end,
            hold_callback = opt.help and function() UIManager:show(InfoMessage:new{ text = opt.help }) end,
        }
    end
    return src.name, items, _("tap to change")
end

function Browser:chooseFolder()
    local PathChooser = require("ui/widget/pathchooser")
    local start = App:downloadRoot()
    if not Util.isDir(start) then start = Util.dirname(start) end
    UIManager:show(PathChooser:new{
        select_directory = true,
        select_file = false,
        path = start,
        onConfirm = function(path)
            App:setDownloadRoot(path)
            self:refresh()
        end,
    })
end

return Browser

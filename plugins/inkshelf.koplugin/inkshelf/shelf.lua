--[[--
InkShelf's cover library: Home, Library, Updates, History and Browse tabs,
series pages and source listings, drawn as one full-screen widget.

Built for 6-inch e-ink (600x800) first: everything is flat shapes, text and
small cached cover thumbnails, so a screen is one paint with no animation.
Settings and source options still use the classic list screens, opened on
top of this one.

Views live on a small stack: a tab is the bottom of the stack, a series or
a listing is pushed on top and the back arrow pops it.
]]

local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")
local T = require("ffi/util").template

local App = require("inkshelf/app")
local Browser = require("inkshelf/browser")
local Kit = require("inkshelf/ui/kit")
local Store = require("inkshelf/store")
local Theme = require("inkshelf/ui/theme")
local Util = require("inkshelf/util")

local Screen = Device.screen
local S = Theme.s

local Shelf = InputContainer:extend{
    name = "inkshelf_shelf",
    covers_fullscreen = true,
}

-- Borrowed from the classic browser: dialogs and flows that don't depend on
-- how a screen is drawn, only on refresh/openSeries/openListing/onClose.
for __, m in ipairs{ "seriesActions", "chapterActions", "exportVolume", "askSearch", "showAbout",
                     "sourceName", "checkUpdates", "openDownloadsFolder" } do
    Shelf[m] = Browser[m]
end

local TABS = {
    { id = "home", label = _("Home"), icon = "home" },
    { id = "library", label = _("Library"), icon = "library" },
    { id = "updates", label = _("Updates"), icon = "updates" },
    { id = "history", label = _("History"), icon = "history" },
    { id = "browse", label = _("Browse"), icon = "browse" },
}

---------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------
local function day_start(t)
    local d = os.date("*t", t)
    d.hour, d.min, d.sec = 0, 0, 0
    return os.time(d)
end

local function day_label(t)
    local today = day_start(os.time())
    local d = day_start(t)
    if d >= today then return _("Today") end
    if d >= today - 86400 then return _("Yesterday") end
    if d >= today - 6 * 86400 then return os.date("%A", t) end
    return os.date("%A, %d %B", t):gsub(" 0", " ")
end

local function ago(t)
    local s = os.time() - (t or 0)
    if s < 60 then return _("just now") end
    if s < 3600 then return T(_("%1 min ago"), math.floor(s / 60)) end
    if s < 86400 then return T(_("%1 h ago"), math.floor(s / 3600)) end
    if s < 7 * 86400 then return T(_("%1 d ago"), math.floor(s / 86400)) end
    return (os.date("%d %b", t):gsub("^0", ""))
end

local function kind_label(kind) return kind == "manga" and _("Manga") or _("Novel") end

local function short_chapter(ch)
    if not ch then return "" end
    local parts = {}
    if ch.vol and ch.vol ~= "" then parts[#parts + 1] = "Vol." .. ch.vol end
    if ch.num then parts[#parts + 1] = "Ch." .. Util.fmtNum(ch.num) end
    if #parts == 0 then return Store.chapterLabel(ch) end
    return table.concat(parts, " ")
end

local function read_count(rec)
    local n = 0
    for __, ch in ipairs(rec.chapters) do if rec.read[ch.id] then n = n + 1 end end
    return n
end

local function count_keys(t)
    local n = 0
    for __ in pairs(t or {}) do n = n + 1 end
    return n
end

--- Splits entries (each with .h) into pages that fit `first_h` on the
-- first page and `rest_h` on the others.
local function paginate(entries, first_h, rest_h)
    local pages, cur, used = {}, {}, 0
    local cap = first_h
    for __, e in ipairs(entries) do
        if used + e.h > cap and #cur > 0 then
            -- don't leave a group header alone at the bottom of a page
            local carry
            if cur[#cur].header then carry = table.remove(cur) end
            pages[#pages + 1] = cur
            cur, used, cap = {}, 0, rest_h or first_h
            if carry then cur[1] = carry; used = carry.h end
        end
        cur[#cur + 1] = e
        used = used + e.h
    end
    if #cur > 0 or #pages == 0 then pages[#pages + 1] = cur end
    return pages
end

---------------------------------------------------------------------------
-- life cycle
---------------------------------------------------------------------------
function Shelf:init()
    self.W, self.H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.W, h = self.H }
    self.M = S(Theme.margin)
    self.CW = self.W - 2 * self.M
    Kit.icon_dir = App.plugin_dir .. "/icons"
    Theme.configure{
        font_dir = App.plugin_dir .. "/fonts",
        style = App.store:getSetting("ui_style", "cozy"),
    }
    Kit.use_wavy = App.store:getSetting("wavy_bars", true)
    self.hits = {}
    if Device:isTouchDevice() then
        self.ges_events = {
            Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
            Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
            Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        }
    end
    if Device:hasKeys() then
        self.key_events = {
            Back = { { Device.input.group.Back } },
            NextPage = { { Device.input.group.PgFwd } },
            PrevPage = { { Device.input.group.PgBack } },
        }
    end
    self.views = { { kind = self.start or "home", page = 1 } }
    self:build()
end

function Shelf:build()
    Theme.configure{
        font_dir = App.plugin_dir .. "/fonts",
        style = App.store:getSetting("ui_style", "cozy"),
    }
    Kit.use_wavy = App.store:getSetting("wavy_bars", true)
    if self[1] then self[1]:free() end
    self.hits = {}
    local v = self.views[#self.views]
    local ok, body = xpcall(function() return self["view_" .. v.kind](self, v) end, debug.traceback)
    if not ok then
        require("logger").err("InkShelf view failed:", body)
        body = Kit.center(self.W, self.H, Kit.para(_("This screen could not be drawn.\nSwitch “Use the classic list layout” on in Settings and send koreader/crash.log to the developer."),
            "sans", 15, self.CW, Theme.ink, nil, nil, "center"))
    end
    self[1] = FrameContainer:new{
        width = self.W, height = self.H, bordersize = 0, padding = 0, margin = 0,
        background = Theme.paper, body,
    }
end

--- Redraws the current view. `flash` for screen changes (clears ghosting).
function Shelf:refresh(flash)
    self:build()
    UIManager:setDirty(self, function() return flash and "flashui" or "ui", self.dimen, true end)
end

function Shelf:onShow()
    UIManager:setDirty(self, function() return "flashui", self.dimen, true end)
    return true
end

function Shelf:onClose()
    self._closed = true
    UIManager:close(self)
    App.store:flushCache()
    return true
end

function Shelf:onCloseWidget()
    if self[1] then self[1]:free() end
end

function Shelf:current() return self.views[#self.views] end

function Shelf:push(view)
    view.page = view.page or 1
    self.views[#self.views + 1] = view
    self:refresh(true)
end

function Shelf:back()
    if #self.views > 1 then
        table.remove(self.views)
        self:refresh(true)
    elseif self:current().kind ~= "home" then
        self:switchTab("home")
    else
        self:onClose()
    end
end

function Shelf:switchTab(id)
    self.views = { { kind = id, page = 1 } }
    self:refresh(true)
end

function Shelf:turnPage(delta)
    local v = self:current()
    local pages = v.pages or 1
    local p = (v.page or 1) + delta
    if p > pages and v.on_past_end then return v.on_past_end() end
    if p < 1 or p > pages then return end
    v.page = p
    self:refresh(false)
    if v.kind == "listing" then self:fetchVisibleCoversAsync(v) end
end

---------------------------------------------------------------------------
-- input
---------------------------------------------------------------------------
function Shelf:hitAt(pos)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if h.dimen and pos:intersectWith(h.dimen) then return h end
    end
end

function Shelf:onTap(_, ges)
    local h = self:hitAt(ges.pos)
    if h and h.tap then h.tap() end
    return true
end

function Shelf:onHold(_, ges)
    local h = self:hitAt(ges.pos)
    if h and h.hold then h.hold() elseif h and h.tap then h.tap() end
    return true
end

function Shelf:onSwipe(_, ges)
    if ges.direction == "west" then self:turnPage(1)
    elseif ges.direction == "east" then
        if (self:current().page or 1) > 1 then self:turnPage(-1) else self:back() end
    end
    return true
end

function Shelf:onBack() self:back(); return true end
function Shelf:onNextPage() self:turnPage(1); return true end
function Shelf:onPrevPage() self:turnPage(-1); return true end

---------------------------------------------------------------------------
-- navigation targets used by borrowed dialogs
---------------------------------------------------------------------------
function Shelf:openSeriesKey(key)
    local rec = App.store:getSeries(key)
    if rec then self:openSeries(rec) end
end

function Shelf:openSeries(rec, force)
    if rec and #rec.chapters > 0 and not force then
        return self:push{ kind = "series", rec = rec }
    end
    App:runOnline(function()
        App:progress(T(_("Loading %1…"), rec.title or ""))
        local new, err = App:refreshSeries(rec, true)
        Trapper:clear()
        if not new then
            App:error(T(_("Could not load chapters:\n%1"), tostring(err)))
            return
        end
        if force then self:refresh() else self:push{ kind = "series", rec = rec } end
    end)
end

function Shelf:readChapter(rec, ch)
    App:openChapter(rec, ch, function() self:onClose() end)
end

function Shelf:gridPerPage()
    local cols = self.W > self.H and 5 or 3
    return cols * 2, cols
end

function Shelf:fetchVisibleCoversAsync(view)
    if not view or not view.state or not App.store:getSetting("show_covers", true) then return end
    if view._covers_loading or self._closed then return end
    local Covers = require("inkshelf/covers")
    local per_page = self:gridPerPage()
    local page = view.page or 1
    local first = (page - 1) * per_page + 1
    local last = math.min(#view.state.items, first + per_page - 1)
    local todo = {}
    for i = first, last do
        local stub = view.state.items[i]
        if stub and stub.key and stub.cover_url and not Covers.file(stub.key) then
            todo[#todo + 1] = { key = stub.key, url = stub.cover_url }
        end
    end
    if #todo == 0 then return end
    view._covers_loading = true
    UIManager:scheduleIn(0.05, function()
        view._covers_loading = nil
        if self._closed or self:current() ~= view then return end
        local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
        if ok_nm and NetworkMgr and NetworkMgr.isConnected and not NetworkMgr:isConnected() then return end
        local got = 0
        for __, e in ipairs(todo) do
            if self._closed or self:current() ~= view then break end
            if Covers.fetch(e.key, e.url) then got = got + 1 end
        end
        if got > 0 and not self._closed and self:current() == view then
            self:refresh(false)
        end
    end)
end

function Shelf:askGlobalSearch()
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    local function run()
        local q = dlg:getInputText()
        UIManager:close(dlg)
        if not q or not q:match("%S") then return end
        self.last_query = q
        local sources = {}
        for __, src in ipairs(App.sources.ofKind("novel")) do
            if src.search and (not src.supports or src.supports.search ~= false) then
                sources[#sources + 1] = src
            end
        end
        if #sources == 0 then
            return App:error(_("No active novel sources enabled. Open Browse → Select sources to enable one."))
        end
        App:runOnline(function()
            local merged = {}
            for i, src in ipairs(sources) do
                if not App:progress(T(_("Searching %1 (%2/%3)…\n\nTap to stop."), src.name, i, #sources)) then break end
                local ctx = App:context(src)
                local res = src:search(q, 1, ctx)
                if res and res.items then
                    for j = 1, math.min(#res.items, 12) do
                        local stub = Util.shallowCopy(res.items[j])
                        stub.key = Store.key(src.id, stub.id)
                        stub._src = src
                        merged[#merged + 1] = stub
                    end
                end
            end
            Trapper:clear()
            local view = {
                kind = "listing", is_global = true,
                src = { id = "_global", name = _("Active Novel Sources") },
                title = T(_("“%1”"), q),
                state = { items = merged, page = 1, has_next = false },
            }
            self:push(view)
            self:fetchVisibleCoversAsync(view)
        end)
    end
    dlg = InputDialog:new{
        title = _("Search active novel sources"),
        input = self.last_query or "",
        input_hint = _("Novel title or keyword…"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Search"), is_enter_default = true, callback = run },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function Shelf:downloadBatch(rec, mode)
    local list = App:collectBatchChapters(rec, mode)
    if #list == 0 then
        UIManager:show(InfoMessage:new{ text = _("Everything in this range is already downloaded."), timeout = 2 })
        return
    end
    App:runOnline(function()
        local n = App:downloadChapters(rec, list)
        Trapper:clear()
        UIManager:show(InfoMessage:new{ text = T(_("Downloaded %1 chapters."), n), timeout = 2 })
        self:refresh()
    end)
end

function Shelf:openListing(src, title, fetch)
    local state = { items = {}, page = 0, has_next = true }
    local ctx = App:context(src)
    local view
    local function load_more(first)
        App:runOnline(function()
            App:progress(_("Loading…"))
            local res, err = fetch(state.page + 1, ctx)
            if not res then
                Trapper:clear()
                App:error(T(_("Could not load %1:\n%2"), src.name, tostring(err)))
                return
            end
            state.page = state.page + 1
            state.has_next = res.has_next
            local fresh = {}
            for __, stub in ipairs(res.items) do
                stub.key = Store.key(src.id, stub.id)
                state.items[#state.items + 1] = stub
                fresh[#fresh + 1] = stub
            end
            Trapper:clear()
            local per_page = self:gridPerPage()
            if first then
                view = { kind = "listing", src = src, title = title, state = state, load_more = load_more }
                self:push(view)
            else
                -- jump to the first page of the new results
                view.page = math.floor((#state.items - #fresh) / per_page) + 1
                self:refresh(true)
            end
            self:fetchVisibleCoversAsync(view)
        end)
    end
    load_more(true)
end

function Shelf:openSettings()
    UIManager:show(Browser:new{
        root = function(b) return b:settingsScreen() end,
        on_close = function() self:refresh(true) end,
    })
end

---------------------------------------------------------------------------
-- shared pieces
---------------------------------------------------------------------------

--- Fills the screen: content at the top, optional footer (pager) and the
-- tab bar pinned to the bottom.
function Shelf:frame(content, footer, with_tabs)
    local tabs
    if with_tabs then
        local list = {}
        for i, t in ipairs(TABS) do
            list[i] = { id = t.id, label = t.label, icon = t.icon, tap = function() self:switchTab(t.id) end }
        end
        local active = self.views[1].kind
        tabs = Kit.tabbar(self.hits, self.W, list, active)
    end
    local used = content:getSize().h + (footer and footer:getSize().h or 0) + (tabs and tabs:getSize().h or 0)
    local col = VerticalGroup:new{ align = "left", content, VerticalSpan:new{ width = math.max(0, self.H - used) } }
    if footer then col[#col + 1] = footer end
    if tabs then col[#col + 1] = tabs end
    return col
end

function Shelf:padded(child)
    return FrameContainer:new{ bordersize = 0, padding = 0, padding_left = self.M, padding_right = self.M,
        margin = 0, child }
end

--- Big serif page title with icon buttons on the right.
function Shelf:header(title, buttons)
    local right = HorizontalGroup:new{ align = "center" }
    for __, b in ipairs(buttons or {}) do
        right[#right + 1] = Kit.iconButton(self.hits, b[1], b[2], 24, 44)
    end
    return Kit.spread(self.CW + S(10), Kit.text(title, "display", 30, Theme.ink), right)
end

--- Top bar for pushed views: back arrow, optional centered title, icons.
function Shelf:topbar(title, buttons)
    local right = HorizontalGroup:new{ align = "center" }
    for __, b in ipairs(buttons or {}) do
        right[#right + 1] = Kit.iconButton(self.hits, b[1], b[2], 24, 44)
    end
    local back = Kit.iconButton(self.hits, "back", function() self:back() end, 24, 44)
    local mid_w = self.W - 2 * S(12) - back:getSize().w - right:getSize().w
    local mid = Kit.left(mid_w, S(44), title and Kit.text(title, "sans_bold", 16, Theme.ink, mid_w - S(8)) or Kit.hspace(0))
    return FrameContainer:new{ bordersize = 0, padding = 0, padding_left = S(12), padding_right = S(12),
        padding_top = S(8), margin = 0,
        HorizontalGroup:new{ align = "center", back, mid, right } }
end

function Shelf:pager(v, pages, more_label)
    v.pages = pages
    return Kit.pager(self.hits, self.W, v.page or 1, pages,
        function() self:turnPage(-1) end, function() self:turnPage(1) end, more_label)
end

--- A responsive cover grid page (3 cols portrait / 5 cols landscape x 2 rows).
function Shelf:grid(items, page, per_page)
    local def_pp, cols = self:gridPerPage()
    per_page = per_page or def_pp
    local gap = S(14)
    local cw = math.floor((self.CW - (cols - 1) * gap) / cols)
    local ch = math.floor(cw * Theme.cover_ratio)
    local rows = VerticalGroup:new{ align = "left" }
    local first = (page - 1) * per_page + 1
    local row
    for i = first, math.min(#items, first + per_page - 1) do
        local it = items[i]
        local n = i - first
        if n % cols == 0 then
            if row then rows[#rows + 1] = row; rows[#rows + 1] = Kit.vspace(14) end
            row = HorizontalGroup:new{ align = "top" }
        else
            row[#row + 1] = Kit.hspace_px(gap)
        end
        local cell = VerticalGroup:new{ align = "left",
            Kit.cover{ key = it.key, title = it.title, author = it.author, w = cw, h = ch,
                badge = it.badge, corner = it.corner, bottom_bar = it.bottom_bar, shadow = true, radius = 10 },
            Kit.vspace(6),
            Kit.para(it.title or "?", "sans_bold", 13, cw, Theme.ink, 2),
            Kit.vspace(2),
            Kit.text(it.meta or "", "sans", 11, Theme.muted, cw),
        }
        row[#row + 1] = Kit.hit(self.hits, cell, it.tap, it.hold)
    end
    if row then rows[#rows + 1] = row end
    return rows
end

---------------------------------------------------------------------------
-- HOME
---------------------------------------------------------------------------
function Shelf:pickHero()
    local store = App.store
    for __, h in ipairs(store:history()) do
        local rec = store:inLibrary(h.key) and store:getSeries(h.key)
        if rec and store:nextUnread(rec) then return rec end
    end
    for __, e in ipairs(store:library()) do
        if (e.unread or 0) > 0 then return store:getSeries(e.key) end
    end
    local h = store:history()[1]
    return h and store:getSeries(h.key)
end

local function percent(done, total)
    if not total or total == 0 then return 0 end
    return math.floor(done * 100 / total + 0.5)
end

--- "65%", "Not started" or "✓ Read" for a library entry.
local function progress_label(read, total)
    if not total or total == 0 then return "" end
    if read >= total then return _("✓ Read") end
    if read == 0 then return _("Not started") end
    return percent(read, total) .. "%"
end

--- Row title with a chevron, like "Continue reading ›".
function Shelf:rowTitle(label, tap)
    local t = HorizontalGroup:new{ align = "center",
        Kit.text(label, "sans_bold", 16, Theme.ink), Kit.hspace(6), Kit.icon("forward", 16) }
    return tap and Kit.hit(self.hits, t, tap) or t
end

local function time_greeting()
    local h = os.date("*t").hour
    if h < 12 then return _("Good morning") end
    if h < 18 then return _("Good afternoon") end
    return _("Good evening")
end

function Shelf:heroCard(rec)
    local store = App.store
    local pad = S(14)
    local cw, ch = S(102), S(144)
    local btn = S(46)
    local tw = self.CW - S(3) - 2 * pad - cw - S(14) - 2
    local nxt = store:nextUnread(rec)
    local total, done = #rec.chapters, read_count(rec)
    local pct = percent(done, total)
    local ratio = total > 0 and done / total or 0
    local author_role = Theme.style == "cozy" and "script" or "serif_italic"
    local col = VerticalGroup:new{ align = "left",
        Kit.caps(kind_label(rec.kind) .. " · " .. self:sourceName(rec), 10, Theme.muted, tw),
        Kit.vspace(2),
        Kit.para(rec.title or "?", "display", 19, tw, Theme.ink, 2, Theme.tint),
    }
    if rec.author and rec.author ~= "" then
        col[#col + 1] = Kit.text(rec.author, author_role, author_role == "script" and 16 or 13, Theme.ink2, tw)
    end
    col[#col + 1] = Kit.vspace(6)
    col[#col + 1] = Kit.text(nxt and T(_("Up next: %1"), short_chapter(nxt)) or _("All caught up"),
        "sans", 13, Theme.ink2, tw)
    local left = total - done
    col[#col + 1] = Kit.text(T(_("%1% · %2 left"), pct, left), "sans_bold", 13, Theme.ink, tw)
    col[#col + 1] = Kit.vspace(8)
    col[#col + 1] = HorizontalGroup:new{ align = "center",
        Kit.bar(tw - btn - S(12), 6, ratio, Theme.paper),
        Kit.hspace(12),
        Kit.hit(self.hits, Kit.circleButton("play.white", 46),
            function() if nxt then self:readChapter(rec, nxt) else self:openSeries(rec) end end),
    }
    local body = HorizontalGroup:new{ align = "center",
        Kit.hit(self.hits, Kit.cover{ key = rec.key, title = rec.title, author = rec.author, w = cw, h = ch,
            bg = Theme.tint, shadow = true, radius = 8 }, function() self:openSeries(rec) end),
        Kit.hspace(14),
        Kit.hit(self.hits, col, function() self:openSeries(rec) end),
    }
    return Kit.card(self.CW, body, { pad = 14, bg = Theme.tint, border = true, border_color = Theme.line, radius = 16, shadow = true })
end

function Shelf:emptyCard()
    local pad = S(18)
    local tw = self.CW - S(3) - 2 * pad - 2
    return Kit.card(self.CW,
        VerticalGroup:new{ align = "left",
            Kit.text(_("Your shelf is waiting"), "display", 22, Theme.ink, tw),
            Kit.vspace(6),
            Kit.para(_("Find light novels or web novels in your selected sources and add them here. Ready offline whenever you pick up your Kindle."),
                "serif", 14, tw, Theme.ink2, 3, Theme.tint),
            Kit.vspace(14),
            HorizontalGroup:new{ align = "center",
                Kit.hit(self.hits, Kit.pill(_("Browse sources"), { style = "primary", h = 40, size = 14 }),
                    function() self:switchTab("browse") end),
                Kit.hspace(10),
                Kit.hit(self.hits, Kit.pill(_("Global search"), { style = "outline", h = 40, size = 14 }),
                    function() self:askGlobalSearch() end),
            },
        }, { pad = 18, bg = Theme.tint, border = true, radius = 16, shadow = true })
end

--- Reading log numbers for the insight tiles and page.
function Shelf:insights()
    local st = App.store:stats()
    local now = os.time()
    local today = day_start(now)
    local function count(t) return st.days[os.date("%Y-%m-%d", t)] or 0 end
    -- streak: consecutive days with reading, ending today (or yesterday)
    local streak, t = 0, today + 12 * 3600
    if count(t) == 0 then t = t - 86400 end
    while count(t) > 0 do streak = streak + 1; t = t - 86400 end
    local week = 0
    for i = 0, 6 do week = week + count(today + 12 * 3600 - i * 86400) end
    local month_key = os.date("%Y-%m", now)
    local month, series = 0, 0
    for day, n in pairs(st.days) do if day:sub(1, 7) == month_key then month = month + n end end
    for __ in pairs(st.months[month_key] or {}) do series = series + 1 end
    local best, run = 0, 0
    local days = {}
    for day in pairs(st.days) do days[#days + 1] = day end
    table.sort(days)
    local prev
    for __, day in ipairs(days) do
        local y, m, d = day:match("(%d+)-(%d+)-(%d+)")
        local tt = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }
        if prev and math.abs(tt - prev - 86400) < 4000 then run = run + 1 else run = 1 end
        if run > best then best = run end
        prev = tt
    end
    return { streak = streak, week = week, month = month, series = series, best = best, count = count,
             goal = App.store:getSetting("monthly_goal", 60) }
end

function Shelf:insightTiles()
    local ins = self:insights()
    local gap = S(12)
    local tw = math.floor((self.CW - 2 * gap) / 3)
    local open = function() self:push{ kind = "insights" } end
    return HorizontalGroup:new{ align = "top",
        Kit.hit(self.hits, Kit.tile(tw, "flame", ins.streak, _("Day streak")), open),
        Kit.hspace_px(gap),
        Kit.hit(self.hits, Kit.tile(tw, "chart", ins.week, _("Chapters this week")), open),
        Kit.hspace_px(gap),
        Kit.hit(self.hits, Kit.tile(self.CW - 2 * tw - 2 * gap, "book", ins.series, _("Series this month")), open),
    }
end

function Shelf:view_home()
    local store = App.store
    local lib = store:library()

    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = Kit.vspace(10)
    -- top row: real Global Search bar across all enabled sources, then settings and close
    local icons = HorizontalGroup:new{ align = "center",
        Kit.hspace(4),
        Kit.iconButton(self.hits, "settings", function() self:openSettings() end, 22, 42),
        Kit.iconButton(self.hits, "close", function() self:onClose() end, 22, 42),
    }
    local bar_w = self.CW + S(10) - icons:getSize().w
    c[#c + 1] = HorizontalGroup:new{ align = "center",
        Kit.hit(self.hits, FrameContainer:new{
            bordersize = 1, color = Theme.line, radius = S(21), padding = 0, margin = 0, background = Theme.paper,
            Kit.left(bar_w - 2, S(42) - 2, HorizontalGroup:new{ align = "center",
                Kit.hspace(14), Kit.icon("search", 18), Kit.hspace(10),
                Kit.text(_("Search active novel sources…"), "sans", 14, Theme.muted, bar_w - S(58)),
            }) }, function() self:askGlobalSearch() end),
        icons,
    }
    c[#c + 1] = Kit.vspace(10)

    local total_unread, total_down = 0, 0
    for __, e in ipairs(lib) do
        total_unread = total_unread + (e.unread or 0)
        total_down = total_down + (e.downloaded or 0)
    end
    local sub_summary = #lib > 0
        and T(_("%1 series · %2 unread · %3 offline"), #lib, total_unread, total_down)
        or _("Add your favourite series from Browse")
    local greet_role = Theme.style == "cozy" and "script" or "serif_italic"
    c[#c + 1] = Kit.spread(self.CW,
        Kit.text(time_greeting(), greet_role, greet_role == "script" and 20 or 15, Theme.ink),
        Kit.caps(sub_summary, 10, Theme.muted))
    c[#c + 1] = Kit.vspace(10)

    local hero = self:pickHero()
    if hero then
        c[#c + 1] = self:rowTitle(_("Continue reading"), function() self:switchTab("history") end)
        c[#c + 1] = Kit.vspace(8)
        c[#c + 1] = self:heroCard(hero)
    else
        c[#c + 1] = self:emptyCard()
    end
    c[#c + 1] = Kit.vspace(12)

    -- Bookshelf-style 1-tap quick action bar
    local qgap = S(10)
    local qw = math.floor((self.CW - 3 * qgap) / 4)
    local qrow = HorizontalGroup:new{ align = "center",
        Kit.hit(self.hits, Kit.quickAction(qw, "library", _("Library")), function() self:switchTab("library") end),
        Kit.hspace_px(qgap),
        Kit.hit(self.hits, Kit.quickAction(qw, "refresh", _("Updates")), function() self:checkUpdates(nil) end),
        Kit.hspace_px(qgap),
        Kit.hit(self.hits, Kit.quickAction(qw, "browse", _("Sources")), function() self:switchTab("browse") end),
        Kit.hspace_px(qgap),
        Kit.hit(self.hits, Kit.quickAction(self.CW - 3 * qw - 3 * qgap, "folder", _("Files")),
            function() self:openDownloadsFolder() end),
    }
    c[#c + 1] = qrow
    c[#c + 1] = Kit.vspace(12)
    c[#c + 1] = self:insightTiles()
    c[#c + 1] = Kit.vspace(14)

    local strip = {}
    for __, e in ipairs(lib) do
        if #strip >= 4 then break end
        if not (hero and hero.key == e.key) then strip[#strip + 1] = e end
    end
    if #strip > 0 then
        c[#c + 1] = self:rowTitle(_("Your library"), function() self:switchTab("library") end)
        c[#c + 1] = Kit.vspace(8)
        local n, gap = 4, S(12)
        local cw = math.floor((self.CW - (n - 1) * gap) / n)
        local covh = math.floor(cw * Theme.cover_ratio)
        local row = HorizontalGroup:new{ align = "top" }
        for i, e in ipairs(strip) do
            if i > 1 then row[#row + 1] = Kit.hspace_px(gap) end
            local read = (e.total or 0) - (e.unread or 0)
            local ratio = (e.total and e.total > 0) and (read / e.total) or 0
            row[#row + 1] = Kit.hit(self.hits, VerticalGroup:new{ align = "left",
                Kit.cover{ key = e.key, title = e.title, author = e.author, w = cw, h = covh,
                    badge = (e.unread or 0) > 0 and tostring(e.unread) or nil,
                    bottom_bar = ratio, shadow = true },
                Kit.vspace(5),
                Kit.text(e.title or "", "sans_bold", 12, Theme.ink, cw),
                Kit.text(progress_label(read, e.total), "sans", 11, Theme.muted, cw),
            }, function() self:openSeriesKey(e.key) end)
        end
        c[#c + 1] = row
    end
    return self:frame(self:padded(c), nil, true)
end

---------------------------------------------------------------------------
-- READING INSIGHTS
---------------------------------------------------------------------------
function Shelf:view_insights(v)
    local ins = self:insights()
    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = self:topbar(_("Reading insights"))
    c[#c + 1] = Kit.vspace(8)
    local body = VerticalGroup:new{ align = "left" }
    body[#body + 1] = self:insightTiles()
    body[#body + 1] = Kit.vspace(22)

    -- this month's calendar heatmap, Monday first
    local now = os.time()
    local d = os.date("*t", now)
    local first = os.time{ year = d.year, month = d.month, day = 1, hour = 12 }
    local days_in = os.date("*t", os.time{ year = d.year, month = d.month + 1, day = 0, hour = 12 }).day
    local lead = (os.date("*t", first).wday + 5) % 7
    body[#body + 1] = Kit.spread(self.CW, Kit.text(os.date("%B %Y", now), "sans_bold", 16, Theme.ink),
        Kit.text(T(_("Best streak: %1 days"), ins.best), "sans", 12, Theme.muted))
    body[#body + 1] = Kit.vspace(12)
    local size, gap = 62, 10
    local cell_px, gap_px = S(size), S(gap)
    local head = HorizontalGroup:new{ align = "center" }
    for i, wd in ipairs{ _("Mo"), _("Tu"), _("We"), _("Th"), _("Fr"), _("Sa"), _("Su") } do
        if i > 1 then head[#head + 1] = Kit.hspace_px(gap_px) end
        head[#head + 1] = Kit.center(cell_px, S(18), Kit.text(wd, "sans", 11, Theme.muted))
    end
    body[#body + 1] = head
    body[#body + 1] = Kit.vspace(6)
    local day = 1 - lead
    while day <= days_in do
        local row = HorizontalGroup:new{ align = "center" }
        for col = 1, 7 do
            if col > 1 then row[#row + 1] = Kit.hspace_px(gap_px) end
            if day >= 1 and day <= days_in then
                local t = os.time{ year = d.year, month = d.month, day = day, hour = 12 }
                local n = day <= d.day and ins.count(t) or 0
                local level = n == 0 and 0 or (n == 1 and 1 or (n <= 3 and 2 or (n <= 6 and 3 or 4)))
                local cell = OverlapGroup:new{ dimen = Geom:new{ w = cell_px, h = cell_px },
                    Kit.cell(size, level, day == d.day),
                    Kit.center(cell_px, cell_px, Kit.text(tostring(day), "sans", 11,
                        level >= 3 and Theme.paper or (day > d.day and Theme.faint or Theme.ink2))),
                }
                row[#row + 1] = cell
            else
                row[#row + 1] = Kit.cell(size, 0, false, true)
            end
            day = day + 1
        end
        body[#body + 1] = row
        body[#body + 1] = Kit.vspace_px(gap_px)
    end
    body[#body + 1] = HorizontalGroup:new{ align = "center",
        Kit.text(_("Less"), "sans", 11, Theme.muted), Kit.hspace(6),
        Kit.cell(12, 0), Kit.hspace(4), Kit.cell(12, 1), Kit.hspace(4), Kit.cell(12, 2), Kit.hspace(4),
        Kit.cell(12, 3), Kit.hspace(4), Kit.cell(12, 4), Kit.hspace(6), Kit.text(_("More"), "sans", 11, Theme.muted) }
    body[#body + 1] = Kit.vspace(20)

    -- monthly goal
    local inner = self.CW - S(3) - 2 * S(16) - 2
    local goal_pct = percent(ins.month, math.max(1, ins.goal))
    body[#body + 1] = Kit.card(self.CW, VerticalGroup:new{ align = "left",
        Kit.spread(inner, Kit.text(_("Monthly Goal"), "sans_bold", 15, Theme.ink),
            Kit.text(T("%1 / %2 (%3%)", ins.month, ins.goal, goal_pct), "sans_bold", 15, Theme.ink)),
        Kit.vspace(2),
        Kit.text(T(_("Read %1 chapters this month"), ins.goal), "sans", 13, Theme.muted),
        Kit.vspace(10),
        Kit.bar(inner, 8, ins.month / math.max(1, ins.goal)),
    }, { pad = 16, radius = 14, shadow = true })
    body[#body + 1] = Kit.vspace(10)
    body[#body + 1] = Kit.text(_("Chapters count when you finish them in the reader. Change the goal in Settings."),
        "sans", 11, Theme.faint, self.CW)
    c[#c + 1] = self:padded(body)
    v.pages = 1
    return self:frame(c, nil, false)
end

---------------------------------------------------------------------------
-- LIBRARY
---------------------------------------------------------------------------
local SORTS = { "unread", "recent", "title", "added" }
local SORT_LABEL = { unread = _("Unread first"), recent = _("Recent"), title = _("Title"), added = _("Recently added") }

function Shelf:libraryEntries(filter)
    local all = App.store:library()
    local list = {}
    for __, e in ipairs(all) do
        local total = e.total or 0
        local unread = e.unread or 0
        local read = total - unread
        local keep = filter == nil or filter == "all"
            or (filter == "reading" and read > 0 and unread > 0)
            or (filter == "unread" and unread > 0)
            or (filter == "downloaded" and (e.downloaded or 0) > 0)
            or (filter == "completed" and total > 0 and unread == 0)
        if keep then list[#list + 1] = e end
    end
    local mode = App.store:getSetting("library_sort", "unread")
    if mode == "recent" then
        table.sort(list, function(a, b) return (a.last_read_at or 0) > (b.last_read_at or 0) end)
    elseif mode == "title" then
        table.sort(list, function(a, b) return (a.title or ""):lower() < (b.title or ""):lower() end)
    elseif mode == "added" then
        table.sort(list, function(a, b) return (a.added or 0) > (b.added or 0) end)
    end
    return list, mode
end

function Shelf:compactLibraryRow(e)
    local h = S(78)
    local tw = self.CW - S(48) - S(14) - S(76)
    local unread = e.unread or 0
    local total = e.total or 0
    local read = total - unread
    local down = e.downloaded or 0
    local sub = { self:sourceName(e) }
    if total > 0 then sub[#sub + 1] = progress_label(read, total) end
    if down > 0 then sub[#sub + 1] = T(_("%1 saved"), down) end
    local col = VerticalGroup:new{ align = "left",
        Kit.text(e.title or "?", "sans_bold", 15, Theme.ink, tw),
        Kit.vspace(3),
        Kit.text(table.concat(sub, " · "), "sans", 12, Theme.muted, tw),
        Kit.vspace(6),
        Kit.bar(math.min(tw, S(160)), 4, total > 0 and read / total or 0, Theme.line, false),
    }
    local right = unread > 0 and Kit.badge(tostring(unread), "dark")
        or (total > 0 and Kit.badge(_("✓"), "light") or Kit.hspace(0))
    local row = HorizontalGroup:new{ align = "center",
        Kit.center(S(48), h, Kit.cover{ key = e.key, title = e.title, author = e.author, w = S(48), h = S(68), radius = 6 }),
        Kit.hspace(14),
        Kit.left(tw, h, col),
        Kit.center(S(76), h, right),
    }
    return Kit.hit(self.hits, row, function() self:openSeriesKey(e.key) end,
        function() self:seriesActions(App.store:getSeries(e.key)) end)
end

function Shelf:view_library(v)
    local store = App.store
    v.lib_kind = v.lib_kind or store:getSetting("library_filter", "all")
    if v.lib_kind == "manga" or v.lib_kind == "novel" then v.lib_kind = "all" end
    local all = store:library()
    local n_all, n_reading, n_unread, n_down, n_done = #all, 0, 0, 0, 0
    for __, e in ipairs(all) do
        local total, unread = e.total or 0, e.unread or 0
        local read = total - unread
        if read > 0 and unread > 0 then n_reading = n_reading + 1 end
        if unread > 0 then n_unread = n_unread + 1 end
        if (e.downloaded or 0) > 0 then n_down = n_down + 1 end
        if total > 0 and unread == 0 then n_done = n_done + 1 end
    end
    local entries, mode = self:libraryEntries(v.lib_kind)
    local view_mode = store:getSetting("library_view", "grid")

    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = Kit.vspace(12)
    c[#c + 1] = self:header(_("Library"), {
        { "search", function() self:askGlobalSearch() end },
        { "refresh", function() self:checkUpdates(nil) end },
    })
    c[#c + 1] = Kit.vspace(8)
    local chips = HorizontalGroup:new{ align = "center" }
    for i, f in ipairs{
        { "all", _("All"), n_all },
        { "reading", _("Reading"), n_reading },
        { "unread", _("Unread"), n_unread },
        { "downloaded", _("Offline"), n_down },
        { "completed", _("Done"), n_done },
    } do
        if i > 1 then chips[#chips + 1] = Kit.hspace(6) end
        chips[#chips + 1] = Kit.hit(self.hits, Kit.filterChip(f[2], v.lib_kind == f[1], f[3]), function()
            v.lib_kind, v.page = f[1], 1
            store:setSetting("library_filter", f[1])
            self:refresh()
        end)
    end
    c[#c + 1] = chips
    c[#c + 1] = Kit.vspace(10)
    c[#c + 1] = Kit.spread(self.CW,
        Kit.hit(self.hits, HorizontalGroup:new{ align = "center",
            Kit.text(T(_("Sort: %1"), SORT_LABEL[mode] or mode), "sans", 14, Theme.ink2), Kit.hspace(6),
            Kit.icon("sort", 16) }, function()
                local i = 1
                for k, s in ipairs(SORTS) do if s == mode then i = k end end
                store:setSetting("library_sort", SORTS[i % #SORTS + 1])
                v.page = 1
                self:refresh()
            end),
        Kit.hit(self.hits, Kit.chip(view_mode == "list" and _("List view") or _("Grid view"), Theme.tint), function()
            store:setSetting("library_view", view_mode == "list" and "grid" or "list")
            v.page = 1
            self:refresh()
        end))
    c[#c + 1] = Kit.vspace(12)

    local footer
    if #entries == 0 then
        c[#c + 1] = Kit.vspace(60)
        c[#c + 1] = Kit.center(self.CW, S(30), Kit.text(_("Nothing here yet"), "display", 22, Theme.ink))
        c[#c + 1] = Kit.vspace(6)
        c[#c + 1] = Kit.para(_("Add a series from a source and it will show up here with its cover."),
            "serif", 15, self.CW, Theme.ink2, 3, nil, "center")
        c[#c + 1] = Kit.vspace(18)
        c[#c + 1] = Kit.center(self.CW, S(42), Kit.hit(self.hits,
            Kit.pill(_("Browse sources"), { style = "primary", h = 42, size = 14 }), function() self:switchTab("browse") end))
        v.pages = 1
    elseif view_mode == "list" then
        local row_h = S(78) + 1
        local avail = self.H - c:getSize().h - S(30) - S(67)
        c:resetLayout()
        local per_page = math.max(1, math.floor(avail / row_h))
        local pages = math.max(1, math.ceil(#entries / per_page))
        v.page = math.min(v.page or 1, pages)
        local from = (v.page - 1) * per_page + 1
        local to = math.min(#entries, from + per_page - 1)
        local list = VerticalGroup:new{ align = "left" }
        list[#list + 1] = Kit.rule(self.CW, Theme.line)
        for i = from, to do
            list[#list + 1] = self:compactLibraryRow(entries[i])
            list[#list + 1] = Kit.rule(self.CW, Theme.line)
        end
        c[#c + 1] = list
        footer = self:pager(v, pages)
    else
        local recent = os.time() - 3 * 86400
        local items = {}
        for i, e in ipairs(entries) do
            local unread = e.unread or 0
            local total = e.total or 0
            local read = total - unread
            items[i] = {
                key = e.key, title = e.title, author = e.author,
                meta = progress_label(read, e.total),
                badge = unread > 0 and tostring(unread) or nil,
                corner = ((e.updated_at or 0) >= recent and unread > 0) and _("NEW") or nil,
                bottom_bar = total > 0 and (read / total) or 0,
                tap = function() self:openSeriesKey(e.key) end,
                hold = function() self:seriesActions(store:getSeries(e.key)) end,
            }
        end
        local per_page = self:gridPerPage()
        local pages = math.max(1, math.ceil(#items / per_page))
        v.page = math.min(v.page or 1, pages)
        c[#c + 1] = self:grid(items, v.page, per_page)
        footer = self:pager(v, pages)
    end
    return self:frame(self:padded(c), footer, true)
end

---------------------------------------------------------------------------
-- SERIES
---------------------------------------------------------------------------
function Shelf:chapterRow(rec, ch, dup)
    local read = rec.read[ch.id] ~= nil
    local down = rec.downloaded[ch.id] ~= nil
    local h = S(56)
    local tw = self.CW - S(22) - S(34)
    local head
    if ch.num then
        head = (ch.vol and ch.vol ~= "" and ("Vol." .. ch.vol .. " ") or "") .. "Ch. " .. Util.fmtNum(ch.num)
    end
    local title = ch.title and Util.trim(ch.title) or ""
    if head and title:lower():gsub("%s", "") == ("chapter" .. Util.fmtNum(ch.num or -1)) then title = "" end
    local main = head and (title ~= "" and (head .. " · " .. title) or head) or (title ~= "" and title or _("Chapter"))
    local sub = {}
    if ch.date and ch.date ~= "" then
        local y, m, d = tostring(ch.date):match("^(%d+)%-(%d+)%-(%d+)")
        if y then
            sub[#sub + 1] = (os.date("%d %b %Y", os.time{ year = y, month = m, day = d, hour = 12 }):gsub("^0", ""))
        else
            sub[#sub + 1] = tostring(ch.date)
        end
    end
    if dup and ch.group then sub[#sub + 1] = ch.group end
    if down then sub[#sub + 1] = _("downloaded") end
    if read then sub[#sub + 1] = _("read") end
    local col = VerticalGroup:new{ align = "left",
        Kit.text(main, read and "sans" or "sans_bold", 15, read and Theme.muted or Theme.ink, tw),
        Kit.vspace(2),
        Kit.text(table.concat(sub, " · "), "sans", 11, read and Theme.faint or Theme.muted, tw),
    }
    local row = HorizontalGroup:new{ align = "center",
        Kit.center(S(22), h, read and Kit.hspace(8) or Kit.dot(8)),
        Kit.left(tw, h, col),
        Kit.center(S(34), h, down and Kit.icon("download", 18) or Kit.hspace(1)),
    }
    return Kit.hit(self.hits, row, function() self:readChapter(rec, ch) end,
        function() self:chapterActions(rec, ch) end)
end

function Shelf:view_series(v)
    local store = App.store
    local rec = v.rec
    local in_lib = store:inLibrary(rec.key)
    local nxt = store:nextUnread(rec)
    local total, done = #rec.chapters, read_count(rec)

    local order = {}
    for i = 1, #rec.chapters do order[i] = rec.chapters[i] end
    local newest = store:getSetting("newest_first", true)
    if newest then
        for i = 1, math.floor(#order / 2) do order[i], order[#order - i + 1] = order[#order - i + 1], order[i] end
    end
    local seen, dup = {}, {}
    for __, ch in ipairs(order) do
        if ch.num then
            if seen[ch.num] then dup[ch.num] = true end
            seen[ch.num] = true
        end
    end

    local top_buttons = {
        { in_lib and "star.filled" or "star", function()
            if in_lib then
                store:removeFromLibrary(rec.key)
                UIManager:show(InfoMessage:new{ text = _("Removed from your library."), timeout = 2 })
            else
                store:addToLibrary(rec)
                UIManager:show(InfoMessage:new{ text = _("Added to your library."), timeout = 2 })
            end
            self:refresh()
        end },
        { "more", function() self:seriesActions(rec) end },
    }
    local row_h = S(56) + 1
    local pager_h = S(30) + S(8)
    local c = VerticalGroup:new{ align = "left" }
    local page = v.page or 1

    if page == 1 then
        c[#c + 1] = self:topbar(nil, top_buttons)
        local cw, chh = S(150), math.floor(S(150) * Theme.cover_ratio)
        local tw = self.CW - cw - S(18)
        local status = rec.status and rec.status ~= "" and (" · " .. rec.status) or ""
        local info = VerticalGroup:new{ align = "left",
            Kit.caps(kind_label(rec.kind) .. " · " .. self:sourceName(rec) .. status, 10, Theme.muted, tw),
            Kit.vspace(6),
            Kit.para(rec.title or "?", "display", 22, tw, Theme.ink, 3),
        }
        if rec.author and rec.author ~= "" then
            local author_role = Theme.style == "cozy" and "script" or "serif_italic"
            info[#info + 1] = Kit.vspace(2)
            info[#info + 1] = Kit.text(rec.author, author_role, author_role == "script" and 17 or 14, Theme.ink2, tw)
        end
        if rec.tags and #rec.tags > 0 then
            info[#info + 1] = Kit.vspace(10)
            local chips, used = HorizontalGroup:new{ align = "center" }, 0
            for i = 1, math.min(4, #rec.tags) do
                local chip = Kit.chip(rec.tags[i])
                local cwid = chip:getSize().w + S(6)
                if used + cwid > tw then chip:free(); break end
                if i > 1 then chips[#chips + 1] = Kit.hspace(6) end
                chips[#chips + 1] = chip
                used = used + cwid
            end
            info[#info + 1] = chips
        end
        info[#info + 1] = Kit.vspace(10)
        info[#info + 1] = Kit.bar(tw, 6, total > 0 and done / total or 0)
        info[#info + 1] = Kit.vspace(5)
        info[#info + 1] = Kit.text(T(_("%1% · %2 of %3 read · %4 offline"),
            percent(done, total), done, total, count_keys(rec.downloaded)),
            "sans", 12, Theme.muted, tw)
        c[#c + 1] = self:padded(HorizontalGroup:new{ align = "top",
            Kit.cover{ key = rec.key, title = rec.title, author = rec.author, w = cw, h = chh, shadow = true, radius = 10 },
            Kit.hspace(18), info })
        c[#c + 1] = Kit.vspace(14)
        local cta
        if nxt then
            cta = Kit.pill(T(done == 0 and _("Start reading · %1") or _("Continue · %1"), short_chapter(nxt)),
                { style = "primary", w_px = self.CW, h = 44, icon = "play.white", icon_size = 16, size = 15 })
        else
            cta = Kit.pill(total > 0 and _("All caught up") or _("No chapters yet"),
                { style = "soft", w_px = self.CW, h = 44, icon = total > 0 and "check" or nil, size = 15 })
        end
        c[#c + 1] = self:padded(Kit.hit(self.hits, cta, function()
            if nxt then self:readChapter(rec, nxt) else self:openSeries(rec, true) end
        end))
        -- Quick 1-tap actions: Download Next 5 & Export EPUB / Refresh
        c[#c + 1] = Kit.vspace(8)
        local qgap = S(10)
        local bw = math.floor((self.CW - qgap) / 2)
        local next_batch = App:collectBatchChapters(rec, "next5")
        local dl_lbl = #next_batch > 0 and T(_("Download next %1"), #next_batch) or _("All read saved")
        local src = App.sources.get(rec.source)
        local can_export = rec.kind == "novel" and src and src.chapterContent ~= nil
        local right_pill = can_export
            and Kit.hit(self.hits, Kit.pill(_("Export EPUB"), { style = "outline", w_px = bw, h = 36, icon = "book", icon_size = 15, size = 13 }),
                function() self:exportVolume(rec) end)
            or Kit.hit(self.hits, Kit.pill(_("Refresh list"), { style = "outline", w_px = bw, h = 36, icon = "refresh", icon_size = 15, size = 13 }),
                function() self:openSeries(rec, true) end)
        c[#c + 1] = self:padded(HorizontalGroup:new{ align = "center",
            Kit.hit(self.hits, Kit.pill(dl_lbl, { style = #next_batch > 0 and "outline" or "soft", w_px = bw, h = 36,
                icon = "download", icon_size = 15, size = 13 }), function() self:downloadBatch(rec, "next5") end),
            Kit.hspace_px(qgap),
            right_pill,
        })
        if rec.description and rec.description ~= "" then
            c[#c + 1] = Kit.vspace(12)
            local desc = Util.trim(rec.description:gsub("%s+", " "))
            c[#c + 1] = self:padded(Kit.hit(self.hits, Kit.para(desc, "serif", 14, self.CW, Theme.ink2, 2),
                function() self:showAbout(rec) end))
        end
        c[#c + 1] = Kit.vspace(16)
    else
        c[#c + 1] = self:topbar(rec.title, top_buttons)
        c[#c + 1] = Kit.vspace(4)
    end

    c[#c + 1] = self:padded(Kit.spread(self.CW,
        Kit.caps(T(_("%1 chapters"), total), 11, Theme.muted),
        Kit.hit(self.hits, HorizontalGroup:new{ align = "center",
            Kit.text(newest and _("Newest first") or _("Oldest first"), "sans_bold", 12, Theme.ink),
            Kit.hspace(6), Kit.icon("sort", 16) },
            function() store:setSetting("newest_first", not newest); v.page = 1; self:refresh() end)))
    c[#c + 1] = Kit.vspace(6)

    -- how many rows fit on this page and on the following ones
    local avail = self.H - c:getSize().h - pager_h
    c:resetLayout()
    local first_rows = math.max(1, math.floor(avail / row_h))
    if page > 1 then
        -- page 1's capacity is needed to know where this page starts
        first_rows = v.first_rows or first_rows
    else
        v.first_rows = first_rows
    end
    local rest_rows = v.rest_rows
    if page > 1 then
        rest_rows = math.max(1, math.floor(avail / row_h))
        v.rest_rows = rest_rows
    end
    rest_rows = rest_rows or (first_rows + 5)
    local pages = 1
    if #order > first_rows then pages = 1 + math.ceil((#order - first_rows) / rest_rows) end
    page = math.min(page, pages)
    v.page = page
    local from = page == 1 and 1 or (first_rows + (page - 2) * rest_rows + 1)
    local to = page == 1 and first_rows or (from + rest_rows - 1)

    local list = VerticalGroup:new{ align = "left" }
    list[#list + 1] = Kit.rule(self.CW, Theme.line)
    for i = from, math.min(to, #order) do
        local ch = order[i]
        list[#list + 1] = self:chapterRow(rec, ch, ch.num and dup[ch.num])
        list[#list + 1] = Kit.rule(self.CW, Theme.line)
    end
    if #order == 0 then
        list[#list + 1] = Kit.vspace(20)
        list[#list + 1] = Kit.para(_("No chapters yet. Tap ⋯ and choose “Refresh chapter list”."), "serif_italic", 14,
            self.CW, Theme.muted, 2)
    end
    c[#c + 1] = self:padded(list)
    return self:frame(c, self:pager(v, pages), false)
end

---------------------------------------------------------------------------
-- UPDATES & HISTORY (timeline lists)
---------------------------------------------------------------------------
function Shelf:timelineRow(e, line2, right, tap, hold, unread)
    local h = S(84)
    local tw = self.CW - S(54) - S(14) - S(70)
    local idx = App.store.index.series[e.key] or {}
    local col = VerticalGroup:new{ align = "left",
        Kit.text(e.title or idx.title or "?", "sans_bold", 15, Theme.ink, tw),
        Kit.vspace(3),
        HorizontalGroup:new{ align = "center",
            unread and Kit.dot(7) or Kit.hspace(0), unread and Kit.hspace(6) or Kit.hspace(0),
            Kit.text(line2 or "", "sans", 13, unread and Theme.ink or Theme.ink2, tw - (unread and S(13) or 0)) },
    }
    local row = HorizontalGroup:new{ align = "center",
        Kit.center(S(54), h, Kit.cover{ key = e.key, title = e.title or idx.title, w = S(54), h = S(76), shadow = true, radius = 6 }),
        Kit.hspace(14),
        Kit.left(tw, h, col),
        Kit.center(S(70), h, Kit.text(right or "", "sans", 11, Theme.muted, S(70))),
    }
    return Kit.hit(self.hits, row, tap, hold)
end

--- Lays out grouped rows (by day) over pages. entries: { time, build() }.
function Shelf:timeline(v, title, buttons, entries, empty_title, empty_text)
    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = Kit.vspace(12)
    c[#c + 1] = self:header(title, buttons)
    c[#c + 1] = Kit.vspace(4)
    local footer
    if #entries == 0 then
        c[#c + 1] = Kit.vspace(80)
        c[#c + 1] = Kit.center(self.CW, S(30), Kit.text(empty_title, "display", 22, Theme.ink))
        c[#c + 1] = Kit.vspace(6)
        c[#c + 1] = Kit.para(empty_text, "serif", 15, self.CW, Theme.ink2, 3, nil, "center")
        v.pages = 1
    else
        local flat, last_day = {}, nil
        local head_h, row_h = S(36), S(84) + 1
        for __, e in ipairs(entries) do
            local day = day_label(e.time or 0)
            if day ~= last_day then
                flat[#flat + 1] = { header = day, h = head_h }
                last_day = day
            end
            flat[#flat + 1] = { entry = e, h = row_h }
        end
        local avail = self.H - c:getSize().h - S(30) - S(67)
        c:resetLayout()
        local pages = paginate(flat, avail, avail)
        v.page = math.min(v.page or 1, #pages)
        local list = VerticalGroup:new{ align = "left" }
        for i, it in ipairs(pages[v.page]) do
            if it.header then
                list[#list + 1] = Kit.vspace(i == 1 and 6 or 14)
                list[#list + 1] = Kit.caps(it.header, 11, Theme.muted)
                list[#list + 1] = Kit.vspace(i == 1 and 8 or 4)
            else
                list[#list + 1] = it.entry.build()
                list[#list + 1] = Kit.rule(self.CW, Theme.tint)
            end
        end
        c[#c + 1] = list
        footer = self:pager(v, #pages)
    end
    return self:frame(self:padded(c), footer, true)
end

function Shelf:view_updates(v)
    local store = App.store
    local entries = {}
    for __, u in ipairs(store:updates()) do
        entries[#entries + 1] = { time = u.time, build = function()
            local rec = store:getSeries(u.key)
            local unread = rec and not rec.read[u.cid]
            return self:timelineRow(u, u.label, ago(u.time), function()
                local ch = rec and store:findChapter(rec, u.cid)
                if ch then self:readChapter(rec, ch) end
            end, function() self:openSeriesKey(u.key) end, unread)
        end }
    end
    return self:timeline(v, _("Updates"), {
        { "refresh", function() self:checkUpdates(nil) end },
        #entries > 0 and { "close", function()
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{ text = _("Clear the list of new chapters?"), ok_text = _("Clear"),
                ok_callback = function() store:clearUpdates(); v.page = 1; self:refresh() end })
        end } or nil,
    }, entries, _("No new chapters"), _("Tap ↻ to check your library for new chapters. Hold a row to open its series."))
end

function Shelf:view_history(v)
    local store = App.store
    local entries = {}
    for __, h in ipairs(store:history()) do
        entries[#entries + 1] = { time = h.time, build = function()
            local rec = store:getSeries(h.key)
            local nxt = rec and store:nextUnread(rec)
            local right = ""
            if rec and #rec.chapters > 0 then right = T("%1/%2", read_count(rec), #rec.chapters) end
            local line = h.label
            if nxt then line = T(_("Next: %1"), short_chapter(nxt)) end
            return self:timelineRow(h, line, right, function()
                if not rec then return end
                local ch = nxt or store:findChapter(rec, h.cid)
                if ch then self:readChapter(rec, ch) end
            end, function() self:openSeriesKey(h.key) end, nxt ~= nil)
        end }
    end
    return self:timeline(v, _("History"), nil, entries, _("Nothing read yet"),
        _("Chapters you open appear here, so you can pick up where you left off."))
end

---------------------------------------------------------------------------
-- BROWSE
---------------------------------------------------------------------------
function Shelf:monogram(name, size)
    local px = S(size)
    return OverlapGroup:new{ dimen = Geom:new{ w = px, h = px },
        Kit.dot(size, Theme.ink),
        Kit.center(px, px, Kit.text(Util.firstChar(name), "display", math.floor(size * 0.46), Theme.paper)),
    }
end

function Shelf:sourceCard(src)
    local pad = S(13)
    local tw = self.CW - S(3) - 2 * pad - 2
    local head = HorizontalGroup:new{ align = "center",
        self:monogram(src.name, 40),
        Kit.hspace(12),
        VerticalGroup:new{ align = "left",
            Kit.text(src.name, "display", 18, Theme.ink, tw - S(54)),
            Kit.caps(_("Novels") .. " · " ..
                (src.lang == "multi" and _("many languages") or (src.lang or ""):upper()), 10, Theme.muted),
        },
    }
    local col = VerticalGroup:new{ align = "left", head }
    if src.description then
        col[#col + 1] = Kit.vspace(6)
        col[#col + 1] = Kit.para(src.description, "serif", 13, tw, Theme.ink2, 1)
    end
    col[#col + 1] = Kit.vspace(10)
    local pills = HorizontalGroup:new{ align = "center" }
    local function add(p, tap)
        if #pills > 0 then pills[#pills + 1] = Kit.hspace(8) end
        pills[#pills + 1] = Kit.hit(self.hits, p, tap)
    end
    if src.supports and src.supports.search ~= false and src.search then
        add(Kit.pill(_("Search"), { style = "primary", h = 34, size = 13 }), function() self:askSearch(src) end)
    end
    if src.popular then
        add(Kit.pill(_("Popular"), { h = 34, size = 13 }), function()
            self:openListing(src, _("Popular"), function(page, ctx) return src:popular(page, ctx) end)
        end)
    end
    if src.latest and (not src.supports or src.supports.latest ~= false) then
        add(Kit.pill(_("Latest"), { h = 34, size = 13 }), function()
            self:openListing(src, _("Latest"), function(page, ctx) return src:latest(page, ctx) end)
        end)
    end
    col[#col + 1] = pills
    return Kit.card(self.CW, col, { pad = 13, radius = 14, shadow = true })
end

function Shelf:manageSourceRow(src)
    local disabled = App.sources.isDisabled(src.id)
    local caps = {}
    if src.popular then caps[#caps + 1] = _("Popular") end
    if src.latest and (not src.supports or src.supports.latest ~= false) then
        caps[#caps + 1] = _("Latest")
    end
    if src.search and (not src.supports or src.supports.search ~= false) then
        caps[#caps + 1] = _("Search")
    end
    local sub = (src.lang == "multi" and "MULTI" or (src.lang or "EN"):upper())
        .. (#caps > 0 and (" · " .. table.concat(caps, " · ")) or "")
    local pad = S(12)
    local right_w = S(96)
    local tw = self.CW - S(3) - 2 * pad - S(36 + 10) - right_w - S(8)
    local toggle = Kit.hit(self.hits, Kit.pill(
        disabled and _("Hidden") or _("Active"),
        { style = disabled and "outline" or "primary", h = 32, size = 12 }
    ), function()
        App:setSourceDisabled(src.id, not disabled)
        self:refresh()
    end)
    local row = HorizontalGroup:new{ align = "center",
        self:monogram(src.name, 36),
        Kit.hspace(10),
        Kit.left(tw, S(40), VerticalGroup:new{ align = "left",
            Kit.text(src.name, "display", 16, disabled and Theme.muted or Theme.ink, tw),
            Kit.caps(sub, 10, Theme.muted, tw),
        }),
        Kit.hspace(8),
        Kit.center(right_w, S(40), toggle),
    }
    return Kit.card(self.CW, row, { pad = 12, radius = 12, shadow = not disabled })
end

function Shelf:view_browse(v)
    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = Kit.vspace(12)
    if v.browse_tab ~= "sources" and v.browse_tab ~= "manage" then
        v.browse_tab = "sources"
    end
    local active_list = App.sources.ofKind("novel")
    local all_list = App.sources.list
    c[#c + 1] = self:header(_("Browse"), {
        { "search", function() self:askGlobalSearch("novel") end },
        { "folder", function() self:openDownloadsFolder() end },
    })
    c[#c + 1] = Kit.vspace(6)
    local chips = HorizontalGroup:new{ align = "center" }
    for i, f in ipairs{
        { "sources", _("Active"), #active_list },
        { "manage", _("Select sources"), #all_list },
    } do
        if i > 1 then chips[#chips + 1] = Kit.hspace(8) end
        chips[#chips + 1] = Kit.hit(self.hits, Kit.filterChip(f[2], v.browse_tab == f[1], f[3]), function()
            v.browse_tab, v.page = f[1], 1
            self:refresh()
        end)
    end
    c[#c + 1] = chips
    c[#c + 1] = Kit.vspace(12)

    local ext_card = self:extensionsCard()
    if v.browse_tab == "manage" then
        c[#c + 1] = Kit.para(_("Choose which novel sources appear in your Browse hub."), "serif", 13, self.CW, Theme.ink2, 1)
        c[#c + 1] = Kit.vspace(10)
        local avail = self.H - c:getSize().h - S(30) - S(67) - ext_card:getSize().h - S(12)
        c:resetLayout()
        local built, entries = {}, {}
        for i, src in ipairs(all_list) do
            built[i] = function() return self:manageSourceRow(src) end
            entries[i] = { i = i, h = S(68) + S(8) }
        end
        local pages = paginate(entries, avail, avail)
        v.page = math.min(v.page or 1, #pages)
        for j, e in ipairs(pages[v.page]) do
            if j > 1 then c[#c + 1] = Kit.vspace(8) end
            c[#c + 1] = built[e.i]()
        end
        c[#c + 1] = Kit.vspace(12)
        c[#c + 1] = ext_card
        return self:frame(self:padded(c), self:pager(v, #pages), true)
    end

    if #active_list == 0 then
        local box = VerticalGroup:new{ align = "left",
            Kit.text(_("No active sources selected"), "display", 17, Theme.ink, self.CW - S(32)),
            Kit.vspace(6),
            Kit.para(_("Tap Select sources above to choose the light novel sources you want in your hub."), "serif", 13, self.CW - S(32), Theme.ink2, 2),
            Kit.vspace(12),
            Kit.hit(self.hits, Kit.pill(_("Select sources"), { style = "primary", h = 34, size = 13 }), function()
                v.browse_tab, v.page = "manage", 1
                self:refresh()
            end),
        }
        c[#c + 1] = Kit.card(self.CW, box, { pad = 16, radius = 14, shadow = true })
        c[#c + 1] = Kit.vspace(12)
        c[#c + 1] = ext_card
        return self:frame(self:padded(c), nil, true)
    end

    -- paginate active source cards by measured height; the Extensions card sits below
    local avail = self.H - c:getSize().h - S(30) - S(67) - ext_card:getSize().h - S(12)
    c:resetLayout()
    local built, entries = {}, {}
    for i, src in ipairs(active_list) do
        built[i] = function() return self:sourceCard(src) end
        entries[i] = { i = i, h = S(138) + S(10) }
    end
    local pages = paginate(entries, avail, avail)
    v.page = math.min(v.page or 1, #pages)
    for j, e in ipairs(pages[v.page]) do
        if j > 1 then c[#c + 1] = Kit.vspace(12) end
        c[#c + 1] = built[e.i]()
    end
    c[#c + 1] = Kit.vspace(12)
    c[#c + 1] = ext_card
    return self:frame(self:padded(c), self:pager(v, #pages), true)
end

---------------------------------------------------------------------------
-- LISTING (results from a source)
---------------------------------------------------------------------------
function Shelf:view_listing(v)
    local store = App.store
    local src, state = v.src, v.state
    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = self:topbar(nil, {
        (v.is_global or src.search) and { "search", function()
            if v.is_global then self:askGlobalSearch() else self:askSearch(src) end
        end } or nil,
    })
    c[#c + 1] = self:padded(VerticalGroup:new{ align = "left",
        Kit.caps(src.name, 11, Theme.muted),
        Kit.text(v.title, "display", 28, Theme.ink, self.CW),
        Kit.vspace(12),
    })
    local items = {}
    for i, stub in ipairs(state.items) do
        local item_src = stub._src or src
        local in_lib = store:inLibrary(stub.key)
        local sub = v.is_global
            and (item_src.name .. (stub.author and stub.author ~= "" and (" · " .. stub.author) or ""))
            or (stub.author or "")
        items[i] = {
            key = stub.key, title = stub.title, author = stub.author,
            meta = in_lib and _("★ In your library") or sub,
            corner = in_lib and "★" or nil,
            tap = function() self:openSeries(store:series(item_src, stub)) end,
            hold = function()
                local rec = store:series(item_src, stub)
                if store:inLibrary(rec.key) then return self:showAbout(rec) end
                App:runOnline(function()
                    App:progress(T(_("Adding %1…"), rec.title or ""))
                    local ok, err = App:refreshSeries(rec, true)
                    Trapper:clear()
                    if ok then
                        store:addToLibrary(rec)
                        UIManager:show(InfoMessage:new{ text = T(_("Added %1 to your library."), rec.title), timeout = 2 })
                        self:refresh()
                    else
                        App:error(tostring(err))
                    end
                end)
            end,
        }
    end
    local footer
    if #items == 0 then
        c[#c + 1] = Kit.vspace(60)
        c[#c + 1] = Kit.center(self.W, S(30), Kit.text(_("No results"), "display", 22, Theme.ink))
        v.pages = 1
    else
        local per_page = self:gridPerPage()
        local pages = math.max(1, math.ceil(#items / per_page))
        v.page = math.min(v.page or 1, pages)
        c[#c + 1] = self:padded(self:grid(items, v.page, per_page))
        v.on_past_end = state.has_next and function() v.load_more(false) end or nil
        local more = (v.page == pages and state.has_next) and _("more ›") or nil
        footer = self:pager(v, pages, more)
    end
    c[#c + 1] = Kit.vspace(4)
    return self:frame(c, VerticalGroup:new{ align = "left", footer or Kit.vspace(0),
        Kit.center(self.W, S(26), Kit.text(_("Hold a cover to add it to your library"), "sans", 11, Theme.faint)) }, false)
end

---------------------------------------------------------------------------
-- EXTENSIONS (sources you install from repositories)
---------------------------------------------------------------------------
local function buttons_dialog(title, rows)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dlg
    local buttons = {}
    for __, r in ipairs(rows) do
        if r then
            buttons[#buttons + 1] = { { text = r[1], callback = function() UIManager:close(dlg); r[2]() end } }
        end
    end
    dlg = ButtonDialog:new{ title = title, title_align = "center", buttons = buttons }
    UIManager:show(dlg)
end

local function confirm(text, ok_text, fn)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{ text = text, ok_text = ok_text, ok_callback = fn })
end

local function plural(n, one, many) return T(n == 1 and one or many, n) end

local function lang_label(lang)
    if lang == "multi" then return _("many languages") end
    return (lang or ""):upper()
end

--- Runs fn online, or straight away when every address is a local folder.
function Shelf:runFor(urls, fn)
    local all_local = true
    for __, u in ipairs(urls) do if u:sub(1, 1) ~= "/" then all_local = false end end
    if all_local then
        Trapper:wrap(function() fn(); Trapper:clear() end)
    else
        App:runOnline(fn)
    end
end

function Shelf:problems()
    local list = {}
    for __, e in ipairs(App.sources.errors) do list[#list + 1] = e end
    for __, r in ipairs(App.extensions:repos()) do
        if r.error then list[#list + 1] = r.name .. ": " .. r.error end
    end
    return list
end

function Shelf:showProblems()
    local TextViewer = require("ui/widget/textviewer")
    UIManager:show(TextViewer:new{ title = _("Extension problems"), text = table.concat(self:problems(), "\n\n") })
end

function Shelf:installExtension(item, verb)
    local e = item.entry
    self:runFor({ e.file_url }, function()
        App:progress(T(_("Installing %1…"), e.name))
        local src, err = App.extensions:install(e)
        Trapper:clear()
        if not src then return App:error(T(_("Couldn't install %1:\n%2"), e.name, tostring(err))) end
        App:loadSources()
        UIManager:show(InfoMessage:new{ text = T(verb == "update" and _("Updated %1 to version %2.")
            or _("Installed %1. Find it in Browse."), src.name, tostring(src.version or e.version)), timeout = 3 })
        self:refresh(true)
    end)
end

function Shelf:extensionActions(item)
    local rows = {}
    if item.state == "available" then
        local e = item.entry
        return confirm(T(_("Install %1 (version %2) from %3?\n\nExtensions are small programs. InkShelf only lets them read web pages, but install them only from repositories you trust."),
            e.name, tostring(e.version), e.repo_name or e.repo), _("Install"),
            function() self:installExtension(item, "install") end)
    end
    if item.state == "update" then
        rows[#rows + 1] = { T(_("Update to version %1"), tostring(item.entry.version)),
            function() self:installExtension(item, "update") end }
    end
    rows[#rows + 1] = { item.disabled and _("Show in Browse") or _("Hide from Browse"), function()
        App:setSourceDisabled(item.id, not item.disabled); self:refresh(true)
    end }
    if item.src and item.src.settings and #item.src.settings > 0 then
        rows[#rows + 1] = { _("Options"), function()
            UIManager:show(Browser:new{
                root = function(b) return b:sourceSettingsScreen(item.src) end,
                on_close = function() self:refresh(true) end,
            })
        end }
    end
    if item.origin ~= "builtin" then
        rows[#rows + 1] = { _("Remove"), function()
            confirm(T(_("Remove %1?\n\nSeries from it stay in your library and downloaded chapters stay readable, but they won't update until you install it again."),
                item.name), _("Remove"), function()
                    local ok, err = App.extensions:uninstall(item.id)
                    if not ok then return App:error(tostring(err)) end
                    App:loadSources(); self:refresh(true)
                end)
        end }
    end
    local where = item.origin == "builtin" and _("built into InkShelf")
        or (item.repo_name and T(_("from %1"), item.repo_name)) or _("added by hand")
    buttons_dialog(T("%1 · v%2 · %3", item.name, tostring(item.version), where), rows)
end

function Shelf:extensionRow(item)
    local h = S(66)
    local right_w = S(92)
    local tw = self.CW - S(40) - S(14) - right_w
    local bits = { (item.kind == "manga" and _("Manga") or _("Novels")), lang_label(item.lang), "v" .. tostring(item.version) }
    if item.state == "available" or item.state == "update" then
        bits[#bits + 1] = item.repo_name
    elseif item.origin == "builtin" then
        bits[#bits + 1] = item.meta and item.meta.replaces_builtin and _("custom") or _("built-in")
    end
    local right
    if item.state == "update" then
        right = Kit.pill(_("Update"), { style = "primary", h = 32, size = 13 })
    elseif item.state == "available" then
        right = Kit.pill(_("Install"), { h = 32, size = 13 })
    elseif item.disabled then
        right = Kit.text(_("Hidden"), "sans", 12, Theme.muted)
    else
        right = Kit.icon("more", 20)
    end
    local name_color = item.disabled and Theme.muted or Theme.ink
    local row = HorizontalGroup:new{ align = "center",
        Kit.center(S(40), h, self:monogram(item.name, 40)),
        Kit.hspace(14),
        Kit.left(tw, h, VerticalGroup:new{ align = "left",
            Kit.text(item.name, "sans_bold", 15, name_color, tw),
            Kit.vspace(3),
            Kit.caps(table.concat(bits, " · "), 10, Theme.muted, tw),
        }),
        Kit.left(right_w, h, HorizontalGroup:new{ align = "center", Kit.hspace(0), right }),
    }
    return Kit.hit(self.hits, row, function() self:extensionActions(item) end,
        function() self:extensionActions(item) end)
end

function Shelf:reposCard()
    local repos = App.extensions:repos()
    local line
    if #repos == 0 then
        line = _("Add a repository link to install more sources")
    else
        local n = 0
        for __, r in ipairs(repos) do n = n + r.count end
        line = T(_("%1 added · %2"), #repos, plural(n, _("%1 source offered"), _("%1 sources offered")))
    end
    local tw = self.CW - S(32) - S(40)
    local body = HorizontalGroup:new{ align = "center",
        Kit.left(tw, S(44), VerticalGroup:new{ align = "left",
            Kit.text(_("Repositories"), "sans_bold", 15, Theme.ink, tw),
            Kit.vspace(2),
            Kit.text(line, "sans", 12, Theme.ink2, tw),
        }),
        Kit.center(S(40), S(44), Kit.icon("forward", 20)),
    }
    return Kit.hit(self.hits, Kit.card(self.CW, body, { pad = 16, pad_top = 10, pad_bottom = 10, radius = 14,
        bg = Theme.tint, border = false }), function() self:push{ kind = "repos" } end)
end

function Shelf:view_extensions(v)
    local cat = App.extensions:catalog()
    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = self:topbar(_("Extensions"), {
        { "plus", function() self:askRepo() end },
        { "refresh", function() self:refreshRepos() end },
    })
    local body = VerticalGroup:new{ align = "left" }
    local entries = {}
    local function section(label, list)
        if #list == 0 then return end
        entries[#entries + 1] = { h = S(34), header = true, build = function()
            return Kit.left(self.CW, S(34), Kit.caps(label, 11, Theme.muted)) end }
        for __, item in ipairs(list) do
            entries[#entries + 1] = { h = S(67), build = function()
                return VerticalGroup:new{ align = "left", self:extensionRow(item), Kit.rule(self.CW) } end }
        end
    end
    section(T(_("Updates · %1"), #cat.updates), cat.updates)
    section(T(_("Installed · %1"), #cat.installed), cat.installed)
    section(T(_("Available · %1"), #cat.available), cat.available)

    local first = self:reposCard()
    local problems = self:problems()
    local foot_h = #problems > 0 and S(30) or 0
    local avail = self.H - c:getSize().h - S(30) - foot_h - S(10)
    c:resetLayout()
    local pages = paginate(entries, avail - first:getSize().h - S(10), avail)
    v.page = math.min(v.page or 1, #pages)
    if v.page == 1 then
        body[#body + 1] = Kit.vspace(4)
        body[#body + 1] = first
        body[#body + 1] = Kit.vspace(6)
    end
    for __, e in ipairs(pages[v.page]) do body[#body + 1] = e.build() end
    if #cat.available == 0 and #cat.updates == 0 and v.page == #pages then
        body[#body + 1] = Kit.vspace(10)
        body[#body + 1] = Kit.para(#App.extensions:repos() == 0
            and _("Tap + to add a repository. You can also copy a source's .lua file into koreader/settings/inkshelf/sources.")
            or _("Everything your repositories offer is installed. Tap ↻ to check for updates."),
            "sans", 12, self.CW, Theme.muted, 3)
    end
    c[#c + 1] = self:padded(body)
    local footer = VerticalGroup:new{ align = "left" }
    if #problems > 0 then
        footer[#footer + 1] = Kit.center(self.W, S(30), Kit.hit(self.hits,
            Kit.text(plural(#problems, _("%1 problem · details"), _("%1 problems · details")), "sans_bold", 12, Theme.ink),
            function() self:showProblems() end))
    end
    footer[#footer + 1] = self:pager(v, #pages)
    return self:frame(c, footer, false)
end

function Shelf:askRepo()
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Add a repository"),
        input = "",
        input_hint = _("link to index.json, a GitHub repo, or /mnt/us/folder"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Add"), is_enter_default = true, callback = function()
                local text = Util.trim(dlg:getInputText())
                UIManager:close(dlg)
                if text == "" then return end
                self:runFor({ text:sub(1, 1) == "/" and text or "https://" }, function()
                    App:progress(_("Reading the repository…"))
                    local repo, err = App.extensions:addRepo(text)
                    Trapper:clear()
                    if not repo then return App:error(T(_("Couldn't add that repository:\n%1"), tostring(err))) end
                    UIManager:show(InfoMessage:new{ text = T(_("Added %1 with %2."), repo.name,
                        plural(#repo.extensions, _("%1 source"), _("%1 sources"))), timeout = 3 })
                    self:refresh(true)
                end)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function Shelf:refreshRepos()
    local repos = App.extensions:repos()
    if #repos == 0 then return self:askRepo() end
    local urls = {}
    for __, r in ipairs(repos) do urls[#urls + 1] = r.url end
    self:runFor(urls, function()
        App:progress(_("Checking repositories…"))
        local failed = App.extensions:refresh()
        Trapper:clear()
        local n = #App.extensions:catalog().updates
        UIManager:show(InfoMessage:new{ timeout = 3, text = (failed > 0
            and T(_("%1 repositories couldn't be read. See details at the bottom."), failed))
            or (n > 0 and plural(n, _("%1 update available."), _("%1 updates available."))) or _("Everything is up to date.") })
        self:refresh(true)
    end)
end

function Shelf:view_repos(v)
    local repos = App.extensions:repos()
    local c = VerticalGroup:new{ align = "left" }
    c[#c + 1] = self:topbar(_("Repositories"), { { "plus", function() self:askRepo() end } })
    local body = VerticalGroup:new{ align = "left" }
    if #repos == 0 then
        body[#body + 1] = Kit.vspace(50)
        body[#body + 1] = Kit.center(self.CW, S(34), Kit.text(_("No repositories yet"), "display", 22, Theme.ink))
        body[#body + 1] = Kit.vspace(16)
        body[#body + 1] = Kit.center(self.CW, S(44), Kit.hit(self.hits,
            Kit.pill(_("Add repository"), { style = "primary", h = 40, size = 14 }), function() self:askRepo() end))
    end
    local tw = self.CW - S(40)
    local per = math.max(1, math.floor((self.H - S(260)) / S(77)))
    local pages = math.max(1, math.ceil(#repos / per))
    v.page = math.min(v.page or 1, pages)
    for i = (v.page - 1) * per + 1, math.min(#repos, v.page * per) do
        local r = repos[i]
        local status = r.error and T(_("Couldn't load: %1"), r.error) or plural(r.count, _("%1 source"), _("%1 sources"))
        body[#body + 1] = Kit.hit(self.hits, VerticalGroup:new{ align = "left",
            HorizontalGroup:new{ align = "center",
                Kit.left(tw, S(76), VerticalGroup:new{ align = "left",
                    Kit.text(r.name, "sans_bold", 15, Theme.ink, tw),
                    Kit.vspace(2),
                    Kit.text(r.url, "sans", 11, Theme.muted, tw),
                    Kit.vspace(2),
                    Kit.text(status, "sans", 12, r.error and Theme.ink or Theme.ink2, tw),
                }),
                Kit.center(S(40), S(76), Kit.icon("more", 20)),
            },
            Kit.rule(self.CW),
        }, function()
            buttons_dialog(r.name, {
                { _("Remove repository"), function()
                    confirm(T(_("Remove %1?\n\nSources you installed from it stay installed."), r.name), _("Remove"),
                        function() App.extensions:removeRepo(r.url); self:refresh(true) end)
                end },
            })
        end)
    end
    body[#body + 1] = Kit.vspace(14)
    body[#body + 1] = Kit.para(_("A repository is a link to an index.json listing source files: a web address, a GitHub repository, or a folder on your Kindle such as /mnt/us/my-sources. How to make one: sources/README.md in the plugin."),
        "sans", 12, self.CW, Theme.muted, 4)
    c[#c + 1] = self:padded(body)
    return self:frame(c, self:pager(v, pages), false)
end

function Shelf:extensionsCard()
    local cat = App.extensions:catalog()
    local n = #cat.installed + #cat.updates
    local bits = { plural(n, _("%1 source"), _("%1 sources")) }
    if #cat.updates > 0 then bits[#bits + 1] = plural(#cat.updates, _("%1 update"), _("%1 updates")) end
    if #cat.available > 0 then bits[#bits + 1] = T(_("%1 to install"), #cat.available) end
    local np = #self:problems()
    if np > 0 then bits[#bits + 1] = plural(np, _("%1 problem"), _("%1 problems")) end
    local tw = self.CW - S(32) - S(40) - S(36)
    local body = HorizontalGroup:new{ align = "center",
        Kit.center(S(36), S(44), Kit.icon("plus", 22)),
        Kit.left(tw, S(44), VerticalGroup:new{ align = "left",
            Kit.text(_("Extensions"), "sans_bold", 15, Theme.ink, tw),
            Kit.vspace(2),
            Kit.text(table.concat(bits, " · "), "sans", 12, Theme.ink2, tw),
        }),
        Kit.center(S(40), S(44), Kit.icon("forward", 20)),
    }
    return Kit.hit(self.hits, Kit.card(self.CW, body, { pad = 16, pad_top = 10, pad_bottom = 10, radius = 14 }),
        function() self:push{ kind = "extensions" } end)
end

return Shelf

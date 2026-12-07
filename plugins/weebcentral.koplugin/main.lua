--[[--
WeebCentral (Manga & Manhwa) reader plugin for KOReader (v1.0.0).
Features:
- Storefront Home: Resume, Popular Manga, Trending Manhwa, Latest Updates,
  Top All-Time, Search, Favorites, Previously Downloaded
- Non-blocking Cover View & List View toggle
- Rich Series Details modal with cover preview, author, status, tags & synopsis
- CBZ downloads with embedded ComicInfo.xml metadata (Single, Next 10, Volume 25)
- KOReader Collections (ReadCollection) integration
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local ReadCollection = require("readcollection")
local ReaderUI = require("apps/reader/readerui")
local Screen = require("device").screen
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local http = require("socket.http")
local https = require("ssl.https")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local _ = require("gettext")

local AsyncRunner = require("async_runner")
local CbzBuilder = require("cbz_builder")
local CoverMenu = require("cover_menu")

local BASE_URL = "https://weebcentral.com"
local COVER_FALLBACK_URL = "https://temp.compsci88.com/cover/fallback/%s.jpg"
local USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

local WeebCentral = WidgetContainer:extend{
    name = "weebcentral",
    is_doc_only = false,
}

local function urlEncode(str)
    return (tostring(str or ""):gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function ensureDir(path)
    if lfs.attributes(path, "mode") == "directory" then
        return true
    end
    local parent = path:match("^(.*)/[^/]+$")
    if parent and parent ~= "" and lfs.attributes(parent, "mode") ~= "directory" then
        ensureDir(parent)
    end
    return lfs.mkdir(path)
end

local function sanitizeFilename(str)
    return (str or ""):gsub("[/\\:%*?\"<>|]", "_"):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function htmlUnescape(str)
    if not str then return "" end
    return (str
        :gsub("&amp;", "&")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
        :gsub("&quot;", "\"")
        :gsub("&#x27;", "'")
        :gsub("&#39;", "'")
        :gsub("&nbsp;", " "))
end

local function stripHtml(str)
    if not str then return "" end
    return htmlUnescape(str:gsub("<[^>]+>", " ")):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function isValidImage(data)
    if type(data) ~= "string" or #data < 16 then return false end
    if data:byte(1) == 0xFF and data:byte(2) == 0xD8 and data:byte(3) == 0xFF then return true, "jpg" end
    if data:byte(1) == 0x89 and data:sub(2, 4) == "PNG" then return true, "png" end
    if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return true, "webp" end
    return false
end

local function httpGet(url, block_timeout, total_timeout)
    local response_body = {}
    socketutil:set_timeout(block_timeout or 10, total_timeout or 30)
    local ok, code = http.request{
        url = url,
        method = "GET",
        redirect = true,
        headers = {
            ["User-Agent"] = USER_AGENT,
            ["Accept"] = "*/*",
            ["Referer"] = BASE_URL .. "/",
        },
        sink = socketutil.table_sink(response_body),
    }
    socketutil:reset_timeout()
    if ok and tonumber(code) == 200 then
        return table.concat(response_body), nil
    end

    response_body = {}
    socketutil:set_timeout(block_timeout or 10, total_timeout or 30)
    local ok2, code2 = https.request{
        url = url,
        method = "GET",
        headers = {
            ["User-Agent"] = USER_AGENT,
            ["Accept"] = "*/*",
            ["Referer"] = BASE_URL .. "/",
        },
        sink = ltn12.sink.table(response_body),
    }
    socketutil:reset_timeout()
    if ok2 and tonumber(code2) == 200 then
        return table.concat(response_body), nil
    end

    -- Fallback to curl if Cloudflare blocks LuaSec TLS fingerprint (403)
    local timeout_sec = math.max(5, tonumber(total_timeout) or 15)
    local safe_url = url:gsub("'", "'\\''")
    local safe_ua = USER_AGENT:gsub("'", "'\\''")
    local p = io.popen(string.format(
        "curl -sL --max-time %d -A '%s' -e '%s/' '%s' 2>/dev/null",
        timeout_sec, safe_ua, BASE_URL, safe_url
    ), "r")
    if p then
        local out = p:read("*a")
        p:close()
        if out and #out > 0 then
            return out, nil
        end
    end

    logger.warn("WeebCentral:httpGet failed:", url, tostring(code or ok), tostring(code2 or ok2))
    return nil, string.format("HTTP %s", tostring(code or code2 or ok))
end

local function getDefaultDownloadRoot(subdir)
    local base = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if not base or base == "" then
        base = Device:isAndroid() and "/storage/emulated/0/Books" or "/mnt/us/documents"
    end
    return base:gsub("/+$", "") .. "/" .. subdir
end

local function parseSearchCards(html)
    local cards = {}
    local seen = {}
    local marker = '<article class="bg-base-300'
    local pos = 1
    while true do
        local s = html:find(marker, pos, true)
        if not s then break end
        local next_s = html:find(marker, s + #marker, true)
        local card = next_s and html:sub(s, next_s - 1) or html:sub(s)
        pos = next_s or (#html + 1)

        local sid, sslug = card:match('href="https://weebcentral%.com/series/([A-Z0-9]+)/([^"]+)"')
        if not sid then
            sid, sslug = card:match('href="/series/([A-Z0-9]+)/([^"]+)"')
        end
        if sid and not seen[sid] then
            seen[sid] = true
            local raw_alt = card:match('alt="([^"]+)"') or sslug
            local title = htmlUnescape(raw_alt):gsub("%s+cover$", ""):gsub("^%s+", ""):gsub("%s+$", "")
            local cover_url = card:match('<img[^>]+src="([^"]+fallback[^"]+)"')
                or string.format(COVER_FALLBACK_URL, sid)
            local status = card:match('<strong>Status:%s*</strong>%s*<span>([^<]+)</span>')
            local label = (status and status ~= "") and (title .. " · " .. stripHtml(status)) or title
            cards[#cards + 1] = {
                series_id = sid,
                slug = sslug,
                title = title,
                label = label,
                cover_url = htmlUnescape(cover_url),
            }
        end
    end

    if #cards == 0 then
        for sid, sslug in html:gmatch('weebcentral%.com/series/([A-Z0-9]+)/([^"<%s/]+)') do
            if not seen[sid] then
                seen[sid] = true
                local clean = sslug:gsub("%-", " ")
                cards[#cards + 1] = {
                    series_id = sid,
                    slug = sslug,
                    title = clean,
                    cover_url = string.format(COVER_FALLBACK_URL, sid),
                }
            end
        end
    end

    return cards
end

local function parseSeriesPage(sid, sslug, html)
    local info = {
        series_id = sid,
        slug = sslug or sid,
        title = sslug or sid,
        cover_url = string.format(COVER_FALLBACK_URL, sid),
        tags = {},
        chapters = {},
    }

    local h1 = html:match('<h1[^>]*>(.-)</h1>')
    if h1 then
        info.title = stripHtml(h1)
    end
    local og_img = html:match('<meta[^>]+property="og:image"[^>]+content="([^"]+)"')
    if og_img and og_img ~= "" then
        info.cover_url = htmlUnescape(og_img)
    end

    local type_block = html:match('<strong>Type:%s*</strong>(.-)</li>')
    if type_block then info.manga_type = stripHtml(type_block) end

    local status_block = html:match('<strong>Status:%s*</strong>(.-)</li>')
    if status_block then info.status = stripHtml(status_block) end

    local author_block = html:match('<strong>Author%(s%):%s*</strong>(.-)</li>')
    if author_block then
        local authors = {}
        for a in author_block:gmatch('<a[^>]*>(.-)</a>') do
            local clean_a = stripHtml(a)
            if clean_a ~= "" then authors[#authors + 1] = clean_a end
        end
        info.author = (#authors > 0) and table.concat(authors, ", ") or stripHtml(author_block)
    end

    local tags_block = html:match('<strong>Tags%(s%):%s*</strong>(.-)</li>')
    if tags_block then
        for tag in tags_block:gmatch('<a[^>]*>(.-)</a>') do
            local clean_tag = stripHtml(tag)
            if clean_tag ~= "" then
                info.tags[#info.tags + 1] = clean_tag
            end
        end
    end

    local desc_block = html:match('<strong>Description:?%s*</strong>(.-)</li>')
    if desc_block then
        info.description = stripHtml(desc_block)
    else
        local meta_desc = html:match('<meta[^>]+name="description"[^>]+content="([^"]+)"')
        if meta_desc then info.description = htmlUnescape(meta_desc) end
    end

    return info
end

local function parseChapterList(html)
    local raw = {}
    local seen = {}
    for url_part, inner in html:gmatch('<a[^>]*href="([^"]*/chapters/[A-Z0-9]+)"[^>]*>(.-)</a>') do
        local ch_id = url_part:match('/chapters/([A-Z0-9]+)$')
        if ch_id and not seen[ch_id] then
            seen[ch_id] = true
            local label = inner:match('<span class="">([^<]+)</span>')
            if not label then
                -- Fallback: grab first non-empty span text
                for sp in inner:gmatch('<span[^>]*>([^<]+)</span>') do
                    local clean = stripHtml(sp)
                    if clean ~= "" and clean ~= "Last Read" then
                        label = clean
                        break
                    end
                end
            end
            label = label and stripHtml(label) or ("Chapter " .. tostring(#raw + 1))
            raw[#raw + 1] = {
                ch_id = ch_id,
                title = label,
                num = tonumber(label:match("(%d+%.?%d*)")) or 0,
            }
        end
    end

    -- WeebCentral returns newest first; reverse to Chapter 1 -> Latest
    local ordered = {}
    for i = #raw, 1, -1 do
        local ch = raw[i]
        ch.idx = #ordered + 1
        ordered[#ordered + 1] = ch
    end
    return ordered
end

function WeebCentral:init()
    self.settings_path = DataStorage:getSettingsDir() .. "/weebcentral.lua"
    self.settings = LuaSettings:open(self.settings_path)
    self.download_root = self.settings:readSetting("download_root") or getDefaultDownloadRoot("Manga")
    self.cover_cache_dir = DataStorage:getSettingsDir() .. "/weebcentral_covers"
    ensureDir(self.download_root)
    ensureDir(self.cover_cache_dir)

    self:onDispatcherRegisterActions()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function WeebCentral:onDispatcherRegisterActions()
    Dispatcher:registerAction("weebcentral_open", {
        category = "none",
        event = "WeebCentralOpen",
        title = _("WeebCentral (Manga & Manhwa)"),
        general = true,
    })
end

function WeebCentral:onWeebCentralOpen()
    self:openHomeMenu()
    return true
end

function WeebCentral:addToMainMenu(menu_items)
    menu_items.weebcentral = {
        text = _("WeebCentral (Manga & Manhwa)"),
        sorting_hint = "search",
        callback = function()
            self:openHomeMenu()
        end,
    }
end

function WeebCentral:getViewMode()
    return self.settings:readSetting("view_mode") or "cover"
end

function WeebCentral:toggleViewMode()
    local next_mode = (self:getViewMode() == "cover") and "list" or "cover"
    self.settings:saveSetting("view_mode", next_mode)
    self.settings:flush()
    return next_mode
end

function WeebCentral:getCoverCachePath(series_id)
    return self.cover_cache_dir .. "/" .. sanitizeFilename(series_id) .. ".jpg"
end

function WeebCentral:getCachedCover(series_id)
    local path = self:getCoverCachePath(series_id)
    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" and (attr.size or 0) > 0 then
        return path
    end
    return nil
end

function WeebCentral:fetchCover(series_id, cover_url)
    local existing = self:getCachedCover(series_id)
    if existing then return existing end

    local url = (cover_url and cover_url ~= "") and cover_url or string.format(COVER_FALLBACK_URL, series_id)
    local body, err = httpGet(url, 4, 8)
    if (not body or not isValidImage(body)) and url ~= string.format(COVER_FALLBACK_URL, series_id) then
        url = string.format(COVER_FALLBACK_URL, series_id)
        body, err = httpGet(url, 4, 8)
    end
    if body and isValidImage(body) then
        local path = self:getCoverCachePath(series_id)
        local tmp = path .. ".part"
        local f = io.open(tmp, "wb")
        if f then
            f:write(body)
            f:close()
            os.rename(tmp, path)
            return path
        end
    else
        logger.warn("WeebCentral:fetchCover failed:", series_id, url, tostring(err))
    end
    return nil
end

function WeebCentral:getCoverLoader()
    local plugin = self
    return {
        getCachedCover = function(series_id)
            return plugin:getCachedCover(series_id)
        end,
        fetchCover = function(series_id, cover_url)
            return plugin:fetchCover(series_id, cover_url)
        end,
    }
end

function WeebCentral:isFavorite(series_id)
    local favs = self.settings:readSetting("favorites") or {}
    return favs[series_id] ~= nil
end

function WeebCentral:toggleFavorite(info)
    local favs = self.settings:readSetting("favorites") or {}
    if favs[info.series_id] then
        favs[info.series_id] = nil
        self.settings:saveSetting("favorites", favs)
        self.settings:flush()
        return false
    else
        favs[info.series_id] = {
            series_id = info.series_id,
            slug = info.slug,
            title = info.title,
            cover_url = info.cover_url,
            added = os.time(),
        }
        self.settings:saveSetting("favorites", favs)
        self.settings:flush()
        return true
    end
end

function WeebCentral:recordDownloaded(info, extra)
    local dl = self.settings:readSetting("downloaded") or {}
    local rec = dl[info.series_id] or {
        series_id = info.series_id,
        slug = info.slug,
        title = info.title,
        cover_url = info.cover_url,
    }
    rec.title = info.title or rec.title
    rec.slug = info.slug or rec.slug
    rec.cover_url = info.cover_url or rec.cover_url
    rec.updated = os.time()
    if extra then
        for k, v in pairs(extra) do rec[k] = v end
    end
    dl[info.series_id] = rec
    self.settings:saveSetting("downloaded", dl)
    self.settings:flush()
end

function WeebCentral:addRecent(info)
    local recent = self.settings:readSetting("recent") or {}
    local entry = {
        series_id = info.series_id,
        slug = info.slug,
        title = info.title,
        cover_url = info.cover_url,
    }
    local updated = { entry }
    for _i, r in ipairs(recent) do
        if r.series_id ~= info.series_id and #updated < 25 then
            updated[#updated + 1] = r
        end
    end
    self.settings:saveSetting("recent", updated)
    self.settings:saveSetting("last_series", entry)
    self.settings:flush()
end

function WeebCentral:getChapterCbzPath(info, ch)
    local dir = self.download_root .. "/" .. sanitizeFilename(info.title or info.series_id)
    ensureDir(dir)
    return string.format("%s/%04d_%s.cbz", dir, ch.idx or 0, sanitizeFilename(ch.title))
end

function WeebCentral:isChapterDownloaded(info, ch)
    local path = self:getChapterCbzPath(info, ch)
    local attr = lfs.attributes(path)
    return attr ~= nil and attr.mode == "file" and (attr.size or 0) > 0, path
end

function WeebCentral:fetchChapterImages(ch_id)
    local url = string.format("%s/chapters/%s/images?is_prev=False&current_page=1&reading_style=long_strip", BASE_URL, ch_id)
    local html, err = httpGet(url, 10, 30)
    if not html then
        return nil, err
    end
    local urls = {}
    for src in html:gmatch('<img[^>]+src="(https://[^"]+)"') do
        if not src:find("broken_image", 1, true) then
            urls[#urls + 1] = htmlUnescape(src)
        end
    end
    if #urls == 0 then
        return nil, _("No chapter page images found.")
    end
    return urls, nil
end

function WeebCentral:downloadChapterCbz(info, ch)
    local is_dl, filepath = self:isChapterDownloaded(info, ch)
    if is_dl then return filepath, nil end

    local img_urls, err = self:fetchChapterImages(ch.ch_id)
    if not img_urls then
        return nil, err
    end

    local entries = {}
    for idx, img_url in ipairs(img_urls) do
        local data = httpGet(img_url, 10, 30)
        if data then
            local valid, ext = isValidImage(data)
            if valid then
                entries[#entries + 1] = {
                    name = string.format("%04d.%s", idx, ext or "jpg"),
                    data = data,
                }
            end
        end
    end

    if #entries == 0 then
        return nil, _("Failed to download page images.")
    end

    entries[#entries + 1] = {
        name = "ComicInfo.xml",
        data = CbzBuilder.buildComicInfoXml{
            title = ch.title,
            series = info.title,
            number = ch.num > 0 and ch.num or ch.idx,
            author = info.author,
            description = info.description,
            tags = info.tags,
            manga_type = info.manga_type,
            page_count = #entries,
        },
    }

    local ok, zerr = CbzBuilder.writeZip(filepath, entries)
    if not ok then
        return nil, zerr
    end

    self:recordDownloaded(info)
    return filepath, nil
end

function WeebCentral:openFileInReader(info, filepath, ch_id)
    if ch_id then
        local last_map = self.settings:readSetting("last_chapter") or {}
        last_map[info.series_id] = ch_id
        self.settings:saveSetting("last_chapter", last_map)
    end
    self.settings:saveSetting("last_series", {
        series_id = info.series_id,
        slug = info.slug,
        title = info.title,
        cover_url = info.cover_url,
    })
    self.settings:flush()

    for _i, m_name in ipairs({ "detail_dialog", "chapter_menu", "list_menu", "home_menu" }) do
        if self[m_name] then
            UIManager:close(self[m_name])
            self[m_name] = nil
        end
    end
    ReaderUI:showReader(filepath)
end

function WeebCentral:openChapter(info, ch)
    local is_dl, existing_path = self:isChapterDownloaded(info, ch)
    if is_dl then
        self:openFileInReader(info, existing_path, ch.ch_id)
        return
    end

    NetworkMgr:runWhenOnline(function()
        AsyncRunner.run{
            name = "weebcentral_open_chapter",
            message = string.format(_("Downloading %s…"), ch.title),
            timeout = 60,
            work = function()
                return self:downloadChapterCbz(info, ch)
            end,
            on_done = function(ok, filepath, err)
                if not ok then
                    err = filepath
                    filepath = nil
                end
                if not filepath then
                    UIManager:show(InfoMessage:new{
                        text = _("Failed to load chapter:\n") .. tostring(err),
                        timeout = 4,
                    })
                    return
                end
                self:openFileInReader(info, filepath, ch.ch_id)
            end,
        }
    end)
end

function WeebCentral:addSeriesToCollection(info)
    local coll_name = info.title or info.series_id
    if not ReadCollection.coll or not ReadCollection.coll_settings then
        if ReadCollection._read then ReadCollection:_read() end
        ReadCollection.coll = ReadCollection.coll or {}
        ReadCollection.coll_settings = ReadCollection.coll_settings or {}
    end
    for k, _v in pairs(ReadCollection.coll) do
        if not ReadCollection.coll_settings[k] then
            ReadCollection.coll_settings[k] = { order = 1 }
        end
    end
    if not ReadCollection.coll[coll_name] or not ReadCollection.coll_settings[coll_name] then
        ReadCollection:addCollection(coll_name)
    end
    local added = 0
    for _i, ch in ipairs(info.chapters) do
        local is_dl, path = self:isChapterDownloaded(info, ch)
        if is_dl and not ReadCollection:isFileInCollection(path, coll_name) then
            ReadCollection:addItem(path, coll_name)
            added = added + 1
        end
    end
    local dir = self.download_root .. "/" .. sanitizeFilename(info.title or info.series_id)
    local vol_attr = lfs.attributes(dir)
    if vol_attr and vol_attr.mode == "directory" then
        for fn in lfs.dir(dir) do
            if fn:match("%.cbz$") then
                local fp = dir .. "/" .. fn
                if not ReadCollection:isFileInCollection(fp, coll_name) then
                    ReadCollection:addItem(fp, coll_name)
                    added = added + 1
                end
            end
        end
    end
    if added > 0 and ReadCollection.write then
        ReadCollection:write()
    end
    return added
end

function WeebCentral:downloadBatch(info, max_count)
    NetworkMgr:runWhenOnline(function()
        local missing = {}
        for _i, ch in ipairs(info.chapters) do
            if not self:isChapterDownloaded(info, ch) then
                missing[#missing + 1] = ch
                if max_count and #missing >= max_count then break end
            end
        end
        if #missing == 0 then
            UIManager:show(InfoMessage:new{ text = _("All chapters are already downloaded."), timeout = 3 })
            return
        end

        local ok_count = 0
        local progress = InfoMessage:new{ text = string.format(_("Downloading %d chapters…"), #missing) }
        UIManager:show(progress)
        UIManager:forceRePaint()

        for idx, ch in ipairs(missing) do
            local fp = self:downloadChapterCbz(info, ch)
            if fp then ok_count = ok_count + 1 end
            if idx < #missing then
                UIManager:close(progress)
                progress = InfoMessage:new{
                    text = string.format(_("Downloading %d / %d: %s"), idx + 1, #missing, ch.title),
                }
                UIManager:show(progress)
                UIManager:forceRePaint()
            end
        end

        UIManager:close(progress)
        self:addSeriesToCollection(info)
        UIManager:show(InfoMessage:new{
            text = string.format(_("Downloaded %d / %d chapters as CBZ."), ok_count, #missing),
            timeout = 4,
        })
        self:showChaptersMenu(info)
    end)
end

function WeebCentral:buildVolumeCbz(info, start_idx, max_chapters)
    NetworkMgr:runWhenOnline(function()
        local slice = {}
        for i = start_idx, math.min(#info.chapters, start_idx + max_chapters - 1) do
            slice[#slice + 1] = info.chapters[i]
        end
        if #slice == 0 then return end

        local progress = InfoMessage:new{
            text = string.format(_("Building Volume CBZ (%d chapters)…"), #slice),
        }
        UIManager:show(progress)
        UIManager:forceRePaint()

        local entries = {}
        local cover_path = self:fetchCover(info.series_id, info.cover_url)
        if cover_path then
            local cf = io.open(cover_path, "rb")
            if cf then
                entries[#entries + 1] = { name = "0000_cover.jpg", data = cf:read("*a") }
                cf:close()
            end
        end

        local page_idx = 1
        for c_i, ch in ipairs(slice) do
            local img_urls = self:fetchChapterImages(ch.ch_id)
            if img_urls then
                for _p, img_url in ipairs(img_urls) do
                    local data = httpGet(img_url, 10, 30)
                    if data then
                        local valid, ext = isValidImage(data)
                        if valid then
                            entries[#entries + 1] = {
                                name = string.format("p%05d.%s", page_idx, ext or "jpg"),
                                data = data,
                            }
                            page_idx = page_idx + 1
                        end
                    end
                end
            end
            if c_i < #slice then
                UIManager:close(progress)
                progress = InfoMessage:new{
                    text = string.format(_("Fetching chapter %d / %d for Volume…"), c_i + 1, #slice),
                }
                UIManager:show(progress)
                UIManager:forceRePaint()
            end
        end

        local vol_name = string.format("%s (%s - %s)", info.title, slice[1].title, slice[#slice].title)
        entries[#entries + 1] = {
            name = "ComicInfo.xml",
            data = CbzBuilder.buildComicInfoXml{
                title = vol_name,
                series = info.title,
                author = info.author,
                description = info.description,
                tags = info.tags,
                manga_type = info.manga_type,
                page_count = page_idx - 1,
            },
        }

        ensureDir(self.download_root)
        local dir = self.download_root .. "/" .. sanitizeFilename(info.title)
        ensureDir(dir)
        local vol_path = dir .. "/" .. sanitizeFilename(vol_name) .. ".cbz"
        local ok, zerr = CbzBuilder.writeZip(vol_path, entries)
        UIManager:close(progress)

        if not ok then
            UIManager:show(InfoMessage:new{ text = _("Failed to build Volume CBZ:\n") .. tostring(zerr), timeout = 5 })
            return
        end

        self:recordDownloaded(info, { volume_path = vol_path })
        self:addSeriesToCollection(info)
        UIManager:show(ConfirmBox:new{
            text = string.format(_("Built Volume CBZ (%d pages) with cover & metadata!\n\nOpen it now?"), page_idx - 1),
            ok_text = _("Read Volume"),
            cancel_text = _("Stay Here"),
            ok_callback = function()
                self:openFileInReader(info, vol_path, slice[#slice].ch_id)
            end,
        })
    end)
end

function WeebCentral:showSeriesDetails(info)
    local cover_path = self:fetchCover(info.series_id, info.cover_url)
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local dialog_w = math.floor(screen_w * 0.88)
    local pad = Size.padding.large
    local inner_w = dialog_w - 2 * pad
    local cover_w = math.floor(inner_w * 0.28)
    local cover_h = math.floor(cover_w * 1.45)

    local cover_widget
    if cover_path then
        cover_widget = ImageWidget:new{
            file = cover_path,
            width = cover_w,
            height = cover_h,
            scale_factor = 0,
            alpha = false,
            use_legacy_image_scaling = true,
        }
    else
        cover_widget = FrameContainer:new{
            width = cover_w,
            height = cover_h,
            bordersize = Size.border.thin,
            CenterContainer:new{
                dimen = Geom:new{ w = cover_w - 4, h = cover_h - 4 },
                TextWidget:new{ text = info.title:sub(1, 1):upper(), face = Font:getFace("cfont", 36) },
            },
        }
    end

    local meta_lines = {}
    if info.author and info.author ~= "" then meta_lines[#meta_lines + 1] = _("Author: ") .. info.author end
    if info.manga_type and info.manga_type ~= "" then meta_lines[#meta_lines + 1] = _("Type: ") .. info.manga_type end
    if info.status and info.status ~= "" then meta_lines[#meta_lines + 1] = _("Status: ") .. info.status end
    meta_lines[#meta_lines + 1] = string.format(_("Chapters: %d"), #info.chapters)
    if #info.tags > 0 then meta_lines[#meta_lines + 1] = _("Tags: ") .. table.concat(info.tags, ", ") end

    local info_w = inner_w - cover_w - Size.padding.default
    local meta_box = ScrollTextWidget:new{
        text = table.concat(meta_lines, "\n"),
        face = Font:getFace("smallinfofont"),
        width = info_w,
        height = cover_h,
    }

    local synopsis_h = math.floor(screen_h * 0.25)
    local synopsis_box = ScrollTextWidget:new{
        text = (info.description and info.description ~= "") and info.description or _("No synopsis available."),
        face = Font:getFace("cfont", 18),
        width = inner_w,
        height = synopsis_h,
    }

    if self.detail_dialog then
        UIManager:close(self.detail_dialog)
        self.detail_dialog = nil
    end

    local buttons = ButtonTable:new{
        width = inner_w,
        buttons = {
            {
                {
                    text = _("Start / Continue"),
                    callback = function()
                        UIManager:close(self.detail_dialog)
                        self.detail_dialog = nil
                        local last_map = self.settings:readSetting("last_chapter") or {}
                        local last_id = last_map[info.series_id]
                        local target = info.chapters[1]
                        if last_id then
                            for _i, c in ipairs(info.chapters) do
                                if c.ch_id == last_id then target = c; break end
                            end
                        end
                        if target then self:openChapter(info, target) end
                    end,
                },
                {
                    text = self:isFavorite(info.series_id) and _("★ Favorited") or _("☆ Favorite"),
                    callback = function()
                        self:toggleFavorite(info)
                        UIManager:close(self.detail_dialog)
                        self.detail_dialog = nil
                        self:showSeriesDetails(info)
                    end,
                },
                {
                    text = _("Close"),
                    callback = function()
                        UIManager:close(self.detail_dialog)
                        self.detail_dialog = nil
                    end,
                },
            },
        },
    }

    local dialog = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE,
        bordersize = Size.border.window,
        radius = Size.radius.window,
        padding = pad,
        VerticalGroup:new{
            align = "left",
            TitleBar:new{
                width = inner_w,
                title = info.title,
                title_shrink_font_to_fit = true,
                with_bottom_line = true,
                close_callback = function()
                    UIManager:close(self.detail_dialog)
                    self.detail_dialog = nil
                end,
            },
            VerticalSpan:new{ width = Size.padding.default },
            HorizontalGroup:new{
                align = "top",
                cover_widget,
                HorizontalSpan:new{ width = Size.padding.default },
                meta_box,
            },
            VerticalSpan:new{ width = Size.padding.default },
            synopsis_box,
            VerticalSpan:new{ width = Size.padding.default },
            buttons,
        },
    }

    self.detail_dialog = CenterContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        dialog,
    }
    meta_box.dialog = self.detail_dialog
    synopsis_box.dialog = self.detail_dialog
    UIManager:show(self.detail_dialog)
end

function WeebCentral:showChaptersMenu(info)
    local item_table = {}
    local last_map = self.settings:readSetting("last_chapter") or {}
    local last_id = last_map[info.series_id]
    local resume_idx = 1
    if last_id then
        for i, ch in ipairs(info.chapters) do
            if ch.ch_id == last_id then
                resume_idx = i
                break
            end
        end
    end

    local resume_ch = info.chapters[resume_idx]
    if resume_ch then
        local label = last_id and _("Continue Reading: ") or _("Start Reading: ")
        item_table[#item_table + 1] = {
            text = label .. resume_ch.title,
            bold = true,
            callback = function()
                self:openChapter(info, resume_ch)
            end,
        }
    end

    item_table[#item_table + 1] = {
        text = _("Series Details, Cover & Synopsis"),
        callback = function()
            self:showSeriesDetails(info)
        end,
    }

    local is_fav = self:isFavorite(info.series_id)
    item_table[#item_table + 1] = {
        text = is_fav and _("★ Saved in Favorites (tap to remove)") or _("☆ Save Series to Favorites"),
        callback = function()
            local now_fav = self:toggleFavorite(info)
            UIManager:show(InfoMessage:new{
                text = now_fav and _("Added to Favorites.") or _("Removed from Favorites."),
                timeout = 2,
            })
            self:showChaptersMenu(info)
        end,
    }

    item_table[#item_table + 1] = {
        text = _("Download Next 10 Missing Chapters (CBZ)"),
        callback = function()
            self:downloadBatch(info, 10)
        end,
    }

    item_table[#item_table + 1] = {
        text = string.format(_("Build Volume CBZ (Next 25 from %s)"), resume_ch and resume_ch.title or "Ch. 1"),
        callback = function()
            self:buildVolumeCbz(info, resume_idx, 25)
        end,
    }

    item_table[#item_table + 1] = {
        text = _("Save Downloaded CBZs to KOReader Collection"),
        callback = function()
            local count = self:addSeriesToCollection(info)
            UIManager:show(InfoMessage:new{
                text = count > 0
                    and string.format(_("Added %d CBZ(s) to Collection \"%s\"."), count, info.title)
                    or _("All downloaded CBZs are already in this Collection (or nothing downloaded yet)."),
                timeout = 3,
            })
        end,
    }

    if #info.chapters > 1 then
        local latest = info.chapters[#info.chapters]
        item_table[#item_table + 1] = {
            text = _("Latest Chapter: ") .. latest.title,
            callback = function()
                self:openChapter(info, latest)
            end,
        }
    end

    local downloaded_files = {}
    local series_dir = self.download_root .. "/" .. sanitizeFilename(info.title or info.series_id)
    if lfs.attributes(series_dir, "mode") == "directory" then
        for entry in lfs.dir(series_dir) do
            if entry ~= "." and entry ~= ".." then
                downloaded_files[entry] = true
            end
        end
    end

    for _i, ch in ipairs(info.chapters) do
        local fname = string.format("%04d_%s.cbz", ch.idx or 0, sanitizeFilename(ch.title))
        local is_dl = downloaded_files[fname] == true
        local prefix = is_dl and "✓ " or ""
        item_table[#item_table + 1] = {
            text = prefix .. ch.title,
            callback = function()
                self:openChapter(info, ch)
            end,
        }
    end

    if self.chapter_menu then
        UIManager:close(self.chapter_menu)
    end
    self.chapter_menu = Menu:new{
        title = info.title,
        item_table = item_table,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(self.chapter_menu)
end

function WeebCentral:openSeries(series_id, slug, fallback_title)
    NetworkMgr:runWhenOnline(function()
        AsyncRunner.run{
            name = "weebcentral_open_series",
            message = _("Loading series & chapters…"),
            timeout = 40,
            work = function()
                local series_url = string.format("%s/series/%s/%s", BASE_URL, series_id, slug or "series")
                local html, err = httpGet(series_url, 10, 25)
                if not html then
                    return nil, err
                end
                local ch_html, cerr = httpGet(string.format("%s/series/%s/full-chapter-list", BASE_URL, series_id), 10, 25)
                if not ch_html then
                    return nil, cerr
                end
                local info = parseSeriesPage(series_id, slug, html)
                if (info.title == slug or info.title == series_id) and fallback_title then
                    info.title = fallback_title
                end
                info.chapters = parseChapterList(ch_html)
                return info, nil
            end,
            on_done = function(ok, info, err)
                if not ok or not info then
                    UIManager:show(InfoMessage:new{ text = _("Failed to load series:\n") .. tostring(err or info), timeout = 4 })
                    return
                end
                if #info.chapters == 0 then
                    UIManager:show(InfoMessage:new{ text = _("No chapters found."), timeout = 3 })
                    return
                end
                self:addRecent(info)
                self:showChaptersMenu(info)
            end,
        }
    end)
end

function WeebCentral:openSeriesListMenu(title, cards)
    local item_table = {}
    for _i, c in ipairs(cards) do
        item_table[#item_table + 1] = {
            text = c.label or c.title or c.slug,
            title = c.title or c.slug,
            series_id = c.series_id,
            cover_url = c.cover_url,
            callback = function()
                self:openSeries(c.series_id, c.slug, c.title)
            end,
        }
    end

    if self.list_menu then
        UIManager:close(self.list_menu)
    end
    self.list_menu = CoverMenu:new{
        title = title,
        item_table = item_table,
        show_cover = (self:getViewMode() == "cover"),
        cover_loader = self:getCoverLoader(),
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(self.list_menu)
end

function WeebCentral:openFeed(title, path)
    NetworkMgr:runWhenOnline(function()
        AsyncRunner.run{
            name = "weebcentral_feed",
            message = string.format(_("Loading %s…"), title),
            timeout = 35,
            work = function()
                local html, err = httpGet(BASE_URL .. path, 10, 25)
                if not html then
                    return nil, err
                end
                return parseSearchCards(html), nil
            end,
            on_done = function(ok, cards, err)
                if not ok or not cards then
                    UIManager:show(InfoMessage:new{ text = _("Failed to load feed:\n") .. tostring(err or cards), timeout = 4 })
                    return
                end
                if #cards == 0 then
                    UIManager:show(InfoMessage:new{ text = _("No titles found."), timeout = 3 })
                    return
                end
                self:openSeriesListMenu(title, cards)
            end,
        }
    end)
end

function WeebCentral:promptSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search Manga & Manhwa"),
        input = "",
        input_hint = _("Enter title…"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local query = (dialog:getInputText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
                        UIManager:close(dialog)
                        if query == "" then return end

                        NetworkMgr:runWhenOnline(function()
                            AsyncRunner.run{
                                name = "weebcentral_search",
                                message = _("Searching WeebCentral…"),
                                timeout = 35,
                                work = function()
                                    local html, err = httpGet(BASE_URL .. "/search/data?text=" .. urlEncode(query) .. "&display_mode=Full+Display", 10, 25)
                                    if not html then
                                        return nil, err
                                    end
                                    return parseSearchCards(html), nil
                                end,
                                on_done = function(ok, cards, err)
                                    if not ok or not cards then
                                        UIManager:show(InfoMessage:new{ text = _("Search failed:\n") .. tostring(err or cards), timeout = 4 })
                                        return
                                    end
                                    if #cards == 0 then
                                        UIManager:show(InfoMessage:new{ text = _("No matching manga or manhwa found."), timeout = 3 })
                                        return
                                    end
                                    self:openSeriesListMenu(string.format(_("Results for \"%s\" (%d)"), query, #cards), cards)
                                end,
                            }
                        end)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function WeebCentral:openFavorites()
    local favs = self.settings:readSetting("favorites") or {}
    local entries = {}
    for _k, info in pairs(favs) do
        entries[#entries + 1] = info
    end
    table.sort(entries, function(a, b) return (a.added or 0) > (b.added or 0) end)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No favorites yet.\nOpen any manga/manhwa and tap 'Save Series to Favorites'."),
            timeout = 4,
        })
        return
    end
    self:openSeriesListMenu(_("Favorites"), entries)
end

function WeebCentral:openPreviouslyDownloaded()
    local dl = self.settings:readSetting("downloaded") or {}
    local entries = {}
    for _k, info in pairs(dl) do
        entries[#entries + 1] = info
    end
    table.sort(entries, function(a, b) return (a.updated or 0) > (b.updated or 0) end)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{ text = _("No downloaded series yet."), timeout = 3 })
        return
    end
    self:openSeriesListMenu(_("Previously Downloaded"), entries)
end

function WeebCentral:openHomeMenu()
    local item_table = {}

    local last = self.settings:readSetting("last_series")
    if last and last.series_id then
        item_table[#item_table + 1] = {
            text = _("Resume Last Read: ") .. (last.title or last.slug),
            title = last.title or last.slug,
            series_id = last.series_id,
            cover_url = last.cover_url,
            bold = true,
            callback = function()
                self:openSeries(last.series_id, last.slug, last.title)
            end,
        }
    end

    item_table[#item_table + 1] = {
        text = _("Search Manga & Manhwa"),
        bold = true,
        callback = function() self:promptSearch() end,
    }
    item_table[#item_table + 1] = {
        text = _("Recommended / Popular Manga"),
        callback = function()
            self:openFeed(_("Popular Manga"), "/search/data?sort=Popularity&order=Descending&included_type=Manga&display_mode=Full+Display")
        end,
    }
    item_table[#item_table + 1] = {
        text = _("Trending Manhwa & Webtoons"),
        callback = function()
            self:openFeed(_("Trending Manhwa"), "/search/data?sort=Popularity&order=Descending&included_type=Manhwa&display_mode=Full+Display")
        end,
    }
    item_table[#item_table + 1] = {
        text = _("Latest Hot Updates"),
        callback = function()
            self:openFeed(_("Latest Updates"), "/search/data?sort=Latest+Updates&order=Descending&display_mode=Full+Display")
        end,
    }
    item_table[#item_table + 1] = {
        text = _("Top All-Time (Manga & Manhwa)"),
        callback = function()
            self:openFeed(_("Top All-Time"), "/search/data?sort=Popularity&order=Descending&display_mode=Full+Display")
        end,
    }
    item_table[#item_table + 1] = {
        text = _("Favorites"),
        callback = function() self:openFavorites() end,
    }
    item_table[#item_table + 1] = {
        text = _("Previously Downloaded"),
        callback = function() self:openPreviouslyDownloaded() end,
    }
    item_table[#item_table + 1] = {
        text = (self:getViewMode() == "cover")
            and _("View Mode: Cover View (tap for List)")
            or _("View Mode: List View (tap for Cover)"),
        callback = function()
            self:toggleViewMode()
            self:openHomeMenu()
        end,
    }

    local recent = self.settings:readSetting("recent") or {}
    for _i, r in ipairs(recent) do
        item_table[#item_table + 1] = {
            text = _("Recent: ") .. (r.title or r.slug),
            title = r.title or r.slug,
            series_id = r.series_id,
            cover_url = r.cover_url,
            callback = function()
                self:openSeries(r.series_id, r.slug, r.title)
            end,
        }
    end

    if self.home_menu then
        UIManager:close(self.home_menu)
    end
    self.home_menu = CoverMenu:new{
        title = _("WeebCentral (Manga & Manhwa)"),
        item_table = item_table,
        show_cover = (self:getViewMode() == "cover"),
        cover_loader = self:getCoverLoader(),
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(self.home_menu)
end

return WeebCentral

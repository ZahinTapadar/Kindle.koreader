--[[--
LightNovel.to reader plugin for KOReader (v1.0.0).
Features:
- Cover View & List View toggle with non-blocking WebP cover loading
- Search Novels, Browse Popular, Favorites, and Previously Downloaded
- Download single chapters, Next 20 chapters, or Entire Series as EPUB
  with embedded cover + OPF metadata (author, description, genres, series)
- KOReader Collections (ReadCollection) integration
--]]--

local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local ReadCollection = require("readcollection")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local https = require("ssl.https")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local rapidjson = require("rapidjson")
local socketutil = require("socketutil")
local util = require("util")
local _ = require("gettext")

local AsyncRunner = require("async_runner")
local CoverMenu = require("cover_menu")
local EpubBuilder = require("epub_builder")

local BASE_URL = "https://lightnovel.to"
local USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

local LightNovel = WidgetContainer:extend{
    name = "lightnovel",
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

local function httpGet(url, block_timeout, total_timeout)
    local response_body = {}
    socketutil:set_timeout(block_timeout or 10, total_timeout or 30)
    local req = {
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
    local ok, code = http.request(req)
    socketutil:reset_timeout()
    if ok and tonumber(code) == 200 then
        return table.concat(response_body), nil
    end

    -- Fallback directly to ssl.https in case socket.http wrapper returned redirect/error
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

    -- Fallback directly to curl in case Cloudflare rejects LuaSec TLS fingerprint (403)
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

    logger.warn("LightNovel:httpGet failed for", url, "http:", tostring(code or ok), "https:", tostring(code2 or ok2))
    return nil, string.format("HTTP %s", tostring(code or code2 or ok))
end

local function isValidImage(data)
    if type(data) ~= "string" or #data < 16 then return false end
    -- WebP (RIFF....WEBP), JPEG (FF D8 FF), PNG (89 50 4E 47)
    if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return true end
    if data:byte(1) == 0xFF and data:byte(2) == 0xD8 and data:byte(3) == 0xFF then return true end
    if data:byte(1) == 0x89 and data:sub(2, 4) == "PNG" then return true end
    return false
end

local function extractBalancedDiv(html, start_pat)
    local s, e = html:find(start_pat)
    if not s then return nil end
    local depth = 1
    local pos = e + 1
    while depth > 0 do
        local next_open_s, next_open_e = html:find("<div[%s>]", pos)
        local next_close_s, next_close_e = html:find("</div>", pos)
        if not next_close_s then
            return html:sub(e + 1)
        end
        if next_open_s and next_open_s < next_close_s then
            depth = depth + 1
            pos = next_open_e + 1
        else
            depth = depth - 1
            if depth == 0 then
                return html:sub(e + 1, next_close_s - 1)
            end
            pos = next_close_e + 1
        end
    end
    return nil
end

local function parseNovelCards(html)
    local cards = {}
    local seen = {}
    for slug, inner in html:gmatch('<a class="ln%-ncard[^"]*" href="/novel/([^"]+)">(.-)</a>') do
        if not seen[slug] then
            seen[slug] = true
            local cover_url = inner:match('<img[^>]+src="([^"]+)"')
            if cover_url then cover_url = htmlUnescape(cover_url) end
            local title = inner:match('<img[^>]+alt="([^"]+)"')
                or inner:match('<h[234][^>]*>(.-)</h[234]>')
                or slug
            title = htmlUnescape(title:gsub("<[^>]+>", "")):gsub("^%s+", ""):gsub("%s+$", "")
            if cover_url and cover_url:sub(1, 1) == "/" then
                cover_url = BASE_URL .. cover_url
            end
            cards[#cards + 1] = {
                slug = slug,
                title = title,
                cover_url = cover_url,
            }
        end
    end
    return cards
end

local function parseNovelPage(slug, html)
    local info = {
        slug = slug,
        title = slug,
        chapters = {},
        genres = {},
    }

    local og_title = html:match('<meta[^>]+property="og:title"[^>]+content="([^"]+)"')
        or html:match('<title>(.-)</title>')
    if og_title then
        info.title = htmlUnescape(og_title:gsub("%s*[–%-|].*$", "")):gsub("^%s+", ""):gsub("%s+$", "")
    end

    info.cover_url = html:match('<meta[^>]+property="og:image"[^>]+content="([^"]+)"')
    if info.cover_url and info.cover_url:sub(1, 1) == "/" then
        info.cover_url = BASE_URL .. info.cover_url
    end

    for ld_json in html:gmatch('<script[^>]*type="application/ld%+json"[^>]*>(.-)</script>') do
        local ok, data = pcall(rapidjson.decode, ld_json)
        if ok and type(data) == "table" and type(data["@graph"]) == "table" then
            for _i, node in ipairs(data["@graph"]) do
                if type(node) == "table" and node["@type"] == "Book" then
                    if type(node.name) == "string" and node.name ~= "" then
                        info.title = node.name
                    end
                    if type(node.description) == "string" then
                        info.description = node.description
                    end
                    if type(node.inLanguage) == "string" then
                        info.language = node.language or node.inLanguage
                    end
                    if type(node.author) == "table" then
                        local first = node.author[1] or node.author
                        if type(first) == "table" and type(first.name) == "string" then
                            info.author = first.name
                        elseif type(first) == "string" then
                            info.author = first
                        end
                    end
                    if type(node.genre) == "table" then
                        info.genres = node.genre
                    elseif type(node.genre) == "string" then
                        info.genres = { node.genre }
                    end
                end
            end
        end
    end

    -- Collect known chapter titles from page
    local named = {}
    local pat = '/novel/' .. slug:gsub("([^%w])", "%%%1") .. '/(chapter%-(%d+))"><span class="ln%-nm">%d+</span><span class="ln%-ct">(.-)</span>'
    for ch_slug, num_str, ch_title in html:gmatch(pat) do
        local n = tonumber(num_str)
        if n then
            named[n] = {
                num = n,
                ch_slug = ch_slug,
                title = "Chapter " .. num_str .. ": " .. htmlUnescape(ch_title:gsub("<[^>]+>", "")),
            }
        end
    end

    local total = tonumber(html:match("Show all%s*<!%-%-%s*%-%->(%d+)<!%-%-%s*%-%->%s*chapters"))
        or tonumber(html:match("Latest%s*·%s*Ch%.%s*<!%-%-%s*%-%->(%d+)"))
        or 0
    for n, _v in pairs(named) do
        if n > total then total = n end
    end

    for n = 1, total do
        local entry = named[n]
        info.chapters[#info.chapters + 1] = {
            num = n,
            ch_slug = entry and entry.ch_slug or ("chapter-" .. tostring(n)),
            title = entry and entry.title or ("Chapter " .. tostring(n)),
        }
    end

    return info
end

local function buildChapterHtml(novel_title, ch_title, prose_html)
    return table.concat({
        "<!DOCTYPE html>\n",
        "<html lang=\"en\">\n",
        "<head>\n",
        "  <meta charset=\"utf-8\" />\n",
        "  <title>", util.htmlEscape(novel_title .. " - " .. ch_title), "</title>\n",
        "  <style>\n",
        "    body { font-family: serif; line-height: 1.5; margin: 1em; }\n",
        "    h1 { font-size: 1.3em; margin-bottom: 0.2em; }\n",
        "    .series { font-size: 0.9em; color: #555; margin-bottom: 1.2em; }\n",
        "    p { margin: 0.6em 0; text-indent: 0; }\n",
        "  </style>\n",
        "</head>\n",
        "<body>\n",
        "  <div class=\"series\">", util.htmlEscape(novel_title), "</div>\n",
        "  <h1>", util.htmlEscape(ch_title), "</h1>\n",
        "  <hr />\n",
        prose_html, "\n",
        "</body>\n",
        "</html>\n",
    })
end

local function getDefaultDownloadRoot(subdir)
    local base = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if not base or base == "" then
        base = Device:isAndroid() and "/storage/emulated/0/Books" or "/mnt/us/documents"
    end
    return base:gsub("/+$", "") .. "/" .. subdir
end

function LightNovel:init()
    self.settings_path = DataStorage:getSettingsDir() .. "/lightnovel.lua"
    self.settings = LuaSettings:open(self.settings_path)
    self.download_root = self.settings:readSetting("download_root") or getDefaultDownloadRoot("LightNovel")
    self.cover_cache_dir = DataStorage:getSettingsDir() .. "/lightnovel_covers"
    ensureDir(self.download_root)
    ensureDir(self.cover_cache_dir)

    self:onDispatcherRegisterActions()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function LightNovel:onDispatcherRegisterActions()
    Dispatcher:registerAction("lightnovel_open", {
        category = "none",
        event = "LightNovelOpen",
        title = _("LightNovel.to"),
        general = true,
    })
end

function LightNovel:onLightNovelOpen()
    self:openHomeMenu()
    return true
end

function LightNovel:addToMainMenu(menu_items)
    menu_items.lightnovel = {
        text = _("LightNovel.to"),
        sorting_hint = "search",
        callback = function()
            self:openHomeMenu()
        end,
    }
end

function LightNovel:getViewMode()
    return self.settings:readSetting("view_mode") or "cover"
end

function LightNovel:toggleViewMode()
    local next_mode = (self:getViewMode() == "cover") and "list" or "cover"
    self.settings:saveSetting("view_mode", next_mode)
    self.settings:flush()
    return next_mode
end

function LightNovel:getCoverCachePath(slug)
    return self.cover_cache_dir .. "/" .. sanitizeFilename(slug) .. ".webp"
end

function LightNovel:getCachedCover(slug)
    local path = self:getCoverCachePath(slug)
    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" and (attr.size or 0) > 0 then
        return path
    end
    return nil
end

function LightNovel:fetchCover(slug, cover_url)
    local existing = self:getCachedCover(slug)
    if existing then return existing end

    if not cover_url or cover_url == "" then
        local html = httpGet(BASE_URL .. "/novel/" .. slug, 4, 8)
        if html then
            cover_url = html:match('<meta[^>]+property="og:image"[^>]+content="([^"]+)"')
        end
    end
    if not cover_url or cover_url == "" then
        logger.warn("LightNovel:fetchCover - no cover URL for", slug)
        return nil
    end
    cover_url = htmlUnescape(cover_url)
    if cover_url:sub(1, 1) == "/" then
        cover_url = BASE_URL .. cover_url
    end

    local body, err = httpGet(cover_url, 4, 8)
    if body and isValidImage(body) then
        local path = self:getCoverCachePath(slug)
        local tmp = path .. ".part"
        local f = io.open(tmp, "wb")
        if f then
            f:write(body)
            f:close()
            os.rename(tmp, path)
            return path
        end
    else
        logger.warn("LightNovel:fetchCover - invalid or failed image for", slug, cover_url, tostring(err))
    end
    return nil
end

function LightNovel:getCoverLoader()
    local plugin = self
    return {
        getCachedCover = function(slug)
            return plugin:getCachedCover(slug)
        end,
        fetchCover = function(slug, cover_url)
            return plugin:fetchCover(slug, cover_url)
        end,
    }
end

function LightNovel:isFavorite(slug)
    local favs = self.settings:readSetting("favorites") or {}
    return favs[slug] ~= nil
end

function LightNovel:toggleFavorite(info)
    local favs = self.settings:readSetting("favorites") or {}
    if favs[info.slug] then
        favs[info.slug] = nil
        self.settings:saveSetting("favorites", favs)
        self.settings:flush()
        return false
    else
        favs[info.slug] = {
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

function LightNovel:recordDownloaded(info, extra)
    local dl = self.settings:readSetting("downloaded") or {}
    local rec = dl[info.slug] or { slug = info.slug, title = info.title, cover_url = info.cover_url }
    rec.title = info.title or rec.title
    rec.cover_url = info.cover_url or rec.cover_url
    rec.updated = os.time()
    if extra then
        for k, v in pairs(extra) do rec[k] = v end
    end
    dl[info.slug] = rec
    self.settings:saveSetting("downloaded", dl)
    self.settings:flush()
end

function LightNovel:addRecent(info)
    local recent = self.settings:readSetting("recent") or {}
    local updated = { { slug = info.slug, title = info.title, cover_url = info.cover_url } }
    for _i, r in ipairs(recent) do
        if r.slug ~= info.slug and #updated < 25 then
            updated[#updated + 1] = r
        end
    end
    self.settings:saveSetting("recent", updated)
    self.settings:saveSetting("last_novel", { slug = info.slug, title = info.title, cover_url = info.cover_url })
    self.settings:flush()
end

function LightNovel:getCompiledEpubPath(info)
    ensureDir(self.download_root)
    return self.download_root .. "/" .. sanitizeFilename(info.title or info.slug) .. ".epub"
end

function LightNovel:hasCompiledEpub(info)
    local path = self:getCompiledEpubPath(info)
    local attr = lfs.attributes(path)
    return attr ~= nil and attr.mode == "file" and (attr.size or 0) > 0, path
end

function LightNovel:getChapterPath(info, ch)
    local dir = self.download_root .. "/" .. sanitizeFilename(info.slug)
    ensureDir(dir)
    return dir .. "/" .. string.format("%04d", ch.num or 0) .. "_" .. sanitizeFilename(ch.ch_slug) .. ".html"
end

function LightNovel:isChapterDownloaded(info, ch)
    local path = self:getChapterPath(info, ch)
    local attr = lfs.attributes(path)
    return attr ~= nil and attr.mode == "file" and (attr.size or 0) > 0, path
end

function LightNovel:fetchChapterProse(info, ch)
    local url = string.format("%s/novel/%s/%s", BASE_URL, info.slug, ch.ch_slug)
    local html, err = httpGet(url)
    if not html then
        return nil, nil, err
    end
    local prose = extractBalancedDiv(html, '<div[^>]*class="ln%-prose"[^>]*>')
    if not prose or prose == "" then
        return nil, nil, _("Could not extract chapter text.")
    end
    local ch_title = html:match('<h1[^>]*>(.-)</h1>')
    if ch_title then
        ch_title = htmlUnescape(ch_title:gsub("<[^>]+>", "")):gsub("^%s+", ""):gsub("%s+$", "")
    end
    return prose, ch_title or ch.title, nil
end

function LightNovel:downloadChapter(info, ch)
    local is_dl, filepath = self:isChapterDownloaded(info, ch)
    if is_dl then return filepath, nil end

    local prose, actual_title, err = self:fetchChapterProse(info, ch)
    if not prose then
        return nil, err
    end
    local html = buildChapterHtml(info.title, actual_title or ch.title, prose)
    local f, ferr = io.open(filepath, "wb")
    if not f then
        return nil, "Cannot write file: " .. tostring(ferr)
    end
    f:write(html)
    f:close()
    self:recordDownloaded(info)
    return filepath, nil
end

function LightNovel:openFileInReader(info, filepath, ch_slug)
    if ch_slug then
        local last_map = self.settings:readSetting("last_chapter") or {}
        last_map[info.slug] = ch_slug
        self.settings:saveSetting("last_chapter", last_map)
    end
    self.settings:saveSetting("last_novel", { slug = info.slug, title = info.title, cover_url = info.cover_url })
    self.settings:flush()

    for _i, m_name in ipairs({ "chapter_menu", "list_menu", "home_menu" }) do
        if self[m_name] then
            UIManager:close(self[m_name])
            self[m_name] = nil
        end
    end
    ReaderUI:showReader(filepath)
end

function LightNovel:openChapter(info, ch)
    local is_dl, existing_path = self:isChapterDownloaded(info, ch)
    if is_dl then
        self:openFileInReader(info, existing_path, ch.ch_slug)
        return
    end

    NetworkMgr:runWhenOnline(function()
        AsyncRunner.run{
            name = "lightnovel_open_chapter",
            message = _("Downloading chapter…"),
            timeout = 40,
            work = function()
                return self:downloadChapter(info, ch)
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
                self:openFileInReader(info, filepath, ch.ch_slug)
            end,
        }
    end)
end

function LightNovel:addNovelToCollection(info)
    local coll_name = info.title or info.slug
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
    local has_epub, epub_path = self:hasCompiledEpub(info)
    if has_epub and not ReadCollection:isFileInCollection(epub_path, coll_name) then
        ReadCollection:addItem(epub_path, coll_name)
        added = added + 1
    end
    for _i, ch in ipairs(info.chapters) do
        local is_dl, path = self:isChapterDownloaded(info, ch)
        if is_dl and not ReadCollection:isFileInCollection(path, coll_name) then
            ReadCollection:addItem(path, coll_name)
            added = added + 1
        end
    end
    if added > 0 and ReadCollection.write then
        ReadCollection:write()
    end
    return added
end

function LightNovel:downloadBatch(info, max_count)
    NetworkMgr:runWhenOnline(function()
        local missing = {}
        for _i, ch in ipairs(info.chapters) do
            local is_dl = self:isChapterDownloaded(info, ch)
            if not is_dl then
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

        for _i, ch in ipairs(missing) do
            local fp = self:downloadChapter(info, ch)
            if fp then ok_count = ok_count + 1 end
        end

        UIManager:close(progress)
        UIManager:show(InfoMessage:new{
            text = string.format(_("Downloaded %d / %d chapters."), ok_count, #missing),
            timeout = 4,
        })
        self:showChaptersMenu(info)
    end)
end

function LightNovel:downloadEntireSeriesAsEpub(info)
    NetworkMgr:runWhenOnline(function()
        local total = #info.chapters
        if total == 0 then return end

        local progress = InfoMessage:new{
            text = string.format(_("Downloading %d chapters for EPUB…"), total),
        }
        UIManager:show(progress)
        UIManager:forceRePaint()

        local epub_chapters = {}
        for idx, ch in ipairs(info.chapters) do
            local fp = self:downloadChapter(info, ch)
            if fp then
                local f = io.open(fp, "rb")
                if f then
                    local raw = f:read("*a")
                    f:close()
                    local body = raw:match("<hr%s*/>%s*(.-)%s*</body>") or raw
                    local actual_title = raw:match("<h1>(.-)</h1>")
                    epub_chapters[#epub_chapters + 1] = {
                        title = actual_title and htmlUnescape(actual_title) or ch.title,
                        html = body,
                    }
                end
            end
            if idx % 20 == 0 then
                UIManager:close(progress)
                progress = InfoMessage:new{
                    text = string.format(_("Downloaded %d / %d chapters…"), idx, total),
                }
                UIManager:show(progress)
                UIManager:forceRePaint()
            end
        end

        local cover_path = self:fetchCover(info.slug, info.cover_url)
        local cover_data
        if cover_path then
            local cf = io.open(cover_path, "rb")
            if cf then
                cover_data = cf:read("*a")
                cf:close()
            end
        end

        local epub_path = self:getCompiledEpubPath(info)
        local ok, berr = EpubBuilder.buildEpub(epub_path, {
            title = info.title,
            author = info.author or "LightNovel.to",
            description = info.description,
            subjects = info.genres,
            language = info.language or "en",
            series = info.title,
            cover_data = cover_data,
            cover_ext = "webp",
            cover_mime = "image/webp",
            chapters = epub_chapters,
        })
        UIManager:close(progress)

        if not ok then
            UIManager:show(InfoMessage:new{ text = _("Failed to build EPUB:\n") .. tostring(berr), timeout = 5 })
            return
        end

        self:recordDownloaded(info, { epub_path = epub_path, chapter_count = #epub_chapters })
        self:addNovelToCollection(info)

        UIManager:show(ConfirmBox:new{
            text = string.format(_("Built %s.epub (%d chapters) with cover & metadata!\n\nOpen it now?"),
                sanitizeFilename(info.title), #epub_chapters),
            ok_text = _("Read EPUB"),
            cancel_text = _("Stay Here"),
            ok_callback = function()
                self:openFileInReader(info, epub_path, nil)
            end,
            cancel_callback = function()
                self:showChaptersMenu(info)
            end,
        })
    end)
end

function LightNovel:showChaptersMenu(info)
    local item_table = {}
    local last_map = self.settings:readSetting("last_chapter") or {}
    local last_slug = last_map[info.slug]
    local resume_ch = info.chapters[1]
    if last_slug then
        for _i, ch in ipairs(info.chapters) do
            if ch.ch_slug == last_slug then
                resume_ch = ch
                break
            end
        end
    end

    local has_epub, epub_path = self:hasCompiledEpub(info)
    if has_epub then
        item_table[#item_table + 1] = {
            text = _("Read Compiled Series EPUB"),
            bold = true,
            callback = function()
                self:openFileInReader(info, epub_path, nil)
            end,
        }
    end

    if resume_ch then
        local label = last_slug and _("Continue Reading: ") or _("Start Reading: ")
        item_table[#item_table + 1] = {
            text = label .. resume_ch.title,
            bold = not has_epub,
            callback = function()
                self:openChapter(info, resume_ch)
            end,
        }
    end

    local is_fav = self:isFavorite(info.slug)
    item_table[#item_table + 1] = {
        text = is_fav and _("★ Saved in Favorites (tap to remove)") or _("☆ Save Novel to Favorites"),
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
        text = string.format(_("Download Entire Series as EPUB with Cover (%d ch)"), #info.chapters),
        callback = function()
            self:downloadEntireSeriesAsEpub(info)
        end,
    }

    item_table[#item_table + 1] = {
        text = _("Download Next 20 Missing Chapters"),
        callback = function()
            self:downloadBatch(info, 20)
        end,
    }

    item_table[#item_table + 1] = {
        text = _("Save Downloaded Files to KOReader Collection"),
        callback = function()
            local count = self:addNovelToCollection(info)
            UIManager:show(InfoMessage:new{
                text = count > 0
                    and string.format(_("Added %d item(s) to Collection \"%s\"."), count, info.title)
                    or _("All downloaded items are already in this Collection (or nothing downloaded yet)."),
                timeout = 3,
            })
        end,
    }

    local downloaded_files = {}
    local novel_dir = self.download_root .. "/" .. sanitizeFilename(info.slug)
    if lfs.attributes(novel_dir, "mode") == "directory" then
        for entry in lfs.dir(novel_dir) do
            if entry ~= "." and entry ~= ".." then
                downloaded_files[entry] = true
            end
        end
    end

    for _i, ch in ipairs(info.chapters) do
        local fname = string.format("%04d", ch.num or 0) .. "_" .. sanitizeFilename(ch.ch_slug) .. ".html"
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

function LightNovel:openNovel(slug)
    NetworkMgr:runWhenOnline(function()
        AsyncRunner.run{
            name = "lightnovel_open_novel",
            message = _("Loading novel…"),
            timeout = 35,
            work = function()
                local html, err = httpGet(BASE_URL .. "/novel/" .. slug, 10, 30)
                if not html then
                    return nil, err
                end
                return parseNovelPage(slug, html), nil
            end,
            on_done = function(ok, info, err)
                if not ok or not info then
                    UIManager:show(InfoMessage:new{
                        text = _("Failed to load novel:\n") .. tostring(err or info),
                        timeout = 4,
                    })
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

function LightNovel:openNovelListMenu(title, cards)
    local item_table = {}
    for _i, card in ipairs(cards) do
        item_table[#item_table + 1] = {
            text = card.label or card.title or card.slug,
            title = card.title or card.slug,
            slug = card.slug,
            cover_url = card.cover_url,
            callback = function()
                self:openNovel(card.slug)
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

function LightNovel:promptSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search LightNovel.to"),
        input = "",
        input_hint = _("Enter novel title…"),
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
                                name = "lightnovel_search",
                                message = _("Searching LightNovel.to…"),
                                timeout = 30,
                                work = function()
                                    local html, err = httpGet(BASE_URL .. "/novels?q=" .. urlEncode(query), 10, 25)
                                    if not html then
                                        return nil, err
                                    end
                                    return parseNovelCards(html), nil
                                end,
                                on_done = function(ok, cards, err)
                                    if not ok or not cards then
                                        UIManager:show(InfoMessage:new{ text = _("Search failed:\n") .. tostring(err or cards), timeout = 4 })
                                        return
                                    end
                                    if #cards == 0 then
                                        UIManager:show(InfoMessage:new{ text = _("No matching novels found."), timeout = 3 })
                                        return
                                    end
                                    self:openNovelListMenu(string.format(_("Results for \"%s\" (%d)"), query, #cards), cards)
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

function LightNovel:openPopular()
    NetworkMgr:runWhenOnline(function()
        AsyncRunner.run{
            name = "lightnovel_popular",
            message = _("Loading LightNovel.to…"),
            timeout = 30,
            work = function()
                local html, err = httpGet(BASE_URL .. "/", 10, 25)
                if not html then
                    return nil, err
                end
                return parseNovelCards(html), nil
            end,
            on_done = function(ok, cards, err)
                if not ok or not cards then
                    UIManager:show(InfoMessage:new{ text = _("Failed to load:\n") .. tostring(err or cards), timeout = 4 })
                    return
                end
                if #cards == 0 then
                    UIManager:show(InfoMessage:new{ text = _("No novels found on homepage."), timeout = 3 })
                    return
                end
                self:openNovelListMenu(_("Browse Popular / Home"), cards)
            end,
        }
    end)
end

function LightNovel:openFavorites()
    local favs = self.settings:readSetting("favorites") or {}
    local entries = {}
    for _k, info in pairs(favs) do
        entries[#entries + 1] = info
    end
    table.sort(entries, function(a, b) return (a.added or 0) > (b.added or 0) end)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No favorites yet.\nOpen any novel and tap 'Save Novel to Favorites'."),
            timeout = 4,
        })
        return
    end
    self:openNovelListMenu(_("Favorites"), entries)
end

function LightNovel:openPreviouslyDownloaded()
    local dl = self.settings:readSetting("downloaded") or {}
    local entries = {}
    for _k, info in pairs(dl) do
        local has_epub = self:hasCompiledEpub(info)
        entries[#entries + 1] = {
            slug = info.slug,
            title = info.title,
            cover_url = info.cover_url,
            label = (info.title or info.slug) .. (has_epub and " [EPUB Ready]" or ""),
            updated = info.updated or 0,
        }
    end
    table.sort(entries, function(a, b) return (a.updated or 0) > (b.updated or 0) end)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{ text = _("No downloaded novels yet."), timeout = 3 })
        return
    end
    self:openNovelListMenu(_("Previously Downloaded"), entries)
end

function LightNovel:openHomeMenu()
    local item_table = {}

    local last = self.settings:readSetting("last_novel")
    if last and last.slug then
        item_table[#item_table + 1] = {
            text = _("Resume Last Novel: ") .. (last.title or last.slug),
            title = last.title or last.slug,
            slug = last.slug,
            cover_url = last.cover_url,
            bold = true,
            callback = function()
                self:openNovel(last.slug)
            end,
        }
    end

    item_table[#item_table + 1] = {
        text = _("Search Novels"),
        bold = true,
        callback = function() self:promptSearch() end,
    }
    item_table[#item_table + 1] = {
        text = _("Browse Popular / Home"),
        callback = function() self:openPopular() end,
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
            slug = r.slug,
            cover_url = r.cover_url,
            callback = function()
                self:openNovel(r.slug)
            end,
        }
    end

    if self.home_menu then
        UIManager:close(self.home_menu)
    end
    self.home_menu = CoverMenu:new{
        title = _("LightNovel.to"),
        item_table = item_table,
        show_cover = (self:getViewMode() == "cover"),
        cover_loader = self:getCoverLoader(),
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(self.home_menu)
end

return LightNovel

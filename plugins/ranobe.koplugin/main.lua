--[[--
Ranobe (staging.ranobe.app) Light Novel browser & EPUB downloader for KOReader.
Features:
- Cover View & List View toggle with non-blocking cover loading (CoverMenu + AsyncRunner)
- Search, Paginated Browse (sort by Newest Release, Recently Added, Title, Author),
  Genre & Status filters, Recently Updated, Account Continue Reading, Favorites,
  and Previously Downloaded
- Streams official EPUB volumes directly to disk (no Lua heap blowups on large files)
- Integrates with KOReader Collections, BookMetadataChanged, and FileManager refresh
--]]--

local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local ReadCollection = require("readcollection")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local AsyncRunner = require("async_runner")
local CoverMenu = require("cover_menu")
local RanobeApi = require("ranobe_api")

local Ranobe = WidgetContainer:extend{
    name = "ranobe",
    is_doc_only = false,
}

local DEFAULT_GENRES = {
    "action", "adventure", "boys love", "comedy", "drama", "ecchi", "fantasy",
    "girls love", "horror", "magic", "mystery", "romance", "sci-fi",
    "slice of life", "steampunk", "supernatural", "thriller",
}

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

local function formatBytes(bytes)
    local n = tonumber(bytes)
    if not n or n <= 0 then return nil end
    if n >= 1024 * 1024 then
        return string.format("%.1f MB", n / (1024 * 1024))
    elseif n >= 1024 then
        return string.format("%.0f KB", n / 1024)
    end
    return string.format("%d B", n)
end

local function getDefaultDownloadRoot(subdir)
    local base = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if not base or base == "" then
        base = Device:isAndroid() and "/storage/emulated/0/Books" or "/mnt/us/documents"
    end
    return base:gsub("/+$", "") .. "/" .. subdir
end

local function notifyLibraryUpdated(filepath, series_title, volume_num)
    UIManager:nextTick(function()
        if filepath and util.fileExists(filepath) and series_title and series_title ~= "" then
            local BIM = package.loaded["bookinfomanager"]
            if BIM and BIM.getBookInfo and BIM.setBookInfoProperties then
                pcall(function()
                    local info = BIM:getBookInfo(filepath)
                    if info and (not info.series or info.series == "") then
                        local props = { series = series_title }
                        if tonumber(volume_num) then
                            props.series_index = tonumber(volume_num)
                        end
                        BIM:setBookInfoProperties(filepath, props)
                    end
                end)
            end
        end

        pcall(UIManager.broadcastEvent, UIManager, Event:new("BookMetadataChanged", "ranobe"))

        local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
        if ok_fm and FileManager and FileManager.instance then
            FileManager.instance:onRefresh()
            UIManager:setDirty(FileManager.instance, "ui")
        end
    end)
end

function Ranobe:init()
    self.settings_path = DataStorage:getSettingsDir() .. "/ranobe.lua"
    self.settings = LuaSettings:open(self.settings_path)
    self.download_root = self.settings:readSetting("download_root") or getDefaultDownloadRoot("Ranobe")
    self.cover_cache_dir = DataStorage:getSettingsDir() .. "/ranobe_covers"
    ensureDir(self.download_root)
    ensureDir(self.cover_cache_dir)

    self:onDispatcherRegisterActions()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function Ranobe:onDispatcherRegisterActions()
    Dispatcher:registerAction("ranobe_open", {
        category = "none",
        event = "RanobeOpen",
        title = _("Ranobe"),
        general = true,
    })
end

function Ranobe:onRanobeOpen()
    self:openHomeMenu()
    return true
end

function Ranobe:addToMainMenu(menu_items)
    menu_items.ranobe = {
        text = _("Ranobe"),
        sorting_hint = "search",
        callback = function()
            self:openHomeMenu()
        end,
    }
end

function Ranobe:getSessionToken()
    local saved = RanobeApi.normalizeToken(self.settings:readSetting("session_token"))
    if saved then return saved end
    local ok, creds = pcall(require, "ranobe_credentials")
    if ok and type(creds) == "table" then
        return RanobeApi.normalizeToken(creds.session_token)
    end
    return nil
end

function Ranobe:saveSessionToken(raw)
    local tok = RanobeApi.normalizeToken(raw)
    self.settings:saveSetting("session_token", tok)
    self.settings:flush()
    return tok
end

function Ranobe:promptSetSessionToken(on_saved)
    local current = self:getSessionToken() or ""
    local dialog
    dialog = InputDialog:new{
        title = _("Ranobe Session Cookie"),
        input = current,
        input_hint = _("Paste __Secure-better-auth.session_token value"),
        description = _("Sign in at https://staging.ranobe.app/auth in a browser, then copy the '__Secure-better-auth.session_token' cookie value."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Clear"),
                    callback = function()
                        UIManager:close(dialog)
                        self:saveSessionToken(nil)
                        UIManager:show(InfoMessage:new{ text = _("Session cookie cleared."), timeout = 2 })
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local val = dialog:getInputText()
                        UIManager:close(dialog)
                        local saved = self:saveSessionToken(val)
                        if not saved then
                            UIManager:show(InfoMessage:new{ text = _("No valid token entered."), timeout = 3 })
                            return
                        end
                        UIManager:show(InfoMessage:new{ text = _("Session cookie saved."), timeout = 2 })
                        if type(on_saved) == "function" then
                            on_saved(saved)
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Ranobe:withToken(fn)
    local token = self:getSessionToken()
    if token then
        fn(token)
        return
    end
    self:promptSetSessionToken(function(new_tok)
        fn(new_tok)
    end)
end

function Ranobe:handleApiError(err)
    local msg = tostring(err or "Unknown error")
    if msg:find("AUTH_REQUIRED", 1, true) then
        UIManager:show(ConfirmBox:new{
            text = _("Ranobe session cookie is missing or expired.\n\nWould you like to paste a new session cookie now?"),
            ok_text = _("Set Cookie"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                self:promptSetSessionToken()
            end,
        })
        return
    end
    UIManager:show(InfoMessage:new{
        text = _("Ranobe request failed:\n") .. msg,
        timeout = 4,
    })
end

function Ranobe:getViewMode()
    return self.settings:readSetting("view_mode") or "cover"
end

function Ranobe:toggleViewMode()
    local next_mode = (self:getViewMode() == "cover") and "list" or "cover"
    self.settings:saveSetting("view_mode", next_mode)
    self.settings:flush()
    return next_mode
end

function Ranobe:getCoverCachePath(novel_id)
    return self.cover_cache_dir .. "/" .. sanitizeFilename(novel_id) .. ".img"
end

function Ranobe:getCachedCover(novel_id)
    local path = self:getCoverCachePath(novel_id)
    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" and (attr.size or 0) > 0 then
        return path
    end
    return nil
end

function Ranobe:fetchCover(novel_id, cover_url)
    local existing = self:getCachedCover(novel_id)
    if existing then return existing end

    local url = RanobeApi.normalizeCoverUrl(cover_url)
    if not url then return nil end

    local token = self:getSessionToken()
    local body, err = RanobeApi.httpGet(url, token, 6, 12, "image/*,*/*")
    if body and RanobeApi.isValidImage(body) then
        local path = self:getCoverCachePath(novel_id)
        local tmp = path .. ".part"
        local f = io.open(tmp, "wb")
        if f then
            f:write(body)
            f:close()
            os.remove(path)
            os.rename(tmp, path)
            return path
        end
    else
        logger.dbg("Ranobe:fetchCover failed:", novel_id, url, tostring(err))
    end
    return nil
end

function Ranobe:getCoverLoader()
    local plugin = self
    return {
        getCachedCover = function(novel_id)
            return plugin:getCachedCover(novel_id)
        end,
        fetchCover = function(novel_id, cover_url)
            return plugin:fetchCover(novel_id, cover_url)
        end,
    }
end

function Ranobe:isFavorite(novel_id)
    local favs = self.settings:readSetting("favorites") or {}
    return favs[novel_id] ~= nil
end

function Ranobe:toggleFavorite(novel)
    local favs = self.settings:readSetting("favorites") or {}
    if favs[novel.id] then
        favs[novel.id] = nil
        self.settings:saveSetting("favorites", favs)
        self.settings:flush()
        return false
    else
        favs[novel.id] = {
            id = novel.id,
            title = novel.title,
            author = novel.author,
            cover_url = novel.cover_url,
            added = os.time(),
        }
        self.settings:saveSetting("favorites", favs)
        self.settings:flush()
        return true
    end
end

function Ranobe:addRecent(novel)
    if not novel or not novel.id then return end
    self.settings:saveSetting("last_novel", {
        id = novel.id,
        title = novel.title,
        author = novel.author,
        cover_url = novel.cover_url,
    })
    local recent = self.settings:readSetting("recent") or {}
    local out = {
        {
            id = novel.id,
            title = novel.title,
            author = novel.author,
            cover_url = novel.cover_url,
            ts = os.time(),
        },
    }
    for _i, r in ipairs(recent) do
        if r.id ~= novel.id and #out < 15 then
            out[#out + 1] = r
        end
    end
    self.settings:saveSetting("recent", out)
    self.settings:flush()
end

function Ranobe:getSeriesDir(novel)
    local folder = sanitizeFilename(novel.title or novel.id or "Unknown")
    if folder == "" then folder = sanitizeFilename(novel.id or "Unknown") end
    return self.download_root .. "/" .. folder
end

function Ranobe:getVolumeFilePath(novel, vol)
    local fname = vol.epubFilename
    if type(fname) ~= "string" or fname == "" then
        local num = vol.volumeNumber and string.format("%02d", tonumber(vol.volumeNumber) or 0) or "00"
        fname = string.format("%s - Vol %s.epub", novel.title or "Novel", num)
    end
    fname = sanitizeFilename(fname)
    if not fname:lower():match("%.epub$") then
        fname = fname .. ".epub"
    end
    return self:getSeriesDir(novel) .. "/" .. fname
end

function Ranobe:recordDownloaded(novel, vol, filepath)
    local dl = self.settings:readSetting("downloaded") or {}
    local rec = dl[novel.id] or {
        id = novel.id,
        title = novel.title,
        author = novel.author,
        cover_url = novel.cover_url,
    }
    rec.title = novel.title or rec.title
    rec.author = novel.author or rec.author
    rec.cover_url = novel.cover_url or rec.cover_url
    rec.updated = os.time()
    rec.volumes = rec.volumes or {}
    if vol and vol.id then
        rec.volumes[vol.id] = {
            title = vol.title,
            volumeNumber = vol.volumeNumber,
            filepath = filepath,
        }
    end
    dl[novel.id] = rec
    self.settings:saveSetting("downloaded", dl)
    self.settings:flush()
end

function Ranobe:addSeriesToCollection(novel, volumes)
    local coll_name = novel.title or novel.id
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
    for _i, vol in ipairs(volumes or {}) do
        local fp = self:getVolumeFilePath(novel, vol)
        if util.fileExists(fp) and not ReadCollection:isFileInCollection(fp, coll_name) then
            ReadCollection:addItem(fp, coll_name)
            added = added + 1
        end
    end
    if added > 0 and ReadCollection.write then
        ReadCollection:write()
    end
    return added
end

function Ranobe:openFileInReader(novel, vol, filepath)
    self.settings:saveSetting("last_volume_" .. novel.id, vol.id)
    self.settings:flush()
    if self.volumes_menu then UIManager:close(self.volumes_menu) end
    if self.list_menu then UIManager:close(self.list_menu) end
    if self.home_menu then UIManager:close(self.home_menu) end
    if ReaderUI.instance then
        ReaderUI.instance:switchDocument(filepath)
    else
        ReaderUI:showReader(filepath)
    end
end

function Ranobe:downloadAndOpenVolume(novel, volumes, vol)
    local filepath = self:getVolumeFilePath(novel, vol)
    if util.fileExists(filepath) then
        self:openFileInReader(novel, vol, filepath)
        return
    end

    self:withToken(function(token)
        NetworkMgr:runWhenOnline(function()
            ensureDir(self:getSeriesDir(novel))
            local size_hint = formatBytes(vol.fileSize)
            local label = vol.title or ("Volume " .. tostring(vol.volumeNumber or "?"))
            local msg = size_hint
                and string.format(_("Downloading %s (%s)…"), label, size_hint)
                or string.format(_("Downloading %s…"), label)

            AsyncRunner.run{
                name = "ranobe_download_epub",
                message = msg,
                timeout = 240,
                work = function()
                    return RanobeApi.downloadEpub(vol.id, filepath, token)
                end,
                on_done = function(ok, res, err)
                    if not ok or not res then
                        self:handleApiError(err or res)
                        return
                    end
                    self:recordDownloaded(novel, vol, filepath)
                    notifyLibraryUpdated(filepath, novel.title, vol.volumeNumber)

                    local coll_name = novel.title or novel.id
                    if ReadCollection.coll and ReadCollection.coll[coll_name] then
                        self:addSeriesToCollection(novel, { vol })
                    end

                    UIManager:show(ConfirmBox:new{
                        text = string.format(_("Downloaded:\n%s\n\nOpen it now?"), label),
                        ok_text = _("Read EPUB"),
                        cancel_text = _("Stay Here"),
                        ok_callback = function()
                            self:openFileInReader(novel, vol, filepath)
                        end,
                        cancel_callback = function()
                            self:showVolumesMenu(novel, volumes)
                        end,
                    })
                end,
            }
        end)
    end)
end

function Ranobe:downloadAllMissingVolumes(novel, volumes)
    local missing = {}
    for _i, vol in ipairs(volumes or {}) do
        if not util.fileExists(self:getVolumeFilePath(novel, vol)) then
            missing[#missing + 1] = vol
        end
    end
    if #missing == 0 then
        UIManager:show(InfoMessage:new{ text = _("All volumes are already downloaded."), timeout = 3 })
        return
    end

    self:withToken(function(token)
        NetworkMgr:runWhenOnline(function()
            ensureDir(self:getSeriesDir(novel))
            local total = #missing
            local idx = 1
            local ok_count = 0

            local function step()
                if idx > total then
                    UIManager:show(InfoMessage:new{
                        text = string.format(_("Downloaded %d / %d volume(s)."), ok_count, total),
                        timeout = 4,
                    })
                    self:showVolumesMenu(novel, volumes)
                    return
                end
                local vol = missing[idx]
                local fp = self:getVolumeFilePath(novel, vol)
                local vtitle = vol.title or ("Volume " .. tostring(vol.volumeNumber or idx))
                AsyncRunner.run{
                    name = "ranobe_batch_vol",
                    message = string.format(_("Downloading %d/%d:\n%s"), idx, total, vtitle),
                    timeout = 240,
                    work = function()
                        return RanobeApi.downloadEpub(vol.id, fp, token)
                    end,
                    on_done = function(ok, res, err)
                        if ok and res then
                            ok_count = ok_count + 1
                            self:recordDownloaded(novel, vol, fp)
                            notifyLibraryUpdated(fp, novel.title, vol.volumeNumber)
                        elseif tostring(err or res):find("AUTH_REQUIRED", 1, true) then
                            self:handleApiError(err or res)
                            return
                        end
                        idx = idx + 1
                        step()
                    end,
                }
            end
            step()
        end)
    end)
end

function Ranobe:showVolumesMenu(novel, volumes)
    local item_table = {}

    local missing_count = 0
    local dl_count = 0
    for _i, vol in ipairs(volumes or {}) do
        if util.fileExists(self:getVolumeFilePath(novel, vol)) then
            dl_count = dl_count + 1
        else
            missing_count = missing_count + 1
        end
    end

    local info_parts = {}
    if novel.author and novel.author ~= "" then info_parts[#info_parts + 1] = novel.author end
    if novel.status and novel.status ~= "" then info_parts[#info_parts + 1] = novel.status end
    info_parts[#info_parts + 1] = string.format(_("%d/%d downloaded"), dl_count, #(volumes or {}))

    item_table[#item_table + 1] = {
        text = _("Series Info: ") .. table.concat(info_parts, " · "),
        callback = function()
            local lines = { novel.title or "" }
            if novel.author and novel.author ~= "" then
                lines[#lines + 1] = _("Author: ") .. novel.author
            end
            if novel.status and novel.status ~= "" then
                lines[#lines + 1] = _("Status: ") .. novel.status
            end
            if type(novel.genres) == "table" and #novel.genres > 0 then
                lines[#lines + 1] = _("Genres: ") .. table.concat(novel.genres, ", ")
            end
            if novel.description and novel.description ~= "" then
                lines[#lines + 1] = ""
                lines[#lines + 1] = novel.description
            end
            UIManager:show(InfoMessage:new{ text = table.concat(lines, "\n") })
        end,
    }

    local last_vol_id = self.settings:readSetting("last_volume_" .. novel.id)
    if last_vol_id then
        for _i, vol in ipairs(volumes or {}) do
            if vol.id == last_vol_id then
                local vlabel = vol.title or ("Volume " .. tostring(vol.volumeNumber or "?"))
                item_table[#item_table + 1] = {
                    text = _("Continue: ") .. vlabel,
                    bold = true,
                    callback = function()
                        self:downloadAndOpenVolume(novel, volumes, vol)
                    end,
                }
                break
            end
        end
    end

    local is_fav = self:isFavorite(novel.id)
    item_table[#item_table + 1] = {
        text = is_fav and _("★ Saved in Favorites (tap to remove)") or _("☆ Save Series to Favorites"),
        callback = function()
            local now_fav = self:toggleFavorite(novel)
            UIManager:show(InfoMessage:new{
                text = now_fav and _("Added to Favorites.") or _("Removed from Favorites."),
                timeout = 2,
            })
            self:showVolumesMenu(novel, volumes)
        end,
    }

    if missing_count > 0 then
        item_table[#item_table + 1] = {
            text = string.format(_("Download All Missing Volumes (%d)"), missing_count),
            callback = function()
                self:downloadAllMissingVolumes(novel, volumes)
            end,
        }
    end

    if dl_count > 0 then
        item_table[#item_table + 1] = {
            text = _("Save Downloaded Volumes to KOReader Collection"),
            callback = function()
                local added = self:addSeriesToCollection(novel, volumes)
                UIManager:show(InfoMessage:new{
                    text = added > 0
                        and string.format(_("Added %d volume(s) to Collection \"%s\"."), added, novel.title)
                        or _("All downloaded volumes are already in this Collection."),
                    timeout = 3,
                })
            end,
        }
    end

    for _i, vol in ipairs(volumes or {}) do
        local fp = self:getVolumeFilePath(novel, vol)
        local is_dl = util.fileExists(fp)
        local prefix = is_dl and "✓ " or ""
        local num_lbl = vol.volumeNumber and string.format("Vol. %s", tostring(vol.volumeNumber)) or "Vol."
        local vtitle = vol.title and vol.title ~= "" and vol.title or num_lbl
        local sz = formatBytes(vol.fileSize)
        local suffix = sz and (" (" .. sz .. ")") or ""
        local cover_url = RanobeApi.normalizeCoverUrl(vol.coverImage) or novel.cover_url
        item_table[#item_table + 1] = {
            text = prefix .. num_lbl .. " — " .. vtitle .. suffix,
            id = vol.id,
            title = vtitle,
            cover_url = cover_url,
            callback = function()
                self:downloadAndOpenVolume(novel, volumes, vol)
            end,
        }
    end

    if self.volumes_menu then
        UIManager:close(self.volumes_menu)
    end
    self.volumes_menu = CoverMenu:new{
        title = novel.title or _("Volumes"),
        item_table = item_table,
        show_cover = (self:getViewMode() == "cover"),
        cover_loader = self:getCoverLoader(),
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(self.volumes_menu)
end

function Ranobe:openNovel(novel_id, fallback_cover_url)
    self:withToken(function(token)
        NetworkMgr:runWhenOnline(function()
            AsyncRunner.run{
                name = "ranobe_open_novel",
                message = _("Loading Ranobe series…"),
                timeout = 35,
                work = function()
                    return RanobeApi.getNovel(token, novel_id)
                end,
                on_done = function(ok, data, err)
                    if not ok or not data then
                        self:handleApiError(err or data)
                        return
                    end
                    local raw_novel = data.novel or data
                    local volumes = data.volumes or {}
                    table.sort(volumes, function(a, b)
                        local na = tonumber(a.volumeNumber) or 9999
                        local nb = tonumber(b.volumeNumber) or 9999
                        if na ~= nb then return na < nb end
                        return tostring(a.title or "") < tostring(b.title or "")
                    end)
                    local first_cover = fallback_cover_url
                    if not first_cover and volumes[1] then
                        first_cover = RanobeApi.normalizeCoverUrl(volumes[1].coverImage)
                    end
                    local novel = {
                        id = raw_novel.id or novel_id,
                        title = raw_novel.title or novel_id,
                        author = raw_novel.author or "",
                        status = raw_novel.status or "",
                        genres = raw_novel.genres or {},
                        description = raw_novel.description or "",
                        cover_url = first_cover,
                    }
                    if #volumes == 0 then
                        UIManager:show(InfoMessage:new{ text = _("No EPUB volumes found for this series."), timeout = 3 })
                        return
                    end
                    self:addRecent(novel)
                    self:showVolumesMenu(novel, volumes)
                end,
            }
        end)
    end)
end

function Ranobe:openNovelListMenu(title, items, nav_opts)
    local item_table = {}
    if nav_opts and nav_opts.prev_cb then
        item_table[#item_table + 1] = {
            text = "◀ " .. _("Previous Server Page"),
            bold = true,
            callback = nav_opts.prev_cb,
        }
    end
    for _i, entry in ipairs(items) do
        local sub = entry.author and entry.author ~= "" and (" — " .. entry.author) or ""
        item_table[#item_table + 1] = {
            text = (entry.label or entry.title or entry.id) .. sub,
            id = entry.id,
            title = entry.title or entry.id,
            cover_url = RanobeApi.normalizeCoverUrl(entry.cover_url or entry.coverImage),
            callback = function()
                self:openNovel(entry.id, RanobeApi.normalizeCoverUrl(entry.cover_url or entry.coverImage))
            end,
        }
    end
    if nav_opts and nav_opts.next_cb then
        item_table[#item_table + 1] = {
            text = _("Next Server Page") .. " ▶",
            bold = true,
            callback = nav_opts.next_cb,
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

function Ranobe:runBrowse(opts)
    opts = opts or {}
    local page = opts.page or 1
    local sort_by = opts.sort_by or "dateReleased"
    local descending = opts.descending ~= false
    local title_prefix = opts.title_prefix or _("Browse Ranobe")

    self:withToken(function(token)
        NetworkMgr:runWhenOnline(function()
            AsyncRunner.run{
                name = "ranobe_browse",
                message = _("Loading Ranobe catalog…"),
                timeout = 35,
                work = function()
                    return RanobeApi.getBrowse(token, opts)
                end,
                on_done = function(ok, res, err)
                    if not ok or not res then
                        self:handleApiError(err or res)
                        return
                    end
                    local rows = res.data or {}
                    if #rows == 0 then
                        UIManager:show(InfoMessage:new{ text = _("No matching light novels found."), timeout = 3 })
                        return
                    end
                    local cur = tonumber(res.current_page) or page
                    local last = tonumber(res.last_page) or cur
                    local total = tonumber(res.total) or #rows
                    if res.filters and type(res.filters.genres) == "table" and #res.filters.genres > 0 then
                        self._cached_genres = res.filters.genres
                    end
                    local nav = {}
                    if cur > 1 then
                        nav.prev_cb = function()
                            local next_opts = {}
                            for k, v in pairs(opts) do next_opts[k] = v end
                            next_opts.page = cur - 1
                            self:runBrowse(next_opts)
                        end
                    end
                    if cur < last then
                        nav.next_cb = function()
                            local next_opts = {}
                            for k, v in pairs(opts) do next_opts[k] = v end
                            next_opts.page = cur + 1
                            self:runBrowse(next_opts)
                        end
                    end
                    local title = string.format("%s (%d/%d · %d)", title_prefix, cur, last, total)
                    self:openNovelListMenu(title, rows, nav)
                end,
            }
        end)
    end)
end

function Ranobe:promptSearch()
    local dialog
    dialog = InputDialog:new{
        title = _("Search Ranobe"),
        input = "",
        input_hint = _("Title, romaji, or keyword…"),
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
                        self:runBrowse{
                            search = query,
                            page = 1,
                            per_page = 24,
                            sort_by = "dateReleased",
                            descending = true,
                            title_prefix = string.format(_("Search: %s"), query),
                        }
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Ranobe:openBrowseMenu()
    local item_table = {
        {
            text = _("Newest Releases"),
            callback = function()
                self:runBrowse{ sort_by = "dateReleased", descending = true, title_prefix = _("Newest Releases") }
            end,
        },
        {
            text = _("Recently Added"),
            callback = function()
                self:runBrowse{ sort_by = "dateAdded", descending = true, title_prefix = _("Recently Added") }
            end,
        },
        {
            text = _("Title A–Z"),
            callback = function()
                self:runBrowse{ sort_by = "title", descending = false, title_prefix = _("Title A–Z") }
            end,
        },
        {
            text = _("Author A–Z"),
            callback = function()
                self:runBrowse{ sort_by = "author", descending = false, title_prefix = _("Author A–Z") }
            end,
        },
        {
            text = _("Completed Series Only"),
            callback = function()
                self:runBrowse{ status = "completed", sort_by = "dateReleased", descending = true, title_prefix = _("Completed") }
            end,
        },
        {
            text = _("Ongoing Series Only"),
            callback = function()
                self:runBrowse{ status = "ongoing", sort_by = "dateReleased", descending = true, title_prefix = _("Ongoing") }
            end,
        },
        {
            text = _("Browse by Genre…"),
            callback = function()
                local genres = self._cached_genres or DEFAULT_GENRES
                local gitems = {}
                for _i, g in ipairs(genres) do
                    local label = g:sub(1, 1):upper() .. g:sub(2)
                    gitems[#gitems + 1] = {
                        text = label,
                        callback = function()
                            if self.genre_menu then UIManager:close(self.genre_menu) end
                            self:runBrowse{ genres = g, sort_by = "dateReleased", descending = true, title_prefix = label }
                        end,
                    }
                end
                self.genre_menu = Menu:new{
                    title = _("Ranobe Genres"),
                    item_table = gitems,
                    is_borderless = true,
                    is_popout = false,
                    title_bar_fm_style = true,
                }
                UIManager:show(self.genre_menu)
            end,
        },
    }
    local bm
    bm = Menu:new{
        title = _("Browse Ranobe Catalog"),
        item_table = item_table,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(bm)
end

function Ranobe:openRecentHome()
    self:withToken(function(token)
        NetworkMgr:runWhenOnline(function()
            AsyncRunner.run{
                name = "ranobe_home",
                message = _("Loading Recently Updated…"),
                timeout = 30,
                work = function()
                    return RanobeApi.getHome(token)
                end,
                on_done = function(ok, res, err)
                    if not ok or not res then
                        self:handleApiError(err or res)
                        return
                    end
                    local rows = res.recentNovels or {}
                    if #rows == 0 then
                        UIManager:show(InfoMessage:new{ text = _("No recent updates found."), timeout = 3 })
                        return
                    end
                    self:openNovelListMenu(_("Recently Updated"), rows)
                end,
            }
        end)
    end)
end

function Ranobe:openContinueReading()
    self:withToken(function(token)
        NetworkMgr:runWhenOnline(function()
            AsyncRunner.run{
                name = "ranobe_continue",
                message = _("Loading Ranobe Continue Reading…"),
                timeout = 30,
                work = function()
                    return RanobeApi.getContinueReading(token, 24)
                end,
                on_done = function(ok, res, err)
                    if not ok or not res then
                        self:handleApiError(err or res)
                        return
                    end
                    local cards = {}
                    for _i, item in ipairs(res or {}) do
                        local novel = item.novel
                        local vol = item.target and item.target.volume
                        if novel and novel.id then
                            local vnum = vol and vol.volumeNumber and ("Vol. " .. tostring(vol.volumeNumber)) or ""
                            cards[#cards + 1] = {
                                id = novel.id,
                                title = novel.title,
                                label = (novel.title or novel.id) .. (vnum ~= "" and (" [" .. vnum .. "]") or ""),
                                cover_url = vol and vol.coverImage,
                            }
                        end
                    end
                    if #cards == 0 then
                        UIManager:show(InfoMessage:new{ text = _("No Continue Reading items on your Ranobe account."), timeout = 3 })
                        return
                    end
                    self:openNovelListMenu(_("Continue Reading (Ranobe)"), cards)
                end,
            }
        end)
    end)
end

function Ranobe:openFavorites()
    local favs = self.settings:readSetting("favorites") or {}
    local entries = {}
    for _k, info in pairs(favs) do
        entries[#entries + 1] = info
    end
    table.sort(entries, function(a, b) return (a.added or 0) > (b.added or 0) end)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No favorites yet.\nOpen any series and tap 'Save Series to Favorites'."),
            timeout = 4,
        })
        return
    end
    self:openNovelListMenu(_("Favorites"), entries)
end

function Ranobe:openPreviouslyDownloaded()
    local dl = self.settings:readSetting("downloaded") or {}
    local entries = {}
    for _k, info in pairs(dl) do
        local count = 0
        if type(info.volumes) == "table" then
            for _vid, vrec in pairs(info.volumes) do
                if vrec.filepath and util.fileExists(vrec.filepath) then
                    count = count + 1
                end
            end
        end
        entries[#entries + 1] = {
            id = info.id,
            title = info.title,
            author = info.author,
            cover_url = info.cover_url,
            label = (info.title or info.id) .. (count > 0 and string.format(" [%d EPUB]", count) or ""),
            updated = info.updated or 0,
        }
    end
    table.sort(entries, function(a, b) return (a.updated or 0) > (b.updated or 0) end)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{ text = _("No downloaded series yet."), timeout = 3 })
        return
    end
    self:openNovelListMenu(_("Previously Downloaded"), entries)
end

function Ranobe:openSettingsMenu()
    local items = {
        {
            text = self:getSessionToken()
                and _("Session Cookie: Configured (tap to update)")
                or _("Session Cookie: Not set (tap to paste)"),
            callback = function()
                self:promptSetSessionToken()
            end,
        },
        {
            text = _("Test Session / Account Status"),
            callback = function()
                self:withToken(function(token)
                    NetworkMgr:runWhenOnline(function()
                        AsyncRunner.run{
                            name = "ranobe_test_account",
                            message = _("Checking Ranobe session…"),
                            timeout = 20,
                            work = function()
                                return RanobeApi.getAccount(token)
                            end,
                            on_done = function(ok, res, err)
                                if not ok or not res then
                                    self:handleApiError(err or res)
                                    return
                                end
                                local stats = res.stats or {}
                                UIManager:show(InfoMessage:new{
                                    text = string.format(
                                        _("Ranobe session is active!\n\nContinue reading: %d\nAccount favorites: %d\nNovels read: %d\nVolumes read: %d"),
                                        #(res.continueReading or {}),
                                        #(res.favourites or {}),
                                        tonumber(stats.novelsRead) or 0,
                                        tonumber(stats.volumesRead) or 0
                                    ),
                                    timeout = 5,
                                })
                            end,
                        }
                    end)
                end)
            end,
        },
        {
            text = _("Download Folder: ") .. self.download_root,
            callback = function()
                local dialog
                dialog = InputDialog:new{
                    title = _("Ranobe Download Folder"),
                    input = self.download_root,
                    buttons = {
                        {
                            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                            {
                                text = _("Save"),
                                is_enter_default = true,
                                callback = function()
                                    local val = (dialog:getInputText() or ""):gsub("/+$", "")
                                    UIManager:close(dialog)
                                    if val ~= "" then
                                        ensureDir(val)
                                        self.download_root = val
                                        self.settings:saveSetting("download_root", val)
                                        self.settings:flush()
                                        UIManager:show(InfoMessage:new{ text = _("Download folder updated."), timeout = 2 })
                                    end
                                end,
                            },
                        },
                    },
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
        },
        {
            text = _("Clear Cover Cache"),
            callback = function()
                local removed = 0
                if lfs.attributes(self.cover_cache_dir, "mode") == "directory" then
                    for entry in lfs.dir(self.cover_cache_dir) do
                        if entry ~= "." and entry ~= ".." then
                            os.remove(self.cover_cache_dir .. "/" .. entry)
                            removed = removed + 1
                        end
                    end
                end
                UIManager:show(InfoMessage:new{
                    text = string.format(_("Cleared %d cached cover(s)."), removed),
                    timeout = 2,
                })
            end,
        },
    }
    local sm
    sm = Menu:new{
        title = _("Ranobe Settings"),
        item_table = items,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(sm)
end

function Ranobe:openHomeMenu()
    local item_table = {}

    local last = self.settings:readSetting("last_novel")
    if last and last.id then
        item_table[#item_table + 1] = {
            text = _("Resume Last Series: ") .. (last.title or last.id),
            id = last.id,
            title = last.title or last.id,
            cover_url = last.cover_url,
            bold = true,
            callback = function()
                self:openNovel(last.id, last.cover_url)
            end,
        }
    end

    item_table[#item_table + 1] = {
        text = _("Search Light Novels"),
        bold = true,
        callback = function() self:promptSearch() end,
    }
    item_table[#item_table + 1] = {
        text = _("Browse Catalog (850+ Official EPUBs)"),
        callback = function() self:openBrowseMenu() end,
    }
    item_table[#item_table + 1] = {
        text = _("Recently Updated"),
        callback = function() self:openRecentHome() end,
    }
    item_table[#item_table + 1] = {
        text = _("Continue Reading (Account)"),
        callback = function() self:openContinueReading() end,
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
    item_table[#item_table + 1] = {
        text = self:getSessionToken() and _("Settings (Session Connected)") or _("Settings (Set Session Cookie)"),
        callback = function() self:openSettingsMenu() end,
    }

    local recent = self.settings:readSetting("recent") or {}
    for _i, r in ipairs(recent) do
        item_table[#item_table + 1] = {
            text = _("Recent: ") .. (r.title or r.id),
            id = r.id,
            title = r.title or r.id,
            cover_url = r.cover_url,
            callback = function()
                self:openNovel(r.id, r.cover_url)
            end,
        }
    end

    if self.home_menu then
        UIManager:close(self.home_menu)
    end
    self.home_menu = CoverMenu:new{
        title = _("Ranobe"),
        item_table = item_table,
        show_cover = (self:getViewMode() == "cover"),
        cover_loader = self:getCoverLoader(),
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
    }
    UIManager:show(self.home_menu)
end

return Ranobe

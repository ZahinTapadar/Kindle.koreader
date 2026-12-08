--[[--
Downloads chapters to disk.

  manga  -> <root>/<Source>/<Series>/<0012.5> Ch.12.5 · Title.cbz
  novel  -> same layout, .epub (one EPUB per chapter, opens fast)

File names start with a zero-padded chapter number, so KOReader's own
"Open next file" (end-of-document action) walks chapters in order.
Each series folder also holds `.inkshelf.lua`, a manifest that lets the
reader side recognise a chapter file (mark read, open next chapter).
]]

local Covers = require("inkshelf/covers")
local Util = require("inkshelf/util")
local Http = require("inkshelf/http")
local Zip = require("inkshelf/zip")
local Epub = require("inkshelf/epub")
local Html = require("inkshelf/html")
local Store = require("inkshelf/store")

local Downloader = {}
Downloader.__index = Downloader

local MANIFEST = ".inkshelf.lua"

--- opts: store, sources, root (download folder), image_opt (optional module)
function Downloader.new(opts)
    return setmetatable(opts, Downloader)
end

function Downloader:seriesDir(rec)
    local src = self.sources.get(rec.source)
    return self.root .. "/" .. Util.safeName(src and src.name or rec.source, 40) .. "/" .. Util.safeName(rec.title, 70)
end

function Downloader:fileName(ch, ext)
    local prefix = string.format("%06.1f", ch.sort or ch.num or ch.order or 0)
    return prefix .. " " .. Util.safeName(Store.chapterLabel(ch), 70) .. "." .. ext
end

local function image_ext(data)
    local b1, b2, b3, b4 = data:byte(1, 4)
    if b1 == 0xFF and b2 == 0xD8 then return "jpg" end
    if b1 == 0x89 and b2 == 0x50 then return "png" end
    if b1 == 0x47 and b2 == 0x49 then return "gif" end
    if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return "webp" end
    local _ = b3 and b4
    return nil
end
Downloader.image_ext = image_ext

function Downloader:writeManifest(rec, dir, file, cid)
    local path = dir .. "/" .. MANIFEST
    local m = Util.loadData(path) or {}
    m.key = rec.key
    m.files = m.files or {}
    m.files[file] = cid
    Util.saveData(path, m)
end

--- Looks a file path up in its folder manifest. Returns series key, chapter id.
function Downloader.lookup(path)
    local m = Util.loadData(Util.dirname(path) .. "/" .. MANIFEST)
    if m and m.files then
        local cid = m.files[Util.basename(path)]
        if cid then return m.key, cid end
    end
end

--- Downloads one chapter.
-- progress(done, total) may return false to cancel.
-- Returns path or nil, error.
function Downloader:download(rec, ch, progress)
    local existing = self.store:downloadedPath(rec, ch.id)
    if existing then return existing end

    local src = self.sources.get(rec.source)
    if not src then return nil, "Source '" .. tostring(rec.source) .. "' is not installed" end
    local ctx = self.sources.context(src, self.store)
    local dir = self:seriesDir(rec)
    local ok, err = Util.mkdirp(dir)
    if not ok then return nil, "Cannot create folder: " .. tostring(err) end

    local path
    if src.kind == "manga" then
        path, err = self:_manga(src, ctx, rec, ch, dir, progress)
    elseif src.chapterFile then
        path, err = self:_file(src, ctx, rec, ch, dir, progress)
    else
        path, err = self:_novel(src, ctx, rec, ch, dir, progress)
    end
    if not path then return nil, err end
    self.store:setDownloaded(rec, ch.id, path)
    self:writeManifest(rec, dir, Util.basename(path), ch.id)
    return path
end

function Downloader:_manga(src, ctx, rec, ch, dir, progress)
    local pages, err = src:pages(ch, rec, ctx)
    if not pages then return nil, err end
    if #pages == 0 then return nil, "Chapter has no pages" end
    local path = dir .. "/" .. self:fileName(ch, "cbz")
    local zip, zerr = Zip.new(path .. ".part")
    if not zip then return nil, zerr end
    for i, page in ipairs(pages) do
        if type(page) == "string" then page = { url = page } end
        if progress and progress(i - 1, #pages) == false then
            zip:abort()
            return nil, "cancelled"
        end
        local t0 = Http.now()
        local res, rerr = Http.request(page.url, { headers = page.headers })
        local okp = res and res.code == 200 and res.body and #res.body > 0 and image_ext(res.body) ~= nil
        if src.onPageResult then
            src:onPageResult(page, { ok = okp, bytes = res and res.body and #res.body or 0,
                                    seconds = Http.now() - t0, headers = res and res.headers }, ctx)
        end
        if not okp then
            zip:abort()
            return nil, string.format("Page %d failed: %s", i, rerr or (res and ("HTTP " .. res.code)) or "bad image")
        end
        local data = res.body
        res = nil -- luacheck: ignore
        local parts
        if self.image_opt then parts = self.image_opt.process(data, rec) end
        if parts then
            for j, part in ipairs(parts) do
                zip:add(string.format("%04d_%02d.%s", i, j, part.ext), part.data)
            end
        else
            zip:add(string.format("%04d.%s", i, image_ext(data)), data)
        end
        data, parts = nil, nil -- luacheck: ignore
    end
    zip:close()
    os.remove(path)
    local okr, rerr = os.rename(path .. ".part", path)
    if not okr then return nil, rerr end
    if progress then progress(#pages, #pages) end
    return path
end

function Downloader:_novel(src, ctx, rec, ch, dir, progress)
    if progress and progress(0, 1) == false then return nil, "cancelled" end
    local body, err = src:chapterContent(ch, rec, ctx)
    if not body then return nil, err end
    local path = dir .. "/" .. self:fileName(ch, "epub")
    local label = Store.chapterLabel(ch)
    local ok, eerr = Epub.build(path, {
        id = "inkshelf:" .. rec.key .. ":" .. ch.id,
        title = rec.title .. " – " .. label,
        author = rec.author,
        lang = src.lang ~= "multi" and src.lang or "en",
        series = rec.title,
        series_index = ch.num or ch.order,
        cover_path = Covers.file(rec.key),
        chapters = { { title = label, html = Html.clean(body) } },
    })
    if not ok then return nil, eerr end
    if progress then progress(1, 1) end
    return path
end

function Downloader:_file(src, ctx, rec, ch, dir, progress)
    if progress and progress(0, 1) == false then return nil, "cancelled" end
    local f, err = src:chapterFile(ch, rec, ctx)
    if not f then return nil, err end
    local name = ch.id == "book" and (Util.safeName(rec.title, 90) .. "." .. (f.ext or "epub"))
        or self:fileName(ch, f.ext or "epub")
    local path = dir .. "/" .. name
    local ok, derr = Http.download(f.url, path, { headers = f.headers })
    if not ok then return nil, derr end
    if progress then progress(1, 1) end
    return path
end

--- Deletes a downloaded chapter file.
function Downloader:delete(rec, cid)
    local p = rec.downloaded[cid]
    if p then os.remove(p) end
    rec.downloaded[cid] = nil
end

--- Combines downloaded novel chapters into one EPUB volume.
-- Returns path or nil, err.
function Downloader:exportVolume(rec, chapters)
    local src = self.sources.get(rec.source)
    local ctx = src and self.sources.context(src, self.store)
    local book = { id = "inkshelf:" .. rec.key .. ":vol" .. os.time(), title = rec.title, author = rec.author,
                   cover_path = Covers.file(rec.key), chapters = {} }
    for _, ch in ipairs(chapters) do
        local body, err = src:chapterContent(ch, rec, ctx)
        if not body then return nil, err end
        book.chapters[#book.chapters + 1] = { title = Store.chapterLabel(ch), html = Html.clean(body) }
    end
    local first, last = chapters[1], chapters[#chapters]
    local path = self:seriesDir(rec) .. "/" .. Util.safeName(string.format("%s (%s – %s)", rec.title,
        Store.chapterLabel(first), Store.chapterLabel(last)), 120) .. ".epub"
    local ok, err = Epub.build(path, book)
    if not ok then return nil, err end
    return path
end

return Downloader

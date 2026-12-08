--[[--
MangaDex source, using MangaDex's official public API (api.mangadex.org).
Docs: https://api.mangadex.org/docs/

Notes from MangaDex's usage rules that this file follows:
* ~5 requests/second globally, and 40/minute for /at-home/server.
* A real User-Agent (InkShelf sends its own).
* Images come from MangaDex@Home nodes; clients report each image fetch
  to api.mangadex.network so the network can route around broken nodes.
]]

local API = "https://api.mangadex.org"
local COVERS = "https://uploads.mangadex.org/covers/"
local PAGE_SIZE = 20

local S = {
    id = "mangadex",
    name = "MangaDex",
    kind = "manga",
    lang = "multi",
    version = 1,
    description = "Community scanlations, free and ad-free. Thousands of series in many languages.",
    site = "https://mangadex.org",
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["api.mangadex.org"] = 0.25 },
    settings = {
        { key = "lang", title = "Chapter language", default = "en",
          options = { "en", "es-la", "pt-br", "fr", "id", "it", "ru", "vi", "ja", "ko", "zh" } },
        { key = "quality", title = "Image quality", default = "data-saver",
          options = { "data-saver", "data" },
          help = "data-saver: smaller JPEGs, faster on e-ink. data: original files." },
        { key = "ratings", title = "Content", default = "safe+suggestive",
          options = { "safe", "safe+suggestive" } },
    },
}

local function ctx_str(v)
    if type(v) == "string" and v ~= "" then return v end
end

local function ratings(ctx, q)
    q[#q + 1] = { "contentRating[]", "safe" }
    if ctx.settings.ratings ~= "safe" then q[#q + 1] = { "contentRating[]", "suggestive" } end
end

local function pick_lang(map, lang)
    if type(map) ~= "table" then return nil end
    return ctx_str(map[lang]) or ctx_str(map.en) or ctx_str(map["ja-ro"])
        or (function() for _, v in pairs(map) do if type(v) == "string" and v ~= "" then return v end end end)()
end

local function to_series(m, ctx)
    local a = m.attributes or {}
    local lang = ctx.settings.lang or "en"
    -- Prefer a title in the reader's language (main or alternative),
    -- then English, then whatever the main title is.
    local alts = type(a.altTitles) == "table" and a.altTitles or {}
    local function exact(code)
        if type(a.title) == "table" and ctx_str(a.title[code]) then return a.title[code] end
        for _, alt in ipairs(alts) do
            if type(alt) == "table" and ctx_str(alt[code]) then return alt[code] end
        end
    end
    local title = exact(lang) or exact("en") or pick_lang(a.title, lang)
    local s = { id = m.id, title = title or "Untitled", url = "https://mangadex.org/title/" .. m.id }
    local authors = {}
    for _, rel in ipairs(m.relationships or {}) do
        if rel.type == "cover_art" and type(rel.attributes) == "table" and ctx_str(rel.attributes.fileName) then
            s.cover_url = COVERS .. m.id .. "/" .. rel.attributes.fileName .. ".256.jpg"
        elseif (rel.type == "author" or rel.type == "artist") and type(rel.attributes) == "table"
                and ctx_str(rel.attributes.name) then
            local n = rel.attributes.name
            local dup = false
            for _, x in ipairs(authors) do if x == n then dup = true end end
            if not dup then authors[#authors + 1] = n end
        end
    end
    if #authors > 0 then s.author = table.concat(authors, ", ") end
    local desc = pick_lang(a.description, lang)
    if desc then s.description = desc end
    if ctx_str(a.status) then s.status = a.status end
    local tags = {}
    for _, t in ipairs(a.tags or {}) do
        local name = t.attributes and pick_lang(t.attributes.name, "en")
        if name then
            tags[#tags + 1] = name
            if name == "Long Strip" or name == "Web Comic" then s.long_strip = true end
        end
    end
    if #tags > 0 then s.tags = tags end
    return s
end

local function list(ctx, page, extra)
    local q = {
        { "limit", PAGE_SIZE },
        { "offset", (page - 1) * PAGE_SIZE },
        { "includes[]", "cover_art" },
        { "includes[]", "author" },
        { "availableTranslatedLanguage[]", ctx.settings.lang or "en" },
    }
    ratings(ctx, q)
    for _, kv in ipairs(extra) do q[#q + 1] = kv end
    local data, err = ctx.http.getJson(API .. "/manga?" .. ctx.http.query(q))
    if not data then return nil, err end
    if data.result ~= "ok" then return nil, "MangaDex error" end
    local items = {}
    for _, m in ipairs(data.data or {}) do items[#items + 1] = to_series(m, ctx) end
    local total = tonumber(data.total) or 0
    return { items = items, has_next = (page * PAGE_SIZE) < math.min(total, 10000) }
end

function S:popular(page, ctx)
    return list(ctx, page, { { "order[followedCount]", "desc" } })
end

function S:latest(page, ctx)
    return list(ctx, page, { { "order[latestUploadedChapter]", "desc" } })
end

function S:search(query, page, ctx)
    -- A pasted MangaDex link or UUID opens that title directly.
    local uuid = query:match("(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x)")
    if uuid then
        local one = self:details({ id = uuid }, ctx)
        if one then return { items = { one }, has_next = false } end
    end
    return list(ctx, page, { { "title", query }, { "order[relevance]", "desc" } })
end

function S:details(series, ctx)
    local q = { { "includes[]", "cover_art" }, { "includes[]", "author" }, { "includes[]", "artist" } }
    local data, err = ctx.http.getJson(API .. "/manga/" .. series.id .. "?" .. ctx.http.query(q))
    if not data then return nil, err end
    if type(data.data) ~= "table" then return nil, "MangaDex: title not found" end
    return to_series(data.data, ctx)
end

function S:chapters(series, ctx)
    local out = {}
    local offset, limit = 0, 500
    for _ = 1, 20 do -- at most 10 000 chapters
        local q = {
            { "limit", limit }, { "offset", offset },
            { "translatedLanguage[]", ctx.settings.lang or "en" },
            { "order[volume]", "asc" }, { "order[chapter]", "asc" },
            { "includes[]", "scanlation_group" },
            { "contentRating[]", "safe" }, { "contentRating[]", "suggestive" },
            { "contentRating[]", "erotica" }, { "contentRating[]", "pornographic" },
            { "includeExternalUrl", "0" }, { "includeFuturePublishAt", "0" }, { "includeEmptyPages", "0" },
        }
        local data, err = ctx.http.getJson(API .. "/manga/" .. series.id .. "/feed?" .. ctx.http.query(q))
        if not data then return nil, err end
        for _, c in ipairs(data.data or {}) do
            local a = c.attributes or {}
            if not ctx_str(a.externalUrl) and (tonumber(a.pages) or 1) > 0 then
                local group
                for _, rel in ipairs(c.relationships or {}) do
                    if rel.type == "scanlation_group" and type(rel.attributes) == "table" then
                        group = ctx_str(rel.attributes.name)
                    end
                end
                local num = tonumber(a.chapter)
                out[#out + 1] = {
                    id = c.id,
                    num = num,
                    vol = ctx_str(a.volume),
                    title = ctx_str(a.title) or (num == nil and "Oneshot" or nil),
                    group = group,
                    date = ctx_str(a.publishAt) and a.publishAt:sub(1, 10),
                    url = "https://mangadex.org/chapter/" .. c.id,
                }
            end
        end
        local total = tonumber(data.total) or 0
        offset = offset + limit
        if offset >= total then break end
    end
    return out
end

local last_at_home = 0

function S:pages(chapter, series, ctx)
    -- keep well under the 40/minute limit of /at-home/server
    local wait = 1.6 - (ctx.now() - last_at_home)
    if wait > 0 then ctx.http.sleep(wait) end
    last_at_home = ctx.now()
    local data, err = ctx.http.getJson(API .. "/at-home/server/" .. chapter.id)
    if not data then return nil, err end
    if type(data.chapter) ~= "table" or not ctx_str(data.baseUrl) then
        return nil, "MangaDex: no pages for this chapter"
    end
    local saver = ctx.settings.quality ~= "data"
    local files = saver and data.chapter.dataSaver or data.chapter.data
    if type(files) ~= "table" or #files == 0 then files = data.chapter.data; saver = false end
    local base = data.baseUrl .. (saver and "/data-saver/" or "/data/") .. data.chapter.hash .. "/"
    local pages = {}
    for i, f in ipairs(files or {}) do
        pages[i] = { url = base .. f, report = not data.baseUrl:find("mangadex%.org") }
    end
    return pages
end

--- Called by the downloader after each image (MangaDex@Home health report).
function S:onPageResult(page, result, ctx)
    if not page.report then return end
    local body = ctx.json.encode{
        url = page.url,
        success = result.ok and true or false,
        bytes = result.bytes or 0,
        duration = math.floor((result.seconds or 0) * 1000),
        cached = (result.headers and tostring(result.headers["x-cache"] or ""):find("^HIT")) and true or false,
    }
    pcall(ctx.http.request, "https://api.mangadex.network/report", {
        method = "POST", body = body, no_throttle = true,
        headers = { ["Content-Type"] = "application/json", ["Content-Length"] = tostring(#body) },
    })
end

return S

--[[--
Comick (comick.live): broad multi-language manga, manhwa and manhua aggregator.
Uses the public JSON API for listings and chapter feeds, plus embedded JSON
blocks (`#comic-data` and `#sv-data`) on comic/chapter pages.
]]

local BASE = "https://comick.live"

local S = {
    id = "comick",
    name = "Comick",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Large manga and manhwa aggregator with clean scanlation metadata.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["comick.live"] = 0.6 },
    settings = {
        { key = "lang", title = "Language", default = "en", options = { "en", "es", "fr", "id", "pt-br", "all" } },
    },
}

local function parse_items(list)
    local out = {}
    for _, c in ipairs(list or {}) do
        if type(c) == "table" and c.slug then
            local thumb = c.default_thumbnail or c.cover_url
            out[#out + 1] = {
                id = c.slug,
                title = c.title or c.slug,
                cover_url = type(thumb) == "string" and thumb or nil,
                url = BASE .. "/comic/" .. c.slug,
            }
        end
    end
    return out
end

function S:popular(page, ctx)
    local days = ({ 7, 30, 90, 7, 30, 90 })[page]
    local typ = page <= 3 and "follow" or "most_follow_new"
    if not days then return { items = {}, has_next = false } end
    local res, err = ctx.http.getJson(BASE .. "/api/comics/top?" .. ctx.http.query{
        { "day", days }, { "type", typ },
    })
    if not res then return nil, err end
    return { items = parse_items(res.data), has_next = page < 6 }
end

function S:latest(page, ctx)
    local res, err = ctx.http.getJson(BASE .. "/api/chapters/latest?" .. ctx.http.query{
        { "order", "new" }, { "page", page },
    })
    if not res then return nil, err end
    local items = parse_items(res.data)
    return { items = items, has_next = #items > 0 and page < 10 }
end

function S:search(query, page, ctx)
    local res, err = ctx.http.getJson(BASE .. "/api/search?" .. ctx.http.query{
        { "order_by", "user_follow_count" },
        { "order_direction", "desc" },
        { "showAll", "false" },
        { "exclude_mylist", "false" },
        { "q", query },
        { "type", "comic" },
        { "page", page },
    })
    if not res then return nil, err end
    local items = parse_items(res.data)
    return { items = items, has_next = res.cursor ~= nil and res.cursor ~= ctx.json.null }
end

local STATUS = { [1] = "Ongoing", [2] = "Completed", [3] = "Cancelled", [4] = "Hiatus" }

function S:details(series, ctx)
    local html, err = ctx.http.get(series.url or (BASE .. "/comic/" .. series.id), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local raw = html:match('<script[^>]*id="comic%-data"[^>]*>(.-)</script>')
    if not raw then return series end
    local data = ctx.json.decode(raw)
    if type(data) ~= "table" then return series end
    local s = ctx.util.shallowCopy(series)
    if type(data.title) == "string" and data.title ~= "" then s.title = data.title end
    if type(data.thumbnail) == "string" and data.thumbnail ~= "" then s.cover_url = data.thumbnail end
    s.status = STATUS[data.status]
    if type(data.authors) == "table" then
        local a = {}
        for _, x in ipairs(data.authors) do if x.name then a[#a + 1] = x.name end end
        if #a > 0 then s.author = table.concat(a, ", ") end
    end
    if type(data.desc) == "string" and data.desc ~= "" then s.description = ctx.html.text(data.desc) end
    if type(data.genres) == "table" then
        local t = {}
        for _, g in ipairs(data.genres) do
            local nm = g.genres and g.genres.name
            if nm then t[#t + 1] = nm end
        end
        if #t > 0 then s.tags = t end
    end
    return s
end

function S:chapters(series, ctx)
    local lang = ctx.settings.lang or "en"
    local base_url = BASE .. "/api/comics/" .. ctx.http.urlencode(series.id) .. "/chapter-list"
    if lang ~= "all" then base_url = base_url .. "?lang=" .. ctx.http.urlencode(lang) end
    local out = {}
    local page, last = 1, 1
    while page <= last and page <= 25 do
        local sep = base_url:find("?", 1, true) and "&" or "?"
        local res, err = ctx.http.getJson(base_url .. sep .. "page=" .. page)
        if not res then
            if page == 1 then return nil, err else break end
        end
        for _, c in ipairs(res.data or {}) do
            if type(c) == "table" and c.hid then
                local ch_lang = c.lang or lang
                local ch_num = c.chap and tostring(c.chap) or "0"
                local grp = type(c.group_name) == "table" and table.concat(c.group_name, ", ") or nil
                out[#out + 1] = {
                    id = tostring(c.hid),
                    num = tonumber(c.chap),
                    vol = (type(c.vol) == "string" and c.vol ~= "") and c.vol or nil,
                    title = (type(c.title) == "string" and c.title ~= "") and c.title or nil,
                    group = (grp and grp ~= "") and grp or nil,
                    date = type(c.created_at) == "string" and c.created_at:sub(1, 10) or nil,
                    order = #out + 1,
                    url = string.format("%s/comic/%s/%s-chapter-%s-%s", BASE, series.id, c.hid, ch_num, ch_lang),
                }
            end
        end
        last = (res.pagination and tonumber(res.pagination.last_page or res.pagination.lastPage)) or 1
        page = page + 1
    end
    return out
end

function S:pages(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local raw = html:match('<script[^>]*id="sv%-data"[^>]*>(.-)</script>')
    if not raw then return nil, "Could not locate chapter images." end
    local data = ctx.json.decode(raw)
    local imgs = data and data.chapter and data.chapter.images
    if type(imgs) ~= "table" or #imgs == 0 then return nil, "No chapter images returned." end
    local pages = {}
    for _, im in ipairs(imgs) do
        local u = type(im) == "table" and im.url or im
        if type(u) == "string" and u ~= "" then
            pages[#pages + 1] = { url = u, headers = { Referer = BASE .. "/" } }
        end
    end
    return pages
end

return S

--[[--
Asura Scans (asurascans.com): high-popularity action/fantasy manhwa & manga.
Uses the public JSON catalog API (`api.asurascans.com/api/series`) for
browse/search and the Astro SSR page props for chapter lists and page images.
]]

local BASE = "https://asurascans.com"
local API = "https://api.asurascans.com/api"
local LIMIT = 20

local S = {
    id = "asurascans",
    name = "Asura Scans",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Popular action and fantasy manhwa from Asura Scans.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["api.asurascans.com"] = 0.6, ["asurascans.com"] = 0.6 },
    settings = {
        { key = "hide_locked", title = "Hide locked/premium chapters", default = true },
    },
}

local function unwrap_astro(v)
    if type(v) ~= "table" then return v end
    local n = #v
    if n > 0 or next(v) == nil then
        -- Astro serialized value: [0, primitive] or [1, array]
        if n == 1 and type(v[1]) == "number" then return nil end
        if n == 2 and v[1] == 0 then return unwrap_astro(v[2]) end
        if n == 2 and v[1] == 1 and type(v[2]) == "table" then
            local arr = {}
            for i, el in ipairs(v[2]) do arr[i] = unwrap_astro(el) end
            return arr
        end
        local arr = {}
        for i, el in ipairs(v) do arr[i] = unwrap_astro(el) end
        return arr
    end
    local obj = {}
    for k, val in pairs(v) do obj[k] = unwrap_astro(val) end
    return obj
end

local function extract_prop(html, key, ctx)
    for tag in html:gmatch("<astro%-island[^>]+>") do
        local p = ctx.html.attr(tag, "props")
        if p and p:find('"' .. key .. '"', 1, true) then
            local decoded = ctx.json.decode(p)
            if type(decoded) == "table" then return unwrap_astro(decoded) end
        end
    end
    return nil
end

local function list_series(ctx, page, sort, query)
    local offset = (page - 1) * LIMIT
    local params = {
        { "limit", LIMIT },
        { "offset", offset },
    }
    if sort and sort ~= "" then params[#params + 1] = { "sort", sort } end
    if query and query ~= "" then params[#params + 1] = { "search", query } end
    local res, err = ctx.http.getJson(API .. "/series?" .. ctx.http.query(params))
    if not res then return nil, err end
    local items = {}
    for _, it in ipairs(res.data or {}) do
        local slug = it.slug
        local pub = it.public_url and tostring(it.public_url) or nil
        if pub and not pub:match("^https?://") then pub = BASE .. (pub:sub(1, 1) == "/" and "" or "/") .. pub end
        local genres = {}
        if type(it.genres) == "table" then
            for _, g in ipairs(it.genres) do
                if type(g) == "table" and g.name then genres[#genres + 1] = g.name
                elseif type(g) == "string" then genres[#genres + 1] = g end
            end
        end
        if slug then
            items[#items + 1] = {
                id = slug,
                title = it.title or slug,
                author = type(it.author) == "string" and it.author or nil,
                cover_url = it.cover and tostring(it.cover) or nil,
                description = it.description and ctx.html.text(it.description) or nil,
                status = it.status,
                tags = #genres > 0 and genres or nil,
                url = pub or (BASE .. "/comics/" .. slug),
            }
        end
    end
    local has_next = res.meta and res.meta.has_more == true
    return { items = items, has_next = has_next }
end

function S:popular(page, ctx) return list_series(ctx, page, "popular") end
function S:latest(page, ctx) return list_series(ctx, page, "latest") end
function S:search(q, page, ctx) return list_series(ctx, page, nil, q) end

local function series_url(series)
    return series.url or (BASE .. "/comics/" .. series.id)
end

function S:details(series, ctx)
    local html, err = ctx.http.get(series_url(series), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local s = ctx.util.shallowCopy(series)
    local d = extract_prop(html, "description", ctx)
    if d then
        if type(d.title) == "string" and d.title ~= "" then s.title = d.title end
        if type(d.description) == "string" and d.description ~= "" then s.description = ctx.html.text(d.description) end
        if type(d.author) == "string" and d.author ~= "" then s.author = d.author end
        if type(d.status) == "string" and d.status ~= "" then s.status = d.status end
        if type(d.cover_url) == "string" and d.cover_url ~= "" then s.cover_url = d.cover_url end
    end
    local pu = extract_prop(html, "publicUrl", ctx)
    if pu and type(pu.publicUrl) == "string" then
        local u = pu.publicUrl
        s.url = u:match("^https?://") and u or (BASE .. (u:sub(1, 1) == "/" and "" or "/") .. u)
    end
    return s
end

function S:chapters(series, ctx)
    local html, err = ctx.http.get(series_url(series), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local hide_locked = ctx.settings.hide_locked ~= false
    local ch_prop = extract_prop(html, "chapters", ctx)
    local list = (ch_prop and ch_prop.chapters) or (ch_prop and ch_prop.chapterList) or {}
    local pu = extract_prop(html, "publicUrl", ctx)
    local base_comic = series.url or (BASE .. "/comics/" .. series.id)
    if pu and type(pu.publicUrl) == "string" then
        local u = pu.publicUrl
        base_comic = u:match("^https?://") and u or (BASE .. (u:sub(1, 1) == "/" and "" or "/") .. u)
    end
    base_comic = base_comic:gsub("/+$", "")

    local out, seen = {}, {}
    for i, ch in ipairs(list) do
        local locked = ch.is_locked == true or ch.isLocked == true or ch.is_premium == true or ch.isPremium == true
        if not (hide_locked and locked) then
            local num = tonumber(ch.number or ch.name)
            local ch_seg = ch.number and tostring(ch.number) or ch.slug or tostring(ch.id)
            local id = tostring(ch.id or ch_seg)
            if not seen[id] then
                seen[id] = true
                local t = type(ch.title) == "string" and ctx.util.trim(ch.title) or nil
                out[#out + 1] = {
                    id = id,
                    num = num,
                    title = (t and t ~= "") and t or nil,
                    date = type(ch.published_at) == "string" and ch.published_at:sub(1, 10) or nil,
                    order = #list - i + 1,
                    url = base_comic .. "/chapter/" .. tostring(ch.number or ch.slug),
                }
            end
        end
    end
    if #out == 0 then
        for href in html:gmatch('href="(/comics/[^"/]+/chapter/[^"?#]+)"') do
            if not seen[href] then
                seen[href] = true
                local n = tonumber(href:match("/chapter/(%d+%.?%d*)"))
                out[#out + 1] = { id = href, num = n, url = BASE .. href }
            end
        end
    end
    return out
end

function S:pages(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html", Referer = BASE .. "/" } })
    if not html then return nil, err end
    local prop = extract_prop(html, "pages", ctx)
    local pages = {}
    if prop and type(prop.pages) == "table" then
        for _, p in ipairs(prop.pages) do
            if type(p) == "table" and type(p.url) == "string" and p.url ~= "" then
                pages[#pages + 1] = { url = p.url, headers = { Referer = BASE .. "/" } }
            end
        end
    end
    if #pages == 0 then
        local seen = {}
        for u in html:gmatch('(https://cdn%.asurascans%.com/asura%-images/chapters/[^"\'&\\<%s]+)') do
            if not seen[u] then
                seen[u] = true
                pages[#pages + 1] = { url = u, headers = { Referer = BASE .. "/" } }
            end
        end
    end
    if #pages == 0 then return nil, "No chapter pages found (chapter may be locked)." end
    return pages
end

return S

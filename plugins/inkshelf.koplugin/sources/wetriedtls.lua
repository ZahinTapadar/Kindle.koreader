--[[--
WeTriedTLS (wetriedtls.com): curated translated Korean & Japanese web novels.
Uses the public JSON API (`api.wetriedtls.com`).
]]

local BASE = "https://wetriedtls.com"
local API = "https://api.wetriedtls.com"

local S = {
    id = "wetriedtls",
    name = "WeTriedTLS",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Curated Korean and Japanese web novels on WeTriedTLS.",
    site = BASE,
    supports = { popular = true, latest = false, search = true },
    rate_limits = { ["api.wetriedtls.com"] = 0.5 },
}

local function parse_query(res)
    local items = {}
    for _, it in ipairs((res and res.data) or {}) do
        if it.series_slug then
            items[#items + 1] = {
                id = it.series_slug,
                title = it.title or it.series_slug,
                author = type(it.author) == "string" and it.author ~= "" and it.author or nil,
                cover_url = type(it.thumbnail) == "string" and it.thumbnail or nil,
                status = type(it.status) == "string" and it.status or nil,
                url = BASE .. "/series/" .. it.series_slug,
            }
        end
    end
    local meta = res and res.meta or {}
    local cur = tonumber(meta.current_page) or 1
    local last = tonumber(meta.last_page) or 1
    return { items = items, has_next = cur < last }
end

function S:popular(page, ctx)
    local res, err = ctx.http.getJson(API .. "/query?" .. ctx.http.query{
        { "page", page }, { "perPage", 12 }, { "order", "desc" },
    })
    if not res then return nil, err end
    return parse_query(res)
end

function S:search(query, page, ctx)
    local res, err = ctx.http.getJson(API .. "/query?" .. ctx.http.query{
        { "query_string", query }, { "page", page }, { "perPage", 12 },
    })
    if not res then return nil, err end
    return parse_query(res)
end

function S:details(series, ctx)
    local d, err = ctx.http.getJson(API .. "/series/" .. ctx.http.urlencode(series.id))
    if not d then return nil, err end
    local s = ctx.util.shallowCopy(series)
    if d.title then s.title = d.title end
    if type(d.thumbnail) == "string" and d.thumbnail ~= "" then s.cover_url = d.thumbnail end
    if type(d.author) == "string" and d.author ~= "" then s.author = d.author end
    if type(d.status) == "string" and d.status ~= "" then s.status = d.status end
    if type(d.description) == "string" and d.description ~= "" then s.description = ctx.html.text(d.description) end
    if type(d.tags) == "table" and #d.tags > 0 then
        local tags = {}
        for _, t in ipairs(d.tags) do
            if type(t) == "table" and t.name then tags[#tags + 1] = t.name
            elseif type(t) == "string" then tags[#tags + 1] = t end
        end
        if #tags > 0 then s.tags = tags end
    end
    return s
end

function S:chapters(series, ctx)
    local out = {}
    local page, last = 1, 1
    while page <= last and page <= 30 do
        local u = string.format("%s/chapters/%s?page=%d&perPage=200&order=asc",
            API, ctx.http.urlencode(series.id), page)
        local res, err = ctx.http.getJson(u)
        if not res then
            if page == 1 then return nil, err else break end
        end
        for _, c in ipairs(res.data or {}) do
            local price = tonumber(c.price) or 0
            if price == 0 and c.public ~= false and c.chapter_slug then
                out[#out + 1] = {
                    id = c.chapter_slug,
                    num = tonumber(c.index) or (#out + 1),
                    title = type(c.chapter_title) == "string" and c.chapter_title ~= "" and c.chapter_title
                        or c.chapter_name,
                    date = type(c.created_at) == "string" and c.created_at:sub(1, 10) or nil,
                    order = #out + 1,
                    url = API .. "/chapter/" .. ctx.http.urlencode(series.id) .. "/" .. ctx.http.urlencode(c.chapter_slug),
                }
            end
        end
        last = (res.meta and tonumber(res.meta.last_page)) or 1
        page = page + 1
    end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local res, err = ctx.http.getJson(chapter.url)
    if not res then return nil, err end
    local ch = res.chapter
    if not ch or not ch.chapter_content or ch.chapter_content == "" then
        return nil, res.message or "Chapter unavailable (locked or paid)."
    end
    return ch.chapter_content
end

return S

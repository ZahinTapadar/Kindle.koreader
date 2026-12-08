--[[--
Asura Novels (asurascans.com): English web novels on Asura Scans.
Uses the public JSON API (`api.asurascans.com/api/novel-series`).
]]

local BASE = "https://asurascans.com"
local API = "https://api.asurascans.com/api"
local LIMIT = 20

local S = {
    id = "asuranovels",
    name = "Asura Novels",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "English web novels from Asura Scans.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["api.asurascans.com"] = 0.6 },
    settings = {
        { key = "hide_locked", title = "Hide locked chapters", default = true },
    },
}

local function browse(ctx, page, sort, query)
    local params = {
        { "limit", LIMIT },
        { "offset", (page - 1) * LIMIT },
    }
    if sort then params[#params + 1] = { "sort", sort } end
    if query and query ~= "" then params[#params + 1] = { "search", query } end
    local res, err = ctx.http.getJson(API .. "/novel-series?" .. ctx.http.query(params))
    if not res then return nil, err end
    local items = {}
    for _, it in ipairs(res.data or {}) do
        if it.slug then
            items[#items + 1] = {
                id = it.slug,
                title = it.title or it.slug,
                author = type(it.author) == "string" and it.author or nil,
                cover_url = type(it.cover_url) == "string" and it.cover_url or nil,
                status = type(it.status) == "string" and it.status or nil,
                url = BASE .. "/novels/" .. it.slug,
            }
        end
    end
    return { items = items, has_next = #items == LIMIT }
end

function S:popular(page, ctx) return browse(ctx, page, "popular") end
function S:latest(page, ctx) return browse(ctx, page, "update") end
function S:search(q, page, ctx) return browse(ctx, page, nil, q) end

function S:details(series, ctx)
    local d, err = ctx.http.getJson(API .. "/novel-series/" .. ctx.http.urlencode(series.id))
    if not d then return nil, err end
    local it = d.series or d
    local s = ctx.util.shallowCopy(series)
    if it.title then s.title = it.title end
    if type(it.cover_url) == "string" and it.cover_url ~= "" then s.cover_url = it.cover_url end
    if type(it.author) == "string" and it.author ~= "" then s.author = it.author end
    if type(it.status) == "string" and it.status ~= "" then s.status = it.status end
    if type(it.description) == "string" and it.description ~= "" then s.description = ctx.html.text(it.description) end
    if type(it.genres) == "table" and #it.genres > 0 then s.tags = it.genres end
    return s
end

function S:chapters(series, ctx)
    local d, err = ctx.http.getJson(API .. "/novel-series/" .. ctx.http.urlencode(series.id))
    if not d then return nil, err end
    local hide_locked = ctx.settings.hide_locked ~= false
    local out = {}
    for i, c in ipairs(d.chapters or {}) do
        if not (hide_locked and c.is_locked) then
            local num = tonumber(c.number)
            local t = type(c.title) == "string" and ctx.util.trim(c.title) or nil
            out[#out + 1] = {
                id = tostring(c.number),
                num = num,
                title = (t and t ~= "") and t or nil,
                date = type(c.published_at) == "string" and c.published_at:sub(1, 10) or nil,
                order = i,
                url = API .. "/novel-series/" .. ctx.http.urlencode(series.id) .. "/chapter/" .. tostring(c.number),
            }
        end
    end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local d, err = ctx.http.getJson(chapter.url)
    if not d then return nil, err end
    if not d.content_html or d.content_html == "" then
        return nil, d.is_locked and "Chapter is locked." or "Chapter has no content."
    end
    return d.content_html
end

return S

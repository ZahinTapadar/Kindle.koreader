--[[--
Atsumaru (atsu.moe): light novels and web novels.
Uses the public Typesense/API JSON endpoints from LNReader v3.0.0 (`medium:=Novel`).
]]

local BASE = "https://atsu.moe"
local CDN = "https://cdn.atsu.moe"
local PER_PAGE = 24

local S = {
    id = "atsumaru",
    name = "Atsumaru",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Light novels and translated web novels from Atsumaru (atsu.moe).",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["atsu.moe"] = 0.5 },
}

local function query_docs(ctx, q, page, sort)
    local url = BASE .. "/collections/manga/documents/search?" .. ctx.http.query{
        { "q", q },
        { "query_by", "title,englishTitle,otherNames,authors,acronyms" },
        { "page", page },
        { "per_page", PER_PAGE },
        { "filter_by", "medium:=Novel && hidden:!=true" },
        { "sort_by", sort },
    }
    local res, err = ctx.http.getJson(url)
    if not res then return nil, err end
    local items = {}
    for _, hit in ipairs(res.hits or {}) do
        local doc = type(hit) == "table" and hit.document
        if type(doc) == "table" and type(doc.id) == "string" and doc.id ~= "" then
            local title = (type(doc.title) == "string" and doc.title ~= "" and doc.title)
                or (type(doc.englishTitle) == "string" and doc.englishTitle)
                or doc.id
            local cov = type(doc.poster) == "string" and doc.poster ~= "" and (CDN .. doc.poster) or nil
            items[#items + 1] = {
                id = doc.id,
                title = title,
                cover_url = cov,
                url = BASE .. "/title/" .. doc.id,
            }
        end
    end
    local found = tonumber(res.found) or 0
    return { items = items, has_next = (page * PER_PAGE) < found }
end

function S:popular(page, ctx) return query_docs(ctx, "*", page, "views:desc") end
function S:latest(page, ctx) return query_docs(ctx, "*", page, "dateAdded:desc") end
function S:search(q, page, ctx) return query_docs(ctx, q, page, "views:desc") end

function S:details(series, ctx)
    local d, err = ctx.http.getJson(BASE .. "/api/manga/page?id=" .. ctx.http.urlencode(series.id))
    if not d then return nil, err end
    local mp = d.mangaPage
    if type(mp) ~= "table" then return series end
    local s = ctx.util.shallowCopy(series)
    if type(mp.title) == "string" and mp.title ~= "" then s.title = mp.title end
    if type(mp.synopsis) == "string" and mp.synopsis ~= "" then s.description = ctx.html.text(mp.synopsis) end
    if type(mp.status) == "string" and mp.status ~= "" then s.status = mp.status end
    if type(mp.poster) == "table" and type(mp.poster.image) == "string" and mp.poster.image ~= "" then
        s.cover_url = CDN .. "/static/" .. mp.poster.image
    end
    if type(mp.genres) == "table" and #mp.genres > 0 then
        local tags = {}
        for _, g in ipairs(mp.genres) do
            if type(g) == "table" and type(g.name) == "string" and g.name ~= "" then tags[#tags + 1] = g.name end
        end
        if #tags > 0 then s.tags = tags end
    end
    return s
end

function S:chapters(series, ctx)
    local d, err = ctx.http.getJson(BASE .. "/api/manga/allChapters?mangaId=" .. ctx.http.urlencode(series.id))
    if not d then return nil, err end
    -- Pick the scanlator/provider with the most chapters (matches LNReader v3.0.0 logic).
    local groups, counts = {}, {}
    for _, c in ipairs(d.chapters or {}) do
        if type(c) == "table" and type(c.id) == "string" and tonumber(c.number) then
            local sid = type(c.scanlationMangaId) == "string" and c.scanlationMangaId or "_"
            groups[sid] = groups[sid] or {}
            groups[sid][#groups[sid] + 1] = c
            counts[sid] = (counts[sid] or 0) + 1
        end
    end
    local best_sid, best_n = nil, -1
    for sid, n in pairs(counts) do
        if n > best_n then best_sid, best_n = sid, n end
    end
    local picked = (best_sid and groups[best_sid]) or {}
    table.sort(picked, function(a, b) return (tonumber(a.number) or 0) < (tonumber(b.number) or 0) end)
    local out, seen = {}, {}
    for _, c in ipairs(picked) do
        local num = tonumber(c.number)
        if not seen[num] then
            seen[num] = true
            out[#out + 1] = {
                id = c.id,
                num = num,
                title = type(c.title) == "string" and c.title ~= "" and c.title or nil,
                order = #out + 1,
                url = BASE .. "/api/read/novelChapter?mangaId=" .. ctx.http.urlencode(series.id)
                    .. "&chapterId=" .. ctx.http.urlencode(c.id),
            }
        end
    end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local d, err = ctx.http.getJson(chapter.url)
    if not d then return nil, err end
    local paras = d.readNovelChapter and d.readNovelChapter.paragraphs
    if type(paras) ~= "table" or #paras == 0 then return nil, "Chapter content not found." end
    local buf = {}
    for _, p in ipairs(paras) do
        if type(p) == "string" then
            local t = ctx.util.trim(p)
            if t ~= "" then
                local esc = t:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
                buf[#buf + 1] = "<p>" .. esc .. "</p>"
            end
        end
    end
    if #buf == 0 then return nil, "Chapter is empty." end
    return table.concat(buf, "\n")
end

return S

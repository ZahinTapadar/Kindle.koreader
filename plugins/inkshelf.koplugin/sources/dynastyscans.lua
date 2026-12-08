--[[--
Dynasty Scans (dynasty-scans.com): community yuri & girls' love manga archive.
Uses the official JSON endpoints (`/chapters.json`, `/series.json`, etc.).
]]

local BASE = "https://dynasty-scans.com"

local S = {
    id = "dynastyscans",
    name = "Dynasty Scans",
    kind = "manga",
    lang = "en",
    version = 1,
    description = "Community yuri and romance manga archive with a fast JSON API.",
    site = BASE,
    supports = { popular = true, latest = true, search = true },
    rate_limits = { ["dynasty-scans.com"] = 0.6 },
}

function S:popular(page, ctx)
    local data, err = ctx.http.getJson(BASE .. "/series.json?page=" .. page)
    if not data then return nil, err end
    local items, seen = {}, {}
    for _, group in ipairs(data.tags or {}) do
        if type(group) == "table" then
            for _, list in pairs(group) do
                if type(list) == "table" then
                    for _, e in ipairs(list) do
                        if type(e) == "table" and e.permalink and not seen[e.permalink] then
                            seen[e.permalink] = true
                            items[#items + 1] = {
                                id = e.permalink,
                                title = e.name or e.permalink,
                                url = BASE .. "/series/" .. e.permalink,
                            }
                        end
                    end
                end
            end
        end
    end
    return { items = items, has_next = (tonumber(data.total_pages) or 1) > page }
end

function S:latest(page, ctx)
    local data, err = ctx.http.getJson(BASE .. "/chapters.json?page=" .. page)
    if not data then return nil, err end
    local items, seen = {}, {}
    for _, c in ipairs(data.chapters or {}) do
        for _, t in ipairs(c.tags or {}) do
            if t.type == "Series" and t.permalink and not seen[t.permalink] then
                seen[t.permalink] = true
                items[#items + 1] = {
                    id = t.permalink,
                    title = t.name or t.permalink,
                    url = BASE .. "/series/" .. t.permalink,
                }
            end
        end
    end
    return { items = items, has_next = (data.total_pages or 1) > page }
end

function S:search(query, page, ctx)
    local html, err = ctx.http.get(BASE .. "/search?" .. ctx.http.query{
        { "q", query }, { "classes[]", "Series" }, { "page", page },
    }, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local items, seen = {}, {}
    for href, inner in html:gmatch('<a[^>]*href="/series/([^"?#]+)"[^>]*>(.-)</a>') do
        if not seen[href] then
            seen[href] = true
            local name = ctx.util.trim(ctx.html.text(inner) or "")
            if name ~= "" then
                items[#items + 1] = { id = href, title = name, url = BASE .. "/series/" .. href }
            end
        end
    end
    local has_next = html:find("page=" .. (page + 1), 1, true) ~= nil
    return { items = items, has_next = has_next }
end

function S:details(series, ctx)
    local d, err = ctx.http.getJson(BASE .. "/series/" .. series.id .. ".json")
    if not d then return nil, err end
    local s = ctx.util.shallowCopy(series)
    if d.name then s.title = d.name end
    if d.cover then s.cover_url = ctx.http.absolute(BASE, d.cover) end
    if d.description then s.description = ctx.html.text(d.description) end
    local tags, authors = {}, {}
    for _, t in ipairs(d.tags or {}) do
        if t.type == "Author" and t.name then authors[#authors + 1] = t.name
        elseif t.name then tags[#tags + 1] = t.name end
    end
    if #authors > 0 then s.author = table.concat(authors, ", ") end
    if #tags > 0 then s.tags = tags end
    return s
end

function S:chapters(series, ctx)
    local d, err = ctx.http.getJson(BASE .. "/series/" .. series.id .. ".json")
    if not d then return nil, err end
    local out = {}
    for i, t in ipairs(d.taggings or {}) do
        if t.permalink then
            local title = t.title or t.permalink
            out[#out + 1] = {
                id = t.permalink,
                num = tonumber(title:match("ch%.?%s*(%d+%.?%d*)") or title:match("Chapter%s*(%d+%.?%d*)")) or i,
                title = title,
                date = type(t.released_on) == "string" and t.released_on:sub(1, 10) or nil,
                order = i,
                url = BASE .. "/chapters/" .. t.permalink .. ".json",
            }
        end
    end
    return out
end

function S:pages(chapter, series, ctx)
    local d, err = ctx.http.getJson(BASE .. "/chapters/" .. chapter.id .. ".json")
    if not d then return nil, err end
    local pages = {}
    for _, p in ipairs(d.pages or {}) do
        if type(p) == "table" and p.url then
            pages[#pages + 1] = { url = ctx.http.absolute(BASE, p.url) }
        end
    end
    return pages
end

return S

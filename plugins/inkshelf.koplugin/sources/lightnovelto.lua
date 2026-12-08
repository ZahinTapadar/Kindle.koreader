--[[--
LightNovel.to (lightnovel.to): web novels and light novels.
Ported cleanly from lightnovel.koplugin for unified InkShelf browsing.
]]

local BASE = "https://lightnovel.to"

local S = {
    id = "lightnovelto",
    name = "LightNovel.to",
    kind = "novel",
    lang = "en",
    version = 1,
    description = "Web novels and light novels on LightNovel.to (LightNovelWorld catalog).",
    site = BASE,
    supports = { popular = true, latest = false, search = true },
    rate_limits = { ["lightnovel.to"] = 0.6 },
}

local function parse_cards(html, ctx)
    local H, U = ctx.html, ctx.util
    local items, seen = {}, {}
    for slug, inner in html:gmatch('<a[^>]*href="/novel/([^"?#]+)"[^>]*>(.-)</a>') do
        if not slug:find("/", 1, true) and not seen[slug] and (inner:find("ln%-ncard") or inner:find("<img")) then
            seen[slug] = true
            local img = inner:match("<img[^>]+>")
            local cov = img and (H.attr(img, "data-src") or H.attr(img, "src"))
            local title = (img and H.attr(img, "alt"))
                or inner:match("<h[234][^>]*>(.-)</h[234]>")
                or slug
            title = U.trim(H.text(title) or slug)
            items[#items + 1] = {
                id = slug,
                title = title,
                cover_url = cov and ctx.http.absolute(BASE, cov) or nil,
                url = BASE .. "/novel/" .. slug,
            }
        end
    end
    return { items = items, has_next = false }
end

function S:popular(page, ctx)
    if page > 1 then return { items = {}, has_next = false } end
    local html, err = ctx.http.get(BASE .. "/", { headers = { Accept = "text/html" } })
    return html and parse_cards(html, ctx) or nil, err
end

function S:search(query, page, ctx)
    local html, err = ctx.http.get(string.format("%s/novels?q=%s&page=%d", BASE, ctx.http.urlencode(query), page),
        { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local res = parse_cards(html, ctx)
    res.has_next = html:find("page=" .. (page + 1), 1, true) ~= nil
    return res
end

function S:details(series, ctx)
    local html, err = ctx.http.get(series.url or (BASE .. "/novel/" .. series.id), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local s = ctx.util.shallowCopy(series)
    local og = html:match('<meta[^>]+property="og:image"[^>]+content="([^"]+)"')
    if og and og ~= "" then s.cover_url = ctx.http.absolute(BASE, og) end
    for ld in html:gmatch('<script[^>]*type="application/ld%+json"[^>]*>(.-)</script>') do
        local data = ctx.json.decode(ld)
        local graph = data and data["@graph"]
        if type(graph) == "table" then
            for _, node in ipairs(graph) do
                if type(node) == "table" and node["@type"] == "Book" then
                    if type(node.name) == "string" and node.name ~= "" then s.title = node.name end
                    if type(node.description) == "string" and node.description ~= "" then s.description = node.description end
                    if type(node.author) == "table" then
                        local first = node.author[1] or node.author
                        if type(first) == "table" and first.name then s.author = first.name
                        elseif type(first) == "string" then s.author = first end
                    end
                    if type(node.genre) == "table" then s.tags = node.genre
                    elseif type(node.genre) == "string" then s.tags = { node.genre } end
                end
            end
        end
    end
    return s
end

function S:chapters(series, ctx)
    local slug = series.id
    local html, err = ctx.http.get(series.url or (BASE .. "/novel/" .. slug), { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local named = {}
    local pat = '/novel/' .. slug:gsub("([^%w])", "%%%1") .. '/(chapter%-(%d+))"><span class="ln%-nm">%d+</span><span class="ln%-ct">(.-)</span>'
    for ch_slug, num_str, ch_title in html:gmatch(pat) do
        local n = tonumber(num_str)
        if n then
            named[n] = {
                id = ch_slug,
                num = n,
                title = ctx.util.trim(ctx.html.text(ch_title) or ""),
                url = BASE .. "/novel/" .. slug .. "/" .. ch_slug,
            }
        end
    end
    local total = tonumber(html:match("Show all%s*<!%-%-%s*%-%->(%d+)<!%-%-%s*%-%->%s*chapters"))
        or tonumber(html:match("Latest%s*·%s*Ch%.%s*<!%-%-%s*%-%->(%d+)"))
        or 0
    for n in pairs(named) do if n > total then total = n end end
    local out = {}
    for n = 1, total do
        local e = named[n]
        out[#out + 1] = e and {
            id = e.id, num = n, title = e.title ~= "" and e.title or nil, order = n, url = e.url,
        } or {
            id = "chapter-" .. n, num = n, order = n, url = BASE .. "/novel/" .. slug .. "/chapter-" .. n,
        }
    end
    return out
end

function S:chapterContent(chapter, series, ctx)
    local html, err = ctx.http.get(chapter.url, { headers = { Accept = "text/html" } })
    if not html then return nil, err end
    local prose = ctx.html.first(html, "div", "ln-prose")
    if not prose or #prose < 20 then return nil, "Could not extract chapter prose." end
    return prose
end

return S
